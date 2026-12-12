local kit = "../wow-forever-dev"
stds.forever = dofile(kit .. "/luacheck-std.lua")(kit)
std = "lua51+forever"
max_line_length = false
exclude_files = { "Libs/**" }
globals = {
	"HearthsteadDB", "SLASH_HEARTHSTEAD1",
	"SLASH_HEARTHSTEAD2",
	"BINDING_HEADER_HEARTHSTEAD",
	"BINDING_NAME_HEARTHSTEAD_TOGGLE",
	"Hearthstead_OnAddonCompartmentClick",
}
read_globals = { "LibStub", "ChatThrottleLib", "EllesmereUI" }
