# JOB Services — Ashita v4 Companion Addon & FFXI 75-Era Progress Tracker

![Ashita v4](https://img.shields.io/badge/Ashita-v4-blue)
![Version](https://img.shields.io/badge/Addon-v1.5.7-orange)
![Servers](https://img.shields.io/badge/Servers-Phoenix%20%7C%20Horizon-teal)
![Read-Only](https://img.shields.io/badge/Mode-Read--Only%20%26%20Local-brightgreen)

**JOB Services** is a lightweight, read-only **Ashita v4** addon for *Final Fantasy XI* (75-era) that exports your character's progression to a local `sync.json` file so you can view and track everything in the **JOB Services** web tracker — covering **Jobs, Gear, Spells, Skills, Missions, Quests, Fame, Currencies, and Endgame Events** for both **Phoenix** and **Horizon**.

> **Safety & Privacy First:** This addon has **no in-game UI**, **sends no outgoing packets**, **makes no network requests**, and **never modifies game memory or gameplay**. It passively reads data already sent to your client and saves it locally to `sync.json` on your own PC.

---

## 📸 Media Preview

> *Since the Ashita addon runs silently in the background with no in-game overlay, the previews below show the JOB Services web tracker synchronized with a live character.*

<!--
HOW TO ADD YOUR SCREENSHOTS ON GITHUB:
Option A (Recommended): Create a `docs/screenshots/` folder in your GitHub repo and upload the PNG/JPG files matching the filenames below.
Option B: Edit this README directly on GitHub.com and drag-and-drop your screenshots into each section below — GitHub will automatically host them and generate the image links.
-->

### 1. Home & Ashita Sync Overview
![Home and Ashita Sync](<img width="1464" height="1143" alt="image" src="https://github.com/user-attachments/assets/5da0f8f5-26c7-441e-8630-3129d38bcc23" />

)
*Saved character profiles (separated per server), live Ashita `sync.json` sync status, and header currency bar.*

### 2. Jobs, Gear, Spells & Skills
![Jobs Gear and Spells](<img width="1471" height="1114" alt="image" src="https://github.com/user-attachments/assets/c89f8463-31f9-4028-8e1a-9af5b3d61be6" />
)
*Per-job level & EXP bar, AFv1 / AFv1+1 / AFv2 (Relic) / AFv2+1 tracking, spells with NPC/Quest/Drop tags, BST Jug Pets, PUP Automaton equipment & attachments, and Combat/Magic Skills with next Weapon Skill unlocks.*

### 3. Missions & Currency Shops
![Missions and Currency Shops](<img width="1461" height="1123" alt="image" src="https://github.com/user-attachments/assets/98e02321-4876-46ea-bb6f-b7e36a584e10" />
<img width="1458" height="1145" alt="image" src="https://github.com/user-attachments/assets/a37f81b0-aeb4-4936-a2b2-8bbbea9d48da" />
)
*Mission tracking across all three Nations, Zilart, Chains of Promathia, Aht Urhgan, and Assaults — with active walkthrough steps, multi-item reward icons, and Conquest Points / Imperial Standing / Assault shops.*

### 4. Quests, Fame & Walkthrough Auto-Check
![Quests and Fame Tracking](<img width="1235" height="520" alt="image" src="https://github.com/user-attachments/assets/44d9815a-bfa9-479f-8c9e-e85fbce1e793" />
)
*Quests grouped by required Fame (with Fame Checker NPC auto-sync), expandable active walkthrough steps automatically crossed off from Key Items & inventory, repeatable indicators, and live reset timers.*

### 5. Endgame Events & Global Search
![Events and Global Search](<img width="1287" height="783" alt="image" src="https://github.com/user-attachments/assets/034b0d28-994d-411f-83fb-67efa2207f78" />
<img width="1237" height="545" alt="image" src="https://github.com/user-attachments/assets/05da8ee6-4668-49b4-8473-0f1cc297e4c5" />
)
*Server-aware Endgame Events (Dynamis, Limbus, Sky, Sea, KSNM/BCNM/ENM, plus Phoenix HNM/Salvage/Nyzul/Einherjar/ZNM or Horizon HENM) with personal lockout timers and instant Global Search.*

---

## ✨ What the Addon Does (Exact Technical Breakdown)

When loaded in Ashita v4 (`/addon load jobservices`), the addon periodically scans your logged-in character's read-only client state every 5 seconds and writes two local JSON files inside `Ashita\addons\jobservices\`:

| File | Purpose |
| :--- | :--- |
| `sync.json` | Current character snapshot read by the JOB Services web tracker. |
| `obtained-log.json` | Local history of newly obtained gear, spells, attachments, and highest level reached per job (prevents duplicates across sessions or de-levels). |

### Data Exported Locally
- **Server & Character:** Automatically detects **Phoenix** or **Horizon** from Ashita's boot config, install path, or login message (can also be overridden in `config.lua`).
- **Jobs & Experience:** Levels for all 18 jobs (WAR through PUP) plus current main-job EXP and TNL.
- **Combat, Magic & Automaton Skills:** Captured from incoming skill update packets (`0x0062`) and persisted across job changes.
- **Spells & Job Abilities:** Learned spells, songs, ninjutsu, blue magic, avatars, and Corsair Phantom Rolls from Ashita's spell/ability lists.
- **Equipment & Puppetmaster Data:** Tracked AFv1 / AFv1+1 / AFv2 / AFv2+1 / Relic weapons & accessories across accessible item containers, plus Puppetmaster automaton heads, frames, attachments, and currently equipped automaton parts (`0x0044`).
- **Missions, Quests & Key Items:** Completed and active missions & quests from incoming log packets (`0x0056`), plus owned Key Item IDs to auto-check completed walkthrough steps.
- **Regional Fame:** Passively captured when speaking to any regional Fame Checker NPC (`0x0032` / `0x0034`) or via `!fame` chat output.
- **Currencies:** Gil and bag currencies (Beastmen's/Kindred's Seals, Ancient Beastcoins, Imperial Pieces, Dynamis currency) from inventory, plus Conquest Points, Imperial Standing, Assault Points, Nyzul Tokens, Zeni, Therion Ichor, and NPC-stored seals when opening **Status → Currencies** (`0x0113`) or zoning (`0x005E`).

### What the Addon Does NOT Do
- ❌ Does **not** send or inject any outgoing packets (`packet_out` is never registered).
- ❌ Does **not** automate any gameplay, movement, targeting, chatting, or actions.
- ❌ Does **not** connect to the internet or transmit any character/account data to any external server.
- ❌ Does **not** render any in-game overlay or modify game files.

---

## 📦 Installation

1. **Download the latest release** from the [Releases](../../releases) page (or clone this repository).
2. **Install the addon:**  
   Copy the `jobservices` folder into your `Ashita\addons\` directory.  
   > **Important:** **Do not copy** the `Jobservices-X.X.X` folder, as this will not work. Your final path must look like:
   > ```text
   > Ashita\addons\jobservices\jobservices.lua
   > ```
3. **Load the addon in-game:**  
   Log into your character and run:
   ```text
   /addon load jobservices
   ```
   *(Optional: add `/addon load jobservices` to your Ashita startup script to load it automatically.)*
4. **Refresh in-game data (first time or after reload):**
   - **Zone once** so the server sends your full mission and quest logs.
   - Open **Status → Currencies** once so the server sends Conquest Points, Imperial Standing, Assault Points, Nyzul Tokens, Zeni, and NPC-stored seals.
   - *(Optional)* Speak once to a regional **Fame Checker NPC** to sync your Fame level (1–9).
   - *(PUP only)* Use a **Maneuver** or change jobs once to sync your equipped Automaton setup.
5. **Connect `sync.json` in JOB Services:**  
   Open the JOB Services web tracker in Chrome or Edge, click **Connect** (or **Connect another source**) under **Saved Characters**, and select:
   ```text
   Ashita\addons\jobservices\sync.json
   ```

---

## ⚙️ Optional Configuration (`config.lua`)

Server and character detection work **automatically** out of the box. You only need to edit `Ashita\addons\jobservices\config.lua` if you want to override them manually:

```lua
return {
    character = '', -- Leave empty to auto-detect your logged-in character name
    server = '',    -- Leave empty for auto-detect, or set 'phoenix' / 'horizon'
};
```

When updating the addon to a newer version, replace `jobservices.lua` and keep your existing `config.lua` and `obtained-log.json`.

---

## 🔄 How Sync Works

- **Additive & Safe:** Syncing only checks off newly observed items, spells, missions, and quests — it never unchecks progress you marked manually.
- **100% Local in Browser:** The web tracker uses your browser's local file permission (Chrome / Edge) to reread `sync.json` automatically every few seconds. If file permission expires after restarting your browser, simply click **Refresh** or **Sync now**.

---

## 📄 Credits & Support

- **Author:** Maestrel
- **Supported Platform:** Ashita v4 (Final Fantasy XI 75-era — Phoenix & Horizon)
- If you encounter a bug or a server-specific difference, please open an issue on GitHub!
