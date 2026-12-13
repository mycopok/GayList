-- Gay List: the window after a death. Who it was, and one note for all of them, typed while
-- the memory is fresh. Shown when a death was written into the list.

local ADDON, ns = ...
local L, Kit = ns.L, ns.Kit
local C = Kit.C

local W, PAD, ROW, MAX_ROWS = 340, 14, 20, 6
local STAY = 60 -- seconds on screen when nobody touches it

local panel
local party = {} -- { entry, killer } of the death on show
local shownAt = 0
local unsaved = false -- words typed into the note box that no entry holds yet

local function close()
	if panel then
		panel.note:Blur()
		Kit.FadeOut(panel)
	end
end

local function save()
	local text = ns.NoteText(panel.note.GetText())
	if not text then
		return
	end
	unsaved = false
	local saved, kept = 0, 0
	for _, member in ipairs(party) do
		local entry = member.entry
		if ns.db.players[entry.key] == entry then
			if not entry.note or entry.note == "" or entry.note == text then
				entry.note = text
				saved = saved + 1
			else
				kept = kept + 1 -- his own note is worth more than a shared one
			end
		end
	end
	local line = string.format(L.DEATH_SAVED, saved)
	if kept > 0 then
		line = line .. ", " .. string.format(L.DEATH_KEPT, kept)
	end
	panel.result:SetText(ns.UpperFirst(line))
	panel.note:Blur()
	ns.Fire("LIST_CHANGED")
	local mine = shownAt
	C_Timer.After(2.5, function()
		if shownAt == mine then
			close()
		end
	end)
end

local function build()
	panel = Kit.Window({ name = "GayListDeath", title = L.DEATH_TITLE, onClose = close })
	panel:SetWidth(W)
	panel.art = Kit.Art(panel, "kill", 24)
	panel.art:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, -11)
	panel.title:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD + 32, -16)
	panel.where = Kit.Label(panel, 11, C.mute)
	panel.where:SetPoint("LEFT", panel.title, "RIGHT", 8, 0)
	panel.where:SetPoint("RIGHT", panel.close, "LEFT", -6, 0)

	panel.rows = {}
	for i = 1, MAX_ROWS do
		local row = CreateFrame("Button", nil, panel)
		row:SetHeight(ROW)
		row:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD - 6, -44 - (i - 1) * ROW)
		row:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -(PAD - 6), -44 - (i - 1) * ROW)
		row.lit = Kit.Fill(row, "BACKGROUND", 1, 1, 1, 0)
		row.lit:SetAllPoints(row)
		row.role = Kit.Label(row, 11, C.mute)
		row.role:SetPoint("RIGHT", row, "RIGHT", -6, 0)
		row.role:SetJustifyH("RIGHT")
		row.name = Kit.Label(row, 12, C.text)
		row.name:SetPoint("LEFT", row, "LEFT", 6, 0)
		row.name:SetPoint("RIGHT", row.role, "LEFT", -8, 0)
		row:SetScript("OnEnter", function() row.lit:SetVertexColor(1, 1, 1, 0.08) end)
		row:SetScript("OnLeave", function() row.lit:SetVertexColor(1, 1, 1, 0) end)
		row:SetScript("OnClick", function()
			Kit.Click()
			local entry = row.entry
			if entry and ns.db.players[entry.key] == entry then
				ns.Open("list")
				ns.Select(entry)
			end
		end)
		panel.rows[i] = row
	end
	panel.more = Kit.Label(panel, 11, C.mute)

	panel.caption = Kit.Caption(panel, "")
	panel.note = Kit.Input(panel, {
		placeholder = L.DEATH_NOTE_HINT, max = 120, onEnter = save,
		onChange = function(_, byUser)
			if byUser then
				unsaved = true
			end
		end,
	})
	-- closed without saving: the words in the box are thrown away
	panel:SetScript("OnHide", function() unsaved = false end)
	panel.result = Kit.Label(panel, 11, C.sub)
	panel.save = Kit.Button(panel, { text = L.DEATH_SAVE, style = "primary", w = (W - PAD * 2 - 8) / 2, h = 26, onClick = save })
	panel.open = Kit.Button(panel, {
		text = L.DEATH_OPEN, style = "soft", w = (W - PAD * 2 - 8) / 2, h = 26,
		onClick = function()
			close()
			ns.Open("list")
		end,
	})
end

local function show(death)
	if not panel then
		build()
	end
	party = death.party
	shownAt = GetTime()
	panel.art:Set(#party >= 2 and "gang" or "kill")
	panel.where:SetText(death.zone or "")

	local shown = math.min(#party, MAX_ROWS)
	for i, row in ipairs(panel.rows) do
		local member = party[i]
		if i <= shown then
			row.entry = member.entry
			local r, g, b = ns.ClassColor(member.entry.class)
			row.name:SetText(member.entry.name)
			row.name:SetTextColor(r, g, b)
			row.role:SetText(member.killer and L.DEATH_ROLE_KILL or L.DEATH_ROLE_GANG)
			local color = member.killer and C.amber or C.mute
			row.role:SetTextColor(color[1], color[2], color[3])
			row:Show()
		else
			row.entry = nil
			row:Hide()
		end
	end
	local y = -44 - shown * ROW
	if #party > shown then
		panel.more:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, y - 3)
		panel.more:SetText(string.format(L.DEATH_MORE, #party - shown))
		panel.more:Show()
		y = y - 18
	else
		panel.more:Hide()
	end

	panel.caption:SetText(#party >= 2 and L.DEATH_NOTE_ALL or L.DEATH_NOTE_ONE)
	panel.caption:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, y - 10)
	y = y - 10 - 10 - 5
	panel.note:ClearAllPoints()
	panel.note:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, y)
	panel.note:SetWidth(W - PAD * 2)
	if not unsaved then
		-- a note half typed when the next death came stays in the box: it goes to those now on show
		panel.note:SetText("")
	end
	y = y - 26
	panel.result:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, y - 6)
	panel.result:SetText("")
	y = y - 6 - 11 - 8
	panel.save:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, y)
	panel.open:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -PAD, y)
	panel:SetHeight(-y + 26 + PAD)

	if not panel:IsShown() then
		panel:ClearAllPoints()
		panel:SetPoint("TOP", UIParent, "CENTER", 0, -40) -- below the game's own "release spirit" box
	end
	Kit.FadeIn(panel)
	local mine = shownAt
	C_Timer.After(STAY, function()
		if shownAt == mine and panel:IsShown() and not panel.note.focus and panel.note.GetText() == "" then
			close()
		end
	end)
end

ns.On("DEATH_RECORDED", function(death)
	if ns.opt.death then
		show(death)
	end
end)

-- For the tests and the gallery.
function ns.DeathPanel()
	return panel
end
