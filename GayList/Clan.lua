-- Gay List: the clan. A group of players made inside the addon, nothing to do with the guilds of
-- the game. Everybody's own entries go to everybody, and a payback by one is told to all.
--
-- The addons talk by hidden whispers (Net.lua) and nobody else carries anything: a member hears
-- from the others while they are in the game together, and any of them passes on what he holds
-- of those who are not.
--   * the roster: one record per member with the time of its last change, the later one wins.
--     A member is a character. A player with several characters has a record for each, and
--     every later one says "of" the first: the clan shows and treats them as one player;
--   * the lists: each member's own entries, with a number that grows with every change, so
--     only what is new travels.
-- Messages are "C" and a letter, fields joined with ":", built of letters, digits and "-_!."
-- only. Every text travels in base 64, and every field of somebody else's data is checked and
-- cut to size before it is kept.
--   CI:clan:id:name:count      come into our clan (its name in base 64, how many we are)
--   CY:clan:id                 yes
--   CN:clan:id:why             no (n: no, b: in another clan, m: a member already, o: not asking)
--   CH:clan:answer:roster:lists   I am here (answer 1: say so too), with the checksums of the
--                              roster and of the lists I hold
--   CD:clan:tag-rev.tag-rev    lists I hold: a member's tag and the number of his newest change
--   CW:clan:tag:from           send me that member's list, what changed after number from
--   CE:clan:tag                nothing newer here
--   CB:clan:id:n:total:piece   a piece of a long text, a list or the roster, as a code
--   CK:clan:name:guid          I have just killed this player
--   CG:clan                    I am leaving the game
--   CO:clan:at                 you are not one of us (since at)
--   CX:clan                    I am not in this clan
--   CJ:clan:id:key             let me into your clan (clan 000000: whichever you are in; key: the
--                              key of the clan's code, 0 without one)
--   CQ:clan:id:state:count:name   your wish is here (state w: I am deciding, a: you are in and the
--                              roster follows), with how many we are and the clan's name
--   CR:clan:id:why             no (n: no, o: not asking, f: the clan is full, x: I am in no such clan)
--   CP:clan:at:key             the key of the clan's code, and when it was made

local ADDON, ns = ...
local L, R, Kit, Net, Share = ns.L, ns.R, ns.Kit, ns.Net, ns.Share
local plain = Net.Plain

local Clan = {}
ns.Clan = Clan

local NAME_MAX = 32 -- bytes of a clan's name
local MEMBERS_MAX = 40 -- members a clan takes
local ROSTER_MAX = 120 -- records of a roster that are read, those who left included
local ENTRIES_MAX = 500 -- entries of one member's list
local GONE_MAX = 200 -- removed entries a list remembers
local PIECE = 200 -- characters of a code in one message
local PIECES_MAX = 2000 -- pieces of one long text
local FEED_MAX = 30
local REV_MAX = 1e9
local ONLINE_FOR = 720 -- seconds a member counts as in the game after his last word
local BEAT = 300 -- seconds between two "I am here" to those in the game
local HELLO_AFTER = 6 -- seconds after login before the first one
local WANT_WAIT = 60 -- seconds a list we asked for may take to start coming
local STALL = 120 -- seconds without a piece before a long text is given up
local INVITE_FOR = 900 -- seconds a call into the clan stays good
local ANSWER_WAIT = 180 -- seconds we wait for the answer before saying so
local KNOCK_WAIT = 30 -- seconds before a wish to join says that nobody of the clan has answered
local JOIN_WAIT = 150 -- seconds the roster may take after our yes
local REFUSED_FOR = 60 -- seconds a player who was told "no" is not asked about again
local PUBLISH_AFTER = 0.5 -- seconds after a change of the list before the clan hears of it
local PUSH_PIECES = 3 -- a change of our list that fits in so many messages goes out as it is
local ANY = "000000" -- in place of a clan's id: whichever clan you are in
local DOORS_MAX = 5 -- members a code of the clan names
local WISH_FOR = 7 * 86400 -- seconds a wish to join is asked about

local HEX = "[0-9a-fA-F]"
local HEX8 = HEX:rep(8)

local online = {} -- member key -> GetTime() of his last word
local sentRoster = {} -- member key -> checksum of the roster we sent him last
local sentDigest = {} -- member key -> checksum of the lists we told him of last
local has = {} -- member key -> the number of our own list he holds, as far as he has let us know
local helloAt = {} -- member key -> GetTime() of our last answer to his "I am here"
local pending = {} -- owner key -> { to, rev, at }: a list we asked for
local served = {} -- "asker|owner" -> { from, at }: a list we are sending
local incoming = {} -- "sender|id" -> { key, total, got, pieces, at }: a long text on its way
local invites = {} -- key -> { id, at, name }: players we called
local joining -- { id, from, name, at }: we said yes and wait for the roster
local prompting = {} -- key -> true while a question about that player is open
local refusedAt = {} -- key -> GetTime() of our last "no" to him
local toldOut = {} -- key -> GetTime() we last told him he is not one of us
local killsAt = {} -- member key -> { GetTime() of his last paybacks }
local held = {} -- entry -> { { name, key, kills, revenge, note } }: who of the clan has him
local tags = {} -- tag -> member key
local publishing = false
local sentKey = {} -- member key -> the age of the code's key we told him last
local knock -- { id, at, heard = { door key -> "x" | "gone" }, waiting }: this session's try to get in
local knockedAt = {} -- key -> GetTime() of the last time that player asked to be let in
local knockId = {} -- key -> the number of his newest wish: the answer goes to that one

-- For the tab; kind: idle, busy, ok, bad; about: "join" for what belongs to a wish to join.
Clan.status = { text = nil, kind = "idle", about = nil }

local function status(kind, text, about)
	Clan.status.kind, Clan.status.text, Clan.status.about = kind, text, about
	ns.Fire("CLAN_CHANGED")
end

local function stamp()
	local t = GetServerTime and R(GetServerTime())
	return type(t) == "number" and math.floor(t) or time()
end

local function newID()
	return string.format("%x", math.random(0x10000, 0xfffff))
end

local function clan()
	return ns.db and ns.db.clan
end

local function isIn(c, key)
	local m = key and c.members[key]
	return m ~= nil and m.state == "in"
end

-- The record of this character while he is one of the clan.
local function me(c)
	return c and isIn(c, ns.myKey) and c.members[ns.myKey] or nil
end

local function isOnline(key)
	local at = online[key]
	return at ~= nil and GetTime() - at < ONLINE_FOR
end

local function tag(key)
	return Share.Sum(key)
end

local function retag(c)
	tags = {}
	for key in pairs(c.members) do
		tags[tag(key)] = key
	end
end

-- The member that joined first, of those the test lets through. He who joined first of all leads.
local function eldest(c, test)
	local best, bestKey
	for key, m in pairs(c.members) do
		if m.state == "in" and (not test or test(key)) then
			if not best or m.joined < best.joined or (m.joined == best.joined and key < bestKey) then
				best, bestKey = m, key
			end
		end
	end
	return bestKey
end

-- An account can have several characters in the clan. Its list is one, and it goes out under
-- the name of the one that joined first.
local function voice(c)
	return eldest(c, function(key) return c.chars[key] end)
end

-- The characters of this account that are in the clan, this one left out.
local function ownOther(c)
	return eldest(c, function(key) return c.chars[key] and key ~= ns.myKey end)
end

-- Several characters of one player: a record says "of" another when both are his, and the
-- characters of this account are his whatever the records say. Returns, for every member that
-- is in, the key of his player's first character among those that are in.
local function players(c)
	local parent = {}
	local function find(key)
		while parent[key] do
			key = parent[key]
		end
		return key
	end
	local function tie(a, b)
		a, b = find(a), find(b)
		if a ~= b then
			parent[b] = a
		end
	end
	local own
	for key, m in pairs(c.members) do
		local other = m.of and ns.Key(m.of)
		if other and c.members[other] then
			tie(key, other)
		end
		if c.chars[key] then
			if own then
				tie(own, key)
			else
				own = key
			end
		end
	end
	local first, head = {}, {}
	for key, m in pairs(c.members) do
		if m.state == "in" then
			local root = find(key)
			local best = first[root]
			if not best or m.joined < c.members[best].joined or (m.joined == c.members[best].joined and key < best) then
				first[root] = key
			end
		end
	end
	for key, m in pairs(c.members) do
		if m.state == "in" then
			head[key] = first[find(key)]
		end
	end
	return head
end

-- Every character of the player that member is, the member itself among them.
local function sameplayer(c, key)
	local head = players(c)
	local list = {}
	for other, first in pairs(head) do
		if first == head[key] then
			list[#list + 1] = other
		end
	end
	return list
end

-- A member's name for a line of text: one who plays another character than his first is told
-- with both, "Alt (Main)".
local function callName(c, key)
	local first = players(c)[key]
	local name = c.members[key].name
	if first and first ~= key then
		return name .. " (" .. c.members[first].name .. ")"
	end
	return name
end

-- A member's list. records: his own enemies, each with how often he paid that one back. paid:
-- his paybacks of players who are not his own enemies but somebody else's of the clan,
-- { seq, name, n }: the count alone. So the clan knows who paid whom back and how often,
-- whoever was in the game when it happened. A player is in records or in paid, never in both.
-- full: this copy holds the paybacks as its owner has them. A copy that came from, or through,
-- an addon before 1.0.16 lacks them: see isFull().
local function newList()
	return { rev = 0, base = 0, records = {}, gone = {}, paid = {} }
end

-- Our own list is always whole. A copy of another member's is, once a text of a full copy has
-- brought all of it; until then we hold it "thin", say so in the sum of our lists (so nobody
-- with a full copy takes us for level with him), and ask the first full copy we hear of.
local function isFull(c, key, list)
	return c.chars[key] ~= nil or list.full == true
end

local function feed(c, kind, who, whom)
	local list = c.feed
	list[#list + 1] = { at = time(), kind = kind, who = who, whom = whom }
	while #list > FEED_MAX do
		table.remove(list, 1)
	end
end

-- Saved data ------------------------------------------------------------------------------------

-- The clan as the saved file has it: anything that is not what it should be goes.
local function checkSaved()
	local c = ns.db.clan
	if not c then
		return
	end
	if type(c.id) ~= "string" or not c.id:find("^[0-9a-f]+$") or #c.id < 6 or #c.id > 16
		or type(c.name) ~= "string" or type(c.members) ~= "table" then
		ns.db.clan = nil
		return
	end
	c.founded = type(c.founded) == "number" and c.founded or 0
	c.share = c.share ~= false
	if type(c.key) ~= "string" or not c.key:find("^" .. HEX8 .. "$") or type(c.keyAt) ~= "number" then
		c.key, c.keyAt = nil, nil
	end
	for _, field in ipairs({ "lists", "chars", "hidden", "muted", "feed" }) do
		c[field] = type(c[field]) == "table" and c[field] or {}
	end
	for key, m in pairs(c.members) do
		if type(key) ~= "string" or type(m) ~= "table" or type(m.name) ~= "string"
			or (m.state ~= "in" and m.state ~= "out") or type(m.at) ~= "number" then
			c.members[key] = nil
		else
			m.joined = type(m.joined) == "number" and m.joined or m.at
			m.of = type(m.of) == "string" and Net.Name(m.of) or nil
		end
	end
	for key, list in pairs(c.lists) do
		if type(list) ~= "table" or type(list.records) ~= "table" or type(list.rev) ~= "number" or not isIn(c, key) then
			c.lists[key] = nil
		else
			list.gone = type(list.gone) == "table" and list.gone or {}
			list.base = type(list.base) == "number" and list.base or 0
			for playerKey, rec in pairs(list.records) do
				if type(rec) ~= "table" or type(rec.name) ~= "string" or type(rec.seq) ~= "number" then
					list.records[playerKey] = nil
				else
					rec.kills = type(rec.kills) == "number" and rec.kills or 0
					rec.revenge = type(rec.revenge) == "number" and rec.revenge or 0
				end
			end
			list.paid = type(list.paid) == "table" and list.paid or {} -- lists saved before 1.0.16 have none
			list.full = list.full == true or nil
			for playerKey, rec in pairs(list.paid) do
				if type(rec) ~= "table" or type(rec.name) ~= "string" or type(rec.seq) ~= "number" or type(rec.n) ~= "number"
					or rec.n < 1 or list.records[playerKey] then
					list.paid[playerKey] = nil
				end
			end
		end
	end
	for i = #c.feed, 1, -1 do
		if type(c.feed[i]) ~= "table" or type(c.feed[i].at) ~= "number" then
			table.remove(c.feed, i)
		end
	end
end

-- The wish to join as the saved file has it: gone when it is not what it should be or too old.
local function checkWish()
	local w = ns.db.clanWish
	if w == nil then
		return
	end
	local ok = type(w) == "table" and type(w.char) == "string" and type(w.at) == "number" and type(w.doors) == "table"
		and (w.clan == nil or (type(w.clan) == "string" and w.clan:find("^[0-9a-f]+$") and #w.clan >= 6 and #w.clan <= 16))
		and (w.key == nil or (type(w.key) == "string" and w.key:find("^" .. HEX8 .. "$")))
		and (w.name == nil or type(w.name) == "string")
		and stamp() - w.at < WISH_FOR
	local doors = {}
	if ok then
		for _, raw in pairs(w.doors) do
			local name = Net.Name(raw)
			if name and #doors < DOORS_MAX + 6 then
				doors[#doors + 1] = name
			end
		end
	end
	if not ok or #doors == 0 then
		ns.db.clanWish = nil
		return
	end
	w.doors = doors
	w.name = w.name and plain(w.name, NAME_MAX)
	w.own = w.own == true or nil
	w.turn = type(w.turn) == "number" and w.turn >= 0 and math.floor(w.turn) or nil
end

-- The clan's enemies on our list ------------------------------------------------------------------

local function forget(entry)
	local players = ns.db.players
	if players[entry.key] == entry then
		players[entry.key] = nil
	end
	if entry.guid and ns.byGuid[entry.guid] == entry then
		ns.byGuid[entry.guid] = nil
	end
end

-- Brings our list in line with what the clan holds: an enemy of a member gets an entry, an entry
-- nobody of the clan has any more goes, unless he is ours or a friend's as well.
-- Returns the names of those who are new.
local function reconcile()
	local c = clan()
	local players = ns.db.players
	local holds, fresh, changed = {}, {}, false
	if c then
		for owner, list in pairs(c.lists) do
			local m = c.members[owner]
			if m and m.state == "in" and not c.chars[owner] and not c.muted[owner] then
				for key, rec in pairs(list.records) do
					if not c.hidden[key] and key ~= ns.myKey and rec.guid ~= ns.myGUID then
						local entry = (rec.guid and ns.byGuid[rec.guid]) or players[key]
						if not entry then
							local names = LOCALIZED_CLASS_NAMES_MALE
							entry = ns.Add(rec.name, "clan", {
								name = rec.name, key = key, guid = rec.guid, class = rec.class, race = rec.race, raceFile = rec.raceFile,
								classLoc = rec.class and type(names) == "table" and type(names[rec.class]) == "string" and names[rec.class] or nil,
								level = rec.level, guild = rec.guild, guildKnown = rec.guild ~= nil,
							})
							fresh[#fresh + 1] = entry.name
							changed = true
						end
						local who = holds[entry]
						if not who then
							who = {}
							holds[entry] = who
						end
						who[#who + 1] = { name = m.name, key = owner, kills = rec.kills, revenge = rec.revenge, note = rec.note }
					end
				end
			end
		end
	end
	local gone = {}
	for _, entry in pairs(players) do
		if entry.source == "clan" and not holds[entry] then
			if ns.IsOwn(entry) then
				entry.source = ns.OwnSource(entry)
			elseif entry.from then
				entry.source = "friend"
			else
				gone[#gone + 1] = entry
			end
			changed = true
		end
	end
	for _, entry in ipairs(gone) do
		forget(entry)
	end
	for _, who in pairs(holds) do
		table.sort(who, function(a, b)
			if a.kills ~= b.kills then
				return a.kills > b.kills
			end
			return a.key < b.key
		end)
	end
	held = holds
	if changed then
		ns.Fire("LIST_CHANGED")
	end
	ns.Fire("CLAN_CHANGED")
	return fresh
end

-- True when somebody of the clan has this player on his list.
function Clan.Holds(entry)
	return held[entry] ~= nil
end

-- Who of the clan has him: { { name, key, kills, revenge, note } }, the one he killed most first.
function Clan.Holders(entry)
	return held[entry]
end

-- "Maks, Petya and 2 more": who has him, in a few words.
function Clan.Names(holders)
	local text = holders[1].name
	if holders[2] then
		text = text .. ", " .. holders[2].name
	end
	if #holders > 2 then
		text = text .. " " .. string.format(L.CLAN_AND_MORE, #holders - 2)
	end
	return text
end

-- True when the friend whose list this player came with is a clanmate who has him as well: the
-- clan says whose enemy he is then, and the same name is not shown a second time as a friend's.
function Clan.Covers(entry)
	local who = held[entry]
	if not (who and entry.from) then
		return false
	end
	local c = clan()
	local head = c and players(c) or {}
	local key = ns.Key(entry.from)
	local friend = head[key] or key -- whichever character of his gave us the list
	for _, holder in ipairs(who) do
		if (head[holder.key] or holder.key) == friend then
			return true
		end
	end
	return false
end

-- The first note somebody of the clan wrote about him, and who wrote it.
function Clan.Note(entry)
	for _, holder in ipairs(held[entry] or {}) do
		if holder.note and holder.note ~= "" then
			return holder.note, holder.name
		end
	end
	return nil
end

-- True when the clan has this player from us: he is on the list this account gives it.
function Clan.Shares(entry)
	local c = clan()
	local owner = c and voice(c)
	local list = owner and c.lists[owner]
	return list ~= nil and list.records[entry.key] ~= nil
end

-- True when he is an enemy of the clan: one of us has him, we or somebody else.
function Clan.Knows(entry)
	return held[entry] ~= nil or Clan.Shares(entry)
end

-- How many players the clan has brought to our list.
function Clan.Count()
	local n = 0
	for _ in pairs(held) do
		n = n + 1
	end
	return n
end

-- Long texts --------------------------------------------------------------------------------------

-- A packed text to a player, in pieces. long: a big transfer, every short message goes first.
local function sendPacked(c, target, code, long)
	local id = newID()
	local total = math.ceil(#code / PIECE)
	for i = 1, total do
		Net.Send(target, "CB:" .. c.id .. ":" .. id .. ":" .. i .. ":" .. total .. ":" .. code:sub((i - 1) * PIECE + 1, i * PIECE), long)
	end
end

local function sendCode(c, target, payload, long)
	sendPacked(c, target, Share.Pack(payload), long)
end

-- A member's list as a text for somebody who has it up to number from.
local function listText(c, owner, from)
	local list = c.lists[owner]
	local whole = from < list.base -- he is too far behind for the changes one by one
	-- "P": the paybacks are in this text. An addon before 1.0.16 does not read that far.
	local lines = { table.concat({ "L", c.members[owner].name, list.rev, whole and 1 or 0, list.base, from,
		isFull(c, owner, list) and "P" or "" }, "\t") }
	for _, rec in pairs(list.records) do
		if whole or rec.seq > from then
			lines[#lines + 1] = "+\t" .. rec.seq .. "\t" .. Share.Line(rec, true) .. "\t" .. rec.revenge
		end
	end
	for key, seq in pairs(list.gone) do
		if whole or seq > from then
			lines[#lines + 1] = "-\t" .. seq .. "\t" .. key
		end
	end
	-- lines an addon before 1.0.16 does not know and passes by; the last ones of the text
	for _, rec in pairs(list.paid) do
		if whole or rec.seq > from then
			lines[#lines + 1] = "*\t" .. rec.seq .. "\t" .. rec.name .. "\t" .. rec.n
		end
	end
	return table.concat(lines, "\n")
end

-- Our own list for the clan --------------------------------------------------------------------

local FIELDS = { "name", "guid", "class", "raceFile", "race", "level", "guild", "kills", "revenge", "note" }

-- No more than GONE_MAX removed entries are remembered. base: changes up to that number can no
-- longer be told one by one, and who is behind it gets the whole list.
local function prune(list)
	local seqs = {}
	for _, seq in pairs(list.gone) do
		seqs[#seqs + 1] = seq
	end
	if #seqs <= GONE_MAX then
		return
	end
	table.sort(seqs)
	local cut = seqs[#seqs - GONE_MAX]
	for key, seq in pairs(list.gone) do
		if seq <= cut then
			list.gone[key] = nil
		end
	end
	list.base = math.max(list.base, cut)
end

local function tell(c, text)
	for key, m in pairs(c.members) do
		if m.state == "in" and key ~= ns.myKey and isOnline(key) then
			Net.Send(m.name, text)
		end
	end
end

local function announce(c, owner)
	tell(c, "CD:" .. c.id .. ":" .. tag(owner) .. "-" .. c.lists[owner].rev)
end

-- Our list has a new number: the clan has the change a moment later. A member who held the
-- number before it is sent the change itself, unasked: one message, and the new enemy is on his
-- list. Anybody else (we do not know what he holds, or the change is a big one) is told that
-- there is news and asks for what he lacks.
local function share(c, owner)
	local list = c.lists[owner]
	local before = list.rev - 1
	local news = "CD:" .. c.id .. ":" .. tag(owner) .. "-" .. list.rev
	local code -- the change, packed once for everybody
	for key, m in pairs(c.members) do
		if m.state == "in" and key ~= ns.myKey and isOnline(key) then
			local direct = has[key] == before
			if direct then
				code = code or Share.Pack(listText(c, owner, before))
				direct = #code <= PIECE * PUSH_PIECES
			end
			if direct then
				-- behind a list that is still on its way to him, or he could not use it yet
				sendPacked(c, m.name, code, Net.Busy(key))
				has[key] = list.rev
			else
				Net.Send(m.name, news)
			end
		end
	end
end

-- Brings the list the clan has of us in line with our own entries, and says so when it changed.
local function publish()
	local c = clan()
	if not me(c) then
		return
	end
	local owner = voice(c)
	for key in pairs(c.chars) do
		if key ~= owner then
			c.lists[key] = nil -- one list for the account
		end
	end
	local list = c.lists[owner]
	if not list then
		list = newList()
		c.lists[owner] = list
	end
	local want = {}
	if c.share then
		for _, entry in ipairs(Share.Own()) do
			want[entry.key] = {
				name = entry.name, guid = entry.guid, class = entry.class, raceFile = entry.raceFile,
				race = plain(entry.race, 30), level = entry.level, guild = plain(entry.guild, 48),
				kills = math.min(entry.kills or 0, 9999), revenge = math.min(entry.revenge or 0, 9999),
				note = ns.opt.shareNotes and plain(entry.note, 120) or nil,
			}
		end
	end
	-- our paybacks of players who are on our list only because somebody else of the clan has
	-- them: the clan knows these players already, so the count may be told whatever we share
	local paid = {}
	for key, entry in pairs(ns.db.players) do
		if not want[key] and held[entry] and (entry.revenge or 0) > 0 then
			paid[key] = { name = plain(entry.name, 48), n = math.min(entry.revenge, 9999) }
		end
	end
	local rev, changed, added = list.rev + 1, false, {}
	for key, rec in pairs(want) do
		local old = list.records[key]
		if not old then
			added[#added + 1] = rec.name
		end
		local same = old ~= nil
		if old then
			for _, field in ipairs(FIELDS) do
				if old[field] ~= rec[field] then
					same = false
					break
				end
			end
		end
		if not same then
			rec.seq = rev
			list.records[key] = rec
			list.gone[key] = nil
			changed = true
		end
	end
	for key in pairs(list.records) do
		if not want[key] then
			list.records[key] = nil
			list.gone[key] = rev
			changed = true
		end
	end
	for key, rec in pairs(paid) do
		local old = list.paid[key]
		if not (old and old.n == rec.n and old.name == rec.name) then
			rec.seq = rev
			list.paid[key] = rec
			changed = true
		end
	end
	for key in pairs(list.paid) do
		if not paid[key] then
			list.paid[key] = nil
			if not want[key] then
				list.gone[key] = rev -- he is neither our enemy nor paid back any more
			end
			changed = true
		end
	end
	if changed then
		list.rev = rev
		prune(list)
		if #added > 0 then
			feed(c, #added == 1 and "new" or "news", ns.myName, #added == 1 and added[1] or tostring(#added))
		end
		share(c, owner)
		ns.Fire("CLAN_CHANGED")
	end
end

-- The list changed: the clan hears of it a moment later, once for many changes in a row.
local function publishSoon()
	if publishing or not me(clan()) then
		return
	end
	publishing = true
	ns.After(PUBLISH_AFTER, "clan", function()
		publishing = false
		local c = clan()
		if not c then
			return
		end
		-- a player taken off the list by hand and put back by hand is wanted again
		local back = false
		for key in pairs(c.hidden) do
			if ns.db.players[key] then
				c.hidden[key] = nil
				back = true
			end
		end
		if back then
			reconcile()
		end
		publish()
	end)
end

-- What we hold, in short -------------------------------------------------------------------------

local function rosterSum(c)
	local lines = {}
	for key, m in pairs(c.members) do
		lines[#lines + 1] = key .. "|" .. m.state .. "|" .. m.at .. "|" .. m.joined .. (m.of and ("|" .. ns.Key(m.of)) or "")
	end
	table.sort(lines)
	return Share.Sum(table.concat(lines, "\n"))
end

-- The checksum of the lists we hold, and the pairs "tag-rev" it is made of.
-- The lists we hold, in three forms. The sum a hello carries: equal sums mean the same lists at
-- the same numbers, and a thin copy counts as another number ("~"), so a full copy and a thin
-- one are never level. The pairs of a digest: "p" after the number of a full copy; an addon
-- before 1.0.16 reads the number and passes the letter by. The plain sum: the numbers alone,
-- which is the sum an addon before 1.0.16 sends, and a newer one that holds everything full.
local function listsSum(c)
	local pairs_, marked, plain_ = {}, {}, {}
	for key, list in pairs(c.lists) do
		if isIn(c, key) and list.rev > 0 then
			local pair = tag(key) .. "-" .. list.rev
			local full = isFull(c, key, list)
			pairs_[#pairs_ + 1] = pair .. (full and "p" or "")
			marked[#marked + 1] = pair .. (full and "" or "~")
			plain_[#plain_ + 1] = pair
		end
	end
	table.sort(pairs_)
	table.sort(marked)
	table.sort(plain_)
	return Share.Sum(table.concat(marked, ".")), pairs_, Share.Sum(table.concat(plain_, "."))
end

-- The roster as a text: the clan's name and age, then a line for every record. A record of a
-- player's second character ends with the name of his first (an addon before 1.0.12 does not
-- read that far, and passes the record on without it).
local function rosterText(c)
	local lines = { "R\t" .. c.name .. "\t" .. c.founded .. "\t" .. (c.key or "") .. "\t" .. (c.keyAt or 0) }
	for _, m in pairs(c.members) do
		lines[#lines + 1] = m.name .. "\t" .. (m.state == "in" and "i" or "o") .. "\t" .. m.at .. "\t" .. m.joined
			.. (m.of and ("\t" .. m.of) or "")
	end
	return table.concat(lines, "\n")
end

-- Sends a member our roster, unless he was sent this very one already.
local function pushRoster(c, key, always)
	local sum = rosterSum(c)
	if sentRoster[key] == sum and not always then
		return
	end
	sentRoster[key] = sum
	sendCode(c, c.members[key].name, rosterText(c))
end

-- Our roster changed here: everybody in the game gets it.
local function spread(c)
	for key, m in pairs(c.members) do
		if m.state == "in" and key ~= ns.myKey and isOnline(key) then
			pushRoster(c, key)
		end
	end
end

local function hello(c, answer)
	return "CH:" .. c.id .. ":" .. answer .. ":" .. rosterSum(c) .. ":" .. (listsSum(c))
end

-- A member's list as a text for somebody who has it up to number from.
local function serve(c, asker, owner, from)
	local list, m = c.lists[owner], c.members[owner]
	local target = c.members[asker].name
	if not (list and m and m.state == "in") or list.rev <= from then
		Net.Send(target, "CE:" .. c.id .. ":" .. tag(owner))
		return
	end
	sendCode(c, target, listText(c, owner, from), true)
end

-- Asks a member for somebody's list, unless it is on its way already.
-- all: the whole list, not only what is newer than ours (a thin copy asks a full one so).
local function want(c, owner, from, rev, all)
	local p = pending[owner]
	local t = GetTime()
	if p and t - p.at < WANT_WAIT and p.rev >= rev then
		return
	end
	pending[owner] = { to = from, rev = rev, at = t }
	local list = c.lists[owner]
	Net.Send(c.members[from].name, "CW:" .. c.id .. ":" .. tag(owner) .. ":" .. (not all and list and list.rev or 0))
end

-- Leaving and being left ------------------------------------------------------------------------

local function resetSession()
	online, sentRoster, sentDigest, helloAt, sentKey, has = {}, {}, {}, {}, {}, {}
	pending, served, incoming, invites = {}, {}, {}, {}
end

-- This character is no longer in the clan. The clan itself stays on the account while another
-- character of it is a member.
local function iAmOut(c, line)
	c.chars[ns.myKey] = nil
	c.lists[ns.myKey] = nil
	if not voice(c) then
		ns.db.clan = nil
	end
	resetSession()
	if line then
		ns.Print(string.format(line, c.name))
	end
	ns.Log("clan: out of %s", c.id)
	reconcile()
	status("idle", nil)
end

-- A member is gone from the roster we hold: his list goes with him.
local function memberOut(c, key)
	c.lists[key] = nil
	c.muted[key] = nil
	online[key], sentRoster[key], sentDigest[key], has[key] = nil, nil, nil, nil
	for owner, p in pairs(pending) do
		if p.to == key or owner == key then
			pending[owner] = nil
		end
	end
end

-- The roster ----------------------------------------------------------------------------------------

-- Takes somebody's roster into ours: for every member the record that changed last wins, and of
-- two made in the same second the one that says "out". Returns whether ours changed, the
-- checksum of what was read, and the members that are new.
local function merge(c, lines)
	local changed, theirs, new = false, {}, {}
	local limit = stamp() + 600 -- a record from the future could never be changed again
	local inside = 0
	for _, m in pairs(c.members) do
		if m.state == "in" then
			inside = inside + 1
		end
	end
	for i = 2, math.min(#lines, ROSTER_MAX + 1) do
		local f = lines[i]
		local name = Net.Name(f[1])
		local state = (f[2] == "i" and "in") or (f[2] == "o" and "out") or nil
		local at, joined = tonumber(f[3]), tonumber(f[4])
		if name and state and at and joined and at > 0 and at <= limit and joined > 0 and joined <= at then
			at, joined = math.floor(at), math.floor(joined)
			local key = ns.Key(name)
			local of = f[5] and f[5] ~= "" and Net.Name(f[5]) or nil
			if of and ns.Key(of) == key then
				of = nil
			end
			theirs[#theirs + 1] = key .. "|" .. state .. "|" .. at .. "|" .. joined .. (of and ("|" .. ns.Key(of)) or "")
			local old = c.members[key]
			local newer = not old or at > old.at or (at == old.at and state == "out" and old.state == "in")
			local comes = state == "in" and not (old and old.state == "in")
			if not newer and of and not old.of and at == old.at and state == old.state then
				-- the record we have, with whose character he is: an older addon left that out on the way
				old.of = of
				changed = true
				if state == "in" and key ~= ns.myKey and not c.chars[key] then
					feed(c, "alt", name, of)
				end
			elseif newer and not (comes and inside >= MEMBERS_MAX) then
				c.members[key] = { name = name, state = state, at = at, joined = joined, of = of }
				changed = true
				if comes then
					inside = inside + 1
					new[#new + 1] = key
					if key ~= ns.myKey then
						feed(c, of and "alt" or "join", name, of)
					end
				elseif old and old.state == "in" and state == "out" then
					inside = inside - 1
					memberOut(c, key)
					if key ~= ns.myKey then
						feed(c, "left", name)
					end
				elseif old and old.joined ~= joined then
					memberOut(c, key) -- he left and came back while we were away: his old list is not his list
				end
			end
		end
	end
	table.sort(theirs)
	return changed, Share.Sum(table.concat(theirs, "\n")), new
end

-- The key of the clan's code ---------------------------------------------------------------------
-- Who shows the key of the clan's code is let in without a question. Every member knows it: it
-- comes with the roster, and members tell it to each other. The one made last is the key.

local function newKey(c)
	c.key = string.format("%04x%04x", math.random(0, 0xffff), math.random(0, 0xffff))
	c.keyAt = math.max(stamp(), (c.keyAt or 0) + 1)
end

-- The key as somebody else of the clan has it.
local function takeKey(c, key, at)
	at = tonumber(at)
	if type(key) ~= "string" or not key:find("^" .. HEX8 .. "$") or not at or at < 1 or at > stamp() + 600 then
		return
	end
	key, at = key:lower(), math.floor(at)
	local have = c.keyAt or 0
	if at > have or (at == have and key > (c.key or "")) then
		c.key, c.keyAt = key, at
		ns.Fire("CLAN_CHANGED")
	end
end

-- Tells a member the key, once for every key.
local function passKey(c, key)
	if c.key and sentKey[key] ~= c.keyAt then
		sentKey[key] = c.keyAt
		Net.Send(c.members[key].name, "CP:" .. c.id .. ":" .. c.keyAt .. ":" .. c.key)
	end
end

local function greet(c, key)
	sentRoster[key], sentDigest[key] = nil, nil
	Net.Send(c.members[key].name, hello(c, 1))
end

-- This character has just become one of the clan.
local function joined(c)
	joining, knock = nil, nil
	ns.db.clanWish = nil
	local first = ownOther(c)
	if first then
		c.members[ns.myKey].of = c.members[first].name -- another character of this account is in already
	end
	c.chars[ns.myKey] = true
	ns.Print(string.format(L.CLAN_JOINED, c.name))
	ns.Log("clan: joined %s", c.id)
	feed(c, "join", ns.myName)
	publish()
	status("ok", ns.UpperFirst(string.format(L.CLAN_JOINED, c.name)))
end

local function onRoster(senderKey, clanID, lines)
	local c = clan()
	local viaInvite = joining ~= nil and joining.id == clanID and joining.from == senderKey
	local fresh = false
	if not c then
		if not viaInvite then
			return
		end
		local name = plain(lines[1][2], NAME_MAX)
		local founded = tonumber(lines[1][3])
		if not name then
			return
		end
		c = {
			id = clanID, name = name, founded = founded and math.floor(founded) or stamp(), share = true,
			members = {}, lists = {}, chars = {}, hidden = {}, muted = {}, feed = {},
		}
		fresh = true
	elseif c.id ~= clanID or not (viaInvite or isIn(c, senderKey)) then
		return
	end
	local wasIn = me(c) ~= nil
	local changed, theirs, new = merge(c, lines)
	if fresh then
		if not isIn(c, ns.myKey) then
			return -- a roster without us in it: nothing to join
		end
		ns.db.clan = c
	end
	takeKey(c, lines[1][4], lines[1][5])
	retag(c)
	if wasIn and not me(c) then
		iAmOut(c, L.CLAN_KICKED)
		return
	end
	if not me(c) then
		return
	end
	local came = not wasIn
	if came then
		local w = ns.db.clanWish
		if w and w.own and w.char == ns.myKey and not ownOther(c) then
			-- this character came in by itself because the account was in the clan, and the roster
			-- says the account's characters were put out meanwhile: so is this one
			local mine = c.members[ns.myKey]
			mine.state, mine.at = "out", math.max(stamp(), mine.at + 1)
			joining, knock, ns.db.clanWish = nil, nil, nil
			online[senderKey] = GetTime()
			pushRoster(c, senderKey, true)
			iAmOut(c, L.CLAN_KICKED)
			return
		end
		joined(c)
	end
	online[senderKey] = GetTime()
	for _, key in ipairs(came and {} or new) do
		if key ~= ns.myKey then
			greet(c, key) -- somebody new: he may be in the game
		end
	end
	if came then
		for key, m in pairs(c.members) do
			if m.state == "in" and key ~= ns.myKey then
				greet(c, key)
			end
		end
	end
	if rosterSum(c) ~= theirs then
		pushRoster(c, senderKey) -- we know something he does not
	end
	if changed or came then
		reconcile()
	end
end

-- A member's list ------------------------------------------------------------------------------------

local function onList(c, senderKey, lines)
	local head = lines[1]
	local ownerName = Net.Name(head[2])
	local owner = ownerName and ns.Key(ownerName)
	local rev, whole, base, from = tonumber(head[3]), head[4] == "1", tonumber(head[5]), tonumber(head[6])
	if not (owner and rev and base and from) or rev < 1 or rev > REV_MAX or base < 0 or base > rev then
		return
	end
	rev, base = math.floor(rev), math.floor(base)
	whole = whole or from == 0 -- every change since the start is the list itself
	local marked = head[7] == "P" -- the text of a full copy: the paybacks are in it
	local p = pending[owner]
	if p and p.to == senderKey then
		pending[owner] = nil
	end
	if not isIn(c, owner) or c.chars[owner] then
		return -- no such member, or the list is our own
	end
	local list = c.lists[owner]
	if list and rev <= list.rev and not (rev == list.rev and whole and marked and not list.full) then
		return -- nothing new, unless it is the whole list with the paybacks our copy lacks
	end
	if not whole and from > (list and list.rev or 0) then
		-- changes after a number we are not at: something sent to us before them was lost. We ask
		-- for everything we lack, now.
		want(c, owner, senderKey, rev)
		return
	end
	if whole or not list then
		list = newList()
		list.base = whole and base or 0
		c.lists[owner] = list
	end
	local count = 0
	for _ in pairs(list.records) do
		count = count + 1
	end
	for i = 2, #lines do
		local f = lines[i]
		local seq = tonumber(f[2])
		if seq and seq >= 1 and seq <= rev then
			seq = math.floor(seq)
			if f[1] == "+" then
				local info = Share.Read(f, 3)
				if info and (list.records[info.key] or count < ENTRIES_MAX) then
					if not list.records[info.key] then
						count = count + 1
					end
					list.records[info.key] = {
						seq = seq, name = info.name, guid = info.guid, class = info.class, raceFile = info.raceFile, race = info.race,
						level = info.level, guild = info.guild, kills = info.kills, revenge = Share.Count(f[12]), note = info.note,
					}
					list.gone[info.key] = nil
					list.paid[info.key] = nil
				end
			elseif f[1] == "-" then
				local name = Net.Name(f[3])
				local key = name and ns.Key(name)
				if key then
					if list.records[key] then
						count = count - 1
					end
					list.records[key] = nil
					list.paid[key] = nil
					list.gone[key] = seq
				end
			end
		end
	end
	-- his paybacks of players who are not his own enemies, after everything else: a player who
	-- left his list in the same change is told as gone and as paid back, in any order
	local paidCount = 0
	for _ in pairs(list.paid) do
		paidCount = paidCount + 1
	end
	for i = 2, #lines do
		local f = lines[i]
		local seq = tonumber(f[2])
		if f[1] == "*" and seq and seq >= 1 and seq <= rev then
			local name = Net.Name(f[3])
			local key = name and ns.Key(name)
			local n = Share.Count(f[4])
			if key and n >= 1 and not list.records[key] and (list.paid[key] or paidCount < ENTRIES_MAX) then
				if not list.paid[key] then
					paidCount = paidCount + 1
				end
				list.paid[key] = { seq = math.floor(seq), name = name, n = math.min(math.floor(n), 9999) }
			end
		end
	end
	list.rev = rev
	-- changes on top of a thin copy leave it thin, and so does a text without the paybacks
	list.full = marked and (whole or list.full == true) or nil
	if marked and not list.full then
		want(c, owner, senderKey, rev, true) -- he has the whole of it: asked for now
	end
	prune(list)
	ns.Log("clan: list of %s at %d, %d entries%s", ownerName, rev, count, list.full and "" or ", no paybacks")
	local fresh = reconcile()
	if #fresh > 0 then
		feed(c, #fresh == 1 and "new" or "news", c.members[owner].name, #fresh == 1 and fresh[1] or tostring(#fresh))
		ns.Fire("CLAN_CHANGED")
	end
	if #fresh > 0 and ns.opt.clanNew and not c.muted[owner] then
		if #fresh == 1 then
			ns.Print(string.format(L.CLAN_NEW_ONE, c.members[owner].name, fresh[1]))
		else
			ns.Print(string.format(L.CLAN_NEW_MANY, c.members[owner].name, #fresh))
		end
	end
end

-- A long text has come in whole.
local function onCode(senderKey, clanID, payload)
	local lines = {}
	for line in (payload .. "\n"):gmatch("(.-)\n") do
		lines[#lines + 1] = Share.Fields(line)
		if #lines > ENTRIES_MAX * 2 + GONE_MAX + 10 then
			break
		end
	end
	local kind = lines[1] and lines[1][1]
	if kind == "R" then
		onRoster(senderKey, clanID, lines)
	elseif kind == "L" then
		local c = clan()
		if c and c.id == clanID and me(c) and isIn(c, senderKey) then
			onList(c, senderKey, lines)
		end
	end
end

local function onPiece(senderKey, clanID, rest)
	local id, number, total, piece = rest:match("^(" .. HEX .. "+):([0-9]+):([0-9]+):([A-Za-z0-9%-_!]+)$")
	number, total = tonumber(number), tonumber(total)
	if not id or #id > 8 or not number or number < 1 or number > total or total > PIECES_MAX or #piece > PIECE then
		return
	end
	local slot = senderKey .. "|" .. id
	local job = incoming[slot]
	local t = GetTime()
	if not job then
		local busy = 0
		for _, other in pairs(incoming) do
			if other.key == senderKey then
				busy = busy + 1
			end
		end
		if busy >= 6 then
			return
		end
		job = { key = senderKey, total = total, got = 0, pieces = {}, at = t }
		incoming[slot] = job
	end
	if job.total ~= total or job.pieces[number] then
		return
	end
	job.pieces[number] = piece
	job.got = job.got + 1
	job.at = t
	for _, p in pairs(pending) do
		if p.to == senderKey then
			p.at = t -- what we asked him for is coming
		end
	end
	if job.got == total then
		incoming[slot] = nil
		local payload = Share.Unpack(table.concat(job.pieces))
		if payload then
			onCode(senderKey, clanID, payload)
		end
	end
end

-- Being called into a clan ------------------------------------------------------------------------

local function onInvite(sender, name, key, clanID, rest)
	local id, name64, count = rest:match("^(" .. HEX .. "+):([A-Za-z0-9%-_]+):([0-9]+)$")
	if not id or #id > 8 or prompting[key] then
		return
	end
	local raw = Share.Decode(name64)
	local clanName = raw and plain(raw, NAME_MAX)
	count = tonumber(count)
	if not clanName or count < 1 or count > MEMBERS_MAX then
		return
	end
	local function answer(text)
		Net.Send(sender, text .. ":" .. clanID .. ":" .. id)
	end
	local c = clan()
	if c and c.id ~= clanID then
		Net.Send(sender, "CN:" .. clanID .. ":" .. id .. ":b")
	elseif c and me(c) then
		Net.Send(sender, "CN:" .. clanID .. ":" .. id .. ":m")
	elseif not ns.opt.share then
		Net.Send(sender, "CN:" .. clanID .. ":" .. id .. ":o")
	elseif refusedAt[key] and GetTime() - refusedAt[key] < REFUSED_FOR then
		Net.Send(sender, "CN:" .. clanID .. ":" .. id .. ":n")
	else
		prompting[key] = true
		Kit.Ask({
			title = L.CLAN_ASK_TITLE,
			body = string.format(L.CLAN_ASK, name, clanName, Clan.MembersText(count)),
			yes = L.CLAN_ASK_YES, no = L.PROMPT_NO, timeout = ANSWER_WAIT - 30,
			onYes = function()
				prompting[key] = nil
				local now = clan()
				if now and now.id ~= clanID then
					Net.Send(sender, "CN:" .. clanID .. ":" .. id .. ":b")
					return
				end
				local wait = { id = clanID, from = key, name = clanName, at = GetTime() }
				joining = wait
				answer("CY")
				status("busy", string.format(L.CLAN_ST_JOINING, clanName))
				ns.After(JOIN_WAIT, "clan", function()
					if joining == wait then
						joining = nil
						status("bad", string.format(L.CLAN_ST_JOIN_FAILED, name))
					end
				end)
			end,
			onNo = function()
				prompting[key] = nil
				refusedAt[key] = GetTime()
				Net.Send(sender, "CN:" .. clanID .. ":" .. id .. ":n")
			end,
		})
	end
end

-- Makes a player one of the clan: his record, the roster to him and to everybody in the game.
local function letIn(c, key, name)
	if not isIn(c, key) then
		local t = stamp()
		local old = c.members[key]
		if old and old.at >= t then
			t = old.at + 1 -- the newer record wins: ours has to be the newer one
		end
		c.members[key] = { name = name, state = "in", at = t, joined = t }
		memberOut(c, key) -- whatever was held of him before he left
		feed(c, "join", name)
		retag(c)
	end
	online[key] = GetTime()
	pushRoster(c, key, true)
	spread(c)
	reconcile()
end

-- The answer of a player we called.
local function onAnswer(c, key, name, kind, rest)
	local id, why = rest:match("^(" .. HEX .. "+):?([a-z]?)$")
	local invite = invites[key]
	if not (id and invite and invite.id == id) or GetTime() - invite.at > INVITE_FOR then
		return
	end
	invites[key] = nil
	if kind == "N" then
		local text = (why == "b" and L.CLAN_ST_OTHER) or (why == "m" and L.CLAN_ST_MEMBER) or (why == "o" and L.CLAN_ST_NOT_ASKING)
			or L.SHARE_ST_DECLINED
		status("bad", string.format(text, name))
		return
	end
	local inside = 0
	for _, m in pairs(c.members) do
		if m.state == "in" then
			inside = inside + 1
		end
	end
	if inside >= MEMBERS_MAX and not isIn(c, key) then
		status("bad", string.format(L.CLAN_ST_FULL, MEMBERS_MAX))
		return
	end
	letIn(c, key, name)
	ns.Print(string.format(L.CLAN_CAME, name))
	status("ok", string.format(L.CLAN_ST_CAME, name))
end

-- Words of the members ------------------------------------------------------------------------------

local toldVersion = {} -- member key -> true: told which version we run, this session

local function onHello(c, key, m, rest)
	local answer, roster, lists = rest:match("^([01]):(" .. HEX8 .. "):(" .. HEX8 .. ")$")
	if not answer then
		return
	end
	if not toldVersion[key] then
		-- once a session each member hears which version we run: who has an older one learns
		-- that a newer is out. A version before 1.0.15 does not know the word and passes it by.
		toldVersion[key] = true
		Net.Send(m.name, "CV:" .. c.id .. ":" .. ns.VERSION)
	end
	if answer == "1" then
		-- he has just come in: what he was told before does not count
		sentRoster[key], sentDigest[key], sentKey[key], has[key] = nil, nil, nil, nil
		if not helloAt[key] or GetTime() - helloAt[key] > 5 then
			helloAt[key] = GetTime()
			Net.Send(m.name, hello(c, 0))
		end
	end
	if roster:lower() ~= rosterSum(c) then
		pushRoster(c, key)
	end
	local sum, pairs_, plainSum = listsSum(c)
	local theirs = lists:lower()
	if theirs == sum or theirs == plainSum then
		-- he holds every list at the number we do, our own among them. With the plain sum he
		-- lacks nothing of ours: it is we who hold a copy thin, and his digest will say so.
		local own = c.lists[voice(c)]
		has[key] = own and own.rev or 0
	elseif sentDigest[key] ~= sum then
		sentDigest[key] = sum
		for i = 1, #pairs_, 14 do
			Net.Send(m.name, "CD:" .. c.id .. ":" .. table.concat(pairs_, ".", i, math.min(i + 13, #pairs_)))
		end
	end
	passKey(c, key)
end

-- Everything our list holds goes out again under a number above the one somebody else has of it:
-- the saved file was lost or is an old copy.
local function restamp(c, owner, rev)
	local list = c.lists[owner]
	if not list then
		list = newList()
		c.lists[owner] = list
	end
	list.rev, list.base, list.gone = rev, rev, {}
	for _, rec in pairs(list.records) do
		rec.seq = rev
	end
	for _, rec in pairs(list.paid) do
		rec.seq = rev
	end
	has = {} -- nobody holds this one yet
	ns.Log("clan: our list starts again at %d", rev)
	announce(c, owner)
end

local function onDigest(c, key, rest)
	local seen = 0
	for memberTag, rev, full in rest:gmatch("(" .. HEX8 .. ")%-([0-9]+)(p?)") do
		seen = seen + 1
		if seen > MEMBERS_MAX then
			break
		end
		local owner = tags[memberTag:lower()]
		rev = tonumber(rev)
		if owner and isIn(c, owner) and rev >= 1 and rev < REV_MAX then
			local list = c.lists[owner]
			local have = list and list.rev or 0
			if c.chars[owner] then
				if rev > have and owner == voice(c) then
					restamp(c, owner, rev + 1)
				end
			elseif rev > have then
				want(c, owner, key, rev)
			elseif rev == have and full == "p" and not list.full then
				want(c, owner, key, rev, true) -- the same number, with the paybacks our copy lacks
			end
		end
	end
end

local function onWant(c, key, rest)
	local memberTag, from = rest:match("^(" .. HEX8 .. "):([0-9]+)$")
	local owner = memberTag and tags[memberTag:lower()]
	from = tonumber(from)
	if not owner or not from then
		return
	end
	local slot = key .. "|" .. owner
	local last = served[slot]
	if last and last.from == from and GetTime() - last.at < 20 then
		return -- the same question twice
	end
	served[slot] = { from = from, at = GetTime() }
	serve(c, key, owner, from)
	if owner == voice(c) and c.lists[owner] then
		has[key] = c.lists[owner].rev -- our own list: he will hold it as it is now
	end
end

local function colored(entry, name)
	return "|cff" .. ns.ClassHex(entry and entry.class) .. name .. "|r"
end

local function onKill(c, key, m, rest)
	local name64, guid = rest:match("^([A-Za-z0-9%-_]+):?([A-Za-z0-9%-]*)$")
	local raw = name64 and Share.Decode(name64)
	local name = raw and Net.Name(raw)
	if not name then
		return
	end
	-- no more than six in half a minute from one member
	local t = GetTime()
	local times = killsAt[key] or {}
	killsAt[key] = times
	while times[1] and t - times[1] > 30 do
		table.remove(times, 1)
	end
	if #times >= 6 then
		return
	end
	times[#times + 1] = t
	local entry = (guid ~= "" and ns.byGuid[guid]) or ns.db.players[ns.Key(name)]
	local mine = entry ~= nil and ns.IsOwn(entry)
	local who = callName(c, key)
	if entry then
		entry.avenged = (entry.avenged or 0) + 1
		entry.avengedBy, entry.avengedAt = who, time()
		name = entry.name
	end
	feed(c, "kill", who, name)
	ns.Log("clan: %s paid back %s%s", who, name, mine and " for us" or "")
	if mine and ns.opt.clanToast then
		Clan.Toast(L.CLAN_TOAST_TITLE, string.format(L.CLAN_PUNISHED, who, colored(entry, name)))
	end
	if ns.opt.clanChat then
		ns.Print(string.format(mine and L.CLAN_PUNISHED_MINE or L.CLAN_PUNISHED, who, colored(entry, name)))
	end
	ns.Fire("LIST_CHANGED")
	ns.Fire("CLAN_CHANGED")
end

-- Tells a player who is not one of us so, once a minute at most.
local function tellOut(target, key, text)
	local t = GetTime()
	if toldOut[key] and t - toldOut[key] < 60 then
		return
	end
	toldOut[key] = t
	Net.Send(target, text)
end

-- Asking to be let in ---------------------------------------------------------------------------
-- A player who is in no clan asks a member to let him in: with the clan's code (it names the
-- clan, the key that lets in without a question and a few members to ask) or with nothing but
-- the name of somebody who is a member (that member is asked and decides). The wish is kept in
-- the saved file and asked again whenever we come into the game and every few minutes after,
-- until somebody of the clan is there.

-- The wish of this character: { char, clan, key, name, code, doors = { names }, at }, or nil.
local function wish()
	local w = ns.db and ns.db.clanWish
	return w ~= nil and w.char == ns.myKey and w or nil
end

local function endWish(kind, text)
	ns.db.clanWish = nil
	knock = nil
	status(kind, text, "join")
end

-- What the tab says while nobody of the clan has answered.
local function waitingLine(w)
	return w.code and L.CLAN_ST_WISH_LATER or string.format(L.CLAN_ST_WISH_LATER_NAME, w.doors[1])
end

-- A character of an account that is in the clan with another character comes in by itself: it
-- asks with the key of the clan's code, which the account has, and any member who is in the
-- game lets it in without a question. Whom it asks: ten members at a time, the next ten at the
-- next try, so that a big clan is asked all around.
local OWN_DOORS = 10

local function ownDoors(c, w)
	local names = {}
	for key, m in pairs(c.members) do
		if m.state == "in" and not c.chars[key] then
			names[#names + 1] = m.name
		end
	end
	table.sort(names)
	local doors = {}
	local from = (w and w.turn or 0) % math.max(#names, 1)
	for i = 1, math.min(#names, OWN_DOORS) do
		doors[i] = names[(from + i - 1) % #names + 1]
	end
	return doors, #names
end

-- Asks every member the wish names. Who is not in the game says nothing: the next try is his.
local function knockNow()
	local w = wish()
	if not w or me(clan()) or joining then
		return
	end
	if w.own then
		local c = clan()
		local doors, all = {}, 0
		if c and c.id == w.clan then
			doors, all = ownDoors(c, w)
		end
		if #doors == 0 then
			ns.db.clanWish, knock = nil, nil
			return
		end
		w.doors, w.turn, w.at = doors, ((w.turn or 0) + #doors) % all, stamp()
	end
	if stamp() - w.at >= WISH_FOR then
		endWish("idle", nil)
		return
	end
	local try = { id = newID(), at = GetTime(), heard = {} }
	knock = try
	for _, name in ipairs(w.doors) do
		Net.Send(name, "CJ:" .. (w.clan or ANY) .. ":" .. try.id .. ":" .. (w.key or "0"))
	end
	status("busy", w.name and string.format(L.CLAN_ST_WISH_SENT, w.name) or string.format(L.CLAN_ST_WISH_SENT_NAME, w.doors[1]), "join")
	ns.After(KNOCK_WAIT, "clan", function()
		if knock == try and not try.waiting and not try.refused and not joining and wish() == w then
			status("idle", waitingLine(w), "join")
		end
	end)
end

-- A member we asked says no. why: n, o, f, or x (he is in no such clan: nothing to ask him again).
local function onRefused(w, key, name, why)
	if why == "x" then
		for i = #w.doors, 1, -1 do
			if ns.Key(w.doors[i]) == key then
				table.remove(w.doors, i)
			end
		end
		if knock.waiting == key then
			knock.waiting = nil
		end
		if #w.doors == 0 then
			endWish("bad", w.code and L.CLAN_ST_WISH_OLD or string.format(L.CLAN_ST_WISH_NOCLAN, name))
		end
		return
	end
	endWish("bad", (why == "f" and L.CLAN_ST_WISH_FULL) or (why == "o" and string.format(L.CLAN_ST_NOT_ASKING, name))
		or string.format(L.CLAN_ST_WISH_NO, name))
end

-- A word about our wish from a member we asked. False when the word is not about it.
local function onKnockAnswer(kind, key, name, clanID, rest)
	local w = wish()
	if not (w and knock) then
		return false
	end
	local door = false
	for _, other in ipairs(w.doors) do
		door = door or ns.Key(other) == key
	end
	if not door then
		return false
	end
	if kind == "X" then
		-- "I am in no such clan": a player without a clan, or an addon that does not know the question
		if clanID ~= (w.clan or ANY) then
			return false
		end
		onRefused(w, key, name, "x")
		return true
	end
	if kind == "R" then
		local id, why = rest:match("^(" .. HEX .. "+):([a-z])$")
		if id and id:lower() == knock.id then
			onRefused(w, key, name, why)
		end
		return true
	end
	local id, state, count, name64 = rest:match("^(" .. HEX .. "+):([aw]):([0-9]+):([A-Za-z0-9%-_]+)$")
	local raw = name64 and Share.Decode(name64)
	local clanName = raw and plain(raw, NAME_MAX)
	if not id or id:lower() ~= knock.id or not clanName or clanID == ANY or (w.clan and w.clan ~= clanID) then
		return true
	end
	local c = clan()
	if c and c.id ~= clanID then
		endWish("bad", L.CLAN_ST_HAVE_OTHER) -- another character of ours is in another clan
		return true
	end
	w.clan, w.name = clanID, clanName
	if state == "w" then
		knock.waiting = key
		status("busy", string.format(L.CLAN_ST_WISH_WAIT, name, clanName), "join")
		return true
	end
	local wait = { id = clanID, from = key, name = clanName, at = GetTime() }
	joining = wait
	status("busy", string.format(L.CLAN_ST_JOINING, clanName), "join")
	ns.After(JOIN_WAIT, "clan", function()
		if joining == wait then
			joining = nil -- the roster did not come: the next try asks for it again
			if wish() == w then
				status("idle", waitingLine(w), "join")
			end
		end
	end)
	return true
end

-- A player asks to be let into our clan. With the key of its code he is in at once; without it
-- the member he asked decides.
local function onKnock(sender, name, key, clanID, rest)
	local id, pass = rest:match("^(" .. HEX .. "+):(" .. HEX .. "*)$")
	local t = GetTime()
	if not id or #id > 8 or #pass > 8 then
		return
	end
	knockId[key] = id:lower() -- he may ask again while the question is open: the answer is for his newest wish
	if knockedAt[key] and t - knockedAt[key] < 3 then
		return
	end
	knockedAt[key] = t
	local c = clan()
	local function no(why)
		Net.Send(sender, "CR:" .. clanID .. ":" .. knockId[key] .. ":" .. why)
	end
	if not (c and me(c)) or (clanID ~= ANY and clanID ~= c.id) then
		no("x")
		return
	end
	local function inside(now)
		local n = 0
		for _, m in pairs(now.members) do
			if m.state == "in" then
				n = n + 1
			end
		end
		return n
	end
	local function here(state)
		Net.Send(sender, "CQ:" .. c.id .. ":" .. knockId[key] .. ":" .. state .. ":" .. inside(c) .. ":" .. Share.Encode(c.name))
	end
	if isIn(c, key) then
		-- one of us already: our yes never reached him, or his saved file is gone
		here("a")
		online[key] = t
		pushRoster(c, key, true)
		return
	end
	if inside(c) >= MEMBERS_MAX then
		no("f")
		return
	end
	if c.key and pass:lower() == c.key then
		here("a")
		letIn(c, key, name)
		ns.Log("clan: %s came in with the code", name)
		ns.Print(string.format(L.CLAN_CAME_CODE, name))
		status("ok", string.format(L.CLAN_ST_CAME, name))
		return
	end
	if not ns.opt.share then
		no("o")
		return
	end
	if refusedAt[key] and t - refusedAt[key] < REFUSED_FOR then
		no("n")
		return
	end
	here("w")
	if prompting[key] then
		return
	end
	prompting[key] = true
	local question
	question = {
		title = L.CLAN_KNOCK_TITLE,
		body = string.format(L.CLAN_KNOCK, name, c.name),
		yes = L.CLAN_KNOCK_YES, no = L.PROMPT_NO, timeout = ANSWER_WAIT - 30,
		onYes = function()
			prompting[key] = nil
			local now = clan()
			if not (now and now.id == c.id and me(now)) then
				return
			end
			if not isIn(now, key) and inside(now) >= MEMBERS_MAX then
				no("f")
				status("bad", string.format(L.CLAN_ST_FULL, MEMBERS_MAX))
				return
			end
			here("a")
			letIn(now, key, name)
			ns.Print(string.format(L.CLAN_CAME, name))
			status("ok", string.format(L.CLAN_ST_CAME, name))
		end,
		onNo = function()
			prompting[key] = nil
			if question.late then
				return -- nobody at the keyboard is not a "no": he asks again later
			end
			refusedAt[key] = GetTime()
			no("n")
		end,
	}
	Kit.Ask(question)
end

-- words that never get "not one of us" back
local QUIET = { X = true, O = true, Y = true, N = true, G = true, J = true, Q = true, R = true, P = true }

local function onMessage(text, sender)
	local kind, clanID, rest = text:match("^C([A-Z]):(" .. HEX .. "+):?(.*)$")
	if not kind or #clanID < 6 or #clanID > 16 then
		return
	end
	clanID = clanID:lower()
	local name = Net.Sender(sender)
	local key = name and ns.Key(name)
	if not key or key == ns.myKey or not ns.myKey then
		return
	end
	if kind == "I" then
		onInvite(sender, name, key, clanID, rest)
		return
	end
	if kind == "J" then
		onKnock(sender, name, key, clanID, rest)
		return
	end
	if (kind == "Q" or kind == "R" or kind == "X") and onKnockAnswer(kind, key, name, clanID, rest) then
		return
	end
	local c = clan()
	if not (c and c.id == clanID and me(c)) then
		if joining and joining.id == clanID then
			if kind == "B" and key == joining.from then
				onPiece(key, clanID, rest) -- the roster we are waiting for
			end
		elseif not QUIET[kind] then
			local w = wish()
			if w and w.clan == clanID then
				-- the clan we asked for talks to us as to one of its own: somebody let us in while
				-- we were away. No "I am not one of you": we ask for the roster instead.
				if not knock or GetTime() - knock.at > 60 then
					knockNow()
				end
			else
				tellOut(sender, key, "CX:" .. clanID)
			end
		end
		return
	end
	if kind == "Y" or kind == "N" then
		onAnswer(c, key, name, kind, rest)
		return
	end
	local m = c.members[key]
	if not m then
		return -- a stranger
	end
	if m.state ~= "in" then
		if not QUIET[kind] then
			tellOut(sender, key, "CO:" .. clanID .. ":" .. m.at)
		end
		return
	end
	if kind == "G" then
		has[key] = nil
		if online[key] then
			online[key] = nil
			ns.Fire("CLAN_CHANGED")
		end
		return
	end
	if not isOnline(key) then
		online[key] = GetTime()
		if ns.opt.clanOnline then
			ns.Print(string.format(L.CLAN_ONLINE, callName(c, key)))
		end
		ns.Fire("CLAN_CHANGED")
	end
	online[key] = GetTime()
	if kind == "H" then
		onHello(c, key, m, rest)
	elseif kind == "D" then
		onDigest(c, key, rest)
	elseif kind == "W" then
		onWant(c, key, rest)
	elseif kind == "E" then
		local owner = tags[rest:lower()]
		if owner and pending[owner] and pending[owner].to == key then
			pending[owner] = nil
		end
	elseif kind == "B" then
		onPiece(key, clanID, rest)
	elseif kind == "K" then
		onKill(c, key, m, rest)
	elseif kind == "V" then
		ns.HeardVersion(rest)
	elseif kind == "P" then
		local at, pass = rest:match("^([0-9]+):(" .. HEX8 .. ")$")
		if at then
			takeKey(c, pass, at)
		end
	elseif kind == "O" then
		local at = tonumber(rest)
		local mine = c.members[ns.myKey]
		if at and mine.at <= at then
			mine.state, mine.at = "out", math.floor(at)
			iAmOut(c, L.CLAN_KICKED)
		end
	elseif kind == "X" then
		m.state, m.at = "out", math.max(stamp(), m.at + 1)
		memberOut(c, key)
		feed(c, "left", m.name)
		spread(c)
		reconcile()
	end
end

Net.Listen(onMessage)

-- What the player does ----------------------------------------------------------------------------

-- The clan of the account: nil, or { id, name, ... } to read from.
function Clan.Get()
	return clan()
end

-- True while this character is a member.
function Clan.Active()
	return me(clan()) ~= nil
end

-- True when that player is a member of our clan.
function Clan.Has(key)
	local c = clan()
	return c ~= nil and isIn(c, key)
end

function Clan.Leader()
	local c = clan()
	return c and eldest(c) or nil
end

-- True when the player at this keyboard leads the clan: with whichever character of his.
function Clan.Leading()
	local c = clan()
	return me(c) ~= nil and c.chars[eldest(c)] == true
end

-- Who of the clan paid this player back and how often: { { name, n, me } }, the busiest first,
-- and the sum. nil when nobody but this account has. A count is the member's own, told with
-- his list, so it is right whoever was in the game when he made the kill; a member who leaves
-- the clan takes his count with him.
function Clan.Paybacks(entry)
	local c = clan()
	if not me(c) then
		return nil
	end
	local head = players(c)
	local byPlayer = {}
	local function count(owner, n)
		if n > 0 then
			local first = head[owner] or owner
			byPlayer[first] = math.max(byPlayer[first] or 0, n) -- one list for a player
		end
	end
	-- those who have him as their own enemy: reconcile() has found the entry for their record
	local holder = {}
	for _, who in ipairs(held[entry] or {}) do
		holder[who.key] = true
		count(who.key, who.revenge)
	end
	for owner, list in pairs(c.lists) do
		if isIn(c, owner) and not c.chars[owner] and not holder[owner] then
			local rec, paid = list.records[entry.key], list.paid[entry.key]
			count(owner, rec and rec.revenge or paid and paid.n or 0)
		end
	end
	local out, sum = {}, 0
	for first, n in pairs(byPlayer) do
		out[#out + 1] = { key = first, name = c.members[first].name, n = n }
		sum = sum + n
	end
	if #out == 0 then
		return nil
	end
	local mine = entry.revenge or 0
	if mine > 0 then
		out[#out + 1] = { key = ns.myKey, name = ns.myName, n = mine, me = true }
		sum = sum + mine
	end
	table.sort(out, function(a, b)
		if a.n ~= b.n then
			return a.n > b.n
		end
		if a.me ~= b.me then
			return a.me == true
		end
		return a.key < b.key
	end)
	return out, sum
end

-- The players of the clan, those in the game first, then by name. A player is all the
-- characters he has in it, under the name of the first:
-- { key, name, chars = { names of the others }, online, as (the character he is in the game with,
--   when it is not the first), me, mine, leader, count, list (the key his list is kept under), muted,
--   paid (how often he paid somebody back, all in all) }.
function Clan.Members()
	local c = clan()
	local list = {}
	if not c then
		return list
	end
	local leader = eldest(c)
	local head = players(c)
	local byHead = {}
	for key, m in pairs(c.members) do
		if m.state == "in" then
			local first = head[key]
			local player = byHead[first]
			if not player then
				player = {
					key = first, name = c.members[first].name, chars = {}, online = false, me = false, mine = false,
					leader = false, count = 0, list = first, muted = false, paid = 0,
				}
				byHead[first] = player
				list[#list + 1] = player
			end
			if key ~= first then
				player.chars[#player.chars + 1] = m.name
			end
			if key == ns.myKey or isOnline(key) then
				player.online = true
				if key ~= first and (key == ns.myKey or not player.as) then
					player.as = m.name
				end
			end
			player.me = player.me or key == ns.myKey
			player.mine = player.mine or c.chars[key] == true
			player.leader = player.leader or key == leader
			player.muted = player.muted or c.muted[key] == true
			local theirs = c.lists[key]
			if theirs then
				local count, paid = 0, 0
				for _, rec in pairs(theirs.records) do
					count = count + 1
					paid = paid + rec.revenge
				end
				for _, rec in pairs(theirs.paid) do
					paid = paid + rec.n
				end
				if count >= player.count then
					player.count, player.list = count, key
				end
				player.paid = math.max(player.paid, paid)
			end
		end
	end
	for _, player in ipairs(list) do
		table.sort(player.chars)
	end
	table.sort(list, function(a, b)
		if a.online ~= b.online then
			return a.online
		end
		return a.key < b.key
	end)
	return list
end

-- The last things that happened, the newest first: { at, kind, who, whom }.
function Clan.Feed()
	local c = clan()
	local list = {}
	if c then
		for i = #c.feed, 1, -1 do
			list[#list + 1] = c.feed[i]
		end
	end
	return list
end

-- Makes a clan with this character as its first member. True, or nil when it could not be made
-- (the tab says why).
function Clan.Create(name)
	name = plain(name, NAME_MAX)
	if clan() then
		status("bad", L.CLAN_ST_HAVE)
		return nil
	elseif not name or #name < 2 then
		status("bad", L.CLAN_ST_NAME)
		return nil
	elseif not ns.myKey then
		return nil
	end
	local t = stamp()
	local c = {
		id = string.format("%05x%05x", math.random(0, 0xfffff), math.random(0, 0xfffff)),
		name = name, founded = t, share = true,
		members = { [ns.myKey] = { name = ns.myName, state = "in", at = t, joined = t } },
		lists = {}, chars = { [ns.myKey] = true }, hidden = {}, muted = {}, feed = {},
	}
	newKey(c)
	ns.db.clan = c
	ns.db.clanWish, knock = nil, nil
	resetSession()
	retag(c)
	feed(c, "made", ns.myName)
	ns.Print(string.format(L.CLAN_MADE, name))
	ns.Log("clan: made %s", c.id)
	publish()
	status("ok", L.CLAN_ST_MADE)
	return true
end

-- Calls a player into the clan. He gets a question and decides himself.
function Clan.Invite(name)
	local c = clan()
	if not me(c) then
		return nil
	end
	name = ns.CleanName(name)
	local key = name and ns.Key(name)
	local inside = 0
	for _, m in pairs(c.members) do
		if m.state == "in" then
			inside = inside + 1
		end
	end
	if not name then
		status("bad", L.CLAN_ST_BADNAME)
	elseif key == ns.myKey then
		status("bad", L.SHARE_ST_SELF)
	elseif isIn(c, key) then
		status("bad", string.format(L.CLAN_ST_MEMBER, c.members[key].name))
	elseif inside >= MEMBERS_MAX then
		status("bad", string.format(L.CLAN_ST_FULL, MEMBERS_MAX))
	else
		local invite = { id = newID(), at = GetTime(), name = name }
		invites[key] = invite
		Net.Send(name, "CI:" .. c.id .. ":" .. invite.id .. ":" .. Share.Encode(c.name) .. ":" .. inside)
		status("busy", string.format(L.CLAN_ST_CALLED, name))
		ns.After(ANSWER_WAIT, "clan", function()
			if invites[key] == invite then
				status("bad", string.format(L.SHARE_ST_TIMEOUT, name))
			end
		end)
		return true
	end
	return nil
end

-- The clan as a code to pass on: its id, the key that lets in without a question, its name and
-- a few members to ask, this character first and then those who are in the longest.
-- nil when this character is not a member.
function Clan.Code()
	local c = clan()
	if not me(c) then
		return nil
	end
	local rest = {}
	for key, m in pairs(c.members) do
		if m.state == "in" and key ~= ns.myKey then
			rest[#rest + 1] = { key = key, m = m }
		end
	end
	table.sort(rest, function(a, b)
		if a.m.joined ~= b.m.joined then
			return a.m.joined < b.m.joined
		end
		return a.key < b.key
	end)
	local doors = { ns.myName }
	for i = 1, math.min(#rest, DOORS_MAX - 1) do
		doors[#doors + 1] = rest[i].m.name
	end
	return Share.Pack("C\t" .. c.id .. "\t" .. (c.key or "0") .. "\t" .. c.name .. "\n" .. table.concat(doors, "\n"), "C")
end

-- True when the code lets in without a question (this member knows the key).
function Clan.CodeOpens()
	local c = clan()
	return c ~= nil and c.key ~= nil
end

-- A new key: the codes given out before no longer let in by themselves. Only the one who leads.
function Clan.NewCode()
	local c = clan()
	if not Clan.Leading() then
		return nil
	end
	newKey(c)
	for key, m in pairs(c.members) do
		if m.state == "in" and key ~= ns.myKey and isOnline(key) then
			passKey(c, key)
		end
	end
	ns.Log("clan: a new key for the code")
	status("ok", L.CLAN_ST_NEWCODE)
	return true
end

-- What this character has asked for: nil, or { name = the clan's name when it is known,
-- door = the first member that is asked, waiting = true while a member is deciding }.
function Clan.Wish()
	local w = wish()
	return w and { name = w.name, door = w.doors[1], waiting = knock ~= nil and knock.waiting ~= nil } or nil
end

-- True while this character is on its way into the clan of its account by itself.
function Clan.ComingIn()
	local w = wish()
	return w ~= nil and w.own == true
end

-- Asks to be let into a clan. text: the clan's code, or the name of a player who is a member.
-- True when the wish is on its way; nil when there is nothing to ask (the tab says why).
function Clan.Join(text)
	local c = clan()
	if me(c) or not ns.myKey then
		return nil
	end
	local function bad(line)
		status("bad", line, "join")
		return nil
	end
	text = type(text) == "string" and ns.Trim(text) or ""
	local w
	if text == "" then
		return bad(L.CLAN_ST_WISH_EMPTY)
	elseif text:find("^!G") then
		local payload, why = Share.Unpack(text, "C")
		if not payload then
			return bad((why == "CODE_OTHER" and L.CLAN_ST_CODE_LIST) or (why == "CODE_NEWER" and L.CODE_NEWER) or L.CLAN_ST_CODE_BAD)
		end
		local lines = {}
		for line in (payload .. "\n"):gmatch("(.-)\n") do
			lines[#lines + 1] = Share.Fields(line)
			if #lines > DOORS_MAX + 6 then
				break
			end
		end
		local head = lines[1]
		local id = head[1] == "C" and type(head[2]) == "string" and head[2]:lower() or ""
		local name = plain(head[4], NAME_MAX)
		if not id:find("^[0-9a-f]+$") or #id < 6 or #id > 16 or id == ANY or not name then
			return bad(L.CLAN_ST_CODE_BAD)
		end
		local doors, known = {}, {}
		for i = 2, #lines do
			local door = Net.Name(lines[i][1])
			local doorKey = door and ns.Key(door)
			if doorKey and doorKey ~= ns.myKey and not known[doorKey] and #doors < DOORS_MAX then
				known[doorKey] = true
				doors[#doors + 1] = door
			end
		end
		if #doors == 0 then
			return bad(L.CLAN_ST_CODE_NOBODY)
		elseif c and c.id ~= id then
			return bad(L.CLAN_ST_HAVE_OTHER)
		end
		local key = type(head[3]) == "string" and head[3]:find("^" .. HEX8 .. "$") and head[3]:lower() or nil
		w = { clan = id, key = key, name = name, code = true, doors = doors }
	else
		local name = ns.CleanName(text)
		if not name then
			return bad(L.CLAN_ST_WISH_BAD)
		elseif ns.Key(name) == ns.myKey then
			return bad(L.SHARE_ST_SELF)
		end
		w = { doors = { name } }
	end
	w.char, w.at = ns.myKey, stamp()
	ns.db.clanWish = w
	ns.Log("clan: asking to be let in, %s", w.code and "with a code" or "by a name")
	knockNow()
	return true
end

-- Takes the wish to join back.
function Clan.Unwish()
	if wish() then
		endWish("idle", nil)
	end
end

-- Puts a member out. Only the one who leads can.
-- Puts a player out, with every character he has in the clan.
function Clan.Kick(key)
	local c = clan()
	local m = c and c.members[key]
	if not (Clan.Leading() and m and m.state == "in") or c.chars[key] then
		return nil
	end
	local name = c.members[players(c)[key]].name
	local tell = {}
	for _, other in ipairs(sameplayer(c, key)) do
		local record = c.members[other]
		record.state, record.at = "out", math.max(stamp(), record.at + 1)
		if isOnline(other) then
			tell[#tell + 1] = record.name
		end
		memberOut(c, other)
	end
	feed(c, "kicked", name)
	for _, target in ipairs(tell) do
		sendCode(c, target, rosterText(c)) -- so that he knows at once
	end
	spread(c)
	ns.Print(string.format(L.CLAN_KICKED_HIM, name))
	reconcile()
	return true
end

-- The player leaves the clan: this character and every other of the account.
function Clan.Leave()
	local c = clan()
	if not me(c) then
		return nil
	end
	for key in pairs(c.chars) do
		local m = c.members[key]
		if m and m.state == "in" then
			m.state, m.at = "out", math.max(stamp(), m.at + 1)
		end
	end
	spread(c)
	iAmOut(c, L.CLAN_LEFT)
	return true
end

function Clan.Sharing()
	local c = clan()
	return c ~= nil and c.share
end

-- Whether our own entries go to the clan.
function Clan.SetSharing(on)
	local c = clan()
	if c then
		c.share = on and true or false
		publish()
	end
end

-- The enemies of a member we do not want to see are kept off our list.
function Clan.SetMuted(key, on)
	local c = clan()
	if c and isIn(c, key) and not c.chars[key] then
		for _, other in ipairs(sameplayer(c, key)) do
			c.muted[other] = on and true or nil
		end
		reconcile()
	end
end

-- For /gay debug: nil without a clan.
function Clan.Line()
	local c = clan()
	if not c or not me(c) then
		local w = wish()
		if w then
			return string.format("clan: asking to be let in (%s, %d to ask, %s); messages sent %d, refused %d, waiting %d, heard %d",
				w.code and "with a code" or "by a name", #w.doors,
				(joining and "the roster is coming") or (knock and (knock.waiting and "a member is deciding" or "asked this session")) or "not asked yet",
				Net.sent, Net.refused, Net.Waiting(), Net.heard)
		end
	end
	if not c then
		return nil
	end
	local members, inGame, lists = 0, 0, 0
	for key, m in pairs(c.members) do
		if m.state == "in" then
			members = members + 1
			if key ~= ns.myKey and isOnline(key) then
				inGame = inGame + 1
			end
		end
	end
	for _ in pairs(c.lists) do
		lists = lists + 1
	end
	return string.format("clan: %s members %d (in the game %d), lists %d, enemies %d; messages sent %d, refused %d, waiting %d, heard %d",
		me(c) and "a member," or "this character is not a member,", members, inGame, lists, Clan.Count(), Net.sent, Net.refused, Net.Waiting(), Net.heard)
end

-- Things that happen ----------------------------------------------------------------------------------

ns.On("READY", function()
	checkSaved()
	checkWish()
	local c = clan()
	if c then
		retag(c)
	end
	reconcile()
end)

-- Every member hears that we are here; who is in the game says so too.
local function helloAll()
	local c = clan()
	if not me(c) then
		return
	end
	for key, m in pairs(c.members) do
		if m.state == "in" and key ~= ns.myKey and not c.chars[key] then
			greet(c, key) -- a character of this account is not in the game while this one is
		end
	end
end

local function beat()
	local c = clan()
	local t = GetTime()
	for slot, job in pairs(incoming) do
		if t - job.at > STALL then
			incoming[slot] = nil
		end
	end
	for owner, p in pairs(pending) do
		if t - p.at > STALL then
			pending[owner] = nil
		end
	end
	if not me(c) then
		-- a wish to join: asked again, unless a member is deciding about it right now
		if wish() and not joining and not (knock and knock.waiting and t - knock.at < ANSWER_WAIT) then
			knockNow()
		end
		return
	end
	local line = hello(c, 0)
	local changed = false
	for key, m in pairs(c.members) do
		if online[key] and not isOnline(key) then
			online[key] = nil -- not a word for too long: gone without saying so
			changed = true
		elseif m.state == "in" and key ~= ns.myKey and isOnline(key) then
			Net.Send(m.name, line)
		end
	end
	if changed then
		ns.Fire("CLAN_CHANGED")
	end
end

ns.On("LOGIN", function()
	local c = clan()
	if c and ns.myKey then
		if isIn(c, ns.myKey) then
			c.chars[ns.myKey] = true
		else
			c.chars[ns.myKey] = nil
		end
		for key in pairs(c.chars) do
			if not isIn(c, key) then
				c.chars[key] = nil
			end
		end
		if not voice(c) then
			ns.db.clan = nil -- no character of the account is a member any more
		elseif me(c) then
			ns.db.clanWish = nil
			if not c.key and c.chars[eldest(c)] then
				newKey(c) -- a clan made before its code had a key
			end
			local first, mine = voice(c), c.members[ns.myKey]
			if first ~= ns.myKey and not mine.of then
				mine.of = c.members[first].name -- called in before the clan knew of a player's characters
			end
		elseif not c.members[ns.myKey] then
			-- the account is in the clan and this character has never been: it comes in by itself
			local doors = ownDoors(c)
			if #doors == 0 then
				-- nobody but this account in the clan: nobody's yes is needed
				local first = c.members[voice(c)]
				local t = math.max(stamp(), first.joined + 1) -- the first character stays the first
				c.members[ns.myKey] = { name = ns.myName, state = "in", at = t, joined = t, of = first.name }
				c.chars[ns.myKey] = true
				retag(c)
				ns.Log("clan: this character is in %s with the account", c.id)
			elseif not wish() then
				ns.db.clanWish = {
					char = ns.myKey, at = stamp(), clan = c.id, key = c.key, name = c.name, code = c.key ~= nil or nil,
					own = true, doors = doors,
				}
				ns.Log("clan: asking to be let in, as a character of the account")
			end
		end
		reconcile()
	end
	ns.After(HELLO_AFTER, "clan", function()
		publish()
		helloAll()
		knockNow()
	end)
	C_Timer.NewTicker(BEAT, ns.Guard("clan", beat))
end)

ns.On("LIST_CHANGED", publishSoon)

ns.On("REMOVED", function(entry)
	local c = clan()
	if c and held[entry] then
		c.hidden[entry.key] = true -- taken off by hand: the clan does not bring him back
		held[entry] = nil
	end
end)

-- We have just killed somebody from the list: the clan hears of it.
ns.On("REVENGE", function(entry)
	local c = clan()
	if not me(c) then
		return
	end
	feed(c, "kill", ns.myName, entry.name)
	tell(c, "CK:" .. c.id .. ":" .. Share.Encode(entry.name) .. ":" .. (entry.guid or ""))
	ns.Fire("CLAN_CHANGED")
end)

ns.On("PLAYER_GONE", function(key, name)
	local changed = online[key] ~= nil
	online[key], sentRoster[key], sentDigest[key], has[key] = nil, nil, nil, nil
	for owner, p in pairs(pending) do
		if p.to == key then
			pending[owner] = nil
		end
	end
	if invites[key] then
		local invite = invites[key]
		invites[key] = nil
		status("bad", string.format(L.SHARE_ST_OFFLINE, invite.name))
	elseif changed then
		ns.Fire("CLAN_CHANGED")
	end
	-- a member we asked to let us in is not in the game: when none of them is, the tab says so
	local w = wish()
	if w and knock and not joining then
		local left = 0
		for _, door in ipairs(w.doors) do
			local doorKey = ns.Key(door)
			if doorKey == key then
				knock.heard[doorKey] = "gone"
				if knock.waiting == key then
					knock.waiting = nil
				end
			end
			if not knock.heard[doorKey] then
				left = left + 1
			end
		end
		if left == 0 and not knock.waiting and not knock.refused then
			status("idle", waitingLine(w), "join")
		end
	end
end)

-- The game did not take a message for a player, and it is neither its speed limit nor "he is
-- not online". A call or a request to be let in that waits for his answer says so with the
-- game's answer in it; the request stays and is asked again later like any other.
ns.On("NET_REFUSED", function(key, name, answer)
	if invites[key] then
		invites[key] = nil
		status("bad", string.format(L.CLAN_ST_REFUSED, answer))
	end
	local w = wish()
	if w and knock and not joining and not knock.heard[key] then
		for _, door in ipairs(w.doors) do
			if ns.Key(door) == key then
				knock.heard[key], knock.refused = "refused", true
				status("bad", string.format(L.CLAN_ST_REFUSED, answer), "join")
				break
			end
		end
	end
end)

ns.Event("PLAYER_LOGOUT", function()
	local c = clan()
	if not me(c) then
		return
	end
	for key, m in pairs(c.members) do
		if m.state == "in" and key ~= ns.myKey and isOnline(key) then
			Net.Whisper(m.name, "CG:" .. c.id)
		end
	end
end)
