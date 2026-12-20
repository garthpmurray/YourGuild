# Changelog

## 0.11.0

- Recipes no longer send you to the other faction's trainer when your own side has one.

## 0.10.0

- The recipe details say where a recipe comes from, for most recipes. A button gives you any recipe's Wowhead link to copy.
- The addons have their own icon, on the minimap, in the addon list and on the guild window's tab.
- The settings button is larger and matches the close button beside it.

## 0.9.0

- A player's details in the Roster now show this addon's icon if they've used it.
- The Roster shows profession levels: a player's own in their details, and what each of their other characters can craft under its name. Levels are known for characters that have used the addon.
- **Made by** shows each crafter's level in the recipe's profession.
- New, and not yet tried on a real cooldown: **Made by** shows whether a crafter's recipe with a cooldown, such as Mooncloth, is ready or how long until it is. Crafters who are online and ready come first. It appears once the addon has seen that crafter's recipe on cooldown. If yours doesn't show, please report it.
- The addon now tells you in your chat window when a guildmate has a newer version. This works from this version on, so you'll first see it when the next one is out.
- `/yg users` tells you how many players in your guild have used the addon.

## 0.8.1

- Fixed clicking a recipe you know in the search on Blizzard's Professions window. The game blocked it, so nothing opened.

## 0.8.0

- Officers can make someone a guild crafter for a profession: right-click them and pick **Guild crafter**. They get the guild's tabard by their name in the Roster and under the recipes they can make, and a notice that only they see. A profession can have several, and it doesn't change who is listed first.
- An icon on the minimap opens and closes the window. Drag it to move it, or turn it off in the settings.
- The settings in the addon's own window scroll when they don't fit.
- In the search on Blizzard's Professions window, the arrow keys move through the results and Enter opens one. A recipe you know opens in your own profession, ready to craft.
- Guild Roster: crowns show who can help, gold for the guild master and silver for officers. A bright crown means they're on, with any of their characters.
- Guild Roster: when someone is on an alt, **Online** lists it under their main. Offline characters are more faded, and the number of alts is gone.
- Guild Roster: a character with no guild now sees "You're not in a guild" instead of a message about loading.
- Fixed recipes sometimes showing no crafters after you log in or change guilds.
- Fixed the roster sometimes being slow to notice who came online, joined or left.
- Fixed saved recipes and alts sometimes being deleted when the guild list loads only in part at login.
- Fixed new and returning members sometimes not being seen, or not getting the guild's recipes, until someone else logged in.
- Fixed some crafters' recipes never reaching guildmates who log in later. New members also get them sooner, with far fewer messages.
- Fixed alts not being linked for players with many characters.
- Fixed recipes still counting as craftable after the only person who could make them left the guild.
- Fixed some item names staying blank, or missing from search, until you reload.
- Fixed an error when clicking **Back** right after typing in the search box.
- Fixed the welcome prompt sending a name or message it wasn't showing. It now has room for long messages, and closes if you leave the guild.
- Fixed **Whisper** in the Roster picking the wrong name for characters without a surname.
- Fixed the guild window's tab and **Guild recipes** seeming to do nothing when our window was already open behind them.

## 0.7.2

- YourGuild is now on CurseForge, as a beta.

## 0.7.1

- Joins and leaves are now a notice at the top of your screen instead of a line in your chat window. As before, only you see it.
- The welcome prompt now asks whether to send the message, and closes by itself after 30 seconds without sending it. You can still welcome someone later from **Joined and left**.
- The settings always have a tab back to what is still turned on.
- With everything turned off, a notice says how to turn it on again, and `/yg` opens the settings.

## 0.7.0

- Right-click someone who can make a recipe for the game's own menu, as in the Guild Roster.
- **Whisper** now fills in the same message as **Ask guild**. Both link the item, and neither lists the materials any more.
- Enchants now say who in your guild can do them when you hold the mouse over them, as items do. Alt-click works on them too.
- Guild Roster: the search looks in guild notes too, and in officer notes if you can read them.
- Guild Roster: a third click on a heading goes back to the order you started with.
- Guild Roster: **Zone or last online** now sorts by what it shows: zones from A to Z, then who was on last. Alts are listed apart while it does.
- Welcome messages each have their own box in the settings. The ones you wrote are kept.
- The recipe list now comes straight from the game's current data.

## 0.6.0

- In a recipe, click a reagent that can be crafted to see its own recipe. A Back button returns you to where you were.
- Our tab on the guild window now opens the Guild Roster instead of the page you used last.
- Fixed our tab on Blizzard's Professions window covering, or hiding under, the one from What's Training?. It now sits right under Blizzard's own tabs.

## 0.5.0

- Professions: your recipes are read when you log in. You no longer have to open each profession's window first.
- Roster: a new layout with filters on the left, the list in the middle, and a panel about the player you click.
- Roster: click a column's heading to sort by it, and again to reverse it.
- Roster: right-click a player for the game's own menu, with invite, whisper, promote and the rest.
- Roster: alts are shown on a branch under their main. Guild notes such as "alt of Aldric" count, so it works for players without the addon.
- Settings: one page called "Guild addons", with a section per addon. Welcome messages are edited there, one per line.
- Fixed a black strip outside the window's border with EllesmereUI.
- Fixed the roster not refreshing while the game has chat locked down.

## 0.4.0

- New addon: Roster. Your guild by player, with alts under their main, who joined and left, and messages to welcome new members.
- Professions: "Ask guild" fills in a guild message with the recipe and the materials you have and still need.
- You can choose which of your characters is your main.

## 0.3.0

- The window now carries your guild's name.
- Split into a core addon, YourGuild, and one addon per feature, so you can install only what you want.

## 0.2.0

- Every recipe in the game is listed, with its materials, whether or not anyone in the guild can make it.
- Search from Blizzard's Professions window, and Alt-click an item to see who can make it.
- Item tooltips end with a "Crafted by" list.
- A new window that matches EllesmereUI's WoW Forever look.

## 0.1.0

- First version. Find out who in your guild can craft an item, and whisper them.
- Guildmates with the addon share their recipes, and pass on those of crafters who are offline.
- Alts on the same account are linked automatically.
