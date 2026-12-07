# RepQuests

A reputation addon for **World of Warcraft: Forever**. It keeps every reputation quest in one place, and
shows reputation next to the other quest rewards.

## Features
- **Reputation window** (`/rep`, the minimap button, or **Quests** in the Reputation tab's faction details)
  styled like the achievements window:
  - **Summary**: how much reputation is still available from quests, per faction.
  - **Where to go**: zones ranked by how much reputation is still available there (for one faction or all),
    counting quests by where you pick them up. Expand a zone to see its quest hubs (givers standing close
    together) with map pins, and the quests at each. Uses the same filters as the rest of the window.
  - **One list per faction**: every quest your character can do, with its reputation, level, zone and status
    (done, in your log, available, needs an earlier quest, needs a higher level).
  - Click a quest to see its **quest chain** with progress, **where it starts**, a **map pin** button
    (TomTom if installed, otherwise the game's own pin), other factions it rewards and a Wowhead link.
  - **Filters**: status (available, in log, needs an earlier quest, needs a higher level, completed,
    repeatable), level (near my level, up to my level, or 10-level brackets) and zone (including your
    current zone). They also apply to the Summary, so it can answer "what rep can I get here, now".
  - **Sorting** by reputation, level, name or zone, optionally **grouped by zone**, plus a search box.
  - **Account** tab: progress across all your characters that have logged in with the addon.
  - Quests your character can never do (other race, class, side or quest branch) and profession quests are hidden.
    Repeatable and daily quests are optional.
- **Reward tiles**: reputation shows under "You will receive" in the NPC quest window and both quest logs.

## Requirements
[Questie](https://www.curseforge.com/wow/addons/questie) for the quest list. The reward tiles work without it,
for quests in your log.

## Install
Copy the `RepQuests` folder into your Forever client's `Interface/AddOns/` folder.
If you used the earlier `QuestRepReward` addon, delete that folder.

## Commands
- `/rep`: open or close the window
- `/rep minimap`: show or hide the minimap button
- `/rep config`: settings
- `/rep debug`: diagnostics for the reward tiles
