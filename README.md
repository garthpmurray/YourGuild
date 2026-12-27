# YourGuild

Guild addons for World of Warcraft: Forever. In the game they take your guild's name, such as `<Night Watch> Professions`.

- **Professions** shows every recipe in the game and who in your guild can make it. Whisper a crafter, or ask the whole guild.
- **Roster** lists your guild by player, with alts under their main. It also shows who joined and left, and helps you welcome new members.
- **Map** shows guildmates on your map if you use OpenMap or MapUtils, whichever of the two they use.

They look like EllesmereUI if you use it, and like Blizzard's own windows if you don't.

![The Professions window, searching for bags](docs/images/professions.png)

## Install

The easy way is the CurseForge app: search for [YourGuild](https://www.curseforge.com/wow/addons/yourguild) and click **Install**. Then start the game and type `/yg`.

To install it by hand:

1. **Quit the game completely.** Typing `/reload` is not enough for a new addon.
2. Download the zip, open it, and copy its five `YourGuild` folders into the game's AddOns folder:
   - **Windows:** `C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns`
   - **Mac:** `/Applications/World of Warcraft/_forever_/Interface/AddOns`

   If there is no `AddOns` folder, make one.
3. Start the game. On the character screen, click **AddOns** and check that all five are turned on.
4. Log in and type `/yg`.

It should look like this. If you see a folder called `YourGuild-` and a version number there, the five folders are one level too deep: move them up.

```
_forever_
└── Interface
    └── AddOns
        ├── YourGuild
        ├── YourGuild_Map
        ├── YourGuild_Professions
        ├── YourGuild_Roster
        └── YourGuild_Sources
```

`YourGuild` is always needed. Leave out `YourGuild_Map`, `YourGuild_Professions` or `YourGuild_Roster` if you don't want that one. Without `YourGuild_Sources`, recipes don't say where they come from.

### Update

The CurseForge app does it for you. By hand: quit the game, delete the old `YourGuild` folders, and copy in the new ones. Your settings are kept.

## Use

| To do this | Do this |
|---|---|
| Open or close the window | `/yg`, the minimap icon, the addon menu by the minimap, or the tab on the guild window |
| Move or hide the minimap icon | Drag it around the edge, or turn it off in the settings |
| Find who can make something | Search for it on the **Professions** tab, or type `/yg` and its name, such as `/yg silk bag` |
| See what a material is used for | Search for the material on the **Professions** tab, or shift-click it while the cursor is in the search box |
| Search from the Professions window | Type in the **Who can make…** box we add to the game's window, pick a result with the arrow keys and press Enter. A recipe you know opens ready to craft |
| See who can make an item | Hold the mouse over it, or Alt-click it. Enchants work too |
| See how a reagent is made | Click it in a recipe. **Back** returns you |
| See where a recipe comes from | Pick it and look under its name: who trains, sells or drops it. We have most of them. **Wowhead link** gives you a link to copy for any recipe |
| Ask the guild for a craft | **Ask guild** on a recipe. It fills in the chat box, and you press Enter |
| Sort the list | Click a column's heading in the roster, again to reverse it, and a third time to undo it |
| Find an officer | Look for a crown in the roster: gold for the guild master, silver for officers. It's bright when they're on, with any character |
| Invite, whisper or promote someone | Right-click them in the roster, or click them under a recipe they can make |
| See a crafter's school | Hold the mouse over the tabard by their name for the school they were chosen for, or over the icon before it for the school they learned |
| Make someone a guild crafter (officers) | **Guild crafters** at the foot of the Professions list, then **Set guild crafter** by their name. For Leatherworking, Blacksmithing and Engineering, pick their school too, such as Tribal. The guild's tabard shows by their name |
| See if a crafter's cooldown is over | Pick the recipe and look under **Made by**: it says **ready**, or how long until then. It shows once the addon has seen their recipe on cooldown |
| See profession levels | Click a player in the roster for theirs, with what their other characters can craft below. Levels are known for characters that have used the addon |
| See who has the addon | Click a player in the roster: this addon's icon shows in their details if they've used it. `/yg users` gives the number of players |
| See who joined or left | **Guild log** in the roster, with levels and dates. Hold the mouse over a line for the time |
| See who invited, promoted or removed someone (officers) | **Guild log** in the roster: officers also see invites, promotions and guild crafter changes, and who made each |
| Choose your main | Click your character in the roster, then **Make main** |
| Link an alt without the addon | Write `alt of` and the main's name in its guild note, such as `alt of Aldric` |
| See guildmates on the map | Use [OpenMap](https://www.curseforge.com/wow/addons/openmap) or [MapUtils](https://www.curseforge.com/wow/addons/maputils). Hold the mouse over a dot for who it is |
| Change settings | The gear in the window's corner |

Most of this is in the game too: click the **?** beside the gear.

![The Roster, with a player selected](docs/images/roster.png)

### Why is someone missing?

- **Recipes** are known only for guildmates who have the addon. The more of you who install it, the more it knows. Guildmates pass recipe lists on, so a crafter doesn't have to be online.
- **Alts** are linked for players who have the addon, and from guild notes such as `alt of Aldric` or `Aldric's alt`.
- **Dots on the map** show guildmates who have this addon, or who share their place in OpenMap or MapUtils. Nobody shows while they're in a dungeon, or if they turned sharing off in their map addon. Turning off guild members in OpenMap hides these dots too.

### Guild crafters

Officers can name guild crafters for each profession, so everyone knows who gets the guild's materials first. There can be several for one profession. The guild master can do it too, and so can any rank with the officer permission in the game's rank settings. Whoever is chosen gets a notice that only they see. A crafter in Leatherworking, Blacksmithing or Engineering can also be given their school, such as Tribal Leatherworking or Gnomish Engineering. Hold the mouse over the tabard to see it: "Guild crafter: Leatherworking (Tribal)".

The **Guild crafters** page, for officers only, lists every member by profession, with their level and the share of its recipes they know. Members without the addon are listed too, but their level and recipes can't be known.

The school a member learned shows as its icon by their name, chosen or not, once their addon shares it. Hold the mouse over it for its name.

### Welcome messages

Write your own in the settings. `{name}` becomes the new member's name. The addon offers one when someone joins and sends it only when you click.

![The settings page in EllesmereUI](docs/images/settings.png)

### Without EllesmereUI

![The Professions window in Blizzard's style](docs/images/plain.png)

## What it shares

The addon sends your professions, the recipes you know, the school you learned (such as Tribal Leatherworking), and which characters in the guild are yours. For officers, it also sends who the guild crafters are. It sends them through the game's own guild channel, so only your guild gets them.

It also sends where you are, outside dungeons, so your guild can see you on the map. To stop that, turn off **Map** in the settings. If you use OpenMap or MapUtils, turn off sharing there instead: it sends your place itself, even with **Map** off. Nothing leaves the game.

## Something broke

Leave a comment on the addon's [CurseForge page](https://www.curseforge.com/wow/addons/yourguild), or open an issue in this repository. Say what you were doing, and include the error text and the version number from the AddOns list.

## Work on it

```sh
luajit tests/run.lua        # the unit tests, from the repo's root
scripts/build-zip.sh out.zip
scripts/build-catalog.py 1.60.1.71346   # after a game patch: the recipe list, for that client build
scripts/build-sources.py 1.60.1.71346   # the same for where recipes come from; also for newer recordings
python3 tests/test_build_sources.py     # its tests
```

The recipe list is generated from the game's own data tables, read from [wago.tools](https://wago.tools). Where recipes come from is data from [Efficient Games](https://efficient.games), licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), and from [Warcraft Wiki](https://warcraft.wiki.gg), licensed under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/), shortened by us. Know a source it lacks? Add it to `scripts/sources-extra.csv`.

To make a release:

1. On a branch, describe the change under a `## 0.0.0` heading at the top of [CHANGELOG.md](CHANGELOG.md). Leave the version numbers alone.
2. Open a pull request and label it `bump:patch`, `bump:minor` or `bump:major`.
3. Merge it. GitHub Actions sets the version in the addons and the changelog, tags it, publishes the zip and uploads it to CurseForge as a full release. If only the upload fails, run **Upload to CurseForge** from the Actions tab with the version.

The code is under the [MIT licence](LICENSE). The libraries in `YourGuild/Libs` have [their own](YourGuild/Libs/README.md), and so does [the recipe source data](YourGuild_Sources/DATA-LICENSE.md).
