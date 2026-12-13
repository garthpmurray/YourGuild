local kit = "../wow-forever-dev"
stds.forever = dofile(kit .. "/luacheck-std.lua")(kit)
std = "lua51+forever"
max_line_length = false
exclude_files = { "YourGuild/Libs/**" }
globals = {
	"YourGuild",
	"YourGuildDB", "SLASH_YOURGUILD1",
	"SLASH_YOURGUILD2",
	"BINDING_HEADER_YOURGUILD",
	"BINDING_NAME_YOURGUILD_TOGGLE",
	"YourGuild_OnAddonCompartmentClick",
}
read_globals = { "LibStub", "ChatThrottleLib", "EllesmereUI" }
