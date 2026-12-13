-- Gay List: the ways in from the game's own UI. One launcher behind both of them: the minimap
-- button (LibDataBroker + LibDBIcon, so button collectors and broker bars treat it like every
-- other addon's) and the entry in the addon compartment (GayList.toc).

local ADDON, ns = ...
local L = ns.L

local NAME = "GayList"
local HINT = "|cffeda55f%s|r %s"

-- left click: the list, right click: the settings
local function launch(button)
	if button == "RightButton" then
		ns.Open("settings")
	else
		ns.Toggle()
	end
end

local function fillTooltip(tooltip)
	local near = 0
	for _, entry in pairs(ns.db.players) do
		if ns.IsNear(entry) then
			near = near + 1
		end
	end
	tooltip:AddLine("Gay List", 1, 1, 1)
	tooltip:AddLine(string.format(L.TIP_COUNT, ns.Count()), 1, 0.82, 0)
	if near > 0 then
		tooltip:AddLine(string.format(L.TIP_NEAR, near), 0.29, 0.87, 0.5)
	end
	tooltip:AddLine(" ")
	tooltip:AddLine(string.format(HINT, L.TIP_LEFT, L.TIP_LEFT_DO), 0.8, 0.8, 0.8)
	tooltip:AddLine(string.format(HINT, L.TIP_RIGHT, L.TIP_RIGHT_DO), 0.8, 0.8, 0.8)
end

-- The minimap button ----------------------------------------------------------------------
-- Its place and whether it shows live in GayListDB.minimap, in the library's own format.

local function iconLib()
	return LibStub and LibStub("LibDBIcon-1.0", true)
end

function ns.MinimapShown()
	return not ns.db.minimap.hide
end

function ns.SetMinimapShown(show)
	ns.db.minimap.hide = not show
	local lib = iconLib()
	if lib and lib:IsRegistered(NAME) then
		if show then
			lib:Show(NAME)
		else
			lib:Hide(NAME)
		end
	end
end

ns.On("LOGIN", ns.Guard("minimap button", function()
	local broker = LibStub and LibStub("LibDataBroker-1.1", true)
	local lib = iconLib()
	if not (broker and lib) then
		ns.Log("minimap button: libraries are not loaded")
		return
	end
	local object = broker:NewDataObject(NAME, {
		type = "launcher",
		label = "Gay List",
		text = "Gay List",
		icon = "Interface\\AddOns\\GayList\\Media\\Tex\\icon",
		OnClick = ns.Guard("launcher", function(_, button) launch(button) end),
		OnTooltipShow = ns.Guard("launcher tooltip", fillTooltip),
	})
	if object then
		lib:Register(NAME, object, ns.db.minimap)
	end
end))

-- The addon compartment (the functions are named in GayList.toc) ---------------------------

GayList_OnAddonCompartmentClick = ns.Guard("compartment", function(_, button)
	launch(button)
end)

GayList_OnAddonCompartmentEnter = ns.Guard("compartment tooltip", function(_, frame)
	GameTooltip:SetOwner(frame, "ANCHOR_LEFT")
	fillTooltip(GameTooltip)
	GameTooltip:Show()
end)

function GayList_OnAddonCompartmentLeave()
	GameTooltip:Hide()
end
