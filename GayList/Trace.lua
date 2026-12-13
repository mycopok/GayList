-- Gay List: the black box. What the eyes saw, when, and how far away it was.
--
-- The addon cannot be watched at work in somebody's game, so it keeps its own record, in the
-- saved file next to the list (GayListDB.trace, the last 600 lines), to be read from disk later:
--   * for every enemy player: how he was first read (nameplate, click, mouseover, a friend's
--     target), when his nameplate came and went, when he became the target and whether a
--     nameplate was there at that moment, each with the distance;
--   * for the session: how many nameplates the game showed, how many of them without the unit
--     being the target, and at what distance the nameplates of hostile creatures first came up.
--     Those say how far the game really draws a nameplate, and so how far the addon can see.
-- Nothing is sent anywhere.

local ADDON, ns = ...
local R = ns.R

local Trace = {}
ns.Trace = Trace

local KEEP = 600 -- lines in the saved file
local TRACKED = 60 -- enemy players written out one by one in a session; the rest are only counted
local SOON = 2 -- seconds: a nameplate that comes this soon after the click came with the click

-- Distance: items of known reach, the question the game answers for any hostile unit. The list
-- is the one LibRangeCheck-3.0 keeps for this client (yards, then the items).
local LADDER = {
	{ 5, 8149, 16308 }, { 10, 9606, 17626 }, { 15, 4559 }, { 20, 10645, 4388 }, { 25, 13289 }, { 30, 835, 7734 },
	{ 35, 18904, 1399 }, { 40, 4945, 8348 }, { 45, 221316 }, { 100, 23715, 5418 },
}

local measuring = true -- off for the rest of the session once the game refuses anything of ours
local tracks, trackCount = {}, 0 -- key -> the story of one enemy player
local plates = {} -- nameplate token -> { guid, kind, free }: who holds it now
local tick, inView = 0, 0
local startedAt
local count = {
	scans = 0, most = 0, shown = 0, forbidden = 0,
	hostile = 0, hostileFree = 0, other = 0, otherFree = 0, friend = 0, hidden = 0,
	at = {}, -- "35-40" -> hostile creatures whose nameplate first came up at that distance
	sighted = {}, -- how the listed players were noticed
}

local function write(fmt, ...)
	local db = ns.db
	if not db then
		return
	end
	local ok, line = pcall(string.format, fmt, ...)
	local trace = db.trace
	trace[#trace + 1] = date("%d.%m %H:%M:%S") .. " " .. (ok and line or fmt)
	if #trace > KEEP then
		table.remove(trace, 1)
	end
end

-- Asking the game -----------------------------------------------------------------------------

-- Are the two tokens one unit: true, false, or nil when the game will not say.
local function same(a, b)
	local ok, yes = pcall(UnitIsUnit, a, b)
	yes = ok and R(yes)
	if not ok or type(yes) ~= "boolean" then
		return nil
	end
	return yes
end

local function hostile(unit)
	local ok, yes = pcall(UnitCanAttack, "player", unit)
	return ok and R(yes) == true
end

local function reaches(item, unit)
	local ok, near = pcall(C_Item.IsItemInRange, item, unit)
	if ok then
		near = R(near)
		if type(near) == "boolean" then
			return near
		end
	end
	return nil
end

-- How far a unit we can attack is: "30-35", "under 5", "over 100", or "?" when the game will
-- not say (a unit we cannot attack, or none of the items is known to this client).
local function distance(unit)
	if not measuring or not (C_Item and C_Item.IsItemInRange) or not hostile(unit) then
		return "?"
	end
	local over, under
	for i = 1, #LADDER do
		local rung, near = LADDER[i], nil
		for j = 2, #rung do
			near = reaches(rung[j], unit)
			if near ~= nil then
				break
			end
		end
		if near == true then
			under = rung[1]
			break
		elseif near == false then
			over = rung[1]
		end
	end
	if over and under then
		return over .. "-" .. under
	end
	return (under and ("under " .. under)) or (over and ("over " .. over)) or "?"
end

-- The nameplate that belongs to the same unit as this token, if there is one.
local function plateOf(unit)
	for i = 1, 40 do
		local token = "nameplate" .. i
		if same(token, unit) then
			return token
		end
	end
	return nil
end

-- Ourselves at this moment: alive, dead or a ghost, and whether in a fight.
local function me()
	local life = "alive"
	local ok, dead = pcall(UnitIsDeadOrGhost, "player")
	if ok and R(dead) == true then
		local known, ghost = pcall(UnitIsGhost, "player")
		life = (known and R(ghost) == true) and "ghost" or "dead"
	end
	return life .. (InCombatLockdown() and ", in a fight" or "")
end

local function yes(value)
	if value == nil then
		return "?"
	end
	return value and "yes" or "no"
end

-- One enemy player ------------------------------------------------------------------------------

local function say(t, fmt, ...)
	if t.n <= TRACKED then
		local ok, line = pcall(string.format, fmt, ...)
		write("E%d %s [%s]", t.n, ok and line or fmt, me())
	end
end

local function enemy(unit, via, info)
	local t = tracks[info.key]
	local now = GetTime()
	if not t then
		trackCount = trackCount + 1
		t = { n = trackCount, firstVia = via, firstAt = now }
		tracks[info.key] = t
		local plate = via == "nameplate" or plateOf(unit) ~= nil
		say(t, "%s, level %s %s%s: first read by %s, nameplate %s, %s away, zone %s", info.name, tostring(info.level or "?"),
			tostring(info.class or "?"), ns.Match(info) and ", LISTED" or "", via, yes(plate), distance(unit), tostring(ns.Zone()))
	end
	if via == "nameplate" then
		t.plateTick = tick
		local target = same(unit, "target")
		local free = target == false -- only when the game says so in plain words
		if not t.plate then
			t.plate, t.plateAt, t.everPlate = true, now, true
			local after = ""
			if t.waiting then
				t.plateDelay, t.waiting = now - t.waiting, nil
				after = string.format(", %.1f s after the click", t.plateDelay)
			end
			say(t, "nameplate on, %s away, target %s%s", distance(unit), yes(target), after)
		end
		if free and not t.everFree then
			t.everFree = true
			say(t, "has a nameplate without being the target")
		end
	elseif via == "target" then
		t.targetTick = tick
		if not t.target then
			t.target = true
			local plate = t.plate or plateOf(unit) ~= nil
			if t.plateAtClick == nil then
				t.plateAtClick = plate -- the first time only: that is the click that told us who he is
				if not plate then
					t.waiting = now
				end
			end
			say(t, "is the target now, nameplate %s, %s away", yes(plate), distance(unit))
		end
	end
end

-- The scan, as Detect runs it -------------------------------------------------------------------

function Trace.Begin()
	tick = tick + 1
	inView = 0
	count.scans = count.scans + 1
end

-- Every unit the scan reads: token, the word for where it was read, and what readUnit made of
-- it (info, or nil with "hidden" for a player whose name the game keeps back).
function Trace.Unit(unit, via, info, note)
	if via == "nameplate" then
		inView = inView + 1
		local guid = R(UnitGUID(unit))
		if type(guid) ~= "string" then
			guid = false
		end
		local plate = plates[unit]
		if not plate or plate.guid ~= guid then
			local kind
			if info then
				kind = info.enemy and "enemy" or "friend"
			elseif note == "hidden" then
				kind = "hidden"
			elseif R(UnitIsPlayer(unit)) then
				kind = nil -- a player whose name is not loaded yet: the next look says who
			else
				kind = hostile(unit) and "hostile" or "other"
			end
			if kind then
				plate = { guid = guid, kind = kind }
				plates[unit] = plate
				if kind ~= "enemy" then
					count[kind] = count[kind] + 1
				end
				if kind == "hostile" then
					local span = distance(unit)
					count.at[span] = (count.at[span] or 0) + 1
				end
			else
				plate = nil
			end
		end
		if plate and not plate.free and (plate.kind == "hostile" or plate.kind == "other") and same(unit, "target") == false then
			plate.free = true
			count[plate.kind .. "Free"] = count[plate.kind .. "Free"] + 1
		end
	end
	if info and info.enemy then
		enemy(unit, via, info)
	end
end

-- A nameplate token nobody holds any more.
function Trace.Gone(unit)
	plates[unit] = nil
end

function Trace.End()
	if inView > count.most then
		count.most = inView
	end
	local now = GetTime()
	for _, t in pairs(tracks) do
		if t.plate and t.plateTick ~= tick then
			t.plate = false
			say(t, "nameplate off after %d s", now - t.plateAt)
		end
		if t.target and t.targetTick ~= tick then
			t.target = false
			say(t, "is the target no more, nameplate %s", yes(t.plate))
		end
	end
end

-- The game announced a nameplate (the forbidden ones are those an addon may read but not touch).
function Trace.Shown(forbidden)
	count.shown = count.shown + 1
	if forbidden then
		count.forbidden = count.forbidden + 1
	end
end

function Trace.Sighted(via)
	count.sighted[via] = (count.sighted[via] or 0) + 1
end

-- The session in words -----------------------------------------------------------------------------

local function listed(t, order)
	local parts = {}
	for key, n in pairs(t) do
		parts[#parts + 1] = key .. ": " .. n
	end
	table.sort(parts, order)
	return #parts > 0 and table.concat(parts, ", ") or "none"
end

-- "30-35: 4" before "35-40: 2": by the first number in the text
local function byDistance(a, b)
	local x, y = tonumber(a:match("%d+")) or 1000, tonumber(b:match("%d+")) or 1000
	if x ~= y then
		return x < y
	end
	return a < b
end

function Trace.Lines()
	local first, withPlate, free, clicked, there, soon, later, never = {}, 0, 0, 0, 0, 0, 0, 0
	for _, t in pairs(tracks) do
		first[t.firstVia] = (first[t.firstVia] or 0) + 1
		withPlate = withPlate + (t.everPlate and 1 or 0)
		free = free + (t.everFree and 1 or 0)
		if t.plateAtClick ~= nil then
			clicked = clicked + 1
			if t.plateAtClick then
				there = there + 1
			elseif not t.plateDelay then
				never = never + 1
			elseif t.plateDelay <= SOON then
				soon = soon + 1
			else
				later = later + 1
			end
		end
	end
	return {
		string.format("%d min, %d scans; nameplates announced %d (forbidden %d), most at once %d; hostile creatures %d (%d while not the target); "
			.. "other creatures %d (%d while not the target); friendly players %d; hidden names %d",
			math.floor((GetTime() - (startedAt or GetTime())) / 60), count.scans, count.shown, count.forbidden, count.most,
			count.hostile, count.hostileFree, count.other, count.otherFree, count.friend, count.hidden),
		"nameplates of hostile creatures first came up at: " .. listed(count.at, byDistance),
		string.format("enemy players %d, first read by: %s; with a nameplate %d (%d while not the target); clicked %d: nameplate already there %d, "
			.. "came within %d s %d, came later %d, never %d; listed sighted by: %s",
			trackCount, listed(first), withPlate, free, clicked, there, SOON, soon, later, never, listed(count.sighted)),
	}
end

ns.On("LOGIN", function()
	startedAt = GetTime()
	-- the items of the ladder: the game answers only for those it has loaded
	local ready = {}
	for i = 1, #LADDER do
		local rung, known = LADDER[i], false
		for j = 2, #rung do
			if C_Item and C_Item.RequestLoadItemDataByID then
				pcall(C_Item.RequestLoadItemDataByID, rung[j])
			end
			if C_Item and C_Item.GetItemInfoInstant then
				local ok, id = pcall(C_Item.GetItemInfoInstant, rung[j])
				known = known or (ok and R(id) ~= nil)
			end
		end
		if known then
			ready[#ready + 1] = rung[1]
		end
	end
	ns.After(2, "trace", function()
		local version, build, _, interface = GetBuildInfo()
		write("--- start: addon %s, game %s (%s, %s), %s; %s; distances known: %s", ns.VERSION, tostring(version), tostring(build),
			tostring(interface), tostring(GetLocale()), ns.EyesLine(), #ready > 0 and table.concat(ready, " ") or "none")
	end)
end)

-- The game refused something the addon did. The distance question is the only thing here it
-- could mind, so it is not asked again this session: better a record without distances.
ns.On("REFUSED", function()
	if measuring then
		measuring = false
		write("--- the game refused an action of the addon: no distances from here on")
	end
end)

ns.Event("PLAYER_LOGOUT", function()
	for _, line in ipairs(Trace.Lines()) do
		write("--- end: %s", line)
	end
end)
