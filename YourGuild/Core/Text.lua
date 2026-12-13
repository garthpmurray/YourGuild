local _, ns = ...
local L = ns.L

-- "under 1h", "30h", "12d"; "?" when the time isn't known.
function ns.Age(seconds)
	if type(seconds) ~= "number" then
		return "?"
	elseif seconds < 3600 then
		return L.AGE_UNDER_HOUR
	elseif seconds < 172800 then
		return L.AGE_HOURS_FMT:format(math.floor(seconds / 3600))
	end
	return L.AGE_DAYS_FMT:format(math.floor(seconds / 86400))
end
