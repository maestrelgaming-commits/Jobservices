addon.name = 'jobservices';
addon.author = 'Maestrel';
addon.version = '1.4.0';
addon.desc = 'Exports job levels, experience, combat/magic skills, learned spells, tracked job abilities, mission & quest progress, player currencies, persistent obtained log, and currently held items for JOB Services.';

require 'common';

local json = require 'json';
local outputPath = addon.path .. '/sync.json';
local logPath = addon.path .. '/obtained-log.json';
local configPath = addon.path .. '/config.lua';

local function loadConfig()
    local loader, loadErr = loadfile(configPath);
    if loader == nil then
        return nil, ('Could not load config.lua (%s). Copy config.lua beside jobservices.lua and set server to horizon or phoenix.'):format(tostring(loadErr));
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
local SERVER_NAME = userConfig and userConfig.server or '';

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
local loggedCurrencyCapture = false;
local currencyMenuData = {};
local combatSkillPacketData = {};
local TRACKED_SKILL_IDS = {
    1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12,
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
    loggedCurrencyCapture = false;
    currencyMenuData = {};
    combatSkillPacketData = {};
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
local function captureCombatSkills(data)
    if type(data) ~= 'string' or #data < (0x80 + 44 * 2) then
        return;
    end
    for _, skillId in ipairs(TRACKED_SKILL_IDS) do
        local raw = readUInt16(data, 0x80 + skillId * 2);
        if raw ~= nil then
            combatSkillPacketData[tostring(skillId)] = raw % 0x8000;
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
        local val = combatSkillPacketData[key];
        local memVal = readMemoryCombatSkill(player, skillId);
        if memVal ~= nil and (val == nil or memVal > val) then
            val = memVal;
        end
        if val ~= nil then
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

-- Packet 0x0113 carries Currency Menu 1 balances when the player opens Status -> Currencies.
local function captureCurrencies1(data)
    if type(data) ~= 'string' or #data < 0x1C then
        return;
    end

    local nextData = {};
    local function setNonNeg(key, val)
        if type(val) == 'number' and val >= 0 then
            nextData[key] = val;
        end
    end

    setNonNeg('conquestSandoria', readInt32(data, 0x04));
    setNonNeg('conquestBastok', readInt32(data, 0x08));
    setNonNeg('conquestWindurst', readInt32(data, 0x0C));
    setNonNeg('beastmenSealsStored', readUInt16(data, 0x10));
    setNonNeg('kindredSealsStored', readUInt16(data, 0x12));
    setNonNeg('ancientBeastcoinsStored', readUInt16(data, 0x1A));

    if #data >= 0x80 then
        setNonNeg('imperialStanding', readInt32(data, 0x7C));
    end
    if #data >= 0x94 then
        setNonNeg('assaultLeujaoam', readInt32(data, 0x80));
        setNonNeg('assaultMamool', readInt32(data, 0x84));
        setNonNeg('assaultLebros', readInt32(data, 0x88));
        setNonNeg('assaultPeriqia', readInt32(data, 0x8C));
        setNonNeg('assaultIlrusi', readInt32(data, 0x90));
    end
    if #data >= 0x9C then
        setNonNeg('nyzulTokens', readInt32(data, 0x94));
        setNonNeg('zeni', readInt32(data, 0x98));
    end
    if #data >= 0xA8 then
        setNonNeg('therionIchor', readInt32(data, 0xA0));
        setNonNeg('alliedNotes', readInt32(data, 0xA4));
    end

    currencyMenuData = nextData;
    hasCurrencyMenuData = true;
    if not loggedCurrencyCapture then
        loggedCurrencyCapture = true;
        print('[jobservices] Currency menu data captured and ready to sync.');
    end
end

local function collectCurrencies()
    local inventory = AshitaCore:GetMemoryManager():GetInventory();
    local result = {
        menuSynced = hasCurrencyMenuData,
    };

    if inventory ~= nil then
        local gilItem = inventory:GetContainerItem(0, 0);
        if gilItem ~= nil and (gilItem.Id == 65535 or gilItem.Id == 0xFFFF) and gilItem.Count ~= nil and gilItem.Count >= 0 then
            result.gil = gilItem.Count;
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
    if head ~= nil and head > 0 then
        itemIds[#itemIds + 1] = PUP_HEAD_FRAME_ITEM_BASE + head;
    end
    if frame ~= nil and frame > 0 then
        itemIds[#itemIds + 1] = PUP_HEAD_FRAME_ITEM_BASE + frame;
    end
    for slot = 1, PUP_ATTACHMENT_COUNT do
        local attachment = data:byte(0x0A + slot);
        if attachment ~= nil and attachment > 0 then
            itemIds[#itemIds + 1] = PUP_ATTACHMENT_ITEM_BASE + attachment;
        end
    end

    if #data >= 0x58 then
        addFlaggedItemIds(itemIds, data, 0x18, PUP_HEAD_FRAME_ITEM_BASE, 0);
        addFlaggedItemIds(itemIds, data, 0x1C, PUP_FRAME_ITEM_BASE, 0);
        for element = 0, 7 do
            addFlaggedItemIds(itemIds, data, 0x38 + element * 4,
                PUP_ATTACHMENT_ITEM_BASE, element * 32 + 1);
        end
    end

    automatonItemIds = itemIds;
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

local function updateObtainedLog(trackerMode, character, jobLevels)
    local store = loadObtainedLogStore();
    local charKey = trackerMode .. ':' .. string.lower(character);
    local record = store.characters[charKey];
    local dirty = false;

    if type(record) ~= 'table' then
        record = {
            initialized = false,
            maxLevels = {},
            seen = {},
            entries = {},
        };
        store.characters[charKey] = record;
        dirty = true;
    end
    if type(record.maxLevels) ~= 'table' then record.maxLevels = {}; dirty = true; end
    if type(record.seen) ~= 'table' then record.seen = {}; dirty = true; end
    if type(record.entries) ~= 'table' then record.entries = {}; dirty = true; end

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

    local trackerMode = string.lower(SERVER_NAME);
    if trackerMode ~= 'horizon' and trackerMode ~= 'phoenix' then
        local message = 'Set server to horizon or phoenix in addons/jobservices/config.lua to select the tracker mode.';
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

    local logRecord = updateObtainedLog(trackerMode, character, jobLevels);

    local payload = {
        version = 1,
        player = {
            name = character,
            server = SERVER_NAME,
        },
        trackerMode = trackerMode,
        jobLevels = jobLevels,
        maxJobLevels = logRecord.maxLevels,
        mainJob = JOB_KEYS[player:GetMainJob()],
        experience = {
            current = player:GetExpCurrent(),
            needed = player:GetExpNeeded(),
        },
        items = collectItems(player),
        keyItems = collectKeyItems(player),
        spells = collectSpells(player),
        abilities = collectAbilities(player),
        skills = collectSkills(player),
        missions = collectMissions(),
        quests = collectQuests(),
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
    if e.id == 0x0044 then
        captureAutomatonEquipment(data);
    elseif e.id == 0x0056 then
        captureMissionLog(data);
    elseif e.id == 0x0062 then
        captureCombatSkills(data);
    elseif e.id == 0x0113 then
        captureCurrencies1(data);
    end
end);
