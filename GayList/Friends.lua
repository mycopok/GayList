-- Gay List: the game's own friends. Their names for our name boxes, so that nobody has to be
-- typed, and our lines in the menu the game opens on a right click on a player.

local ADDON, ns = ...
local L, R, Kit = ns.L, ns.R, ns.Kit
local C = Kit.C

local Friends = {}
ns.Friends = Friends

local SHOWN_MAX = 20 -- names in the list to pick from

-- A table the game handed over, when it may be read.
local function readable(value)
	return type(value) == "table" and not ns.IsSecretTable(value)
end

-- The class token behind the word the game shows ("Маг" -> "MAGE").
local function classToken(word)
	for _, names in ipairs({ LOCALIZED_CLASS_NAMES_MALE, LOCALIZED_CLASS_NAMES_FEMALE }) do
		if type(names) == "table" then
			for token, name in pairs(names) do
				if name == word then
					return token
				end
			end
		end
	end
	return nil
end

-- The character a Battle.net friend plays this game on right now: name, class token, level.
local function character(account)
	local game = readable(account) and account.gameAccountInfo
	if not readable(game) or R(game.isOnline) ~= true or R(game.clientProgram) ~= (BNET_CLIENT_WOW or "WoW") then
		return nil
	end
	local project = R(game.wowProjectID)
	if WOW_PROJECT_ID ~= nil and project ~= nil and project ~= WOW_PROJECT_ID then
		return nil -- another World of Warcraft than this one
	end
	local name = R(game.characterName)
	if type(name) ~= "string" or name == "" then
		return nil
	end
	local class, level = R(game.classFilename), R(game.characterLevel)
	return name, type(class) == "string" and class or nil, type(level) == "number" and level or nil
end

-- The friends who are in the game right now: { name, key, class, level }, by name. Friends of
-- the character and Battle.net friends who play this game.
function Friends.Online()
	local list, known = {}, {}
	local function add(raw, class, level)
		local name = type(raw) == "string" and not raw:find(ns.NOT_NAME) and ns.CleanName(raw, true)
		local key = name and ns.Key(name)
		if key and key ~= ns.myKey and not known[key] then
			known[key] = true
			list[#list + 1] = { name = name, key = key, class = class, level = level }
		end
	end

	local api = C_FriendList
	if api and api.GetNumFriends and api.GetFriendInfoByIndex then
		local ok, count = pcall(api.GetNumFriends)
		count = ok and R(count)
		for i = 1, math.min(type(count) == "number" and count or 0, 200) do
			local okInfo, info = pcall(api.GetFriendInfoByIndex, i)
			if okInfo and readable(info) and R(info.connected) == true then
				local word, level = R(info.className), R(info.level)
				add(R(info.name), type(word) == "string" and classToken(word) or nil, type(level) == "number" and level or nil)
			end
		end
	end

	if BNGetNumFriends and C_BattleNet and C_BattleNet.GetFriendAccountInfo then
		local ok, count = pcall(BNGetNumFriends)
		count = ok and R(count)
		for i = 1, math.min(type(count) == "number" and count or 0, 300) do
			local okInfo, account = pcall(C_BattleNet.GetFriendAccountInfo, i)
			if okInfo then
				add(character(account))
			end
		end
	end

	table.sort(list, function(a, b) return a.key < b.key end)
	return list
end

-- Opens the list of friends in the game under a button. pick(name) gets the one that was clicked.
-- skip(key): true for a friend who is left out (a member of the clan is not called into it).
function Friends.Pick(owner, pick, skip)
	local items = {}
	for _, friend in ipairs(Friends.Online()) do
		if #items < SHOWN_MAX and not (skip and skip(friend.key)) then
			local r, g, b = ns.ClassColor(friend.class)
			items[#items + 1] = { friend.name, friend.name .. (friend.level and friend.level > 0 and ("  " .. friend.level) or ""), { r, g, b } }
		end
	end
	if #items == 0 then
		items[1] = { false, L.FRIENDS_NONE, C.mute }
	end
	table.insert(items, 1, { header = L.FRIENDS_CAP })
	Kit.Popup(owner, items, function(name)
		if name then
			pick(name)
		end
	end, 220)
end

-- A small button for a name box: the friends in the game to pick from.
function Friends.Button(parent, pick, skip)
	local button
	button = Kit.Button(parent, {
		icon = "users", w = 26, h = 26, iconSize = 14, style = "soft",
		tip = L.FRIENDS_TIP, tipBody = L.FRIENDS_TIP_BODY, tipAnchor = "ANCHOR_TOP",
		onClick = function() Friends.Pick(button, pick, skip) end,
	})
	return button
end

-- The game's menu of a player -----------------------------------------------------------------------
-- The game lets addons add lines to its menus (Menu.ModifyMenu). Ours go into the menu of a
-- friend in the friends list, of a name in the chat and of a player on screen.

local MENUS = { "FRIEND", "BN_FRIEND", "PLAYER", "PARTY", "RAID_PLAYER", "RAID", "GUILD", "ENEMY_PLAYER" }

-- Whose menu this is: a name, and whether he can be attacked.
local function whose(context)
	if not readable(context) then
		return nil
	end
	local unit = R(context.unit)
	if type(unit) == "string" and R(UnitExists(unit)) then
		if not R(UnitIsPlayer(unit)) or R(UnitIsUnit(unit, "player")) then
			return nil
		end
		local first, surname = UnitName(unit)
		first, surname = R(first), R(surname)
		if type(first) ~= "string" or first == "" then
			return nil
		end
		if type(surname) == "string" and surname ~= "" then
			first = first .. " " .. surname
		end
		return ns.CleanName(first, true), R(UnitCanAttack("player", unit)) == true
	end
	local id = R(context.bnetIDAccount)
	if id ~= nil then
		if not (C_BattleNet and C_BattleNet.GetAccountInfoByID) then
			return nil
		end
		local ok, account = pcall(C_BattleNet.GetAccountInfoByID, id)
		local name = ok and character(account)
		return name and not name:find(ns.NOT_NAME) and ns.CleanName(name, true) or nil
	end
	local name = R(context.name)
	if type(name) ~= "string" or name == "" or name:find(ns.NOT_NAME) then
		return nil
	end
	return ns.CleanName(name, true), false
end

local function extend(_, root, context)
	if not ns.opt.menus or not readable(root) or type(root.CreateButton) ~= "function" then
		return
	end
	local name, enemy = whose(context)
	if not name or ns.Key(name) == ns.myKey then
		return
	end
	if root.CreateDivider then
		root:CreateDivider()
	end
	if root.CreateTitle then
		root:CreateTitle("Gay List")
	end
	if enemy then
		root:CreateButton(L.MENU_ADD, ns.Guard("menu", function()
			local entry, isNew = ns.AddManual(name)
			if entry then
				ns.Print(string.format(isNew and L.ADDED or L.ALREADY, entry.name))
			end
		end))
		return
	end
	root:CreateButton(L.MENU_SEND, ns.Guard("menu", function()
		ns.Open("share")
		ns.Share.Send(name)
	end))
	root:CreateButton(L.MENU_ASK, ns.Guard("menu", function()
		ns.Open("share")
		ns.Share.Ask(name)
	end))
	if ns.Clan.Active() then
		root:CreateButton(L.MENU_CLAN, ns.Guard("menu", function()
			ns.Open("clan")
			ns.Clan.Invite(name)
		end))
	else
		root:CreateButton(L.MENU_JOIN, ns.Guard("menu", function()
			ns.Open("clan")
			ns.Clan.Join(name)
		end))
	end
end

ns.On("LOGIN", function()
	if not (type(Menu) == "table" and type(Menu.ModifyMenu) == "function") then
		return
	end
	local guarded = ns.Guard("menu", extend)
	for _, which in ipairs(MENUS) do
		pcall(Menu.ModifyMenu, "MENU_UNIT_" .. which, guarded)
	end
end)
