local VERSION = "2.5.0"
local DISCORD_INVITE = "FjYtjhWzeM"
local DISCORD_URL = "https://discord.gg/" .. DISCORD_INVITE
local CFG_FILE = "mewhub_cfg.json"
local PROFILE_FILE = "mewhub_profiles.json"
local LEGACY_CFG_FILE = "bd_hub_cfg.json"
local LEGACY_PROFILE_FILE = "bd_hub_profiles.json"

local G = getgenv()
G.MewHubAutoload = nil
local TOKEN = {}
G.MewHubToken = TOKEN
if G.MewHub and G.MewHub.Unload then pcall(G.MewHub.Unload, true) end
if G.EzeBD and G.EzeBD.Unload then pcall(G.EzeBD.Unload) end
if not game:IsLoaded() then game.Loaded:Wait() end
if G.MewHubToken ~= TOKEN then return end

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Http = game:GetService("HttpService")
local RS = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local CoreGui = game:GetService("CoreGui")
local LP = Players.LocalPlayer
local Iso = RS:WaitForChild("Iso")

-- Copy Discord link and trigger Discord desktop client invite prompt
local function joinDiscord()
	local clip = setclipboard or toclipboard or set_clipboard or (Clipboard and Clipboard.set)
	if type(clip) == "function" then
		pcall(clip, DISCORD_URL)
	end

	local req = request or http_request or (syn and syn.request) or (http and http.request)
	if type(req) == "function" then
		task.spawn(function()
			pcall(req, {
				Url = "http://127.0.0.1:6463/rpc?v=1",
				Method = "POST",
				Headers = {
					["Content-Type"] = "application/json",
					["Origin"] = "https://discord.com",
				},
				Body = Http:JSONEncode({
					cmd = "INVITE_BROWSER",
					nonce = Http:GenerateGUID(false),
					args = { code = DISCORD_INVITE },
				}),
			})
		end)
	end
end

joinDiscord()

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
	toggleKey = "RightControl",
}

local function resolveKeyCode(name)
	if type(name) == "string" and Enum.KeyCode[name] then
		return Enum.KeyCode[name]
	end
	return Enum.KeyCode.RightControl
end

local profileStore = { active = "Default", profiles = {} }

local function copyCfg(source)
	local out = {}
	for k, default in pairs(cfg) do
		local value = source and source[k]
		if value ~= nil and type(value) == type(default) then
			if k == "toggleKey" and not Enum.KeyCode[value] then
				out[k] = default
			else
				out[k] = value
			end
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

-- Load MewHub profiles or migrate from legacy files
do
	local raw = safeRead(PROFILE_FILE) or safeRead(LEGACY_PROFILE_FILE)
	if raw then
		local ok, decoded = pcall(function() return Http:JSONDecode(raw) end)
		if ok and type(decoded) == "table" and type(decoded.profiles) == "table" then
			profileStore = decoded
		end
	end
end

if not next(profileStore.profiles) then
	local legacy = {}
	local rawLegacy = safeRead(CFG_FILE) or safeRead(LEGACY_CFG_FILE)
	if rawLegacy then
		pcall(function() legacy = Http:JSONDecode(rawLegacy) end)
	end
	profileStore.profiles.Default = copyCfg(legacy)
end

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

local S = {
	conns = {},
	last = "No shot yet",
	shots = 0,
	cfg = cfg,
	hist = {},
	controls = {},
	loadingConfig = false,
	notify = nil,
}
G.MewHub = S

local function saveCfg(notifyOnFail)
	profileStore.profiles[selectedProfile] = copyCfg(cfg)
	profileStore.active = selectedProfile
	safeWrite(CFG_FILE, Http:JSONEncode(cfg))
	local ok, err = safeWrite(PROFILE_FILE, Http:JSONEncode(profileStore))
	if not ok and notifyOnFail and S.notify then
		S.notify("Save failed: " .. tostring(err), 4, Color3.fromRGB(238, 95, 86))
	end
	return ok
end

saveCfg(false)

local function alive() return G.MewHub == S end
local function conn(c) table.insert(S.conns, c) return c end

local function service(name)
	local ok, svc = pcall(Core.GetService, name)
	return ok and svc or nil
end

-- Game hooks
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
				S.last = string.format("%s @ %.0f ms", tostring(pending.fin or "jumper"), pending.ideal * 1000)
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
if qot and not G.MewHubQueued then
	G.MewHubQueued = true
	pcall(qot, 'if not getgenv().MewHub then getgenv().MewHubAutoload = true local f = (isfile and isfile("mewhub.lua") and "mewhub.lua") or (isfile and isfile("bd_hub_auto_config_fixed.lua") and "bd_hub_auto_config_fixed.lua") if f then loadstring(readfile(f))() end end')
end

local VirtualUser = game:GetService("VirtualUser")
conn(LP.Idled:Connect(function()
	if not cfg.antiAfk then return end
	pcall(function()
		VirtualUser:CaptureController()
		VirtualUser:ClickButton2(Vector2.new())
	end)
end))

local function myStats()
	local s, me = S.state, S.me
	local st = s and me and type(s.stats) == "table" and s.stats[me.team]
	return type(st) == "table" and st or {}
end

-- ============================================================================
-- SLEEK ANIMATED ~/mew TERMINAL UI
-- ============================================================================

local THEME = {
	bg = Color3.fromRGB(22, 22, 24),         -- deep matte terminal canvas
	header = Color3.fromRGB(32, 32, 35),     -- macOS title bar
	sidebar = Color3.fromRGB(18, 18, 20),    -- left shell rail
	card = Color3.fromRGB(28, 28, 31),       -- section block
	cardAlt = Color3.fromRGB(35, 35, 39),    -- control row
	cardHover = Color3.fromRGB(43, 43, 48),  -- subtle hover lift
	border = Color3.fromRGB(48, 48, 54),     -- hairline border
	borderGlow = Color3.fromRGB(72, 72, 82), -- elevated border
	text = Color3.fromRGB(232, 232, 236),    -- crisp light gray
	textDim = Color3.fromRGB(180, 180, 188), -- inactive label
	muted = Color3.fromRGB(115, 115, 125),   -- dimmed shell text
	cyan = Color3.fromRGB(68, 178, 242),     -- ~/mew cyan
	cyanDark = Color3.fromRGB(26, 48, 64),   -- subtle cyan tint
	green = Color3.fromRGB(92, 230, 92),     -- prompt arrow & active
	greenDark = Color3.fromRGB(24, 52, 32),  -- active pill tint
	yellow = Color3.fromRGB(217, 200, 78),   -- help / warning
	red = Color3.fromRGB(238, 95, 86),       -- close dot
	dotYellow = Color3.fromRGB(245, 189, 79),
	font = Enum.Font.RobotoMono,
}

local TWEEN = {
	fast = TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
	smooth = TweenInfo.new(0.24, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
	spring = TweenInfo.new(0.32, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
}

local function tween(obj, info, props)
	local t = TweenService:Create(obj, info, props)
	t:Play()
	return t
end

local guiParent = (gethui and gethui()) or CoreGui
for _, child in ipairs(guiParent:GetChildren()) do
	if child.Name == "MewHubTerminal" then
		pcall(function() child:Destroy() end)
	end
end

local ScreenGui = Instance.new("ScreenGui")
ScreenGui.Name = "MewHubTerminal"
ScreenGui.ResetOnSpawn = false
ScreenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
ScreenGui.Parent = guiParent

local function create(className, props, parent)
	local inst = Instance.new(className)
	for k, v in pairs(props or {}) do
		inst[k] = v
	end
	if parent then inst.Parent = parent end
	return inst
end

local function addCorner(inst, px)
	return create("UICorner", { CornerRadius = UDim.new(0, px or 8) }, inst)
end

local function addStroke(inst, color, thickness, transparency)
	return create("UIStroke", {
		Color = color or THEME.border,
		Thickness = thickness or 1,
		Transparency = transparency or 0,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, inst)
end

-- Notification stack (bottom-right terminal toast with slide & progress bar)
local NotifHolder = create("Frame", {
	Name = "Notifications",
	Size = UDim2.new(0, 320, 1, -24),
	Position = UDim2.new(1, -336, 0, 12),
	BackgroundTransparency = 1,
}, ScreenGui)

create("UIListLayout", {
	VerticalAlignment = Enum.VerticalAlignment.Bottom,
	HorizontalAlignment = Enum.HorizontalAlignment.Right,
	Padding = UDim.new(0, 8),
}, NotifHolder)

local function notify(msg, duration, accent, force)
	if not force and not alive() then return end
	if not ScreenGui or not ScreenGui.Parent then return end
	duration = duration or 3
	accent = accent or THEME.cyan

	local wrapper = create("Frame", {
		Size = UDim2.new(1, 0, 0, 42),
		BackgroundTransparency = 1,
	}, NotifHolder)

	local card = create("Frame", {
		Size = UDim2.new(1, 0, 1, 0),
		Position = UDim2.new(0, 40, 0, 0),
		BackgroundColor3 = THEME.header,
		BackgroundTransparency = 1,
		ClipsDescendants = true,
	}, wrapper)
	addCorner(card, 7)
	local stroke = addStroke(card, THEME.borderGlow, 1, 1)

	create("Frame", {
		Size = UDim2.new(0, 3, 1, 0),
		BackgroundColor3 = accent,
		BorderSizePixel = 0,
	}, card)

	local lbl = create("TextLabel", {
		Size = UDim2.new(1, -22, 1, -4),
		Position = UDim2.new(0, 13, 0, 1),
		BackgroundTransparency = 1,
		Font = THEME.font,
		TextSize = 12,
		TextColor3 = THEME.text,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Text = "> " .. tostring(msg),
		TextTransparency = 1,
	}, card)

	local progress = create("Frame", {
		Size = UDim2.new(1, -3, 0, 2),
		Position = UDim2.new(0, 3, 1, -2),
		BackgroundColor3 = accent,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
	}, card)

	tween(card, TWEEN.spring, { Position = UDim2.new(0, 0, 0, 0), BackgroundTransparency = 0.04 })
	tween(stroke, TWEEN.smooth, { Transparency = 0 })
	tween(lbl, TWEEN.smooth, { TextTransparency = 0 })
	tween(progress, TweenInfo.new(duration, Enum.EasingStyle.Linear), { Size = UDim2.new(0, 0, 0, 2) })

	task.delay(duration, function()
		if not wrapper or not wrapper.Parent then return end
		tween(card, TWEEN.fast, { Position = UDim2.new(0, 28, 0, 0), BackgroundTransparency = 1 })
		tween(stroke, TWEEN.fast, { Transparency = 1 })
		local lastTween = tween(lbl, TWEEN.fast, { TextTransparency = 1 })
		lastTween.Completed:Wait()
		if wrapper then wrapper:Destroy() end
	end)
end
S.notify = notify

-- Main macOS Terminal Window
local FULL_SIZE = UDim2.new(0, 730, 0, 476)
local uiVisible = true
local bindingKey = false

local Main = create("Frame", {
	Name = "Window",
	Size = FULL_SIZE,
	Position = UDim2.new(0.5, 0, 0.5, 0),
	AnchorPoint = Vector2.new(0.5, 0.5),
	BackgroundColor3 = THEME.bg,
	ClipsDescendants = true,
}, ScreenGui)
addCorner(Main, 10)
addStroke(Main, THEME.borderGlow, 1)

local MainScale = create("UIScale", { Scale = 0.92 }, Main)
tween(MainScale, TWEEN.spring, { Scale = 1 })

local function setUiVisible(visible)
	if uiVisible == visible then return end
	uiVisible = visible
	if uiVisible then
		Main.Visible = true
		tween(MainScale, TWEEN.spring, { Scale = 1 })
	else
		local hideTween = tween(MainScale, TWEEN.fast, { Scale = 0.92 })
		hideTween.Completed:Connect(function()
			if not uiVisible and Main then
				Main.Visible = false
			end
		end)
	end
end

-- Title Bar
local TitleBar = create("Frame", {
	Name = "TitleBar",
	Size = UDim2.new(1, 0, 0, 38),
	BackgroundColor3 = THEME.header,
	BorderSizePixel = 0,
}, Main)

create("Frame", {
	Size = UDim2.new(1, 0, 0, 10),
	Position = UDim2.new(0, 0, 1, -10),
	BackgroundColor3 = THEME.header,
	BorderSizePixel = 0,
}, TitleBar)

create("Frame", {
	Size = UDim2.new(1, 0, 0, 1),
	Position = UDim2.new(0, 0, 1, -1),
	BackgroundColor3 = THEME.border,
	BorderSizePixel = 0,
}, TitleBar)

-- Traffic Light Dots (Close + Hide)
local Dots = create("Frame", {
	Size = UDim2.new(0, 56, 1, 0),
	Position = UDim2.new(0, 14, 0, 0),
	BackgroundTransparency = 1,
}, TitleBar)

local function makeDot(xOffset, color, glyph, onClick)
	local btn = create("TextButton", {
		Size = UDim2.new(0, 12, 0, 12),
		Position = UDim2.new(0, xOffset + 6, 0.5, 0),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = color,
		Font = THEME.font,
		TextSize = 9,
		TextColor3 = Color3.fromRGB(25, 25, 25),
		Text = "",
		AutoButtonColor = false,
	}, Dots)
	addCorner(btn, 6)

	btn.MouseEnter:Connect(function()
		btn.Text = glyph
		tween(btn, TWEEN.fast, { Size = UDim2.new(0, 14, 0, 14) })
	end)
	btn.MouseLeave:Connect(function()
		btn.Text = ""
		tween(btn, TWEEN.fast, { Size = UDim2.new(0, 12, 0, 12) })
	end)
	if onClick then
		btn.MouseButton1Click:Connect(function()
			btn.Text = ""
			btn.Size = UDim2.new(0, 12, 0, 12)
			onClick()
		end)
	end
	return btn
end

-- Red dot: Unload script with notification
makeDot(0, THEME.red, "x", function()
	S.Unload()
end)

-- Yellow dot: Hide UI (press toggle key to reopen)
makeDot(20, THEME.dotYellow, "-", function()
	setUiVisible(false)
	notify("Hidden — press " .. tostring(cfg.toggleKey) .. " to reopen", 2.5, THEME.yellow)
end)

-- Centered ~/mew Title
create("TextLabel", {
	Size = UDim2.new(0, 220, 1, 0),
	Position = UDim2.new(0.5, -110, 0, 0),
	BackgroundTransparency = 1,
	Font = THEME.font,
	TextSize = 13,
	TextColor3 = THEME.cyan,
	Text = "~/mew",
}, TitleBar)

-- Right [ local shell ] Badge
create("TextLabel", {
	Size = UDim2.new(0, 160, 1, 0),
	Position = UDim2.new(1, -174, 0, 0),
	BackgroundTransparency = 1,
	Font = THEME.font,
	TextSize = 12,
	TextColor3 = THEME.muted,
	TextXAlignment = Enum.TextXAlignment.Right,
	Text = "[ local shell ]",
}, TitleBar)

-- Smooth Dragging on TitleBar
do
	local dragging, dragInput, dragStart, startPos
	TitleBar.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			dragStart = input.Position
			startPos = Main.Position
			input.Changed:Connect(function()
				if input.UserInputState == Enum.UserInputState.End then
					dragging = false
				end
			end)
		end
	end)
	TitleBar.InputChanged:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
			dragInput = input
		end
	end)
	conn(UserInputService.InputChanged:Connect(function(input)
		if input == dragInput and dragging then
			local delta = input.Position - dragStart
			Main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
		end
	end))
end

-- Body Container
local Body = create("Frame", {
	Name = "Body",
	Size = UDim2.new(1, 0, 1, -38),
	Position = UDim2.new(0, 0, 0, 38),
	BackgroundTransparency = 1,
}, Main)

-- Left Sidebar (Shell Directory)
local Sidebar = create("Frame", {
	Name = "Sidebar",
	Size = UDim2.new(0, 174, 1, -28),
	BackgroundColor3 = THEME.sidebar,
	BorderSizePixel = 0,
}, Body)

create("Frame", {
	Size = UDim2.new(0, 1, 1, 0),
	Position = UDim2.new(1, -1, 0, 0),
	BackgroundColor3 = THEME.border,
	BorderSizePixel = 0,
}, Sidebar)

-- Brand Header in Sidebar
local BrandBox = create("Frame", {
	Size = UDim2.new(1, 0, 0, 74),
	BackgroundTransparency = 1,
}, Sidebar)

create("TextLabel", {
	Size = UDim2.new(1, -24, 0, 22),
	Position = UDim2.new(0, 14, 0, 12),
	BackgroundTransparency = 1,
	Font = THEME.font,
	TextSize = 16,
	TextColor3 = THEME.text,
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "MewHub",
}, BrandBox)

create("TextLabel", {
	Size = UDim2.new(1, -24, 0, 16),
	Position = UDim2.new(0, 14, 0, 35),
	BackgroundTransparency = 1,
	Font = THEME.font,
	TextSize = 11,
	TextColor3 = THEME.yellow,
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "> v" .. VERSION .. " ready",
}, BrandBox)

create("TextLabel", {
	Size = UDim2.new(1, -24, 0, 14),
	Position = UDim2.new(0, 14, 0, 55),
	BackgroundTransparency = 1,
	Font = THEME.font,
	TextSize = 10,
	TextColor3 = THEME.muted,
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "+-- modules --------",
}, BrandBox)

local TabContainer = create("Frame", {
	Size = UDim2.new(1, -16, 1, -84),
	Position = UDim2.new(0, 8, 0, 78),
	BackgroundTransparency = 1,
}, Sidebar)

-- Sliding Active Tab Highlight Pill
local ActivePill = create("Frame", {
	Name = "ActivePill",
	Size = UDim2.new(1, 0, 0, 32),
	Position = UDim2.new(0, 0, 0, 0),
	BackgroundColor3 = THEME.cardAlt,
	ZIndex = 1,
}, TabContainer)
addCorner(ActivePill, 6)
addStroke(ActivePill, THEME.borderGlow, 1)

create("Frame", {
	Size = UDim2.new(0, 2, 0, 16),
	Position = UDim2.new(0, 0, 0.5, -8),
	BackgroundColor3 = THEME.green,
	BorderSizePixel = 0,
}, ActivePill)

local TabList = create("Frame", {
	Size = UDim2.new(1, 0, 1, 0),
	BackgroundTransparency = 1,
	ZIndex = 2,
}, TabContainer)

create("UIListLayout", {
	Padding = UDim.new(0, 4),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, TabList)

-- Right Content Viewport
local ContentArea = create("Frame", {
	Name = "ContentArea",
	Size = UDim2.new(1, -174, 1, -28),
	Position = UDim2.new(0, 174, 0, 0),
	BackgroundTransparency = 1,
	ClipsDescendants = true,
}, Body)

-- Bottom Shell Status Bar
local Footer = create("Frame", {
	Name = "Footer",
	Size = UDim2.new(1, 0, 0, 28),
	Position = UDim2.new(0, 0, 1, -28),
	BackgroundColor3 = THEME.sidebar,
	BorderSizePixel = 0,
}, Body)

create("Frame", {
	Size = UDim2.new(1, 0, 0, 1),
	BackgroundColor3 = THEME.border,
	BorderSizePixel = 0,
}, Footer)

local FooterLeft = create("TextLabel", {
	Size = UDim2.new(0.6, -14, 1, 0),
	Position = UDim2.new(0, 14, 0, 0),
	BackgroundTransparency = 1,
	Font = THEME.font,
	TextSize = 11,
	TextColor3 = THEME.muted,
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "~ -> profile: " .. selectedProfile .. " _",
}, Footer)

local FooterRight = create("TextLabel", {
	Size = UDim2.new(0.4, -14, 1, 0),
	Position = UDim2.new(0.6, 0, 0, 0),
	BackgroundTransparency = 1,
	Font = THEME.font,
	TextSize = 11,
	TextColor3 = THEME.muted,
	TextXAlignment = Enum.TextXAlignment.Right,
	Text = "[" .. tostring(cfg.toggleKey) .. "] toggle",
}, Footer)

-- Blinking shell cursor & dynamic keybind indicator in footer
task.spawn(function()
	local blink = true
	while alive() do
		blink = not blink
		FooterLeft.Text = "~ -> profile: " .. tostring(selectedProfile) .. (blink and " _" or "")
		FooterRight.Text = "[" .. tostring(cfg.toggleKey) .. "] toggle"
		task.wait(0.5)
	end
end)

-- ============================================================================
-- SLEEK UI COMPONENT BUILDERS
-- ============================================================================

local tabs = {}
local activeTab = nil

local function createTab(name, order)
	local btn = create("TextButton", {
		Name = name,
		Size = UDim2.new(1, 0, 0, 32),
		BackgroundTransparency = 1,
		Text = "",
		AutoButtonColor = false,
		LayoutOrder = order,
		ZIndex = 2,
	}, TabList)

	local arrow = create("TextLabel", {
		Size = UDim2.new(0, 18, 1, 0),
		Position = UDim2.new(0, 10, 0, 0),
		BackgroundTransparency = 1,
		Font = THEME.font,
		TextSize = 12,
		TextColor3 = THEME.cyan,
		Text = "~",
		ZIndex = 2,
	}, btn)

	local label = create("TextLabel", {
		Size = UDim2.new(1, -32, 1, 0),
		Position = UDim2.new(0, 28, 0, 0),
		BackgroundTransparency = 1,
		Font = THEME.font,
		TextSize = 12,
		TextColor3 = THEME.muted,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = name,
		ZIndex = 2,
	}, btn)

	local page = create("ScrollingFrame", {
		Name = name .. "_Page",
		Size = UDim2.new(1, 0, 1, 0),
		Position = UDim2.new(0, 0, 0, 0),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 3,
		ScrollBarImageColor3 = THEME.borderGlow,
		CanvasSize = UDim2.new(0, 0, 0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		Visible = false,
	}, ContentArea)

	create("UIPadding", {
		PaddingTop = UDim.new(0, 14),
		PaddingBottom = UDim.new(0, 16),
		PaddingLeft = UDim.new(0, 16),
		PaddingRight = UDim.new(0, 16),
	}, page)

	create("UIListLayout", {
		Padding = UDim.new(0, 12),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, page)

	local tabObj = { btn = btn, arrow = arrow, label = label, page = page, order = order }
	tabs[name] = tabObj

	btn.MouseEnter:Connect(function()
		if activeTab ~= name then
			tween(label, TWEEN.fast, { TextColor3 = THEME.textDim })
		end
	end)

	btn.MouseLeave:Connect(function()
		if activeTab ~= name then
			tween(label, TWEEN.fast, { TextColor3 = THEME.muted })
		end
	end)

	local function selectTab(instant)
		if activeTab == name and not instant then return end
		activeTab = name
		local targetY = (order - 1) * 36
		if instant then
			ActivePill.Position = UDim2.new(0, 0, 0, targetY)
		else
			tween(ActivePill, TWEEN.spring, { Position = UDim2.new(0, 0, 0, targetY) })
		end

		for tName, t in pairs(tabs) do
			local isSel = (tName == name)
			if isSel then
				t.page.Visible = true
				if not instant then
					t.page.Position = UDim2.new(0, 14, 0, 0)
					tween(t.page, TWEEN.smooth, { Position = UDim2.new(0, 0, 0, 0) })
				end
				t.arrow.Text = "->"
				tween(t.label, TWEEN.fast, { TextColor3 = THEME.text })
				tween(t.arrow, TWEEN.fast, { TextColor3 = THEME.green })
			else
				t.page.Visible = false
				t.arrow.Text = "~"
				tween(t.label, TWEEN.fast, { TextColor3 = THEME.muted })
				tween(t.arrow, TWEEN.fast, { TextColor3 = THEME.cyan })
			end
		end
	end

	btn.MouseButton1Click:Connect(function()
		selectTab(false)
	end)

	if not activeTab then
		selectTab(true)
	end

	return page
end

local function createSection(page, title, order)
	local box = create("Frame", {
		Name = title,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = THEME.card,
		LayoutOrder = order or 1,
	}, page)
	addCorner(box, 8)
	addStroke(box, THEME.border, 1)

	create("UIPadding", {
		PaddingTop = UDim.new(0, 11),
		PaddingBottom = UDim.new(0, 12),
		PaddingLeft = UDim.new(0, 12),
		PaddingRight = UDim.new(0, 12),
	}, box)

	create("UIListLayout", {
		Padding = UDim.new(0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, box)

	create("TextLabel", {
		Size = UDim2.new(1, 0, 0, 18),
		BackgroundTransparency = 1,
		Font = THEME.font,
		TextSize = 12,
		TextColor3 = THEME.cyan,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "// " .. title:lower(),
		LayoutOrder = 0,
	}, box)

	return box
end

local function setCfg(key)
	return function(v)
		if cfg[key] ~= v then
			cfg[key] = v
			if not S.loadingConfig then saveCfg(true) end
		end
	end
end

local function addToggle(sec, name, key, order)
	local row = create("TextButton", {
		Size = UDim2.new(1, 0, 0, 30),
		BackgroundColor3 = THEME.cardAlt,
		Text = "",
		AutoButtonColor = false,
		LayoutOrder = order or 1,
	}, sec)
	addCorner(row, 6)
	local rowStroke = addStroke(row, THEME.border, 1, 0.5)

	local label = create("TextLabel", {
		Size = UDim2.new(1, -64, 1, 0),
		Position = UDim2.new(0, 11, 0, 0),
		BackgroundTransparency = 1,
		Font = THEME.font,
		TextSize = 12,
		TextColor3 = THEME.textDim,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = name,
	}, row)

	local pill = create("Frame", {
		Size = UDim2.new(0, 38, 0, 18),
		Position = UDim2.new(1, -48, 0.5, -9),
		BackgroundColor3 = THEME.bg,
	}, row)
	addCorner(pill, 9)
	local pillStroke = addStroke(pill, THEME.border, 1)

	local knob = create("Frame", {
		Size = UDim2.new(0, 12, 0, 12),
		Position = UDim2.new(0, 3, 0.5, -6),
		BackgroundColor3 = THEME.muted,
	}, pill)
	addCorner(knob, 6)

	local state = cfg[key] == true
	local onChange = setCfg(key)

	row.MouseEnter:Connect(function()
		tween(row, TWEEN.fast, { BackgroundColor3 = THEME.cardHover })
		tween(rowStroke, TWEEN.fast, { Transparency = 0 })
	end)

	row.MouseLeave:Connect(function()
		tween(row, TWEEN.fast, { BackgroundColor3 = THEME.cardAlt })
		tween(rowStroke, TWEEN.fast, { Transparency = 0.5 })
	end)

	local function render(val, instant)
		state = val == true
		local targetPos = state and UDim2.new(0, 23, 0.5, -6) or UDim2.new(0, 3, 0.5, -6)
		local targetKnob = state and THEME.green or THEME.muted
		local targetPillBg = state and THEME.greenDark or THEME.bg
		local targetBorder = state and THEME.green or THEME.border
		local targetText = state and THEME.text or THEME.textDim

		if instant then
			knob.Position = targetPos
			knob.BackgroundColor3 = targetKnob
			pill.BackgroundColor3 = targetPillBg
			pillStroke.Color = targetBorder
			label.TextColor3 = targetText
		else
			tween(knob, TWEEN.spring, { Position = targetPos, BackgroundColor3 = targetKnob })
			tween(pill, TWEEN.fast, { BackgroundColor3 = targetPillBg })
			tween(pillStroke, TWEEN.fast, { Color = targetBorder })
			tween(label, TWEEN.fast, { TextColor3 = targetText })
		end
	end

	render(state, true)

	row.MouseButton1Click:Connect(function()
		local nextVal = not state
		render(nextVal, false)
		onChange(nextVal)
	end)

	local control = {
		set = function(_, v)
			render(v, false)
		end,
	}
	S.controls[key] = control
	return control
end

local function addSlider(sec, name, min, max, key, dec, order)
	dec = dec or 0
	local mult = 10 ^ dec

	local holder = create("Frame", {
		Size = UDim2.new(1, 0, 0, 46),
		BackgroundColor3 = THEME.cardAlt,
		LayoutOrder = order or 1,
	}, sec)
	addCorner(holder, 6)
	local holderStroke = addStroke(holder, THEME.border, 1, 0.5)

	create("TextLabel", {
		Size = UDim2.new(1, -80, 0, 20),
		Position = UDim2.new(0, 11, 0, 5),
		BackgroundTransparency = 1,
		Font = THEME.font,
		TextSize = 12,
		TextColor3 = THEME.text,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = name,
	}, holder)

	local valLabel = create("TextLabel", {
		Size = UDim2.new(0, 70, 0, 20),
		Position = UDim2.new(1, -81, 0, 5),
		BackgroundTransparency = 1,
		Font = THEME.font,
		TextSize = 12,
		TextColor3 = THEME.cyan,
		TextXAlignment = Enum.TextXAlignment.Right,
		Text = tostring(cfg[key]),
	}, holder)

	local track = create("TextButton", {
		Size = UDim2.new(1, -22, 0, 6),
		Position = UDim2.new(0, 11, 0, 31),
		BackgroundColor3 = THEME.bg,
		Text = "",
		AutoButtonColor = false,
	}, holder)
	addCorner(track, 3)

	local fill = create("Frame", {
		Size = UDim2.new(0, 0, 1, 0),
		BackgroundColor3 = THEME.cyan,
		BorderSizePixel = 0,
	}, track)
	addCorner(fill, 3)

	local thumb = create("Frame", {
		Size = UDim2.new(0, 10, 0, 10),
		Position = UDim2.new(1, 0, 0.5, 0),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = THEME.text,
	}, fill)
	addCorner(thumb, 5)
	addStroke(thumb, THEME.cyan, 1.5)

	local onChange = setCfg(key)

	local function formatNum(n)
		if dec == 0 then
			return tostring(math.floor(n + 0.5))
		end
		return string.format("%." .. dec .. "f", n)
	end

	local function render(val, smooth)
		val = math.clamp(val, min, max)
		val = math.floor(val * mult + 0.5) / mult
		local alpha = math.clamp((val - min) / (max - min), 0, 1)
		valLabel.Text = formatNum(val)
		if smooth then
			tween(fill, TWEEN.smooth, { Size = UDim2.new(alpha, 0, 1, 0) })
		else
			fill.Size = UDim2.new(alpha, 0, 1, 0)
		end
		return val
	end

	render(cfg[key] or min, false)

	local dragging = false
	local function updateFromInput(input)
		local rel = math.clamp((input.Position.X - track.AbsolutePosition.X) / math.max(track.AbsoluteSize.X, 1), 0, 1)
		local raw = min + (max - min) * rel
		local snapped = render(raw, false)
		onChange(snapped)
	end

	holder.MouseEnter:Connect(function()
		tween(holder, TWEEN.fast, { BackgroundColor3 = THEME.cardHover })
		tween(holderStroke, TWEEN.fast, { Transparency = 0 })
	end)

	holder.MouseLeave:Connect(function()
		if not dragging then
			tween(holder, TWEEN.fast, { BackgroundColor3 = THEME.cardAlt })
			tween(holderStroke, TWEEN.fast, { Transparency = 0.5 })
		end
	end)

	track.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			tween(thumb, TWEEN.fast, { Size = UDim2.new(0, 14, 0, 14) })
			tween(holderStroke, TWEEN.fast, { Color = THEME.cyan, Transparency = 0 })
			updateFromInput(input)
		end
	end)

	conn(UserInputService.InputChanged:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			updateFromInput(input)
		end
	end))

	conn(UserInputService.InputEnded:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) then
			dragging = false
			tween(thumb, TWEEN.fast, { Size = UDim2.new(0, 10, 0, 10) })
			tween(holderStroke, TWEEN.fast, { Color = THEME.border, Transparency = 0.5 })
			tween(holder, TWEEN.fast, { BackgroundColor3 = THEME.cardAlt })
		end
	end))

	local control = {
		set = function(_, v)
			render(v, true)
		end,
	}
	S.controls[key] = control
	return control
end

local function addKeybind(sec, name, key, order)
	local row = create("TextButton", {
		Size = UDim2.new(1, 0, 0, 32),
		BackgroundColor3 = THEME.cardAlt,
		Text = "",
		AutoButtonColor = false,
		LayoutOrder = order or 1,
	}, sec)
	addCorner(row, 6)
	local rowStroke = addStroke(row, THEME.border, 1, 0.5)

	create("TextLabel", {
		Size = UDim2.new(1, -145, 1, 0),
		Position = UDim2.new(0, 11, 0, 0),
		BackgroundTransparency = 1,
		Font = THEME.font,
		TextSize = 12,
		TextColor3 = THEME.text,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = name,
	}, row)

	local badge = create("Frame", {
		Size = UDim2.new(0, 126, 0, 22),
		Position = UDim2.new(1, -134, 0.5, -11),
		BackgroundColor3 = THEME.bg,
	}, row)
	addCorner(badge, 5)
	local badgeStroke = addStroke(badge, THEME.borderGlow, 1)

	local badgeLabel = create("TextLabel", {
		Size = UDim2.new(1, -8, 1, 0),
		Position = UDim2.new(0, 4, 0, 0),
		BackgroundTransparency = 1,
		Font = THEME.font,
		TextSize = 11,
		TextColor3 = THEME.cyan,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Text = "[ " .. tostring(cfg[key]) .. " ]",
	}, badge)

	local onChange = setCfg(key)

	local function render(val)
		badgeLabel.Text = "[ " .. tostring(val) .. " ]"
		badgeLabel.TextColor3 = THEME.cyan
		badgeStroke.Color = THEME.borderGlow
	end

	row.MouseEnter:Connect(function()
		tween(row, TWEEN.fast, { BackgroundColor3 = THEME.cardHover })
		tween(rowStroke, TWEEN.fast, { Transparency = 0 })
	end)

	row.MouseLeave:Connect(function()
		tween(row, TWEEN.fast, { BackgroundColor3 = THEME.cardAlt })
		tween(rowStroke, TWEEN.fast, { Transparency = 0.5 })
	end)

	row.MouseButton1Click:Connect(function()
		if bindingKey then return end
		bindingKey = true
		badgeLabel.Text = "[ press any key ]"
		badgeLabel.TextColor3 = THEME.yellow
		tween(badgeStroke, TWEEN.fast, { Color = THEME.yellow })

		local captureConn
		captureConn = UserInputService.InputBegan:Connect(function(input)
			if input.UserInputType ~= Enum.UserInputType.Keyboard then return end
			if input.KeyCode == Enum.KeyCode.Unknown then return end
			if captureConn then captureConn:Disconnect() end

			local newKeyName = input.KeyCode.Name
			render(newKeyName)
			onChange(newKeyName)
			FooterRight.Text = "[" .. newKeyName .. "] toggle"
			notify("UI toggle key set to " .. newKeyName, 2.5, THEME.green)

			task.defer(function()
				bindingKey = false
			end)
		end)
		conn(captureConn)
	end)

	local control = {
		set = function(_, v)
			render(v)
		end,
	}
	S.controls[key] = control
	return control
end

local function addNote(sec, text, order)
	return create("TextLabel", {
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Font = THEME.font,
		TextSize = 11,
		TextColor3 = THEME.muted,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextWrapped = true,
		Text = "# " .. text,
		LayoutOrder = order or 99,
	}, sec)
end

local function addLiveStat(sec, getText, order)
	local lbl = create("TextLabel", {
		Size = UDim2.new(1, 0, 0, 18),
		BackgroundTransparency = 1,
		Font = THEME.font,
		TextSize = 12,
		TextColor3 = THEME.text,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "> " .. getText(),
		LayoutOrder = order or 1,
	}, sec)

	task.spawn(function()
		while alive() do
			lbl.Text = "> " .. getText()
			task.wait(0.25)
		end
	end)
	return lbl
end

local function addButton(sec, text, callback, accentColor, order)
	accentColor = accentColor or THEME.cyan
	local btn = create("TextButton", {
		Size = UDim2.new(1, 0, 0, 30),
		BackgroundColor3 = THEME.cardAlt,
		Font = THEME.font,
		TextSize = 12,
		TextColor3 = accentColor,
		Text = "[ " .. text .. " ]",
		AutoButtonColor = false,
		LayoutOrder = order or 1,
	}, sec)
	addCorner(btn, 6)
	local stroke = addStroke(btn, THEME.border, 1)

	btn.MouseEnter:Connect(function()
		tween(btn, TWEEN.fast, { BackgroundColor3 = THEME.cardHover })
		tween(stroke, TWEEN.fast, { Color = accentColor })
	end)
	btn.MouseLeave:Connect(function()
		tween(btn, TWEEN.fast, { BackgroundColor3 = THEME.cardAlt })
		tween(stroke, TWEEN.fast, { Color = THEME.border })
	end)
	btn.MouseButton1Down:Connect(function()
		tween(btn, TWEEN.fast, { BackgroundColor3 = THEME.bg })
	end)
	btn.MouseButton1Up:Connect(function()
		tween(btn, TWEEN.fast, { BackgroundColor3 = THEME.cardHover })
	end)
	btn.MouseButton1Click:Connect(function()
		if callback then callback() end
	end)
	return btn
end

local function addTextbox(sec, placeholder, onChanged, order)
	local box = create("TextBox", {
		Size = UDim2.new(1, 0, 0, 30),
		BackgroundColor3 = THEME.bg,
		Font = THEME.font,
		TextSize = 12,
		TextColor3 = THEME.text,
		PlaceholderColor3 = THEME.muted,
		PlaceholderText = placeholder,
		Text = "",
		ClearTextOnFocus = false,
		TextXAlignment = Enum.TextXAlignment.Left,
		LayoutOrder = order or 1,
	}, sec)
	addCorner(box, 6)
	local stroke = addStroke(box, THEME.border, 1)

	create("UIPadding", {
		PaddingLeft = UDim.new(0, 10),
		PaddingRight = UDim.new(0, 10),
	}, box)

	box.Focused:Connect(function()
		tween(stroke, TWEEN.fast, { Color = THEME.cyan })
	end)
	box.FocusLost:Connect(function()
		tween(stroke, TWEEN.fast, { Color = THEME.border })
	end)
	box:GetPropertyChangedSignal("Text"):Connect(function()
		if onChanged then onChanged(box.Text) end
	end)
	return box
end

-- ============================================================================
-- TABS & FEATURES
-- ============================================================================

-- 1. Shooting
local shootPage = createTab("shooting", 1)
local ag = createSection(shootPage, "Auto Green & Contest", 1)
addToggle(ag, "Auto Green", "green", 1)
addNote(ag, "Hold shoot normally; releases at the exact green window.", 2)
addToggle(ag, "Contest Immunity", "noContest", 3)
addNote(ag, "Judges shot contest from the defender's farthest point in the last 0.5s.", 4)

local st = createSection(shootPage, "Live Telemetry", 2)
addLiveStat(st, function() return "Last shot: " .. S.last end, 1)
addLiveStat(st, function() return "Last result: " .. (S.grade or "-") end, 2)
addLiveStat(st, function() return "Auto releases: " .. tostring(S.shots) end, 3)

-- 2. Dribble
local dribPage = createTab("dribble", 2)
local dr = createSection(dribPage, "Handles", 1)
addToggle(dr, "Auto Ankle Breaker", "ankle", 1)
addNote(dr, "Triggers crossover when defender reaches or slides within 7.5 ft.", 2)
addToggle(dr, "No Dribble Cooldown", "noDribbleCd", 3)
addNote(dr, "Removes cooldown between crossovers and combo moves.", 4)

local ds = createSection(dribPage, "Telemetry", 2)
addLiveStat(ds, function() return "Ankles this game: " .. tostring(myStats().ank or 0) end, 1)

-- 3. Defense
local defPage = createTab("defense", 3)
local df = createSection(defPage, "Auto Defense", 1)
addToggle(df, "Auto Steal", "steal", 1)
addSlider(df, "Steal Range (ft)", 2, 6, "stealRange", 1, 2)
addToggle(df, "Auto Block", "block", 3)
addSlider(df, "Block Range (ft)", 3, 10, "blockRange", 1, 4)
addSlider(df, "Jump Before Release (ms)", 100, 500, "blockLead", 0, 5)

local hb = createSection(defPage, "Hitbox Extender", 2)
addToggle(hb, "Steal Hitbox", "stealExt", 1)
addSlider(hb, "Steal Extra Reach (ft)", 1, 8, "stealExtFt", 1, 2)
addToggle(hb, "Block Hitbox", "blockExt", 3)
addSlider(hb, "Block Extra Reach (ft)", 1, 8, "blockExtFt", 1, 4)
addLiveStat(hb, function()
	local t = myStats()
	return "Steals: " .. tostring(t.stl or 0) .. " | Blocks: " .. tostring(t.blk or 0)
end, 5)

-- 4. Farm
local farmPage = createTab("farm", 4)
local fm = createSection(farmPage, "AFK Automation", 1)
addToggle(fm, "Auto Join AFK World", "afkWorld", 1)
addToggle(fm, "Anti AFK", "antiAfk", 2)

local cl = createSection(farmPage, "Rewards & Codes", 2)
addToggle(cl, "Auto Claim Rewards", "autoClaim", 1)
addButton(cl, "Claim Rewards Now", function()
	local ok, got = pcall(claimAll)
	notify(ok and got and ("Claimed: " .. got) or "Nothing to claim", 3, THEME.green)
end, THEME.green, 2)

local codeInput = ""
addTextbox(cl, "Enter promo code...", function(t) codeInput = t end, 3)
addButton(cl, "Redeem Code", function()
	if codeInput == "" then return end
	local ok, r = pcall(Profile.call, "questFrame", "code", codeInput)
	local msg = ok and type(r) == "table" and (r.msg or (r.ok and "Code redeemed")) or "Invalid code"
	notify(tostring(msg), 3, THEME.cyan)
end, THEME.cyan, 4)

-- 5. Configs (Multi-Profile System)
local configPage = createTab("configs", 5)
local cfgStatusSec = createSection(configPage, "Active Profile", 1)
addLiveStat(cfgStatusSec, function() return "Current: " .. tostring(selectedProfile) end, 1)
addLiveStat(cfgStatusSec, function()
	local n = 0
	for _ in pairs(profileStore.profiles) do n += 1 end
	return "Saved profiles: " .. tostring(n)
end, 2)
addNote(cfgStatusSec, "All changes auto-save to the active profile in " .. PROFILE_FILE, 3)

local cfgMgrSec = createSection(configPage, "Profile Manager", 2)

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
	if name == "" or #name > 24 or name:find("[%c]") then return nil end
	return name
end

-- Custom Animated Dropdown inside Profile Manager
local dropOpen = false
local dropHeader = create("TextButton", {
	Size = UDim2.new(1, 0, 0, 30),
	BackgroundColor3 = THEME.bg,
	Text = "",
	AutoButtonColor = false,
	LayoutOrder = 1,
}, cfgMgrSec)
addCorner(dropHeader, 6)
local dropStroke = addStroke(dropHeader, THEME.border, 1)

local dropLabel = create("TextLabel", {
	Size = UDim2.new(1, -34, 1, 0),
	Position = UDim2.new(0, 10, 0, 0),
	BackgroundTransparency = 1,
	Font = THEME.font,
	TextSize = 12,
	TextColor3 = THEME.cyan,
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "Selected: " .. tostring(selectedProfile),
}, dropHeader)

local dropArrow = create("TextLabel", {
	Size = UDim2.new(0, 24, 1, 0),
	Position = UDim2.new(1, -26, 0, 0),
	BackgroundTransparency = 1,
	Font = THEME.font,
	TextSize = 12,
	TextColor3 = THEME.muted,
	Text = "v",
}, dropHeader)

local dropListFrame = create("Frame", {
	Size = UDim2.new(1, 0, 0, 0),
	BackgroundColor3 = THEME.bg,
	ClipsDescendants = true,
	Visible = false,
	LayoutOrder = 2,
}, cfgMgrSec)
addCorner(dropListFrame, 6)
addStroke(dropListFrame, THEME.border, 1)

create("UIPadding", {
	PaddingTop = UDim.new(0, 4),
	PaddingBottom = UDim.new(0, 4),
	PaddingLeft = UDim.new(0, 4),
	PaddingRight = UDim.new(0, 4),
}, dropListFrame)

create("UIListLayout", {
	Padding = UDim.new(0, 3),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, dropListFrame)

local function getDropTargetHeight(count)
	return (count * 26) + (math.max(count - 1, 0) * 3) + 8
end

local function toggleDropdown(forceState)
	if forceState ~= nil then
		dropOpen = forceState
	else
		dropOpen = not dropOpen
	end

	local count = #getProfileNames()
	local targetH = getDropTargetHeight(count)

	if dropOpen then
		dropListFrame.Visible = true
		tween(dropListFrame, TWEEN.spring, { Size = UDim2.new(1, 0, 0, targetH) })
		tween(dropArrow, TWEEN.fast, { Rotation = 180, TextColor3 = THEME.cyan })
		tween(dropStroke, TWEEN.fast, { Color = THEME.cyan })
	else
		tween(dropArrow, TWEEN.fast, { Rotation = 0, TextColor3 = THEME.muted })
		tween(dropStroke, TWEEN.fast, { Color = THEME.border })
		local closeTween = tween(dropListFrame, TWEEN.fast, { Size = UDim2.new(1, 0, 0, 0) })
		closeTween.Completed:Connect(function()
			if not dropOpen and dropListFrame then
				dropListFrame.Visible = false
			end
		end)
	end
end

local function refreshProfileList(preferred)
	local names = getProfileNames()
	if preferred and table.find(names, preferred) then
		selectedProfile = preferred
	end
	dropLabel.Text = "Selected: " .. tostring(selectedProfile)

	for _, child in ipairs(dropListFrame:GetChildren()) do
		if child:IsA("TextButton") then child:Destroy() end
	end

	for idx, name in ipairs(names) do
		local isSelected = (name == selectedProfile)
		local itemBtn = create("TextButton", {
			Size = UDim2.new(1, 0, 0, 26),
			BackgroundColor3 = isSelected and THEME.cardAlt or THEME.bg,
			Font = THEME.font,
			TextSize = 12,
			TextColor3 = isSelected and THEME.green or THEME.text,
			TextXAlignment = Enum.TextXAlignment.Left,
			Text = (isSelected and "  -> " or "     ") .. name,
			AutoButtonColor = false,
			LayoutOrder = idx,
		}, dropListFrame)
		addCorner(itemBtn, 4)

		itemBtn.MouseEnter:Connect(function()
			if not isSelected then
				tween(itemBtn, TWEEN.fast, { BackgroundColor3 = THEME.cardHover })
			end
		end)
		itemBtn.MouseLeave:Connect(function()
			if not isSelected then
				tween(itemBtn, TWEEN.fast, { BackgroundColor3 = THEME.bg })
			end
		end)

		itemBtn.MouseButton1Click:Connect(function()
			selectedProfile = name
			refreshProfileList(name)
			toggleDropdown(false)
		end)
	end

	if dropOpen then
		tween(dropListFrame, TWEEN.spring, { Size = UDim2.new(1, 0, 0, getDropTargetHeight(#names)) })
	end
end

dropHeader.MouseButton1Click:Connect(function()
	toggleDropdown()
end)

refreshProfileList(selectedProfile)

local function applyProfile(name)
	local data = profileStore.profiles[name]
	if type(data) ~= "table" then
		notify("Profile not found: " .. tostring(name), 3, THEME.red)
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
		local ctrl = S.controls[key]
		if ctrl and type(ctrl.set) == "function" then
			ctrl:set(value)
		end
	end
	S.loadingConfig = false
	saveCfg(true)
	refreshProfileList(name)
	notify("Loaded profile: " .. name, 3, THEME.green)
end

addTextbox(cfgMgrSec, "New or rename profile name...", function(v)
	profileNameInput = v
end, 3)

addButton(cfgMgrSec, "Load Selected Profile", function()
	applyProfile(selectedProfile)
end, THEME.green, 4)

addButton(cfgMgrSec, "Save as New Profile", function()
	local name = validProfileName(profileNameInput)
	if not name then
		notify("Enter a valid name (1-24 chars)", 3, THEME.yellow)
		return
	end
	if profileStore.profiles[name] then
		notify("Profile exists; use Overwrite", 3, THEME.yellow)
		return
	end
	profileStore.profiles[name] = copyCfg(cfg)
	selectedProfile = name
	profileStore.active = name
	if saveCfg(true) then
		refreshProfileList(name)
		notify("Created profile: " .. name, 3, THEME.green)
	end
end, THEME.cyan, 5)

addButton(cfgMgrSec, "Overwrite Selected Profile", function()
	if not profileStore.profiles[selectedProfile] then
		notify("Select an existing profile first", 3, THEME.yellow)
		return
	end
	profileStore.profiles[selectedProfile] = copyCfg(cfg)
	profileStore.active = selectedProfile
	if saveCfg(true) then
		notify("Overwrote profile: " .. selectedProfile, 3, THEME.cyan)
	end
end, THEME.cyan, 6)

addButton(cfgMgrSec, "Rename Selected Profile", function()
	local newName = validProfileName(profileNameInput)
	if not newName then
		notify("Enter a valid new name", 3, THEME.yellow)
		return
	end
	if newName ~= selectedProfile and profileStore.profiles[newName] then
		notify("A profile with that name already exists", 3, THEME.yellow)
		return
	end
	local oldName = selectedProfile
	profileStore.profiles[newName] = profileStore.profiles[oldName]
	if newName ~= oldName then profileStore.profiles[oldName] = nil end
	selectedProfile = newName
	profileStore.active = newName
	if saveCfg(true) then
		refreshProfileList(newName)
		notify("Renamed to: " .. newName, 3, THEME.cyan)
	end
end, THEME.yellow, 7)

addButton(cfgMgrSec, "Delete Selected Profile", function()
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
	notify("Deleted profile: " .. deleting, 3, THEME.red)
end, THEME.red, 8)

-- 6. Misc
local miscPage = createTab("misc", 6)
local miscSec = createSection(miscPage, "Session & Shell", 1)
addNote(miscSec, "MewHub v" .. VERSION .. " // ~/mew local shell", 1)
addKeybind(miscSec, "UI Toggle Keybind", "toggleKey", 2)
addNote(miscSec, "Click the keybind badge above and press any key to rebind.", 3)
addButton(miscSec, "Copy & Open Discord", function()
	joinDiscord()
	notify("Discord invite copied to clipboard", 3, THEME.cyan)
end, THEME.cyan, 4)
addButton(miscSec, "Unload MewHub", function()
	S.Unload()
end, THEME.red, 5)

-- Smooth Toggle UI visibility with configurable keybind
conn(UserInputService.InputBegan:Connect(function(input, gp)
	if gp or bindingKey then return end
	if input.UserInputType == Enum.UserInputType.Keyboard and input.KeyCode == resolveKeyCode(cfg.toggleKey) then
		setUiVisible(not uiVisible)
	end
end))

local unloading = false
function S.Unload(silent)
	if unloading then return end
	unloading = true
	if G.MewHub == S then G.MewHub = nil end
	if FX.meter ~= ownMeter then FX.meter = ownMeter end
	if Input.poll ~= ownPoll then Input.poll = ownPoll end
	if FX.flash ~= ownFlash then FX.flash = ownFlash end
	if fireClass and ownFire then fireClass.Fire = ownFire end
	setDribbleCd(false)
	for _, c in ipairs(S.conns) do pcall(function() c:Disconnect() end) end

	if silent then
		pcall(function() ScreenGui:Destroy() end)
		return
	end

	notify("Script unloaded.", 2.2, THEME.red, true)
	local closeTween = tween(MainScale, TWEEN.fast, { Scale = 0.9 })
	closeTween.Completed:Connect(function()
		if Main then Main.Visible = false end
	end)
	task.delay(2.4, function()
		pcall(function() ScreenGui:Destroy() end)
	end)
end

notify("MewHub v" .. VERSION .. " loaded — Discord invite copied", 4, THEME.green)
