# Changelog

## 0.15.0

- New **Map** feature: guildmates show on your map whether you or they use OpenMap or MapUtils. Your whole guild can see where you are outside dungeons. It is on by default; turn it off in the settings. If you use OpenMap or MapUtils, turn off sharing there instead: its own setting is followed.
- The **Professions** tab opens on the search box: type what you need made. To browse, pick a profession on the left.
- Each recipe names a crafter, says whether they are online, and has a button to whisper them, or to ask the guild when they are not on.
- Recipe search finds every word you type, in any order, and ignores apostrophes and dashes: **lions strength** finds Elixir of Lion's Strength.
- Search puts names with the exact word you typed first: **bag** lists bags before Bagh Nakh.
- Search for a material, or shift-click one, to see what it is used for: **iron bar** also lists the recipes that need it, under **Uses Iron Bar**. When several materials match, click one to open its recipes.
- Searching on the **Professions** tab always covers every profession. It used to look only in the one you had picked, and could say no recipe matched when another profession had it. Picking a profession now clears the search.
- The search box has an X to clear it, and Escape does the same. The up and down arrows move through the recipes.
- **Whisper** now asks the crafter directly, instead of using the same words as **Ask guild**.
- Under **Made by**, crafters say when they are online. Click one for the game's menu, or hold the mouse over them to see what the number and **ready** mean.
- Officers can search for a member on the **Guild crafters** page.
- Help says what the addon shares with your guild.
- Long lines in Help wrap instead of being cut off.
- Crafters who can make a recipe right now come first, guild crafters before the rest.
- A profession shows **?** instead of 0% when none of its crafters has the addon. Hold the mouse over it to see why.
- Clearer labels: **known in guild** over the percentages, and **Wowhead link** on the button that gives you one.

## 0.14.0

- Officers choose guild crafters on a new **Guild crafters** page, at the foot of the Professions list. It lists every member by profession, with their level and recipes known. The right-click menu no longer has Guild crafter.
- Officers can give a guild crafter their school, such as Tribal Leatherworking, Gnomish Engineering or Armorsmith. Hold the mouse over the tabard to see it.
- The school a member learned shows as an icon by their name, once their addon shares it.

## 0.13.0

- A **?** beside the gear opens Help: how to do everything the addon can, in one page.

## 0.12.0

- **Joined and left** is now the **Guild log**, at the bottom of the Roster list, with levels, dates and a search.
- It catches what happened while you were offline, and tells leaving from being removed.
- Officers also see invites, promotions, demotions and guild crafter changes, and who made them. Who changed a guild crafter shows once that officer has this version.

## 0.11.0

- Recipes no longer send you to the other faction's trainer when your own side has one.

## 0.10.0

- Recipes say where they come from, with a Wowhead link to copy.
- The addons have their own icon.
- The settings button is larger.

## 0.9.0

- The Roster shows profession levels, and who has the addon.
- **Made by** shows each crafter's level, and whether a recipe with a cooldown is ready. Cooldowns aren't tested on a real one yet, so please report any problem.
- A chat message, only for you, when a guildmate has a newer version.
- `/yg users` counts the players in your guild who have the addon.

## 0.8.1

- Fixed recipes you know not opening from the search on Blizzard's Professions window.

## 0.8.0

- Officers can make someone a **Guild crafter**: right-click them. The guild's tabard shows by their name.
- A minimap icon opens the window.
- The search on Blizzard's Professions window works with the arrow keys and Enter.
- Roster: crowns mark the guild master and officers, and **Online** lists alts under their main.
- Fixed recipes, alts and new members sometimes going missing, or not reaching everyone in the guild.
- Fixed item names staying blank until you reload.
- Fixed the welcome prompt sending something other than what it showed.
- Fixed **Whisper** picking the wrong name for characters without a surname.
- Fixed the window opening behind Blizzard's.

## 0.7.2

- YourGuild is on CurseForge, as a beta.

## 0.7.1

- Joins and leaves show as a notice at the top of your screen, not in chat.
- The welcome prompt asks before sending, and closes after 30 seconds.
- Fixed there being no way back to the settings with everything turned off.

## 0.7.0

- Right-click a crafter for the game's own menu.
- **Whisper** and **Ask guild** fill in the same message, with a link to the item.
- Enchants show who can do them when you hover over them.
- Roster: search looks in guild notes, and a third click on a heading undoes the sorting.
- Each welcome message has its own box in the settings.

## 0.6.0

- Click a reagent to see how it's made. **Back** returns you.
- Our tab on the guild window opens the Roster.
- Fixed our tab overlapping the one from What's Training?.

## 0.5.0

- Your recipes are read when you log in, without opening each profession.
- Roster: a new layout, sorting, a right-click menu, and alts under their main. Guild notes such as "alt of Aldric" count.
- All settings are on one page.
- Fixed the roster not refreshing while the game has chat locked down.

## 0.4.0

- New addon: **Roster**. Your guild by player, who joined and left, and welcome messages.
- **Ask guild** fills in a guild message asking for a craft.
- You can choose your main.

## 0.3.0

- The window carries your guild's name.
- Split into a core addon and one per feature, so you install only what you want.

## 0.2.0

- Every recipe in the game is listed, with its materials.
- Search from Blizzard's Professions window, and Alt-click an item to see who can make it.
- Item tooltips say who can craft the item.

## 0.1.0

- First version: find out who in your guild can craft an item, and whisper them.
