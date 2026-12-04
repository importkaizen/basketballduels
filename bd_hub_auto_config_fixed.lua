local VERSION = "1.2.1"
local CFG_FILE = "bd_hub_cfg.json"

local G = getgenv()
local autoload = G.EzeBDAutoload
G.EzeBDAutoload = nil
local TOKEN = {}
G.EzeBDToken = TOKEN
if G.EzeBD and G.EzeBD.Unload then pcall(G.EzeBD.Unload) end
if not game:IsLoaded() then game.Loaded:Wait() end
if G.EzeBDToken ~= TOKEN then return end

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Http = game:GetService("HttpService")
local RS = game:GetService("ReplicatedStorage")
local LP = Players.LocalPlayer
local Iso = RS:WaitForChild("Iso")

local FX = require(Iso:WaitForChild("FX"))
local Input = require(Iso:WaitForChild("Input"))
local Config = require(Iso:WaitForChild("Config"))
local Profile = require(Iso:WaitForChild("Profile"))
local Core = require(RS:WaitForChild("Packages"):WaitForChild("Core"))
pcall(setthreadidentity, 8)

local FE = Config.FE or 0.8

local cfg = {
	green = false, noContest = false,
	steal = false, stealRange = 4.5, stealExt = false, stealExtFt = 4,
	block = false, blockRange = 7, blockLead = 300, blockExt = false, blockExtFt = 4,
	ankle = false, noDribbleCd = false,
	afkWorld = false, autoClaim = false, antiAfk = false,
}
local PROFILE_FILE = "bd_hub_profiles.json"
local profileStore = { active = "Default", profiles = {} }

local function copyCfg(source)
	local out = {}
	for k, default in pairs(cfg) do
		local value = source and source[k]
		if value ~= nil and type(value) == type(default) then
			out[k] = value
		else
			out[k] = default
		end
	end
	return out
end

local function safeRead(path)
	if type(readfile) ~= "function" then return nil end
	if type(isfile) == "function" and not isfile(path) then return nil end
	local ok, data = pcall(readfile, path)
	return ok and data or nil
end

local function safeWrite(path, content)
	if type(writefile) ~= "function" then
		return false, "Executor does not support writefile"
	end
	local ok, err = pcall(writefile, path, content)
	return ok, err
end

do
	local raw = safeRead(PROFILE_FILE)
	if raw then
		local ok, decoded = pcall(function() return Http:JSONDecode(raw) end)
		if ok and type(decoded) == "table" and type(decoded.profiles) == "table" then
			profileStore = decoded
		end
	end
end

-- Migrate the previous single-config file into a Default profile when needed.
if not next(profileStore.profiles) then
	local legacy = {}
	local rawLegacy = safeRead(CFG_FILE)
	if rawLegacy then
		pcall(function() legacy = Http:JSONDecode(rawLegacy) end)
	end
	profileStore.profiles.Default = copyCfg(legacy)
end

-- Sanitize all loaded profiles so missing keys get defaults
for k, v in pairs(profileStore.profiles) do
	if type(v) == "table" then
		profileStore.profiles[k] = copyCfg(v)
	else
		profileStore.profiles[k] = nil
	end
end

local selectedProfile = profileStore.active
if type(selectedProfile) ~= "string" or type(profileStore.profiles[selectedProfile]) ~= "table" then
	selectedProfile = profileStore.profiles.Default and "Default" or next(profileStore.profiles)
end
if not selectedProfile then
	selectedProfile = "Default"
	profileStore.profiles.Default = copyCfg(cfg)
end
profileStore.active = selectedProfile
cfg = copyCfg(profileStore.profiles[selectedProfile])

local S = { conns = {}, last = "No shot yet", shots = 0, cfg = cfg, hist = {}, controls = {}, loadingConfig = false }
G.EzeBD = S

local function saveCfg(notifyOnFail)
	profileStore.profiles[selectedProfile] = copyCfg(cfg)
	profileStore.active = selectedProfile
	safeWrite(CFG_FILE, Http:JSONEncode(cfg))
	local ok, err = safeWrite(PROFILE_FILE, Http:JSONEncode(profileStore))
	if not ok and notifyOnFail and S.lib then
		pcall(function()
			S.lib:create_notification({ name = "Save failed: " .. tostring(err), duration = 4 })
		end)
	end
	return ok
end

saveCfg(false)

local function alive() return G.EzeBD == S end
local function conn(c) table.insert(S.conns, c) return c end

local function service(name)
	local ok, svc = pcall(Core.GetService, name)
	return ok and svc or nil
end

local ownMeter = FX.meter
local ownPoll = Input.poll
local ownFlash = FX.flash
local pending

FX.flash = function(ev, ...)
	if type(ev) == "table" and S.me and (ev.pi or ev.team) == S.me.idx and ev.grade then
		S.grade = tostring(ev.grade)
	end
	return ownFlash(ev, ...)
end

FX.meter = function(p, s, show, ...)
	if type(p) == "table" and type(s) == "table" and type(s.players) == "table" then
		S.state = s
		if not show then S.myIdx = p.idx end
		S.me = S.myIdx and s.players[S.myIdx]
		local g = p.gather
		if cfg.green and show and (S.myIdx == nil or p.idx == S.myIdx) and type(g) == "table" and not g.oop and type(g.fill) == "number" and Input.holding() then
			local ideal = FE * g.fill
			local dt = S.dt or 1 / 60
			if (g.t or 0) + dt * 0.5 >= ideal then
				pending = { ideal = ideal, fill = g.fill, fin = g.fin }
				Input.verbs.shootUp()
			end
		end
	end
	return ownMeter(p, s, show, ...)
end

Input.poll = function(...)
	local r = ownPoll(...)
	if pending and type(r) == "table" and type(r.actions) == "table" then
		for _, a in ipairs(r.actions) do
			if type(a) == "table" and a.t == "holdEnd" then
				a.held = pending.ideal
				if type(FX.shown) == "table" then
					FX.shown.t = pending.ideal
					FX.shown.at = os.clock()
				end
				S.shots += 1
				S.last = string.format("%s released at %.0f ms", tostring(pending.fin or "jumper"), pending.ideal * 1000)
				pending = nil
				break
			end
		end
	end
	return r
end

local function opponent(s, me)
	local best, bestD
	for _, pl in pairs(s.players) do
		if type(pl) == "table" and pl.idx ~= me.idx and pl.team ~= me.team and pl.x and me.x then
			local d = math.sqrt((pl.x - me.x) ^ 2 + (pl.y - me.y) ^ 2)
			if not bestD or d < bestD then best, bestD = pl, d end
		end
	end
	return best, bestD
end

local function hasBall(s, pl)
	return s.ball and s.ball.state == "held" and s.ball.owner == pl.idx
end

local function pickVt(farthest)
	local s, me = S.state, S.me
	if not s or not me or not s.time then return nil end
	local bestT, bestD
	for _, h in ipairs(S.hist) do
		if s.time - h.t <= 0.45 then
			local d = (h.x - me.x) ^ 2 + (h.y - me.y) ^ 2
			if not bestD or (farthest and d > bestD) or (not farthest and d < bestD) then bestT, bestD = h.t, d end
		end
	end
	return bestT
end

local spoof = { stealUntil = 0, blockUntil = 0 }

local function towards(own, tx, ty, keep, maxFt)
	local dx, dy = tx - own[1], ty - own[2]
	local d = math.sqrt(dx * dx + dy * dy)
	if d <= keep then return own end
	local move = math.min(d - keep, maxFt)
	local out = table.clone(own)
	out[1], out[2] = own[1] + dx / d * move, own[2] + dy / d * move
	return out
end

local function editOwn(own)
	if type(own) ~= "table" or type(own[1]) ~= "number" then return own end
	local s, me = S.state, S.me
	if not s or not me then return own end
	local opp = opponent(s, me)
	if not opp then return own end
	local now = os.clock()
	if cfg.blockExt and now < spoof.blockUntil and (type(opp.gather) == "table" or (s.ball and s.ball.state == "shot")) then
		return towards(own, opp.x, opp.y, 1.5, cfg.blockExtFt)
	end
	if cfg.stealExt and now < spoof.stealUntil and hasBall(s, opp) then
		return towards(own, opp.x, opp.y, 2, cfg.stealExtFt)
	end
	return own
end

local function editActions(actions)
	if type(actions) ~= "table" then return end
	local s, me = S.state, S.me
	if not s or not me then return end
	local defending = not hasBall(s, me)
	for _, a in ipairs(actions) do
		if type(a) == "table" then
			if defending and a.t == "tap" then
				spoof.stealUntil = os.clock() + 0.3
				if cfg.stealExt then a.vt = pickVt(false) or a.vt end
			elseif defending and a.t == "jump" then
				spoof.blockUntil = os.clock() + 0.75
			elseif not defending and cfg.noContest and (a.t == "holdStart" or a.t == "holdEnd") then
				a.vt = pickVt(true) or a.vt
			end
		end
	end
end

local fireClass, ownFire, duelIn, duelMove
task.spawn(function()
	local svc
	while alive() and not svc do
		svc = service("S_DuelGame")
		if not svc then task.wait(0.5) end
	end
	if not svc or not svc.DuelIn then return end
	duelIn, duelMove = svc.DuelIn, svc.DuelMove
	local mt = getmetatable(duelIn)
	fireClass = mt and type(mt.__index) == "table" and mt.__index or nil
	if not fireClass or type(fireClass.Fire) ~= "function" then return end
	ownFire = fireClass.Fire
	fireClass.Fire = function(self, ...)
		if self == duelIn or (duelMove and self == duelMove) then
			local args = table.pack(...)
			local ok = pcall(function()
				if self == duelIn then
					editActions(args[3])
					args[6] = editOwn(args[6])
				else
					args[5] = editOwn(args[5])
				end
			end)
			if ok then return ownFire(self, table.unpack(args, 1, args.n)) end
		end
		return ownFire(self, ...)
	end
end)

local cdKeys = {}
local function setDribbleCd(off)
	if off then
		if next(cdKeys) then return end
		local function save(t, k, v)
			if type(t) == "table" and type(t[k]) == "number" then
				table.insert(cdKeys, { t, k, t[k] })
				t[k] = v
			end
		end
		save(Config.cross, "cd", 0)
		save(Config.play, "cdCap", 0)
		save(Config.play, "moveGap", 0)
		save(Config.play, "chainCut", 0)
		if type(Config.bagMove) == "table" then
			for _, m in pairs(Config.bagMove) do save(m, "cd", 0) end
		end
		if type(Config.bag) == "table" and type(Config.bag.cool) == "table" then
			for k in pairs(Config.bag.cool) do save(Config.bag.cool, k, 0) end
		end
	else
		for _, e in ipairs(cdKeys) do e[1][e[2]] = e[3] end
		table.clear(cdKeys)
	end
end

local lastSteal, lastBlock, lastAnkle = 0, 0, 0
conn(RunService.Heartbeat:Connect(function(dt)
	S.dt = dt
	setDribbleCd(cfg.noDribbleCd)
	local s, me = S.state, S.me
	if not s or not me or s.phase ~= "live" or type(s.ball) ~= "table" then return end
	local opp, d = opponent(s, me)
	if not opp then return end
	if s.time then
		table.insert(S.hist, { t = s.time, x = opp.x, y = opp.y })
		while #S.hist > 0 and s.time - S.hist[1].t > 0.6 do table.remove(S.hist, 1) end
	end
	local now = os.clock()
	if hasBall(s, me) then
		if cfg.ankle and d <= 7.5 and not me.gather and now - lastAnkle > 0.35 and (opp.z or 0) < 0.5 and not opp.fall then
			local reaching = (opp.reach or 0) > 0 or (opp.reachCd or 0) > 0.6
			local sliding = type(opp.move) == "table" and opp.move.m == "slide"
			if reaching or sliding then
				lastAnkle = now
				Input.verbs.cross()
			end
		end
		return
	end
	local og = opp.gather
	local blockR = cfg.blockRange + (cfg.blockExt and cfg.blockExtFt or 0)
	local stealR = cfg.stealRange + (cfg.stealExt and cfg.stealExtFt or 0)
	if cfg.block and type(og) == "table" and not og.oop and type(og.fill) == "number" and d <= blockR and now - lastBlock > 0.8 then
		if FE * og.fill - (og.t or 0) <= cfg.blockLead / 1000 then
			lastBlock = now
			Input.verbs.block()
		end
	elseif cfg.steal and not og and hasBall(s, opp) and (s.ball.secure or 0) <= 0 and d <= stealR and now - lastSteal > 0.8 then
		lastSteal = now
		Input.verbs.steal()
	end
end))

local function inAfkWorld() return RS:GetAttribute("ServerRole") == "Afk" end
local function inMatch() return LP:GetAttribute("InMatch") == true or LP:GetAttribute("MatchId") ~= nil end

local function claimAll()
	local a = Profile.call("loginClaim")
	local b = Profile.call("levelClaimAll")
	local got = {}
	if type(a) == "table" and a.ok then got[#got + 1] = "login day " .. tostring(a.day) end
	if type(b) == "table" and b.ok then got[#got + 1] = "level rewards" end
	return #got > 0 and table.concat(got, ", ") or nil
end

task.spawn(function()
	local lastClaim = 0
	while alive() do
		if cfg.afkWorld and not inAfkWorld() and not inMatch() then
			local svc = service("S_AfkWorld")
			if svc then
				pcall(function() svc.Afk:Fire("go") end)
				task.wait(10)
			end
		end
		if cfg.autoClaim and os.clock() - lastClaim > 120 then
			lastClaim = os.clock()
			pcall(claimAll)
		end
		task.wait(2)
	end
end)

local qot = queue_on_teleport or queueonteleport
if qot and not G.EzeBDQueued then
	G.EzeBDQueued = true
	pcall(qot, 'if not getgenv().EzeBD then getgenv().EzeBDAutoload = true local src = (isfile and isfile("bd_hub_multi_config.lua") and readfile("bd_hub_multi_config.lua")) or (isfile and isfile("bd_hub.lua") and readfile("bd_hub.lua")) or game:HttpGet("https://raw.githubusercontent.com/mechupacristopher-creator/lua/main/BD/bd_hub.lua") loadstring(src)() end')
end

local VirtualUser = game:GetService("VirtualUser")
conn(LP.Idled:Connect(function()
	if not cfg.antiAfk then return end
	pcall(function()
		VirtualUser:CaptureController()
		VirtualUser:ClickButton2(Vector2.new())
	end)
end))

local Library = loadstring(game:HttpGet("https://raw.githubusercontent.com/mechupacristopher-creator/lua/main/lib/eze_ui.lua"))()
if not alive() then pcall(function() Library:Unload() end) return end
S.lib = Library

local function setCfg(key)
	return function(v)
		if cfg[key] ~= v then
			cfg[key] = v
			if not S.loadingConfig then saveCfg(true) end
		end
	end
end

-- NoSave = true prevents eze_ui from overwriting our profile system on load
local function toggle(sec, name, key)
	local control = sec:Toggle({ name = name, default = cfg[key], NoSave = true, Callback = setCfg(key) })
	S.controls[key] = control
	return control
end

local function slider(sec, name, min, max, key, dec)
	local control = sec:Slider({ name = name, min = min, max = max, default = cfg[key], decimals = dec or 0, NoSave = true, Callback = setCfg(key) })
	S.controls[key] = control
	return control
end

local function liveLabel(sec, getText)
	local l = sec:Label({ name = getText() })
	task.spawn(function()
		while alive() do
			pcall(l.set, getText())
			task.wait(0.25)
		end
	end)
end

local function myStats()
	local s, me = S.state, S.me
	local st = s and me and type(s.stats) == "table" and s.stats[me.team]
	return type(st) == "table" and st or {}
end

local winProps = { name = "Eze Hub" }
if autoload then winProps.discord = false end
local win = Library:window(winProps)

local shootTab = win:Tab({ name = "Shooting", icon = "lucide:crosshair" })
local ag = shootTab:Section({ name = "Auto Green", side = "left" })
toggle(ag, "Auto Green", "green")
ag:Label({ name = "Hold shoot as usual. The hub lets go at the exact green point for jumpers, layups, floaters and dunks." })
toggle(ag, "Contest Immunity", "noContest")
ag:Label({ name = "Shots are judged as if the defender was at his farthest point of the last half second." })
local st = shootTab:Section({ name = "Status", side = "right" })
liveLabel(st, function() return "Last shot: " .. S.last end)
liveLabel(st, function() return "Last result: " .. (S.grade or "-") end)
liveLabel(st, function() return "Auto releases: " .. S.shots end)

local dribTab = win:Tab({ name = "Dribble", icon = "lucide:zap" })
local dr = dribTab:Section({ name = "Handles", side = "left" })
toggle(dr, "Auto Ankle Breaker", "ankle")
dr:Label({ name = "Crosses the moment the defender reaches or slides within 7.5 ft, which drops him." })
toggle(dr, "No Dribble Cooldown", "noDribbleCd")
dr:Label({ name = "Removes the wait between crossovers and combo moves." })
local ds = dribTab:Section({ name = "Status", side = "right" })
liveLabel(ds, function() return "Ankles this game: " .. tostring(myStats().ank or 0) end)

local defTab = win:Tab({ name = "Defense", icon = "lucide:shield" })
local df = defTab:Section({ name = "Auto Defense", side = "left" })
toggle(df, "Auto Steal", "steal")
slider(df, "Steal Range", 2, 6, "stealRange", 1)
toggle(df, "Auto Block", "block")
slider(df, "Block Range", 3, 10, "blockRange", 1)
slider(df, "Jump Before Release (ms)", 100, 500, "blockLead")
local hb = defTab:Section({ name = "Hitbox Extender", side = "right" })
toggle(hb, "Steal Hitbox", "stealExt")
slider(hb, "Steal Extra Reach (ft)", 1, 8, "stealExtFt", 1)
toggle(hb, "Block Hitbox", "blockExt")
slider(hb, "Block Extra Reach (ft)", 1, 8, "blockExtFt", 1)
hb:Label({ name = "Works for your own steals and blocks too, not only the auto ones." })
liveLabel(hb, function() local t = myStats() return "Steals " .. tostring(t.stl or 0) .. " - Blocks " .. tostring(t.blk or 0) end)

local farmTab = win:Tab({ name = "Farm", icon = "lucide:coins" })
local fm = farmTab:Section({ name = "AFK Farm", side = "left" })
toggle(fm, "Auto Join AFK World", "afkWorld")
fm:Label({ name = "Sends you to the AFK World from the lobby: coins every minute plus free cosmetic rolls." })
toggle(fm, "Anti AFK", "antiAfk")
local cl = farmTab:Section({ name = "Rewards", side = "right" })
toggle(cl, "Auto Claim Rewards", "autoClaim")
cl:Button({ name = "Claim Rewards Now", Callback = function()
	local ok, got = pcall(claimAll)
	Library:create_notification({ name = ok and got and ("Claimed: " .. got) or "Nothing to claim", duration = 3 })
end })
local code = ""
cl:Textbox({ name = "Code", placeholder = "Enter a code", NoSave = true, Callback = function(t) code = t end })
cl:Button({ name = "Redeem Code", Callback = function()
	if code == "" then return end
	local ok, r = pcall(Profile.call, "questFrame", "code", code)
	local msg = ok and type(r) == "table" and (r.msg or (r.ok and "Code redeemed")) or "Invalid code"
	Library:create_notification({ name = tostring(msg), duration = 3 })
end })

-- Multi-profile configuration manager
local configTab = win:Tab({ name = "Configs", icon = "lucide:folder-cog" })
local configSection = configTab:Section({ name = "Profile Manager", side = "left" })
local configStatus = configTab:Section({ name = "Current Profile", side = "right" })

local profileDropdown
local profileNameInput = ""

local function getProfileNames()
	local names = {}
	for name in pairs(profileStore.profiles) do
		table.insert(names, name)
	end
	table.sort(names, function(a, b) return tostring(a):lower() < tostring(b):lower() end)
	return names
end

local function validProfileName(name)
	name = tostring(name or ""):gsub("^%s+", ""):gsub("%s+$", "")
	if name == "" then return nil end
	if #name > 24 then return nil end
	if name:find("[%c]") then return nil end
	return name
end

local function setControlValue(control, value)
	if not control then return end
	if type(control) == "table" then
		for _, fn in ipairs({ "set", "Set", "SetValue", "set_value" }) do
			if type(control[fn]) == "function" then
				pcall(control[fn], control, value)
				return
			end
		end
	elseif type(control) == "function" then
		pcall(control, value)
	end
end

local function refreshProfileList(preferred)
	local names = getProfileNames()
	if preferred and table.find(names, preferred) then
		selectedProfile = preferred
	end
	if not profileDropdown or type(profileDropdown) ~= "table" then return end

	for _, fn in ipairs({ "set_items", "SetItems", "set_options", "SetOptions", "Refresh", "refresh" }) do
		if type(profileDropdown[fn]) == "function" then
			pcall(profileDropdown[fn], profileDropdown, names)
			break
		end
	end

	setControlValue(profileDropdown, selectedProfile)
end

local function applyProfile(name)
	local data = profileStore.profiles[name]
	if type(data) ~= "table" then
		Library:create_notification({ name = "Profile not found: " .. tostring(name), duration = 3 })
		return
	end

	selectedProfile = name
	profileStore.active = name
	S.loadingConfig = true
	for key, default in pairs(cfg) do
		local value = data[key]
		if value == nil or type(value) ~= type(default) then
			value = default
		end
		cfg[key] = value
		setControlValue(S.controls[key], value)
	end
	S.loadingConfig = false
	saveCfg(true)
	Library:create_notification({ name = "Loaded profile: " .. name, duration = 3 })
end

profileDropdown = configSection:Dropdown({
	name = "Select Profile",
	items = getProfileNames(),
	default = selectedProfile,
	NoSave = true,
	Callback = function(val)
		local name = type(val) == "table" and (val[1] or val.name or val.value) or val
		if type(name) == "string" and profileStore.profiles[name] then
			selectedProfile = name
		end
	end
})

configSection:Textbox({
	name = "Profile Name",
	placeholder = "Enter a profile name",
	NoSave = true,
	Callback = function(value)
		profileNameInput = value
	end
})

configSection:Button({ name = "Save as New Profile", Callback = function()
	local name = validProfileName(profileNameInput)
	if not name then
		Library:create_notification({ name = "Enter a valid name (1-24 characters)", duration = 3 })
		return
	end
	if profileStore.profiles[name] then
		Library:create_notification({ name = "That profile already exists; use Overwrite", duration = 3 })
		return
	end
	profileStore.profiles[name] = copyCfg(cfg)
	selectedProfile = name
	profileStore.active = name
	if saveCfg(true) then
		refreshProfileList(name)
		Library:create_notification({ name = "Created profile: " .. name, duration = 3 })
	end
end })

configSection:Button({ name = "Load Selected Profile", Callback = function()
	applyProfile(selectedProfile)
end })

configSection:Button({ name = "Overwrite Selected Profile", Callback = function()
	if not profileStore.profiles[selectedProfile] then
		Library:create_notification({ name = "Select an existing profile first", duration = 3 })
		return
	end
	profileStore.profiles[selectedProfile] = copyCfg(cfg)
	profileStore.active = selectedProfile
	if saveCfg(true) then
		Library:create_notification({ name = "Updated profile: " .. selectedProfile, duration = 3 })
	end
end })

configSection:Button({ name = "Rename Selected Profile", Callback = function()
	local newName = validProfileName(profileNameInput)
	if not newName then
		Library:create_notification({ name = "Enter a valid new name", duration = 3 })
		return
	end
	if newName ~= selectedProfile and profileStore.profiles[newName] then
		Library:create_notification({ name = "A profile with that name already exists", duration = 3 })
		return
	end
	local oldName = selectedProfile
	profileStore.profiles[newName] = profileStore.profiles[oldName]
	if newName ~= oldName then profileStore.profiles[oldName] = nil end
	selectedProfile = newName
	profileStore.active = newName
	if saveCfg(true) then
		refreshProfileList(newName)
		Library:create_notification({ name = "Renamed profile to: " .. newName, duration = 3 })
	end
end })

configSection:Button({ name = "Delete Selected Profile", Callback = function()
	if not profileStore.profiles[selectedProfile] then return end
	local deleting = selectedProfile
	local wasActive = profileStore.active == deleting
	profileStore.profiles[deleting] = nil
	local nextName = profileStore.profiles.Default and "Default" or next(profileStore.profiles)
	if not nextName then
		nextName = "Default"
		profileStore.profiles.Default = copyCfg(cfg)
	end
	if wasActive then
		selectedProfile = nextName
		profileStore.active = nextName
		applyProfile(nextName)
	else
		saveCfg(true)
	end
	refreshProfileList(nextName)
	Library:create_notification({ name = "Deleted profile: " .. deleting, duration = 3 })
end })

liveLabel(configStatus, function()
	return "Active: " .. tostring(selectedProfile)
end)
liveLabel(configStatus, function()
	return "Saved profiles: " .. tostring(#getProfileNames())
end)
configStatus:Label({ name = "Profiles are stored separately in bd_hub_profiles.json. Changes to settings automatically update the active profile." })

local miscTab = win:Tab({ name = "Misc", icon = "lucide:info" })
local actions = miscTab:Section({ name = "Script", side = "left" })
actions:Label({ name = "v" .. VERSION .. " - RightControl toggles the UI" })
actions:Button({ name = "Unload Script", Callback = function() S.Unload() end })

function S.Unload()
	if G.EzeBD == S then G.EzeBD = nil end
	if FX.meter ~= ownMeter then FX.meter = ownMeter end
	if Input.poll ~= ownPoll then Input.poll = ownPoll end
	if FX.flash ~= ownFlash then FX.flash = ownFlash end
	if fireClass and ownFire then fireClass.Fire = ownFire end
	setDribbleCd(false)
	for _, c in ipairs(S.conns) do pcall(function() c:Disconnect() end) end
	pcall(function() Library:Unload() end)
end

Library:create_notification({ name = "Eze Hub loaded - RightControl to toggle", duration = 4 })
