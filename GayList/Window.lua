-- Gay List: the window. The list of players with search and filters, a card for the selected
-- player, the friends tab (Share.lua builds it), the clan tab (ClanView.lua) and the settings,
-- all drawn with the widgets of Kit.lua.

local ADDON, ns = ...
local L, Kit = ns.L, ns.Kit
local C = Kit.C

local W, H, PAD = 460, 600, 14
local INNER = W - PAD * 2
local HEADER, TABS, FOOTER = 46, 30, 30
local CONTENT_TOP = HEADER + TABS + 12
local CONTENT_H = H - CONTENT_TOP - FOOTER
local ROW_H, ROW_GAP = 50, 2
local ROW_STEP = ROW_H + ROW_GAP
local LIST_TOP = 90 -- the search line, the filters and the sort row above the list
local LIST_H = CONTENT_H - LIST_TOP
local CARD_W = 300
local PAYBACK_NAMES = 10 -- players named in the card's line of paybacks
local CARD_LINES = -156 -- where the lines of the card start, under the three counters
local CARD_FOOT = 146 -- the card below its lines: note label, note, delete button

local win, card
local listView, shareView, clanView, settingsView
local items, rows = {}, {}
local selected -- the entry shown in the card
local query = ""
local refreshList
-- What the list shows: whose enemies ("all", "mine", "clan", "friend"), which of those (a member
-- of the clan, a friend, or how our own got here; "" for all of them) and in what state.
-- Until the interface reloads: a list that opens with half of it missing would only confuse.
local filter = { whose = "all", who = "", state = "any" }
local counts = { all = 0, mine = 0, clan = 0, friend = 0 }

-- Sorting and filtering -------------------------------------------------------------------------

local function recency(entry)
	return math.max(entry.lastSeen or 0, entry.lastKill or 0, entry.lastAssist or 0, entry.added or 0)
end

local SORTS = {
	recent = function(a, b)
		local x, y = recency(a), recency(b)
		if x ~= y then return x > y end
		return a.key < b.key
	end,
	kills = function(a, b)
		if a.kills ~= b.kills then return a.kills > b.kills end
		if a.assists ~= b.assists then return a.assists > b.assists end
		return a.key < b.key
	end,
	name = function(a, b)
		return a.key < b.key
	end,
}

local function matches(entry, needle)
	if needle == "" then
		return true
	end
	if entry.key:find(needle, 1, true) then
		return true
	end
	for _, field in ipairs({ "note", "guild", "from", "fromNote" }) do
		local text = entry[field]
		if text and ns.Lower(text):find(needle, 1, true) then
			return true
		end
	end
	for _, holder in ipairs(ns.Clan.Holders(entry) or {}) do
		if ns.Lower(holder.name):find(needle, 1, true) or (holder.note and ns.Lower(holder.note):find(needle, 1, true)) then
			return true
		end
	end
	return false
end

local GROUPS = {
	all = function() return true end,
	mine = function(entry) return ns.IsOwn(entry) end,
	clan = function(entry) return ns.Clan.Knows(entry) end, -- our own that go to the clan are the clan's too
	friend = function(entry) return entry.from ~= nil end,
}

-- In the second choice of the clan: what the clan has from us. No name of a player looks like it.
local OURS = "@"

-- The second choice, inside a group: how our own got here, which member, which friend.
local function isOf(entry, whose, who)
	if who == "" then
		return true
	elseif whose == "mine" then
		if who == "kill" then
			return entry.kills > 0
		elseif who == "gang" then
			return entry.kills == 0 and entry.assists > 0
		end
		return entry.kills == 0 and entry.assists == 0
	elseif whose == "clan" then
		if who == OURS then
			return ns.Clan.Shares(entry)
		end
		for _, holder in ipairs(ns.Clan.Holders(entry) or {}) do
			if holder.key == who then
				return true
			end
		end
		return false
	elseif whose == "friend" then
		return entry.from ~= nil and ns.Key(entry.from) == who
	end
	return true
end

local STATES = {
	any = function() return true end,
	near = function(entry) return ns.IsNear(entry) end,
	unpaid = function(entry) return entry.revenge == 0 and (entry.avenged or 0) == 0 end,
	paid = function(entry) return entry.revenge > 0 or (entry.avenged or 0) > 0 end,
	noted = function(entry) return (entry.note or "") ~= "" or (entry.fromNote or "") ~= "" or ns.Clan.Note(entry) ~= nil end,
	unseen = function(entry) return entry.lastSeen == nil end,
}

local function filtered()
	return filter.whose ~= "all" or filter.state ~= "any"
end

local function collect()
	local needle = ns.Key(query)
	local group, state = GROUPS[filter.whose] or GROUPS.all, STATES[filter.state] or STATES.any
	items = {}
	counts.all, counts.mine, counts.clan, counts.friend = 0, 0, 0, 0
	for _, entry in pairs(ns.db.players) do
		counts.all = counts.all + 1
		for _, name in ipairs({ "mine", "clan", "friend" }) do
			if GROUPS[name](entry) then
				counts[name] = counts[name] + 1
			end
		end
		if group(entry) and isOf(entry, filter.whose, filter.who) and state(entry) and matches(entry, needle) then
			items[#items + 1] = entry
		end
	end
	table.sort(items, SORTS[ns.opt.sort] or SORTS.recent)
end

-- The lines of the second choice for the group that is shown.
local function whoItems()
	local list
	if filter.whose == "mine" then
		list = { { "", L.WHO_MINE }, { "kill", L.WHO_KILL }, { "gang", L.WHO_GANG }, { "manual", L.WHO_MANUAL } }
	elseif filter.whose == "clan" then
		list = { { "", L.WHO_CLAN } }
		local members = ns.Clan.Members()
		for _, member in ipairs(members) do
			if member.mine and member.count > 0 then
				list[2] = { OURS, string.format(L.WHO_CLAN_OURS, member.count) } -- one list for the account
				break
			end
		end
		for _, member in ipairs(members) do
			if not member.mine and member.count > 0 and #list < 19 then
				list[#list + 1] = { member.list, member.name .. " (" .. member.count .. ")" }
			end
		end
	else
		list = { { "", L.WHO_FRIEND } }
		for _, friend in ipairs(ns.Share.Friends()) do
			if #list < 19 then
				list[#list + 1] = { friend.key, friend.name .. " (" .. friend.count .. ")" }
			end
		end
	end
	return list
end

-- One row of the list ---------------------------------------------------------------------------

-- How he got on the list. clanNamed, friendNamed: the clanmate or the friend whose enemy he is
-- stands right beside these words (a chip, the next line), so the name is not said again. Who
-- came with the list of a friend that is a clanmate now and has him is the clan's enemy.
local function sourceText(entry, clanNamed, friendNamed)
	local friend = ns.FriendOf(entry)
	if entry.source == "kill" then
		return L.SRC_KILL
	elseif entry.source == "assist" then
		return L.SRC_ASSIST
	elseif ns.Clan.Holds(entry) and (entry.source == "clan" or (entry.source == "friend" and not friend)) then
		return clanNamed and L.SRC_CLAN_SHORT or string.format(L.SRC_CLAN, ns.Clan.Names(ns.Clan.Holders(entry)))
	elseif entry.source == "friend" and friend then
		return friendNamed and L.SRC_FRIEND_SHORT or string.format(L.SRC_FRIEND, friend)
	end
	return L.SRC_MANUAL
end

-- A chip: a small coloured tag after the name, a glyph (or none) and a word or a name.
local CHIP_PAD, CHIP_GAP = 5, 6 -- from its edge to what is in it, and between two of them
local CHIP_MIN = 26 -- with less room than this for its words a chip is left out

local function makeChip(row, icon, color, size)
	local chip = { lead = icon and 12 or 0 }
	chip.text = Kit.Label(row, size, color)
	chip.bg = Kit.Solid(row, "ARTWORK", color[1], color[2], color[3], 0.18)
	chip.bg:SetPoint("TOPLEFT", chip.text, "TOPLEFT", -CHIP_PAD - chip.lead, 3)
	chip.bg:SetPoint("BOTTOMRIGHT", chip.text, "BOTTOMRIGHT", CHIP_PAD, -3)
	if icon then
		chip.icon = Kit.Icon(row, icon, 9, color, "OVERLAY")
		chip.icon:SetPoint("RIGHT", chip.text, "LEFT", -3, 0)
	end
	return chip
end

-- Shows a chip with these words, its left edge x from the left end of the name, in no more
-- than room: words too long for it are cut short. No words or no room: the chip is hidden.
-- Returns where the next chip starts, and the room left for it.
local function placeChip(row, chip, text, x, room)
	local width = room - chip.lead - CHIP_PAD * 2
	local shown = text ~= nil and width >= CHIP_MIN
	chip.text:SetShown(shown)
	chip.bg:SetShown(shown)
	if chip.icon then
		chip.icon:SetShown(shown)
	end
	if not shown then
		return x, room
	end
	chip.text:SetWidth(0) -- as wide as its words
	chip.text:SetText(text)
	local natural = chip.text:GetStringWidth()
	if natural > width then
		chip.text:SetWidth(width)
	else
		width = natural
	end
	chip.text:ClearAllPoints()
	chip.text:SetPoint("LEFT", row.name, "LEFT", x + CHIP_PAD + chip.lead, 0)
	local taken = width + chip.lead + CHIP_PAD * 2 + CHIP_GAP
	return x + taken, room - taken
end

local function bindRow(row, entry)
	row.entry = entry
	local r, g, b = ns.ClassColor(entry.class)
	row.bar:SetVertexColor(r, g, b, entry.class and 1 or 0.25)
	row.name:SetText(entry.name)
	row.name:SetTextColor(r, g, b)

	-- counters, right to left: killed you (or only was in the gang), then paid back
	local edge = -10
	for _, badge in ipairs(row.badges) do
		local value = entry[badge.field]
		if value > 0 and not (badge.field == "assists" and entry.kills > 0) then
			badge.text:SetText(value)
			badge.text:ClearAllPoints()
			badge.text:SetPoint("TOPRIGHT", row, "TOPRIGHT", edge, -8)
			edge = edge - badge.text:GetStringWidth() - 4
			badge.icon:ClearAllPoints()
			badge.icon:SetPoint("TOPRIGHT", row, "TOPRIGHT", edge, -8)
			edge = edge - 13 - 10
			badge.text:Show()
			badge.icon:Show()
		else
			badge.text:Hide()
			badge.icon:Hide()
		end
	end

	-- chips after the name, in what the counters leave of the line. Whose enemy he is besides
	-- ours, by name: who of the clan has him (the one he killed most, and how many more), which
	-- friend's list he came with. Then that he is near, which always has its place.
	local x = math.min(row.name:GetStringWidth(), 200) + 7
	local room = INNER + edge - 12 - x
	local near = ns.IsNear(entry)
	if near then
		room = room - row.nearWidth
	end
	local holders = ns.Clan.Holders(entry)
	local clanmate = holders and (holders[1].name .. (holders[2] and (" +" .. (#holders - 1)) or "")) or nil
	x, room = placeChip(row, row.clan, clanmate, x, room)
	local friend = ns.FriendOf(entry)
	x = placeChip(row, row.friend, friend, x, room)
	placeChip(row, row.near, near and L.ROW_NEAR or nil, x, row.nearWidth + CHIP_GAP)

	local meta = ns.Describe(entry, true)
	if meta == "" then
		meta = entry.guid and L.ROW_UNKNOWN or L.ROW_NOT_MET
	end
	row.meta:SetText(meta)

	-- the third line: our note, else the clan's or the friend's, else how he got here. A name
	-- that stands in a chip after the player's name is not said again here: the one clanmate
	-- who has him, the friend whose list he came with.
	local clanNamed = holders ~= nil and not holders[2] and row.clan.text:IsShown()
	local friendNamed = not holders and row.friend.text:IsShown()
	local color = C.mute
	local theirs, writer = ns.Clan.Note(entry)
	if entry.note and entry.note ~= "" then
		row.extra:SetText(entry.note)
		color = C.gold
	elseif theirs then
		row.extra:SetText(ns.NoteBy(writer, theirs, clanNamed))
		color = C.sub
	elseif friend and entry.fromNote and entry.fromNote ~= "" then
		row.extra:SetText(ns.NoteBy(friend, entry.fromNote, friendNamed))
		color = C.sub
	elseif entry.lastKill then
		row.extra:SetText(string.format(L.ROW_KILLED, ns.Ago(entry.lastKill)) .. (entry.lastKillZone and (", " .. entry.lastKillZone) or ""))
	else
		row.extra:SetText(sourceText(entry, clanNamed, friendNamed))
	end
	row.extra:SetTextColor(color[1], color[2], color[3])

	row.when:SetText(near and "" or (entry.lastSeen and string.format(L.ROW_SEEN, ns.Ago(entry.lastSeen)) or ""))
	row.paint(row.hover)
end

local function makeRow(parent)
	local row = CreateFrame("Button", nil, parent)
	row:SetSize(INNER, ROW_H)
	row.bg = Kit.Fill(row, "BACKGROUND", 1, 1, 1, 0)
	row.bg:SetAllPoints(row)
	row.bar = Kit.Fill(row, "ARTWORK", 1, 1, 1, 1)
	row.bar:SetSize(3, ROW_H - 12)
	row.bar:SetPoint("LEFT", row, "LEFT", 0, 0)

	row.name = Kit.Label(row, 13, C.text)
	row.name:SetPoint("TOPLEFT", row, "TOPLEFT", 12, -6)
	row.name:SetWidth(210)

	row.clan = makeChip(row, "shield", C.clan, 10)
	row.friend = makeChip(row, "users", C.friend, 10)
	row.near = makeChip(row, nil, C.ok, 9)
	row.near.text:SetText(L.ROW_NEAR)
	row.nearWidth = row.near.text:GetStringWidth() + CHIP_PAD * 2 + CHIP_GAP

	row.meta = Kit.Label(row, 11, C.sub)
	row.meta:SetPoint("TOPLEFT", row, "TOPLEFT", 12, -22)
	row.meta:SetWidth(INNER - 120)

	row.extra = Kit.Label(row, 11, C.mute)
	row.extra:SetPoint("TOPLEFT", row, "TOPLEFT", 12, -36)
	row.extra:SetWidth(INNER - 120)

	row.badges = {}
	for i, stat in ipairs(Kit.STATS) do
		row.badges[i] = {
			field = stat.field,
			text = Kit.Label(row, 12, stat.color),
			icon = Kit.Icon(row, stat.icon, 13, stat.color),
		}
	end

	row.when = Kit.Label(row, 10, C.mute)
	row.when:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -10, 6)
	row.when:SetJustifyH("RIGHT")

	row.hover = 0
	function row.paint(h)
		row.hover = h
		local on = selected ~= nil and row.entry == selected
		row.bg:SetVertexColor(1, 1, 1, on and 0.11 or 0.08 * h)
	end
	row:SetScript("OnEnter", function() Kit.Tween(row, row.hover, 1, 0.12, row.paint) end)
	row:SetScript("OnLeave", function() Kit.Tween(row, row.hover, 0, 0.12, row.paint) end)
	row:SetScript("OnClick", function()
		Kit.Click()
		if selected == row.entry then
			ns.Select(nil)
		else
			ns.Select(row.entry)
		end
	end)
	return row
end

local function layoutRows(offset)
	local first = math.floor(offset / ROW_STEP)
	for i, row in ipairs(rows) do
		local index = first + i
		local entry = items[index]
		if entry then
			row:SetPoint("TOPLEFT", listView.scroll.content, "TOPLEFT", 0, -(index - 1) * ROW_STEP)
			bindRow(row, entry)
			row:Show()
		else
			row.entry = nil
			row:Hide()
		end
	end
end

-- The list tab ------------------------------------------------------------------------------------

local function buildList(parent)
	local view = CreateFrame("Frame", nil, parent)
	view:SetAllPoints(parent)

	local addButton, targetButton

	local function candidate()
		local name = ns.CleanName(query)
		if not name then
			return nil
		end
		return name, ns.db.players[ns.Key(name)]
	end

	local function submit()
		local name, existing = candidate()
		if existing then
			ns.Select(existing)
		elseif name then
			local entry, result = ns.AddManual(name)
			if entry then
				view.input:SetText("")
				view.input:Blur()
				ns.Select(entry)
			else
				ns.Print(result)
			end
		end
	end

	view.input = Kit.Input(view, {
		placeholder = L.SEARCH_HINT, icon = "search", clear = true, max = 40,
		onChange = function(text)
			query = text
			local name, existing = candidate()
			addButton:SetOn(name ~= nil and not existing)
			refreshList(true)
		end,
		onEnter = submit,
	})
	view.input:SetPoint("TOPLEFT", view, "TOPLEFT", 0, 0)
	view.input:SetWidth(INNER - 6 - 104 - 6 - 26)

	targetButton = Kit.Button(view, {
		icon = "crosshair", w = 26, h = 26, iconSize = 14, style = "soft",
		tip = L.ADD_TARGET_TIP, tipBody = L.ADD_TARGET_TIP_BODY, tipAnchor = "ANCHOR_TOP",
		onClick = function()
			local entry, result = ns.AddManual(nil)
			if entry then
				ns.Select(entry)
			else
				ns.Print(result)
			end
		end,
	})
	targetButton:SetPoint("TOPRIGHT", view, "TOPRIGHT", 0, 0)

	addButton = Kit.Button(view, { text = L.ADD, icon = "plus", iconSize = 11, w = 104, h = 26, style = "primary", onClick = submit })
	addButton:SetPoint("RIGHT", targetButton, "LEFT", -6, 0)
	addButton:SetOn(false)
	view.add, view.target, view.rows = addButton, targetButton, rows

	-- whose enemies: everybody's, our own, the clan's, the friends'; the number of each beside it
	view.whose = Kit.Segments(view, {
		{ "all", L.WHOSE_ALL }, { "mine", L.WHOSE_MINE }, { "clan", L.WHOSE_CLAN }, { "friend", L.WHOSE_FRIEND },
	}, function() return filter.whose end, function(key)
		filter.whose, filter.who = key, ""
		refreshList(true)
	end)
	view.whose:SetPoint("TOPLEFT", view, "TOPLEFT", 0, -36)
	-- and which of them: a member of the clan, a friend, how our own got here
	view.who = Kit.Select(view, {
		items = whoItems, width = 150,
		get = function() return filter.who end,
		set = function(key)
			filter.who = key
			refreshList(true)
		end,
	})
	view.who:SetPoint("TOPRIGHT", view, "TOPRIGHT", 0, -34)

	view.sort = Kit.Segments(view, {
		{ "recent", L.SORT_RECENT }, { "kills", L.SORT_KILLS }, { "name", L.SORT_NAME },
	}, function() return ns.opt.sort end, function(key)
		ns.opt.sort = key
		refreshList(true)
	end)
	view.sort:SetPoint("TOPLEFT", view, "TOPLEFT", 0, -64)
	-- in what state: near right now, not paid back yet, with a note
	view.state = Kit.Select(view, {
		items = {
			{ "any", L.FILTER_ANY }, { "near", L.FILTER_NEAR }, { "unpaid", L.FILTER_UNPAID }, { "paid", L.FILTER_PAID },
			{ "noted", L.FILTER_NOTED }, { "unseen", L.FILTER_UNSEEN },
		},
		width = 150,
		get = function() return filter.state end,
		set = function(key)
			filter.state = key
			refreshList(true)
		end,
	})
	view.state:SetPoint("TOPRIGHT", view, "TOPRIGHT", 0, -62)

	local scroll = Kit.Scroll(view)
	view.scroll = scroll
	scroll:SetPoint("TOPLEFT", view, "TOPLEFT", 0, -LIST_TOP)
	scroll:SetPoint("BOTTOMRIGHT", view, "BOTTOMRIGHT", 0, 0)
	scroll.wheelStep = ROW_STEP
	scroll.onScroll = layoutRows
	for i = 1, math.ceil(LIST_H / ROW_STEP) + 1 do
		rows[i] = makeRow(scroll.content)
		rows[i]:Hide()
	end

	-- nothing to show: the place itself says what to do
	local empty = CreateFrame("Frame", nil, view)
	view.empty = empty
	empty:SetPoint("TOPLEFT", view, "TOPLEFT", 0, -LIST_TOP)
	empty:SetPoint("BOTTOMRIGHT", view, "BOTTOMRIGHT", 0, 0)
	empty.icon = Kit.Art(empty, "logo", 64)
	empty.icon:SetPoint("TOP", empty, "TOP", 0, -70)
	empty.icon:SetAlpha(0.55)
	empty.title = Kit.Label(empty, 15, C.gold)
	empty.title:SetPoint("TOP", empty.icon, "BOTTOM", 0, -16)
	empty.title:SetJustifyH("CENTER")
	empty.body = Kit.Label(empty, 12, C.sub)
	empty.body:SetPoint("TOP", empty.title, "BOTTOM", 0, -10)
	empty.body:SetWidth(320)
	empty.body:SetJustifyH("CENTER")
	empty.body:SetWordWrap(true)
	empty.body:SetSpacing(4)
	empty:Hide()
	return view
end

-- toTop: back to the first row (new search or sort).
function refreshList(toTop)
	if not (win and listView) then
		return
	end
	if filter.who ~= "" then
		-- the member or the friend the list was narrowed to may be gone by now
		local there = false
		for _, item in ipairs(whoItems()) do
			there = there or item[1] == filter.who
		end
		if not there then
			filter.who = ""
		end
	end
	collect()
	local total = counts.all
	-- the header: how many are on the list, and how many of them the search and the filters leave
	win.count:SetText((query ~= "" or filtered()) and string.format(L.COUNT_FOUND, #items, total) or total)
	listView.whose:SetLabels({
		all = L.WHOSE_ALL .. " " .. counts.all, mine = L.WHOSE_MINE .. " " .. counts.mine,
		clan = L.WHOSE_CLAN .. " " .. counts.clan, friend = L.WHOSE_FRIEND .. " " .. counts.friend,
	})
	listView.whose:Refresh()
	listView.who:SetShown(filter.whose ~= "all")
	listView.who:SetWidth(Kit.Clamp(INNER - listView.whose:GetWidth() - 10, 110, 170))
	listView.who:Refresh()
	listView.state:Refresh()
	local scroll = listView.scroll
	scroll:SetHeights(LIST_H, #items * ROW_STEP - (#items > 0 and ROW_GAP or 0))
	if toTop then
		scroll:ScrollTo(0, true)
	end
	layoutRows(scroll.offset)

	local empty = listView.empty
	if #items == 0 then
		local name = ns.CleanName(query)
		if name then
			-- a name is typed and nobody matches: say what the Add button will do
			empty.title:SetText(L.NOMATCH_TITLE)
			empty.body:SetText(string.format(L.NOMATCH_BODY, name))
		elseif filtered() and total > 0 then
			empty.title:SetText(L.FILTER_EMPTY_TITLE)
			empty.body:SetText(L.FILTER_EMPTY_BODY)
		else
			empty.title:SetText(L.EMPTY_TITLE)
			empty.body:SetText(L.EMPTY_BODY)
		end
		empty:Show()
	else
		empty:Hide()
	end
end

-- The player card -------------------------------------------------------------------------------

local function cardLine(parent, icon)
	local row = {}
	row.icon = Kit.Icon(parent, icon, 12, C.accent)
	row.text = Kit.Label(parent, 12, C.sub)
	row.text:SetWidth(CARD_W - PAD * 2 - 20)
	row.text:SetWordWrap(true)
	row.text:SetSpacing(3)
	row.text:SetJustifyV("TOP")
	function row.set(text)
		row.text:SetText(text or "")
		row.icon:SetShown(text ~= nil)
		row.text:SetShown(text ~= nil)
	end
	return row
end

-- A counter: the painted picture, the number beside it, what it counts below.
local function statTile(parent, index, picture, caption, color)
	local width = (CARD_W - PAD * 2 - 12) / 3
	local tile = CreateFrame("Frame", nil, parent)
	tile:SetSize(width, 62)
	tile:SetPoint("TOPLEFT", parent, "TOPLEFT", PAD + (index - 1) * (width + 6), -80)
	local bg = Kit.Solid(tile, "BACKGROUND", 1, 1, 1, 0.04)
	bg:SetAllPoints(tile)
	tile.outline = Kit.Outline(tile, "BORDER")
	tile.outline:Color(C.line[1], C.line[2], C.line[3], 0.35)
	tile.art = Kit.Art(tile, picture, 30)
	tile.art:SetPoint("TOPLEFT", tile, "TOPLEFT", 8, -8)
	tile.value = Kit.Label(tile, 20, color)
	tile.value:SetPoint("LEFT", tile.art, "RIGHT", 9, 0)
	local label = Kit.Label(tile, 10, C.sub)
	label:SetPoint("BOTTOMLEFT", tile, "BOTTOMLEFT", 8, 7)
	label:SetPoint("BOTTOMRIGHT", tile, "BOTTOMRIGHT", -4, 7)
	label:SetText(caption)
	-- a zero stays grey and its picture dim, so the numbers that mean something stand out
	function tile.set(value)
		local c = value > 0 and color or C.mute
		tile.value:SetText(value)
		tile.value:SetTextColor(c[1], c[2], c[3])
		tile.art:SetAlpha(value > 0 and 1 or 0.45)
	end
	return tile
end

local function gangText(entry)
	local gang = entry.gang
	if not gang or #gang.with == 0 then
		return nil
	end
	local names = {}
	for i = 1, math.min(#gang.with, 4) do
		names[i] = gang.with[i]
	end
	local text = table.concat(names, ", ")
	if #gang.with > 4 then
		text = text .. " " .. string.format(L.CARD_GANG_MORE, #gang.with - 4)
	end
	return string.format(L.CARD_GANG, ns.Ago(gang.at), text)
end

local function fillCard()
	local entry = selected
	if not (card and entry) then
		return
	end
	local r, g, b = ns.ClassColor(entry.class)
	card.name:SetText(entry.name)
	card.name:SetTextColor(r, g, b)
	local meta = ns.Describe(entry)
	if meta == "" then
		meta = entry.guid and L.ROW_UNKNOWN or L.ROW_NOT_MET
	end
	if not entry.guid and not entry.key:find(" ", 1, true) then
		meta = L.CARD_ANY_SURNAME
	end
	card.meta:SetText(meta)
	card.guild:SetText(entry.guild and ("<" .. entry.guild .. ">") or "")

	card.kills.set(entry.kills)
	card.assists.set(entry.assists)
	card.revenge.set(entry.revenge)

	card.added.set(string.format(L.CARD_ADDED, date("%d.%m.%Y", entry.added or time()), sourceText(entry, true, false))) -- the clan's names are in a line of their own below
	card.killed.set(entry.lastKill and (string.format(L.CARD_KILLED, ns.Ago(entry.lastKill))
		.. (entry.lastKillZone and (", " .. entry.lastKillZone) or "")) or nil)
	card.gang.set(gangText(entry))
	if ns.IsNear(entry) then
		card.seen.set(L.CARD_NEAR)
	elseif entry.lastSeen then
		card.seen.set(string.format(L.CARD_SEEN, ns.Ago(entry.lastSeen)) .. (entry.lastSeenZone and (", " .. entry.lastSeenZone) or ""))
	else
		card.seen.set(L.CARD_NEVER_SEEN)
	end
	card.paid.set(entry.lastRevenge and string.format(L.CARD_REVENGE, ns.Ago(entry.lastRevenge)) or nil)
	-- what a friend's list said of him, unless that friend is a clanmate who has him: the clan's
	-- lines below say the same, and newer
	local friend = ns.FriendOf(entry)
	card.friend.set(friend and (entry.fromKills or 0) > 0
		and string.format(L.CARD_FRIEND_KILLS, friend, ns.Times(entry.fromKills)) or nil)
	-- his name is on the card already when the first line says whose list, or the line above how often
	card.friendNote.set(friend and entry.fromNote and entry.fromNote ~= ""
		and ns.NoteBy(friend, entry.fromNote, entry.source == "friend" or (entry.fromKills or 0) > 0) or nil)
	-- the clan: who has him and how often he killed each, a note of theirs, the paybacks
	local holders = ns.Clan.Holders(entry)
	local clanText
	if holders then
		local parts = {}
		for i = 1, math.min(#holders, 4) do
			local holder = holders[i]
			parts[i] = holder.kills > 0 and string.format(L.CARD_CLAN_KILLS, holder.name, ns.Times(holder.kills)) or holder.name
		end
		clanText = string.format(L.CARD_CLAN, table.concat(parts, ", "))
		if #holders > 4 then
			clanText = clanText .. " " .. string.format(L.CARD_GANG_MORE, #holders - 4)
		end
	end
	card.clan.set(clanText)
	local theirs, writer = ns.Clan.Note(entry)
	card.clanNote.set(theirs and ns.NoteBy(writer, theirs, not holders[2]) or nil) -- one holder: named in the line above
	-- the paybacks: who of the clan and how often, as their own lists say. Lists that say nothing
	-- (members with a version before 1.0.16 and somebody else's enemy): what we heard ourselves.
	local paybacks, sum = ns.Clan.Paybacks(entry)
	local heard = (entry.avenged or 0) > 0
	local last = heard and entry.avengedBy and entry.avengedAt and entry.avengedAt > (entry.lastRevenge or 0)
	if paybacks then
		local parts = {}
		local alone = #paybacks == 1 -- one player did it all: the number is said once
		for i = 1, math.min(#paybacks, PAYBACK_NAMES) do
			local name = paybacks[i].me and L.PAYBACK_YOU or paybacks[i].name
			parts[i] = alone and name or (name .. " " .. paybacks[i].n)
		end
		local text = string.format(L.CARD_PAYBACKS, ns.Times(sum), table.concat(parts, ", "))
		if #paybacks > PAYBACK_NAMES then
			text = text .. " " .. string.format(L.CARD_GANG_MORE, #paybacks - PAYBACK_NAMES)
		end
		card.avenged.set(text)
		-- the last one of the clan, unless we were later ourselves: the line of our own says when.
		-- No name when the line above holds that one name.
		if not last then
			card.avengedLast.set(nil)
		elseif alone and paybacks[1].name == entry.avengedBy then
			card.avengedLast.set(string.format(L.CARD_PAYBACK_WHEN, ns.Ago(entry.avengedAt)))
		else
			card.avengedLast.set(string.format(L.CARD_PAYBACK_LAST, entry.avengedBy, ns.Ago(entry.avengedAt)))
		end
	else
		card.avenged.set(heard and string.format(L.CARD_AVENGED, ns.Times(entry.avenged), entry.avengedBy or "?",
			ns.Ago(entry.avengedAt) or "") or nil)
		card.avengedLast.set(nil)
	end

	-- lines that exist stack without gaps, and the card is as tall as what it holds
	local y = CARD_LINES
	for _, row in ipairs(card.lines) do
		if row.text:IsShown() then
			row.icon:SetPoint("TOPLEFT", card, "TOPLEFT", PAD, y)
			row.text:SetPoint("TOPLEFT", card, "TOPLEFT", PAD + 20, y)
			local height = ns.R(row.text:GetStringHeight())
			y = y - math.max(12, type(height) == "number" and height or 12) - 9
		end
	end
	card:SetHeight(CARD_FOOT - y + 6)
end

local function disarmDelete()
	if card and card.armed then
		card.armed = false
		card.delete:SetStyle("danger")
		card.delete:SetLabel(L.DELETE)
	end
end

local function buildCard()
	card = CreateFrame("Frame", "GayListCard", win)
	card:SetSize(CARD_W, H)
	card:EnableMouse(true)
	Kit.Panel(card)
	Kit.Stripe(card)

	local close = Kit.IconButton(card, "x", 24, nil, nil, function() ns.Select(nil) end)
	close:SetPoint("TOPRIGHT", card, "TOPRIGHT", -8, -9)

	card.name = Kit.Label(card, 16, C.text)
	card.name:SetPoint("TOPLEFT", card, "TOPLEFT", PAD, -16)
	card.name:SetWidth(CARD_W - PAD * 2 - 24)
	card.meta = Kit.Label(card, 12, C.sub)
	card.meta:SetPoint("TOPLEFT", card, "TOPLEFT", PAD, -40)
	card.meta:SetWidth(CARD_W - PAD * 2)
	card.guild = Kit.Label(card, 11, C.mute)
	card.guild:SetPoint("TOPLEFT", card, "TOPLEFT", PAD, -57)
	card.guild:SetWidth(CARD_W - PAD * 2)

	for i, stat in ipairs(Kit.STATS) do
		card[stat.field] = statTile(card, i, stat.art, L[stat.label], stat.color)
	end

	card.added = cardLine(card, "calendar")
	card.killed = cardLine(card, "skull")
	card.gang = cardLine(card, "users")
	card.seen = cardLine(card, "eye")
	card.paid = cardLine(card, "sword")
	card.friend = cardLine(card, "flag")
	card.friendNote = cardLine(card, "chat")
	card.clan = cardLine(card, "shield")
	card.clanNote = cardLine(card, "chat")
	card.avenged = cardLine(card, "sword")
	card.avengedLast = cardLine(card, "sword")
	card.lines = { card.added, card.killed, card.gang, card.seen, card.paid, card.friend, card.friendNote, card.clan, card.clanNote,
		card.avenged, card.avengedLast }

	-- the note and the delete button hang from the bottom edge: CARD_FOOT is their height
	local noteArt = Kit.Art(card, "note", 18)
	noteArt:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", PAD, 119)
	local noteLabel = Kit.Caption(card, L.NOTE_LABEL)
	noteLabel:SetPoint("LEFT", noteArt, "RIGHT", 7, 0)

	card.note = Kit.Input(card, {
		placeholder = L.NOTE_HINT, multiline = true, max = 120,
		onChange = function(text, byUser)
			if byUser and selected then
				selected.note = ns.NoteText(text)
				layoutRows(listView.scroll.offset)
			end
		end,
	})
	card.note:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", PAD, 48)
	card.note:SetWidth(CARD_W - PAD * 2)

	card.delete = Kit.Button(card, {
		text = L.DELETE, icon = "trash", iconSize = 12, style = "danger", w = CARD_W - PAD * 2, h = 24,
		onClick = function()
			if not selected then
				return
			end
			if card.armed then
				local entry = selected
				ns.Select(nil)
				ns.Remove(entry)
			else
				-- two clicks to delete: the first one arms the button for three seconds
				card.armed = true
				card.delete:SetStyle("hot")
				card.delete:SetLabel(L.DELETE_SURE)
				local entry = selected
				C_Timer.After(3, function()
					if selected == entry then
						disarmDelete()
					end
				end)
			end
		end,
	})
	card.delete:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", PAD, 14)
	card:Hide()
end

function ns.Select(entry)
	selected = entry
	if not win then
		return
	end
	if not entry then
		if card then
			card.note:Blur()
			card:Hide()
		end
		layoutRows(listView.scroll.offset)
		return
	end
	if not card then
		buildCard()
	end
	disarmDelete()
	-- beside the window, on the side where the screen has room
	card:ClearAllPoints()
	local right, screen = win:GetRight(), UIParent:GetWidth()
	if right and screen and right + CARD_W + 12 > screen then
		card:SetPoint("TOPRIGHT", win, "TOPLEFT", -6, 0)
	else
		card:SetPoint("TOPLEFT", win, "TOPRIGHT", 6, 0)
	end
	card.note:Blur()
	card.note:SetText(entry.note or "")
	fillCard()
	if not card:IsShown() then
		card:SetAlpha(0)
		card:Show()
		Kit.Tween(card, 0, 1, 0.18, function(a) card:SetAlpha(a) end)
	end
	layoutRows(listView.scroll.offset)
end

-- The settings tab --------------------------------------------------------------------------------

-- The language is read when the windows are built, so a new choice needs the interface to
-- reload. The question is asked in the language just chosen.
function ns.ChooseLanguage(choice, again)
	ns.db.lang = ns.LOCALES[choice] and choice or nil
	local lang = ns.Language(ns.db.lang)
	if lang == ns.LANG then
		return
	end
	local T = ns.LOCALES[lang]
	Kit.Ask({
		title = T.RELOAD_TITLE, body = T.RELOAD_BODY, yes = T.RELOAD_NOW, no = T.RELOAD_LATER,
		onYes = function()
			if again then
				ns.db.intro = nil -- chosen on the first-run screen: it comes back in the new language
			end
			ReloadUI()
		end,
	})
end

-- The three choices of the language switch, for the settings and the first-run screen.
function ns.LanguageSwitch(parent, again)
	local choices = {}
	for i, language in ipairs(ns.LANGUAGES) do
		choices[i] = { language[1], language[2] or L.LANG_AUTO }
	end
	return Kit.Segments(parent, choices, function() return ns.db.lang or "auto" end, function(key)
		ns.ChooseLanguage(key, again)
	end)
end

local function buildSettings(parent)
	local view = CreateFrame("Frame", nil, parent)
	view:SetAllPoints(parent)
	local scroll = Kit.Scroll(view)
	scroll:SetAllPoints(view)
	view.scroll = scroll
	local content = scroll.content
	local opt = ns.opt
	local controls = {}
	view.controls = controls -- by option name
	local y = 0
	local ROW = 40

	local function section(text)
		y = y - (y == 0 and 2 or 16)
		local label = Kit.Caption(content, text)
		label:SetPoint("TOPLEFT", content, "TOPLEFT", 0, y)
		y = y - 18
	end

	-- a gold name, a line of plain words under it, the control on the right
	local function row(key, title, desc, control)
		local name = Kit.Label(content, 12, C.gold)
		name:SetPoint("TOPLEFT", content, "TOPLEFT", 0, y - (desc and 5 or 13))
		name:SetText(title)
		if desc then
			local sub = Kit.Label(content, 11, C.sub)
			sub:SetPoint("TOPLEFT", content, "TOPLEFT", 0, y - 21)
			sub:SetWidth(INNER - 22 - control:GetWidth())
			sub:SetText(desc)
		end
		control:SetPoint("RIGHT", content, "TOPRIGHT", -8, y - ROW / 2)
		controls[key] = control
		y = y - ROW
	end

	local function toggle(key, title, desc)
		row(key, title, desc, Kit.Toggle(content, function() return opt[key] end, function(value) opt[key] = value end))
	end

	section(L.SEC_ALERT)
	toggle("alert", L.OPT_ALERT, L.OPT_ALERT_D)
	toggle("flash", L.OPT_FLASH, L.OPT_FLASH_D)
	toggle("sound", L.OPT_SOUND, L.OPT_SOUND_D)
	row("soundName", L.OPT_MELODY, L.OPT_MELODY_D, Kit.Select(content, {
		items = ns.Alert.SoundItems(), width = 190, stay = true, -- stays open: try one after another
		get = function() return opt.soundName end,
		set = function(key)
			opt.soundName = key
			ns.Alert.PlaySound(key) -- hear it at once
		end,
	}))
	row("scale", L.OPT_SCALE, nil, Kit.Slider(content, {
		min = 0.6, max = 1.6, step = 0.05, width = 140,
		get = function() return opt.scale end,
		set = function(v) opt.scale = v ns.Alert.Refresh() end,
		format = function(v) return math.floor(v * 100 + 0.5) .. "%" end,
	}))
	row("duration", L.OPT_DURATION, nil, Kit.Slider(content, {
		min = 2, max = 10, step = 0.5, width = 140,
		get = function() return opt.duration end,
		set = function(v) opt.duration = v end,
		format = function(v) return string.format(L.SECONDS, (string.format("%.1f", v):gsub("%.0$", ""))) end,
	}))
	row("cooldown", L.OPT_COOLDOWN, L.OPT_COOLDOWN_D, Kit.Slider(content, {
		min = 15, max = 300, step = 15, width = 140,
		get = function() return opt.cooldown end,
		set = function(v) opt.cooldown = v end,
		format = function(v) return string.format(L.SECONDS, v) end,
	}))
	toggle("marker", L.OPT_MARKER, L.OPT_MARKER_D)
	toggle("chat", L.OPT_CHAT, L.OPT_CHAT_D)

	-- try it, place it
	local half = (INNER - 8 - 8) / 2
	local test = Kit.Button(content, { text = L.BTN_TEST, icon = "play", iconSize = 11, style = "primary", w = half, h = 26, onClick = ns.Alert.Test })
	test:SetPoint("TOPLEFT", content, "TOPLEFT", 0, y - 8)
	local move = Kit.Button(content, {
		text = L.BTN_MOVE, icon = "move", iconSize = 12, style = "soft", w = half, h = 26,
		tip = L.BTN_MOVE, tipBody = L.BTN_MOVE_TIP, tipAnchor = "ANCHOR_TOP",
		onClick = function()
			if ns.Alert.IsUnlocked() then ns.Alert.Lock() else ns.Alert.Unlock() end
		end,
	})
	move:SetPoint("LEFT", test, "RIGHT", 8, 0)
	view.test, view.move = test, move
	y = y - 44

	-- how loud for whom: our own enemies, the clan's, the friends'
	section(L.SEC_WHO)
	local function loudness(key, title, desc)
		row(key, title, desc, Kit.Select(content, {
			items = { { "full", L.LEVEL_FULL }, { "quiet", L.LEVEL_QUIET }, { "chat", L.LEVEL_CHAT }, { "none", L.LEVEL_NONE } },
			width = 190,
			get = function() return opt[key] end,
			set = function(value) opt[key] = value end,
		}))
	end
	local function ownSound(key, title, desc)
		local items = { { "same", L.SOUND_SAME } }
		for _, item in ipairs(ns.Alert.SoundItems()) do
			items[#items + 1] = item
		end
		row(key, title, desc, Kit.Select(content, {
			items = items, width = 190, stay = true,
			get = function() return opt[key] end,
			set = function(value)
				opt[key] = value
				ns.Alert.PlaySound(value == "same" and opt.soundName or value)
			end,
		}))
	end
	loudness("whoMine", L.OPT_WHO_MINE, L.OPT_WHO_MINE_D)
	loudness("whoClan", L.OPT_WHO_CLAN, L.OPT_WHO_CLAN_D)
	ownSound("soundClan", L.OPT_SOUND_CLAN, L.OPT_SOUND_CLAN_D)
	loudness("whoFriend", L.OPT_WHO_FRIEND, L.OPT_WHO_FRIEND_D)
	ownSound("soundFriend", L.OPT_SOUND_FRIEND, L.OPT_SOUND_FRIEND_D)

	section(L.SEC_CLAN)
	toggle("clanToast", L.OPT_CLAN_TOAST, L.OPT_CLAN_TOAST_D)
	toggle("clanChat", L.OPT_CLAN_CHAT, L.OPT_CLAN_CHAT_D)
	toggle("clanNew", L.OPT_CLAN_NEW, L.OPT_CLAN_NEW_D)
	toggle("clanOnline", L.OPT_CLAN_ONLINE, L.OPT_CLAN_ONLINE_D)

	-- the addon's eyes: both switches change settings of the game, so each has its own function
	section(L.SEC_EYES)
	row("plates", L.OPT_PLATES, L.OPT_PLATES_D, Kit.Toggle(content, function() return opt.plates end, ns.SetKeepPlates))
	row("range", L.OPT_RANGE, L.OPT_RANGE_D, Kit.Toggle(content, function() return opt.range end, ns.SetLongRange))

	section(L.SEC_RECORD)
	toggle("autoKill", L.OPT_AUTOKILL, L.OPT_AUTOKILL_D)
	toggle("autoAssist", L.OPT_AUTOASSIST, L.OPT_AUTOASSIST_D)
	toggle("death", L.OPT_DEATH, L.OPT_DEATH_D)
	toggle("bg", L.OPT_BG, L.OPT_BG_D)

	section(L.SEC_UI)
	row("lang", L.OPT_LANG, L.OPT_LANG_D, ns.LanguageSwitch(content))
	toggle("share", L.OPT_SHARE, L.OPT_SHARE_D)
	toggle("menus", L.OPT_MENUS, L.OPT_MENUS_D)
	row("minimap", L.OPT_MINIMAP, L.OPT_MINIMAP_D, Kit.Toggle(content, ns.MinimapShown, ns.SetMinimapShown))

	scroll:SetHeights(CONTENT_H, -y + 8)
	scroll.onScroll = function() Kit.Menu():Hide() end -- a list left open would hang in the air

	function view.Refresh()
		for _, control in pairs(controls) do
			control:Refresh()
		end
	end
	return view
end

-- The window itself -------------------------------------------------------------------------------

-- The one thing the addon cannot work without, said in words: the state is the coloured one.
local function updateStatus()
	if not win then
		return
	end
	local on = ns.NameplatesOn() ~= false
	win.status:SetText(L.STATUS_LABEL .. " |cff" .. ns.Hex(on and C.ok or C.amber) .. (on and L.STATE_ON or L.STATE_OFF) .. "|r"
		.. (on and ns.LongRange() and (", " .. L.STATUS_RANGE) or ""))
	win.fix:SetShown(not on)
	win.version:SetShown(on) -- the two share the corner
	local newer = ns.NewerVersion()
	win.version:SetText("v" .. ns.VERSION .. (newer and (", " .. string.format(L.STATUS_NEWER, newer)) or ""))
	local color = newer and C.gold or C.mute
	win.version:SetTextColor(color[1], color[2], color[3])
end

local function showTab(key)
	listView:SetShown(key == "list")
	shareView:SetShown(key == "share")
	clanView:SetShown(key == "clan")
	settingsView:SetShown(key == "settings")
	Kit.Menu():Hide() -- a list left open would hang over another tab
	if key ~= "list" then
		ns.Select(nil)
		win.count:SetText(ns.Count()) -- "found 2 of 9" belongs to the list and its filters
	end
	if key == "settings" then
		settingsView.Refresh()
	elseif key == "share" then
		shareView.Refresh()
	elseif key == "clan" then
		clanView.Refresh()
	else
		refreshList()
	end
end

local function build()
	win = Kit.Window({
		name = "GayListFrame", onClose = function() ns.Toggle() end,
		onMoved = function()
			local cx, cy = win:GetCenter()
			local ux, uy = UIParent:GetCenter()
			if cx and cy and ux and uy then
				ns.opt.winX, ns.opt.winY = math.floor(cx - ux + 0.5), math.floor(cy - uy + 0.5)
				win:ClearAllPoints()
				win:SetPoint("CENTER", UIParent, "CENTER", ns.opt.winX, ns.opt.winY)
			end
			if selected then
				ns.Select(selected) -- the card may have to change sides
			end
		end,
	})
	win:SetSize(W, H)
	win:SetPoint("CENTER", UIParent, "CENTER", ns.opt.winX or 0, ns.opt.winY or 20)

	-- header: the logo, the name in gold, how many are on the list
	local logo = Kit.Art(win, "logo", 26)
	logo:SetPoint("TOPLEFT", win, "TOPLEFT", PAD, -12)
	local title = Kit.Label(win, 15, C.gold)
	title:SetPoint("LEFT", logo, "RIGHT", 9, 0)
	title:SetText("Gay List")
	win.count = Kit.Label(win, 13, C.mute)
	win.count:SetPoint("LEFT", title, "RIGHT", 8, 0)

	win.help = Kit.Button(win, {
		icon = "info", w = 24, h = 24, iconSize = 14, style = "ghost",
		tip = L.HELP_TIP, tipBody = L.HELP_TIP_BODY, tipAnchor = "ANCHOR_TOP",
		onClick = function() ns.Intro() end,
	})
	win.help:SetPoint("RIGHT", win.close, "LEFT", -2, 0)

	win.tabs = Kit.Tabs(win, {
		{ "list", L.TAB_LIST, "list" }, { "share", L.TAB_SHARE, "users" }, { "clan", L.TAB_CLAN, "shield" },
		{ "settings", L.TAB_SETTINGS, "sliders" },
	}, showTab)
	win.tabs:SetPoint("TOPLEFT", win, "TOPLEFT", PAD - 8, -HEADER)

	local body = CreateFrame("Frame", nil, win)
	body:SetPoint("TOPLEFT", win, "TOPLEFT", PAD, -CONTENT_TOP)
	body:SetSize(INNER, CONTENT_H)
	listView = buildList(body)
	shareView = ns.Share.BuildView(body, INNER, CONTENT_H)
	clanView = ns.Clan.BuildView(body, INNER, CONTENT_H)
	settingsView = buildSettings(body)
	win.list, win.share, win.clan, win.settings = listView, shareView, clanView, settingsView

	-- footer: can the addon see anything at all
	win.status = Kit.Label(win, 11, C.sub)
	win.status:SetPoint("BOTTOMLEFT", win, "BOTTOMLEFT", PAD, 11)
	win.fix = Kit.Button(win, {
		text = L.STATUS_FIX, style = "soft", w = 84, h = 20, size = 11,
		tip = L.STATUS_FIX, tipBody = L.STATUS_FIX_TIP, tipAnchor = "ANCHOR_TOP",
		onClick = function() ns.EnableNameplates() updateStatus() end,
	})
	win.fix:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -PAD, 6)
	local version = Kit.Label(win, 10, C.mute)
	version:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -PAD, 11)
	version:SetText("v" .. ns.VERSION)
	win.version = version

	win.tabs:Select("list", true)
	showTab("list")
	win:SetScript("OnHide", function() Kit.Menu():Hide() end)

	-- "5 min ago" and the nearby marks keep moving while the window is open
	C_Timer.NewTicker(2, ns.Guard("refresh", function()
		if win:IsShown() and listView:IsShown() then
			layoutRows(listView.scroll.offset)
			if selected and card and card:IsShown() and not card.note.focus then
				fillCard()
			end
		end
	end))
end

function ns.Open(tab)
	if not win then
		build()
	end
	if tab then
		win.tabs:Select(tab, true)
		showTab(tab)
	end
	updateStatus()
	if listView:IsShown() then
		refreshList()
	end
	Kit.FadeIn(win)
end

function ns.Toggle()
	if win and win:IsShown() then
		Kit.FadeOut(win)
	else
		ns.Open()
	end
end

-- /gay shots: the game's own screenshot of every screen of the window, one after another, with
-- the lines of /gay debug in the chat: the list, the card of a player (one who came from the
-- clan or a friend, when there is one), the Friends and Clan tabs, the settings from top to
-- bottom. They land in the game's Screenshots folder: the addon as the game really draws it,
-- for whoever works on it. Where the game gives an addon no screenshot, the screens still
-- change by themselves and the player presses Print Screen on each.
local SHOT_EVERY = 2.5 -- seconds a screen stays up
local SHOT_PAGES = 6 -- of the settings, at most
local shooting = false

-- The player whose card is shown: the first by name of those somebody else has, else the first.
local function shotEntry()
	local best, bestBorrowed
	for _, entry in pairs(ns.db.players) do
		local borrowed = ns.Clan.Holders(entry) ~= nil or entry.from ~= nil
		if not best or (borrowed and not bestBorrowed) or (borrowed == bestBorrowed and entry.key < best.key) then
			best, bestBorrowed = entry, borrowed
		end
	end
	return best
end

function ns.Shots()
	if shooting then
		return
	end
	shooting = true
	ns.Open("settings") -- built now, so that its height is known
	local scroll = settingsView.scroll
	local page = math.max(scroll.viewHeight - 40, 100)
	local pages = math.min(SHOT_PAGES, math.ceil(math.max(scroll.contentHeight - scroll.viewHeight, 0) / page) + 1)
	local steps = {
		function() ns.Select(nil) ns.Open("list") end,
		function() ns.Select(shotEntry()) end,
		function() ns.Select(nil) ns.Open("share") end,
		function() ns.Open("clan") end,
	}
	for n = 1, pages do
		steps[#steps + 1] = function()
			ns.Open("settings")
			scroll:ScrollTo((n - 1) * page, true)
		end
	end
	steps[1]()
	local shoot = type(Screenshot) == "function" and Screenshot or nil
	ns.Print(string.format(shoot and L.SHOTS_START or L.SHOTS_MANUAL, math.ceil(#steps * SHOT_EVERY)))
	ns.Debug()
	local taken = 0
	for i, step in ipairs(steps) do
		ns.After((i - 1) * SHOT_EVERY, "shots", step)
		ns.After((i - 1) * SHOT_EVERY + 1.2, "shots", function()
			if shoot and pcall(shoot) then
				taken = taken + 1
			end
		end)
	end
	ns.After(#steps * SHOT_EVERY, "shots", function()
		shooting = false
		scroll:ScrollTo(0, true)
		ns.Open("list")
		if shoot then
			ns.Print(string.format(L.SHOTS_DONE, taken))
		end
	end)
end

ns.On("LIST_CHANGED", function()
	if win and win:IsShown() then
		if selected and ns.db.players[selected.key] ~= selected then
			ns.Select(nil)
		end
		if listView:IsShown() then
			refreshList()
		else
			win.count:SetText(ns.Count())
		end
		if shareView:IsShown() then
			shareView.Refresh()
		end
		if selected and card and card:IsShown() then
			fillCard()
		end
	end
end)

ns.On("CLAN_CHANGED", function()
	if win and win:IsShown() then
		if clanView:IsShown() then
			clanView.Refresh()
		elseif listView:IsShown() then
			refreshList() -- what the clan has from us shows in the list's counts
		end
	end
end)

ns.On("SHARE_STATUS", function()
	if win and win:IsShown() and shareView:IsShown() then
		shareView.Refresh()
	end
end)

ns.On("PLATES_CHANGED", updateStatus)
ns.On("VERSION_NEWER", updateStatus)
ns.On("MOVER_CLOSED", function()
	if win and not win:IsShown() then
		ns.Open("settings")
	end
end)

-- An entry in the game's own Options > AddOns list: one button that opens this window.
ns.On("LOGIN", function()
	pcall(function()
		local stub = CreateFrame("Frame")
		local logo = Kit.Art(stub, "logo", 48)
		logo:SetPoint("TOPLEFT", stub, "TOPLEFT", 24, -24)
		local title = Kit.Label(stub, 20, C.gold)
		title:SetPoint("LEFT", logo, "RIGHT", 14, 8)
		title:SetText("Gay List")
		local hint = Kit.Label(stub, 12, C.text)
		hint:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
		hint:SetText(L.BLIZZ_HINT)
		local open = Kit.Button(stub, {
			text = L.BLIZZ_OPEN, style = "primary", w = 200, h = 28,
			onClick = function()
				-- close the game's panel first, open ours on the next frame
				if SettingsPanel and SettingsPanel:IsShown() and not InCombatLockdown() then
					HideUIPanel(SettingsPanel)
				end
				C_Timer.After(0, function() ns.Open("settings") end)
			end,
		})
		open:SetPoint("TOPLEFT", logo, "BOTTOMLEFT", 0, -20)
		stub.open = open
		local category = Settings.RegisterCanvasLayoutCategory(stub, "Gay List")
		Settings.RegisterAddOnCategory(category)
	end)
end)
