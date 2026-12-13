-- Gay List: the first-run screen. What the addon does in five lines, the language, and the one
-- game setting it cannot work without. Shown once after installing; later from the "i" button
-- of the window or /gay intro.

local ADDON, ns = ...
local L, Kit = ns.L, ns.Kit
local C = Kit.C

local INTRO_VERSION = 2 -- raise it to show the screen again after a big change
local W, PAD, ART = 440, 16, 36

local intro
local pending = false -- first login happened in combat: wait for the fight to end

-- the painted picture and the two text keys of each step
local STEPS = {
	{ "kill", "INTRO_1_T", "INTRO_1_D" },
	{ "note", "INTRO_2_T", "INTRO_2_D" },
	{ "detected", "INTRO_3_T", "INTRO_3_D" },
	{ "revenge", "INTRO_4_T", "INTRO_4_D" },
	{ "horn", "INTRO_5_T", "INTRO_5_D" },
}

local function refresh()
	local on = ns.NameplatesOn() ~= false
	intro.plates:SetText(L.STATUS_LABEL .. " |cff" .. ns.Hex(on and C.ok or C.amber) .. (on and L.STATE_ON or L.STATE_OFF) .. "|r")
	intro.platesWhy:SetShown(not on)
	intro.fix:SetShown(not on)
	intro.language:Refresh()
end

local function close()
	Kit.FadeOut(intro)
end

local function build()
	intro = Kit.Window({ name = "GayListIntro", onClose = close })

	local logo = Kit.Art(intro, "logo", 44)
	logo:SetPoint("TOPLEFT", intro, "TOPLEFT", PAD, -16)
	local title = Kit.Label(intro, 20, C.gold)
	title:SetPoint("TOPLEFT", logo, "TOPRIGHT", 12, -3)
	title:SetText("Gay List")
	local sub = Kit.Label(intro, 12, C.sub)
	sub:SetPoint("TOPLEFT", logo, "TOPRIGHT", 12, -27)
	sub:SetText(L.INTRO_SUB)

	-- the steps: a painted picture, a gold title, a line of explanation
	local y = -78
	for _, step in ipairs(STEPS) do
		local art = Kit.Art(intro, step[1], ART)
		art:SetPoint("TOPLEFT", intro, "TOPLEFT", PAD, y)
		local name = Kit.Label(intro, 13, C.gold)
		name:SetPoint("TOPLEFT", intro, "TOPLEFT", PAD + ART + 12, y)
		name:SetText(L[step[2]])
		local text = Kit.Label(intro, 12, C.sub)
		text:SetPoint("TOPLEFT", intro, "TOPLEFT", PAD + ART + 12, y - 18)
		text:SetWidth(W - PAD * 2 - ART - 12)
		text:SetWordWrap(true)
		text:SetJustifyV("TOP")
		text:SetSpacing(2)
		text:SetText(L[step[3]])
		-- the next step starts under whichever is taller: the picture or the lines of text
		local height = ns.R(text:GetStringHeight())
		y = y - math.max(ART, 18 + (type(height) == "number" and height or 26)) - 12
	end

	-- the setting the addon depends on, with its switch right here
	y = y - 2
	local caption = Kit.Caption(intro, L.SEC_UI)
	caption:SetPoint("TOPLEFT", intro, "TOPLEFT", PAD, y)
	y = y - 18
	intro.plates = Kit.Label(intro, 12, C.text)
	intro.plates:SetPoint("TOPLEFT", intro, "TOPLEFT", PAD, y)
	intro.platesWhy = Kit.Label(intro, 11, C.sub)
	intro.platesWhy:SetPoint("TOPLEFT", intro, "TOPLEFT", PAD, y - 16)
	intro.platesWhy:SetText(L.INTRO_PLATES_OFF)
	intro.fix = Kit.Button(intro, {
		text = L.STATUS_FIX, style = "primary", w = 96, h = 24, size = 11,
		tip = L.STATUS_FIX, tipBody = L.STATUS_FIX_TIP, tipAnchor = "ANCHOR_TOP",
		onClick = function() ns.EnableNameplates() end,
	})
	intro.fix:SetPoint("TOPRIGHT", intro, "TOPRIGHT", -PAD, y + 2)
	y = y - 36

	local langName = Kit.Label(intro, 12, C.text)
	langName:SetPoint("TOPLEFT", intro, "TOPLEFT", PAD, y - 4)
	langName:SetText(L.OPT_LANG)
	intro.language = ns.LanguageSwitch(intro, true)
	intro.language:SetPoint("TOPRIGHT", intro, "TOPRIGHT", -PAD, y)
	y = y - 20

	local hint = Kit.Label(intro, 11, C.mute)
	hint:SetPoint("TOP", intro, "TOP", 0, y - 16)
	hint:SetJustifyH("CENTER")
	hint:SetText(L.INTRO_HINT)
	y = y - 16 - 11

	-- two equal buttons: try the alert, or get going
	local half = (W - PAD * 2 - 8) / 2
	intro.test = Kit.Button(intro, { text = L.INTRO_TEST, icon = "play", iconSize = 11, style = "soft", w = half, h = 26, onClick = ns.Alert.Test })
	intro.test:SetPoint("TOPLEFT", intro, "TOPLEFT", PAD, y - 14)
	intro.open = Kit.Button(intro, {
		text = L.INTRO_OPEN, style = "primary", w = half, h = 26,
		onClick = function()
			intro:Hide()
			ns.Open("list")
		end,
	})
	intro.open:SetPoint("TOPRIGHT", intro, "TOPRIGHT", -PAD, y - 14)
	y = y - 14 - 26

	intro:SetSize(W, -y + PAD)
	-- its top edge sits under the place of the alert, so the test alert shows above it, not on it
	intro:SetPoint("TOP", UIParent, "CENTER", 0, 84)
end

function ns.Intro()
	if not intro then
		build()
	end
	ns.db.intro = INTRO_VERSION
	refresh()
	Kit.FadeIn(intro, 0.25)
end

ns.On("PLATES_CHANGED", function()
	if intro and intro:IsShown() then
		refresh()
	end
end)

-- Once, on the first login with the addon.
ns.On("LOGIN", function()
	if (ns.db.intro or 0) >= INTRO_VERSION then
		return
	end
	ns.After(2, "intro", function()
		if InCombatLockdown() then
			pending = true
		else
			ns.Intro()
		end
	end)
end)

ns.Event("PLAYER_REGEN_ENABLED", function()
	if pending then
		pending = false
		ns.Intro()
	end
end)
