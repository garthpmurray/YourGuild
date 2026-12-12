local addonName, ns = ...
local defaults = {}

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:SetScript("OnEvent", function(_, event, ...)
	if event == "ADDON_LOADED" and ... == addonName then
		HearthsteadDB = HearthsteadDB or {}
		for key, value in pairs(defaults) do
			if HearthsteadDB[key] == nil then
				HearthsteadDB[key] = value
			end
		end
		ns.db = HearthsteadDB
		frame:UnregisterEvent("ADDON_LOADED")
	end
end)

SLASH_HEARTHSTEAD1 = "/hearthstead"
SlashCmdList.HEARTHSTEAD = function(input)
	print(addonName .. ": " .. (input ~= "" and input or "loaded"))
end
