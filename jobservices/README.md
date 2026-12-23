# JOB Services Ashita v4 addon

The addon exports every supported job's level, the current main job's experience, learned spells, tracked job abilities, mission and quest progress, player currencies, and items currently present in the player's accessible item containers to `sync.json` beside the addon. It does not send game data over the network or change the game.

## Install

1. Copy the `jobservices` folder into your `Ashita\addons\` directory.  
   **Do not copy** the `Jobservices-X.X.X` folder, as this will not work.
2. In each Ashita installation, open `Ashita\addons\jobservices\config.lua` and set `character` to the character name (or leave it `''` to auto-detect the logged-in name), and set `server` to `'horizon'` or `'phoenix'`. Keeping settings in `config.lua` lets you update `jobservices.lua` later without re-entering your character or server.
3. In Ashita, load it with `/addon load jobservices` while logged into a character. The addon creates `sync.json` beside itself.
4. In JOB Services, use **Connect** or **Connect another source** for each Ashita installation and select its `Ashita\addons\jobservices\sync.json`.

JOB Services remembers all selected files and checks them every few seconds. The tracker toolbar's **Refresh** button rereads the active character's connected JSON file on demand. Each saved character also has a **Connect** or **Sync now** button beside its name. The browser asks for file access and only reads the selected JSON files. If access expires, click **Refresh** or **Sync now** to request access again to the previously selected file; use **Connect another source** only if you need to choose a different file. A fixed back-to-top button appears after scrolling down.

When reloading the addon while already logged in, zone once so the server sends fresh mission and quest log packets (`0x0056`). Open **Status → Currencies** once in-game so the server sends Conquest Points, Imperial Standing, Assault Points, Nyzul Tokens, Zeni, and stored seals (`0x0113`); Gil and currency items in your bags sync automatically. For PUP, also use a Maneuver or change jobs once so the client sends fresh automaton data.

## What is synchronized

- Learned spells and Corsair rolls reported by Ashita's spell and ability lists.
- Levels for all 18 tracked jobs, plus current EXP and EXP needed for the next level of the main job. JOB Services shows levels in the job tabs and the main-job EXP/TNL bar; abilities, traits, and merits are marked by whether their level requirement is met.
- Persistent level-up history stored in `obtained-log.json` beside `sync.json` (tracks highest level reached per job so level-ups are never duplicated across sessions, zoning, or de-levels).
- Completed and current missions (San d'Oria, Bastok, Windurst, Rise of the Zilart, Chains of Promathia, Treasures of Aht Urhgan, and Assault) and quests (San d'Oria, Bastok, Windurst, Jeuno, Other Areas, Outlands, and Aht Urhgan) captured from incoming quest/mission-log packets (`0x0056`), plus owned Key Item IDs (`keyItems`) to auto-check verifiable walkthrough steps in the current mission.
- Player currencies: Gil and bag currency items (Beastmen's Seals, Kindred's Seals, Ancient Beastcoins, Imperial Pieces, Dynamis currency) read directly from accessible containers, plus Conquest Points, Imperial Standing, Assault Points, Nyzul Tokens, Zeni, Therion Ichor, and stored seals captured from incoming Currencies I packets (`0x0113`).
- AF/relic gear and attachments found across the available item containers, plus automaton heads, frames, and attachments reported as available by the PUP job-information packet.
- Character name from `config.lua` (`character`) or Ashita's party data, plus the configured `server` label.

The sync is additive: it checks newly observed items and never clears existing tracker progress. The game client can confirm that an item is in an accessible container, but cannot prove that an item was obtained in the past and later sold, traded, or discarded. Corsair Phantom Rolls are tracked as learned abilities; other job abilities and traits are not checkboxes in the current tracker.

Configure `config.lua` separately in each Ashita installation. The tracker creates or selects a profile using the character and server in each export. Since tracker mode is derived from `server`, use `'horizon'` or `'phoenix'` as the server label. When updating the addon later, replace only `jobservices.lua` and keep your existing `config.lua`.
