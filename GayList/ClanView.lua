-- Gay List: the clan on screen. The "Clan" tab of the window, and the notice that somebody of the
-- clan has paid back for us.

local ADDON, ns = ...
local L, R, Kit, Clan = ns.L, ns.R, ns.Kit, ns.Clan
local C = Kit.C

-- "5 members" in the addon's language.
function Clan.MembersText(n)
	return n .. " " .. ns.Plural(n, L.CLAN_MEMBER_1, L.CLAN_MEMBER_2, L.CLAN_MEMBER_5)
end

-- The notice --------------------------------------------------------------------------------------

local TOAST_FOR = 7 -- seconds on screen
local toast

local function buildToast()
	local f = CreateFrame("Frame", "GayListToast", UIParent)
	f:SetFrameStrata("HIGH")
	f:SetHeight(58)
	f:SetPoint("TOP", UIParent, "TOP", 0, -140)
	f:Hide()
	Kit.Panel(f, 0.92)
	Kit.Stripe(f)
	f.art = Kit.Art(f, "revenge", 36)
	f.art:SetPoint("LEFT", f, "LEFT", 12, 0)
	f.title = Kit.Label(f, 11, C.gold)
	f.title:SetPoint("TOPLEFT", f, "TOPLEFT", 60, -12)
	f.body = Kit.Label(f, 15, C.text)
	f.body:SetPoint("TOPLEFT", f, "TOPLEFT", 60, -29)
	toast = f
	return f
end

-- Shows the notice for a few seconds. A new one takes the place of the one on screen.
function Clan.Toast(title, body)
	local f = toast or buildToast()
	f.title:SetText(title)
	f.body:SetText(body)
	local width = R(f.body:GetStringWidth())
	local titleWidth = R(f.title:GetStringWidth())
	width = math.max(type(width) == "number" and width or 300, type(titleWidth) == "number" and titleWidth or 0)
	f:SetWidth(Kit.Clamp(math.floor(width + 60 + 18 + 0.5), 320, 760))
	f.shown = (f.shown or 0) + 1
	local turn = f.shown
	Kit.FadeIn(f, 0.25)
	if ns.opt.sound then
		ns.Alert.PlaySound("fanfare")
	end
	C_Timer.After(TOAST_FOR, function()
		if f.shown == turn then
			Kit.FadeOut(f)
		end
	end)
end

-- The tab ---------------------------------------------------------------------------------------------

local MEMBER_ROW, FEED_ROW = 32, 17
local PAID_W = 52 -- the column of a member's paybacks, left of his buttons
local MEMBERS_TOP, MEMBERS_H = 178, 156
local FEED_TOP, FEED_H = 356, 86

local FEED_TEXT = {
	kill = "CLAN_FEED_KILL", join = "CLAN_FEED_JOIN", left = "CLAN_FEED_LEFT", kicked = "CLAN_FEED_KICKED", made = "CLAN_FEED_MADE",
	new = "CLAN_FEED_NEW", news = "CLAN_FEED_NEWS", alt = "CLAN_FEED_ALT",
}

local function wrapped(parent, size, color, width)
	local fs = Kit.Label(parent, size, color)
	fs:SetWidth(width)
	fs:SetWordWrap(true)
	fs:SetJustifyV("TOP")
	fs:SetSpacing(3)
	return fs
end

-- The name of the player in the target, for a name box.
local function targetName()
	local first, surname = UnitName("target")
	first, surname = R(first), R(surname)
	if type(first) == "string" and first ~= "" and R(UnitIsPlayer("target")) then
		if type(surname) == "string" and surname ~= "" then
			first = first .. " " .. surname
		end
		return ns.CleanName(first, true)
	end
	return nil
end

function Clan.BuildView(parent, width, height)
	local view = CreateFrame("Frame", nil, parent)
	view:SetAllPoints(parent)

	-- The line under a box: what the clan last said, when it belongs there (join: what is said
	-- about a wish to join goes under the box for joining, everything else under the others).
	local function setStatus(label, idle, join)
		local st = Clan.status
		local ours = st.text ~= nil and (st.about == "join") == (join == true)
		local kind = ours and st.kind or "idle"
		local color = (kind == "ok" and C.ok) or (kind == "bad" and C.amber) or (kind == "busy" and C.text) or C.sub
		label:SetTextColor(color[1], color[2], color[3])
		label:SetText(ours and st.text or idle)
	end

	-- no clan yet: what it is, and a box to make one
	local none = CreateFrame("Frame", nil, view)
	none:SetAllPoints(view)
	view.none = none
	none.art = Kit.Art(none, "gang", 56)
	none.art:SetPoint("TOP", none, "TOP", 0, -12)
	none.title = Kit.Label(none, 16, C.gold)
	none.title:SetPoint("TOP", none.art, "BOTTOM", 0, -14)
	none.title:SetJustifyH("CENTER")
	none.title:SetText(L.CLAN_NONE_TITLE)
	none.body = wrapped(none, 12, C.sub, 380)
	none.body:SetPoint("TOP", none.title, "BOTTOM", 0, -10)
	none.body:SetJustifyH("CENTER")
	none.body:SetText(L.CLAN_NONE_BODY)
	local cap = Kit.Caption(none, L.CLAN_MAKE_CAP)
	cap:SetPoint("TOPLEFT", none, "TOPLEFT", 0, -176)
	none.name = Kit.Input(none, {
		placeholder = L.CLAN_NAME_HINT, icon = "shield", max = 24, clear = true,
		onEnter = function(text) Clan.Create(text) end,
	})
	none.name:SetPoint("TOPLEFT", none, "TOPLEFT", 0, -192)
	none.name:SetWidth(width - 150 - 6)
	none.make = Kit.Button(none, {
		text = L.CLAN_MAKE, style = "primary", w = 150, h = 26,
		onClick = function() Clan.Create(none.name.GetText()) end,
	})
	none.make:SetPoint("TOPRIGHT", none, "TOPRIGHT", 0, -192)
	none.status = Kit.Label(none, 12, C.sub)
	none.status:SetPoint("TOPLEFT", none, "TOPLEFT", 0, -226)
	none.status:SetWidth(width)

	-- into somebody else's clan: its code, or the name of anybody who is in it. For a character
	-- that is in no clan, whether the account has one or not.
	local join = CreateFrame("Frame", nil, view)
	view.join = join
	join:SetSize(width, 124)
	cap = Kit.Caption(join, L.CLAN_JOIN_CAP)
	cap:SetPoint("TOPLEFT", join, "TOPLEFT", 0, 0)
	local function ask()
		if Clan.Join(join.box.GetText()) then
			join.box:SetText("")
			join.box:Blur()
		end
	end
	join.box = Kit.Input(join, { placeholder = L.CLAN_JOIN_HINT, icon = "shield", max = 0, clear = true, onEnter = ask })
	join.box:SetPoint("TOPLEFT", join, "TOPLEFT", 0, -16)
	join.box:SetWidth(width - 26 - 6 - 26 - 6 - 104 - 6)
	join.go = Kit.Button(join, { text = L.CLAN_JOIN, style = "primary", w = 104, h = 26, onClick = ask })
	join.go:SetPoint("TOPRIGHT", join, "TOPRIGHT", 0, -16)
	join.target = Kit.Button(join, {
		icon = "crosshair", w = 26, h = 26, iconSize = 14, style = "soft",
		tip = L.SHARE_TARGET_TIP, tipBody = L.SHARE_TARGET_TIP_BODY, tipAnchor = "ANCHOR_TOP",
		onClick = function()
			local name = targetName()
			if name then
				join.box:SetText(name)
			end
		end,
	})
	join.target:SetPoint("RIGHT", join.go, "LEFT", -6, 0)
	join.friends = ns.Friends.Button(join, function(name) join.box:SetText(name) end)
	join.friends:SetPoint("RIGHT", join.target, "LEFT", -6, 0)
	-- a wish that waits: what it is for, and a button to take it back
	join.wish = Kit.Label(join, 13, C.gold)
	join.wish:SetPoint("TOPLEFT", join, "TOPLEFT", 0, -22)
	join.wish:SetWidth(width - 104 - 10)
	join.cancel = Kit.Button(join, { text = L.CLAN_JOIN_CANCEL, style = "soft", w = 104, h = 26, onClick = function() Clan.Unwish() end })
	join.cancel:SetPoint("TOPRIGHT", join, "TOPRIGHT", 0, -16)
	join.status = wrapped(join, 12, C.sub, width)
	join.status:SetPoint("TOPLEFT", join, "TOPLEFT", 0, -50)
	join.hint = wrapped(join, 11, C.mute, width)
	join.hint:SetPoint("TOPLEFT", join, "TOPLEFT", 0, -90)
	join.hint:SetText(L.CLAN_JOIN_NOTE)

	local function fillJoin(top)
		join:ClearAllPoints()
		join:SetPoint("TOPLEFT", view, "TOPLEFT", 0, -top)
		local wish = Clan.Wish()
		for _, part in ipairs({ join.box, join.go, join.target, join.friends }) do
			part:SetShown(wish == nil)
		end
		join.wish:SetShown(wish ~= nil)
		join.cancel:SetShown(wish ~= nil)
		if wish then
			join.wish:SetText(wish.name and string.format(L.CLAN_WISH, wish.name) or string.format(L.CLAN_WISH_NAME, wish.door))
			setStatus(join.status, L.CLAN_ST_WISH_SAVED, true)
		else
			setStatus(join.status, L.CLAN_ST_JOIN_IDLE, true)
		end
	end

	-- the account is in a clan, this character is not
	local other = CreateFrame("Frame", nil, view)
	other:SetAllPoints(view)
	view.other = other
	other.art = Kit.Art(other, "gang", 56)
	other.art:SetPoint("TOP", other, "TOP", 0, -26)
	other.title = Kit.Label(other, 16, C.gold)
	other.title:SetPoint("TOP", other.art, "BOTTOM", 0, -14)
	other.title:SetJustifyH("CENTER")
	other.body = wrapped(other, 12, C.sub, 380)
	other.body:SetPoint("TOP", other.title, "BOTTOM", 0, -10)
	other.body:SetJustifyH("CENTER")
	other.status = Kit.Label(other, 12, C.sub)
	other.status:SetPoint("TOP", other.body, "BOTTOM", 0, -14)
	other.status:SetWidth(width)
	other.status:SetJustifyH("CENTER")

	-- a member: the clan itself
	local mine = CreateFrame("Frame", nil, view)
	mine:SetAllPoints(view)
	view.mine = mine
	mine.mark = Kit.Icon(mine, "shield", 18, C.accent)
	mine.mark:SetPoint("TOPLEFT", mine, "TOPLEFT", 0, -3)
	mine.title = Kit.Label(mine, 16, C.gold)
	mine.title:SetPoint("TOPLEFT", mine, "TOPLEFT", 25, -4)
	mine.title:SetWidth(width - 25 - 170)
	mine.counts = Kit.Label(mine, 11, C.sub)
	mine.counts:SetPoint("TOPRIGHT", mine, "TOPRIGHT", -2, -8)
	mine.counts:SetJustifyH("RIGHT")

	local shareName = Kit.Label(mine, 12, C.gold)
	shareName:SetPoint("TOPLEFT", mine, "TOPLEFT", 0, -38)
	shareName:SetText(L.CLAN_SHARE)
	local shareDesc = Kit.Label(mine, 11, C.sub)
	shareDesc:SetPoint("TOPLEFT", mine, "TOPLEFT", 0, -54)
	shareDesc:SetWidth(width - 50)
	shareDesc:SetText(L.CLAN_SHARE_D)
	mine.share = Kit.Toggle(mine, Clan.Sharing, Clan.SetSharing)
	mine.share:SetPoint("TOPRIGHT", mine, "TOPRIGHT", 0, -42)

	cap = Kit.Caption(mine, L.CLAN_CALL_CAP)
	cap:SetPoint("TOPLEFT", mine, "TOPLEFT", 0, -86)
	-- the other way to bring somebody in: the clan as a code to pass on
	local showCode
	mine.code = Kit.Button(mine, {
		text = L.CLAN_CODE, style = "soft", w = 112, h = 20, size = 11,
		tip = L.CLAN_CODE, tipBody = L.CLAN_CODE_TIP, tipAnchor = "ANCHOR_TOP",
		onClick = function() showCode() end,
	})
	mine.code:SetPoint("TOPRIGHT", mine, "TOPRIGHT", 0, -77)
	local function call()
		if Clan.Invite(mine.name.GetText()) then
			mine.name:SetText("")
			mine.name:Blur()
		end
	end
	mine.name = Kit.Input(mine, { placeholder = L.CLAN_CALL_HINT, icon = "users", max = 40, clear = true, onEnter = call })
	mine.name:SetPoint("TOPLEFT", mine, "TOPLEFT", 0, -102)
	mine.name:SetWidth(width - 26 - 6 - 26 - 6 - 104 - 6)
	mine.call = Kit.Button(mine, { text = L.CLAN_CALL, icon = "plus", iconSize = 11, style = "primary", w = 104, h = 26, onClick = call })
	mine.call:SetPoint("TOPRIGHT", mine, "TOPRIGHT", 0, -102)
	mine.target = Kit.Button(mine, {
		icon = "crosshair", w = 26, h = 26, iconSize = 14, style = "soft",
		tip = L.SHARE_TARGET_TIP, tipBody = L.SHARE_TARGET_TIP_BODY, tipAnchor = "ANCHOR_TOP",
		onClick = function()
			local name = targetName()
			if name then
				mine.name:SetText(name)
			end
		end,
	})
	mine.target:SetPoint("RIGHT", mine.call, "LEFT", -6, 0)
	mine.friends = ns.Friends.Button(mine, function(name) mine.name:SetText(name) end, Clan.Has) -- a member is not called again
	mine.friends:SetPoint("RIGHT", mine.target, "LEFT", -6, 0)
	mine.status = Kit.Label(mine, 12, C.sub)
	mine.status:SetPoint("TOPLEFT", mine, "TOPLEFT", 0, -137)
	mine.status:SetWidth(width)

	cap = Kit.Caption(mine, L.CLAN_MEMBERS_CAP)
	cap:SetPoint("TOPLEFT", mine, "TOPLEFT", 0, -(MEMBERS_TOP - 16))
	local members = Kit.Scroll(mine)
	mine.members = members
	members:SetPoint("TOPLEFT", mine, "TOPLEFT", 0, -MEMBERS_TOP)
	members:SetSize(width, MEMBERS_H)
	members.wheelStep = MEMBER_ROW
	mine.rows = {}

	local function disarm(button, label)
		button.armed = false
		button:SetStyle("soft")
		button:SetLabel(label)
	end

	-- Two clicks for what cannot be taken back: the first one arms the button for three seconds.
	local function armed(button, label)
		if button.armed then
			return true
		end
		button.armed = true
		button:SetStyle("danger")
		button:SetLabel(L.SHARE_DROP_SURE)
		button.turn = (button.turn or 0) + 1
		local turn = button.turn
		C_Timer.After(3, function()
			if button.armed and button.turn == turn then
				disarm(button, label)
			end
		end)
		return false
	end

	-- The window with the code. Who leads can make a new one, which shuts the door of the old.
	function showCode()
		local code = Clan.Code()
		if not code then
			return
		end
		local renew
		if Clan.Leading() then
			renew = {
				text = L.CLAN_CODE_NEW,
				onClick = function(button)
					if armed(button, L.CLAN_CODE_NEW) then
						disarm(button, L.CLAN_CODE_NEW)
						if Clan.NewCode() then
							showCode()
						end
					end
				end,
			}
		end
		ns.Share.ShowOut(L.CLAN_CODE_TITLE, Clan.CodeOpens() and L.CLAN_CODE_HINT or L.CLAN_CODE_HINT_ASK, code, renew)
	end

	local function memberRow(i)
		local r = mine.rows[i]
		if r then
			return r
		end
		r = CreateFrame("Frame", nil, members.content)
		r:SetSize(width, MEMBER_ROW)
		r:SetPoint("TOPLEFT", members.content, "TOPLEFT", 0, -(i - 1) * MEMBER_ROW)
		r.dot = Kit.Solid(r, "ARTWORK", 1, 1, 1, 1)
		r.dot:SetSize(6, 6)
		r.dot:SetPoint("TOPLEFT", r, "TOPLEFT", 2, -7)
		r.name = Kit.Label(r, 12, C.text)
		r.name:SetPoint("TOPLEFT", r, "TOPLEFT", 16, -2)
		r.name:SetWidth(width - 16 - 130 - PAID_W)
		r.meta = Kit.Label(r, 11, C.mute)
		r.meta:SetPoint("TOPLEFT", r, "TOPLEFT", 16, -16)
		r.meta:SetWidth(width - 16 - 130 - PAID_W)
		-- how often he paid somebody back: a number in a column of its own, the words on hover
		r.paid = CreateFrame("Frame", nil, r)
		r.paid:SetSize(PAID_W - 8, MEMBER_ROW)
		r.paid:SetPoint("RIGHT", r, "RIGHT", -126, 0)
		r.paid.count = Kit.Label(r.paid, 12, C.ok)
		r.paid.count:SetPoint("RIGHT", r.paid, "RIGHT", 0, 0)
		r.paid.icon = Kit.Icon(r.paid, "sword", 12, C.ok)
		r.paid.icon:SetPoint("RIGHT", r.paid.count, "LEFT", -4, 0)
		r.paid:EnableMouse(true)
		r.paid:SetScript("OnEnter", function(self)
			Kit.ShowTip(self, string.format(L.CLAN_PAID_TIP, ns.Times(r.member.paid)), L.CLAN_PAID_TIP_BODY, "ANCHOR_TOP")
		end)
		r.paid:SetScript("OnLeave", Kit.HideTip)
		r.kick = Kit.Button(r, {
			text = L.CLAN_KICK, style = "soft", w = 84, h = 22, size = 11,
			onClick = function()
				if armed(r.kick, L.CLAN_KICK) then
					Clan.Kick(r.member.key)
				end
			end,
		})
		r.kick:SetPoint("RIGHT", r, "RIGHT", 0, 0)
		r.mute = Kit.Button(r, {
			icon = "eye", w = 24, h = 22, iconSize = 13, style = "soft",
			tip = L.CLAN_MUTE_TIP, tipBody = L.CLAN_MUTE_TIP_BODY, tipAnchor = "ANCHOR_TOP",
			onClick = function() Clan.SetMuted(r.member.key, not r.member.muted) end,
		})
		mine.rows[i] = r
		return r
	end

	cap = Kit.Caption(mine, L.CLAN_FEED_CAP)
	cap:SetPoint("TOPLEFT", mine, "TOPLEFT", 0, -(FEED_TOP - 16))
	local feed = Kit.Scroll(mine)
	mine.feed = feed
	feed:SetPoint("TOPLEFT", mine, "TOPLEFT", 0, -FEED_TOP)
	feed:SetSize(width, FEED_H)
	feed.wheelStep = FEED_ROW
	mine.lines = {}
	mine.quiet = Kit.Label(mine, 11, C.mute)
	mine.quiet:SetPoint("TOPLEFT", mine, "TOPLEFT", 0, -FEED_TOP - 2)
	mine.quiet:SetText(L.CLAN_FEED_NONE)

	mine.leave = Kit.Button(mine, {
		text = L.CLAN_LEAVE, style = "soft", w = 150, h = 24, size = 11,
		onClick = function()
			if armed(mine.leave, L.CLAN_LEAVE) then
				disarm(mine.leave, L.CLAN_LEAVE)
				Clan.Leave()
			end
		end,
	})
	mine.leave:SetPoint("BOTTOMRIGHT", mine, "BOTTOMRIGHT", 0, 0)
	mine.note = Kit.Label(mine, 11, C.mute)
	mine.note:SetPoint("BOTTOMLEFT", mine, "BOTTOMLEFT", 0, 6)
	mine.note:SetWidth(width - 160)
	mine.note:SetText(L.CLAN_NOTE)

	local function fillMine(c)
		local list = Clan.Members()
		local inGame = 0
		for _, member in ipairs(list) do
			if member.online then
				inGame = inGame + 1
			end
		end
		mine.title:SetText(c.name)
		mine.counts:SetText(string.format(L.CLAN_COUNTS, Clan.MembersText(#list), inGame))
		mine.share:Refresh()
		setStatus(mine.status, L.CLAN_ST_IDLE)
		local leading = Clan.Leading()
		for i, member in ipairs(list) do
			local r = memberRow(i)
			if r.member == nil or r.member.key ~= member.key then
				disarm(r.kick, L.CLAN_KICK)
			end
			r.member = member
			local color = member.online and C.ok or C.off
			r.dot:SetVertexColor(color[1], color[2], color[3], member.online and 1 or 0.6)
			-- a player is one row: the name of his first character, then the others he has in the clan
			r.name:SetText(member.name .. (member.me and (" |cff" .. Kit.Hex(C.mute) .. L.CLAN_YOU .. "|r") or "")
				.. (member.chars[1] and ("  |cff" .. Kit.Hex(C.mute) .. "+ " .. table.concat(member.chars, ", ") .. "|r") or ""))
			local nameColor = member.online and C.text or C.sub
			r.name:SetTextColor(nameColor[1], nameColor[2], nameColor[3])
			local words = { member.online and (member.as and string.format(L.CLAN_IN_GAME_AS, member.as) or L.CLAN_IN_GAME) or L.CLAN_AWAY }
			if member.leader then
				words[#words + 1] = L.CLAN_LEADS
			end
			words[#words + 1] = ns.Names(member.count)
			if member.muted then
				words[#words + 1] = L.CLAN_MUTED
			end
			r.meta:SetText(table.concat(words, ", "))
			r.paid.count:SetText(member.paid)
			r.paid:SetShown(member.paid > 0)
			local canKick = leading and not member.me
			local canMute = not member.mine
			r.kick:SetShown(canKick)
			r.mute:SetShown(canMute)
			r.mute:ClearAllPoints()
			r.mute:SetPoint("RIGHT", r, "RIGHT", canKick and -90 or 0, 0)
			r.mute:SetStyle(member.muted and "danger" or "soft")
			r:Show()
		end
		for i = #list + 1, #mine.rows do
			mine.rows[i].member = nil
			mine.rows[i]:Hide()
		end
		members:SetHeights(MEMBERS_H, #list * MEMBER_ROW)

		local events = Clan.Feed()
		for i, event in ipairs(events) do
			local line = mine.lines[i]
			if not line then
				line = Kit.Label(feed.content, 11, C.sub)
				line:SetPoint("TOPLEFT", feed.content, "TOPLEFT", 0, -(i - 1) * FEED_ROW - 1)
				line:SetWidth(width - 8)
				mine.lines[i] = line
			end
			local text = string.format(L[FEED_TEXT[event.kind] or "CLAN_FEED_JOIN"], event.who or "?", event.whom or "?")
			line:SetText(text .. "  |cff" .. Kit.Hex(C.mute) .. (ns.Ago(event.at) or "") .. "|r")
			line:Show()
		end
		for i = #events + 1, #mine.lines do
			mine.lines[i]:Hide()
		end
		mine.quiet:SetShown(#events == 0)
		feed:SetHeights(FEED_H, #events * FEED_ROW)
	end

	function view.Refresh()
		local c = Clan.Get()
		local active = Clan.Active()
		none:SetShown(c == nil)
		other:SetShown(c ~= nil and not active)
		mine:SetShown(active)
		-- a character that comes in by itself has nothing to type and nothing to take back
		local coming = Clan.ComingIn()
		join:SetShown(not active and not coming)
		if active then
			fillMine(c)
		elseif c then
			other.title:SetText(c.name)
			other.body:SetText(coming and L.CLAN_OTHER_OWN or L.CLAN_OTHER_BODY)
			setStatus(other.status, "")
			fillJoin(236)
		else
			setStatus(none.status, L.CLAN_ST_NONE)
			fillJoin(258)
		end
	end
	return view
end
