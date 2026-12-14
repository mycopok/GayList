-- Gay List: eyes. Who is around, who killed you, whom you paid back.
--
-- The Forever client closes the combat log to addons, so everything comes from unit tokens:
-- every nameplate, our target, focus and mouseover, and whatever the group has in target are
-- read when they appear and once a second while they stay. A death is explained by Blizzard's
-- death recap, read half a second after it and, when it is not there yet, once more at two
-- seconds.

local ADDON, ns = ...
local L, R = ns.L, ns.R
local Trace = ns.Trace

local SCAN_INTERVAL = 1
local TARGETING_WINDOW = 6 -- seconds before a death that "had you targeted" counts
local GANG_WINDOW = 12 -- seconds before a death that "in combat with you in his target" counts
local RECAP_DELAYS = { 0.5, 2 } -- the recap is filled in shortly after PLAYER_DEAD
local RECAP_FRESH = 60 -- seconds: a recap whose last hit is older belongs to an earlier death
local SAME_RECAP = 10 -- seconds: last hits this close in time are one and the same recap
local SEEN_LIMIT = 3000

-- Where an enemy player can turn up. The nameplates: the game shows 40 at most.
local PLATES = {}
for i = 1, 40 do
	PLATES[i] = "nameplate" .. i
end
-- The rest, each with the word the journal has for it.
local OTHERS = {
	{ "target", "target" }, { "focus", "focus" }, { "mouseover", "mouseover" }, { "softenemy", "soft target" },
	{ "targettarget", "target of target" }, { "focustarget", "target of target" }, { "pettarget", "target of target" },
}
for i = 1, 4 do
	OTHERS[#OTHERS + 1] = { "party" .. i .. "target", "group" }
end
for i = 1, 40 do
	OTHERS[#OTHERS + 1] = { "raid" .. i .. "target", "group" }
end

local seenAt = {} -- key -> GetTime() of the last sighting of a listed player
local targeting = {} -- key -> { at, fightAt, info }: enemies that had us targeted, and when in combat
local byGuidSeen, byKeySeen, seenCount = {}, {}, 0 -- enemy players read this session
local spent = {} -- the recap that is used up: { id = the number in its link, stamp = the time of its last hit }
ns.lastDeath = nil -- how the last death was resolved, for /gay debug

-- Reading a unit ------------------------------------------------------------------------------

local function exists(unit)
	local ok, there = pcall(UnitExists, unit)
	return ok and R(there) == true
end

-- What the game lets us read about a player unit: { name, key, guid, class, classLoc, race,
-- raceFile, level, guild, guildKnown, enemy }. nil for creatures, for ourselves and for hidden
-- names. The second value is "hidden" for a player whose name the game keeps back.
local function readUnit(unit)
	if not exists(unit) or not R(UnitIsPlayer(unit)) then
		return nil
	end
	local first, surname = UnitName(unit)
	first, surname = R(first), R(surname)
	if type(first) ~= "string" then
		return nil, "hidden"
	end
	if first == "" or first == UNKNOWNOBJECT then
		return nil -- not loaded yet: the next look has it
	end
	if type(surname) == "string" and surname ~= "" then
		first = first .. " " .. surname
	end
	local name = ns.CleanName(first, true)
	if not name then
		return nil
	end
	local key = ns.Key(name)
	local guid = R(UnitGUID(unit))
	if type(guid) ~= "string" then
		guid = nil
	end
	if key == ns.myKey or (guid and guid == ns.myGUID) then
		return nil
	end

	local info = (guid and byGuidSeen[guid]) or byKeySeen[key] or {}
	info.name, info.key, info.guid = name, key, guid or info.guid
	local classLoc, class = UnitClass(unit)
	classLoc, class = R(classLoc), R(class)
	if type(class) == "string" then
		info.class = class
		info.classLoc = type(classLoc) == "string" and classLoc or info.classLoc
	end
	local race, raceFile = UnitRace(unit)
	race, raceFile = R(race), R(raceFile)
	if type(race) == "string" then
		info.race = race
		info.raceFile = type(raceFile) == "string" and raceFile or info.raceFile
	end
	local level = R(UnitLevel(unit))
	if type(level) == "number" and level > 0 then
		info.level = level
	end
	local guild = R((GetGuildInfo(unit)))
	if type(guild) == "string" and guild ~= "" then
		info.guild, info.guildKnown = guild, true
	end
	local enemy = R(UnitIsEnemy("player", unit))
	if enemy ~= nil then
		info.enemy = enemy and true or false
	end

	-- Enemies are kept for the session: the death recap often carries only a GUID.
	if info.enemy and not byKeySeen[key] then
		if seenCount >= SEEN_LIMIT then
			byGuidSeen, byKeySeen, seenCount = {}, {}, 0
		end
		seenCount = seenCount + 1
		byKeySeen[key] = info
	end
	if info.enemy and guid then
		byGuidSeen[guid] = info
	end
	return info
end
ns.ReadUnit = readUnit

-- No alert for this player until he has been out of sight for the cooldown.
function ns.MarkSeen(key)
	seenAt[key] = GetTime()
end

-- True while a listed player is on screen right now (the window shows a "nearby" mark).
function ns.IsNear(entry)
	local at = seenAt[entry.key]
	return at ~= nil and GetTime() - at <= SCAN_INTERVAL * 2.5
end

-- A player from the list is in view. via: the word for where he was read.
local function sight(info, via)
	local entry, partial = ns.Match(info)
	if not entry then
		return nil
	end
	if not partial then
		ns.Absorb(entry, info)
	end
	entry.lastSeen = time()
	entry.lastSeenZone = ns.Zone() or entry.lastSeenZone
	local now = GetTime()
	local seenKey = partial and info.key or entry.key
	local previous = seenAt[seenKey]
	seenAt[seenKey] = now
	if partial then
		seenAt[entry.key] = now
	end
	if not previous or now - previous > ns.opt.cooldown then
		ns.Log("sighting %s (%s) by %s", info.name, partial and "first name" or "listed", via)
		Trace.Sighted(via)
		-- how loud depends on whose enemy he is: ours, the clan's or a friend's
		local level, whose = ns.Loudness(entry)
		if ns.opt.chat and level ~= "none" then
			local line = string.format(L.CHAT_SPOTTED, "|cff" .. ns.ClassHex(info.class or entry.class) .. info.name .. "|r")
			local holders = ns.Clan.Holders(entry)
			if entry.kills > 0 then
				line = line .. " " .. string.format(L.CHAT_SPOTTED_KILLS, ns.Times(entry.kills))
			elseif holders and entry.assists == 0 then
				line = line .. " " .. string.format(L.CHAT_SPOTTED_CLAN, ns.Clan.Names(holders))
			elseif entry.from and entry.assists == 0 then
				line = line .. " " .. string.format(L.CHAT_SPOTTED_FRIEND, entry.from)
			end
			ns.Print(line)
		end
		if level == "full" or level == "quiet" then
			ns.Alert.Fire(entry, info, level == "quiet", whose)
		end
		ns.Fire("LIST_CHANGED")
	end
	return entry
end

-- An enemy player with us in his target is a suspect; one who is also in combat is fighting us.
local function noteTargeting(unit, info)
	local ok, same = pcall(UnitIsUnit, unit .. "target", "player")
	if not (ok and R(same)) then
		return
	end
	local seen = targeting[info.key]
	if not seen then
		seen = {}
		targeting[info.key] = seen
	end
	seen.at, seen.info = GetTime(), info
	local known, fighting = pcall(UnitAffectingCombat, unit)
	if known and R(fighting) then
		seen.fightAt = seen.at
	end
end

-- Flag above the nameplate ------------------------------------------------------------------------

local markers = {} -- unit -> frame
local MARKER = 40 -- the side of the flag
local BOB_RISE, BOB_TIME = 6, 1 -- the flag floats this far up and back down, once in so many seconds

-- The flag floats on a wave worked out for every frame. An animation of the game for so small
-- and slow a move went in steps: a texture is drawn on whole screen pixels unless told not to,
-- and a looping move has ends to stop at.
local function bob(marker, elapsed)
	marker.wave = (marker.wave + elapsed / BOB_TIME) % 1
	marker.tex:SetPoint("CENTER", marker, "CENTER", 0, BOB_RISE * (0.5 - 0.5 * math.cos(marker.wave * 2 * math.pi)))
end

-- The flag is decoration: what goes wrong with it is written down once and stops nothing.
local function markerFailed(err)
	if not ns.markerError then
		ns.markerError = tostring(err)
		ns.Log("ERROR marker: %s", ns.markerError)
	end
end

local function attachMarker(unit, on)
	local marker = markers[unit]
	if not (on and ns.opt.marker) then
		if marker then
			marker:Hide()
		end
		return
	end
	local plate = C_NamePlate.GetNamePlateForUnit(unit)
	if not plate then
		if marker then
			marker:Hide()
		end
		return
	end
	if not marker then
		marker = CreateFrame("Frame", nil, UIParent)
		marker:SetSize(MARKER, MARKER)
		marker.tex = marker:CreateTexture(nil, "OVERLAY")
		marker.tex:SetTexture(ns.MEDIA .. "Tex\\marker.tga")
		marker.tex:SetSize(MARKER, MARKER)
		marker.tex:SetPoint("CENTER", marker, "CENTER", 0, 0)
		if marker.tex.SetSnapToPixelGrid then
			marker.tex:SetSnapToPixelGrid(false) -- between two pixels too: that is what makes the float smooth
			marker.tex:SetTexelSnappingBias(0)
		end
		marker.wave = 0
		marker:SetScript("OnUpdate", function(_, elapsed)
			local ok, err = pcall(bob, marker, elapsed)
			if not ok then
				marker:SetScript("OnUpdate", nil) -- it stands still from here on
				markerFailed(err)
			end
		end)
		markers[unit] = marker
	end
	if marker.plate ~= plate or not marker:IsShown() then
		marker.plate = plate
		marker:SetParent(plate)
		marker:ClearAllPoints()
		marker:SetPoint("BOTTOM", plate, "TOP", 0, 2)
		marker:Show()
	end
end

-- A nameplate the client will not let us touch must not stop the scan.
local function setMarker(unit, on)
	local ok, err = pcall(attachMarker, unit, on)
	if not ok then
		markerFailed(err)
	end
end

-- Scanning ------------------------------------------------------------------------------------

local function scanUnit(unit, via)
	local info, note = readUnit(unit)
	Trace.Unit(unit, via, info, note) -- the black box keeps what was read, and how
	local entry = info and sight(info, via)
	if via == "nameplate" then
		setMarker(unit, entry ~= nil)
	end
	if info and info.enemy then
		noteTargeting(unit, info)
	end
end

-- The nameplates are asked for by their tokens, not kept from the events: one the game showed
-- without telling, or showed before the addon was listening, is read all the same.
local function scanAll()
	Trace.Begin()
	for i = 1, #PLATES do
		local unit = PLATES[i]
		if exists(unit) then
			scanUnit(unit, "nameplate")
		else
			Trace.Gone(unit)
			setMarker(unit, false)
		end
	end
	for i = 1, #OTHERS do
		local unit = OTHERS[i][1]
		if exists(unit) then
			scanUnit(unit, OTHERS[i][2])
		end
	end
	Trace.End()
	local now = GetTime()
	for key, seen in pairs(targeting) do
		if now - seen.at > 60 then
			targeting[key] = nil
		end
	end
end

-- A nameplate came into view: read at once, the next second would be late for the alert.
local function plateAdded(forbidden)
	return function(unit)
		Trace.Shown(forbidden)
		if type(R(unit)) == "string" then
			scanUnit(unit, "nameplate")
		end
	end
end

local function plateRemoved(unit)
	if type(R(unit)) == "string" then
		Trace.Gone(unit)
		setMarker(unit, false)
	end
end

ns.Event("NAME_PLATE_UNIT_ADDED", plateAdded(false))
ns.Event("NAME_PLATE_UNIT_REMOVED", plateRemoved)
-- A nameplate the game does not let addons touch still has a unit to read: no flag on it, the alert all the same.
ns.Event("FORBIDDEN_NAME_PLATE_UNIT_ADDED", plateAdded(true))
ns.Event("FORBIDDEN_NAME_PLATE_UNIT_REMOVED", plateRemoved)

ns.Event("PLAYER_TARGET_CHANGED", function() scanUnit("target", "target") end)
ns.Event("PLAYER_FOCUS_CHANGED", function() scanUnit("focus", "focus") end)
ns.Event("UPDATE_MOUSEOVER_UNIT", function() scanUnit("mouseover", "mouseover") end)
ns.Event("PLAYER_SOFT_ENEMY_CHANGED", function() scanUnit("softenemy", "soft target") end)

ns.On("LOGIN", function()
	C_Timer.NewTicker(SCAN_INTERVAL, ns.Guard("scan", scanAll))
end)

-- Dying ---------------------------------------------------------------------------------------

local function recapID()
	if not (C_DeathRecap and C_DeathRecap.GetRecapLink) then
		return nil
	end
	local ok, link = pcall(C_DeathRecap.GetRecapLink)
	link = ok and R(link) or nil
	if type(link) ~= "string" then
		return nil
	end
	return tonumber(link:match("death:(%d+)"))
end

-- The player behind one recap line: an info table, or nil for creatures, pets, the
-- environment and names the client hides.
local function recapSource(event)
	if type(event) ~= "table" or ns.IsSecretTable(event) or R(event.hideCaster) then
		return nil
	end
	local guid, sourceName = R(event.sourceGUID), R(event.sourceName)
	if type(sourceName) ~= "string" or sourceName == "" then
		sourceName = nil
	end
	if type(guid) == "string" then
		if guid == ns.myGUID or not guid:find("^Player%-") then
			return nil
		end
		if byGuidSeen[guid] then
			return byGuidSeen[guid]
		end
		-- Never seen on a nameplate: the name comes from the recap, the rest from the GUID.
		local info = { guid = guid }
		local ok, classLoc, class, race, raceFile, _, name = pcall(GetPlayerInfoByGUID, guid)
		if ok then
			classLoc, class, race, raceFile, name = R(classLoc), R(class), R(race), R(raceFile), R(name)
			if type(class) == "string" then
				info.class = class
				info.classLoc = type(classLoc) == "string" and classLoc or nil
			end
			if type(race) == "string" then
				info.race = race
				info.raceFile = type(raceFile) == "string" and raceFile or nil
			end
		end
		local clean = ns.CleanName(sourceName or (ok and type(name) == "string" and name) or nil, true)
		if not clean then
			return nil
		end
		info.name, info.key, info.enemy = clean, ns.Key(clean), true
		return info
	end
	if sourceName then
		local clean = ns.CleanName(sourceName, true)
		return clean and byKeySeen[ns.Key(clean)] or nil
	end
	return nil
end

-- A recap that was read for an earlier death, or given up on. Another number in its link:
-- another recap. The same number, or none: the time of the last hit decides, and the number
-- only when one of the two times is not known. (The link is asked for without a number, which
-- the game's own code never does: should it then carry the same number every time, the times
-- still tell a new recap from the old one.)
local function isSpent(id, stamp)
	if id and spent.id and id ~= spent.id then
		return false
	end
	if stamp and spent.stamp then
		return math.abs(stamp - spent.stamp) <= SAME_RECAP
	end
	return id ~= nil and id == spent.id
end

local function spend(id, stamp)
	if stamp == nil and id ~= nil and id == spent.id then
		stamp = spent.stamp -- the same recap again, its time not readable this once
	end
	spent.id, spent.stamp = id, stamp
end

-- Recap times are clock seconds: one from minutes ago is the recap of an earlier death. The
-- clock may be the server's or this computer's, and the two can be minutes apart.
local function tooOld(stamp)
	if stamp < 1000000000 then
		return false -- not a clock time: nothing to compare it with
	end
	local server = R(GetServerTime and GetServerTime() or nil)
	if type(server) == "number" and math.abs(server - stamp) <= RECAP_FRESH then
		return false
	end
	return math.abs(time() - stamp) > RECAP_FRESH
end

-- Players of the latest death recap, most recent hit first: list, "recap". Without a list the
-- second value says why not: "unavailable" (no such thing in this client), "unreadable" (hidden
-- from addons), "empty" (nothing in it, or not there at all), "stale" (it is an earlier death's).
-- Then the recap's number and the time of its last hit, as far as they are known.
local function readRecap()
	if not (C_DeathRecap and C_DeathRecap.GetRecapEvents) then
		return nil, "unavailable"
	end
	local id = recapID()
	local ok, events = pcall(C_DeathRecap.GetRecapEvents)
	if not ok or ns.IsSecretTable(events) then
		return nil, "unreadable", id
	end
	local first = type(events) == "table" and events[1] or nil
	if type(first) ~= "table" or ns.IsSecretTable(first) then
		return nil, "empty", id
	end
	local stamp = R(first.timestamp)
	if type(stamp) ~= "number" then
		stamp = nil
	end
	if isSpent(id, stamp) or (stamp and tooOld(stamp)) then
		return nil, "stale", id, stamp
	end
	local list, known = {}, {}
	for i = 1, math.min(#events, 20) do
		local event = events[i]
		if i <= 3 and type(event) == "table" and not ns.IsSecretTable(event) then
			ns.Log("recap %d: %s by %s [%s]", i, tostring(R(event.event)), tostring(R(event.sourceName)),
				tostring(R(event.sourceGUID)):sub(1, 14))
		end
		local info = recapSource(event)
		if info and not known[info.key] then
			known[info.key] = true
			list[#list + 1] = info
		end
	end
	return list, "recap", id, stamp
end

local function isFeigning()
	if UnitIsFeignDeath then
		local ok, feigning = pcall(UnitIsFeignDeath, "player")
		if ok and R(feigning) == true then
			return true
		end
	end
	return false
end

local function reallyDead()
	if isFeigning() then
		return false
	end
	local ok, dead = pcall(UnitIsDeadOrGhost, "player")
	if ok and R(dead) == false then
		return false
	end
	return true
end

local function colored(entry)
	return "|cff" .. ns.ClassHex(entry.class) .. entry.name .. "|r"
end

-- Writes a death into the list. list: every player who was in on it; with killerKnown the
-- first one landed the killing blow.
local function record(context, list, how, killerKnown)
	local opt = ns.opt
	local party = {} -- { entry, killer, isNew } of everyone who is on the list now
	for i, info in ipairs(list) do
		local killer = killerKnown and i == 1
		-- A first-name-only entry typed by hand is not this player's own entry: with auto-add on
		-- he gets his own, otherwise the count goes to the typed one.
		local entry, partial = ns.Match(info)
		local isNew = false
		local wanted = (killer and opt.autoKill) or (not killer and opt.autoAssist)
		if (not entry or partial) and wanted then
			entry, isNew = ns.Add(info.name, killer and "kill" or "assist", info)
		elseif entry and not partial then
			ns.Absorb(entry, info)
		end
		if entry then
			if killer then
				entry.kills = entry.kills + 1
				entry.lastKill, entry.lastKillZone = context.at, context.zone
			else
				entry.assists = entry.assists + 1
				entry.lastAssist = context.at
			end
			seenAt[entry.key] = GetTime()
			party[#party + 1] = { entry = entry, killer = killer, isNew = isNew }
		end
	end

	-- A gang: each of them remembers who he was with.
	if #party >= 2 then
		for i, member in ipairs(party) do
			local with = {}
			for j, other in ipairs(party) do
				if j ~= i then
					with[#with + 1] = other.entry.name
				end
			end
			member.entry.gang = { at = context.at, with = with }
		end
	end

	ns.lastDeath = { how = how, count = #list, recorded = #party, at = context.at }
	ns.Log("death: %s, players %d, recorded %d, zone %s", how, #list, #party, tostring(context.zone))
	if #party == 0 then
		return
	end
	if opt.chat then
		local first = party[1]
		if #party >= 2 then
			local names = {}
			for i, member in ipairs(party) do
				names[i] = member.killer and string.format(L.CHAT_GANG_KILLER, colored(member.entry)) or colored(member.entry)
			end
			ns.Print(string.format(L.CHAT_GANG, #party, table.concat(names, ", ")))
		elseif first.killer then
			ns.Print(string.format(first.isNew and L.CHAT_KILLED_NEW or L.CHAT_KILLED, colored(first.entry), ns.Times(first.entry.kills)))
		elseif first.isNew then
			ns.Print(string.format(L.CHAT_ASSIST_NEW, colored(first.entry)))
		end
	end
	ns.Fire("LIST_CHANGED")
	ns.Fire("DEATH_RECORDED", { at = context.at, zone = context.zone, party = party })
end

local function resolveDeath(context, attempt)
	if not reallyDead() then
		ns.lastDeath = { how = "alive again", at = context.at }
		return
	end
	local list, how, id, stamp = readRecap()
	-- what the client really hands over, for the journal: the first deaths in a new client tell
	ns.Log("recap look %d: %s, id %s, time %s (server %s, pc %s)", attempt, how, tostring(id), tostring(stamp),
		tostring(R(GetServerTime and GetServerTime() or nil)), tostring(time()))
	-- not there yet (the old recap still shown, a new one with nothing in it, hidden for now):
	-- look once more
	if not list and how ~= "unavailable" and attempt < #RECAP_DELAYS then
		ns.After(RECAP_DELAYS[attempt + 1] - RECAP_DELAYS[attempt], "death", function()
			resolveDeath(context, attempt + 1)
		end)
		return
	end
	if id or stamp then
		spend(id, stamp) -- read, or given up on: it must not be blamed on the next death
	end
	local killerKnown = true
	if not list then
		if #context.suspects == 1 then
			-- The recap could not say. One enemy player had us targeted just before: him.
			list, how = { context.suspects[1] }, "targeting (recap " .. how .. ")"
		elseif #context.gang >= 2 then
			-- Several were fighting us and nobody can be named as the killer: the gang goes on
			-- the list, each as a member.
			list, how, killerKnown = {}, "gang by targeting (recap " .. how .. ")", false
		else
			ns.lastDeath = { how = "recap " .. how .. ", suspects " .. #context.suspects, at = context.at }
			ns.Log("death: unresolved, recap %s, suspects %d", how, #context.suspects)
			return
		end
	end
	-- Killed by players: whoever else was fighting us in those seconds was in on it, even when
	-- the recap, which keeps only the last few hits, has no line of his.
	if #list > 0 or not killerKnown then
		local known = {}
		for _, info in ipairs(list) do
			known[info.key] = true
		end
		for _, info in ipairs(context.gang) do
			if not known[info.key] then
				known[info.key] = true
				list[#list + 1] = info
			end
		end
	end
	record(context, list, how, killerKnown)
end

ns.Event("PLAYER_DEAD", function()
	if isFeigning() then
		return
	end
	local inInstance, kind = IsInInstance()
	inInstance, kind = R(inInstance), R(kind)
	if inInstance and not ((kind == "pvp" or kind == "arena") and ns.opt.bg) then
		ns.lastDeath = { how = "instance, not recorded", at = time() }
		return
	end
	local context = { at = time(), zone = ns.Zone(), suspects = {}, gang = {} }
	local now = GetTime()
	for _, seen in pairs(targeting) do
		if now - seen.at <= TARGETING_WINDOW then
			context.suspects[#context.suspects + 1] = seen.info
		end
		if seen.fightAt and now - seen.fightAt <= GANG_WINDOW then
			context.gang[#context.gang + 1] = seen.info
		end
	end
	table.sort(context.gang, function(a, b) return a.key < b.key end)
	ns.After(RECAP_DELAYS[1], "death", function()
		resolveDeath(context, 1)
	end)
end)

-- Getting even ------------------------------------------------------------------------------------

ns.Event("PARTY_KILL", function(attackerGUID, targetGUID)
	attackerGUID, targetGUID = R(attackerGUID), R(targetGUID)
	if type(attackerGUID) ~= "string" or type(targetGUID) ~= "string" then
		return
	end
	if attackerGUID ~= ns.myGUID and attackerGUID ~= R(UnitGUID("pet")) then
		return
	end
	local entry = ns.byGuid[targetGUID]
	if not entry then
		local info = byGuidSeen[targetGUID]
		entry = info and ns.Match(info)
	end
	if not entry then
		return
	end
	entry.revenge = entry.revenge + 1
	entry.lastRevenge = time()
	local name = "|cff" .. ns.ClassHex(entry.class) .. entry.name .. "|r"
	local line = string.format(L.CHAT_REVENGE, name, entry.revenge, entry.kills)
	ns.Print(line)
	if UIErrorsFrame and UIErrorsFrame.AddMessage then
		pcall(UIErrorsFrame.AddMessage, UIErrorsFrame, string.format(L.TOAST_REVENGE, entry.name), 0.17, 0.85, 0.39)
	end
	ns.Log("revenge on %s", entry.name)
	ns.Fire("REVENGE", entry)
	ns.Fire("LIST_CHANGED")
end)

-- /gay debug --------------------------------------------------------------------------------------

function ns.Debug()
	local plateCount = 0
	for i = 1, #PLATES do
		if exists(PLATES[i]) then
			plateCount = plateCount + 1
		end
	end
	ns.Print(string.format("v%s, list %d, nameplates %d, enemies seen %d, nameplates on: %s, range %s", ns.VERSION, ns.Count(),
		plateCount, seenCount, tostring(ns.NameplatesOn()), tostring(ns.PlateRange())))
	for _, line in ipairs(Trace.Lines()) do
		ns.Print(line)
	end
	local death = ns.lastDeath
	if death then
		ns.Print("last death: " .. tostring(death.how) .. (death.count and (", players " .. death.count) or ""))
	end
	if ns.lastError then
		ns.Print("last error: " .. ns.lastError)
	end
	if ns.fontError then
		ns.Print("fonts: one file for every alphabet (" .. ns.fontError .. ")")
	end
	local clanLine = ns.Clan.Line()
	if clanLine then
		ns.Print(clanLine)
	end
	if ns.missingEvents then
		ns.Print("events the client does not know: " .. table.concat(ns.missingEvents, ", "))
	end
end
