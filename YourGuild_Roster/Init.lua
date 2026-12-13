local _, ns = ...

-- What the core offers (ns.Core, ns.UI, ns.Roster and so on) reads through from its table; what we set here stays ours.
setmetatable(ns, { __index = YourGuild })
ns.Members = {} -- this feature's own pieces; ns.Roster is the core's
