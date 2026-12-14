-- Gay List: the wire. Hidden addon whispers are how the addons of two players talk on this
-- realm. This file is the one place that sends them, hears them, keeps to the game's speed
-- limit, and learns from the game's own chat line that a player is not online.

local ADDON, ns = ...
local R = ns.R

local Net = {}
ns.Net = Net

local PREFIX = "GayList" -- the addon message prefix
local GONE_WAIT = 10 -- seconds after a whisper in which "no such player" is the answer to it
local BURST = 4 -- queued messages that leave in one go
local PACE = 0.3 -- seconds between goes
local SLOW = 1.2 -- seconds of quiet after the game says "slow down"
local QUEUE_MAX = 3000 -- messages of one kind that may wait

local sentTo = {} -- key -> GetTime() of our last whisper to that player
local goneAt = {} -- key -> GetTime() the game last said he is not playing
local urgent, bulk, pumping = {}, {}, false -- what waits to leave: short words first, long transfers after them
local listeners = {}
Net.sent, Net.refused, Net.heard = 0, 0, 0 -- this session, for /gay debug
local refusedSeen = {} -- answers of the game that are in the journal already

-- Somebody else's text ------------------------------------------------------------------------
-- It is read with the bytes spelled out, never with %a, %d, %s or %c: those follow the language
-- of the system (see ns.Trim).

local CONTROL = ns.CONTROL

-- A text field: no control characters, no "|" (the game's escape codes start with it), no
-- spaces around, at most limit bytes without cutting a letter in half. nil when nothing is left.
function Net.Plain(value, limit)
	if type(value) ~= "string" then
		return nil
	end
	value = ns.Trim((value:gsub("[" .. CONTROL .. "|]", " ")))
	if #value > limit then
		local i = limit
		while i > 0 and value:byte(i + 1) >= 128 and value:byte(i + 1) < 192 do
			i = i - 1
		end
		value = ns.Trim(value:sub(1, i))
	end
	return value ~= "" and value or nil
end

-- A player's name out of somebody else's data. Names hold letters only: anything with an
-- escape code, a control character or a digit in it is not a name (ns.NOT_NAME).
function Net.Name(raw)
	if type(raw) ~= "string" or raw:find(ns.NOT_NAME) then
		return nil
	end
	return ns.CleanName(Net.Plain(raw, 48), true)
end

-- The display name behind a sender as the game hands it over.
function Net.Sender(sender)
	return Net.Name(ns.SEP == "-" and sender or sender:match("^([^%-]+)") or sender)
end

-- Sending -------------------------------------------------------------------------------------

-- Whether the game lets a hidden whisper out is learned from its answer to the whisper itself,
-- never asked ahead: C_ChatInfo.AreOutgoingAddonChatMessagesRestricted is true on this realm
-- while hidden whispers leave and arrive all the same (it speaks of the chat an addon writes
-- by itself, not of these).

-- Drops what is still waiting for a player.
function Net.Forget(key)
	for _, queue in ipairs({ urgent, bulk }) do
		for i = #queue, 1, -1 do
			if queue[i].key == key then
				table.remove(queue, i)
			end
		end
	end
end

local function gone(key, name)
	local now = GetTime()
	if goneAt[key] and now - goneAt[key] < GONE_WAIT then
		return -- one whisper, one answer: the game may say it once per chat window
	end
	goneAt[key] = now
	Net.Forget(key)
	ns.Fire("PLAYER_GONE", key, name)
end

-- The game did not take a whisper. answer: its number, or "error". Every kind of answer is
-- written to the journal once a session.
local function refused(answer, detail)
	Net.refused = Net.refused + 1
	if not refusedSeen[answer] then
		refusedSeen[answer] = true
		ns.Log("net: send refused, result %s%s", answer, detail and (" (" .. tostring(detail):sub(1, 80) .. ")") or "")
	end
end

-- One whisper, now. What the game said to it, by Enum.SendAddonMessageResult:
-- "ok", "throttled" (its speed limit, or a lockdown that will pass: try again later),
-- "offline" (no such player online), "blocked" (anything else: NET_REFUSED tells who waits
-- for that player, with the game's answer).
-- A whisper to a player who is not online is "ok" as well on most days: the game then prints
-- its "no player named ..." line, and PLAYER_GONE is fired from that.
function Net.Whisper(target, text)
	local key = ns.Key(target)
	local ok, result = false, "no SendAddonMessage"
	if C_ChatInfo and C_ChatInfo.SendAddonMessage then
		ok, result = pcall(C_ChatInfo.SendAddonMessage, PREFIX, text, "WHISPER", target)
	end
	if not ok then
		refused("error", result)
		ns.Fire("NET_REFUSED", key, target, "error")
		return "blocked"
	end
	result = R(result)
	if result == nil or result == true or result == 0 then
		sentTo[key] = GetTime()
		Net.sent = Net.sent + 1
		return "ok"
	end
	if result == 3 or result == 8 or result == 11 then
		return "throttled"
	end
	refused(tostring(result))
	if result == 12 then
		gone(key, target)
		return "offline"
	end
	ns.Fire("NET_REFUSED", key, target, tostring(result))
	return "blocked"
end

local function pump()
	local left = BURST
	while left > 0 do
		local queue = urgent[1] and urgent or bulk
		local message = queue[1]
		if not message then
			break
		end
		local result = Net.Whisper(message.to, message.text)
		if result == "throttled" then
			ns.After(SLOW, "net", pump)
			return
		end
		if queue[1] == message then -- still there: a player who is gone takes his messages with him
			table.remove(queue, 1)
		end
		left = left - 1
	end
	if urgent[1] or bulk[1] then
		ns.After(PACE, "net", pump)
	else
		pumping = false
	end
end

-- A whisper that waits its turn: messages leave in the order they were given, a few at a time.
-- long: a piece of a long transfer, which lets every short message go first.
-- False when too much is waiting already.
function Net.Send(target, text, long)
	local queue = long and bulk or urgent
	if #queue >= QUEUE_MAX then
		return false
	end
	queue[#queue + 1] = { to = target, key = ns.Key(target), text = text }
	if not pumping then
		pumping = true
		ns.After(0, "net", pump) -- after the code that is sending has finished what it is doing
	end
	return true
end

function Net.Waiting()
	return #urgent + #bulk
end

-- True while a long transfer to that player is still waiting to leave. What is sent to him after
-- it and has to arrive after it goes the same way.
function Net.Busy(key)
	for i = 1, #bulk do
		if bulk[i].key == key then
			return true
		end
	end
	return false
end

-- Receiving -----------------------------------------------------------------------------------

-- fn(text, sender) for every addon whisper that comes in. One listener failing does not
-- silence the others.
function Net.Listen(fn)
	listeners[#listeners + 1] = ns.Guard("whisper", fn)
end

ns.Event("CHAT_MSG_ADDON", function(prefix, text, channel, sender)
	prefix, text, channel, sender = R(prefix), R(text), R(channel), R(sender)
	if prefix ~= PREFIX or channel ~= "WHISPER" or type(text) ~= "string" or type(sender) ~= "string" then
		return
	end
	Net.heard = Net.heard + 1
	for i = 1, #listeners do
		listeners[i](text, sender)
	end
end)

-- "No player named 'X' is currently playing." in the language of the client. The key and the
-- name of the player when the line answers a whisper of ours, nil for every other line.
local gonePattern
local function notPlaying(text)
	if type(text) ~= "string" then
		return nil
	end
	if gonePattern == nil then
		local line = ERR_CHAT_PLAYER_NOT_FOUND_S
		gonePattern = false
		if type(line) == "string" then
			line = line:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0") -- the text as it is, no pattern magic
			local places
			line, places = line:gsub("%%%%1%%%$s", "(.+)")
			if places == 0 then
				line, places = line:gsub("%%%%s", "(.+)")
			end
			if places == 1 then
				gonePattern = "^" .. line .. "$"
			end
		end
	end
	local name = gonePattern and text:match(gonePattern)
	if not name then
		return nil
	end
	local key = ns.Key(name)
	local at = sentTo[key]
	if at and GetTime() - at <= GONE_WAIT then
		return key, name
	end
	return nil
end

ns.Event("CHAT_MSG_SYSTEM", function(text)
	local key, name = notPlaying(R(text))
	if key then
		gone(key, name)
	end
end)

ns.On("LOGIN", function()
	if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
		pcall(C_ChatInfo.RegisterAddonMessagePrefix, PREFIX)
	end
	-- The game's answer to a hidden whisper is not the player's business: the line is kept out
	-- of the chat, and only for a name the addon whispered a moment ago.
	local add = (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter) or ChatFrame_AddMessageEventFilter
	if type(add) == "function" then
		pcall(add, "CHAT_MSG_SYSTEM", function(_, _, text)
			local ok, key = pcall(notPlaying, R(text))
			return ok and key ~= nil
		end)
	end
end)
