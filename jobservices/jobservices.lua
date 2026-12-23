addon.name = 'jobservices';
addon.author = 'Maestrel';
addon.version = '0.5.8';
addon.desc = 'Exports job levels, experience, combat/magic skills, learned spells, tracked job abilities, mission & quest progress, player currencies, persistent obtained log, and currently held items for JOB Services (with automatic Phoenix/Horizon server detection).';

require 'common';

local json = require 'json';
local outputPath = addon.path .. '/sync.json';
local logPath = addon.path .. '/obtained-log.json';
local configPath = addon.path .. '/config.lua';

local SERVER_DISPLAY = {
    horizon = 'Horizon',
    phoenix = 'Phoenix',
};

local function loadConfig()
    local probe = io.open(configPath, 'rb');
    if probe == nil then
        return { character = '', server = '' }, nil;
    end
    probe:close();

    local loader, loadErr = loadfile(configPath);
    if loader == nil then
        return nil, ('Could not load config.lua (%s). Fix config.lua or remove it to use automatic server detection.'):format(tostring(loadErr));
    end

    local ok, config = pcall(loader);
    if not ok or type(config) ~= 'table' then
        return nil, ('Invalid config.lua (%s). It must return a table with character and server.'):format(tostring(config));
    end

    return {
        character = type(config.character) == 'string' and config.character:gsub('^%s*(.-)%s*$', '%1') or '',
        server = type(config.server) == 'string' and config.server:gsub('^%s*(.-)%s*$', '%1') or '',
    }, nil;
end

local userConfig, configLoadError = loadConfig();
local CHARACTER_NAME = userConfig and userConfig.character or '';
local CONFIG_SERVER = userConfig and userConfig.server or '';
local detectedServerMode = nil;
local detectedServerSource = nil;

local function matchServerKeyword(value)
    if type(value) ~= 'string' or value == '' then
        return nil;
    end
    local lower = string.lower(value);
    if lower:find('horizon', 1, true) then
        return 'horizon';
    end
    if lower:find('phoenix', 1, true) then
        return 'phoenix';
    end
    return nil;
end

local function readBootConfigString(configMgr, section, key)
    local ok, val = pcall(function () return configMgr:GetString('boot', section, key); end);
    if ok and type(val) == 'string' and val ~= '' then
        return val;
    end
    local okC, valC = pcall(function () return configMgr:GetCString('boot', section, key); end);
    if okC and type(valC) == 'string' and valC ~= '' then
        return valC;
    end
    return nil;
end

local function detectServerFromEnvironment()
    -- 1. Ashita v4 boot configuration (--server argument in xiloader boot command).
    local okMgr, configMgr = pcall(function () return AshitaCore:GetConfigurationManager(); end);
    if okMgr and configMgr ~= nil then
        local checks = {
            { 'ashita.boot', 'command' },
            { 'ffxi.boot', 'command' },
            { 'ashita.boot', 'file' },
            { 'ashita.boot', 'script' },
        };
        for _, pair in ipairs(checks) do
            local val = readBootConfigString(configMgr, pair[1], pair[2]);
            local matched = matchServerKeyword(val);
            if matched ~= nil then
                return matched, 'Ashita boot config';
            end
        end
    end

    -- 2. Addon or Ashita install path (e.g. ...\HorizonXI\Game\addons\... or ...\PhoenixXI\...).
    local fromAddonPath = matchServerKeyword(addon.path);
    if fromAddonPath ~= nil then
        return fromAddonPath, 'addon install path';
    end
    local okPath, installPath = pcall(function () return AshitaCore:GetInstallPath(); end);
    if okPath then
        local fromInstall = matchServerKeyword(installPath);
        if fromInstall ~= nil then
            return fromInstall, 'Ashita install path';
        end
    end

    return nil, nil;
end

local function resolveServer()
    local cfgLower = string.lower(CONFIG_SERVER);
    if cfgLower == 'horizon' or cfgLower == 'phoenix' then
        return cfgLower, SERVER_DISPLAY[cfgLower], 'config.lua';
    end
    if detectedServerMode == nil then
        detectedServerMode, detectedServerSource = detectServerFromEnvironment();
    end
    if detectedServerMode ~= nil then
        return detectedServerMode, SERVER_DISPLAY[detectedServerMode], detectedServerSource;
    end
    return nil, nil, nil;
end

local lastScan = 0;
local lastPayload = nil;
local lastWriteError = nil;
local lastConfigError = nil;
local lastCharacter = nil;
local PUP_JOB_ID = 18;
local PUP_HEAD_FRAME_ITEM_BASE = 0x2000;
local PUP_FRAME_ITEM_BASE = 0x2020;
local PUP_ATTACHMENT_ITEM_BASE = 0x2100;
local PUP_ATTACHMENT_COUNT = 12;
local MISSION_NONE = 0xFFFF;
local NATION_KEYS = {
    [0] = 'sandoria',
    [1] = 'bastok',
    [2] = 'windurst',
};
local automatonItemIds = {};
local automatonEquipped = nil;
local hasMissionData = false;
local loggedMissionCapture = false;
local missionData = {
    nation = nil,
    current = {},
    completed = {},
};
local hasQuestData = false;
local loggedQuestCapture = false;
local questData = {
    current = {},
    completed = {},
};
local hasCurrencyMenuData = false;
local currencyMenuData = {};
local packetGilAmount = nil;
local pendingConquestPoints = nil;
local combatSkillPacketData = {};
local sessionFameData = {};
local TRACKED_SKILL_IDS = {
    1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12,
    22, 23, 24,
    25, 26, 27, 28, 29, 30, 31,
    32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43,
};
local CURRENCY_ITEM_KEYS = {
    [1126] = 'beastmenSealsInv',
    [1127] = 'kindredSealsInv',
    [1875] = 'ancientBeastcoinsInv',
    [2184] = 'imperialBronze',
    [2185] = 'imperialSilver',
    [2186] = 'imperialMythril',
    [2187] = 'imperialGold',
    [1452] = 'oBronzepiece',
    [1453] = 'mSilverpiece',
    [1454] = 'rGoldpiece',
    [1449] = 'tWhiteshell',
    [1450] = 'lJadeshell',
    [1451] = 'rStripeshell',
    [1455] = 'oneByne',
    [1456] = 'hundredByne',
    [1457] = 'tenThousandByne',
};
local QUEST_CURRENT_PORTS = {
    [0x0050] = 'sandoria',
    [0x0058] = 'bastok',
    [0x0060] = 'windurst',
    [0x0068] = 'jeuno',
    [0x0070] = 'otherAreas',
    [0x0078] = 'outlands',
};
local QUEST_COMPLETED_PORTS = {
    [0x0090] = 'sandoria',
    [0x0098] = 'bastok',
    [0x00A0] = 'windurst',
    [0x00A8] = 'jeuno',
    [0x00B0] = 'otherAreas',
    [0x00B8] = 'outlands',
};
local JOB_KEYS = {
    'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST',
    'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP',
};
local JOB_NAMES = {
    WAR = 'Warrior', MNK = 'Monk', WHM = 'White Mage', BLM = 'Black Mage',
    RDM = 'Red Mage', THF = 'Thief', PLD = 'Paladin', DRK = 'Dark Knight',
    BST = 'Beastmaster', BRD = 'Bard', RNG = 'Ranger', SAM = 'Samurai',
    NIN = 'Ninja', DRG = 'Dragoon', SMN = 'Summoner', BLU = 'Blue Mage',
    COR = 'Corsair', PUP = 'Puppetmaster',
};
local OBTAINED_LOG_MAX = 300;
local obtainedLogStore = nil;
local lastLogWriteError = nil;

local trackedAbilities = {
    ["Corsair's Roll"] = true,
    ["Ninja Roll"] = true,
    ["Hunter's Roll"] = true,
    ["Chaos Roll"] = true,
    ["Magus's Roll"] = true,
    ["Healer's Roll"] = true,
    ["Drachen Roll"] = true,
    ["Choral Roll"] = true,
    ["Monk's Roll"] = true,
    ["Beast Roll"] = true,
    ["Samurai Roll"] = true,
    ["Evoker's Roll"] = true,
    ["Rogue's Roll"] = true,
    ["Warlock's Roll"] = true,
    ["Fighter's Roll"] = true,
    ["Puppet Roll"] = true,
    ["Gallant's Roll"] = true,
    ["Wizard's Roll"] = true,
};

local function addName(names, seen, name)
    if type(name) == 'string' and name ~= '' and not seen[name] then
        seen[name] = true;
        names[#names + 1] = name;
    end
end

local function collectItems(player)
    local names, seen = {}, {};
    local inventory = AshitaCore:GetMemoryManager():GetInventory();
    local resources = AshitaCore:GetResourceManager();

    for container = 0, 17 do
        local maxSlots = inventory:GetContainerCountMax(container);
        if maxSlots > 0 and maxSlots <= 80 then
            for slot = 1, maxSlots do
                local item = inventory:GetContainerItem(container, slot);
                if item ~= nil and item.Id > 0 and item.Count > 0 then
                    local resource = resources:GetItemById(item.Id);
                    if resource ~= nil and resource.Name ~= nil then
                        addName(names, seen, resource.Name[1]);
                    end
                end
            end
        end
    end

    if player:GetMainJob() == PUP_JOB_ID or player:GetSubJob() == PUP_JOB_ID then
        for _, itemId in ipairs(automatonItemIds) do
            local item = resources:GetItemById(itemId);
            if item ~= nil and item.Name ~= nil then
                addName(names, seen, item.Name[1]);
            end
        end
    end

    table.sort(names);
    return names;
end

local function collectSpells(player)
    local names, seen = {}, {};
    local resources = AshitaCore:GetResourceManager();

    for spellId = 0, 2048 do
        local spell = resources:GetSpellById(spellId);
        if spell ~= nil and player:HasSpell(spellId) and spell.Name ~= nil then
            addName(names, seen, spell.Name[1]);
        end
    end

    table.sort(names);
    return names;
end

local function collectAbilities(player)
    local names, seen = {}, {};
    local resources = AshitaCore:GetResourceManager();

    for abilityId = 0x200, 0x600 do
        local ability = resources:GetAbilityById(abilityId);
        if ability ~= nil and ability.Name ~= nil then
            local name = ability.Name[1];
            if trackedAbilities[name] and player:HasAbility(ability.Id) then
                addName(names, seen, name);
            end
        end
    end

    table.sort(names);
    return names;
end

local function collectJobLevels(player)
    local levels = {};
    for jobId, jobKey in ipairs(JOB_KEYS) do
        levels[#levels + 1] = {
            job = jobKey,
            level = player:GetJobLevel(jobId),
        };
    end
    return levels;
end

local function collectKeyItems(player)
    local ids = {};
    local ok = pcall(function () return player:HasKeyItem(1); end);
    if not ok then
        return ids;
    end
    for keyId = 1, 3072 do
        if player:HasKeyItem(keyId) then
            ids[#ids + 1] = keyId;
        end
    end
    return ids;
end

local function readUInt16(data, offset)
    local b1, b2 = data:byte(offset + 1, offset + 2);
    if b2 == nil then
        return nil;
    end
    return b1 + b2 * 0x100;
end

local function readUInt32(data, offset)
    local b1, b2, b3, b4 = data:byte(offset + 1, offset + 4);
    if b4 == nil then
        return nil;
    end
    return b1 + b2 * 0x100 + b3 * 0x10000 + b4 * 0x1000000;
end

local function readInt32(data, offset)
    local value = readUInt32(data, offset);
    if value == nil then
        return nil;
    end
    if value >= 0x80000000 then
        return value - 0x100000000;
    end
    return value;
end

local function hasBit(value, bitIndex)
    return value ~= nil and (math.floor(value / (2 ^ bitIndex)) % 2 == 1);
end

local function readBitIndices(data, offset, bitCount)
    local indices = {};
    local wordCount = math.floor(bitCount / 32);
    for word = 0, wordCount - 1 do
        local flags = readUInt32(data, offset + word * 4);
        if flags ~= nil and flags > 0 then
            for bitIndex = 0, 31 do
                if math.floor(flags / (2 ^ bitIndex)) % 2 == 1 then
                    indices[#indices + 1] = word * 32 + bitIndex;
                end
            end
        end
    end
    return indices;
end

local function resetCharacterSessionData()
    automatonItemIds = {};
    automatonEquipped = nil;
    hasMissionData = false;
    loggedMissionCapture = false;
    missionData = {
        nation = nil,
        current = {},
        completed = {},
    };
    hasQuestData = false;
    loggedQuestCapture = false;
    questData = {
        current = {},
        completed = {},
    };
    hasCurrencyMenuData = false;
    currencyMenuData = {};
    packetGilAmount = nil;
    pendingConquestPoints = nil;
    combatSkillPacketData = {};
    sessionFameData = {};
end

local function markMissionDataCaptured()
    hasMissionData = true;
    if not loggedMissionCapture then
        loggedMissionCapture = true;
        print('[jobservices] Mission data captured and ready to sync.');
    end
end

local function markQuestDataCaptured()
    hasQuestData = true;
    if not loggedQuestCapture then
        loggedQuestCapture = true;
        print('[jobservices] Quest data captured and ready to sync.');
    end
end

-- Packet 0x056 carries current and completed mission and quest logs by Port.
local function captureMissionLog(data)
    if type(data) ~= 'string' or #data < 0x26 then
        return;
    end

    local port = readUInt16(data, 0x24);
    local currentQuestArea = QUEST_CURRENT_PORTS[port];
    if currentQuestArea ~= nil then
        questData.current[currentQuestArea] = readBitIndices(data, 0x04, 256);
        markQuestDataCaptured();
        return;
    end
    local completedQuestArea = QUEST_COMPLETED_PORTS[port];
    if completedQuestArea ~= nil then
        questData.completed[completedQuestArea] = readBitIndices(data, 0x04, 256);
        markQuestDataCaptured();
        return;
    end

    if port == 0x00D0 then
        missionData.completed.sandoria = readBitIndices(data, 0x04, 64);
        missionData.completed.bastok = readBitIndices(data, 0x0C, 64);
        missionData.completed.windurst = readBitIndices(data, 0x14, 64);
        missionData.completed.zilart = readBitIndices(data, 0x1C, 64);
        markMissionDataCaptured();
    elseif port == 0x00D8 then
        missionData.completed.toau = readBitIndices(data, 0x04, 64);
        markMissionDataCaptured();
    elseif port == 0x00C0 then
        questData.completed.ahtUrhgan = readBitIndices(data, 0x04, 128);
        missionData.completed.assault = readBitIndices(data, 0x14, 128);
        markQuestDataCaptured();
        markMissionDataCaptured();
    elseif port == 0x0080 then
        questData.current.ahtUrhgan = readBitIndices(data, 0x04, 128);
        local curAssault = readUInt16(data, 0x14);
        local curToau = readUInt16(data, 0x18);
        missionData.current.assault = (curAssault ~= nil and curAssault > 0 and curAssault < MISSION_NONE) and curAssault or nil;
        missionData.current.toau = (curToau ~= nil and curToau < MISSION_NONE) and curToau or nil;
        markQuestDataCaptured();
        markMissionDataCaptured();
    elseif port == 0xFFFF then
        local nationId = data:byte(0x04 + 1);
        local nationKey = NATION_KEYS[nationId];
        local curNation = readUInt16(data, 0x08);
        local curZilart = readUInt16(data, 0x0C);
        local curCop = readUInt32(data, 0x10);
        local tales = readUInt16(data, 0x1A);

        missionData.nation = nationKey;
        missionData.current.sandoria = nil;
        missionData.current.bastok = nil;
        missionData.current.windurst = nil;
        if nationKey ~= nil and curNation ~= nil and curNation < MISSION_NONE then
            missionData.current[nationKey] = curNation;
        end

        if hasBit(tales, 0) or curZilart == nil or curZilart >= MISSION_NONE then
            missionData.current.zilart = nil;
        else
            missionData.current.zilart = curZilart;
        end

        if hasBit(tales, 3) or curCop == nil or curCop == 0 or curCop >= MISSION_NONE then
            missionData.current.cop = nil;
        else
            missionData.current.cop = curCop;
        end

        markMissionDataCaptured();
    end
end

-- Packet 0x062 carries combat & magic skill levels starting at offset 0x80 (uint16 per skill ID; bit 15 = capped).
-- FFXI sends 0 (or job-capped values) for skills inactive on the current job, so keep the highest observed value per character.
local function captureCombatSkills(data)
    if type(data) ~= 'string' or #data < (0x80 + 44 * 2) then
        return;
    end
    for _, skillId in ipairs(TRACKED_SKILL_IDS) do
        local raw = readUInt16(data, 0x80 + skillId * 2);
        if raw ~= nil then
            local val = raw % 0x8000;
            local key = tostring(skillId);
            local prev = combatSkillPacketData[key] or 0;
            if val > prev then
                combatSkillPacketData[key] = val;
            end
        end
    end
end

local function readMemoryCombatSkill(player, skillId)
    local ok, skillObj = pcall(function () return player:GetCombatSkill(skillId); end);
    if not ok or skillObj == nil then
        return nil;
    end
    local okSkill, val = pcall(function () return skillObj:GetSkill(); end);
    if okSkill and type(val) == 'number' and val >= 0 then
        return val % 0x8000;
    end
    local okRaw, raw = pcall(function () return skillObj:GetRaw(); end);
    if okRaw and type(raw) == 'number' and raw >= 0 then
        return raw % 0x8000;
    end
    return nil;
end

local function collectSkills(player)
    local skills = {};
    local hasAny = false;
    for _, skillId in ipairs(TRACKED_SKILL_IDS) do
        local key = tostring(skillId);
        local val = combatSkillPacketData[key] or 0;
        local memVal = readMemoryCombatSkill(player, skillId);
        if memVal ~= nil and memVal > val then
            val = memVal;
            combatSkillPacketData[key] = val;
        end
        if val > 0 then
            skills[key] = val;
            hasAny = true;
        end
    end
    if not hasAny then
        return nil;
    end
    return skills;
end

local function collectQuests()
    if not hasQuestData then
        return nil;
    end

    local result = {
        current = {},
        completed = {},
    };
    for key, list in pairs(questData.current) do
        local copy = {};
        for index, questId in ipairs(list) do
            copy[index] = questId;
        end
        result.current[key] = copy;
    end
    for key, list in pairs(questData.completed) do
        local copy = {};
        for index, questId in ipairs(list) do
            copy[index] = questId;
        end
        result.completed[key] = copy;
    end
    return result;
end

local NATION_CP_KEYS = {
    sandoria = 'conquestSandoria',
    bastok = 'conquestBastok',
    windurst = 'conquestWindurst',
};

local function resolveHomeNationKey()
    if missionData.nation ~= nil and NATION_CP_KEYS[missionData.nation] ~= nil then
        return missionData.nation;
    end
    local memory = AshitaCore:GetMemoryManager();
    if memory ~= nil then
        local player = memory:GetPlayer();
        if player ~= nil then
            local ok, nat = pcall(function () return player:GetNation(); end);
            if ok and NATION_KEYS[nat] ~= nil then
                return NATION_KEYS[nat];
            end
        end
        local party = memory:GetParty();
        if party ~= nil then
            local ok, nat = pcall(function () return party:GetMemberNation(0); end);
            if ok and NATION_KEYS[nat] ~= nil then
                return NATION_KEYS[nat];
            end
        end
    end
    return nil;
end

local function applyPendingConquestPoints()
    if pendingConquestPoints == nil then
        return;
    end
    local nationKey = resolveHomeNationKey();
    if nationKey ~= nil and NATION_CP_KEYS[nationKey] ~= nil then
        currencyMenuData[NATION_CP_KEYS[nationKey]] = pendingConquestPoints;
        hasCurrencyMenuData = true;
        pendingConquestPoints = nil;
    end
end

-- Packet 0x005E (Conquest / Besieged Map) is sent on zone and Region Info -> Conquest/Besieged,
-- carrying home-nation Conquest Points (0x90) and Imperial Standing (0xB0) on both Phoenix and HorizonXI.
local function captureConquestMap(data)
    if type(data) ~= 'string' or #data < 0x94 then
        return;
    end
    local cp = readUInt32(data, 0x90);
    if type(cp) == 'number' and cp >= 0 and cp < 0x80000000 then
        local nationKey = resolveHomeNationKey();
        if nationKey ~= nil and NATION_CP_KEYS[nationKey] ~= nil then
            currencyMenuData[NATION_CP_KEYS[nationKey]] = cp;
            pendingConquestPoints = nil;
        else
            pendingConquestPoints = cp;
        end
        hasCurrencyMenuData = true;
    end
    if #data >= 0xB4 then
        local is = readUInt32(data, 0xB0);
        if type(is) == 'number' and is >= 0 and is < 0x80000000 then
            currencyMenuData.imperialStanding = is;
            hasCurrencyMenuData = true;
        end
    end
end

-- Packets 0x0020 (Inventory Item) and 0x001E (Inventory Modify) carry Gil updates for bag 0, slot 0.
local function captureGilPacket(packetId, data)
    if type(data) ~= 'string' then
        return;
    end
    if packetId == 0x0020 and #data >= 0x10 then
        local itemId = readUInt16(data, 0x0C);
        local bag = data:byte(0x0E + 1);
        local slot = data:byte(0x0F + 1);
        if bag == 0 and slot == 0 and (itemId == 65535 or itemId == 0xFFFF) then
            local count = readUInt32(data, 0x04);
            if type(count) == 'number' and count >= 0 and count < 0x80000000 then
                packetGilAmount = count;
            end
        end
    elseif packetId == 0x001E and #data >= 0x0A then
        local bag = data:byte(0x08 + 1);
        local slot = data:byte(0x09 + 1);
        if bag == 0 and slot == 0 then
            local count = readUInt32(data, 0x04);
            if type(count) == 'number' and count >= 0 and count < 0x80000000 then
                packetGilAmount = count;
            end
        end
    end
end

-- Packet 0x0113 carries Currency Menu 1 balances when the player opens Status -> Currencies.
local function captureCurrencies1(data)
    if type(data) ~= 'string' or #data < 0x1C then
        return;
    end

    local function setNonNeg(key, val)
        if type(val) == 'number' and val >= 0 and val < 0x80000000 then
            currencyMenuData[key] = val;
        end
    end

    setNonNeg('conquestSandoria', readUInt32(data, 0x04));
    setNonNeg('conquestBastok', readUInt32(data, 0x08));
    setNonNeg('conquestWindurst', readUInt32(data, 0x0C));
    setNonNeg('beastmenSealsStored', readUInt16(data, 0x10));
    setNonNeg('kindredSealsStored', readUInt16(data, 0x12));
    setNonNeg('ancientBeastcoinsStored', readUInt16(data, 0x1A));

    if #data >= 0x80 then
        setNonNeg('imperialStanding', readUInt32(data, 0x7C));
    end
    if #data >= 0x94 then
        setNonNeg('assaultLeujaoam', readUInt32(data, 0x80));
        setNonNeg('assaultMamool', readUInt32(data, 0x84));
        setNonNeg('assaultLebros', readUInt32(data, 0x88));
        setNonNeg('assaultPeriqia', readUInt32(data, 0x8C));
        setNonNeg('assaultIlrusi', readUInt32(data, 0x90));
    end
    if #data >= 0x9C then
        setNonNeg('nyzulTokens', readUInt32(data, 0x94));
        setNonNeg('zeni', readUInt32(data, 0x98));
    end
    if #data >= 0xA8 then
        setNonNeg('therionIchor', readUInt32(data, 0xA0));
        setNonNeg('alliedNotes', readUInt32(data, 0xA4));
    end

    pendingConquestPoints = nil;
    hasCurrencyMenuData = true;
end

local function collectCurrencies()
    applyPendingConquestPoints();
    local inventory = AshitaCore:GetMemoryManager():GetInventory();
    local result = {
        menuSynced = hasCurrencyMenuData,
    };

    if inventory ~= nil then
        local gilItem = inventory:GetContainerItem(0, 0);
        if gilItem ~= nil and (gilItem.Id == 65535 or gilItem.Id == 0xFFFF or gilItem.Id == 0) and type(gilItem.Count) == 'number' and gilItem.Count >= 0 then
            result.gil = gilItem.Count;
        elseif packetGilAmount ~= nil then
            result.gil = packetGilAmount;
        end

        local invCounts = {};
        for container = 0, 17 do
            local maxSlots = inventory:GetContainerCountMax(container);
            if maxSlots > 0 and maxSlots <= 80 then
                for slot = 1, maxSlots do
                    local item = inventory:GetContainerItem(container, slot);
                    if item ~= nil and item.Id > 0 and item.Count > 0 then
                        local key = CURRENCY_ITEM_KEYS[item.Id];
                        if key ~= nil then
                            invCounts[key] = (invCounts[key] or 0) + item.Count;
                        end
                    end
                end
            end
        end

        for key, count in pairs(invCounts) do
            result[key] = count;
        end
    end

    if hasCurrencyMenuData then
        for key, value in pairs(currencyMenuData) do
            result[key] = value;
        end
    end

    local bsTotal = (result.beastmenSealsInv or 0) + (result.beastmenSealsStored or 0);
    if bsTotal > 0 or hasCurrencyMenuData then
        result.beastmenSeals = bsTotal;
    end
    local ksTotal = (result.kindredSealsInv or 0) + (result.kindredSealsStored or 0);
    if ksTotal > 0 or hasCurrencyMenuData then
        result.kindredSeals = ksTotal;
    end
    local abTotal = (result.ancientBeastcoinsInv or 0) + (result.ancientBeastcoinsStored or 0);
    if abTotal > 0 or hasCurrencyMenuData then
        result.ancientBeastcoins = abTotal;
    end

    return result;
end

local function collectMissions()
    if not hasMissionData then
        return nil;
    end

    local result = {
        nation = missionData.nation,
        current = {},
        completed = {},
    };
    for key, value in pairs(missionData.current) do
        result.current[key] = value;
    end
    for key, list in pairs(missionData.completed) do
        local copy = {};
        for index, missionId in ipairs(list) do
            copy[index] = missionId;
        end
        result.completed[key] = copy;
    end
    return result;
end

local function addFlaggedItemIds(itemIds, data, offset, itemBase, itemOffset)
    local flags = readUInt32(data, offset);
    if flags == nil then
        return;
    end

    for bitIndex = 0, 31 do
        if math.floor(flags / (2 ^ bitIndex)) % 2 == 1 then
            itemIds[#itemIds + 1] = itemBase + itemOffset + bitIndex;
        end
    end
end

-- Packet 0x044 carries equipped and available automaton parts for PUP.
local function captureAutomatonEquipment(data)
    if type(data) ~= 'string' or #data < 0x16
        or data:byte(0x04 + 1) ~= PUP_JOB_ID
        or data:byte(0x05 + 1) > 1 then
        return;
    end

    local itemIds = {};
    local head = data:byte(0x08 + 1);
    local frame = data:byte(0x09 + 1);
    local headId = (head ~= nil and head > 0) and (PUP_HEAD_FRAME_ITEM_BASE + head) or nil;
    local frameId = (frame ~= nil and frame > 0) and (PUP_HEAD_FRAME_ITEM_BASE + frame) or nil;
    local eqAttachments = {};
    if headId ~= nil then
        itemIds[#itemIds + 1] = headId;
    end
    if frameId ~= nil then
        itemIds[#itemIds + 1] = frameId;
    end
    for slot = 1, PUP_ATTACHMENT_COUNT do
        local attachment = data:byte(0x0A + slot);
        if attachment ~= nil and attachment > 0 then
            local attId = PUP_ATTACHMENT_ITEM_BASE + attachment;
            itemIds[#itemIds + 1] = attId;
            eqAttachments[#eqAttachments + 1] = attId;
        end
    end

    if headId ~= nil or frameId ~= nil then
        local autoName = nil;
        if #data >= 0x68 then
            local rawName = data:sub(0x58 + 1, 0x68);
            local nul = rawName:find('\0', 1, true);
            if nul ~= nil then
                rawName = rawName:sub(1, nul - 1);
            end
            rawName = rawName:gsub('^%s*(.-)%s*$', '%1');
            if rawName ~= '' then
                autoName = rawName;
            end
        end
        local hp = (#data >= 0x6A) and readUInt16(data, 0x68) or nil;
        local maxHp = (#data >= 0x6C) and readUInt16(data, 0x6A) or nil;
        local mp = (#data >= 0x6E) and readUInt16(data, 0x6C) or nil;
        local maxMp = (#data >= 0x70) and readUInt16(data, 0x6E) or nil;
        automatonEquipped = {
            name = autoName,
            headId = headId,
            frameId = frameId,
            attachmentIds = eqAttachments,
            hp = hp,
            maxHp = maxHp,
            mp = mp,
            maxMp = maxMp,
        };
    end

    if #data >= 0x58 then
        addFlaggedItemIds(itemIds, data, 0x18, PUP_HEAD_FRAME_ITEM_BASE, 0);
        addFlaggedItemIds(itemIds, data, 0x1C, PUP_FRAME_ITEM_BASE, 0);
        for element = 0, 7 do
            -- Attachment id = element * 32 + bit (bit 0 of element 0 is unused).
            addFlaggedItemIds(itemIds, data, 0x38 + element * 4,
                PUP_ATTACHMENT_ITEM_BASE, element * 32);
        end
    end

    if #data >= 0x7A then
        local autoSkills = {
            { '22', readUInt16(data, 0x70) },
            { '23', readUInt16(data, 0x74) },
            { '24', readUInt16(data, 0x78) },
        };
        for _, pair in ipairs(autoSkills) do
            local key, val = pair[1], pair[2];
            if val ~= nil then
                val = val % 0x8000;
                if val > (combatSkillPacketData[key] or 0) then
                    combatSkillPacketData[key] = val;
                end
            end
        end
    end

    automatonItemIds = itemIds;
end

local function resolveItemNameById(resources, itemId)
    if resources == nil or itemId == nil then
        return nil;
    end
    local item = resources:GetItemById(itemId);
    if item ~= nil and item.Name ~= nil and type(item.Name[1]) == 'string' and item.Name[1] ~= '' then
        return item.Name[1];
    end
    return nil;
end

local function collectAutomatonEquipped()
    if automatonEquipped == nil then
        return nil;
    end
    local resources = AshitaCore:GetResourceManager();
    local headName = resolveItemNameById(resources, automatonEquipped.headId);
    local frameName = resolveItemNameById(resources, automatonEquipped.frameId);
    if headName == nil and frameName == nil then
        return nil;
    end
    local attNames = {};
    for _, attId in ipairs(automatonEquipped.attachmentIds or {}) do
        local name = resolveItemNameById(resources, attId);
        if name ~= nil then
            attNames[#attNames + 1] = name;
        end
    end
    return {
        name = automatonEquipped.name,
        head = headName,
        frame = frameName,
        attachments = attNames,
        hp = automatonEquipped.hp,
        maxHp = automatonEquipped.maxHp,
        mp = automatonEquipped.mp,
        maxMp = automatonEquipped.maxMp,
    };
end

local function hasAnyJobLevel(jobLevels)
    for _, entry in ipairs(jobLevels) do
        if type(entry.level) == 'number' and entry.level > 0 then
            return true;
        end
    end
    return false;
end

local function loadObtainedLogStore()
    if obtainedLogStore ~= nil then
        return obtainedLogStore;
    end
    local store = { version = 1, characters = {} };
    local file = io.open(logPath, 'rb');
    if file ~= nil then
        local content = file:read('*a');
        file:close();
        if type(content) == 'string' and content ~= '' then
            local ok, decoded = pcall(json.decode, content);
            if ok and type(decoded) == 'table' and type(decoded.characters) == 'table' then
                store.characters = decoded.characters;
            end
        end
    end
    obtainedLogStore = store;
    return obtainedLogStore;
end

local function saveObtainedLogStore(store)
    local file, err = io.open(logPath, 'wb');
    if file == nil then
        if err ~= lastLogWriteError then
            print(('[jobservices] Could not write %s: %s'):format(logPath, tostring(err)));
            lastLogWriteError = err;
        end
        return;
    end
    local ok, writeError = file:write(json.encode(store));
    if ok then
        ok, writeError = file:flush();
    end
    file:close();
    if not ok then
        if writeError ~= lastLogWriteError then
            print(('[jobservices] Could not finish writing obtained-log.json: %s'):format(tostring(writeError)));
            lastLogWriteError = writeError;
        end
        return;
    end
    lastLogWriteError = nil;
end

local function famePointsToLevel(pts)
    if type(pts) ~= 'number' or pts < 0 then
        return nil;
    end
    if pts >= 613 then return 9; end
    if pts >= 550 then return 8; end
    if pts >= 488 then return 7; end
    if pts >= 425 then return 6; end
    if pts >= 325 then return 5; end
    if pts >= 225 then return 4; end
    if pts >= 125 then return 3; end
    if pts >= 50 then return 2; end
    return 1;
end

local function setSessionFame(area, level)
    if type(area) ~= 'string' or type(level) ~= 'number' then
        return;
    end
    local lv = math.floor(level);
    if lv < 1 or lv > 9 then
        return;
    end
    sessionFameData[area] = lv;
    if area == 'windurst' then
        sessionFameData['kazham'] = lv;
    elseif area == 'kazham' then
        sessionFameData['windurst'] = lv;
    elseif area == 'rabao' then
        sessionFameData['selbinaMhaura'] = lv;
    elseif area == 'selbinaMhaura' then
        sessionFameData['rabao'] = lv;
    end
end

-- Captures regional Fame Level (1-9) when speaking to Fame Checker NPCs (packets 0x0032 / 0x0034).
local function captureFameEvent(packetId, data)
    if type(data) ~= 'string' then
        return;
    end
    local zoneId, eventId, param0 = nil, nil, nil;
    if packetId == 0x0032 and #data >= 0x0E then
        zoneId = readUInt16(data, 0x0A);
        eventId = readUInt16(data, 0x0C);
    elseif packetId == 0x0034 and #data >= 0x2E then
        param0 = readUInt32(data, 0x08);
        zoneId = readUInt16(data, 0x2A);
        eventId = readUInt16(data, 0x2C);
    else
        return;
    end
    if zoneId == nil or eventId == nil then
        return;
    end

    if zoneId == 230 and eventId == 31 and param0 ~= nil then
        -- Southern San d'Oria: Namonutice (param0 = raw fame points)
        setSessionFame('sandoria', famePointsToLevel(param0));
    elseif zoneId == 236 and eventId >= 211 and eventId <= 219 then
        -- Port Bastok: Flaco
        setSessionFame('bastok', eventId - 210);
    elseif zoneId == 238 and eventId >= 688 and eventId <= 695 then
        -- Windurst Waters: Zabirego-Hajigo (Fame 1-8)
        setSessionFame('windurst', eventId - 687);
    elseif zoneId == 238 and eventId == 784 then
        -- Windurst Waters: Zabirego-Hajigo (Fame 9)
        setSessionFame('windurst', 9);
    elseif zoneId == 245 and eventId == 82 and param0 ~= nil then
        -- Lower Jeuno: Mendi (param0 = raw Jeuno fame points)
        setSessionFame('jeuno', famePointsToLevel(param0));
    elseif zoneId == 247 and eventId >= 57 and eventId <= 65 then
        -- Rabao: Waylea (Selbina & Rabao Fame)
        setSessionFame('rabao', eventId - 56);
    elseif zoneId == 250 and eventId >= 252 and eventId <= 260 then
        -- Kazham: Ney Hiparujah (shared with Windurst)
        setSessionFame('kazham', eventId - 251);
    elseif zoneId == 252 and eventId >= 100 and eventId <= 108 then
        -- Norg: Vaultimand (Norg / Tenshodo Fame)
        setSessionFame('norg', eventId - 99);
    end
end

local FAME_CHAT_AREAS = {
    { pattern = "san d'oria", key = 'sandoria' },
    { pattern = 'sandoria', key = 'sandoria' },
    { pattern = 'bastok', key = 'bastok' },
    { pattern = 'windurst', key = 'windurst' },
    { pattern = 'jeuno', key = 'jeuno' },
    { pattern = 'selbina', key = 'selbinaMhaura' },
    { pattern = 'rabao', key = 'rabao' },
    { pattern = 'kazham', key = 'kazham' },
    { pattern = 'norg', key = 'norg' },
    { pattern = 'tenshodo', key = 'norg' },
};

local function captureFameText(msg)
    if type(msg) ~= 'string' or msg == '' then
        return;
    end
    local lower = string.lower(msg);
    if not lower:find('fame', 1, true) and not lower:find('rank', 1, true) and not lower:find('level', 1, true) then
        return;
    end
    for _, item in ipairs(FAME_CHAT_AREAS) do
        local s, e = lower:find(item.pattern, 1, true);
        if s ~= nil then
            local tail = lower:sub(e + 1, e + 32);
            local num = tail:match('^[^%d\r\n]-([1-9])%f[%D]');
            if num ~= nil then
                setSessionFame(item.key, tonumber(num));
            end
        end
    end
end

local function updateObtainedLog(trackerMode, character, jobLevels, mainJob, expCurrent, expNeeded)
    local store = loadObtainedLogStore();
    local charKey = trackerMode .. ':' .. string.lower(character);
    local record = store.characters[charKey];
    local dirty = false;

    if type(record) ~= 'table' then
        record = {
            initialized = false,
            maxLevels = {},
            jobExp = {},
            fame = {},
            seen = {},
            entries = {},
        };
        store.characters[charKey] = record;
        dirty = true;
    end
    if type(record.maxLevels) ~= 'table' then record.maxLevels = {}; dirty = true; end
    if type(record.jobExp) ~= 'table' then record.jobExp = {}; dirty = true; end
    if type(record.fame) ~= 'table' then record.fame = {}; dirty = true; end
    if type(record.seen) ~= 'table' then record.seen = {}; dirty = true; end
    if type(record.entries) ~= 'table' then record.entries = {}; dirty = true; end

    local levelByJob = {};
    for _, item in ipairs(jobLevels) do
        levelByJob[item.job] = item.level;
    end

    local now = os.time();
    if not record.initialized then
        for _, item in ipairs(jobLevels) do
            record.maxLevels[item.job] = item.level;
        end
        record.initialized = true;
        dirty = true;
    else
        for _, item in ipairs(jobLevels) do
            local job = item.job;
            local level = item.level;
            local prevMax = record.maxLevels[job];
            if type(prevMax) ~= 'number' then
                record.maxLevels[job] = level;
                dirty = true;
            elseif level > prevMax then
                record.maxLevels[job] = level;
                local key = 'level:' .. job .. ':' .. tostring(level);
                if not record.seen[key] then
                    record.seen[key] = 1;
                    table.insert(record.entries, 1, {
                        ts = now,
                        key = key,
                        name = (JOB_NAMES[job] or job) .. ' Lv. ' .. tostring(level),
                        category = 'Level Up',
                        job = job,
                        detail = prevMax > 0 and ('Lv. ' .. tostring(prevMax) .. ' -> ' .. tostring(level)) or 'Job unlocked',
                    });
                    while #record.entries > OBTAINED_LOG_MAX do
                        table.remove(record.entries);
                    end
                end
                dirty = true;
            end
        end
    end

    for job, exp in pairs(record.jobExp) do
        local lv = levelByJob[job];
        if type(exp) ~= 'table' or type(lv) ~= 'number' or exp.level ~= lv then
            record.jobExp[job] = nil;
            dirty = true;
        end
    end
    if type(mainJob) == 'string' and mainJob ~= ''
        and type(expCurrent) == 'number' and expCurrent >= 0
        and type(expNeeded) == 'number' and expNeeded > 0 then
        local mainLv = levelByJob[mainJob];
        if type(mainLv) == 'number' and mainLv > 0 then
            local prev = record.jobExp[mainJob];
            if type(prev) ~= 'table' or prev.level ~= mainLv or prev.current ~= expCurrent or prev.needed ~= expNeeded then
                record.jobExp[mainJob] = {
                    level = mainLv,
                    current = expCurrent,
                    needed = expNeeded,
                };
                dirty = true;
            end
        end
    end

    for area, lv in pairs(sessionFameData) do
        if type(lv) == 'number' and lv >= 1 and lv <= 9 and record.fame[area] ~= lv then
            record.fame[area] = lv;
            dirty = true;
        end
    end

    if dirty then
        saveObtainedLogStore(store);
    end
    return record;
end

local function writeSync()
    local memory = AshitaCore:GetMemoryManager();
    local player = memory:GetPlayer();
    local party = memory:GetParty();
    if player == nil or party == nil then
        return;
    end

    local character = CHARACTER_NAME;
    if character == '' then
        character = party:GetMemberName(0);
    end
    if type(character) ~= 'string' or character == '' then
        return;
    end
    if lastCharacter ~= nil and lastCharacter ~= character then
        resetCharacterSessionData();
    end
    lastCharacter = character;

    if configLoadError ~= nil then
        if configLoadError ~= lastConfigError then
            print('[jobservices] ' .. configLoadError);
            lastConfigError = configLoadError;
        end
        return;
    end

    local trackerMode, serverDisplay = resolveServer();
    if trackerMode ~= 'horizon' and trackerMode ~= 'phoenix' then
        local message = 'Could not auto-detect server (Phoenix or Horizon). Set server to horizon or phoenix in addons/jobservices/config.lua.';
        if message ~= lastConfigError then
            print('[jobservices] ' .. message);
            lastConfigError = message;
        end
        return;
    end
    lastConfigError = nil;

    local jobLevels = collectJobLevels(player);
    if not hasAnyJobLevel(jobLevels) then
        return;
    end

    local mainJob = JOB_KEYS[player:GetMainJob()];
    local expCurrent = player:GetExpCurrent();
    local expNeeded = player:GetExpNeeded();
    local logRecord = updateObtainedLog(trackerMode, character, jobLevels, mainJob, expCurrent, expNeeded);

    local payload = {
        version = 1,
        addonVersion = addon.version,
        player = {
            name = character,
            server = serverDisplay,
        },
        trackerMode = trackerMode,
        jobLevels = jobLevels,
        maxJobLevels = logRecord.maxLevels,
        mainJob = mainJob,
        experience = {
            current = expCurrent,
            needed = expNeeded,
        },
        jobExp = logRecord.jobExp,
        items = collectItems(player),
        automatonParts = ((player:GetMainJob() == PUP_JOB_ID or player:GetSubJob() == PUP_JOB_ID) and #automatonItemIds > 0) or nil,
        keyItems = collectKeyItems(player),
        spells = collectSpells(player),
        abilities = collectAbilities(player),
        skills = collectSkills(player),
        automaton = collectAutomatonEquipped(),
        missions = collectMissions(),
        quests = collectQuests(),
        fame = logRecord.fame,
        currencies = collectCurrencies(),
        obtainedLog = logRecord.entries,
    };
    local snapshot = json.encode(payload);
    if snapshot == lastPayload then
        return;
    end

    payload.updatedAt = os.time();
    local file, err = io.open(outputPath, 'wb');
    if file == nil then
        if err ~= lastWriteError then
            print(('[jobservices] Could not write %s: %s'):format(outputPath, tostring(err)));
            lastWriteError = err;
        end
        return;
    end

    local ok, writeError = file:write(json.encode(payload));
    if ok then
        ok, writeError = file:flush();
    end
    file:close();
    if not ok then
        if writeError ~= lastWriteError then
            print(('[jobservices] Could not finish writing sync.json: %s'):format(tostring(writeError)));
            lastWriteError = writeError;
        end
        return;
    end

    lastPayload = snapshot;
    lastWriteError = nil;
end

ashita.events.register('d3d_present', 'jobservices_sync', function ()
    local now = os.time();
    if now - lastScan < 5 then
        return;
    end

    lastScan = now;
    writeSync();
end);

ashita.events.register('packet_in', 'jobservices_packets', function (e)
    local data = e.data_modified or e.data;
    if e.id == 0x001E or e.id == 0x0020 then
        captureGilPacket(e.id, data);
    elseif e.id == 0x0032 or e.id == 0x0034 then
        captureFameEvent(e.id, data);
    elseif e.id == 0x0044 then
        captureAutomatonEquipment(data);
    elseif e.id == 0x0056 then
        captureMissionLog(data);
        lastScan = 0;
    elseif e.id == 0x005E then
        captureConquestMap(data);
    elseif e.id == 0x0062 then
        captureCombatSkills(data);
    elseif e.id == 0x0113 then
        captureCurrencies1(data);
    end
end);

-- Fallback server detection & optional !fame chat capture.
ashita.events.register('text_in', 'jobservices_server_detect', function (e)
    local msg = e and (e.message_modified or e.message);
    if type(msg) ~= 'string' or msg == '' then
        return;
    end
    captureFameText(msg);
    if detectedServerMode ~= nil or CONFIG_SERVER ~= '' then
        return;
    end
    local lower = string.lower(msg);
    if lower:find('horizonxi', 1, true) or lower:find('welcome to horizon', 1, true) then
        detectedServerMode = 'horizon';
        detectedServerSource = 'server message';
    elseif lower:find('phoenix-xi', 1, true) or lower:find('phoenixffxi', 1, true) or lower:find('phoenix xi', 1, true) or lower:find('welcome to phoenix', 1, true) then
        detectedServerMode = 'phoenix';
        detectedServerSource = 'server message';
    end
end);
