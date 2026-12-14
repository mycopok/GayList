-- Gay List: the widget kit. One palette, the game's own font and every control the windows are
-- built from. The look: a flat dark panel with a hairline steel-blue outline, grey caps labels,
-- gold titles, state shown in colour. The rainbow is the addon's own mark on top of that.

local ADDON, ns = ...

local Kit = {}
ns.Kit = Kit

local TEX = ns.MEDIA .. "Tex\\"

-- Every text is set in the game's own font: it has the letters of the client's language and
-- reads as a part of the game. The addon carries no font file (the banner title is pictures).

local C = {
	bg = { 0.040, 0.050, 0.070 }, -- window body
	line = { 0.300, 0.520, 0.700 }, -- the outline of windows and controls
	text = { 1.000, 1.000, 1.000 },
	sub = { 0.760, 0.780, 0.820 },
	mute = { 0.520, 0.540, 0.580 },
	gold = { 1.000, 0.820, 0.000 }, -- titles and labels: the game's own gold
	accent = { 0.898, 0.698, 0.298 }, -- icons and the main button: a warmer gold
	ok = { 0.250, 1.000, 0.250 },
	off = { 0.630, 0.630, 0.630 },
	amber = { 1.000, 0.690, 0.250 },
	danger = { 1.000, 0.380, 0.380 },
	clan = { 0.450, 0.780, 1.000 }, -- whose enemy he is: somebody of the clan
	friend = { 0.800, 0.620, 1.000 }, -- whose enemy he is: a friend who gave his list
	dark = { 0.070, 0.055, 0.020 }, -- text on the gold button
}
Kit.C = C

-- "ff6161": a colour as the game wants it inside a text.
Kit.Hex = ns.Hex

-- What a player on the list can have done, in the order it is shown everywhere: the field of his
-- entry, the small glyph (list rows), the painted picture (card, banner), the colour of the
-- number, the words on the card and on the banner.
Kit.STATS = {
	{ field = "kills", icon = "skull", art = "kill", color = C.danger, label = "STAT_KILLS", alert = "ALERT_KILLED" },
	{ field = "assists", icon = "users", art = "gang", color = C.amber, label = "STAT_ASSISTS", alert = "ALERT_GANG" },
	{ field = "revenge", icon = "sword", art = "revenge", color = C.ok, label = "STAT_REVENGE", alert = "ALERT_REVENGE" },
}

-- Motion ----------------------------------------------------------------------------------

local ease = {}
Kit.ease = ease
function ease.linear(t) return t end
function ease.outCubic(t) return 1 - (1 - t) ^ 3 end
function ease.inCubic(t) return t * t * t end
function ease.outBack(t) local u = t - 1 return 1 + 2.70158 * u ^ 3 + 1.70158 * u ^ 2 end
function ease.inOutSine(t) return 0.5 - 0.5 * math.cos(math.pi * t) end

local function clamp(v, lo, hi)
	if v < lo then return lo elseif v > hi then return hi end
	return v
end
Kit.Clamp = clamp

-- One driver for every small transition (hover, knob, scroll, fade). A new tween on the
-- same key replaces the running one.
local tweens, finished = {}, {}
local driver = CreateFrame("Frame")
driver:Hide()
driver:SetScript("OnUpdate", function(_, elapsed)
	for key, tw in pairs(tweens) do
		tw.t = tw.t + elapsed
		local p = tw.dur > 0 and clamp(tw.t / tw.dur, 0, 1) or 1
		-- a step that fails ends its tween: one journal line, not an error every frame
		local ok, err = pcall(tw.apply, tw.from + (tw.to - tw.from) * tw.ease(p))
		if not ok then
			ns.lastError = "tween: " .. tostring(err)
			ns.Log("ERROR %s", ns.lastError)
		end
		if p >= 1 or not ok then
			tweens[key] = nil
			if ok and tw.done then
				finished[#finished + 1] = tw.done
			end
		end
	end
	for i = 1, #finished do
		local done = finished[i]
		finished[i] = nil
		done()
	end
	if not next(tweens) then
		driver:Hide()
	end
end)

function Kit.Tween(key, from, to, dur, apply, easing, done)
	tweens[key] = { from = from, to = to, dur = dur, t = 0, apply = apply, ease = easing or ease.outCubic, done = done }
	driver:Show()
end

function Kit.StopTween(key)
	tweens[key] = nil
end

-- Position on the rainbow, 0..1 and cyclic, through the six flag colours.
function Kit.Rainbow(h)
	local pal = ns.RAINBOW
	local n = #pal
	local x = (h % 1) * n
	local i = math.floor(x)
	local f = x - i
	f = f * f * (3 - 2 * f)
	local a, b = pal[i % n + 1], pal[(i + 1) % n + 1]
	return a[1] + (b[1] - a[1]) * f, a[2] + (b[2] - a[2]) * f, a[3] + (b[3] - a[3]) * f
end

-- Size of one physical screen pixel in the frame's own units; text and thin lines moved by
-- whole pixels stay sharp.
function Kit.Pixel(frame)
	local _, height = GetPhysicalScreenSize()
	local scale = frame:GetEffectiveScale()
	if type(height) ~= "number" or height <= 0 or type(scale) ~= "number" or scale <= 0 then
		return 1
	end
	return 768 / height / scale
end

function Kit.Snap(value, pixel)
	return math.floor(value / pixel + 0.5) * pixel
end

-- Regions ---------------------------------------------------------------------------------

function Kit.Tex(parent, layer, file, sub)
	local tex = parent:CreateTexture(nil, layer or "ARTWORK", nil, sub)
	if file then
		tex:SetTexture(TEX .. file .. ".tga")
	end
	return tex
end

function Kit.Solid(parent, layer, r, g, b, a, sub)
	local tex = parent:CreateTexture(nil, layer or "ARTWORK", nil, sub)
	tex:SetColorTexture(r, g, b, a or 1)
	return tex
end

-- A flat area whose colour changes later (hover, state): white, tinted through its vertex colour.
function Kit.Fill(parent, layer, r, g, b, a, sub)
	local tex = parent:CreateTexture(nil, layer or "BACKGROUND", nil, sub)
	tex:SetColorTexture(1, 1, 1, 1)
	tex:SetVertexColor(r, g, b, a or 1)
	return tex
end

-- The hairline around a window or a control: four edges, one screen pixel thick or a whole
-- number of them, so it is never blurred.
function Kit.Outline(frame, layer, sub)
	local px = Kit.Pixel(frame)
	local t = math.max(px, math.floor(1 / px + 0.5) * px)
	local o = { parts = {} }
	local function edge(a, b, horizontal)
		local tex = frame:CreateTexture(nil, layer or "BORDER", nil, sub)
		tex:SetColorTexture(1, 1, 1, 1)
		tex:SetPoint(a, frame, a, 0, 0)
		tex:SetPoint(b, frame, b, 0, 0)
		if horizontal then
			tex:SetHeight(t)
		else
			tex:SetWidth(t)
		end
		o.parts[#o.parts + 1] = tex
	end
	edge("TOPLEFT", "TOPRIGHT", true)
	edge("BOTTOMLEFT", "BOTTOMRIGHT", true)
	edge("TOPLEFT", "BOTTOMLEFT", false)
	edge("TOPRIGHT", "BOTTOMRIGHT", false)
	function o:Color(r, g, b, a)
		for i = 1, 4 do
			self.parts[i]:SetVertexColor(r, g, b, a)
		end
	end
	o:Color(C.line[1], C.line[2], C.line[3], 0.9)
	return o
end

-- The background of a window: flat, dark, outlined.
function Kit.Panel(frame, alpha)
	local bg = Kit.Fill(frame, "BACKGROUND", C.bg[1], C.bg[2], C.bg[3], alpha or 0.94, -6)
	bg:SetAllPoints(frame)
	frame.outline = Kit.Outline(frame, "BORDER")
end

-- The addon's mark: a thin rainbow along the top edge of a window, inside its outline.
function Kit.Stripe(frame)
	local tex = Kit.Tex(frame, "ARTWORK", "rainbowbar")
	tex:SetHeight(2)
	tex:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -1)
	tex:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -1, -1)
	return tex
end

-- For textures that glide (sparkles): no snapping to the pixel grid.
function Kit.Smooth(tex)
	tex:SetSnapToPixelGrid(false)
	tex:SetTexelSnappingBias(0)
	return tex
end

-- Fonts. The game's own text font is a family: one file for each alphabet (Latin, Russian,
-- Korean, two Chinese), and the game draws a text with the file that has its letters. A text
-- given one file by hand (SetFont) is drawn with that file only: on the English client, whose
-- file is the Latin one, Russian names came out as empty boxes. So our texts get families as
-- well, made of the very files the game's standard font uses, in our own sizes.
local ALPHABETS = { "roman", "korean", "simplifiedchinese", "traditionalchinese", "russian" }
local families = {} -- "12 OUTLINE" -> font object; false when this client cannot make one

local function family(size, flags)
	local id = size .. " " .. flags
	local font = families[id]
	if font == nil then
		local ok, made = pcall(function()
			local members = {}
			for _, alphabet in ipairs(ALPHABETS) do
				local file = GameFontNormal:GetFontObjectForAlphabet(alphabet):GetFont()
				if type(file) == "string" then
					members[#members + 1] = { alphabet = alphabet, file = file, height = size, flags = flags }
				end
			end
			local object = CreateFontFamily("GayListFont" .. (id:gsub("[^0-9A-Z]", "_")), members)
			object:SetTextColor(1, 1, 1, 1) -- as a text with a plain file starts: white
			return object
		end)
		font = ok and made or false
		if not font and not ns.fontError then
			ns.fontError = tostring(made) -- for /gay debug: the texts fall back to the one file
		end
		families[id] = font
	end
	return font
end

-- The font of a text or of an input box.
local function setFont(object, size, flags)
	local font = family(size, flags)
	if font then
		object:SetFontObject(font)
	else
		object:SetFont(STANDARD_TEXT_FONT, size, flags)
	end
end

function Kit.Font(fs, size, flags)
	flags = flags or ""
	setFont(fs, size, flags)
	if flags == "" then
		-- the one-pixel shadow the game's own texts have
		fs:SetShadowColor(0, 0, 0, 0.85)
		fs:SetShadowOffset(1, -1)
	end
end

function Kit.Label(parent, size, color, layer)
	local fs = parent:CreateFontString(nil, layer or "OVERLAY")
	Kit.Font(fs, size)
	color = color or C.text
	fs:SetTextColor(color[1], color[2], color[3], color[4] or 1)
	fs:SetJustifyH("LEFT")
	fs:SetWordWrap(false)
	return fs
end

-- A grey caps line over a group of things.
function Kit.Caption(parent, text)
	local fs = Kit.Label(parent, 10, C.mute)
	fs:SetText(text)
	return fs
end

-- Small white glyphs, tinted: the same picture is gold, white under the mouse, grey when off.
function Kit.Icon(parent, name, size, color, layer)
	local tex = parent:CreateTexture(nil, layer or "ARTWORK")
	tex:SetTexture(TEX .. "i_" .. name .. ".tga", nil, nil, "TRILINEAR")
	tex:SetSize(size, size)
	color = color or C.text
	tex:SetVertexColor(color[1], color[2], color[3], color[4] or 1)
	return tex
end

-- The painted pictures (logo, kill, gang, revenge and the rest): full colour, never tinted,
-- in a hairline frame like the game's own icons.
function Kit.Art(parent, name, size)
	local tile = CreateFrame("Frame", nil, parent)
	tile:SetSize(size, size)
	tile.tex = tile:CreateTexture(nil, "ARTWORK")
	tile.tex:SetAllPoints(tile)
	tile.outline = Kit.Outline(tile, "OVERLAY")
	tile.outline:Color(0, 0, 0, 0.9)
	function tile:Set(picture)
		tile.tex:SetTexture(TEX .. "a_" .. picture .. ".tga", nil, nil, "TRILINEAR")
	end
	tile:Set(name)
	return tile
end

function Kit.Click()
	PlaySound(SOUNDKIT.U_CHAT_SCROLL_BUTTON)
end

-- Tooltips: the game's own, white title, warm body, a short delay so they do not flicker while
-- the mouse crosses the window.
local tipToken = 0

function Kit.ShowTip(owner, title, body, anchor)
	tipToken = tipToken + 1
	local mine = tipToken
	C_Timer.After(0.35, function()
		if mine ~= tipToken or not owner:IsVisible() then
			return
		end
		GameTooltip:SetOwner(owner, anchor or "ANCHOR_RIGHT")
		GameTooltip:SetText(title, 1, 1, 1)
		if body and body ~= "" then
			GameTooltip:AddLine(body, 1, 0.82, 0, true)
		end
		GameTooltip:Show()
	end)
end

function Kit.HideTip()
	tipToken = tipToken + 1
	GameTooltip:Hide()
end

local function lerp(a, b, t)
	return a + (b - a) * t
end

local function blend(c0, c1, t)
	return lerp(c0[1], c1[1], t), lerp(c0[2], c1[2], t), lerp(c0[3], c1[3], t), lerp(c0[4] or 1, c1[4] or 1, t)
end

-- Buttons ---------------------------------------------------------------------------------

local L1, L2, L3 = C.line[1], C.line[2], C.line[3]
local STYLES = {
	soft = { -- the ordinary button: outlined, gold words that turn white under the mouse
		bg = { 1, 1, 1, 0.05 }, bgH = { 1, 1, 1, 0.12 },
		bd = { L1, L2, L3, 0.55 }, bdH = { L1, L2, L3, 1 }, fg = C.gold, fgH = C.text,
	},
	primary = { -- the one main action of a window: filled with gold
		bg = { C.accent[1], C.accent[2], C.accent[3], 0.92 }, bgH = { 1.00, 0.80, 0.38, 1 },
		bd = { C.accent[1], C.accent[2], C.accent[3], 0 }, bdH = { 1, 1, 1, 0 }, fg = C.dark, fgH = C.dark, plain = true,
	},
	ghost = { -- icons in the corners: no box until the mouse is over them
		bg = { 1, 1, 1, 0 }, bgH = { 1, 1, 1, 0.08 },
		bd = { 1, 1, 1, 0 }, bdH = { 1, 1, 1, 0 }, fg = C.mute, fgH = C.text,
	},
	danger = {
		bg = { 1, 1, 1, 0.05 }, bgH = { 1, 0.30, 0.30, 0.14 },
		bd = { L1, L2, L3, 0.55 }, bdH = { 1, 0.40, 0.40, 0.9 }, fg = { 1, 0.52, 0.52 }, fgH = { 1, 0.72, 0.72 },
	},
	hot = { -- the armed "really remove?" state
		bg = { 0.80, 0.16, 0.16, 0.92 }, bgH = { 0.95, 0.24, 0.24, 1 },
		bd = { 1, 1, 1, 0 }, bdH = { 1, 1, 1, 0 }, fg = { 1, 1, 1 }, fgH = { 1, 1, 1 },
	},
}

-- o = { text, icon, style, w, h, size, iconSize, onClick, tip, tipBody, tipAnchor }
function Kit.Button(parent, o)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(o.w or 100, o.h or 24)
	b.bg = Kit.Fill(b, "BACKGROUND", 1, 1, 1, 0)
	b.bg:SetAllPoints(b)
	b.border = Kit.Outline(b, "BORDER")
	b.hover, b.down = 0, false
	b.style = STYLES[o.style or "soft"]

	if o.icon then
		b.icon = Kit.Icon(b, o.icon, o.iconSize or 14, C.text, "ARTWORK")
	end
	if o.text then
		b.label = Kit.Label(b, o.size or 12, C.text, "ARTWORK")
	end

	local function paint(h)
		b.hover = h
		local s = b.style
		b.bg:SetVertexColor(blend(s.bg, s.bgH, h))
		b.border:Color(blend(s.bd, s.bdH, h))
		local fr, fg, fb = blend(s.fg, s.fgH, h)
		if b.label then b.label:SetTextColor(fr, fg, fb) end
		if b.icon then b.icon:SetVertexColor(fr, fg, fb, 1) end
	end

	local function layout()
		local textW = b.label and b.label:GetStringWidth() or 0
		local iconW = b.icon and (b.icon:GetWidth() + (b.label and 6 or 0)) or 0
		local left = -(textW + iconW) / 2
		local shift = b.down and -1 or 0
		if b.icon then
			b.icon:ClearAllPoints()
			b.icon:SetPoint("LEFT", b, "CENTER", left, shift)
		end
		if b.label then
			b.label:ClearAllPoints()
			b.label:SetPoint("LEFT", b, "CENTER", left + iconW, shift)
		end
	end

	function b:SetLabel(text)
		if b.label then
			b.label:SetText(text)
			layout()
		end
	end

	function b:SetStyle(name)
		b.style = STYLES[name]
		if b.label then
			-- dark words on gold carry no shadow
			b.label:SetShadowOffset(b.style.plain and 0 or 1, b.style.plain and 0 or -1)
		end
		paint(b.hover)
	end

	function b:SetOn(on)
		b:SetEnabled(on and true or false)
		b:SetAlpha(on and 1 or 0.4)
	end

	b:SetScript("OnEnter", function()
		Kit.Tween(b, b.hover, 1, 0.12, paint)
		if o.tip then Kit.ShowTip(b, o.tip, o.tipBody, o.tipAnchor) end
	end)
	b:SetScript("OnLeave", function()
		Kit.Tween(b, b.hover, 0, 0.12, paint)
		if o.tip then Kit.HideTip() end
	end)
	b:SetScript("OnMouseDown", function() b.down = true layout() end)
	b:SetScript("OnMouseUp", function() b.down = false layout() end)
	b:SetScript("OnClick", function()
		Kit.Click()
		if o.onClick then o.onClick(b) end
	end)

	if o.text then b.label:SetText(o.text) end
	layout()
	b:SetStyle(o.style or "soft")
	return b
end

function Kit.IconButton(parent, icon, size, tip, tipBody, onClick, style)
	return Kit.Button(parent, {
		icon = icon, w = size, h = size, iconSize = math.floor(size * 0.52 + 0.5),
		style = style or "ghost", tip = tip, tipBody = tipBody, onClick = onClick,
	})
end

-- Switch: a dark slot when off, the rainbow when on -----------------------------------------

function Kit.Toggle(parent, get, set)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(36, 18)
	b.track = Kit.Fill(b, "BACKGROUND", 0, 0, 0, 0.45)
	b.track:SetAllPoints(b)
	b.fill = Kit.Tex(b, "BORDER", "rainbow")
	b.fill:SetPoint("TOPLEFT", b, "TOPLEFT", 1, -1)
	b.fill:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -1, 1)
	b.line = Kit.Outline(b, "ARTWORK")
	b.knob = Kit.Fill(b, "OVERLAY", 1, 1, 1, 1)
	b.knob:SetSize(12, 12)
	b.p = 0

	local function paint(p)
		b.p = p
		b.fill:SetVertexColor(1, 1, 1, p)
		b.line:Color(lerp(C.line[1], 1, p), lerp(C.line[2], 1, p), lerp(C.line[3], 1, p), lerp(0.55, 0.35, p))
		local k = lerp(0.50, 1, p)
		b.knob:SetVertexColor(k, k, k, 1)
		b.knob:SetPoint("LEFT", b, "LEFT", lerp(3, 21, p), 0)
	end

	function b:Refresh()
		Kit.StopTween(b)
		paint(get() and 1 or 0)
	end

	b:SetScript("OnClick", function()
		set(not get())
		Kit.Click()
		Kit.Tween(b, b.p, get() and 1 or 0, 0.16, paint) -- where it really is: a change may be refused
	end)
	b:Refresh()
	return b
end

-- Slider: a thin track filled with the rainbow, a flat white handle, the value on the right ----
-- o = { min, max, step, get, set, format, width }

function Kit.Slider(parent, o)
	local s = CreateFrame("Frame", nil, parent)
	local width = o.width or 170
	s:SetSize(width + 64, 20) -- the track, then room for the handle at full and the value
	s:EnableMouse(true)
	local trackW = width
	s.track = Kit.Solid(s, "BACKGROUND", 0.25, 0.25, 0.25, 0.9)
	s.track:SetSize(trackW, 4)
	s.track:SetPoint("LEFT", s, "LEFT", 0, 0)
	s.fill = Kit.Tex(s, "BORDER", "rainbow")
	s.fill:SetHeight(4)
	s.fill:SetPoint("LEFT", s.track, "LEFT", 0, 0)
	s.knob = Kit.Solid(s, "ARTWORK", 1, 1, 1, 1)
	s.knob:SetSize(6, 14)
	s.value = Kit.Label(s, 12, C.text)
	s.value:SetPoint("RIGHT", s, "RIGHT", 0, 0)
	s.value:SetJustifyH("RIGHT")

	local function paint(v)
		local p = clamp((v - o.min) / (o.max - o.min), 0, 1)
		s.fill:SetWidth(math.max(0.01, trackW * p))
		s.fill:SetTexCoord(0, math.max(0.001, p * 0.83), 0, 1)
		s.knob:SetPoint("CENTER", s.track, "LEFT", trackW * p, 0)
		s.value:SetText(o.format and o.format(v) or tostring(v))
	end

	local function fromCursor()
		local scale = s:GetEffectiveScale()
		local x = ns.R(GetCursorPosition())
		local left = s.track:GetLeft()
		if type(x) ~= "number" or type(left) ~= "number" or type(scale) ~= "number" or scale <= 0 then
			return
		end
		local p = clamp((x / scale - left) / trackW, 0, 1)
		local v = o.min + (o.max - o.min) * p
		v = math.floor(v / o.step + 0.5) * o.step
		v = clamp(v, o.min, o.max)
		if v ~= o.get() then
			o.set(v)
			paint(v)
		end
	end

	s:SetScript("OnMouseDown", function()
		s.drag = true
		fromCursor()
		s:SetScript("OnUpdate", fromCursor)
	end)
	s:SetScript("OnMouseUp", function()
		s.drag = false
		s:SetScript("OnUpdate", nil)
		if o.onRelease then o.onRelease(o.get()) end
	end)
	s:SetScript("OnHide", function()
		s.drag = false
		s:SetScript("OnUpdate", nil)
	end)

	function s:Refresh()
		paint(o.get())
	end
	s:Refresh()
	return s
end

-- Selector: the current choice in a box, the whole list in a drop-down ------------------------
-- All selectors share one drop-down frame. It closes on Esc, on a click anywhere else and on
-- the mouse wheel.

local menu

local function menuFrame()
	if menu then
		return menu
	end
	menu = CreateFrame("Frame", "GayListMenu", UIParent)
	menu:SetFrameStrata("FULLSCREEN_DIALOG")
	menu:SetFrameLevel(20)
	menu:SetClampedToScreen(true)
	menu:EnableMouse(true)
	menu:Hide()
	Kit.Panel(menu, 1) -- solid: it lies on top of other text
	table.insert(UISpecialFrames, "GayListMenu")
	menu.rows, menu.heads = {}, {}
	local catcher = CreateFrame("Button", nil, UIParent)
	catcher:SetFrameStrata("FULLSCREEN_DIALOG")
	catcher:SetFrameLevel(1)
	catcher:SetAllPoints(UIParent)
	catcher:EnableMouseWheel(true)
	catcher:SetScript("OnClick", function() menu:Hide() end)
	catcher:SetScript("OnMouseWheel", function() menu:Hide() end)
	catcher:Hide()
	menu.catcher = catcher
	menu:SetScript("OnShow", function() catcher:Show() end)
	menu:SetScript("OnHide", function()
		catcher:Hide()
		menu.owner = nil
	end)
	return menu
end
Kit.Menu = menuFrame

local MENU_ROW, MENU_PAD = 22, 4

local function menuRow(m, i)
	local row = m.rows[i]
	if row then
		return row
	end
	row = CreateFrame("Button", nil, m)
	row:SetHeight(MENU_ROW)
	row.lit = Kit.Fill(row, "BACKGROUND", 1, 1, 1, 0)
	row.lit:SetAllPoints(row)
	row.check = Kit.Icon(row, "check", 12, C.gold)
	row.check:SetPoint("LEFT", row, "LEFT", 7, 0)
	row.label = Kit.Label(row, 12, C.text)
	row.label:SetPoint("LEFT", row, "LEFT", 26, 0)
	row.label:SetPoint("RIGHT", row, "RIGHT", -8, 0)
	row:SetScript("OnEnter", function() row.lit:SetVertexColor(1, 1, 1, 0.10) end)
	row:SetScript("OnLeave", function() row.lit:SetVertexColor(1, 1, 1, 0) end)
	m.rows[i] = row
	return row
end

-- Fills the drop-down and shows it under its owner.
-- items = { { key, label, color } or { header = text } }, current: the key with the check mark,
-- pick(key): what a click on a line does.
local function openMenu(owner, items, current, width, pick)
	local m = menuFrame()
	local y, used, heads = -MENU_PAD, 0, 0
	for _, item in ipairs(items) do
		if item.header then
			heads = heads + 1
			local head = m.heads[heads]
			if not head then
				head = Kit.Caption(m, "")
				m.heads[heads] = head
			end
			head:ClearAllPoints()
			head:SetPoint("TOPLEFT", m, "TOPLEFT", 9, y - (used > 0 and 10 or 6))
			head:SetText(item.header)
			head:Show()
			y = y - (used > 0 and 24 or 20)
		else
			used = used + 1
			local row = menuRow(m, used)
			row.key = item[1]
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", m, "TOPLEFT", MENU_PAD, y)
			row:SetPoint("TOPRIGHT", m, "TOPRIGHT", -MENU_PAD, y)
			row.label:SetText(item[2])
			local on = current ~= nil and item[1] == current
			row.check:SetShown(on)
			local c = on and C.gold or item[3] or C.text
			row.label:SetTextColor(c[1], c[2], c[3])
			row:SetScript("OnClick", function()
				Kit.Click()
				pick(item[1])
			end)
			row:Show()
			y = y - MENU_ROW
		end
	end
	for i = used + 1, #m.rows do
		m.rows[i]:Hide()
	end
	for i = heads + 1, #m.heads do
		m.heads[i]:Hide()
	end
	m.count = used
	m:SetSize(width, -y + MENU_PAD)
	m:ClearAllPoints()
	m:SetPoint("TOPRIGHT", owner, "BOTTOMRIGHT", 0, -2)
	m.owner = owner
	m:Show()
	return m
end

-- A list to pick one line from, under any button: the friends in the game, for one.
-- Closes when a line is picked. A second call for the same owner closes it instead.
function Kit.Popup(owner, items, pick, width)
	local m = menuFrame()
	if m.owner == owner and m:IsShown() then
		m:Hide()
		return
	end
	openMenu(owner, items, nil, width or 200, function(key)
		m:Hide()
		pick(key)
	end)
end

-- o = { items = { { key, label } or { header = text } }, get, set, width, menuWidth, stay }
-- items may be a function that returns them: the list is then made anew every time it is shown.
-- stay: the list stays open after a choice (to try the sounds one after another)
function Kit.Select(parent, o)
	local s = CreateFrame("Button", nil, parent)
	s:SetSize(o.width or 190, 24)
	s.bg = Kit.Fill(s, "BACKGROUND", 0, 0, 0, 0.35)
	s.bg:SetAllPoints(s)
	s.line = Kit.Outline(s, "BORDER")
	s.label = Kit.Label(s, 12, C.text)
	s.label:SetPoint("LEFT", s, "LEFT", 9, 0)
	s.label:SetPoint("RIGHT", s, "RIGHT", -24, 0)
	s.arrow = Kit.Icon(s, "down", 12, C.accent)
	s.arrow:SetPoint("RIGHT", s, "RIGHT", -7, 0)
	s.menu = menuFrame()

	local function paint(h)
		s.h = h
		s.line:Color(C.line[1], C.line[2], C.line[3], lerp(0.55, 1, h))
		s.bg:SetVertexColor(lerp(0, 1, h), lerp(0, 1, h), lerp(0, 1, h), lerp(0.35, 0.08, h))
	end

	local function items()
		return type(o.items) == "function" and o.items() or o.items
	end

	function s:Refresh()
		local key = o.get()
		for _, item in ipairs(items()) do
			if item[1] == key then
				s.label:SetText(item[2])
				return
			end
		end
		s.label:SetText("")
	end

	function s:Open()
		openMenu(s, items(), o.get(), o.menuWidth or math.max(s:GetWidth(), 180), function(key)
			o.set(key)
			s:Refresh()
			if o.stay then
				s:Open()
			else
				s.menu:Hide()
			end
		end)
	end

	function s:Close()
		if s.menu.owner == s then
			s.menu:Hide()
		end
	end

	s:SetScript("OnEnter", function() Kit.Tween(s, s.h, 1, 0.12, paint) end)
	s:SetScript("OnLeave", function() Kit.Tween(s, s.h, 0, 0.12, paint) end)
	s:SetScript("OnClick", function()
		Kit.Click()
		if s.menu.owner == s and s.menu:IsShown() then
			s.menu:Hide()
		else
			s:Open()
		end
	end)
	s:SetScript("OnHide", function() s:Close() end)
	paint(0)
	s:Refresh()
	return s
end

-- Tabs: words with a rainbow underline that glides to the active one --------------------------
-- items = { { key, label, icon } }

function Kit.Tabs(parent, items, onSelect)
	local bar = CreateFrame("Frame", nil, parent)
	bar:SetHeight(30)
	bar.buttons = {}
	bar.line = bar:CreateTexture(nil, "OVERLAY")
	bar.line:SetTexture(TEX .. "rainbowbar.tga")
	bar.line:SetHeight(2)
	bar.x, bar.w = 0, 0

	local function place(x)
		bar.x = x
		bar.line:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", x, 0)
	end
	local function widen(w)
		bar.w = w
		bar.line:SetWidth(math.max(1, w))
	end

	local x = 0
	for i, item in ipairs(items) do
		local b = CreateFrame("Button", nil, bar)
		b.key = item[1]
		b.icon = Kit.Icon(b, item[3], 13, C.mute)
		b.icon:SetPoint("LEFT", b, "LEFT", 8, 0)
		b.label = Kit.Label(b, 13, C.mute)
		b.label:SetPoint("LEFT", b.icon, "RIGHT", 6, 0)
		b.label:SetText(item[2])
		local w = math.floor(8 + 13 + 6 + b.label:GetStringWidth() + 10 + 0.5)
		b:SetSize(w, 30)
		b:SetPoint("LEFT", bar, "LEFT", x, 0)
		b.x, b.w, b.h = x, w, 0
		x = x + w + 4
		local function paint(h)
			b.h = h
			local on = bar.active == b.key
			local c0, c1 = on and C.gold or C.mute, on and C.gold or C.text
			local r, g, bl = lerp(c0[1], c1[1], h), lerp(c0[2], c1[2], h), lerp(c0[3], c1[3], h)
			b.label:SetTextColor(r, g, bl)
			b.icon:SetVertexColor(r, g, bl, 1)
		end
		b.paint = paint
		b:SetScript("OnEnter", function() Kit.Tween(b, b.h, 1, 0.12, paint) end)
		b:SetScript("OnLeave", function() Kit.Tween(b, b.h, 0, 0.12, paint) end)
		b:SetScript("OnClick", function()
			if bar.active ~= b.key then
				Kit.Click()
				bar:Select(b.key)
				onSelect(b.key)
			end
		end)
		bar.buttons[i] = b
	end
	bar:SetWidth(x)

	function bar:Select(key, instant)
		bar.active = key
		for _, b in ipairs(bar.buttons) do
			b.paint(b.h)
			if b.key == key then
				if instant then
					Kit.StopTween(bar.line)
					Kit.StopTween(bar)
					place(b.x)
					widen(b.w)
				else
					Kit.Tween(bar.line, bar.x, b.x, 0.22, place)
					Kit.Tween(bar, bar.w, b.w, 0.22, widen)
				end
			end
		end
	end
	return bar
end

-- Segments: a few words in one row, one of them chosen (the sort order, the language) ---------
-- items = { { key, label } }

function Kit.Segments(parent, items, get, set)
	local bar = CreateFrame("Frame", nil, parent)
	bar:SetHeight(20)
	bar.buttons = {}
	local x = 0
	for i, item in ipairs(items) do
		local b = CreateFrame("Button", nil, bar)
		b.key = item[1]
		b.bg = Kit.Fill(b, "BACKGROUND", 1, 1, 1, 0)
		b.bg:SetAllPoints(b)
		b.label = Kit.Label(b, 11, C.mute)
		b.label:SetPoint("CENTER", b, "CENTER", 0, 0)
		b.label:SetText(item[2])
		local w = math.floor(b.label:GetStringWidth() + 16 + 0.5)
		b:SetSize(w, 20)
		b:SetPoint("LEFT", bar, "LEFT", x, 0)
		x = x + w + 2
		b.h = 0
		local function paint(h)
			b.h = h
			local on = get() == b.key
			b.bg:SetVertexColor(1, 1, 1, on and 0.12 or 0.07 * h)
			local c = on and C.gold or (h > 0.5 and C.text or C.mute)
			b.label:SetTextColor(c[1], c[2], c[3])
		end
		b.paint = paint
		b:SetScript("OnEnter", function() Kit.Tween(b, b.h, 1, 0.12, paint) end)
		b:SetScript("OnLeave", function() Kit.Tween(b, b.h, 0, 0.12, paint) end)
		b:SetScript("OnClick", function()
			if get() ~= b.key then
				Kit.Click()
				set(b.key)
				bar:Refresh()
			end
		end)
		bar.buttons[i] = b
	end
	bar:SetWidth(math.max(1, x - 2))
	function bar:Refresh()
		for _, b in ipairs(bar.buttons) do
			b.paint(b.h)
		end
	end
	-- New words on the same buttons (a number next to each, for one): labels[key] = text.
	function bar:SetLabels(labels)
		local at = 0
		for _, b in ipairs(bar.buttons) do
			if labels[b.key] then
				b.label:SetText(labels[b.key])
			end
			local w = math.floor(b.label:GetStringWidth() + 16 + 0.5)
			b:SetWidth(w)
			b:ClearAllPoints()
			b:SetPoint("LEFT", bar, "LEFT", at, 0)
			at = at + w + 2
		end
		bar:SetWidth(math.max(1, at - 2))
	end
	bar:Refresh()
	return bar
end

-- Text input ------------------------------------------------------------------------------
-- o = { placeholder, icon, max, multiline, height, clear, onChange(text, byUser), onEnter(text), onFocus(focused) }

function Kit.Input(parent, o)
	local box = CreateFrame("Frame", nil, parent)
	box:SetHeight(o.height or (o.multiline and 66 or 26))
	box.bg = Kit.Fill(box, "BACKGROUND", 0, 0, 0, 0.35)
	box.bg:SetAllPoints(box)
	box.border = Kit.Outline(box, "BORDER")

	local left = 9
	if o.icon then
		box.icon = Kit.Icon(box, o.icon, 13, C.mute)
		box.icon:SetPoint("LEFT", box, "LEFT", 8, 0)
		left = 27
	end

	local edit = CreateFrame("EditBox", nil, box)
	box.edit = edit
	edit:SetAllPoints(box)
	edit:SetAutoFocus(false)
	edit:SetMultiLine(o.multiline and true or false)
	edit:SetMaxLetters(o.max or 40)
	setFont(edit, 12, "")
	edit:SetTextColor(C.text[1], C.text[2], C.text[3])
	if o.multiline then
		box:SetClipsChildren(true)
		edit:SetTextInsets(left, 9, 7, 7)
	else
		edit:SetTextInsets(left, o.clear and 28 or 9, 0, 0)
	end

	box.hint = Kit.Label(box, 12, C.mute)
	if o.multiline then
		box.hint:SetPoint("TOPLEFT", box, "TOPLEFT", left, -7)
		box.hint:SetPoint("TOPRIGHT", box, "TOPRIGHT", -9, -7)
	else
		box.hint:SetPoint("LEFT", box, "LEFT", left, 0)
		box.hint:SetPoint("RIGHT", box, "RIGHT", o.clear and -28 or -9, 0)
	end
	box.hint:SetText(o.placeholder or "")

	box.focus, box.hover = false, false
	local function paint()
		if box.focus then
			box.border:Color(C.gold[1], C.gold[2], C.gold[3], 0.9)
		else
			box.border:Color(C.line[1], C.line[2], C.line[3], box.hover and 0.95 or 0.55)
		end
		if box.icon then
			local c = box.focus and C.gold or C.mute
			box.icon:SetVertexColor(c[1], c[2], c[3], 1)
		end
	end

	local function text()
		return edit:GetText() or ""
	end
	box.GetText = text
	function box:SetText(value)
		edit:SetText(value or "")
	end
	function box:Blur()
		edit:ClearFocus()
	end
	-- the whole text selected and ready for Ctrl+C
	function box:SelectAll()
		edit:SetFocus()
		edit:HighlightText()
	end

	if o.clear then
		box.clear = Kit.IconButton(box, "x", 20, nil, nil, function()
			edit:SetText("")
			edit:ClearFocus()
		end)
		box.clear:SetPoint("RIGHT", box, "RIGHT", -3, 0)
		box.clear:SetFrameLevel(edit:GetFrameLevel() + 2) -- above the edit box it sits on
		box.clear:Hide()
	end

	edit:SetScript("OnTextChanged", function(_, byUser)
		local value = text()
		box.hint:SetShown(value == "")
		if box.clear then box.clear:SetShown(value ~= "") end
		if o.onChange then o.onChange(value, byUser) end
	end)
	edit:SetScript("OnEnterPressed", function()
		if o.onEnter then o.onEnter(text()) end
		edit:ClearFocus()
	end)
	edit:SetScript("OnEscapePressed", function() edit:ClearFocus() end)
	edit:SetScript("OnEditFocusGained", function()
		box.focus = true
		paint()
		if o.onFocus then o.onFocus(true) end
	end)
	edit:SetScript("OnEditFocusLost", function()
		box.focus = false
		paint()
		if o.onFocus then o.onFocus(false) end
	end)
	edit:SetScript("OnEnter", function() box.hover = true paint() end)
	edit:SetScript("OnLeave", function() box.hover = false paint() end)
	paint()
	return box
end

-- Scroll area: clipped viewport, wheel with easing, thin thumb ---------------------------------

function Kit.Scroll(parent)
	local view = CreateFrame("Frame", nil, parent)
	view:SetClipsChildren(true)
	view:EnableMouseWheel(true)
	local content = CreateFrame("Frame", nil, view)
	view.content = content
	content:SetPoint("TOPLEFT", view, "TOPLEFT", 0, 0)
	content:SetPoint("TOPRIGHT", view, "TOPRIGHT", 0, 0)
	content:SetHeight(1)
	view.offset, view.target, view.contentHeight, view.viewHeight = 0, 0, 0, 0

	-- The thumb lives beside the clipped area, in the margin of the window.
	local rail = CreateFrame("Frame", nil, parent)
	rail:SetPoint("TOPLEFT", view, "TOPRIGHT", 5, 0)
	rail:SetPoint("BOTTOMLEFT", view, "BOTTOMRIGHT", 5, 0)
	rail:SetWidth(3)
	view.thumb = Kit.Solid(rail, "OVERLAY", C.line[1], C.line[2], C.line[3], 0.7)
	view.thumb:SetWidth(3)
	view.thumb:Hide()

	local function limit()
		return math.max(0, view.contentHeight - view.viewHeight)
	end

	local function apply(y)
		view.offset = y
		content:SetPoint("TOPLEFT", view, "TOPLEFT", 0, y)
		content:SetPoint("TOPRIGHT", view, "TOPRIGHT", 0, y)
		local max = limit()
		if max > 0 and view.viewHeight > 0 then
			local h = math.max(24, view.viewHeight * view.viewHeight / view.contentHeight)
			view.thumb:SetHeight(h)
			view.thumb:SetPoint("TOPLEFT", rail, "TOPLEFT", 0, -(view.viewHeight - h) * (y / max))
			view.thumb:Show()
		else
			view.thumb:Hide()
		end
		if view.onScroll then view.onScroll(y) end
	end

	-- viewHeight is passed in: the windows have fixed sizes, no need to ask the layout.
	function view:SetHeights(viewHeight, contentHeight)
		view.viewHeight, view.contentHeight = viewHeight, contentHeight
		content:SetHeight(math.max(1, contentHeight))
		view.target = clamp(view.target, 0, limit())
		Kit.StopTween(view)
		apply(clamp(view.offset, 0, limit()))
	end

	function view:ScrollTo(y, instant)
		view.target = clamp(y, 0, limit())
		if instant then
			Kit.StopTween(view)
			apply(view.target)
		else
			Kit.Tween(view, view.offset, view.target, 0.22, apply)
		end
	end

	view:SetScript("OnMouseWheel", function(_, delta)
		view:ScrollTo(view.target - delta * (view.wheelStep or 66))
	end)
	return view
end

-- Windows ---------------------------------------------------------------------------------
-- Every window of the addon: flat panel, the rainbow along the top, a gold title, a cross,
-- dragged by any empty spot, closed with Esc.
-- o = { name, title, strata, onClose, onMoved, solid }
-- solid: a window that comes up over another window of ours; a see-through one would mix
-- its text with the text under it

function Kit.Window(o)
	local f = CreateFrame("Frame", o.name, UIParent)
	f:SetFrameStrata(o.strata or "HIGH")
	f:SetToplevel(true)
	f:EnableMouse(true)
	f:SetMovable(true)
	f:SetClampedToScreen(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", function() f:StartMoving() end)
	f:SetScript("OnDragStop", function()
		f:StopMovingOrSizing()
		f:SetUserPlaced(false)
		if o.onMoved then o.onMoved(f) end
	end)
	f:Hide()
	Kit.Panel(f, o.solid and 1 or nil)
	f.stripe = Kit.Stripe(f)
	table.insert(UISpecialFrames, o.name)
	if o.title then
		f.title = Kit.Label(f, 14, C.gold)
		f.title:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -14)
		f.title:SetText(o.title)
	end
	f.close = Kit.IconButton(f, "x", 24, nil, nil, o.onClose or function() Kit.FadeOut(f) end)
	f.close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -8, -9)
	return f
end

function Kit.FadeIn(f, dur)
	Kit.StopTween(f)
	f:SetAlpha(0)
	f:Show()
	f:Raise()
	Kit.Tween(f, 0, 1, dur or 0.18, function(a) f:SetAlpha(a) end)
end

-- leaving is shorter than arriving
function Kit.FadeOut(f)
	if not f:IsShown() then
		return
	end
	Kit.Tween(f, f:GetAlpha(), 0, 0.10, function(a) f:SetAlpha(a) end, ease.inCubic, function()
		f:Hide()
		f:SetAlpha(1)
	end)
end

-- A question with two answers. One at a time: the next waits until this one is answered.
-- Esc and the cross mean "no"; so does silence for o.timeout seconds (o.late is true then).
-- o = { title, body, yes, no, onYes, onNo, timeout }

local ask, asking
local waiting = {}

local function answer(yes)
	local o = asking
	if not o then
		return
	end
	asking = nil
	ask:Hide()
	local fn = yes and o.onYes or o.onNo
	if fn then
		fn()
	end
	if not asking and waiting[1] then
		Kit.Ask(table.remove(waiting, 1))
	end
end

function Kit.Ask(o)
	if asking then
		waiting[#waiting + 1] = o
		return
	end
	if not ask then
		ask = Kit.Window({ name = "GayListAsk", title = "", strata = "DIALOG", solid = true, onClose = function() answer(false) end })
		ask:SetWidth(340)
		ask.body = Kit.Label(ask, 12, C.text)
		ask.body:SetPoint("TOPLEFT", ask, "TOPLEFT", 14, -40)
		ask.body:SetWidth(312)
		ask.body:SetWordWrap(true)
		ask.body:SetJustifyV("TOP")
		ask.body:SetSpacing(3)
		ask.yes = Kit.Button(ask, { text = "", style = "primary", w = 152, h = 26, onClick = function() answer(true) end })
		ask.yes:SetPoint("BOTTOMLEFT", ask, "BOTTOMLEFT", 14, 14)
		ask.no = Kit.Button(ask, { text = "", style = "soft", w = 152, h = 26, onClick = function() answer(false) end })
		ask.no:SetPoint("BOTTOMRIGHT", ask, "BOTTOMRIGHT", -14, 14)
		ask:SetScript("OnHide", function() answer(false) end) -- Esc
	end
	asking = o
	ask.title:SetText(o.title)
	ask.body:SetText(o.body)
	ask.yes:SetLabel(o.yes)
	ask.no:SetLabel(o.no)
	local height = ns.R(ask.body:GetStringHeight())
	ask:SetHeight(40 + (type(height) == "number" and height or 30) + 16 + 26 + 14)
	ask:ClearAllPoints()
	ask:SetPoint("CENTER", UIParent, "CENTER", 0, 150)
	Kit.FadeIn(ask)
	if o.timeout then
		C_Timer.After(o.timeout, function()
			if asking == o then
				o.late = true -- nobody answered: for those who tell silence from a "no"
				answer(false)
			end
		end)
	end
end

function Kit.Asking()
	return asking
end
