-- Gay List: the players who killed you, remembered until you get even.
-- Core: saved data, names, the list itself, events, slash commands.

local ADDON, ns = ...
local L = ns.L

GayList = ns -- global handle: key bindings, the addon compartment button, /dump GayList.db

ns.VERSION = "1.0.16" -- the same as in GayList.toc
ns.MEDIA = "Interface\\AddOns\\" .. ADDON .. "\\Media\\"

-- The one rainbow of the addon (the build script paints the textures with the same six).
ns.RAINBOW = {
	{ 0.941, 0.188, 0.227 }, -- red
	{ 1.000, 0.541, 0.122 }, -- orange
	{ 1.000, 0.886, 0.200 }, -- yellow
	{ 0.169, 0.851, 0.392 }, -- green
	{ 0.184, 0.545, 1.000 }, -- blue
	{ 0.659, 0.333, 0.969 }, -- violet
}

-- Secret values ---------------------------------------------------------------------------
-- The Forever client can hand addon code opaque "secret" values that may be shown but not
-- compared, joined or used as a table key. Everything read from the game goes through R().

local issecretvalue = issecretvalue
local issecrettable = issecrettable

local function R(value)
	if issecretvalue and issecretvalue(value) then
		return nil
	end
	return value
end
ns.R = R

function ns.IsSecretTable(value)
	return issecrettable ~= nil and issecrettable(value) == true
end

-- Messages between the modules ------------------------------------------------------------

local listeners = {}

function ns.On(message, fn)
	listeners[message] = listeners[message] or {}
	table.insert(listeners[message], fn)
end

function ns.Fire(message, ...)
	local list = listeners[message]
	if list then
		for i = 1, #list do
			list[i](...)
		end
	end
end

-- Chat and the debug journal --------------------------------------------------------------

local function hex(c)
	return string.format("%02x%02x%02x", c[1] * 255 + 0.5, c[2] * 255 + 0.5, c[3] * 255 + 0.5)
end
ns.Hex = hex

local PREFIX
do
	local letters, out = { "G", "a", "y", " ", "L", "i", "s", "t" }, {}
	local n = 0
	for _, ch in ipairs(letters) do
		if ch == " " then
			out[#out + 1] = " "
		else
			n = n + 1
			out[#out + 1] = "|cff" .. hex(ns.RAINBOW[(n - 1) % #ns.RAINBOW + 1]) .. ch .. "|r"
		end
	end
	PREFIX = table.concat(out) .. "|cff9aa0aa:|r "
end

function ns.Print(text)
	DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. text)
end

-- Kept in the saved variables (last 200 lines) so a problem can be read from disk after /reload.
function ns.Log(fmt, ...)
	local db = ns.db
	if not db then
		return
	end
	local ok, line = pcall(string.format, fmt, ...)
	if not ok then
		line = fmt
	end
	local log = db.log
	log[#log + 1] = date("%d.%m %H:%M:%S") .. " " .. line
	if #log > 200 then
		table.remove(log, 1)
	end
end

-- A handler that fails is journaled and announced once, instead of breaking its event.
function ns.Guard(label, fn)
	return function(...)
		local ok, err = pcall(fn, ...)
		if not ok then
			ns.lastError = label .. ": " .. tostring(err)
			ns.Log("ERROR %s", ns.lastError)
			if not ns.errorShown then
				ns.errorShown = true
				ns.Print(L.ERROR_ONCE)
			end
		end
	end
end

-- Game events -----------------------------------------------------------------------------

local eventFrame = CreateFrame("Frame")
local handlers = {}

function ns.Event(event, fn)
	if not handlers[event] then
		handlers[event] = {}
		local ok = pcall(eventFrame.RegisterEvent, eventFrame, event)
		if not ok then
			ns.missingEvents = ns.missingEvents or {}
			ns.missingEvents[#ns.missingEvents + 1] = event
		end
	end
	table.insert(handlers[event], ns.Guard(event, fn))
end

eventFrame:SetScript("OnEvent", function(_, event, ...)
	local list = handlers[event]
	if list then
		for i = 1, #list do
			list[i](...)
		end
	end
end)

function ns.After(seconds, label, fn)
	C_Timer.After(seconds, ns.Guard(label, fn))
end

-- Something of ours the game refused to run: into the journal, so it is known from the file.
for _, event in ipairs({ "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN" }) do
	ns.Event(event, function(addon, what)
		if R(addon) == ADDON then
			ns.Log("ERROR %s: %s", event, tostring(R(what)))
			ns.Fire("REFUSED")
		end
	end)
end

-- Names -----------------------------------------------------------------------------------
-- Forever characters are "First Surname". UnitName(unit) returns the two parts separately,
-- chat and the death recap may join them with a space or a hyphen. One shape everywhere:
-- parts joined by the game's separator for display, lower case with single spaces as the key.

local SEP = " "
do
	local consts = Constants and Constants.CharacterNameSeparatorConsts
	local sep = consts and consts.CHARACTERNAME_SURNAME_SEPARATOR
	if type(sep) == "string" and (sep == " " or sep == "-") then
		SEP = sep
	end
end
ns.SEP = SEP

-- Lower case for ASCII, Cyrillic and Latin-1 letters, byte by byte: the game's string.lower
-- only knows ASCII, and names here are Cyrillic.
function ns.Lower(s)
	local out, i, n = {}, 1, #s
	while i <= n do
		local b = s:byte(i)
		if b >= 65 and b <= 90 then
			out[#out + 1] = string.char(b + 32)
			i = i + 1
		elseif b == 208 and i < n then
			local c = s:byte(i + 1)
			if c >= 144 and c <= 159 then
				out[#out + 1] = string.char(208, c + 32) -- А..П
			elseif c >= 160 and c <= 175 then
				out[#out + 1] = string.char(209, c - 32) -- Р..Я
			elseif c >= 128 and c <= 143 then
				out[#out + 1] = string.char(209, c + 16) -- Ё and the other U+0400..U+040F
			else
				out[#out + 1] = s:sub(i, i + 1)
			end
			i = i + 2
		elseif b == 195 and i < n then
			local c = s:byte(i + 1)
			if c >= 128 and c <= 158 and c ~= 151 then
				out[#out + 1] = string.char(195, c + 32) -- À..Þ
			else
				out[#out + 1] = s:sub(i, i + 1)
			end
			i = i + 2
		else
			local len = (b >= 240 and 4) or (b >= 224 and 3) or (b >= 192 and 2) or 1
			out[#out + 1] = s:sub(i, i + len - 1)
			i = i + len
		end
	end
	return table.concat(out)
end

-- First letter to upper case; expects the rest already lower.
local function upperFirst(s)
	local b, c = s:byte(1, 2)
	if not b then
		return s
	end
	if b >= 97 and b <= 122 then
		return string.char(b - 32) .. s:sub(2)
	end
	if c then
		if b == 208 and c >= 176 and c <= 191 then
			return string.char(208, c - 32) .. s:sub(3) -- а..п
		elseif b == 209 and c >= 128 and c <= 143 then
			return string.char(208, c + 32) .. s:sub(3) -- р..я
		elseif b == 209 and c >= 144 and c <= 159 then
			return string.char(208, c - 16) .. s:sub(3) -- ё and friends
		elseif b == 195 and c >= 160 and c <= 190 and c ~= 183 then
			return string.char(195, c - 32) .. s:sub(3) -- à..þ
		end
	end
	return s
end
ns.UpperFirst = upperFirst

-- Spaces off both ends. The bytes are spelled out: what %s, %c, %d and %a of a pattern match
-- follows the language of the system, and in some of them a byte of a Cyrillic letter counts
-- as a space or a control character. Text is read the same way on every computer.
function ns.Trim(s)
	return (s:gsub("^[ \t\r\n]+", ""):gsub("[ \t\r\n]+$", ""))
end

-- What no character name has in it: a control character, a digit, the bar the game's escape
-- codes start with. Text typed by a person or sent by another player that has one is not a name.
ns.CONTROL = "%z\1-\31\127" -- inside a set: the control characters of ASCII
ns.NOT_NAME = "[" .. ns.CONTROL .. "|0-9]"

-- A display name from anything a person typed or the game returned. fromGame keeps the
-- game's own capitals; typed text becomes "Xxxx Yyyy". nil when nothing usable is left.
function ns.CleanName(raw, fromGame)
	if type(raw) ~= "string" then
		return nil
	end
	local s = raw:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	s = s:gsub("[ \t%-]+", " "):gsub("^ ", ""):gsub(" $", "")
	if s == "" or #s > 64 or (not fromGame and s:find(ns.NOT_NAME)) then
		return nil
	end
	local parts = {}
	for part in s:gmatch("[^ ]+") do
		parts[#parts + 1] = fromGame and part or upperFirst(ns.Lower(part))
	end
	return table.concat(parts, SEP)
end

function ns.Key(name)
	return (ns.Lower(name):gsub("[ %-]+", " "))
end

-- The list --------------------------------------------------------------------------------
-- entry = { name, key, guid, class, classLoc, race, raceFile, level, guild,
--           source = "kill"|"assist"|"manual"|"friend", added, kills, assists, revenge,
--           lastKill, lastKillZone, lastAssist, lastSeen, lastSeenZone, lastRevenge, note,
--           gang = { at, with = { names of the others in the last gang kill } },
--           from, fromKills, fromNote, fromAt: an enemy of a friend, from the friend's list,
--           avenged, avengedBy, avengedAt: paid back by the clan }
-- source "clan": he is here because somebody of the clan has him (Clan.lua knows who).

local DEFAULTS = {
	alert = true, -- the banner
	flash = true, -- rainbow glow on the screen edges with it
	sound = true,
	soundName = "whygay",
	scale = 1.15, -- banner size
	duration = 5, -- seconds on screen
	cooldown = 60, -- seconds out of sight before the same player alerts again
	alertX = 0, -- banner centre, from the centre of the screen
	alertY = 200,
	marker = true, -- flag above the nameplate
	plates = true, -- enemy nameplates are switched on at login when they are off
	range = true, -- nameplates are asked to show as far as the game allows
	chat = true,
	autoKill = true, -- add whoever lands the killing blow
	autoAssist = true, -- add the whole gang: everyone who hit you or had you targeted in combat
	death = true, -- the window after a death: who it was, and a note for them
	share = true, -- ask when another player offers a list, wants ours or calls us into a clan
	shareNotes = true, -- our notes travel with the list
	-- how loud each kind of enemy is: "full" (banner and sound), "quiet" (banner), "chat", "none"
	whoMine = "full",
	whoClan = "full",
	whoFriend = "full",
	soundClan = "same", -- the sound for an enemy of the clan: a name, or the same as for our own
	soundFriend = "same",
	clanToast = true, -- the notice with a sound when the clan pays back for us
	clanChat = true, -- a line in the chat about every payback of the clan
	clanNew = true, -- a line in the chat when the clan's list grows
	clanOnline = false, -- a line in the chat when one of the clan comes into the game
	menus = true, -- our lines in the game's own menu of a player
	bg = false, -- also record deaths in battlegrounds
	sort = "recent",
}
ns.DEFAULTS = DEFAULTS

ns.byGuid = {}

local function indexEntry(entry)
	if entry.guid then
		ns.byGuid[entry.guid] = entry
	end
end

function ns.InitDB()
	if type(GayListDB) ~= "table" then
		GayListDB = {}
	end
	local db = GayListDB
	local version = type(db.v) == "number" and db.v or 1
	db.players = type(db.players) == "table" and db.players or {}
	db.opt = type(db.opt) == "table" and db.opt or {}
	db.log = type(db.log) == "table" and db.log or {}
	db.trace = type(db.trace) == "table" and db.trace or {} -- the black box of Trace.lua
	db.intro = type(db.intro) == "number" and db.intro or nil -- the first-run screen already shown
	db.clan = type(db.clan) == "table" and db.clan or nil -- the clan of this account (Clan.lua checks it)
	db.minimap = type(db.minimap) == "table" and db.minimap or {} -- the minimap button (LibDBIcon's format)
	db.lang = ns.LOCALES[db.lang] and db.lang or nil -- nil: the language of the game client
	if version < 2 and db.opt.soundName == "fanfare" then
		db.opt.soundName = nil -- the default of the first version: the new default takes over
	end
	db.v = 2
	for k, v in pairs(DEFAULTS) do
		if type(db.opt[k]) ~= type(v) then
			db.opt[k] = v
		end
	end
	ns.db = db
	ns.opt = db.opt
	ns.SetLanguage(db.lang)
	ns.NameBindings()
	ns.byGuid = {}
	for key, entry in pairs(db.players) do
		if type(entry) ~= "table" or type(entry.name) ~= "string" then
			db.players[key] = nil
		else
			entry.key = key
			entry.kills = entry.kills or 0
			entry.assists = entry.assists or 0
			entry.revenge = entry.revenge or 0
			if type(entry.gang) ~= "table" or type(entry.gang.with) ~= "table" then
				entry.gang = nil
			end
			if type(entry.from) ~= "string" then
				entry.from, entry.fromKills, entry.fromNote, entry.fromAt = nil, nil, nil, nil
			end
			indexEntry(entry)
		end
	end
end

function ns.Count()
	local n = 0
	for _ in pairs(ns.db.players) do
		n = n + 1
	end
	return n
end

-- Our own entry, not one that is on the list only because a friend's list or the clan has it.
-- Such a player becomes ours as well once he has earned a place of his own: he killed us or was
-- in on it, we wrote a note about him or added him by hand ourselves. Killing him does not make
-- him ours: paying back for the others is what a clan is for.
-- Only our own entries are sent to friends and to the clan, and they stay when a friend's list
-- is taken off or the clan is left.
function ns.IsOwn(entry)
	local borrowed = entry.source == "clan" or (entry.source == "friend" and entry.from ~= nil)
	return not borrowed or entry.kills > 0 or entry.assists > 0 or (entry.note or "") ~= ""
end

-- How an entry of our own got here, when the word it carries is no longer true (he came from a
-- friend or the clan and has earned his own place since).
function ns.OwnSource(entry)
	return (entry.kills > 0 and "kill") or (entry.assists > 0 and "assist") or "manual"
end

-- A newer version of the addon -----------------------------------------------------------------
-- An addon cannot fetch anything: the game gives it no network and no files. What it can do is
-- hear which version the others run (clanmates tell theirs) and say that a newer one is out.
-- The player then updates outside the game. The newest version heard is kept in the saved file
-- until this copy has caught up.

-- "1.0.14" as a number that compares; nil for anything else.
local function versionNumber(version)
	if type(version) ~= "string" or #version > 11 then
		return nil
	end
	local a, b, c = version:match("^([0-9]+)%.([0-9]+)%.([0-9]+)$")
	if not a or #a > 3 or #b > 3 or #c > 3 then
		return nil
	end
	return tonumber(a) * 1000000 + tonumber(b) * 1000 + tonumber(c)
end

-- The newest version heard of that is newer than this one, or nil.
function ns.NewerVersion()
	local known = ns.db and ns.db.newer
	local theirs = versionNumber(known)
	return theirs and theirs > versionNumber(ns.VERSION) and known or nil
end

local saidNewer = false

local function sayNewer()
	local newer = ns.NewerVersion()
	if newer and not saidNewer then
		saidNewer = true -- once a session
		ns.Print(string.format(L.UPDATE_OUT, newer, ns.VERSION))
	end
end

-- Somebody runs this version.
function ns.HeardVersion(version)
	local theirs = versionNumber(version)
	if not theirs or theirs <= versionNumber(ns.VERSION) then
		return
	end
	if theirs > (versionNumber(ns.db.newer) or 0) then
		ns.db.newer = version
		ns.Log("version %s is out, this is %s", version, ns.VERSION)
		ns.Fire("VERSION_NEWER")
	end
	sayNewer()
end

-- The friend whose list this player came with, as long as that is still worth saying: nil once
-- that friend is a clanmate who has him. The clan then says whose enemy he is, and newer, so
-- the friend's name, kills and note are not shown beside the clan's.
function ns.FriendOf(entry)
	return entry.from and not ns.Clan.Covers(entry) and entry.from or nil
end

-- A note somebody else wrote of him, as a line. The writer's name goes before the words, unless
-- it stands right beside the note anyway (the chip after the name, the line above): then the
-- note alone, and the name is not said twice.
function ns.NoteBy(writer, note, named)
	return named and note or string.format(L.ROW_FRIEND_NOTE, writer, note)
end

-- Whose enemy he is, for the choice of how loud to be about him: "mine", "clan" or "friend".
function ns.Whose(entry)
	if ns.IsOwn(entry) then
		return "mine"
	elseif ns.Clan and ns.Clan.Holds(entry) then
		return "clan"
	elseif entry.from then
		return "friend"
	end
	return "mine"
end

local LEVELS = { mine = "whoMine", clan = "whoClan", friend = "whoFriend" }
local LEVEL_OK = { full = true, quiet = true, chat = true, none = true }

-- How loud to be about him: "full", "quiet", "chat" or "none", and whose enemy he is.
function ns.Loudness(entry)
	local whose = ns.Whose(entry)
	local level = ns.opt[LEVELS[whose]]
	return LEVEL_OK[level] and level or "full", whose
end

-- The entry of a player read from the game (info = { name, key, guid, ... }).
-- Second value true when a first-name-only entry typed by hand matched: such an entry
-- stands for everybody with that first name and is never rewritten.
function ns.Match(info)
	local players = ns.db.players
	local entry = info.guid and ns.byGuid[info.guid]
	if entry then
		return entry, false
	end
	entry = players[info.key]
	if entry then
		return entry, false
	end
	local first = info.key:match("^([^ ]+) ")
	entry = first and players[first]
	if entry and not entry.guid then
		return entry, true
	end
	return nil
end

-- Copies what the game told us about a player into its entry (name, GUID, class...).
function ns.Absorb(entry, info)
	local players = ns.db.players
	if info.name and info.key and info.key ~= entry.key then
		local taken = players[info.key]
		if not taken or taken == entry then
			players[entry.key] = nil
			entry.key = info.key
			players[info.key] = entry
		end
	end
	if info.name and info.key == entry.key then
		entry.name = info.name
	end
	if info.guid and entry.guid ~= info.guid then
		if entry.guid and ns.byGuid[entry.guid] == entry then
			ns.byGuid[entry.guid] = nil
		end
		entry.guid = info.guid
		ns.byGuid[info.guid] = entry
	end
	entry.class = info.class or entry.class
	entry.classLoc = info.classLoc or entry.classLoc
	entry.race = info.race or entry.race
	entry.raceFile = info.raceFile or entry.raceFile
	entry.level = info.level or entry.level
	if info.guildKnown then
		entry.guild = info.guild
	end
end

-- Adds a player, or returns the entry it already has. Returns entry, isNew.
function ns.Add(name, source, info)
	local key = ns.Key(name)
	local players = ns.db.players
	local entry = (info and info.guid and ns.byGuid[info.guid]) or players[key]
	local isNew = false
	if not entry then
		entry = { name = name, key = key, source = source, added = time(), kills = 0, assists = 0, revenge = 0 }
		players[key] = entry
		isNew = true
	end
	if info then
		ns.Absorb(entry, info)
	end
	return entry, isNew
end

function ns.Remove(entry)
	local players = ns.db.players
	if players[entry.key] == entry then
		players[entry.key] = nil
	end
	if entry.guid and ns.byGuid[entry.guid] == entry then
		ns.byGuid[entry.guid] = nil
	end
	ns.Fire("REMOVED", entry)
	ns.Fire("LIST_CHANGED")
end

-- Adding by hand: a typed name, or the current target when name is nil.
-- Returns entry, isNew, or nil and a reason for the chat.
function ns.AddManual(name)
	local info
	if not name or name == "" then
		info = ns.ReadUnit and ns.ReadUnit("target")
		if not info then
			return nil, L.ADD_NO_TARGET
		end
		name = info.name
	else
		name = ns.CleanName(name)
		if not name then
			return nil, L.ADD_BAD_NAME
		end
		if ns.Key(name) == ns.myKey then
			return nil, L.ADD_SELF
		end
	end
	local entry, isNew = ns.Add(name, "manual", info)
	if not isNew and not ns.IsOwn(entry) then
		entry.source, isNew = "manual", true -- he was here for a friend or the clan only: now he is ours as well
	end
	if info and ns.MarkSeen then
		ns.MarkSeen(entry.key) -- the target is standing right here: no alert for the player just added
	end
	ns.Fire("LIST_CHANGED")
	return entry, isNew
end

-- Text helpers ----------------------------------------------------------------------------

-- A note as it is kept: one line, no spaces around. nil when nothing is left of it.
function ns.NoteText(raw)
	local text = ns.Trim((raw:gsub("[\r\n]+", " ")))
	return text ~= "" and text or nil
end

function ns.Zone()
	local zone = R(GetRealZoneText and GetRealZoneText() or nil)
	if type(zone) ~= "string" or zone == "" then
		zone = R(GetZoneText and GetZoneText() or nil)
	end
	return type(zone) == "string" and zone ~= "" and zone or nil
end

function ns.ClassColor(class)
	local c = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
	if c then
		return c.r, c.g, c.b
	end
	return 0.95, 0.953, 0.961
end

function ns.ClassHex(class)
	local r, g, b = ns.ClassColor(class)
	return hex({ r, g, b })
end

-- Russian plural: Plural(3, "раз", "раза", "раз").
function ns.Plural(n, one, few, many)
	if not ns.RU then
		return n == 1 and one or many
	end
	local m10, m100 = n % 10, n % 100
	if m10 == 1 and m100 ~= 11 then
		return one
	elseif m10 >= 2 and m10 <= 4 and (m100 < 12 or m100 > 14) then
		return few
	end
	return many
end

function ns.Times(n)
	return n .. " " .. ns.Plural(n, L.TIME_1, L.TIME_2, L.TIME_5)
end

-- "5 имён": the size of a list.
function ns.Names(n)
	return n .. " " .. ns.Plural(n, L.NAME_1, L.NAME_2, L.NAME_5)
end

-- Class and race in the addon's language: the client's own word, or ours by the game's token
-- when the addon speaks another language than the client.
function ns.ClassName(entry)
	local words = ns.words
	return (words and entry.class and words.class[entry.class]) or entry.classLoc
end

function ns.RaceName(entry)
	local words = ns.words
	return (words and entry.raceFile and words.race[entry.raceFile]) or entry.race
end

-- "5 мин назад", "вчера", "12.11".
function ns.Ago(stamp)
	if not stamp then
		return nil
	end
	local d = time() - stamp
	if d < 60 then
		return L.AGO_NOW
	elseif d < 3600 then
		return string.format(L.AGO_MIN, math.floor(d / 60))
	elseif d < 86400 then
		return string.format(L.AGO_HOUR, math.floor(d / 3600))
	elseif d < 172800 then
		return L.AGO_YESTERDAY
	elseif d < 86400 * 30 then
		return string.format(L.AGO_DAY, math.floor(d / 86400))
	end
	return date("%d.%m.%Y", stamp)
end

-- "60 ур., Орк, Воин" from whatever is known.
function ns.Describe(entry, withGuild)
	local parts = {}
	if entry.level then
		parts[#parts + 1] = string.format(L.LEVEL_FMT, entry.level)
	end
	local race, class = ns.RaceName(entry), ns.ClassName(entry)
	if race then
		parts[#parts + 1] = race
	end
	if class then
		parts[#parts + 1] = class
	end
	if withGuild and entry.guild then
		parts[#parts + 1] = "<" .. entry.guild .. ">"
	end
	return table.concat(parts, ", ")
end

-- Enemy nameplates: the addon's eyes -------------------------------------------------------------
-- The game hands an addon a player only through a unit token, and for a stranger nearby the one
-- token there is comes with his nameplate. So the two settings that show enemy nameplates must
-- be on, and the distance at which the game draws a nameplate is the distance the addon sees at.

local RANGE_CVAR = "nameplateMaxDistance"
local RANGE_WANTED = 60 -- yards: what the modern game draws at. A client that allows less keeps its own most.
local EYES_EVERY = 10 -- seconds between the looks at the settings

local function cvar(name)
	if not (C_CVar and C_CVar.GetCVar) then
		return nil
	end
	local ok, value = pcall(C_CVar.GetCVar, name)
	value = ok and R(value) or nil
	if type(value) == "number" then
		value = tostring(value)
	end
	return type(value) == "string" and value or nil
end

local function cvarBool(name)
	if not (C_CVar and C_CVar.GetCVarBool) then
		return nil
	end
	local ok, value = pcall(C_CVar.GetCVarBool, name)
	if ok then
		return R(value)
	end
	return nil
end

local function setCVar(name, value)
	if C_CVar and C_CVar.SetCVar then
		pcall(C_CVar.SetCVar, name, value)
	end
end

-- true when both "enemy nameplates" and "always show nameplates" are on; nil when unknown.
function ns.NameplatesOn()
	local enemies, always = cvarBool("nameplateShowEnemies"), cvarBool("nameplateShowAll")
	if enemies == nil and always == nil then
		return nil
	end
	return enemies ~= false and always ~= false
end

function ns.EnableNameplates()
	if InCombatLockdown() then
		ns.Print(L.PLATES_COMBAT)
		return false
	end
	for _, name in ipairs({ "nameplateShowEnemies", "nameplateShowAll" }) do
		setCVar(name, "1")
	end
	local on = ns.NameplatesOn() ~= false
	ns.Print(on and L.PLATES_DONE or L.PLATES_FAILED)
	ns.Fire("PLATES_CHANGED")
	return on
end

-- How far the game draws a nameplate, in yards; nil when it will not say.
function ns.PlateRange()
	local value = cvar(RANGE_CVAR)
	return value and tonumber(value) or nil
end

-- True while the long range is asked for and the game holds a bigger number than before the
-- addon asked. The number itself is not shown anywhere: the game takes 60 and still draws a
-- nameplate of a player who is not the target no farther than 40 to 45 yards (measured with
-- the black box over five sessions, 2026-12-14).
function ns.LongRange()
	local now = ns.PlateRange()
	return ns.opt.range == true and ns.db.rangeWas ~= nil and now ~= nil and now > ns.db.rangeWas
end

-- Asks the game for the long range, the plain way any setting is changed. What comes back is
-- the client's own limit: a value it cut or refused is not asked for again this session.
local rangeLimit

local function raiseRange()
	local now = ns.PlateRange()
	if not now or now >= RANGE_WANTED or (rangeLimit and now >= rangeLimit) then
		return
	end
	setCVar(RANGE_CVAR, tostring(RANGE_WANTED))
	local got = ns.PlateRange() or now
	if got < now then
		setCVar(RANGE_CVAR, tostring(now)) -- never shorter than it was
		got = ns.PlateRange() or now
	end
	rangeLimit = got
	ns.Log("range: asked %d, was %s, now %s", RANGE_WANTED, tostring(now), tostring(got))
	if got > now then
		ns.db.rangeWas = ns.db.rangeWas or now
		if not ns.db.rangeSaid then
			ns.db.rangeSaid = true -- said once for good: another addon may put the old value back at every login
			ns.Print(string.format(L.RANGE_RAISED, now))
		end
		ns.Fire("PLATES_CHANGED")
	end
end

-- The two switches of the settings window. false: not now, the game bars these settings in a fight.
function ns.SetKeepPlates(on)
	if on and ns.NameplatesOn() == false and not ns.EnableNameplates() then
		return false
	end
	ns.opt.plates = on
	return true
end

function ns.SetLongRange(on)
	if InCombatLockdown() then
		ns.Print(L.PLATES_COMBAT)
		return false
	end
	ns.opt.range = on
	if on then
		raiseRange()
	elseif ns.db.rangeWas then
		-- back to what it was before the addon touched it
		local now = ns.PlateRange()
		if now and now > ns.db.rangeWas then
			setCVar(RANGE_CVAR, tostring(ns.db.rangeWas))
		end
		ns.db.rangeWas, rangeLimit = nil, nil
		ns.Fire("PLATES_CHANGED")
	end
	return true
end

-- What the options promise is put in place: at login, and again every few seconds (another
-- addon may write its own range at login, a fight may have been in the way). Nameplates that
-- are off are switched on at login only: later the player may have hidden them with his key on
-- purpose, and then one line in the chat says what that costs.
local eyesAtLogin, platesWereOn, eyesLogged = true, nil, nil

-- The settings the eyes depend on, as the game has them at this moment.
function ns.EyesLine()
	local default
	if C_CVar and C_CVar.GetCVarDefault then
		local ok, value = pcall(C_CVar.GetCVarDefault, RANGE_CVAR)
		default = ok and R(value) or nil
	end
	return string.format("enemy nameplates %s, always %s, range %s (default %s), enemy names %s", tostring(cvar("nameplateShowEnemies")),
		tostring(cvar("nameplateShowAll")), tostring(cvar(RANGE_CVAR)), tostring(default), tostring(cvar("UnitNameEnemyPlayerName")))
end

-- In the journal at login and whenever one of them is changed, by whomever.
local function logEyes()
	local line = ns.EyesLine()
	if line ~= eyesLogged then
		eyesLogged = line
		ns.Log("eyes: %s", line)
	end
end

local function checkEyes()
	if InCombatLockdown() then
		return
	end
	logEyes()
	if eyesAtLogin then
		eyesAtLogin = false
		if ns.opt.plates and ns.NameplatesOn() == false then
			ns.EnableNameplates()
		end
	end
	local on = ns.NameplatesOn() ~= false
	if platesWereOn ~= nil and on ~= platesWereOn then
		if not on then
			ns.Print(L.PLATES_HINT)
		end
		ns.Fire("PLATES_CHANGED")
	end
	platesWereOn = on
	if ns.opt.range then
		raiseRange()
	end
	logEyes()
end

ns.On("LOGIN", function()
	ns.After(1, "eyes", checkEyes) -- before the start screen and the welcome line: both say how things stand
	C_Timer.NewTicker(EYES_EVERY, ns.Guard("eyes", checkEyes))
end)

-- Start -----------------------------------------------------------------------------------

ns.Event("ADDON_LOADED", function(name)
	if name ~= ADDON then
		return
	end
	ns.InitDB()
	ns.Fire("READY")
end)

ns.Event("PLAYER_LOGIN", function()
	local guid = R(UnitGUID("player"))
	ns.myGUID = type(guid) == "string" and guid or nil
	local first, surname = UnitName("player")
	first, surname = R(first), R(surname)
	if type(first) == "string" and first ~= "" then
		if type(surname) == "string" and surname ~= "" then
			first = first .. " " .. surname
		end
		local name = ns.CleanName(first, true)
		ns.myName = name
		ns.myKey = name and ns.Key(name) or nil
	end
	ns.Fire("LOGIN")
	if not ns.NewerVersion() then
		ns.db.newer = nil -- this copy has caught up, or the saved value was no version
	end
	ns.After(4, "welcome", function()
		ns.Print(string.format(L.WELCOME, ns.Count()))
		if ns.NameplatesOn() == false then
			ns.Print(L.PLATES_HINT)
		end
		sayNewer()
	end)
end)

-- Slash commands --------------------------------------------------------------------------

SLASH_GAYLIST1 = "/gay"
SLASH_GAYLIST2 = "/gaylist"

SlashCmdList["GAYLIST"] = ns.Guard("slash", function(message)
	message = type(message) == "string" and message or ""
	local command, rest = message:match("^[ \t]*([^ \t]*)[ \t]*(.-)[ \t]*$")
	command = ns.Lower(command or "")
	if command == "" then
		ns.Toggle()
	elseif command == "add" or command == "добавить" then
		local entry, result = ns.AddManual(rest)
		if entry then
			ns.Print(string.format(result and L.ADDED or L.ALREADY, entry.name))
		else
			ns.Print(result)
		end
	elseif command == "del" or command == "remove" or command == "удалить" then
		local entry = ns.db.players[ns.Key(rest)]
		if entry then
			ns.Remove(entry)
			ns.Print(string.format(L.REMOVED, entry.name))
		else
			ns.Print(L.NOT_FOUND)
		end
	elseif command == "test" or command == "тест" then
		ns.Alert.Test()
	elseif command == "move" then
		ns.Alert.Unlock()
	elseif command == "nameplates" or command == "plates" then
		ns.EnableNameplates()
	elseif command == "share" or command == "friends" or command == "друзья" then
		ns.Open("share")
	elseif command == "clan" or command == "клан" then
		ns.Open("clan")
	elseif command == "intro" or command == "help" or command == "помощь" then
		ns.Intro()
	elseif command == "debug" then
		ns.Debug()
	elseif command == "shots" then
		ns.Shots()
	else
		ns.Print(L.HELP)
	end
end)

-- Key bindings (Bindings.xml). Named now for the game's key binding screen, and again once the
-- saved data has said which language the addon speaks.
BINDING_HEADER_GAYLIST = "Gay List"

function ns.NameBindings()
	BINDING_NAME_GAYLIST_TOGGLE = L.BIND_TOGGLE
	BINDING_NAME_GAYLIST_ADDTARGET = L.BIND_ADD_TARGET
end
ns.NameBindings()

function GayList_Toggle()
	ns.Toggle()
end

function GayList_AddTarget()
	local entry, result = ns.AddManual(nil)
	if entry then
		ns.Print(string.format(result and L.ADDED or L.ALREADY, entry.name))
	else
		ns.Print(result)
	end
end
