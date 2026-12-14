-- Gay List: trading lists with friends. Two ways, one format:
--   * a code: plain text that travels through any chat outside the game;
--   * a direct transfer to a player who has the addon, by hidden addon whispers: an offer, the
--     friend's yes, then the same code in pieces.
-- Only our own entries are sent. What comes in is kept apart (entry.from) and can be removed as
-- a whole. Nothing is added without a yes from the player, and every field of somebody else's
-- data is checked and cut to size before it is kept.

local ADDON, ns = ...
local L, R, Kit, Net = ns.L, ns.R, ns.Kit, ns.Net
local C = Kit.C

local Share = {}
ns.Share = Share

local FORMAT = 1 -- the number in the code's mark; a newer one is refused with "update the addon"
local PIECE = 220 -- characters of the code in one addon message (the game's limit is 255 bytes)
local MAX_ENTRIES = 500
local ANSWER_WAIT = 180 -- seconds for the friend to answer: addon messages can be slow on this realm
local STALL = 90 -- seconds without a piece before a transfer is given up
local PUMP = 0.35 -- seconds between pieces
local REFUSED_FOR = 60 -- seconds a player who was told "no" is not asked about again

-- The code -----------------------------------------------------------------------------------
-- "!GL1!" + 8 hex digits of a checksum + the list in base 64 (letters, digits, "-", "_": nothing
-- a chat program would break or reformat). The list: lines of tab-separated fields, the first
-- line is the sender and the number of entries.

local ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
local INDEX = {}
for i = 1, 64 do
	INDEX[ALPHABET:byte(i)] = i - 1
end

local function letter(n)
	return ALPHABET:sub(n + 1, n + 1)
end

local function encode64(data)
	local out = {}
	for i = 1, #data, 3 do
		local a, b, c = data:byte(i, i + 2)
		local n = a * 65536 + (b or 0) * 256 + (c or 0)
		out[#out + 1] = letter(math.floor(n / 262144) % 64) .. letter(math.floor(n / 4096) % 64)
			.. (b and letter(math.floor(n / 64) % 64) or "") .. (c and letter(n % 64) or "")
	end
	return table.concat(out)
end

local function decode64(text)
	local out = {}
	for i = 1, #text, 4 do
		local a, b, c, d = text:byte(i, i + 3)
		local a6, b6, c6, d6 = INDEX[a], b and INDEX[b], c and INDEX[c], d and INDEX[d]
		if not a6 or not b6 or (c and not c6) or (d and not d6) then
			return nil
		end
		local n = a6 * 262144 + b6 * 4096 + (c6 or 0) * 64 + (d6 or 0)
		out[#out + 1] = string.char(math.floor(n / 65536) % 256)
		if c6 then
			out[#out + 1] = string.char(math.floor(n / 256) % 256)
		end
		if d6 then
			out[#out + 1] = string.char(n % 256)
		end
	end
	return table.concat(out)
end

local function checksum(data)
	local a, b = 1, 0
	for i = 1, #data do
		a = (a + data:byte(i)) % 65521
		b = (b + a) % 65521
	end
	return string.format("%04x%04x", b, a)
end

local HEX = "[0-9a-fA-F]"
local plain, playerName = Net.Plain, Net.Name

-- A text as a code, and back. nil and the key of the text that says what is wrong.
-- mark: the letter that says what the code holds, "L" for a list (when left out), "C" for a clan.
function Share.Pack(payload, mark)
	return "!G" .. (mark or "L") .. FORMAT .. "!" .. checksum(payload) .. encode64(payload)
end

function Share.Unpack(code, mark)
	if type(code) ~= "string" then
		return nil, "CODE_BAD"
	end
	code = code:gsub("[ \t\r\n]+", "")
	local kind, version, sum, body = code:match("^!G([A-Z])([0-9]+)!(" .. HEX:rep(8) .. ")([A-Za-z0-9%-_]+)$")
	if not kind then
		return nil, "CODE_BAD"
	end
	if kind ~= (mark or "L") then
		return nil, "CODE_OTHER" -- a code of ours, for another box
	end
	if tonumber(version) > FORMAT then
		return nil, "CODE_NEWER"
	end
	local payload = decode64(body)
	if not payload or checksum(payload) ~= sum:lower() then
		return nil, "CODE_BAD"
	end
	return payload
end

Share.Sum, Share.Encode, Share.Decode = checksum, encode64, decode64

local function ownEntries()
	local own = {}
	for _, entry in pairs(ns.db.players) do
		if ns.IsOwn(entry) then
			own[#own + 1] = entry
		end
	end
	table.sort(own, function(a, b) return a.key < b.key end)
	for i = #own, MAX_ENTRIES + 1, -1 do
		own[i] = nil
	end
	return own
end

Share.Own = ownEntries

-- One player as a line of a list: nine fields with tabs between them. notes: his note goes too.
function Share.Line(entry, notes)
	return table.concat({
		plain(entry.name, 48) or "",
		entry.guid or "",
		entry.class or "",
		entry.raceFile or "",
		plain(entry.race, 30) or "",
		entry.level or "",
		plain(entry.guild, 48) or "",
		entry.kills or 0,
		notes and plain(entry.note, 120) or "",
	}, "\t")
end

function Share.OwnCount()
	return #ownEntries()
end

-- Our own entries as a code. Returns code, number of entries.
function Share.Export()
	local own = ownEntries()
	local lines = { (plain(ns.myName, 48) or "") .. "\t" .. #own }
	for _, entry in ipairs(own) do
		lines[#lines + 1] = Share.Line(entry, ns.opt.shareNotes)
	end
	return Share.Pack(table.concat(lines, "\n")), #own
end

local function fields(line)
	local out = {}
	for field in (line .. "\t"):gmatch("(.-)\t") do
		out[#out + 1] = field
	end
	return out
end

Share.Fields = fields

-- Reads the line of one player: f are its fields, the name is field number at. The info is safe
-- to keep: every field is checked and cut to size. nil when the name is no name, or is our own.
function Share.Read(f, at)
	at = at or 1
	local name = playerName(f[at])
	local key = name and ns.Key(name)
	if not key or key == ns.myKey then
		return nil
	end
	local info = { name = name, key = key }
	local guid = f[at + 1]
	if guid and #guid <= 48 and guid:find("^Player%-[A-Za-z0-9%-]+$") and guid ~= ns.myGUID then
		info.guid = guid
	end
	local class = f[at + 2]
	if class and #class <= 20 and class:find("^[A-Z]+$") then
		info.class = class
		local names = LOCALIZED_CLASS_NAMES_MALE
		info.classLoc = type(names) == "table" and type(names[class]) == "string" and names[class] or nil
	end
	local raceFile = f[at + 3]
	if raceFile and #raceFile <= 30 and raceFile:find("^[A-Za-z]+$") then
		info.raceFile = raceFile
	end
	info.race = plain(f[at + 4], 30)
	local level = tonumber(f[at + 5])
	if level and level >= 1 and level <= 255 then
		info.level = math.floor(level)
	end
	info.guild = plain(f[at + 6], 48)
	info.guildKnown = info.guild ~= nil
	info.kills = Share.Count(f[at + 7])
	info.note = plain(f[at + 8], 120)
	return info
end

-- A counter out of somebody else's data: a whole number from 0 to 9999, 0 for anything else.
function Share.Count(text)
	local n = tonumber(text)
	if not n or n ~= n then -- not a number, or the "not a number" number
		return 0
	end
	return math.floor(Kit.Clamp(n, 0, 9999))
end

-- Reads a code. Returns { from = the sender's name or nil, list = { info } }, or nil and the
-- key of the text that says what is wrong. Every info is safe to keep: checked and cut to size.
function Share.Parse(code)
	local payload, why = Share.Unpack(code)
	if not payload then
		return nil, why
	end
	local parsed = { list = {} }
	local known = {}
	local first = true
	for line in (payload .. "\n"):gmatch("(.-)\n") do
		local f = fields(line)
		if first then
			first = false
			parsed.from = playerName(f[1])
		elseif #parsed.list < MAX_ENTRIES then
			local info = Share.Read(f)
			if info and not known[info.key] then
				known[info.key] = true
				parsed.list[#parsed.list + 1] = info
			end
		end
	end
	return parsed
end

-- Adds a friend's list to ours. Our own entries are never touched; an entry that came from
-- the same friend before is refreshed. Returns added, known.
function Share.Merge(parsed, from)
	local added, known = 0, 0
	local fromKey, now = ns.Key(from), time()
	for _, info in ipairs(parsed.list) do
		local entry = (info.guid and ns.byGuid[info.guid]) or ns.db.players[info.key]
		-- theirs to fill in: he came from this friend before, or he is here for the clan only
		local theirs = entry and ((entry.from and ns.Key(entry.from) == fromKey)
			or (entry.from == nil and entry.source == "clan" and not ns.IsOwn(entry)))
		if entry and not theirs then
			known = known + 1
		else
			if entry then
				known = known + 1
			else
				entry = ns.Add(info.name, "friend", info)
				added = added + 1
			end
			entry.from, entry.fromKills, entry.fromNote, entry.fromAt = from, info.kills, info.note, now
		end
	end
	ns.Log("share: from %s, added %d, known %d", from, added, known)
	ns.Fire("LIST_CHANGED")
	return added, known
end

-- The friends whose lists are on ours: { name, key, count, at }, by name.
function Share.Friends()
	local byKey, list = {}, {}
	for _, entry in pairs(ns.db.players) do
		if entry.from then
			local key = ns.Key(entry.from)
			local friend = byKey[key]
			if not friend then
				friend = { name = entry.from, key = key, count = 0, at = 0 }
				byKey[key] = friend
				list[#list + 1] = friend
			end
			friend.count = friend.count + 1
			friend.at = math.max(friend.at, entry.fromAt or 0)
		end
	end
	table.sort(list, function(a, b) return a.key < b.key end)
	return list
end

-- Takes a friend's list off ours. A player who is ours as well by now (ns.IsOwn: he killed us,
-- has our note, was added by hand) stays, and so does an enemy of the clan.
-- Returns how many were removed.
function Share.Drop(friendKey)
	local players = ns.db.players
	local gone = {}
	for _, entry in pairs(players) do
		if entry.from and ns.Key(entry.from) == friendKey then
			local own = ns.IsOwn(entry)
			if own or ns.Clan.Holds(entry) then
				entry.from, entry.fromKills, entry.fromNote, entry.fromAt = nil, nil, nil, nil
				entry.source = (not own and "clan") or ns.OwnSource(entry)
			else
				gone[#gone + 1] = entry
			end
		end
	end
	for _, entry in ipairs(gone) do
		players[entry.key] = nil
		if entry.guid and ns.byGuid[entry.guid] == entry then
			ns.byGuid[entry.guid] = nil
		end
	end
	ns.Fire("LIST_CHANGED")
	return #gone
end

-- The direct transfer ----------------------------------------------------------------------------
-- Messages, all by addon whisper, fields joined with ":" (ids are short hex numbers):
--   O:id:entries:pieces[:askId]  here is my list, do you want it (askId: you asked for it)
--   Q:id                         send me your list
--   Y:id / N:id / B:id           yes / no / busy with another transfer
--   D:id:number:text             one piece of the code
--   K:id                         got it all
--   X:id                         given up

local out -- our list on its way: { to, toName, id, pieces, sent, state = "offer"|"sending"|"sent", at, count }
local inc -- a list on its way to us: { from, fromName, id, total, pieces, got, at }
local asked -- we asked for a list: { to, toName, id, at }
local refusedAt = {} -- key -> GetTime() of our last "no" to that player
local prompting = {} -- key -> true while a question about that player is waiting for an answer

Share.status = { text = nil, kind = "idle" } -- kind: idle, busy, ok, bad

local function status(kind, text)
	Share.status.kind, Share.status.text = kind, text
	ns.Fire("SHARE_STATUS")
end

local whisper = Net.Whisper

-- The words for a first message that did not leave.
local function refusal(result, name)
	if result == "offline" then
		return string.format(L.SHARE_ST_OFFLINE, name)
	elseif result == "throttled" then
		return L.SHARE_ST_LATER
	end
	return L.SHARE_ST_BLOCKED
end

local function newID()
	return string.format("%x", math.random(0x10000, 0xfffff))
end

local senderName = Net.Sender

local function fail(kind, text)
	out = nil
	status(kind, text)
end

local function pump()
	local job = out
	if not job or job.state ~= "sending" then
		return
	end
	local result = whisper(job.to, "D:" .. job.id .. ":" .. (job.sent + 1) .. ":" .. job.pieces[job.sent + 1])
	if result == "blocked" or result == "offline" then
		fail("bad", result == "offline" and string.format(L.SHARE_ST_OFFLINE, job.toName) or L.SHARE_ST_BLOCKED)
		return
	end
	if result == "ok" then
		job.sent = job.sent + 1
		job.at = GetTime()
		status("busy", string.format(L.SHARE_ST_SENDING, job.toName, job.sent, #job.pieces))
		if job.sent == #job.pieces then
			job.state = "sent"
			ns.After(STALL, "share", function()
				if out == job then
					fail("bad", L.SHARE_ST_BROKEN) -- every piece left and no "got it" came back
				end
			end)
			return
		end
	elseif GetTime() - job.at > STALL then
		fail("bad", L.SHARE_ST_BROKEN)
		return
	end
	ns.After(PUMP, "share", pump)
end

-- Offers our list to a player. askId: he asked for it himself. Returns true when the offer left.
local function offer(target, toName, askId)
	local code, count = Share.Export()
	local pieces = {}
	for i = 1, #code, PIECE do
		pieces[#pieces + 1] = code:sub(i, i + PIECE - 1)
	end
	local job = { to = target, toName = toName, id = newID(), pieces = pieces, sent = 0, state = "offer", at = GetTime(), count = count }
	local result = whisper(target, "O:" .. job.id .. ":" .. count .. ":" .. #pieces .. (askId and (":" .. askId) or ""))
	if result ~= "ok" then
		status("bad", refusal(result, toName))
		return false
	end
	out = job
	status("busy", string.format(L.SHARE_ST_OFFER, toName))
	ns.After(ANSWER_WAIT, "share", function()
		if out == job and job.state == "offer" then
			fail("bad", string.format(L.SHARE_ST_TIMEOUT, toName))
		end
	end)
	return true
end

-- A typed friend's name, ready for a whisper. nil and the reason shown instead.
local function friend(name)
	name = ns.CleanName(name)
	if not name then
		status("bad", L.SHARE_ST_BADNAME)
		return nil
	end
	if ns.Key(name) == ns.myKey then
		status("bad", L.SHARE_ST_SELF)
		return nil
	end
	if out or inc or asked then
		status("bad", L.SHARE_ST_BUSY)
		return nil
	end
	return name
end

function Share.Send(name)
	name = friend(name)
	if not name then
		return false
	end
	if Share.OwnCount() == 0 then
		status("bad", L.SHARE_ST_EMPTY)
		return false
	end
	return offer(name, name)
end

function Share.Ask(name)
	name = friend(name)
	if not name then
		return false
	end
	local job = { to = name, toName = name, id = newID(), at = GetTime() }
	local result = whisper(name, "Q:" .. job.id)
	if result ~= "ok" then
		status("bad", refusal(result, name))
		return false
	end
	asked = job
	status("busy", string.format(L.SHARE_ST_ASKED, name))
	ns.After(ANSWER_WAIT, "share", function()
		if asked == job then
			asked = nil
			status("bad", string.format(L.SHARE_ST_TIMEOUT, name))
		end
	end)
	return true
end

local function accept(sender, name, id, total)
	local job = { from = sender, fromName = name, id = id, total = total, pieces = {}, got = 0, at = GetTime() }
	inc = job
	asked = nil
	whisper(sender, "Y:" .. id)
	status("busy", string.format(L.SHARE_ST_RECEIVING, name, 0, total))
	local function watch()
		if inc ~= job then
			return
		end
		if GetTime() - job.at > STALL then
			inc = nil
			whisper(sender, "X:" .. id)
			status("bad", L.SHARE_ST_BROKEN)
		else
			ns.After(10, "share", watch)
		end
	end
	ns.After(10, "share", watch)
end

local function finish(job)
	inc = nil
	local pieces = {}
	for i = 1, job.total do
		pieces[i] = job.pieces[i]
	end
	local parsed = Share.Parse(table.concat(pieces))
	if not parsed then
		whisper(job.from, "X:" .. job.id)
		status("bad", L.SHARE_ST_BROKEN)
		return
	end
	local added, known = Share.Merge(parsed, job.fromName)
	whisper(job.from, "K:" .. job.id)
	local line = added > 0 and string.format(L.SHARE_MERGED, job.fromName, added, known)
		or string.format(L.SHARE_MERGED_NONE, job.fromName, known)
	ns.Print(line)
	status("ok", ns.UpperFirst(line))
end

local function sameSender(sender, expected)
	return ns.Key(senderName(sender) or "") == ns.Key(expected)
end

local function onMessage(text, sender)
	local kind, id, rest = text:match("^([A-Z]):(" .. HEX .. "+):?(.*)$")
	if not kind or #id > 8 then
		return
	end
	local name = senderName(sender)
	if not name or ns.Key(name) == ns.myKey then
		return
	end
	local key = ns.Key(name)
	if (kind == "O" or kind == "Q") and prompting[key] then
		return -- one question about a player at a time
	end

	if kind == "O" then
		local count, total, askId = rest:match("^([0-9]+):([0-9]+):?(" .. HEX .. "*)$")
		count, total = tonumber(count), tonumber(total)
		if not count or count < 1 or count > MAX_ENTRIES or total < 1 or total > 2000 then
			return
		end
		if asked and askId == asked.id and sameSender(sender, asked.to) then
			accept(sender, name, id, total) -- we asked for it ourselves
		elseif inc or out or asked then
			whisper(sender, "B:" .. id)
		elseif not ns.opt.share or (refusedAt[key] and GetTime() - refusedAt[key] < REFUSED_FOR) then
			whisper(sender, "N:" .. id)
		else
			prompting[key] = true
			Kit.Ask({
				title = L.PROMPT_OFFER_TITLE, body = string.format(L.PROMPT_OFFER, name, ns.Names(count)),
				yes = L.PROMPT_ACCEPT, no = L.PROMPT_NO, timeout = ANSWER_WAIT - 30,
				onYes = function()
					prompting[key] = nil
					if inc or out or asked then
						whisper(sender, "B:" .. id)
					else
						accept(sender, name, id, total)
					end
				end,
				onNo = function()
					prompting[key] = nil
					refusedAt[key] = GetTime()
					whisper(sender, "N:" .. id)
				end,
			})
		end
	elseif kind == "Q" then
		local count = Share.OwnCount()
		if inc or out or asked then
			whisper(sender, "B:" .. id)
		elseif count == 0 or not ns.opt.share or (refusedAt[key] and GetTime() - refusedAt[key] < REFUSED_FOR) then
			whisper(sender, "N:" .. id)
		else
			prompting[key] = true
			Kit.Ask({
				title = L.PROMPT_ASK_TITLE, body = string.format(L.PROMPT_ASK, name, ns.Names(count)),
				yes = L.PROMPT_SEND, no = L.PROMPT_NO, timeout = ANSWER_WAIT - 30,
				onYes = function()
					prompting[key] = nil
					if inc or out or asked or not offer(sender, name, id) then
						whisper(sender, "B:" .. id)
					end
				end,
				onNo = function()
					prompting[key] = nil
					refusedAt[key] = GetTime()
					whisper(sender, "N:" .. id)
				end,
			})
		end
	elseif kind == "D" then
		local job = inc
		local number, piece = rest:match("^([0-9]+):([A-Za-z0-9%-_!]+)$")
		number = tonumber(number)
		if not (job and job.id == id and sameSender(sender, job.fromName) and number) then
			return
		end
		if number >= 1 and number <= job.total and not job.pieces[number] and #piece <= PIECE then
			job.pieces[number] = piece
			job.got = job.got + 1
			job.at = GetTime()
			status("busy", string.format(L.SHARE_ST_RECEIVING, job.fromName, job.got, job.total))
			if job.got == job.total then
				finish(job)
			end
		end
	elseif out and out.id == id and sameSender(sender, out.toName) then
		local job = out
		if kind == "Y" and job.state == "offer" then
			job.state, job.at = "sending", GetTime()
			pump()
		elseif kind == "N" then
			fail("bad", string.format(L.SHARE_ST_DECLINED, job.toName))
		elseif kind == "B" then
			fail("bad", string.format(L.SHARE_ST_OTHER_BUSY, job.toName))
		elseif kind == "X" then
			fail("bad", L.SHARE_ST_BROKEN)
		elseif kind == "K" and job.state == "sent" then
			out = nil
			status("ok", string.format(L.SHARE_ST_DONE, job.toName, ns.Names(job.count)))
		end
	elseif asked and asked.id == id and sameSender(sender, asked.to) then
		local job = asked
		if kind == "N" then
			asked = nil
			status("bad", string.format(L.SHARE_ST_DECLINED, job.toName))
		elseif kind == "B" then
			asked = nil
			status("bad", string.format(L.SHARE_ST_OTHER_BUSY, job.toName))
		end
	elseif inc and inc.id == id and kind == "X" and sameSender(sender, inc.fromName) then
		inc = nil
		status("bad", L.SHARE_ST_BROKEN)
	end
end

Net.Listen(onMessage)

-- The code window --------------------------------------------------------------------------------

local CODE_W, CODE_PAD = 420, 14
local codeWin

local function buildCode()
	local win = Kit.Window({ name = "GayListCode", title = "", strata = "DIALOG", solid = true })
	codeWin = win
	win:SetWidth(CODE_W)
	win.hint = Kit.Label(win, 12, C.sub)
	win.hint:SetPoint("TOPLEFT", win, "TOPLEFT", CODE_PAD, -40)
	win.hint:SetWidth(CODE_W - CODE_PAD * 2)
	win.hint:SetWordWrap(true)
	win.hint:SetJustifyV("TOP")
	win.hint:SetSpacing(3)

	local function check()
		if win.mode ~= "in" then
			return
		end
		local code = win.code.GetText()
		win.parsed = nil
		if ns.Trim(code) == "" then
			win.info:SetText("")
		else
			local parsed, why = Share.Parse(code)
			if parsed and #parsed.list > 0 then
				win.parsed = parsed
				if parsed.from and win.from.GetText() == "" then
					win.from:SetText(parsed.from)
				end
				win.info:SetTextColor(C.ok[1], C.ok[2], C.ok[3])
				win.info:SetText(string.format(L.CODE_FOUND, ns.Names(#parsed.list), parsed.from or "?"))
			else
				win.info:SetTextColor(C.amber[1], C.amber[2], C.amber[3])
				win.info:SetText(L[why or "CODE_BAD"])
			end
		end
		win.add:SetOn(win.parsed ~= nil)
	end

	win.code = Kit.Input(win, { placeholder = L.CODE_BOX_HINT, max = 0, onChange = check })
	win.code:SetPoint("TOPLEFT", win, "TOPLEFT", CODE_PAD, -80)
	win.code:SetWidth(CODE_W - CODE_PAD * 2)
	win.from = Kit.Input(win, { placeholder = L.CODE_FROM_HINT, max = 40 })
	win.from:SetPoint("TOPLEFT", win, "TOPLEFT", CODE_PAD, -114)
	win.from:SetWidth(CODE_W - CODE_PAD * 2)
	win.info = Kit.Label(win, 11, C.sub)
	win.info:SetWidth(CODE_W - CODE_PAD * 2)

	win.add = Kit.Button(win, {
		text = L.CODE_ADD, style = "primary", w = (CODE_W - CODE_PAD * 2 - 8) / 2, h = 26,
		onClick = function()
			local from = ns.CleanName(win.from.GetText())
			if not win.parsed then
				return
			end
			if not from then
				win.info:SetTextColor(C.amber[1], C.amber[2], C.amber[3])
				win.info:SetText(L.CODE_NEED_FROM)
				return
			end
			local added, known = Share.Merge(win.parsed, from)
			local line = added > 0 and string.format(L.SHARE_MERGED, from, added, known)
				or string.format(L.SHARE_MERGED_NONE, from, known)
			ns.Print(line)
			status("ok", ns.UpperFirst(line))
			Kit.FadeOut(win)
		end,
	})
	win.done = Kit.Button(win, {
		text = L.CODE_CLOSE, style = "soft", w = (CODE_W - CODE_PAD * 2 - 8) / 2, h = 26,
		onClick = function() Kit.FadeOut(win) end,
	})
	win.extra = Kit.Button(win, {
		text = "", style = "soft", w = (CODE_W - CODE_PAD * 2 - 8) / 2, h = 26,
		onClick = function()
			if win.action then
				win.action.onClick(win.extra)
			end
		end,
	})
end

local function place(win, y)
	win:SetHeight(-y + 26 + CODE_PAD)
	win:ClearAllPoints()
	win:SetPoint("CENTER", UIParent, "CENTER", 0, 60)
	Kit.FadeIn(win)
end

-- A code to copy: it sits in the box, selected for Ctrl+C.
-- action: { text, onClick(button) } for a second button beside "Close", nil for none.
function Share.ShowOut(title, hint, code, action)
	if not codeWin then
		buildCode()
	end
	local win = codeWin
	win.mode, win.parsed, win.action = "out", nil, action
	win.title:SetText(title)
	win.hint:SetText(hint)
	win.code:SetText(code)
	win.from:Hide()
	win.info:Hide()
	win.add:Hide()
	local y = -80 - 26 - 14
	win.done:ClearAllPoints()
	win.done:SetPoint("TOPRIGHT", win, "TOPRIGHT", -CODE_PAD, y)
	win.extra:SetShown(action ~= nil)
	if action then
		win.extra:SetStyle("soft")
		win.extra:SetLabel(action.text)
		win.extra:ClearAllPoints()
		win.extra:SetPoint("TOPLEFT", win, "TOPLEFT", CODE_PAD, y)
	end
	place(win, y)
	win.code:SelectAll()
end

-- mode "out": our code, selected for Ctrl+C. mode "in": a place to paste a friend's code.
function Share.ShowCode(mode)
	if not codeWin then
		buildCode()
	end
	if mode == "out" then
		local code, count = Share.Export()
		Share.ShowOut(L.CODE_OUT_TITLE, string.format(L.CODE_OUT_HINT, ns.Names(count)), code)
		return
	end
	local win = codeWin
	win.mode, win.parsed, win.action = mode, nil, nil
	win.code:SetText("")
	win.from:SetText("")
	win.info:SetText("")
	win.title:SetText(L.CODE_IN_TITLE)
	win.hint:SetText(L.CODE_IN_HINT)
	win.from:Show()
	win.info:Show()
	win.info:SetPoint("TOPLEFT", win, "TOPLEFT", CODE_PAD, -148)
	win.add:Show()
	win.add:SetOn(false)
	win.extra:Hide()
	local y = -148 - 11 - 12
	win.add:ClearAllPoints()
	win.add:SetPoint("TOPLEFT", win, "TOPLEFT", CODE_PAD, y)
	win.done:ClearAllPoints()
	win.done:SetPoint("TOPRIGHT", win, "TOPRIGHT", -CODE_PAD, y)
	place(win, y)
end

function Share.CodeWindow()
	return codeWin
end

-- The "Friends" tab of the window -----------------------------------------------------------------

local FRIEND_ROW = 30

function Share.BuildView(parent, width, height)
	local view = CreateFrame("Frame", nil, parent)
	view:SetAllPoints(parent)
	local half = (width - 8) / 2

	-- to a friend in the game
	local cap = Kit.Caption(view, L.SHARE_SEND_CAP)
	cap:SetPoint("TOPLEFT", view, "TOPLEFT", 0, -2)
	view.name = Kit.Input(view, { placeholder = L.SHARE_NAME_HINT, icon = "users", max = 40, clear = true })
	view.name:SetPoint("TOPLEFT", view, "TOPLEFT", 0, -18)
	view.name:SetWidth(width - 26 - 6 - 26 - 6)
	view.target = Kit.Button(view, {
		icon = "crosshair", w = 26, h = 26, iconSize = 14, style = "soft",
		tip = L.SHARE_TARGET_TIP, tipBody = L.SHARE_TARGET_TIP_BODY, tipAnchor = "ANCHOR_TOP",
		onClick = function()
			local first, surname = UnitName("target")
			first, surname = R(first), R(surname)
			if type(first) == "string" and first ~= "" and R(UnitIsPlayer("target")) then
				if type(surname) == "string" and surname ~= "" then
					first = first .. " " .. surname
				end
				view.name:SetText(ns.CleanName(first, true) or "")
			end
		end,
	})
	view.target:SetPoint("TOPRIGHT", view, "TOPRIGHT", 0, -18)
	-- or from the game's own friends who are in the game right now
	view.friends = ns.Friends.Button(view, function(name) view.name:SetText(name) end)
	view.friends:SetPoint("RIGHT", view.target, "LEFT", -6, 0)
	view.send = Kit.Button(view, {
		text = L.SHARE_SEND, style = "primary", w = half, h = 26,
		onClick = function() Share.Send(view.name.GetText()) end,
	})
	view.send:SetPoint("TOPLEFT", view, "TOPLEFT", 0, -52)
	view.ask = Kit.Button(view, {
		text = L.SHARE_ASK, style = "soft", w = half, h = 26,
		onClick = function() Share.Ask(view.name.GetText()) end,
	})
	view.ask:SetPoint("TOPRIGHT", view, "TOPRIGHT", 0, -52)

	view.status = Kit.Label(view, 12, C.sub)
	view.status:SetPoint("TOPLEFT", view, "TOPLEFT", 0, -88)
	view.status:SetWidth(width)
	local note = Kit.Label(view, 11, C.mute)
	note:SetPoint("TOPLEFT", view, "TOPLEFT", 0, -108)
	note:SetWidth(width)
	note:SetWordWrap(true)
	note:SetJustifyV("TOP")
	note:SetSpacing(2)
	note:SetText(L.SHARE_SEND_NOTE)

	local notesName = Kit.Label(view, 12, C.gold)
	notesName:SetPoint("TOPLEFT", view, "TOPLEFT", 0, -146)
	notesName:SetText(L.SHARE_NOTES)
	local notesDesc = Kit.Label(view, 11, C.sub)
	notesDesc:SetPoint("TOPLEFT", view, "TOPLEFT", 0, -162)
	notesDesc:SetWidth(width - 50)
	notesDesc:SetText(L.SHARE_NOTES_D)
	view.notes = Kit.Toggle(view, function() return ns.opt.shareNotes end, function(value) ns.opt.shareNotes = value end)
	view.notes:SetPoint("TOPRIGHT", view, "TOPRIGHT", 0, -150)

	-- as a code
	cap = Kit.Caption(view, L.SHARE_CODE_CAP)
	cap:SetPoint("TOPLEFT", view, "TOPLEFT", 0, -196)
	view.show = Kit.Button(view, { text = L.SHARE_CODE_SHOW, style = "soft", w = half, h = 26, onClick = function() Share.ShowCode("out") end })
	view.show:SetPoint("TOPLEFT", view, "TOPLEFT", 0, -212)
	view.paste = Kit.Button(view, { text = L.SHARE_CODE_PASTE, style = "soft", w = half, h = 26, onClick = function() Share.ShowCode("in") end })
	view.paste:SetPoint("TOPRIGHT", view, "TOPRIGHT", 0, -212)
	note = Kit.Label(view, 11, C.mute)
	note:SetPoint("TOPLEFT", view, "TOPLEFT", 0, -246)
	note:SetWidth(width)
	note:SetText(L.SHARE_CODE_NOTE)

	-- what came from friends
	local GOT_TOP = 292
	cap = Kit.Caption(view, L.SHARE_GOT_CAP)
	cap:SetPoint("TOPLEFT", view, "TOPLEFT", 0, -(GOT_TOP - 16))
	view.none = Kit.Label(view, 12, C.mute)
	view.none:SetPoint("TOPLEFT", view, "TOPLEFT", 0, -GOT_TOP - 4)
	view.none:SetWidth(width)
	view.none:SetWordWrap(true)
	view.none:SetJustifyV("TOP")
	view.none:SetSpacing(3)
	view.none:SetText(L.SHARE_GOT_NONE)
	local scroll = Kit.Scroll(view)
	view.scroll = scroll
	scroll:SetPoint("TOPLEFT", view, "TOPLEFT", 0, -GOT_TOP)
	scroll:SetPoint("BOTTOMRIGHT", view, "BOTTOMRIGHT", 0, 0)
	scroll.wheelStep = FRIEND_ROW
	view.rows = {}

	local function row(i)
		local r = view.rows[i]
		if r then
			return r
		end
		r = CreateFrame("Frame", nil, scroll.content)
		r:SetSize(width, FRIEND_ROW)
		r:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 0, -(i - 1) * FRIEND_ROW)
		r.name = Kit.Label(r, 12, C.text)
		r.name:SetPoint("TOPLEFT", r, "TOPLEFT", 0, -2)
		r.name:SetWidth(width - 100)
		r.meta = Kit.Label(r, 11, C.mute)
		r.meta:SetPoint("TOPLEFT", r, "TOPLEFT", 0, -16)
		r.meta:SetWidth(width - 100)
		r.drop = Kit.Button(r, {
			text = L.SHARE_DROP, style = "soft", w = 84, h = 22, size = 11,
			onClick = function()
				if r.armed then
					local friend = r.friend -- the list is redrawn by the removal, and the row with it
					local removed = Share.Drop(friend.key)
					ns.Print(string.format(L.SHARE_DROPPED, friend.name, removed))
				else
					-- two clicks: the first one arms the button for three seconds
					r.armed = true
					r.drop:SetStyle("danger")
					r.drop:SetLabel(L.SHARE_DROP_SURE)
					local friendKey = r.friend.key
					C_Timer.After(3, function()
						if r.armed and r.friend and r.friend.key == friendKey then
							r.armed = false
							r.drop:SetStyle("soft")
							r.drop:SetLabel(L.SHARE_DROP)
						end
					end)
				end
			end,
		})
		r.drop:SetPoint("RIGHT", r, "RIGHT", 0, 0)
		view.rows[i] = r
		return r
	end

	function view.Refresh()
		view.notes:Refresh()
		local st = Share.status
		local color = (st.kind == "ok" and C.ok) or (st.kind == "bad" and C.amber) or (st.kind == "busy" and C.text) or C.sub
		view.status:SetTextColor(color[1], color[2], color[3])
		view.status:SetText(st.text or L.SHARE_ST_IDLE)

		local friends = Share.Friends()
		for i, friend in ipairs(friends) do
			local r = row(i)
			r.friend, r.armed = friend, false
			r.drop:SetStyle("soft")
			r.drop:SetLabel(L.SHARE_DROP)
			r.name:SetText(friend.name)
			-- a friend who is in our clan now: his enemies come by themselves, this list is an old copy
			r.meta:SetText(ns.Clan.Has(friend.key) and string.format(L.SHARE_GOT_CLAN, ns.Names(friend.count))
				or string.format(L.SHARE_GOT_ROW, ns.Names(friend.count), date("%d.%m.%Y", friend.at)))
			r:Show()
		end
		for i = #friends + 1, #view.rows do
			view.rows[i].friend = nil
			view.rows[i]:Hide()
		end
		view.none:SetShown(#friends == 0)
		scroll:SetHeights(height - GOT_TOP, #friends * FRIEND_ROW)
	end
	return view
end
