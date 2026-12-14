-- Gay List: the alert. A rainbow "GAY DETECTED" above the centre of the screen, a flash on the
-- screen edges and a sound, when somebody from the list comes into view.

local ADDON, ns = ...
local L, Kit = ns.L, ns.Kit
local ease, clamp = Kit.ease, Kit.Clamp

local Alert = {}
ns.Alert = Alert

local TEX = ns.MEDIA .. "Tex\\"

-- The title is laid out letter by letter (each has its own colour and bounce). A letter is a
-- picture, not text: as text the game left the A out on a friend's PC ("G Y DETECTED"). It does
-- not draw a glyph that gets too big on the screen, and the A is the widest of these. The
-- pictures (made by the build script: white face, black edge and shadow) come in three sizes, the
-- set closest to the size on the screen is used. Positions are the letter centres in em units
-- with kerning, measured from the font by the same script.
local TITLE = "GAY DETECTED"
local LETTER_CELL = 4 / 3 -- a letter picture is this many em wide and high
local LETTER_SETS = { 48, 96, 192 } -- the font size in pixels each set is drawn at: t48_a.tga
local EM_WIDTH = 8.322
local EM_CENTERS = { -3.7765, -2.989, -2.224, -1.712, -1.149, -0.3995, 0.264, 0.9275, 1.636, 2.335, 2.9985, 3.748 }
local TITLE_SIZE = 64

-- Vertical layout, from the centre of the banner. Under the name come up to three rows, only
-- those that have something to say: who he is, what he has done (icon, words, the count in
-- colour), the note. The lower rule closes the last row.
local Y_TOP_LINE, Y_TITLE, Y_NAME = 109, 62, 8
local ROWS_TOP = Y_NAME - 18 -- where the rows start
local ROW_WHO, ROW_STATS, ROW_NOTE = 24, 38, 28 -- their heights
local MAX_W = 840 -- no row is wider
local STAT_ICON, STAT_GAP, NOTE_ICON, ICON_PAD = 28, 28, 20, 8
local WHO_SIZE, STAT_SIZE, NOTE_SIZE = 15, 17, 15

-- The sounds, in the order of the menu: key, text key, seconds it plays, group it opens.
-- "raid" is the game's own raid warning and has no file.
local SOUNDS = {
	{ "whygay", "SOUND_WHYGAY", 1.6, "SOUND_GROUP_VOICE" },
	{ "gay", "SOUND_GAY", 1.7 },
	{ "hagay", "SOUND_HAGAY", 3.0 },
	{ "mgs", "SOUND_MGS", 1.5, "SOUND_GROUP_MEME" },
	{ "boom", "SOUND_BOOM", 1.2 },
	{ "airhorn", "SOUND_AIRHORN", 1.6 },
	{ "fanfare", "SOUND_FANFARE", 1.9, "SOUND_GROUP_TUNE" },
	{ "siren", "SOUND_SIREN", 1.3 },
	{ "ding", "SOUND_DING", 1.6 },
	{ "raid", "SOUND_RAID", 1.5, "SOUND_GROUP_GAME" },
}
local SOUND_LENGTH = {}
for _, sound in ipairs(SOUNDS) do
	SOUND_LENGTH[sound[1]] = sound[3]
end

-- For the menu of the settings: group headers and { key, name } lines.
function Alert.SoundItems()
	local items = {}
	for _, sound in ipairs(SOUNDS) do
		if sound[4] then
			items[#items + 1] = { header = L[sound[4]] }
		end
		items[#items + 1] = { sound[1], L[sound[2]] }
	end
	return items
end

local MOVER_W, MOVER_H = 760, 238 -- the box drawn around the banner while it is being placed

local banner, mover, flash
local state = { t = 0, duration = 5, items = {}, active = false, preview = false, nextTwinkle = 0, px = 1 }
local soundFree = 0 -- GetTime() when the sound that is playing ends

-- Sound -----------------------------------------------------------------------------------

function Alert.PlaySound(name)
	soundFree = GetTime() + (SOUND_LENGTH[name] or 1.5) + 0.25
	if SOUND_LENGTH[name] and name ~= "raid" then
		local ok, willPlay = pcall(PlaySoundFile, ns.MEDIA .. "Sound\\" .. name .. ".ogg", "Master")
		if ok and ns.R(willPlay) then
			return
		end
	end
	pcall(PlaySound, SOUNDKIT.RAID_WARNING, "Master")
end

-- Sparkles --------------------------------------------------------------------------------

local function spawn(f, t, x, y, dx, dy, life, size, fall)
	for _, sp in ipairs(f.sparks) do
		if not sp.life then
			sp.born, sp.life = t, life
			sp.x0, sp.y0, sp.dx, sp.dy, sp.fall = x, y, dx, dy, fall or 0
			sp.size = size
			sp.spin = (math.random() - 0.5) * 5
			sp.r, sp.g, sp.b = Kit.Rainbow(math.random())
			return
		end
	end
end

local function burst(f, t)
	local half = EM_WIDTH * TITLE_SIZE / 2
	for _ = 1, 26 do
		local angle = math.random() * math.pi * 2
		local reach = 90 + math.random() * 250
		spawn(f, t + math.random() * 0.12, (math.random() - 0.5) * half * 1.6, Y_TITLE + (math.random() - 0.5) * 30,
			math.cos(angle) * reach * 1.5, math.sin(angle) * reach * 0.62, 0.75 + math.random() * 0.6,
			18 + math.random() * 30, 26)
	end
end

-- The banner ------------------------------------------------------------------------------

local function update(f, elapsed)
	local s = state
	s.t = s.t + math.min(elapsed, 0.1)
	local t = s.t

	local out = 0
	if not s.preview then
		out = clamp((t - (s.duration - 0.6)) / 0.6, 0, 1)
		if out >= 1 then
			s.active = false
			f:Hide()
			return
		end
	end
	f:SetAlpha(1 - out * out)

	local intro = clamp(t / 0.18, 0, 1)
	f.band:SetVertexColor(0, 0, 0, 0.76 * intro)
	local gr, gg, gb = Kit.Rainbow(t * 0.22)
	f.glow:SetVertexColor(gr, gg, gb, (0.30 + 0.10 * math.sin(t * 3.1)) * intro)

	-- the opening flash along the title
	if t < 0.5 then
		local p = t / 0.5
		f.streak:SetSize(300 + 1000 * ease.outCubic(p), 50)
		f.streak:SetVertexColor(1, 1, 1, (1 - p) ^ 2)
		f.streak:Show()
	else
		f.streak:Hide()
	end

	-- two rainbow rules that grow from the centre and keep flowing
	local width = math.max(1, 450 * ease.outCubic(clamp((t - 0.08) / 0.45, 0, 1)))
	local span, u = width / 450, t * 0.35
	for i = 1, 2 do
		f.lineL[i]:SetWidth(width)
		f.lineL[i]:SetTexCoord(u - span, u, 0, 1)
		f.lineR[i]:SetWidth(width)
		f.lineR[i]:SetTexCoord(u, u + span, 0, 1)
	end

	-- letters drop in one after another, then ride a wave while the rainbow runs through them
	local px = s.px
	for i, fs in ipairs(f.letters) do
		local lt = t - 0.06 - (i - 1) * 0.038
		if lt <= 0 then
			fs:SetVertexColor(1, 1, 1, 0)
		else
			local drop = (1 - ease.outBack(clamp(lt / 0.30, 0, 1))) * 40
			local wave = math.sin(t * 5.2 - i * 0.62) * 4.5 * clamp((lt - 0.30) / 0.4, 0, 1)
			fs:SetPoint("CENTER", f, "CENTER", fs.x, Kit.Snap(Y_TITLE + drop + wave, px))
			local r, g, b = Kit.Rainbow(i * 0.055 - t * 0.42)
			fs:SetVertexColor(r, g, b, clamp(lt / 0.10, 0, 1))
		end
	end

	-- the name, then the rows under it: the stats hop in one after another
	f.name:SetAlpha(clamp((t - 0.34) / 0.25, 0, 1))
	f.who:SetAlpha(clamp((t - 0.42) / 0.22, 0, 1))
	for i, chip in ipairs(f.chips) do
		if chip:IsShown() then
			local p = clamp((t - 0.48 - (i - 1) * 0.07) / 0.26, 0, 1)
			chip:SetAlpha(clamp(p * 2, 0, 1))
			chip:SetPoint("LEFT", f, "CENTER", chip.x, Kit.Snap(chip.y + (1 - ease.outBack(p)) * 12, px))
		end
	end
	f.note:SetAlpha(clamp((t - 0.66) / 0.24, 0, 1))

	for _, sp in ipairs(f.sparks) do
		if sp.life then
			local p = (t - sp.born) / sp.life
			if p >= 1 then
				sp.life = nil
				sp:Hide()
			elseif p >= 0 then
				local e = ease.outCubic(p)
				local pulse = math.sin(math.pi * p)
				local size = sp.size * (0.5 + 0.5 * pulse)
				sp:SetPoint("CENTER", f, "CENTER", sp.x0 + sp.dx * e, sp.y0 + sp.dy * e - sp.fall * p * p)
				sp:SetSize(size, size)
				sp:SetRotation(sp.spin * (t - sp.born))
				sp:SetVertexColor(sp.r, sp.g, sp.b, pulse ^ 0.7)
				sp:Show()
			end
		end
	end
	if t > 0.5 and t >= s.nextTwinkle and out == 0 then
		s.nextTwinkle = t + 0.08
		local half = EM_WIDTH * TITLE_SIZE / 2
		spawn(f, t, (math.random() - 0.5) * (half * 2 + 60), Y_TITLE + (math.random() - 0.5) * 78, 0, 0,
			0.45 + math.random() * 0.3, 14 + math.random() * 22)
	end
end

local function build()
	local f = CreateFrame("Frame", "GayListAlert", UIParent)
	banner = f
	f:SetSize(900, 238)
	f:SetFrameStrata("FULLSCREEN_DIALOG")
	f:Hide()

	f.band = Kit.Tex(f, "BACKGROUND", "band")
	f.band:SetSize(1280, 330)
	f.band:SetPoint("CENTER", f, "CENTER", 0, 0)

	f.glow = Kit.Tex(f, "BACKGROUND", "glow", 1)
	f.glow:SetBlendMode("ADD")
	f.glow:SetSize(1000, 300)
	f.glow:SetPoint("CENTER", f, "CENTER", 0, Y_TITLE - 6)

	f.streak = Kit.Tex(f, "ARTWORK", "streak")
	f.streak:SetBlendMode("ADD")
	f.streak:SetPoint("CENTER", f, "CENTER", 0, Y_TITLE)

	-- Each rule is two halves that fade towards the ends; the fade is a vertex gradient,
	-- so these four textures never get a colour or an alpha of their own afterwards.
	local solid, clear = CreateColor(1, 1, 1, 1), CreateColor(1, 1, 1, 0)
	f.lineL, f.lineR = {}, {}
	for i, y in ipairs({ Y_TOP_LINE, ROWS_TOP - 10 }) do -- the lower one moves with the rows: setTexts
		local left = f:CreateTexture(nil, "ARTWORK")
		left:SetTexture(TEX .. "rainbow.tga", "REPEAT", "REPEAT")
		left:SetHeight(3)
		left:SetPoint("RIGHT", f, "CENTER", 0, y)
		left:SetGradient("HORIZONTAL", clear, solid)
		local right = f:CreateTexture(nil, "ARTWORK")
		right:SetTexture(TEX .. "rainbow.tga", "REPEAT", "REPEAT")
		right:SetHeight(3)
		right:SetPoint("LEFT", f, "CENTER", 0, y)
		right:SetGradient("HORIZONTAL", solid, clear)
		f.lineL[i], f.lineR[i] = left, right
	end

	-- The letters: each on a level of its own, left to right, so a letter always lies on the
	-- edge of the one before it. Their pictures are chosen in pickLetters.
	f.letters = {}
	for i = 1, #TITLE do
		local ch = TITLE:sub(i, i)
		if ch ~= " " then
			local tex = f:CreateTexture(nil, "OVERLAY", nil, #f.letters - 8)
			tex.ch = ch:lower()
			tex.x = EM_CENTERS[i] * TITLE_SIZE
			tex:SetSize(LETTER_CELL * TITLE_SIZE, LETTER_CELL * TITLE_SIZE)
			tex:SetPoint("CENTER", f, "CENTER", tex.x, Y_TITLE)
			f.letters[#f.letters + 1] = tex
		end
	end

	f.name = f:CreateFontString(nil, "OVERLAY")
	Kit.Font(f.name, 28, "OUTLINE")
	f.name:SetShadowColor(0, 0, 0, 0.85)
	f.name:SetShadowOffset(1, -2)
	f.name:SetPoint("CENTER", f, "CENTER", 0, Y_NAME)
	f.name:SetWidth(840) -- one line each: a long note is cut with dots
	f.name:SetWordWrap(false)

	-- who he is: level, race, class (or how many from the list are around)
	f.who = f:CreateFontString(nil, "OVERLAY")
	Kit.Font(f.who, WHO_SIZE, "OUTLINE")
	f.who:SetTextColor(0.90, 0.90, 0.94)
	f.who:SetWidth(MAX_W)
	f.who:SetWordWrap(false)

	-- what he has done: built when first needed, see chipAt
	f.chips = {}

	-- the note: its picture and one line, cut with dots when it is long
	f.note = CreateFrame("Frame", nil, f)
	f.note.art = Kit.Art(f.note, "note", NOTE_ICON)
	f.note.art:SetPoint("LEFT", f.note, "LEFT", 0, 0)
	f.note.text = f.note:CreateFontString(nil, "OVERLAY")
	Kit.Font(f.note.text, NOTE_SIZE, "OUTLINE")
	f.note.text:SetPoint("LEFT", f.note.art, "RIGHT", ICON_PAD, 0)
	f.note.text:SetWidth(MAX_W - 80 - NOTE_ICON - ICON_PAD)
	f.note.text:SetJustifyH("LEFT")
	f.note.text:SetWordWrap(false)
	f.note:Hide()

	f.sparks = {}
	for i = 1, 44 do
		local sp = Kit.Smooth(Kit.Tex(f, "ARTWORK", "star", 7)) -- behind the letters
		sp:SetBlendMode("ADD")
		sp:Hide()
		f.sparks[i] = sp
	end

	-- A frame that fails takes the banner down instead of raising an error sixty times a second.
	f:SetScript("OnUpdate", function(self, elapsed)
		local ok, err = pcall(update, self, elapsed)
		if not ok then
			state.active, state.preview = false, false
			self:Hide()
			ns.lastError = "banner: " .. tostring(err)
			ns.Log("ERROR %s", ns.lastError)
		end
	end)
	return f
end

-- Screen edges ----------------------------------------------------------------------------

local function flashUpdate(f, elapsed)
	f.t = f.t + math.min(elapsed, 0.1)
	local p = f.t / 1.0
	if p >= 1 then
		f:Hide()
		return
	end
	local r, g, b = Kit.Rainbow(f.t * 1.4)
	local a = math.sin(math.pi * ((p * 2) % 1)) ^ 2 * 0.55 * (1 - p * 0.5)
	for i = 1, 4 do
		f.edges[i]:SetVertexColor(r, g, b, a)
	end
end

local function playFlash()
	if not ns.opt.flash then
		return
	end
	if not flash then
		flash = CreateFrame("Frame", nil, UIParent)
		flash:SetAllPoints(UIParent)
		flash:SetFrameStrata("BACKGROUND")
		local top = Kit.Tex(flash, "BACKGROUND", "edge_v")
		top:SetPoint("TOPLEFT", flash, "TOPLEFT", 0, 0)
		top:SetPoint("TOPRIGHT", flash, "TOPRIGHT", 0, 0)
		top:SetHeight(150)
		local bottom = Kit.Tex(flash, "BACKGROUND", "edge_v")
		bottom:SetTexCoord(0, 1, 1, 0)
		bottom:SetPoint("BOTTOMLEFT", flash, "BOTTOMLEFT", 0, 0)
		bottom:SetPoint("BOTTOMRIGHT", flash, "BOTTOMRIGHT", 0, 0)
		bottom:SetHeight(150)
		local left = Kit.Tex(flash, "BACKGROUND", "edge_h")
		left:SetPoint("TOPLEFT", flash, "TOPLEFT", 0, 0)
		left:SetPoint("BOTTOMLEFT", flash, "BOTTOMLEFT", 0, 0)
		left:SetWidth(150)
		local right = Kit.Tex(flash, "BACKGROUND", "edge_h")
		right:SetTexCoord(1, 0, 0, 1)
		right:SetPoint("TOPRIGHT", flash, "TOPRIGHT", 0, 0)
		right:SetPoint("BOTTOMRIGHT", flash, "BOTTOMRIGHT", 0, 0)
		right:SetWidth(150)
		flash.edges = { top, bottom, left, right }
		for i = 1, 4 do
			flash.edges[i]:SetBlendMode("ADD")
		end
		flash:SetScript("OnUpdate", function(self, elapsed)
			if not pcall(flashUpdate, self, elapsed) then
				self:Hide()
			end
		end)
	end
	flash.t = 0
	flash:Show()
end

-- Texts -----------------------------------------------------------------------------------

-- "3 раза" in the colour of its stat.
local function counted(color, n)
	return "|cff" .. Kit.Hex(color) .. ns.Times(n) .. "|r"
end

-- What the rows under the name say about one player. Returns who he is, the stats as
-- { picture, text }, the note and whether the note is our own.
local function describe(item)
	local entry = item.entry
	local who = ns.Describe({
		level = item.level or entry.level,
		race = item.race or entry.race, raceFile = item.raceFile or entry.raceFile,
		class = item.class or entry.class, classLoc = item.classLoc or entry.classLoc,
	})
	local stats = {}
	for _, stat in ipairs(Kit.STATS) do
		local n = entry[stat.field] or 0
		if n > 0 then
			stats[#stats + 1] = { stat.art, string.format(L[stat.alert], counted(stat.color, n)) }
		end
	end
	local holders = ns.Clan.Holders(entry)
	if ns.IsOwn(entry) then
		-- our own: the counters say it all
	elseif holders then
		-- he never touched us: he is here because of the clan, and that comes first
		local kills = 0
		for _, holder in ipairs(holders) do
			kills = kills + holder.kills
		end
		if kills > 0 then
			table.insert(stats, 1, { "horn", string.format(#holders == 1 and L.ALERT_CLAN_KILLS_ONE or L.ALERT_CLAN_KILLS,
				ns.Clan.Names(holders), counted(Kit.C.danger, kills)) })
		else
			table.insert(stats, 1, { "horn", string.format(L.ALERT_CLAN, ns.Clan.Names(holders)) })
		end
	elseif entry.from then
		-- or because of a friend
		if (entry.fromKills or 0) > 0 then
			table.insert(stats, 1, { "horn", string.format(L.ALERT_FRIEND_KILLS, entry.from, counted(Kit.C.danger, entry.fromKills)) })
		else
			table.insert(stats, 1, { "horn", string.format(L.ALERT_FRIEND, entry.from) })
		end
	end
	if entry.note and entry.note ~= "" then
		return who, stats, entry.note, true
	end
	-- the row above names the one clanmate, or the friend, whose enemy he is: his note needs no name then
	local borrowed = not ns.IsOwn(entry)
	local theirs, whose = ns.Clan.Note(entry)
	if theirs then
		return who, stats, ns.NoteBy(whose, theirs, borrowed and not holders[2]), false
	elseif ns.FriendOf(entry) and entry.fromNote and entry.fromNote ~= "" then
		return who, stats, ns.NoteBy(entry.from, entry.fromNote, borrowed and not holders), false
	end
	return who, stats, nil, false
end

-- How wide the game draws a line; a guess by its length when the game will not say.
local function widthOf(fs, size)
	local width = ns.R(fs:GetStringWidth())
	if type(width) == "number" and width > 0 then
		return width
	end
	return #(fs:GetText() or "") * size * 0.3
end

-- One stat: its picture, then the words with the count in colour.
local function chipAt(f, i)
	local chip = f.chips[i]
	if not chip then
		chip = CreateFrame("Frame", nil, f)
		chip:SetHeight(STAT_ICON)
		chip.art = Kit.Art(chip, "kill", STAT_ICON)
		chip.art:SetPoint("LEFT", chip, "LEFT", 0, 0)
		chip.text = chip:CreateFontString(nil, "OVERLAY")
		Kit.Font(chip.text, STAT_SIZE, "OUTLINE")
		chip.text:SetTextColor(1, 1, 1)
		chip.text:SetPoint("LEFT", chip.art, "RIGHT", ICON_PAD, 0)
		chip:Hide()
		f.chips[i] = chip
	end
	return chip
end

-- Fills the name and the rows under it, and puts the lower rule under the last row.
local function setTexts(f)
	local items = state.items
	local names = {}
	for i = 1, math.min(#items, 3) do
		names[i] = "|cff" .. ns.ClassHex(items[i].class) .. items[i].name .. "|r"
	end
	local line = table.concat(names, ",  ")
	if #items > 3 then
		line = line .. "  +" .. (#items - 3)
	end
	f.name:SetText(line)

	local who, stats, note, own
	if #items == 1 then
		who, stats, note, own = describe(items[1])
	else
		who, stats = string.format(L.ALERT_MANY, #items), {} -- several at once: only how many
	end
	local y = ROWS_TOP

	f.who:SetText(who or "")
	if who and who ~= "" then
		f.who:SetPoint("CENTER", f, "CENTER", 0, y - ROW_WHO / 2)
		f.who:Show()
		y = y - ROW_WHO
	else
		f.who:Hide()
	end

	-- the stats, side by side around the centre; one that does not fit any more is left out
	local total, used = 0, 0
	for i, stat in ipairs(stats) do
		local chip = chipAt(f, i)
		chip.art:Set(stat[1])
		chip.text:SetText(stat[2])
		chip.w = STAT_ICON + ICON_PAD + widthOf(chip.text, STAT_SIZE)
		local wider = total + chip.w + (used > 0 and STAT_GAP or 0)
		if wider > MAX_W and used > 0 then
			break
		end
		total, used = wider, i
	end
	local x = -total / 2
	for i, chip in ipairs(f.chips) do
		if i <= used then
			chip.x, chip.y = x, y - ROW_STATS / 2
			chip:SetWidth(chip.w)
			chip:ClearAllPoints()
			chip:SetPoint("LEFT", f, "CENTER", chip.x, chip.y)
			chip:Show()
			x = x + chip.w + STAT_GAP
		else
			chip:Hide()
		end
	end
	if used > 0 then
		y = y - ROW_STATS
	end

	if note then
		local text = f.note.text
		text:SetText(note)
		if own then
			text:SetTextColor(Kit.C.gold[1], Kit.C.gold[2], Kit.C.gold[3])
		else
			text:SetTextColor(0.90, 0.90, 0.94)
		end
		f.note:SetSize(NOTE_ICON + ICON_PAD + math.min(widthOf(text, NOTE_SIZE), text:GetWidth()), NOTE_ICON)
		f.note:ClearAllPoints()
		f.note:SetPoint("CENTER", f, "CENTER", 0, y - ROW_NOTE / 2)
		f.note:Show()
		y = y - ROW_NOTE
	else
		f.note:Hide()
	end

	local bottom = y - 10
	f.lineL[2]:SetPoint("RIGHT", f, "CENTER", 0, bottom)
	f.lineR[2]:SetPoint("LEFT", f, "CENTER", 0, bottom)
	-- the dark cloud behind it all is as tall as what it has to carry
	f.band:SetSize(1280, (Y_TOP_LINE - bottom) * 2)
	f.band:SetPoint("CENTER", f, "CENTER", 0, (Y_TOP_LINE + bottom) / 2)
end

-- The set of letter pictures drawn closest to the size the title has on this screen: the
-- smallest one the game does not have to stretch by more than a tenth.
local function pickLetters(f)
	local size = TITLE_SIZE / state.px
	local set = LETTER_SETS[#LETTER_SETS]
	for _, drawn in ipairs(LETTER_SETS) do
		if size <= drawn * 1.1 then
			set = drawn
			break
		end
	end
	if f.letterSet ~= set then
		f.letterSet = set
		for _, tex in ipairs(f.letters) do
			tex:SetTexture(TEX .. "t" .. set .. "_" .. tex.ch .. ".tga", nil, nil, "TRILINEAR")
		end
	end
end

function Alert.Place()
	local f = banner
	if not f then
		return
	end
	local scale = ns.opt.scale
	f:SetScale(scale)
	f:ClearAllPoints()
	if mover and mover:IsShown() then
		f:SetPoint("CENTER", mover, "CENTER", 0, 0)
	else
		f:SetPoint("CENTER", UIParent, "CENTER", ns.opt.alertX / scale, ns.opt.alertY / scale)
	end
	state.px = Kit.Pixel(f)
	pickLetters(f)
end

local function start(f)
	state.t, state.nextTwinkle, state.active = 0, 0, true
	state.duration = ns.opt.duration
	for _, sp in ipairs(f.sparks) do
		sp.life = nil
		sp:Hide()
	end
	Alert.Place()
	setTexts(f)
	burst(f, 0.08)
	f:SetAlpha(1)
	f:Show()
end

local OWN_SOUND = { clan = "soundClan", friend = "soundFriend" }

-- The sound for an enemy of the clan or of a friend, when it has one of its own.
function Alert.SoundFor(whose)
	local name = OWN_SOUND[whose] and ns.opt[OWN_SOUND[whose]]
	return SOUND_LENGTH[name] and name or ns.opt.soundName
end

-- entry: the list entry. info: what the scan read about the player in view (may be nil).
-- quiet: no sound this time. whose: "mine", "clan" or "friend", for the choice of the sound.
function Alert.Fire(entry, info, quiet, whose)
	local opt = ns.opt
	local now = GetTime()
	if opt.sound and not quiet and now >= soundFree then -- never two at once: the next waits for this one to end
		Alert.PlaySound(Alert.SoundFor(whose))
	end
	if not opt.alert or state.preview then
		return
	end
	local f = banner or build()
	local item = {
		entry = entry,
		name = info and info.name or entry.name,
		class = info and info.class or entry.class,
		classLoc = info and info.classLoc,
		race = info and info.race,
		raceFile = info and info.raceFile,
		level = info and info.level,
	}
	if state.active and state.t < state.duration - 0.6 then
		-- already on screen: one more name, and the banner stays up
		local known = false
		for _, other in ipairs(state.items) do
			if other.name == item.name then
				known = true
			end
		end
		if not known then
			state.items[#state.items + 1] = item
		end
		state.t = math.min(state.t, 1.2)
		setTexts(f)
		burst(f, state.t)
	else
		state.items = { item }
		start(f)
	end
	playFlash()
end

function Alert.Sample()
	return {
		name = L.TEST_NAME, class = "WARRIOR", classLoc = L.TEST_CLASS, race = L.TEST_RACE, raceFile = "Orc", level = 60,
		kills = 3, assists = 2, revenge = 1, note = L.TEST_NOTE,
	}
end

function Alert.Test()
	if state.preview then
		return
	end
	if not ns.opt.alert and not ns.opt.sound then
		ns.Print(L.TEST_ALL_OFF)
		return
	end
	state.active = false
	soundFree = 0
	Alert.Fire(Alert.Sample(), nil)
end

-- Moving the banner ---------------------------------------------------------------------------

local function saveMover()
	local cx, cy = mover:GetCenter()
	local ux, uy = UIParent:GetCenter()
	if not (cx and cy and ux and uy) then
		return
	end
	ns.opt.alertX = math.floor(cx - ux + 0.5)
	ns.opt.alertY = math.floor(cy - uy + 0.5)
	mover:ClearAllPoints()
	mover:SetPoint("CENTER", UIParent, "CENTER", ns.opt.alertX, ns.opt.alertY)
end

function Alert.Lock()
	if not (mover and mover:IsShown()) then
		return
	end
	mover:Hide()
	state.preview, state.active = false, false
	banner:Hide()
	Alert.Place()
	ns.Fire("MOVER_CLOSED")
end

function Alert.IsUnlocked()
	return mover ~= nil and mover:IsShown()
end

function Alert.Unlock()
	local f = banner or build()
	if not mover then
		mover = CreateFrame("Frame", "GayListMover", UIParent)
		mover:SetFrameStrata("DIALOG")
		mover:SetMovable(true)
		mover:EnableMouse(true)
		mover:RegisterForDrag("LeftButton")
		mover:SetClampedToScreen(true)
		Kit.Panel(mover, 0.45)
		local hint = mover:CreateFontString(nil, "OVERLAY")
		Kit.Font(hint, 13, "OUTLINE")
		hint:SetTextColor(Kit.C.gold[1], Kit.C.gold[2], Kit.C.gold[3])
		hint:SetPoint("BOTTOM", mover, "TOP", 0, 8)
		hint:SetText(L.MOVER_HINT)
		local done = Kit.Button(mover, { text = L.MOVER_DONE, style = "primary", w = 114, h = 26, onClick = Alert.Lock })
		done:SetPoint("TOPRIGHT", mover, "BOTTOM", -4, -10)
		local reset = Kit.Button(mover, {
			text = L.MOVER_RESET, style = "soft", w = 114, h = 26,
			onClick = function()
				ns.opt.alertX, ns.opt.alertY = ns.DEFAULTS.alertX, ns.DEFAULTS.alertY
				mover:ClearAllPoints()
				mover:SetPoint("CENTER", UIParent, "CENTER", ns.opt.alertX, ns.opt.alertY)
			end,
		})
		reset:SetPoint("TOPLEFT", mover, "BOTTOM", 4, -10)
		-- the two buttons hang below the box, in the open: a dark plate keeps them readable
		for _, button in ipairs({ done, reset }) do
			local plate = Kit.Solid(button, "BACKGROUND", Kit.C.bg[1], Kit.C.bg[2], Kit.C.bg[3], 0.9, -1)
			plate:SetAllPoints(button)
		end
		mover.done, mover.reset = done, reset
		mover:SetScript("OnDragStart", function() mover:StartMoving() end)
		mover:SetScript("OnDragStop", function()
			mover:StopMovingOrSizing()
			mover:SetUserPlaced(false)
			saveMover()
		end)
	end
	local scale = ns.opt.scale
	mover:SetSize(MOVER_W * scale, MOVER_H * scale)
	mover:ClearAllPoints()
	mover:SetPoint("CENTER", UIParent, "CENTER", ns.opt.alertX, ns.opt.alertY)
	mover:Show()
	state.preview = true
	state.items = { { entry = Alert.Sample(), name = L.TEST_NAME, class = "WARRIOR" } }
	start(f)
end

-- The settings change the size while the banner is being placed.
function Alert.Refresh()
	if mover and mover:IsShown() then
		local scale = ns.opt.scale
		mover:SetSize(MOVER_W * scale, MOVER_H * scale)
	end
	Alert.Place()
end
