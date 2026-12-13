-- Gay List: the clan. A group of players made inside the addon, nothing to do with the guilds of
-- the game. Everybody's own entries go to everybody, and a payback by one is told to all.
--
-- The addons talk by hidden whispers (Net.lua) and nobody else carries anything: a member hears
-- from the others while they are in the game together, and any of them passes on what he holds
-- of those who are not.
--   * the roster: one record per member with the time of its last change, the later one wins;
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
local JOIN_WAIT = 150 -- seconds the roster may take after our yes
local REFUSED_FOR = 60 -- seconds a player who was told "no" is not asked about again
local PUBLISH_AFTER = 2 -- seconds after a change of the list before the clan hears of it

local HEX = "[0-9a-fA-F]"
local HEX8 = HEX:rep(8)

local online = {} -- member key -> GetTime() of his last word
local sentRoster = {} -- member key -> checksum of the roster we sent him last
local sentDigest = {} -- member key -> checksum of the lists we told him of last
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

Clan.status = { text = nil, kind = "idle" } -- for the tab; kind: idle, busy, ok, bad

local function status(kind, text)
	Clan.status.kind, Clan.status.text = kind, text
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

local function newList()
	return { rev = 0, base = 0, records = {}, gone = {} }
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
	for _, field in ipairs({ "lists", "chars", "hidden", "muted", "feed" }) do
		c[field] = type(c[field]) == "table" and c[field] or {}
	end
	for key, m in pairs(c.members) do
		if type(key) ~= "string" or type(m) ~= "table" or type(m.name) ~= "string"
			or (m.state ~= "in" and m.state ~= "out") or type(m.at) ~= "number" then
			c.members[key] = nil
		else
			m.joined = type(m.joined) == "number" and m.joined or m.at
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
		end
	end
	for i = #c.feed, 1, -1 do
		if type(c.feed[i]) ~= "table" or type(c.feed[i].at) ~= "number" then
			table.remove(c.feed, i)
		end
	end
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

-- The first note somebody of the clan wrote about him, and who wrote it.
function Clan.Note(entry)
	for _, holder in ipairs(held[entry] or {}) do
		if holder.note and holder.note ~= "" then
			return holder.note, holder.name
		end
	end
	return nil
end

-- How many players the clan has brought to our list.
function Clan.Count()
	local n = 0
	for _ in pairs(held) do
		n = n + 1
	end
	return n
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
	local rev, changed = list.rev + 1, false
	for key, rec in pairs(want) do
		local old = list.records[key]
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
	if changed then
		list.rev = rev
		prune(list)
		announce(c, owner)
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

-- Long texts --------------------------------------------------------------------------------------

local function sendCode(c, target, payload, long)
	local code = Share.Pack(payload)
	local id = newID()
	local total = math.ceil(#code / PIECE)
	for i = 1, total do
		Net.Send(target, "CB:" .. c.id .. ":" .. id .. ":" .. i .. ":" .. total .. ":" .. code:sub((i - 1) * PIECE + 1, i * PIECE), long)
	end
end

local function rosterSum(c)
	local lines = {}
	for key, m in pairs(c.members) do
		lines[#lines + 1] = key .. "|" .. m.state .. "|" .. m.at .. "|" .. m.joined
	end
	table.sort(lines)
	return Share.Sum(table.concat(lines, "\n"))
end

-- The checksum of the lists we hold, and the pairs "tag-rev" it is made of.
local function listsSum(c)
	local pairs_ = {}
	for key, list in pairs(c.lists) do
		if isIn(c, key) and list.rev > 0 then
			pairs_[#pairs_ + 1] = tag(key) .. "-" .. list.rev
		end
	end
	table.sort(pairs_)
	return Share.Sum(table.concat(pairs_, ".")), pairs_
end

-- The roster as a text: the clan's name and age, then a line for every record.
local function rosterText(c)
	local lines = { "R\t" .. c.name .. "\t" .. c.founded }
	for _, m in pairs(c.members) do
		lines[#lines + 1] = m.name .. "\t" .. (m.state == "in" and "i" or "o") .. "\t" .. m.at .. "\t" .. m.joined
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
	local whole = from < list.base -- he is too far behind for the changes one by one
	local lines = { table.concat({ "L", m.name, list.rev, whole and 1 or 0, list.base, from }, "\t") }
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
	sendCode(c, target, table.concat(lines, "\n"), true)
end

-- Asks a member for somebody's list, unless it is on its way already.
local function want(c, owner, from, rev)
	local p = pending[owner]
	local t = GetTime()
	if p and t - p.at < WANT_WAIT and p.rev >= rev then
		return
	end
	pending[owner] = { to = from, rev = rev, at = t }
	local list = c.lists[owner]
	Net.Send(c.members[from].name, "CW:" .. c.id .. ":" .. tag(owner) .. ":" .. (list and list.rev or 0))
end

-- Leaving and being left ------------------------------------------------------------------------

local function resetSession()
	online, sentRoster, sentDigest, helloAt = {}, {}, {}, {}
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
	online[key], sentRoster[key], sentDigest[key] = nil, nil, nil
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
			theirs[#theirs + 1] = key .. "|" .. state .. "|" .. at .. "|" .. joined
			local old = c.members[key]
			local newer = not old or at > old.at or (at == old.at and state == "out" and old.state == "in")
			local comes = state == "in" and not (old and old.state == "in")
			if newer and not (comes and inside >= MEMBERS_MAX) then
				c.members[key] = { name = name, state = state, at = at, joined = joined }
				changed = true
				if comes then
					inside = inside + 1
					new[#new + 1] = key
					if key ~= ns.myKey then
						feed(c, "join", name)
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

local function greet(c, key)
	sentRoster[key], sentDigest[key] = nil, nil
	Net.Send(c.members[key].name, hello(c, 1))
end

-- This character has just become one of the clan.
local function joined(c)
	joining = nil
	c.chars[ns.myKey] = true
	ns.Print(string.format(L.CLAN_JOINED, c.name))
	ns.Log("clan: joined %s", c.id)
	feed(c, "join", ns.myName)
	publish()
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
	local p = pending[owner]
	if p and p.to == senderKey then
		pending[owner] = nil
	end
	if not isIn(c, owner) or c.chars[owner] then
		return -- no such member, or the list is our own
	end
	local list = c.lists[owner]
	if list and rev <= list.rev then
		return
	end
	if not whole and from > (list and list.rev or 0) then
		return -- changes after a number we are not at (any more): the next question brings the right ones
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
				end
			elseif f[1] == "-" then
				local name = Net.Name(f[3])
				local key = name and ns.Key(name)
				if key then
					if list.records[key] then
						count = count - 1
					end
					list.records[key] = nil
					list.gone[key] = seq
				end
			end
		end
	end
	list.rev = rev
	prune(list)
	ns.Log("clan: list of %s at %d, %d entries", ownerName, rev, count)
	local fresh = reconcile()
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
		if #lines > ENTRIES_MAX + GONE_MAX + 10 then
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
	ns.Print(string.format(L.CLAN_CAME, name))
	status("ok", string.format(L.CLAN_ST_CAME, name))
	reconcile()
end

-- Words of the members ------------------------------------------------------------------------------

local function onHello(c, key, m, rest)
	local answer, roster, lists = rest:match("^([01]):(" .. HEX8 .. "):(" .. HEX8 .. ")$")
	if not answer then
		return
	end
	if answer == "1" then
		sentRoster[key], sentDigest[key] = nil, nil -- he has just come in: what he was told before does not count
		if not helloAt[key] or GetTime() - helloAt[key] > 5 then
			helloAt[key] = GetTime()
			Net.Send(m.name, hello(c, 0))
		end
	end
	if roster:lower() ~= rosterSum(c) then
		pushRoster(c, key)
	end
	local sum, pairs_ = listsSum(c)
	if lists:lower() ~= sum and sentDigest[key] ~= sum then
		sentDigest[key] = sum
		for i = 1, #pairs_, 14 do
			Net.Send(m.name, "CD:" .. c.id .. ":" .. table.concat(pairs_, ".", i, math.min(i + 13, #pairs_)))
		end
	end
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
	ns.Log("clan: our list starts again at %d", rev)
	announce(c, owner)
end

local function onDigest(c, key, rest)
	local seen = 0
	for memberTag, rev in rest:gmatch("(" .. HEX8 .. ")%-([0-9]+)") do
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
	if entry then
		entry.avenged = (entry.avenged or 0) + 1
		entry.avengedBy, entry.avengedAt = m.name, time()
		name = entry.name
	end
	feed(c, "kill", m.name, name)
	ns.Log("clan: %s paid back %s%s", m.name, name, mine and " for us" or "")
	if mine and ns.opt.clanToast then
		Clan.Toast(L.CLAN_TOAST_TITLE, string.format(L.CLAN_PUNISHED, m.name, colored(entry, name)))
	end
	if ns.opt.clanChat then
		ns.Print(string.format(mine and L.CLAN_PUNISHED_MINE or L.CLAN_PUNISHED, m.name, colored(entry, name)))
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

local QUIET = { X = true, O = true, Y = true, N = true, G = true } -- words that never get "not one of us" back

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
	local c = clan()
	if not (c and c.id == clanID and me(c)) then
		if joining and joining.id == clanID then
			if kind == "B" and key == joining.from then
				onPiece(key, clanID, rest) -- the roster we are waiting for
			end
		elseif not QUIET[kind] then
			tellOut(sender, key, "CX:" .. clanID)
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
		if online[key] then
			online[key] = nil
			ns.Fire("CLAN_CHANGED")
		end
		return
	end
	if not isOnline(key) then
		online[key] = GetTime()
		if ns.opt.clanOnline then
			ns.Print(string.format(L.CLAN_ONLINE, m.name))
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

-- The members in the game first, then by name: { key, name, online, me, leader, count, muted }.
function Clan.Members()
	local c = clan()
	local list = {}
	if not c then
		return list
	end
	local leader = eldest(c)
	for key, m in pairs(c.members) do
		if m.state == "in" then
			local count = 0
			local theirs = c.lists[c.chars[key] and voice(c) or key]
			if theirs then
				for _ in pairs(theirs.records) do
					count = count + 1
				end
			end
			list[#list + 1] = {
				key = key, name = m.name, me = key == ns.myKey, leader = key == leader, count = count,
				online = key == ns.myKey or isOnline(key), muted = c.muted[key] == true, mine = c.chars[key] == true,
			}
		end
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
	ns.db.clan = c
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
	elseif Net.Restricted() then
		status("bad", L.CLAN_ST_RESTRICTED)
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

-- Puts a member out. Only the one who leads can.
function Clan.Kick(key)
	local c = clan()
	local m = c and c.members[key]
	if not (me(c) and m and m.state == "in") or key == ns.myKey or eldest(c) ~= ns.myKey then
		return nil
	end
	m.state, m.at = "out", math.max(stamp(), m.at + 1)
	local wasOnline = isOnline(key)
	memberOut(c, key)
	feed(c, "kicked", m.name)
	if wasOnline then
		sendCode(c, m.name, rosterText(c)) -- so that he knows at once
	end
	spread(c)
	ns.Print(string.format(L.CLAN_KICKED_HIM, m.name))
	reconcile()
	return true
end

-- This character leaves the clan.
function Clan.Leave()
	local c = clan()
	local mine = me(c)
	if not mine then
		return nil
	end
	mine.state, mine.at = "out", math.max(stamp(), mine.at + 1)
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
	if c and c.members[key] and key ~= ns.myKey then
		c.muted[key] = on and true or nil
		reconcile()
	end
end

-- For /gay debug: nil without a clan.
function Clan.Line()
	local c = clan()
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
	return string.format("clan: %s members %d (in the game %d), lists %d, enemies %d; messages sent %d, refused %d, waiting %d",
		me(c) and "a member," or "this character is not a member,", members, inGame, lists, Clan.Count(), Net.sent, Net.refused, Net.Waiting())
end

-- Things that happen ----------------------------------------------------------------------------------

ns.On("READY", function()
	checkSaved()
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
		if m.state == "in" and key ~= ns.myKey then
			greet(c, key)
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
		end
		reconcile()
	end
	ns.After(HELLO_AFTER, "clan", function()
		publish()
		helloAll()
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
	online[key], sentRoster[key], sentDigest[key] = nil, nil, nil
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
