--!nocheck
--[[
	AZX GROUB - Roblox Luau executor script
	Owner : AZK4-X

	Features : custom animated UI, splash overlay, Aimbot, ESP, Settings.
	Requires : an executor. The Drawing API is needed for Box / Skeleton / Tracers / Health / Name text.
	           Without Drawing, ESP falls back to Highlight outlines (the other ESP toggles are ignored).
	Menu key : RightShift by default (rebindable in Settings). Aim = hold Right Mouse Button.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local env = (getgenv and getgenv()) or _G
if env.__LIELCCS_Unload then
	pcall(env.__LIELCCS_Unload)
end

local LocalPlayer = Players.LocalPlayer
while not LocalPlayer do
	task.wait()
	LocalPlayer = Players.LocalPlayer
end

local hasDrawing = false
pcall(function()
	hasDrawing = Drawing ~= nil and Drawing.new ~= nil
end)

---------------------------------------------------------------------
-- State
---------------------------------------------------------------------

local S = {
	Aim = {
		Enabled = false,
		Lock = false, -- keep the same target until it dies, leaves, is blocked, or the aim key is released
		Fov = 150, -- pixels around the cursor
		ShowFov = true,
		Smooth = 25, -- 0 = instant snap, 95 = very slow. Uncalibrated: tune per game
		Part = "Head",
		Wall = true,
		Team = true,
		MaxDist = 1000, -- studs
		RandomInterval = 0.75, -- seconds between re-rolls while "Random" is selected
	},
	Esp = {
		Enabled = false,
		Box = true,
		Bone = false,
		Tracer = false,
		NameDist = true,
		Health = true,
		Team = true,
		MaxDist = 1500, -- studs
	},
	Ui = {
		Fps = false,
		Scale = 1,
		AnimSpeed = 1,
		MenuKey = Enum.KeyCode.RightShift,
	},
}

local Palette = {
	Bg = Color3.fromRGB(11, 11, 13),
	Panel = Color3.fromRGB(17, 17, 20),
	Row = Color3.fromRGB(25, 25, 29),
	RowHover = Color3.fromRGB(34, 34, 40),
	Off = Color3.fromRGB(52, 52, 60),
	Stroke = Color3.fromRGB(44, 44, 52),
	Text = Color3.fromRGB(240, 240, 244),
	SubText = Color3.fromRGB(150, 150, 162),
	TeamEsp = Color3.fromRGB(70, 255, 120),
}

local Accent = Color3.fromRGB(220, 20, 60)
local Presets = {
	{ "Crimson Red", Color3.fromRGB(220, 20, 60) },
	{ "Dark Red", Color3.fromRGB(139, 0, 0) },
	{ "Blood Accent", Color3.fromRGB(185, 10, 25) },
	{ "Ember", Color3.fromRGB(255, 80, 40) },
	{ "Rose", Color3.fromRGB(255, 70, 130) },
	{ "Liquid Glass", Color3.fromRGB(225, 235, 245), "Liquid Glass" },
}

---------------------------------------------------------------------
-- Core helpers
---------------------------------------------------------------------

local connections = {}
local unloaded = false

local function connect(signal, fn)
	local c = signal:Connect(fn)
	table.insert(connections, c)
	return c
end

local function tween(inst, props, duration, style, direction)
	local info = TweenInfo.new(
		(duration or 0.2) / math.max(S.Ui.AnimSpeed, 0.1),
		style or Enum.EasingStyle.Quint,
		direction or Enum.EasingDirection.Out
	)
	local t = TweenService:Create(inst, info, props)
	t:Play()
	return t
end

local function new(class, props, parent)
	local o = Instance.new(class)
	for k, v in pairs(props) do
		o[k] = v
	end
	o.Parent = parent
	return o
end

local function corner(parent, radius)
	return new("UICorner", { CornerRadius = UDim.new(0, radius) }, parent)
end

local function stroke(parent, color, thickness, transparency)
	return new("UIStroke", {
		Color = color,
		Thickness = thickness or 1,
		Transparency = transparency or 0,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, parent)
end

local accentCallbacks = {}

local function onAccent(fn)
	table.insert(accentCallbacks, fn)
	fn(Accent, true)
end

local function bindAccent(inst, prop)
	onAccent(function(color, instant)
		if instant then
			inst[prop] = color
		else
			tween(inst, { [prop] = color }, 0.3)
		end
	end)
end

local function setAccent(color)
	Accent = color
	for _, fn in ipairs(accentCallbacks) do
		fn(color, false)
	end
end

-- "Liquid Glass" theme: registered panels get a translucent, frosted look with a soft
-- white-tinted edge instead of their normal opaque background.
local glassSurfaces = {}
local themeMode = "Solid"

local function registerGlass(inst, glassTransparency)
	local normalTransparency = inst.BackgroundTransparency
	local edge = stroke(inst, Color3.new(1, 1, 1), 1, 1)
	new("UIGradient", {
		Rotation = 95,
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.15),
			NumberSequenceKeypoint.new(0.5, 0.65),
			NumberSequenceKeypoint.new(1, 0.15),
		}),
	}, edge)
	table.insert(glassSurfaces, {
		inst = inst,
		edge = edge,
		normalTransparency = normalTransparency,
		glassTransparency = glassTransparency,
	})
end

local function setThemeMode(mode, instant)
	mode = (mode == "Liquid Glass") and "Liquid Glass" or "Solid"
	themeMode = mode
	local glass = (mode == "Liquid Glass")
	for _, surface in ipairs(glassSurfaces) do
		local targetBg = glass and surface.glassTransparency or surface.normalTransparency
		local targetEdge = glass and 0.15 or 1
		if instant then
			surface.inst.BackgroundTransparency = targetBg
			surface.edge.Transparency = targetEdge
		else
			tween(surface.inst, { BackgroundTransparency = targetBg }, 0.35)
			tween(surface.edge, { Transparency = targetEdge }, 0.35)
		end
	end
end

local function getGuiParent()
	local ok, hidden = pcall(function()
		return gethui and gethui()
	end)
	if ok and hidden then
		return hidden
	end
	local okCore, core = pcall(function()
		local cg = game:GetService("CoreGui")
		local probe = Instance.new("Folder")
		probe.Parent = cg
		probe:Destroy()
		return cg
	end)
	if okCore and core then
		return core
	end
	return LocalPlayer:WaitForChild("PlayerGui")
end

local gui = new("ScreenGui", {
	Name = "LIELCCS",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	DisplayOrder = 999,
}, nil)
gui.Parent = getGuiParent()

---------------------------------------------------------------------
-- Logo (built from instances, no external assets)
---------------------------------------------------------------------

local LOGO_URL = "https://cdn.phototourl.com/anon/2026-12-07-cd8581dc-c6d9-42ea-a289-16e0f5f1b736.png"
local LOGO_FILE = "azx_groub_logo.png"
local LOGO_TAG = "[AZX GROUB] "
local logoAsset = nil
local logoWarnedUnloaded = false
local logoByHolder = {}
local logoReported = false
local logoTargets = {}

local function hexPrefix(data)
	local bytes = {}
	for i = 1, math.min(8, #data) do
		bytes[i] = string.format("%02X", data:byte(i))
	end
	return table.concat(bytes, " ")
end

local function isImageData(data)
	if type(data) ~= "string" or #data < 8 then
		return false
	end
	return data:sub(1, 4) == "\137PNG" or data:sub(1, 3) == "\255\216\255"
end

-- Returns body, or nil plus a description of every failed attempt.
local function httpGet(url)
	local errors = {}
	local ok, body = pcall(function()
		return game:HttpGet(url)
	end)
	if ok and type(body) == "string" and #body > 0 then
		return body
	end
	table.insert(errors, "game:HttpGet -> " .. tostring(ok and "empty response" or body))
	local req = (syn and syn.request) or http_request or request
	if req then
		local ok2, res = pcall(req, { Url = url, Method = "GET" })
		if ok2 and type(res) == "table" and type(res.Body) == "string" and #res.Body > 0
			and (res.StatusCode == nil or res.StatusCode == 200) then
			return res.Body
		end
		table.insert(errors, "request -> " .. tostring(ok2 and ("HTTP " .. tostring(res and res.StatusCode)) or res))
	else
		table.insert(errors, "no request/http_request function")
	end
	return nil, table.concat(errors, " | ")
end

-- Downloads the logo (fresh every run, cached copy only as a fallback) and returns a loadable
-- asset string, or nil plus the exact reason it failed.
local function prepareLogoAsset()
	local getAsset = getcustomasset or getsynasset
	if type(getAsset) ~= "function" then
		return nil, "getcustomasset / getsynasset is not available in this executor"
	end
	if type(writefile) ~= "function" then
		return nil, "writefile is not available in this executor"
	end

	local data, httpErr = httpGet(LOGO_URL)
	if data and not isImageData(data) then
		httpErr = "downloaded data is not PNG/JPEG (first bytes: " .. hexPrefix(data) .. "); Roblox cannot display WebP/HTML"
		data = nil
	end

	if data then
		local okWrite, errWrite = pcall(writefile, LOGO_FILE, data)
		if not okWrite then
			return nil, "writefile error: " .. tostring(errWrite)
		end
	else
		local usable = false
		if type(isfile) == "function" and type(readfile) == "function" then
			local okHas, has = pcall(isfile, LOGO_FILE)
			if okHas and has then
				local okRead, cached = pcall(readfile, LOGO_FILE)
				usable = okRead and isImageData(cached)
			end
		end
		if not usable then
			return nil, "HttpGet failed: " .. tostring(httpErr)
		end
		warn(LOGO_TAG .. "Logo download failed (" .. tostring(httpErr) .. "), using cached " .. LOGO_FILE)
	end

	local okAsset, asset = pcall(getAsset, LOGO_FILE)
	if not okAsset then
		return nil, "getcustomasset error: " .. tostring(asset)
	end
	if type(asset) ~= "string" or asset == "" then
		return nil, "getcustomasset returned " .. typeof(asset) .. " instead of an asset string"
	end
	return asset
end

local function setPlaceholderVisible(target, visible)
	for _, piece in ipairs(target.pieces) do
		piece.Visible = visible
	end
end

-- True when the instance and all its ancestors up to the ScreenGui are visible.
local function isShown(inst)
	local node = inst
	while node and node ~= gui do
		if node:IsA("GuiObject") and not node.Visible then
			return false
		end
		node = node.Parent
	end
	return true
end

local function showLogoImage(target)
	target.image.Image = logoAsset
	target.image.ImageTransparency = 0
	target.image.ScaleType = Enum.ScaleType.Fit
	target.image.ZIndex = 5
	target.image.Visible = true
	setPlaceholderVisible(target, false) -- hide the old diamond / "A"
end

local function applyLogoImage(target)
	if not logoAsset or target.applied or not target.image.Parent then
		return
	end
	target.applied = true
	showLogoImage(target)
	task.spawn(function()
		local waited = 0
		while target.image.Parent and not target.image.IsLoaded and waited < 4 do
			task.wait(0.1)
			waited = waited + 0.1
		end
		if not target.image.Parent then
			return
		end
		if target.image.IsLoaded then
			if not logoReported then
				logoReported = true
				print(LOGO_TAG .. "Logo loaded")
			end
		elseif isShown(target.image) then
			-- Only a visible ImageLabel that still has not loaded counts as a real failure.
			warn(LOGO_TAG .. "Logo load failed: ImageLabel could not load asset '" .. tostring(logoAsset) .. "' within 4s (showing fallback logo)")
			target.image.Image = ""
			setPlaceholderVisible(target, true)
		elseif not logoWarnedUnloaded then
			-- Hidden GUIs (e.g. the floating button while the menu is open) may not report IsLoaded. Keep the image.
			logoWarnedUnloaded = true
			print(LOGO_TAG .. "Logo on a hidden element is not verified yet; it is re-applied when the element is shown")
		end
	end)
end

-- Re-applies the custom logo to one logo container (used when a hidden element becomes visible).
local function refreshLogo(holder)
	local target = logoByHolder[holder]
	if not target or not logoAsset or not target.image.Parent then
		return
	end
	target.applied = true
	target.image.Image = ""
	showLogoImage(target)
end

local function makeLogo(parent, size, position, anchor)
	local holder = new("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(size, size),
		Position = position or UDim2.new(),
		AnchorPoint = anchor or Vector2.new(0, 0),
	}, parent)
	-- Fallback logo (hidden as soon as the custom image is available)
	local diamond = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.72, 0.72),
		Rotation = 45,
		BorderSizePixel = 0,
		BackgroundColor3 = Accent,
		ZIndex = 1,
	}, holder)
	corner(diamond, math.max(2, math.floor(size * 0.1)))
	bindAccent(diamond, "BackgroundColor3")
	local inner = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.5, 0.5),
		Rotation = 45,
		BorderSizePixel = 0,
		BackgroundColor3 = Color3.fromRGB(8, 8, 10),
		ZIndex = 1,
	}, holder)
	corner(inner, math.max(2, math.floor(size * 0.07)))
	local letter = new("TextLabel", {
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Text = "A",
		Font = Enum.Font.GothamBlack,
		TextSize = math.max(10, math.floor(size * 0.38)),
		TextColor3 = Color3.new(1, 1, 1),
		ZIndex = 1,
	}, holder)
	-- Custom logo: always above the placeholder
	local image = new("ImageLabel", {
		Name = "LogoImage",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		Image = "",
		ImageTransparency = 0,
		ScaleType = Enum.ScaleType.Fit,
		ZIndex = 5,
	}, holder)
	local target = { image = image, applied = false, pieces = { diamond, inner, letter } }
	table.insert(logoTargets, target)
	logoByHolder[holder] = target
	applyLogoImage(target)
	return holder
end

task.spawn(function()
	local ok, asset, err = pcall(prepareLogoAsset)
	if not ok then
		err = asset
		asset = nil
	end
	if not asset then
		warn(LOGO_TAG .. "Logo load failed: " .. tostring(err))
		return
	end
	print(LOGO_TAG .. "Logo downloaded, asset created: " .. asset)
	logoAsset = asset
	for _, target in ipairs(logoTargets) do
		applyLogoImage(target)
	end
end)

---------------------------------------------------------------------
-- UI components
---------------------------------------------------------------------

local activeSliderSetter = nil

-- Maps a config key ("Aim.Fov", "Esp.Box", ...) to {get, set} so Save/Load/Export/Import
-- can read and re-apply every UI control's value without touching S directly.
local ConfigRegistry = {}
local function registerConfig(key, get, set)
	if key then
		ConfigRegistry[key] = { get = get, set = set }
	end
end

local function makePage(scrolling)
	return { frame = scrolling, order = 0 }
end

local function nextOrder(page)
	page.order = page.order + 1
	return page.order
end

local function makeRow(page, height)
	local row = new("Frame", {
		Size = UDim2.new(1, 0, 0, height),
		BackgroundColor3 = Palette.Row,
		BorderSizePixel = 0,
		LayoutOrder = nextOrder(page),
	}, page.frame)
	corner(row, 8)
	stroke(row, Palette.Stroke, 1, 0.5)
	connect(row.MouseEnter, function()
		tween(row, { BackgroundColor3 = Palette.RowHover }, 0.15)
	end)
	connect(row.MouseLeave, function()
		tween(row, { BackgroundColor3 = Palette.Row }, 0.15)
	end)
	return row
end

local function rowLabel(row, text, widthOffset)
	return new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(14, 0),
		Size = UDim2.new(1, -(widthOffset or 80), 0, 40),
		Text = text,
		Font = Enum.Font.GothamMedium,
		TextSize = 14,
		TextColor3 = Palette.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, row)
end

local function addSection(page, text)
	local label = new("TextLabel", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 22),
		Text = string.upper(text),
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = Accent,
		TextXAlignment = Enum.TextXAlignment.Left,
		LayoutOrder = nextOrder(page),
	}, page.frame)
	bindAccent(label, "TextColor3")
	return label
end

local function addToggle(page, label, default, callback, key)
	local row = makeRow(page, 40)
	rowLabel(row, label)
	local track = new("Frame", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -14, 0.5, 0),
		Size = UDim2.fromOffset(40, 20),
		BackgroundColor3 = Palette.Off,
		BorderSizePixel = 0,
	}, row)
	corner(track, 10)
	local knob = new("Frame", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 3, 0.5, 0),
		Size = UDim2.fromOffset(14, 14),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0,
	}, track)
	corner(knob, 7)

	local state = default and true or false
	local function apply(instant)
		local trackColor = state and Accent or Palette.Off
		local knobPos = state and UDim2.new(1, -17, 0.5, 0) or UDim2.new(0, 3, 0.5, 0)
		if instant then
			track.BackgroundColor3 = trackColor
			knob.Position = knobPos
		else
			tween(track, { BackgroundColor3 = trackColor }, 0.2)
			tween(knob, { Position = knobPos }, 0.2, Enum.EasingStyle.Back)
		end
	end
	apply(true)
	onAccent(function(_, instant)
		if state then
			if instant then
				track.BackgroundColor3 = Accent
			else
				tween(track, { BackgroundColor3 = Accent }, 0.3)
			end
		end
	end)

	registerConfig(key, function()
		return state
	end, function(v)
		state = v and true or false
		apply(false)
		callback(state)
	end)

	local button = new("TextButton", {
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Text = "",
		AutoButtonColor = false,
	}, row)
	connect(button.MouseButton1Click, function()
		state = not state
		apply(false)
		callback(state)
	end)
end

local function formatValue(v, step)
	if step >= 1 then
		return string.format("%d", math.floor(v + 0.5))
	end
	return string.format("%.2f", v)
end

local function addSlider(page, label, minValue, maxValue, default, step, suffix, callback, key)
	local row = makeRow(page, 54)
	rowLabel(row, label, 100).Size = UDim2.new(1, -100, 0, 34)
	local valueLabel = new("TextLabel", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -14, 0, 0),
		Size = UDim2.fromOffset(80, 34),
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = Accent,
		TextXAlignment = Enum.TextXAlignment.Right,
	}, row)
	bindAccent(valueLabel, "TextColor3")

	local track = new("Frame", {
		Position = UDim2.new(0, 14, 0, 37),
		Size = UDim2.new(1, -28, 0, 6),
		BackgroundColor3 = Palette.Off,
		BorderSizePixel = 0,
	}, row)
	corner(track, 3)
	local fill = new("Frame", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = Accent,
		BorderSizePixel = 0,
	}, track)
	corner(fill, 3)
	bindAccent(fill, "BackgroundColor3")
	local knob = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.fromOffset(12, 12),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0,
	}, fill)
	corner(knob, 6)

	local value = default
	local function set(v, silent)
		v = math.clamp(math.floor(v / step + 0.5) * step, minValue, maxValue)
		value = v
		local frac = (v - minValue) / (maxValue - minValue)
		tween(fill, { Size = UDim2.fromScale(frac, 1) }, 0.08)
		valueLabel.Text = formatValue(v, step) .. (suffix or "")
		if not silent then
			callback(v)
		end
	end
	do
		local frac = (default - minValue) / (maxValue - minValue)
		fill.Size = UDim2.fromScale(frac, 1)
		valueLabel.Text = formatValue(default, step) .. (suffix or "")
	end

	local hit = new("TextButton", {
		BackgroundTransparency = 1,
		Position = UDim2.new(0, 14, 0, 28),
		Size = UDim2.new(1, -28, 0, 24),
		Text = "",
		AutoButtonColor = false,
	}, row)
	local function fromX(x)
		local width = track.AbsoluteSize.X
		if width <= 0 then
			return
		end
		local frac = math.clamp((x - track.AbsolutePosition.X) / width, 0, 1)
		set(minValue + (maxValue - minValue) * frac)
	end
	connect(hit.InputBegan, function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			activeSliderSetter = fromX
			fromX(input.Position.X)
		end
	end)

	local function get()
		return value
	end
	registerConfig(key, get, function(v)
		set(v, false)
	end)

	return { Set = set, Get = get }
end

local function addDropdown(page, label, options, default, callback, key)
	local collapsed = 40
	local row = makeRow(page, collapsed)
	row.ClipsDescendants = true
	rowLabel(row, label, 160)
	local current = new("TextLabel", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -36, 0, 0),
		Size = UDim2.fromOffset(140, 40),
		Text = default,
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = Accent,
		TextXAlignment = Enum.TextXAlignment.Right,
	}, row)
	bindAccent(current, "TextColor3")
	local chevron = new("TextLabel", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -12, 0, 0),
		Size = UDim2.fromOffset(18, 40),
		Text = ">",
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextColor3 = Palette.SubText,
	}, row)

	local open = false
	local expanded = collapsed + #options * 30 + 8
	local function setOpen(v)
		open = v
		tween(row, { Size = UDim2.new(1, 0, 0, open and expanded or collapsed) }, 0.25)
		tween(chevron, { Rotation = open and 90 or 0 }, 0.25)
	end

	for i, option in ipairs(options) do
		local item = new("TextButton", {
			Position = UDim2.new(0, 8, 0, collapsed + (i - 1) * 30),
			Size = UDim2.new(1, -16, 0, 26),
			BackgroundColor3 = Palette.RowHover,
			BackgroundTransparency = 0.4,
			BorderSizePixel = 0,
			Text = option,
			Font = Enum.Font.GothamMedium,
			TextSize = 13,
			TextColor3 = Palette.Text,
			AutoButtonColor = false,
		}, row)
		corner(item, 6)
		connect(item.MouseEnter, function()
			tween(item, { BackgroundTransparency = 0 }, 0.12)
		end)
		connect(item.MouseLeave, function()
			tween(item, { BackgroundTransparency = 0.4 }, 0.12)
		end)
		connect(item.MouseButton1Click, function()
			current.Text = option
			setOpen(false)
			callback(option)
		end)
	end

	local header = new("TextButton", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, collapsed),
		Text = "",
		AutoButtonColor = false,
	}, row)
	connect(header.MouseButton1Click, function()
		setOpen(not open)
	end)

	registerConfig(key, function()
		return current.Text
	end, function(v)
		for _, option in ipairs(options) do
			if option == v then
				current.Text = option
				callback(option)
				break
			end
		end
	end)
end

local function addButton(page, label, buttonText, callback)
	local row = makeRow(page, 40)
	rowLabel(row, label, 130)
	local button = new("TextButton", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -10, 0.5, 0),
		Size = UDim2.fromOffset(100, 26),
		BackgroundColor3 = Accent,
		BorderSizePixel = 0,
		Text = buttonText,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = Color3.new(1, 1, 1),
		AutoButtonColor = false,
	}, row)
	corner(button, 6)
	bindAccent(button, "BackgroundColor3")
	connect(button.MouseEnter, function()
		tween(button, { Size = UDim2.fromOffset(106, 28) }, 0.12)
	end)
	connect(button.MouseLeave, function()
		tween(button, { Size = UDim2.fromOffset(100, 26) }, 0.12)
	end)
	connect(button.MouseButton1Click, callback)
	return button
end

local function addInfoRow(page, label, value)
	local row = makeRow(page, 32)
	rowLabel(row, label, 160).Size = UDim2.new(1, -160, 0, 32)
	local valueLabel = new("TextLabel", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -14, 0, 0),
		Size = UDim2.fromOffset(150, 32),
		Text = value,
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = Accent,
		TextXAlignment = Enum.TextXAlignment.Right,
	}, row)
	bindAccent(valueLabel, "TextColor3")
	return valueLabel
end

---------------------------------------------------------------------
-- Main window
---------------------------------------------------------------------

---------------------------------------------------------------------
-- Toast notifications and Discord invite
---------------------------------------------------------------------

local HttpService = game:GetService("HttpService")
local DISCORD_INVITE_CODE = "cpeWTPMRpq"
local DISCORD_INVITE_URL = "https://discord.gg/" .. DISCORD_INVITE_CODE

local activeToast = nil

local function notify(text)
	if unloaded then
		return
	end
	if activeToast and activeToast.Parent then
		local old = activeToast
		tween(old, { GroupTransparency = 1 }, 0.15)
		task.delay(0.2, function()
			old:Destroy()
		end)
	end
	local toast = new("CanvasGroup", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -10),
		Size = UDim2.fromOffset(340, 46),
		BackgroundColor3 = Palette.Panel,
		BorderSizePixel = 0,
		GroupTransparency = 1,
		ZIndex = 100,
	}, gui)
	corner(toast, 10)
	stroke(toast, Accent, 1.5, 0.2)
	new("Frame", {
		Size = UDim2.new(0, 4, 1, 0),
		BackgroundColor3 = Accent,
		BorderSizePixel = 0,
	}, toast)
	new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(16, 0),
		Size = UDim2.new(1, -24, 1, 0),
		Text = text,
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = Palette.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextWrapped = true,
	}, toast)
	activeToast = toast
	tween(toast, { GroupTransparency = 0, Position = UDim2.new(0.5, 0, 1, -40) }, 0.4, Enum.EasingStyle.Back)
	task.delay(2.6, function()
		if toast.Parent then
			tween(toast, { GroupTransparency = 1, Position = UDim2.new(0.5, 0, 1, -20) }, 0.35)
			task.delay(0.45 / math.max(S.Ui.AnimSpeed, 0.1), function()
				if toast.Parent then
					toast:Destroy()
				end
			end)
		end
	end)
end

local function joinDiscord()
	local copied = false
	local clip = setclipboard or toclipboard or (syn and syn.write_clipboard)
	if clip then
		copied = pcall(clip, DISCORD_INVITE_URL)
	end

	-- Ask a locally running Discord client to open the invite (only works if the executor exposes http requests)
	task.spawn(function()
		local req = (syn and syn.request) or http_request or request
		if not req then
			return
		end
		pcall(req, {
			Url = "http://127.0.0.1:6463/rpc?v=1",
			Method = "POST",
			Headers = { ["Content-Type"] = "application/json", ["Origin"] = "https://discord.com" },
			Body = HttpService:JSONEncode({
				cmd = "INVITE_BROWSER",
				args = { code = DISCORD_INVITE_CODE },
				nonce = HttpService:GenerateGUID(false),
			}),
		})
	end)

	if copied then
		notify("Discord invite link copied!")
	else
		notify("Clipboard unavailable. Invite: " .. DISCORD_INVITE_URL)
	end
end

local holder = new("Frame", {
	Name = "Holder",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(590, 410),
	BackgroundTransparency = 1,
	Visible = false,
}, gui)
local holderScale = new("UIScale", { Scale = S.Ui.Scale }, holder)

local shadow = new("Frame", {
	Position = UDim2.fromOffset(-14, -8),
	Size = UDim2.new(1, 28, 1, 28),
	BackgroundColor3 = Color3.new(0, 0, 0),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
}, holder)
corner(shadow, 20)

local window = new("CanvasGroup", {
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = Palette.Bg,
	BorderSizePixel = 0,
	GroupTransparency = 1,
}, holder)
corner(window, 12)
local windowStroke = stroke(window, Accent, 1.5, 0.35)
bindAccent(windowStroke, "Color")
registerGlass(window, 0.35)

-- Title bar
local titleBar = new("Frame", {
	Size = UDim2.new(1, 0, 0, 46),
	BackgroundColor3 = Palette.Panel,
	BorderSizePixel = 0,
}, window)
registerGlass(titleBar, 0.25)
makeLogo(titleBar, 34, UDim2.fromOffset(10, 6))
new("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(50, 5),
	Size = UDim2.fromOffset(200, 22),
	Text = "AZX GROUB",
	Font = Enum.Font.GothamBlack,
	TextSize = 18,
	TextColor3 = Palette.Text,
	TextXAlignment = Enum.TextXAlignment.Left,
}, titleBar)
new("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(50, 26),
	Size = UDim2.fromOffset(200, 14),
	Text = "PREMIUM EDITION  |  v1.0",
	Font = Enum.Font.GothamMedium,
	TextSize = 10,
	TextColor3 = Palette.SubText,
	TextXAlignment = Enum.TextXAlignment.Left,
}, titleBar)
local titleLine = new("Frame", {
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.fromScale(0, 1),
	Size = UDim2.new(1, 0, 0, 2),
	BackgroundColor3 = Accent,
	BorderSizePixel = 0,
}, titleBar)
bindAccent(titleLine, "BackgroundColor3")
new("UIGradient", {
	Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(1, 0.9),
	}),
}, titleLine)

local minimizeButton = new("TextButton", {
	AnchorPoint = Vector2.new(1, 0.5),
	Position = UDim2.new(1, -12, 0.5, 0),
	Size = UDim2.fromOffset(30, 26),
	BackgroundColor3 = Palette.Row,
	BorderSizePixel = 0,
	Text = "-",
	Font = Enum.Font.GothamBlack,
	TextSize = 18,
	TextColor3 = Palette.Text,
	AutoButtonColor = false,
}, titleBar)
corner(minimizeButton, 6)
connect(minimizeButton.MouseEnter, function()
	tween(minimizeButton, { BackgroundColor3 = Accent }, 0.15)
end)
connect(minimizeButton.MouseLeave, function()
	tween(minimizeButton, { BackgroundColor3 = Palette.Row }, 0.15)
end)

-- Sidebar
local sidebar = new("Frame", {
	Position = UDim2.fromOffset(0, 46),
	Size = UDim2.new(0, 150, 1, -46),
	BackgroundColor3 = Palette.Panel,
	BorderSizePixel = 0,
}, window)
registerGlass(sidebar, 0.25)
new("UIPadding", { PaddingTop = UDim.new(0, 12), PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }, sidebar)
new("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, sidebar)
new("Frame", {
	Position = UDim2.fromOffset(150, 46),
	Size = UDim2.new(0, 1, 1, -46),
	BackgroundColor3 = Palette.Stroke,
	BorderSizePixel = 0,
}, window)

local content = new("Frame", {
	Position = UDim2.fromOffset(151, 46),
	Size = UDim2.new(1, -151, 1, -46),
	BackgroundTransparency = 1,
	ClipsDescendants = true,
}, window)

local tabs = {}
local activeTab = nil

local function selectTab(tab, instant)
	if activeTab == tab then
		return
	end
	local old = activeTab
	activeTab = tab
	for _, t in ipairs(tabs) do
		local on = (t == tab)
		tween(t.button, { BackgroundTransparency = on and 0 or 1 }, 0.2)
		tween(t.label, { TextColor3 = on and Palette.Text or Palette.SubText }, 0.2)
		tween(t.indicator, {
			BackgroundTransparency = on and 0 or 1,
			Size = on and UDim2.fromOffset(3, 18) or UDim2.fromOffset(3, 6),
		}, 0.2)
	end
	if old then
		tween(old.page, { GroupTransparency = 1 }, 0.15)
		task.delay(0.17 / math.max(S.Ui.AnimSpeed, 0.1), function()
			if activeTab ~= old and old.page.Parent then
				old.page.Visible = false
			end
		end)
	end
	tab.page.Visible = true
	if instant then
		tab.page.GroupTransparency = 0
		tab.page.Position = UDim2.fromOffset(0, 0)
	else
		tab.page.GroupTransparency = 1
		tab.page.Position = UDim2.fromOffset(0, 14)
		tween(tab.page, { GroupTransparency = 0, Position = UDim2.fromOffset(0, 0) }, 0.3)
	end
end

local function createTab(name, order)
	local button = new("TextButton", {
		Size = UDim2.new(1, 0, 0, 38),
		BackgroundColor3 = Palette.Row,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = false,
		LayoutOrder = order,
	}, sidebar)
	corner(button, 8)
	local indicator = new("Frame", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 4, 0.5, 0),
		Size = UDim2.fromOffset(3, 6),
		BackgroundColor3 = Accent,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
	}, button)
	corner(indicator, 2)
	bindAccent(indicator, "BackgroundColor3")
	local label = new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(18, 0),
		Size = UDim2.new(1, -18, 1, 0),
		Text = name,
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextColor3 = Palette.SubText,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, button)

	local pageGroup = new("CanvasGroup", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Visible = false,
	}, content)
	local scrolling = new("ScrollingFrame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 3,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
	}, pageGroup)
	bindAccent(scrolling, "ScrollBarImageColor3")
	new("UIPadding", {
		PaddingTop = UDim.new(0, 12),
		PaddingBottom = UDim.new(0, 12),
		PaddingLeft = UDim.new(0, 12),
		PaddingRight = UDim.new(0, 16),
	}, scrolling)
	new("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }, scrolling)

	local tab = { name = name, button = button, label = label, indicator = indicator, page = pageGroup, content = makePage(scrolling) }
	table.insert(tabs, tab)
	connect(button.MouseButton1Click, function()
		selectTab(tab, false)
	end)
	connect(button.MouseEnter, function()
		if activeTab ~= tab then
			tween(label, { TextColor3 = Palette.Text }, 0.15)
		end
	end)
	connect(button.MouseLeave, function()
		if activeTab ~= tab then
			tween(label, { TextColor3 = Palette.SubText }, 0.15)
		end
	end)
	return tab
end

local aimTab = createTab("Aimbot", 1)
local espTab = createTab("ESP", 2)
local settingsTab = createTab("Settings", 3)

-- Sidebar footer
new("TextLabel", {
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.new(0, 0, 1, -8),
	Size = UDim2.new(1, 0, 0, 14),
	BackgroundTransparency = 1,
	Text = "by AZK4-X",
	Font = Enum.Font.GothamMedium,
	TextSize = 10,
	TextColor3 = Palette.SubText,
	ZIndex = 2,
}, sidebar).LayoutOrder = 99

---------------------------------------------------------------------
-- Overlay widgets: FOV circle, FPS counter, floating toggle
---------------------------------------------------------------------

local fovCircle = new("Frame", {
	AnchorPoint = Vector2.new(0.5, 0.5),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Size = UDim2.fromOffset(S.Aim.Fov * 2, S.Aim.Fov * 2),
	Visible = false,
}, gui)
corner(fovCircle, 1000)
local fovStroke = stroke(fovCircle, Accent, 1.5, 0.2)
bindAccent(fovStroke, "Color")

local fpsOverlay = new("Frame", {
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -14, 0, 14),
	Size = UDim2.fromOffset(86, 26),
	BackgroundColor3 = Palette.Bg,
	BackgroundTransparency = 0.15,
	BorderSizePixel = 0,
	Visible = false,
}, gui)
corner(fpsOverlay, 8)
local fpsOverlayStroke = stroke(fpsOverlay, Accent, 1, 0.3)
bindAccent(fpsOverlayStroke, "Color")
registerGlass(fpsOverlay, 0.45)
local fpsOverlayLabel = new("TextLabel", {
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	Text = "FPS 60",
	Font = Enum.Font.GothamBold,
	TextSize = 13,
	TextColor3 = Palette.Text,
}, fpsOverlay)

local floatButton = new("CanvasGroup", {
	Position = UDim2.fromOffset(18, 18),
	Size = UDim2.fromOffset(52, 52),
	BackgroundColor3 = Palette.Bg,
	BorderSizePixel = 0,
	GroupTransparency = 1,
	Visible = false,
}, gui)
corner(floatButton, 14)
local floatStroke = stroke(floatButton, Accent, 1.5, 0.2)
bindAccent(floatStroke, "Color")
registerGlass(floatButton, 0.3)
local floatScale = new("UIScale", { Scale = 1 }, floatButton)
local floatLogo = makeLogo(floatButton, 40, UDim2.fromOffset(6, 6))
local floatClick = new("TextButton", {
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	Text = "",
	AutoButtonColor = false,
}, floatButton)
connect(floatClick.MouseEnter, function()
	tween(floatScale, { Scale = 1.1 }, 0.15)
end)
connect(floatClick.MouseLeave, function()
	tween(floatScale, { Scale = 1 }, 0.15)
end)

---------------------------------------------------------------------
-- Menu visibility, dragging
---------------------------------------------------------------------

local menuVisible = false
local ready = false

local function setMenuVisible(visible)
	if visible == menuVisible then
		return
	end
	menuVisible = visible
	if visible then
		holder.Visible = true
		window.Position = UDim2.fromOffset(0, 22)
		tween(window, { GroupTransparency = 0, Position = UDim2.fromOffset(0, 0) }, 0.4)
		tween(shadow, { BackgroundTransparency = 0.65 }, 0.4)
		tween(floatButton, { GroupTransparency = 1 }, 0.2)
		task.delay(0.22 / math.max(S.Ui.AnimSpeed, 0.1), function()
			if menuVisible then
				floatButton.Visible = false
			end
		end)
	else
		tween(window, { GroupTransparency = 1, Position = UDim2.fromOffset(0, 16) }, 0.28)
		tween(shadow, { BackgroundTransparency = 1 }, 0.28)
		task.delay(0.3 / math.max(S.Ui.AnimSpeed, 0.1), function()
			if not menuVisible then
				holder.Visible = false
			end
		end)
		floatButton.Visible = true
		refreshLogo(floatLogo)
		floatScale.Scale = 0.7
		tween(floatButton, { GroupTransparency = 0 }, 0.3)
		tween(floatScale, { Scale = 1 }, 0.4, Enum.EasingStyle.Back)
	end
end

connect(minimizeButton.MouseButton1Click, function()
	setMenuVisible(false)
end)
connect(floatClick.MouseButton1Click, function()
	setMenuVisible(true)
end)

do
	local dragging = false
	local dragStart, startPos
	connect(titleBar.InputBegan, function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			dragStart = input.Position
			startPos = holder.Position
			local c
			c = input.Changed:Connect(function()
				if input.UserInputState == Enum.UserInputState.End then
					dragging = false
					c:Disconnect()
				end
			end)
		end
	end)
	connect(UserInputService.InputChanged, function(input)
		if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
			if dragging then
				local delta = (input.Position - dragStart) / holderScale.Scale
				holder.Position = UDim2.new(
					startPos.X.Scale, startPos.X.Offset + delta.X,
					startPos.Y.Scale, startPos.Y.Offset + delta.Y
				)
			end
			if activeSliderSetter then
				activeSliderSetter(input.Position.X)
			end
		end
	end)
	connect(UserInputService.InputEnded, function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			activeSliderSetter = nil
		end
	end)
end

---------------------------------------------------------------------
-- Aimbot tab
---------------------------------------------------------------------

local aimPage = aimTab.content
addSection(aimPage, "Targeting")
addToggle(aimPage, "Enable Aimbot", S.Aim.Enabled, function(v)
	S.Aim.Enabled = v
end, "Aim.Enabled")
addToggle(aimPage, "Aim Lock", S.Aim.Lock, function(v)
	S.Aim.Lock = v
end, "Aim.Lock")
addSection(aimPage, "Field of View")
addSlider(aimPage, "Aim FOV", 20, 500, S.Aim.Fov, 1, " px", function(v)
	S.Aim.Fov = v
	tween(fovCircle, { Size = UDim2.fromOffset(v * 2, v * 2) }, 0.1)
end, "Aim.Fov")
addToggle(aimPage, "Show FOV Circle", S.Aim.ShowFov, function(v)
	S.Aim.ShowFov = v
end, "Aim.ShowFov")
addSection(aimPage, "Behavior")
addSlider(aimPage, "Smoothness", 0, 95, S.Aim.Smooth, 1, "%", function(v)
	S.Aim.Smooth = v
end, "Aim.Smooth")
addDropdown(aimPage, "Target Part", { "Head", "Body", "Right Arm", "Left Arm", "Random" }, S.Aim.Part, function(v)
	S.Aim.Part = v
end, "Aim.Part")
addSection(aimPage, "Filters")
addToggle(aimPage, "Visibility / Wall Check", S.Aim.Wall, function(v)
	S.Aim.Wall = v
end, "Aim.Wall")
addToggle(aimPage, "Team Check", S.Aim.Team, function(v)
	S.Aim.Team = v
end, "Aim.Team")

---------------------------------------------------------------------
-- ESP tab
---------------------------------------------------------------------

local espPage = espTab.content
addSection(espPage, "General")
addToggle(espPage, "Enable ESP", S.Esp.Enabled, function(v)
	S.Esp.Enabled = v
end, "Esp.Enabled")
addToggle(espPage, "Team Check", S.Esp.Team, function(v)
	S.Esp.Team = v
end, "Esp.Team")
addSection(espPage, "Visuals")
addToggle(espPage, "Box ESP", S.Esp.Box, function(v)
	S.Esp.Box = v
end, "Esp.Box")
addToggle(espPage, "Skeleton ESP", S.Esp.Bone, function(v)
	S.Esp.Bone = v
end, "Esp.Bone")
addToggle(espPage, "Tracers", S.Esp.Tracer, function(v)
	S.Esp.Tracer = v
end, "Esp.Tracer")
addToggle(espPage, "Name & Distance", S.Esp.NameDist, function(v)
	S.Esp.NameDist = v
end, "Esp.NameDist")
addToggle(espPage, "Health Bar", S.Esp.Health, function(v)
	S.Esp.Health = v
end, "Esp.Health")

---------------------------------------------------------------------
-- Settings tab
---------------------------------------------------------------------

local setPage = settingsTab.content

addSection(setPage, "Interface")
do
	local row = makeRow(setPage, 40)
	rowLabel(row, "Menu Keybind", 150)
	local keyButton = new("TextButton", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -10, 0.5, 0),
		Size = UDim2.fromOffset(110, 26),
		BackgroundColor3 = Palette.RowHover,
		BorderSizePixel = 0,
		Text = S.Ui.MenuKey.Name,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = Palette.Text,
		AutoButtonColor = false,
	}, row)
	corner(keyButton, 6)
	local keyStroke = stroke(keyButton, Accent, 1, 1)
	bindAccent(keyStroke, "Color")
	env.__LIELCCS_KeyButton = keyButton
	connect(keyButton.MouseButton1Click, function()
		env.__LIELCCS_Listening = true
		keyButton.Text = "Press a key..."
		tween(keyStroke, { Transparency = 0 }, 0.15)
	end)
	connect(UserInputService.InputBegan, function(input)
		if env.__LIELCCS_Listening and input.UserInputType == Enum.UserInputType.Keyboard then
			env.__LIELCCS_Listening = false
			if input.KeyCode ~= Enum.KeyCode.Escape then
				S.Ui.MenuKey = input.KeyCode
			end
			keyButton.Text = S.Ui.MenuKey.Name
			tween(keyStroke, { Transparency = 1 }, 0.15)
		end
	end)
end
addSlider(setPage, "UI Scale", 0.7, 1.3, S.Ui.Scale, 0.05, "x", function(v)
	S.Ui.Scale = v
	tween(holderScale, { Scale = v }, 0.15)
end, "Ui.Scale")
addSlider(setPage, "Animation Speed", 0.5, 2, S.Ui.AnimSpeed, 0.1, "x", function(v)
	S.Ui.AnimSpeed = v
end, "Ui.AnimSpeed")

addSection(setPage, "Performance")
addToggle(setPage, "FPS Monitoring", S.Ui.Fps, function(v)
	S.Ui.Fps = v
	fpsOverlay.Visible = v
end, "Ui.Fps")
local fpsReadout = addInfoRow(setPage, "Current FPS", "--")
addInfoRow(setPage, "Drawing API", hasDrawing and "Available" or "Unavailable (Highlight ESP)")

addSection(setPage, "Theme")
local presetButtons = {}
local customRGB = { Accent.R * 255, Accent.G * 255, Accent.B * 255 }
local rgbSliders = {}
do
	local row = makeRow(setPage, 84)
	local grid = new("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 8),
		Size = UDim2.new(1, -20, 1, -16),
	}, row)
	new("UIGridLayout", {
		CellSize = UDim2.new(0.333, -4, 0, 28),
		CellPadding = UDim2.fromOffset(6, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, grid)
	local function markSelected(name)
		for presetName, b in pairs(presetButtons) do
			tween(b.stroke, { Transparency = (presetName == name) and 0 or 1 }, 0.2)
		end
	end
	for i, preset in ipairs(Presets) do
		local name, color, mode = preset[1], preset[2], preset[3]
		local pill = new("TextButton", {
			BackgroundColor3 = Palette.RowHover,
			BorderSizePixel = 0,
			Text = "",
			AutoButtonColor = false,
			LayoutOrder = i,
		}, grid)
		corner(pill, 6)
		local pillStroke = stroke(pill, Color3.new(1, 1, 1), 1.2, 1)
		local dot = new("Frame", {
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(0, 8, 0.5, 0),
			Size = UDim2.fromOffset(10, 10),
			BackgroundColor3 = color,
			BorderSizePixel = 0,
		}, pill)
		corner(dot, 5)
		new("TextLabel", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(24, 0),
			Size = UDim2.new(1, -24, 1, 0),
			Text = name,
			Font = Enum.Font.GothamMedium,
			TextSize = 11,
			TextColor3 = Palette.Text,
			TextXAlignment = Enum.TextXAlignment.Left,
		}, pill)
		presetButtons[name] = { stroke = pillStroke }
		connect(pill.MouseEnter, function()
			tween(pill, { BackgroundColor3 = Palette.Off }, 0.12)
		end)
		connect(pill.MouseLeave, function()
			tween(pill, { BackgroundColor3 = Palette.RowHover }, 0.12)
		end)
		connect(pill.MouseButton1Click, function()
			setAccent(color)
			setThemeMode(mode or "Solid", false)
			customRGB = { color.R * 255, color.G * 255, color.B * 255 }
			for idx, slider in ipairs(rgbSliders) do
				slider.Set(customRGB[idx], true)
			end
			markSelected(name)
		end)
	end
	markSelected("Crimson Red")
end
do
	local function applyCustom()
		setAccent(Color3.fromRGB(
			math.floor(customRGB[1] + 0.5),
			math.floor(customRGB[2] + 0.5),
			math.floor(customRGB[3] + 0.5)
		))
		for _, b in pairs(presetButtons) do
			tween(b.stroke, { Transparency = 1 }, 0.2)
		end
	end
	local channels = { "Custom Accent - Red", "Custom Accent - Green", "Custom Accent - Blue" }
	for i, name in ipairs(channels) do
		rgbSliders[i] = addSlider(setPage, name, 0, 255, customRGB[i], 1, "", function(v)
			customRGB[i] = v
			applyCustom()
		end, "Theme.Custom" .. i)
	end
end

addSection(setPage, "Config Manager")

local CONFIG_FILE = "azx_groub_config.json"
local SHARE_PREFIX = "AZXCFG1:"

-- >>> share helpers begin
local B64_CHARS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local B64_LOOKUP = {}
for i = 1, #B64_CHARS do
	B64_LOOKUP[B64_CHARS:byte(i)] = i - 1
end

-- Self-contained Base64 (Roblox's HttpService has no Base64 methods).
local function base64Encode(data)
	local out = {}
	for i = 1, #data, 3 do
		local b1, b2, b3 = data:byte(i, i + 2)
		local v = b1 * 65536 + (b2 or 0) * 256 + (b3 or 0)
		local i1 = math.floor(v / 262144) % 64
		local i2 = math.floor(v / 4096) % 64
		local i3 = math.floor(v / 64) % 64
		local i4 = v % 64
		out[#out + 1] = B64_CHARS:sub(i1 + 1, i1 + 1)
			.. B64_CHARS:sub(i2 + 1, i2 + 1)
			.. (b2 and B64_CHARS:sub(i3 + 1, i3 + 1) or "=")
			.. (b3 and B64_CHARS:sub(i4 + 1, i4 + 1) or "=")
	end
	return table.concat(out)
end

local function base64Decode(text)
	text = text:gsub("%s", "")
	if #text == 0 or #text % 4 ~= 0 then
		error("share code has an invalid length (it may be cut off)", 0)
	end
	local out = {}
	for i = 1, #text, 4 do
		local c1, c2, c3, c4 = text:byte(i, i + 3)
		local pad3, pad4 = (c3 == 61), (c4 == 61)
		if pad3 and not pad4 then
			error("share code has invalid padding", 0)
		end
		local v1, v2 = B64_LOOKUP[c1], B64_LOOKUP[c2]
		local v3 = pad3 and 0 or B64_LOOKUP[c3]
		local v4 = pad4 and 0 or B64_LOOKUP[c4]
		if not (v1 and v2 and v3 and v4) then
			error("share code contains invalid characters", 0)
		end
		local v = v1 * 262144 + v2 * 4096 + v3 * 64 + v4
		out[#out + 1] = string.char(math.floor(v / 65536) % 256)
		if not pad3 then
			out[#out + 1] = string.char(math.floor(v / 256) % 256)
		end
		if not pad4 then
			out[#out + 1] = string.char(v % 256)
		end
	end
	return table.concat(out)
end

-- Converts anything into JSON-safe data: Color3 -> {r,g,b}, EnumItem -> Name, NaN/inf/nil/functions dropped.
local function sanitizeForJson(value, depth)
	depth = depth or 0
	local kind = typeof(value)
	if kind == "number" then
		if value ~= value or value == math.huge or value == -math.huge then
			return nil
		end
		return value
	elseif kind == "boolean" or kind == "string" then
		return value
	elseif kind == "Color3" then
		return {
			math.floor(value.R * 255 + 0.5),
			math.floor(value.G * 255 + 0.5),
			math.floor(value.B * 255 + 0.5),
		}
	elseif kind == "EnumItem" then
		return value.Name
	elseif kind == "table" and depth < 8 then
		local count = 0
		for _ in pairs(value) do
			count = count + 1
		end
		local out = {}
		if count > 0 and #value == count then
			for i = 1, count do
				out[i] = sanitizeForJson(value[i], depth + 1)
			end
		else
			for k, v in pairs(value) do
				local cleaned = sanitizeForJson(v, depth + 1)
				if cleaned ~= nil then
					out[tostring(k)] = cleaned
				end
			end
		end
		return out
	end
	return nil
end
-- <<< share helpers end

local function copyToClipboard(text)
	local clip = setclipboard or toclipboard or (syn and syn.write_clipboard)
	if type(clip) ~= "function" then
		return false, "no clipboard function (setclipboard / toclipboard) in this executor"
	end
	local ok, err = pcall(clip, text)
	if not ok then
		return false, "clipboard error: " .. tostring(err)
	end
	return true
end

-- Snapshots every registered toggle/slider/dropdown plus accent color, theme mode and menu keybind.
local function buildConfigTable()
	local values = {}
	for key, entry in pairs(ConfigRegistry) do
		local okGet, value = pcall(entry.get)
		if okGet then
			values[key] = value
		end
	end
	return {
		version = 1,
		values = values,
		accent = Accent,
		themeMode = themeMode,
		menuKey = S.Ui.MenuKey,
	}
end

local function encodeConfig()
	return HttpService:JSONEncode(sanitizeForJson(buildConfigTable()))
end

local function makeShareCode()
	return SHARE_PREFIX .. base64Encode(encodeConfig())
end

-- Accepts "AZXCFG1:<base64>", bare base64, or raw JSON. Raises a readable error on failure.
local function parseShareCode(code)
	code = (code or ""):gsub("^%s+", "")
	code = code:gsub("%s+$", "")
	if code == "" then
		error("the Paste Share Code box is empty", 0)
	end
	local json
	if code:sub(1, 1) == "{" then
		json = code
	else
		if code:sub(1, #SHARE_PREFIX) == SHARE_PREFIX then
			code = code:sub(#SHARE_PREFIX + 1)
		end
		json = base64Decode(code)
	end
	local ok, data = pcall(function()
		return HttpService:JSONDecode(json)
	end)
	if not ok or type(data) ~= "table" then
		error("share code is not valid config data", 0)
	end
	return data
end

-- Applies a config table through each control's own setter so visuals update too.
-- Returns true on success, or false plus a reason.
local function applyConfigTable(data)
	if type(data) ~= "table" then
		return false, "config is not a table"
	end
	local applied = 0
	if type(data.values) == "table" then
		for key, value in pairs(data.values) do
			local entry = ConfigRegistry[key]
			if entry and value ~= nil and pcall(entry.set, value) then
				applied = applied + 1
			end
		end
	end
	if type(data.accent) == "table" and tonumber(data.accent[1]) and tonumber(data.accent[2]) and tonumber(data.accent[3]) then
		setAccent(Color3.fromRGB(
			math.clamp(math.floor(data.accent[1] + 0.5), 0, 255),
			math.clamp(math.floor(data.accent[2] + 0.5), 0, 255),
			math.clamp(math.floor(data.accent[3] + 0.5), 0, 255)
		))
		applied = applied + 1
	end
	if type(data.themeMode) == "string" then
		setThemeMode(data.themeMode, false)
		applied = applied + 1
	end
	if type(data.menuKey) == "string" then
		local okKey, keyCode = pcall(function()
			return Enum.KeyCode[data.menuKey]
		end)
		if okKey and typeof(keyCode) == "EnumItem" then
			S.Ui.MenuKey = keyCode
			if env.__LIELCCS_KeyButton then
				env.__LIELCCS_KeyButton.Text = keyCode.Name
			end
			applied = applied + 1
		end
	end
	if applied == 0 then
		return false, "no recognizable settings found"
	end
	return true
end

addButton(setPage, "Save Config", "Save", function()
	local ok, err = pcall(function()
		if type(writefile) ~= "function" then
			error("writefile is not available in this executor", 0)
		end
		writefile(CONFIG_FILE, encodeConfig())
	end)
	notify(ok and "Config saved!" or ("Save failed: " .. tostring(err)))
end)

addButton(setPage, "Load Config", "Load", function()
	local ok, result = pcall(function()
		if type(readfile) ~= "function" then
			error("readfile is not available in this executor", 0)
		end
		if type(isfile) == "function" then
			local okHas, has = pcall(isfile, CONFIG_FILE)
			if okHas and not has then
				error("no saved config file found, use Save Config first", 0)
			end
		end
		return HttpService:JSONDecode(readfile(CONFIG_FILE))
	end)
	if not ok then
		notify("Load failed: " .. tostring(result))
		return
	end
	local okApply, success, reason = pcall(applyConfigTable, result)
	if okApply and success then
		notify("Config loaded!")
	else
		notify("Load failed: " .. tostring(okApply and reason or success))
	end
end)

local shareBox = nil -- assigned below; lets Export fall back to filling the box if copying fails

addButton(setPage, "Export Config", "Copy Share Code", function()
	local okBuild, code = pcall(makeShareCode)
	if not okBuild then
		notify("Export failed: " .. tostring(code))
		return
	end
	local okCopy, copyErr = copyToClipboard(code)
	if okCopy then
		notify("Share code copied!")
	else
		print("[AZX GROUB] Share code: " .. code)
		if shareBox then
			shareBox.Text = code
		end
		notify("Copy failed: " .. tostring(copyErr) .. ". Code placed in the box and console.")
	end
end)

do
	local row = makeRow(setPage, 42)
	local box = new("TextBox", {
		Position = UDim2.fromOffset(10, 8),
		Size = UDim2.new(1, -20, 0, 26),
		BackgroundColor3 = Palette.RowHover,
		BorderSizePixel = 0,
		ClearTextOnFocus = false,
		Text = "",
		PlaceholderText = "Paste Share Code",
		Font = Enum.Font.Code,
		TextSize = 12,
		TextColor3 = Palette.Text,
		PlaceholderColor3 = Palette.SubText,
		TextXAlignment = Enum.TextXAlignment.Left,
		ClipsDescendants = true,
	}, row)
	corner(box, 6)
	new("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }, box)
	local boxStroke = stroke(box, Palette.Stroke, 1, 0.3)
	connect(box.Focused, function()
		tween(boxStroke, { Color = Accent, Transparency = 0 }, 0.15)
	end)
	connect(box.FocusLost, function()
		tween(boxStroke, { Color = Palette.Stroke, Transparency = 0.3 }, 0.15)
	end)
	shareBox = box

	addButton(setPage, "Import Config", "Load Share Code", function()
		local okParse, data = pcall(parseShareCode, box.Text)
		if not okParse then
			notify("Invalid share code: " .. tostring(data))
			return
		end
		local okApply, success, reason = pcall(applyConfigTable, data)
		if okApply and success then
			notify("Share code imported!")
		else
			notify("Invalid share code: " .. tostring(okApply and reason or success))
		end
	end)
end

addSection(setPage, "Credits")
addInfoRow(setPage, "Owner :", "AZK4-X")
addInfoRow(setPage, "Project", "AZX GROUB")
addInfoRow(setPage, "Version", "1.0")
do
	local blurple = Color3.fromRGB(88, 101, 242)
	local row = makeRow(setPage, 46)
	local icon = new("Frame", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 12, 0.5, 0),
		Size = UDim2.fromOffset(26, 26),
		BackgroundColor3 = blurple,
		BorderSizePixel = 0,
	}, row)
	corner(icon, 8)
	local face = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(16, 12),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0,
	}, icon)
	corner(face, 6)
	for _, x in ipairs({ 0.32, 0.68 }) do
		local eye = new("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(x, 0.5),
			Size = UDim2.fromOffset(3, 5),
			BackgroundColor3 = blurple,
			BorderSizePixel = 0,
		}, face)
		corner(eye, 2)
	end
	new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(48, 0),
		Size = UDim2.new(1, -130, 1, 0),
		Text = "Join Discord Server AZK4-X",
		Font = Enum.Font.GothamMedium,
		TextSize = 14,
		TextColor3 = Palette.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, row)
	local pill = new("TextLabel", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -12, 0.5, 0),
		Size = UDim2.fromOffset(64, 26),
		BackgroundColor3 = Accent,
		BorderSizePixel = 0,
		Text = "JOIN",
		Font = Enum.Font.GothamBlack,
		TextSize = 12,
		TextColor3 = Color3.new(1, 1, 1),
	}, row)
	corner(pill, 6)
	bindAccent(pill, "BackgroundColor3")
	local click = new("TextButton", {
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Text = "",
		AutoButtonColor = false,
	}, row)
	connect(click.MouseEnter, function()
		tween(pill, { Size = UDim2.fromOffset(70, 28) }, 0.12)
	end)
	connect(click.MouseLeave, function()
		tween(pill, { Size = UDim2.fromOffset(64, 26) }, 0.12)
	end)
	connect(click.MouseButton1Click, joinDiscord)
end

addSection(setPage, "Session")

---------------------------------------------------------------------
-- Gameplay: shared character helpers
---------------------------------------------------------------------

local function getCharacter(player)
	local character = player.Character
	if not character then
		return nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart")
	if not humanoid or not root or humanoid.Health <= 0 then
		return nil
	end
	return character, humanoid, root
end

local function isEnemy(player)
	return player.Team == nil or player.Team ~= LocalPlayer.Team
end

---------------------------------------------------------------------
-- ESP
---------------------------------------------------------------------

local BONES_R15 = {
	{ "Head", "UpperTorso" }, { "UpperTorso", "LowerTorso" },
	{ "UpperTorso", "LeftUpperArm" }, { "LeftUpperArm", "LeftLowerArm" }, { "LeftLowerArm", "LeftHand" },
	{ "UpperTorso", "RightUpperArm" }, { "RightUpperArm", "RightLowerArm" }, { "RightLowerArm", "RightHand" },
	{ "LowerTorso", "LeftUpperLeg" }, { "LeftUpperLeg", "LeftLowerLeg" }, { "LeftLowerLeg", "LeftFoot" },
	{ "LowerTorso", "RightUpperLeg" }, { "RightUpperLeg", "RightLowerLeg" }, { "RightLowerLeg", "RightFoot" },
}
local BONES_R6 = {
	{ "Head", "Torso" }, { "Torso", "Left Arm" }, { "Torso", "Right Arm" },
	{ "Torso", "Left Leg" }, { "Torso", "Right Leg" },
}

local espObjects = {}
local espWasActive = false
local highlightContainer = nil

local function newDrawing(kind, props)
	local d = Drawing.new(kind)
	for k, v in pairs(props) do
		d[k] = v
	end
	return d
end

local function removeDrawing(d)
	pcall(function()
		d:Remove()
	end)
end

local function createEsp()
	if hasDrawing then
		local bones = {}
		for i = 1, #BONES_R15 do
			bones[i] = newDrawing("Line", { Thickness = 1, Visible = false })
		end
		return {
			box = newDrawing("Square", { Thickness = 1, Filled = false, Visible = false }),
			healthBack = newDrawing("Square", { Thickness = 1, Filled = true, Color = Color3.new(0, 0, 0), Visible = false }),
			healthBar = newDrawing("Square", { Thickness = 1, Filled = true, Visible = false }),
			name = newDrawing("Text", { Size = 13, Center = true, Outline = true, Visible = false }),
			info = newDrawing("Text", { Size = 12, Center = true, Outline = true, Visible = false }),
			tracer = newDrawing("Line", { Thickness = 1, Visible = false }),
			bones = bones,
		}
	end
	highlightContainer = highlightContainer or gui
	local h = Instance.new("Highlight")
	h.FillTransparency = 0.6
	h.OutlineTransparency = 0
	h.Enabled = false
	h.Parent = highlightContainer
	return { highlight = h }
end

local function hideEsp(obj)
	for key, d in pairs(obj) do
		if key == "highlight" then
			d.Enabled = false
			d.Adornee = nil
		elseif key == "bones" then
			for _, line in ipairs(d) do
				line.Visible = false
			end
		else
			d.Visible = false
		end
	end
end

local function destroyEsp(player)
	local obj = espObjects[player]
	if not obj then
		return
	end
	for key, d in pairs(obj) do
		if key == "highlight" then
			d:Destroy()
		elseif key == "bones" then
			for _, line in ipairs(d) do
				removeDrawing(line)
			end
		else
			removeDrawing(d)
		end
	end
	espObjects[player] = nil
end

-- Whole-pixel snapping so sub-pixel changes (FOV zoom, ADS) don't make Drawing objects shimmer.
local function snapNumber(n)
	return math.floor(n + 0.5)
end

local function snap(v)
	return Vector2.new(math.floor(v.X + 0.5), math.floor(v.Y + 0.5))
end

-- Rebuilt every frame from the current camera: projects the four corners of a camera-facing
-- rectangle around the character and takes the min/max of the projected points.
-- Returns top-left and size in whole pixels, or nil if any corner is behind the camera.
local function projectBox(camera, humanoid, root, head)
	local feet = math.max(3, humanoid.HipHeight + root.Size.Y * 0.5)
	local topY = head.Position.Y + head.Size.Y * 0.5 + 0.1
	local center = root.Position
	local bottomY = center.Y - feet

	local right = camera.CFrame.RightVector
	right = Vector3.new(right.X, 0, right.Z)
	if right.Magnitude < 1e-3 then
		right = Vector3.new(1, 0, 0)
	else
		right = right.Unit
	end
	local halfWidth = 1.8

	local minX, minY = math.huge, math.huge
	local maxX, maxY = -math.huge, -math.huge
	for _, side in ipairs({ halfWidth, -halfWidth }) do
		local x = center.X + right.X * side
		local z = center.Z + right.Z * side
		for _, y in ipairs({ topY, bottomY }) do
			local screen = camera:WorldToViewportPoint(Vector3.new(x, y, z))
			if screen.Z <= 0 then
				return nil
			end
			if screen.X < minX then minX = screen.X end
			if screen.X > maxX then maxX = screen.X end
			if screen.Y < minY then minY = screen.Y end
			if screen.Y > maxY then maxY = screen.Y end
		end
	end

	local left, top = snapNumber(minX), snapNumber(minY)
	local width, height = snapNumber(maxX) - left, snapNumber(maxY) - top
	if width ~= width or height ~= height or width < 2 or height < 2 or height > 5000 then
		return nil
	end
	return Vector2.new(left, top), Vector2.new(width, height)
end

local function updateEsp(player, camera, localRoot)
	local obj = espObjects[player]
	if not obj then
		obj = createEsp()
		espObjects[player] = obj
	end

	local character, humanoid, root = getCharacter(player)
	local head = character and character:FindFirstChild("Head")
	if not character or not head then
		hideEsp(obj)
		return
	end

	local enemy = isEnemy(player)
	if S.Esp.Team and not enemy then
		hideEsp(obj)
		return
	end

	local distance = localRoot and (root.Position - localRoot.Position).Magnitude or 0
	if distance > S.Esp.MaxDist then
		hideEsp(obj)
		return
	end

	local color = enemy and Accent or Palette.TeamEsp

	if obj.highlight then
		obj.highlight.Adornee = character
		obj.highlight.FillColor = color
		obj.highlight.OutlineColor = color
		obj.highlight.Enabled = true
		return
	end

	local pos, size = projectBox(camera, humanoid, root, head)
	if not pos then
		hideEsp(obj)
		return
	end
	local centerX = snapNumber(pos.X + size.X * 0.5)

	obj.box.Visible = S.Esp.Box
	obj.box.Color = color
	obj.box.Position = pos
	obj.box.Size = size

	if S.Esp.Health and humanoid.MaxHealth > 0 then
		local frac = math.clamp(humanoid.Health / humanoid.MaxHealth, 0, 1)
		local barHeight = snapNumber(size.Y * frac)
		obj.healthBack.Visible = true
		obj.healthBack.Position = Vector2.new(pos.X - 6, pos.Y - 1)
		obj.healthBack.Size = Vector2.new(4, size.Y + 2)
		obj.healthBar.Visible = true
		obj.healthBar.Color = Color3.fromHSV(frac * 0.33, 1, 1)
		obj.healthBar.Position = Vector2.new(pos.X - 5, pos.Y + size.Y - barHeight)
		obj.healthBar.Size = Vector2.new(2, barHeight)
	else
		obj.healthBack.Visible = false
		obj.healthBar.Visible = false
	end

	obj.name.Visible = S.Esp.NameDist
	obj.name.Color = color
	obj.name.Text = player.DisplayName
	obj.name.Position = Vector2.new(centerX, pos.Y - 16)
	obj.info.Visible = S.Esp.NameDist
	obj.info.Color = Color3.new(1, 1, 1)
	obj.info.Text = string.format("%d studs", math.floor(distance + 0.5))
	obj.info.Position = Vector2.new(centerX, pos.Y + size.Y + 2)

	obj.tracer.Visible = S.Esp.Tracer
	obj.tracer.Color = color
	obj.tracer.From = snap(Vector2.new(camera.ViewportSize.X * 0.5, camera.ViewportSize.Y))
	obj.tracer.To = snap(Vector2.new(centerX, pos.Y + size.Y))

	local bones = obj.bones
	if S.Esp.Bone then
		local list = (humanoid.RigType == Enum.HumanoidRigType.R15) and BONES_R15 or BONES_R6
		for i = 1, #bones do
			local line = bones[i]
			local pair = list[i]
			local drawn = false
			if pair then
				local a = character:FindFirstChild(pair[1])
				local b = character:FindFirstChild(pair[2])
				if a and b then
					local pa = camera:WorldToViewportPoint(a.Position)
					local pb = camera:WorldToViewportPoint(b.Position)
					if pa.Z > 0 and pb.Z > 0 then
						line.From = snap(Vector2.new(pa.X, pa.Y))
						line.To = snap(Vector2.new(pb.X, pb.Y))
						line.Color = color
						line.Visible = true
						drawn = true
					end
				end
			end
			if not drawn then
				line.Visible = false
			end
		end
	else
		for i = 1, #bones do
			bones[i].Visible = false
		end
	end
end

local function updateAllEsp(camera, localRoot)
	if not S.Esp.Enabled then
		if espWasActive then
			for _, obj in pairs(espObjects) do
				hideEsp(obj)
			end
			espWasActive = false
		end
		return
	end
	espWasActive = true
	for _, player in ipairs(Players:GetPlayers()) do
		if player ~= LocalPlayer then
			updateEsp(player, camera, localRoot)
		end
	end
end

---------------------------------------------------------------------
-- Aimbot
---------------------------------------------------------------------

local aimHeld = false
local lockedPlayer = nil
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.IgnoreWater = true

-- Each option lists part names in priority order: R15 name first, then the R6 name.
local PART_NAMES = {
	["Head"] = { "Head" },
	["Body"] = { "UpperTorso", "Torso" },
	["Right Arm"] = { "RightUpperArm", "Right Arm" },
	["Left Arm"] = { "LeftUpperArm", "Left Arm" },
}
local RANDOM_POOL = { "Head", "Body", "Right Arm", "Left Arm" }
local FALLBACK_ORDER = { "Body", "Head" }
local randomState = {} -- [Player] = { choice = optionName, nextRoll = os.clock() value }

local function resolvePart(character, option)
	local names = PART_NAMES[option]
	if not names then
		return nil
	end
	for _, partName in ipairs(names) do
		local part = character:FindFirstChild(partName)
		if part and part:IsA("BasePart") then
			return part
		end
	end
	return nil
end

-- Picks one option from the pool that actually exists on this character.
local function rollRandomOption(character)
	local valid = {}
	for _, option in ipairs(RANDOM_POOL) do
		if resolvePart(character, option) then
			table.insert(valid, option)
		end
	end
	if #valid == 0 then
		return nil
	end
	return valid[math.random(1, #valid)]
end

local function getAimPart(character, player)
	local option = S.Aim.Part
	if option == "Random" then
		local state = randomState[player]
		local now = os.clock()
		if not state or now >= state.nextRoll or not resolvePart(character, state.choice) then
			state = { choice = rollRandomOption(character), nextRoll = now + math.max(S.Aim.RandomInterval, 0.1) }
			randomState[player] = state
		end
		option = state.choice
	end

	local part = option and resolvePart(character, option)
	if part then
		return part
	end
	-- Selected limb is missing (e.g. removed accessory/limb): fall back instead of dropping the target.
	for _, fallback in ipairs(FALLBACK_ORDER) do
		part = resolvePart(character, fallback)
		if part then
			return part
		end
	end
	return character:FindFirstChild("HumanoidRootPart")
end

local function hasLineOfSight(camera, targetCharacter, position)
	local filter = { camera }
	if LocalPlayer.Character then
		filter[2] = LocalPlayer.Character
	end
	rayParams.FilterDescendantsInstances = filter
	local origin = camera.CFrame.Position
	local result = Workspace:Raycast(origin, position - origin, rayParams)
	return result == nil or result.Instance:IsDescendantOf(targetCharacter)
end

local function evaluateTarget(player, camera, localRoot, mouse, useFov)
	if player == LocalPlayer then
		return nil
	end
	local character = getCharacter(player)
	if not character then
		return nil
	end
	if S.Aim.Team and not isEnemy(player) then
		return nil
	end
	local part = getAimPart(character, player)
	if not part then
		return nil
	end
	if localRoot and (part.Position - localRoot.Position).Magnitude > S.Aim.MaxDist then
		return nil
	end
	local screen = camera:WorldToViewportPoint(part.Position)
	if screen.Z <= 0 then
		return nil
	end
	local d = (Vector2.new(screen.X, screen.Y) - mouse).Magnitude
	if useFov and d > S.Aim.Fov then
		return nil
	end
	if S.Aim.Wall and not hasLineOfSight(camera, character, part.Position) then
		return nil
	end
	return part, d
end

local function updateAim(camera, localRoot, dt)
	if not S.Aim.Enabled or not aimHeld or UserInputService:GetFocusedTextBox() then
		lockedPlayer = nil
		return
	end
	local mouse = UserInputService:GetMouseLocation()
	local part = nil

	if S.Aim.Lock and lockedPlayer and lockedPlayer.Parent then
		part = evaluateTarget(lockedPlayer, camera, localRoot, mouse, false)
		if not part then
			lockedPlayer = nil
		end
	end

	if not part then
		local bestDistance = math.huge
		local bestPlayer = nil
		for _, player in ipairs(Players:GetPlayers()) do
			local candidate, d = evaluateTarget(player, camera, localRoot, mouse, true)
			if candidate and d < bestDistance then
				part, bestDistance, bestPlayer = candidate, d, player
			end
		end
		if part and S.Aim.Lock then
			lockedPlayer = bestPlayer
		end
	end

	if not part then
		return
	end
	local desired = CFrame.lookAt(camera.CFrame.Position, part.Position)
	local base = math.clamp(1 - S.Aim.Smooth / 100, 0.02, 1)
	local alpha = 1 - (1 - base) ^ (math.min(dt, 0.1) * 60)
	camera.CFrame = camera.CFrame:Lerp(desired, alpha)
end

---------------------------------------------------------------------
-- Frame loop
---------------------------------------------------------------------

local fpsFrames, fpsTime = 0, 0

local function onFrame(dt)
	fpsFrames = fpsFrames + 1
	fpsTime = fpsTime + dt
	if fpsTime >= 0.5 then
		local fps = math.floor(fpsFrames / fpsTime + 0.5)
		fpsFrames, fpsTime = 0, 0
		if S.Ui.Fps then
			fpsOverlayLabel.Text = "FPS " .. fps
		end
		if menuVisible then
			fpsReadout.Text = tostring(fps)
		end
	end

	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	local character = LocalPlayer.Character
	local localRoot = character and character:FindFirstChild("HumanoidRootPart")

	updateAim(camera, localRoot, dt)
end

-- Runs at the very end of the render step (after the game's camera / ADS / zoom scripts and after
-- the aimbot has moved the camera), so every projection uses the final CFrame and FieldOfView
-- that will actually be drawn this frame.
local function onEspFrame()
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	local character = LocalPlayer.Character
	local localRoot = character and character:FindFirstChild("HumanoidRootPart")

	local showFov = S.Aim.Enabled and S.Aim.ShowFov
	fovCircle.Visible = showFov
	if showFov then
		local m = UserInputService:GetMouseLocation()
		fovCircle.Position = UDim2.fromOffset(m.X, m.Y)
	end

	updateAllEsp(camera, localRoot)
end

---------------------------------------------------------------------
-- Input, unload
---------------------------------------------------------------------

local function unload()
	if unloaded then
		return
	end
	unloaded = true
	pcall(function()
		RunService:UnbindFromRenderStep("LIELCCS_Update")
	end)
	pcall(function()
		RunService:UnbindFromRenderStep("LIELCCS_Esp")
	end)
	for _, c in ipairs(connections) do
		c:Disconnect()
	end
	for player in pairs(espObjects) do
		destroyEsp(player)
	end
	aimHeld = false
	env.__LIELCCS_Listening = nil
	env.__LIELCCS_KeyButton = nil
	env.__LIELCCS_Unload = nil
	if gui then
		gui:Destroy()
	end
end
env.__LIELCCS_Unload = unload

addButton(setPage, "Unload Script", "Unload", unload)

connect(UserInputService.InputBegan, function(input, gameProcessed)
	if env.__LIELCCS_Listening then
		return
	end
	if input.UserInputType == Enum.UserInputType.MouseButton2 then
		aimHeld = true
	elseif input.UserInputType == Enum.UserInputType.Keyboard and input.KeyCode == S.Ui.MenuKey then
		if ready and not UserInputService:GetFocusedTextBox() then
			setMenuVisible(not menuVisible)
		end
	end
end)
connect(UserInputService.InputEnded, function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton2 then
		aimHeld = false
		lockedPlayer = nil
		table.clear(randomState)
	end
end)
connect(UserInputService.WindowFocusReleased, function()
	aimHeld = false
	lockedPlayer = nil
	table.clear(randomState)
end)
connect(Players.PlayerRemoving, function(player)
	randomState[player] = nil
	destroyEsp(player)
	if lockedPlayer == player then
		lockedPlayer = nil
	end
end)

RunService:BindToRenderStep("LIELCCS_Update", Enum.RenderPriority.Camera.Value + 1, onFrame)
RunService:BindToRenderStep("LIELCCS_Esp", Enum.RenderPriority.Last.Value, onEspFrame)

---------------------------------------------------------------------
-- Splash overlay
---------------------------------------------------------------------

local function playSplash()
	local splash = new("CanvasGroup", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(5, 5, 6),
		BorderSizePixel = 0,
		GroupTransparency = 1,
		ZIndex = 50,
	}, gui)
	local glow = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.fromScale(0.5, 1.15),
		Size = UDim2.fromScale(1.2, 0.6),
		BackgroundColor3 = Accent,
		BackgroundTransparency = 0.82,
		BorderSizePixel = 0,
	}, splash)
	corner(glow, 1000)

	local center = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(520, 260),
		BackgroundTransparency = 1,
	}, splash)

	local logo = makeLogo(center, 96, UDim2.fromScale(0.5, 0.2), Vector2.new(0.5, 0.5))
	local logoScale = new("UIScale", { Scale = 0.4 }, logo)

	local title = new("TextLabel", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.58, 30),
		Size = UDim2.fromOffset(520, 40),
		BackgroundTransparency = 1,
		RichText = true,
		Text = string.format('WELCOME TO <font color="#%s">AZX GROUB</font>', Accent:ToHex()),
		Font = Enum.Font.GothamBlack,
		TextSize = 30,
		TextColor3 = Color3.new(1, 1, 1),
		TextTransparency = 1,
	}, center)
	local sub = new("TextLabel", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.74, 20),
		Size = UDim2.fromOffset(520, 18),
		BackgroundTransparency = 1,
		Text = "INITIALIZING  |  OWNER AZK4-X",
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		TextColor3 = Palette.SubText,
		TextTransparency = 1,
	}, center)
	local barBack = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.88),
		Size = UDim2.fromOffset(0, 3),
		BackgroundColor3 = Palette.Off,
		BorderSizePixel = 0,
	}, center)
	corner(barBack, 2)
	local barFill = new("Frame", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = Accent,
		BorderSizePixel = 0,
	}, barBack)
	corner(barFill, 2)

	tween(splash, { GroupTransparency = 0 }, 0.5)
	tween(glow, { Position = UDim2.fromScale(0.5, 1.02) }, 1.4)
	tween(logoScale, { Scale = 1 }, 0.8, Enum.EasingStyle.Back)
	task.wait(0.3)
	tween(title, { TextTransparency = 0, Position = UDim2.new(0.5, 0, 0.58, 0) }, 0.7)
	task.wait(0.2)
	tween(sub, { TextTransparency = 0, Position = UDim2.new(0.5, 0, 0.74, 0) }, 0.7)
	tween(barBack, { Size = UDim2.fromOffset(260, 3) }, 0.6)
	task.wait(0.4)
	tween(barFill, { Size = UDim2.fromScale(1, 1) }, 1.2, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)
	task.wait(1.5)

	-- slide / fade out
	tween(title, { TextTransparency = 1, Position = UDim2.new(0.5, 0, 0.58, -24) }, 0.5)
	tween(sub, { TextTransparency = 1, Position = UDim2.new(0.5, 0, 0.74, -16) }, 0.5)
	tween(logoScale, { Scale = 1.35 }, 0.6, Enum.EasingStyle.Quint, Enum.EasingDirection.In)
	task.wait(0.3)
	tween(splash, { GroupTransparency = 1 }, 0.5)
	task.wait(0.35)
	if not unloaded then
		ready = true
		setMenuVisible(true)
		selectTab(aimTab, true)
	end
	task.wait(0.3)
	splash:Destroy()
end

task.spawn(function()
	local ok, err = pcall(playSplash)
	if not ok then
		warn("[AZX GROUB] splash error: " .. tostring(err))
		if not unloaded then
			ready = true
			setMenuVisible(true)
			selectTab(aimTab, true)
		end
	end
end)

print("[AZX GROUB] loaded | Drawing API: " .. tostring(hasDrawing))
