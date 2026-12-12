# Vendored libraries

Third-party code, excluded from luacheck, stylua and lua-language-server. Do not edit except where noted.

| Library | Version | Source | License |
|---|---|---|---|
| LibStub | MINOR 2 (SVN trunk, 2026-12) | https://repos.wowace.com/wow/libstub/trunk/LibStub.lua | Public domain (file header) |
| CallbackHandler-1.0 | MINOR 8 (SVN trunk, 2026-12) | https://repos.wowace.com/wow/callbackhandler/trunk/CallbackHandler-1.0/CallbackHandler-1.0.lua | none shipped; wowace library, see addon page |
| ChatThrottleLib | CTL_VERSION 32 (SVN trunk, 2026-12) | https://repos.wowace.com/wow/chatthrottlelib/trunk/ChatThrottleLib.lua | none shipped; wowace library, see addon page |
| LibSerialize | v1.2.3 (aa6e50d), LibStub MINOR 7 | https://github.com/rossnichols/LibSerialize | MIT (`LibSerialize/LICENSE`) |
| LibDeflate | 1.0.2-release (6831eda) | https://github.com/SafeteeWoW/LibDeflate | zlib (`LibDeflate/LICENSE.txt`) |
| LibDataBroker-1.1 | commit 1a63ede (2008-07-31, only revision) | https://github.com/tekkub/libdatabroker-1-1 | none shipped; public by convention |

The wowace SVN has no tags, so those three are pinned by the version number inside the file.

## Local change: LibSerialize LibStub major

`Libs/LibSerialize/LibSerialize.lua` line 571 registers as `"Hearthstead-LibSerialize"` instead of `"LibSerialize"`.
Use it only through `LibStub("Hearthstead-LibSerialize")`.
Reason: LibStub hands the highest minor to every addon sharing a major, and DBM-Core ships an older LibSerialize
that divides by zero. WoW Forever raises on any division by zero, so with DBM loaded nothing would serialize.
A private major keeps our copy isolated.
