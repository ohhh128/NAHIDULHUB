--[[
    NAHIDULHUB v4.0  -  Blox Fruits hub (no key system, no external UI lib)

    TABS      Main | Level Farm | Boss Farm | Items | Combat | Settings | Misc
              + search box (find any feature by name)
    SAVING    Every setting auto-saves to NAHIDULHUB/config.json and is
              restored on the next run. Settings tab has Save / Load / Reset.
    SAFETY    "Targeting" module: nothing is attacked unless it is a verified
              hostile enemy. Quest givers, merchants, players and other NPCs
              are rejected, and the target is re-checked before EVERY hit.
    WORKFLOW  Features that move your character share one "arbiter" so they
              never fight over control (priority: Fruit > Boss > Elite/Sea >
              Level > Material/PvP > Chest).

    Game-specific names/remotes are marked "VERIFY" - they change between
    Blox Fruits updates. See NAHIDULHUB_DOCS.md for the full guide.
]]

--====================================================================--
-- 0. RE-EXECUTE GUARD
--====================================================================--
if getgenv().NH_Unload then pcall(getgenv().NH_Unload) end

--====================================================================--
-- 1. SERVICES / CONSTANTS
--====================================================================--
local Players             = game:GetService("Players")
local RunService          = game:GetService("RunService")
local TweenService        = game:GetService("TweenService")
local HttpService         = game:GetService("HttpService")
local UserInputService    = game:GetService("UserInputService")
local VirtualUser         = game:GetService("VirtualUser")
local VirtualInputManager = game:GetService("VirtualInputManager")
local ReplicatedStorage   = game:GetService("ReplicatedStorage")
local Workspace           = game:GetService("Workspace")

local LocalPlayer = Players.LocalPlayer
local Camera      = Workspace.CurrentCamera

local VERSION    = "4.0"
local LOADER_URL = "https://raw.githubusercontent.com/ohhh128/NAHIDULHUB/main/NAHIDULHUB.lua"
local FOLDER     = "NAHIDULHUB"
local FILE       = FOLDER .. "/config.json"

--====================================================================--
-- 2. SETTINGS + AUTO SAVE
--====================================================================--
local function DeepCopy(t)
    if type(t) ~= "table" then return t end
    local o = {}
    for k, v in pairs(t) do o[k] = DeepCopy(v) end
    return o
end

local Defaults = {
    -- Level farm / materials
    AutoFarmLevel = false, AutoQuest = true, FarmNearest = false,
    AutoMaterial = false, Material = "Fish Tail", CustomMobs = "",
    -- Boss / elite
    AutoBoss = false, BossAny = false, SelectedBosses = {}, AutoElite = false,
    -- Items
    AutoChest = false, AutoFruit = false, NotifyDrops = true,
    AutoStats = false, StatChoice = "Melee", StatPoints = 3,
    AutoEquipWeapon = false, AutoHaki = false,
    -- Combat
    Weapon = "Melee", FarmOffset = 6, FarmSpeed = 7, FastAttack = true,
    AutoKillPlayer = false, KillRange = 500,
    AimLock = false, AimFOV = 250, AimSmooth = 25,
    SafeRetreat = false, RetreatHealthPct = 30,
    -- Sea events
    AutoBuyBoat = false, BoatName = "Beast Hunter", AutoSail = false,
    AutoTerrorshark = false, AutoLeviathan = false, SeaOffset = 35,
    -- Visuals / teleport
    PlayerESP = false, FruitChestESP = false,
    SelectedLocation = "", TweenSpeed = 150,
    -- Settings
    AutoSave = true, Theme = "NH Red", Notifications = true,
    AntiAFK = true, AutoReload = true, ReduceLag = false,
}

getgenv().HubSettings = DeepCopy(Defaults)
local HubSettings = getgenv().HubSettings
HubSettings._Retreating = false
HubSettings._Unloaded   = false

local function SaveConfig()
    if not writefile then return false end
    local ok = pcall(function()
        if makefolder and isfolder and not isfolder(FOLDER) then makefolder(FOLDER) end
        local out = {}
        for k in pairs(Defaults) do out[k] = HubSettings[k] end
        writefile(FILE, HttpService:JSONEncode(out))
    end)
    return ok
end

local function LoadConfig()
    if not (isfile and readfile and isfile(FILE)) then return false end
    local okRead, raw = pcall(readfile, FILE)
    if not okRead then return false end
    local okJson, data = pcall(function() return HttpService:JSONDecode(raw) end)
    if not okJson or type(data) ~= "table" then
        -- Corrupt file: keep a backup copy, start from defaults
        pcall(function() writefile(FOLDER .. "/config.bak", raw) end)
        return false
    end
    for k, v in pairs(data) do
        local d = Defaults[k]
        if d ~= nil and type(v) == type(d) then
            if type(d) == "table" then
                for kk, vv in pairs(v) do
                    if type(vv) == "boolean" then HubSettings[k][kk] = vv end
                end
            else
                HubSettings[k] = v
            end
        end
    end
    -- Clamp numbers so a hand-edited file can't break anything
    HubSettings.FarmSpeed = math.clamp(HubSettings.FarmSpeed, 1, 10)
    HubSettings.FarmOffset = math.clamp(HubSettings.FarmOffset, 0, 30)
    HubSettings.TweenSpeed = math.clamp(HubSettings.TweenSpeed, 50, 400)
    return true
end

local function ResetConfig()
    for k, v in pairs(Defaults) do HubSettings[k] = DeepCopy(v) end
    if delfile and isfile and isfile(FILE) then pcall(delfile, FILE) end
end

local savePending = false
local function MarkDirty() -- debounced auto-save
    if not HubSettings.AutoSave or savePending then return end
    savePending = true
    task.delay(1, function()
        savePending = false
        if not HubSettings._Unloaded then SaveConfig() end
    end)
end

LoadConfig()

--====================================================================--
-- 3. EDITABLE GAME DATA
--====================================================================--
local SEA_BY_PLACE = { [2753915549] = 1, [4442272183] = 2, [7449423635] = 3 }
local Sea = SEA_BY_PLACE[game.PlaceId] or 0 -- 0 = unknown map (no sea filtering)

-- { sea, min level, max level, quest name, quest number, enemy name }
-- Compiled from community data - VERIFY after game updates.
local QuestTable = {
    -- Sea 1
    { 1,    1,    9, "BanditQuest1",  1, "Bandit" },
    { 1,   10,   14, "JungleQuest",   1, "Monkey" },
    { 1,   15,   29, "JungleQuest",   2, "Gorilla" },
    { 1,   30,   39, "BuggyQuest1",   1, "Pirate" },
    { 1,   40,   59, "BuggyQuest1",   2, "Brute" },
    { 1,   60,   74, "DesertQuest",   1, "Desert Bandit" },
    { 1,   75,   89, "DesertQuest",   2, "Desert Officer" },
    { 1,   90,   99, "SnowQuest",     1, "Snow Bandit" },
    { 1,  100,  119, "SnowQuest",     2, "Snowman" },
    { 1,  120,  149, "MarineQuest2",  1, "Chief Petty Officer" },
    { 1,  150,  174, "SkyQuest",      1, "Sky Bandit" },
    { 1,  175,  189, "SkyQuest",      2, "Dark Master" },
    { 1,  190,  209, "PrisonerQuest", 1, "Prisoner" },
    { 1,  210,  249, "PrisonerQuest", 2, "Dangerous Prisoner" },
    { 1,  250,  274, "ColosseumQuest",1, "Toga Warrior" },
    { 1,  275,  299, "ColosseumQuest",2, "Gladiator" },
    { 1,  300,  324, "MagmaQuest",    1, "Military Soldier" },
    { 1,  325,  374, "MagmaQuest",    2, "Military Spy" },
    { 1,  375,  399, "FishmanQuest",  1, "Fishman Warrior" },
    { 1,  400,  449, "FishmanQuest",  2, "Fishman Commando" },
    { 1,  450,  474, "SkyExp1Quest",  1, "God's Guard" },
    { 1,  475,  524, "SkyExp1Quest",  2, "Shanda" },
    { 1,  525,  549, "SkyExp2Quest",  1, "Royal Squad" },
    { 1,  550,  624, "SkyExp2Quest",  2, "Royal Soldier" },
    { 1,  625,  649, "FountainQuest", 1, "Galley Pirate" },
    { 1,  650,  699, "FountainQuest", 2, "Galley Captain" },
    -- Sea 2
    { 2,  700,  724, "Area1Quest",    1, "Raider" },
    { 2,  725,  774, "Area1Quest",    2, "Mercenary" },
    { 2,  775,  799, "Area2Quest",    1, "Swan Pirate" },
    { 2,  800,  874, "Area2Quest",    2, "Factory Staff" },
    { 2,  875,  899, "MarineQuest3",  1, "Marine Lieutenant" },
    { 2,  900,  949, "MarineQuest3",  2, "Marine Captain" },
    { 2,  950,  974, "ZombieQuest",   1, "Zombie" },
    { 2,  975,  999, "ZombieQuest",   2, "Vampire" },
    { 2, 1000, 1049, "SnowMountainQuest", 1, "Snow Trooper" },
    { 2, 1050, 1099, "SnowMountainQuest", 2, "Winter Warrior" },
    { 2, 1100, 1124, "IceSideQuest",  1, "Lab Subordinate" },
    { 2, 1125, 1174, "IceSideQuest",  2, "Horned Warrior" },
    { 2, 1175, 1199, "FireSideQuest", 1, "Magma Ninja" },
    { 2, 1200, 1249, "FireSideQuest", 2, "Lava Pirate" },
    { 2, 1250, 1274, "ShipQuest1",    1, "Ship Deckhand" },
    { 2, 1275, 1299, "ShipQuest1",    2, "Ship Engineer" },
    { 2, 1300, 1324, "ShipQuest2",    1, "Ship Steward" },
    { 2, 1325, 1349, "ShipQuest2",    2, "Ship Officer" },
    { 2, 1350, 1374, "FrostQuest",    1, "Arctic Warrior" },
    { 2, 1375, 1424, "FrostQuest",    2, "Snow Lurker" },
    { 2, 1425, 1449, "ForgottenQuest",1, "Sea Soldier" },
    { 2, 1450, 1499, "ForgottenQuest",2, "Water Fighter" },
    -- Sea 3
    { 3, 1500, 1524, "PiratePortQuest", 1, "Pirate Millionaire" },
    { 3, 1525, 1574, "PiratePortQuest", 2, "Pistol Billionaire" },
    { 3, 1575, 1599, "AmazonQuest",     1, "Dragon Crew Warrior" },
    { 3, 1600, 1624, "AmazonQuest",     2, "Dragon Crew Archer" },
    { 3, 1625, 1649, "AmazonQuest2",    1, "Female Islander" },
    { 3, 1650, 1699, "AmazonQuest2",    2, "Giant Islander" },
    { 3, 1700, 1724, "MarineTreeIsland",1, "Marine Commodore" },
    { 3, 1725, 1774, "MarineTreeIsland",2, "Marine Rear Admiral" },
    { 3, 1775, 1799, "DeepForestIsland3",1, "Fishman Raider" },
    { 3, 1800, 1824, "DeepForestIsland3",2, "Fishman Captain" },
    { 3, 1825, 1849, "DeepForestIsland", 1, "Forest Pirate" },
    { 3, 1850, 1899, "DeepForestIsland", 2, "Mythological Pirate" },
    { 3, 1900, 1924, "DeepForestIsland2",1, "Jungle Pirate" },
    { 3, 1925, 1974, "DeepForestIsland2",2, "Musketeer Pirate" },
    { 3, 1975, 1999, "HauntedQuest1",  1, "Reborn Skeleton" },
    { 3, 2000, 2024, "HauntedQuest1",  2, "Living Zombie" },
    { 3, 2025, 2049, "HauntedQuest2",  1, "Demonic Soul" },
    { 3, 2050, 2074, "HauntedQuest2",  2, "Posessed Mummy" },
    { 3, 2075, 2099, "NutsIslandQuest",1, "Peanut Scout" },
    { 3, 2100, 2124, "NutsIslandQuest",2, "Peanut President" },
    { 3, 2125, 2149, "IceCreamIslandQuest", 1, "Ice Cream Chef" },
    { 3, 2150, 2199, "IceCreamIslandQuest", 2, "Ice Cream Commander" },
    { 3, 2200, 2224, "CakeQuest1",     1, "Cookie Crafter" },
    { 3, 2225, 2249, "CakeQuest1",     2, "Cake Guard" },
    { 3, 2250, 2274, "CakeQuest2",     1, "Baking Staff" },
    { 3, 2275, 2299, "CakeQuest2",     2, "Head Baker" },
    { 3, 2300, 2324, "ChocQuest1",     1, "Cocoa Warrior" },
    { 3, 2325, 2349, "ChocQuest1",     2, "Chocolate Bar Battler" },
    { 3, 2350, 2374, "ChocQuest2",     1, "Sweet Thief" },
    { 3, 2375, 2399, "ChocQuest2",     2, "Candy Rebel" },
    { 3, 2400, 2424, "CandyQuest1",    1, "Candy Pirate" },
    { 3, 2425, 2449, "CandyQuest1",    2, "Snow Demon" },
    { 3, 2450, 2474, "TikiQuest1",     1, "Isle Outlaw" },
    { 3, 2475, 2499, "TikiQuest1",     2, "Island Boy" },
    { 3, 2500, 2524, "TikiQuest2",     1, "Sun-kissed Warrior" },
    { 3, 2525, 2549, "TikiQuest2",     2, "Isle Champion" },
    { 3, 2550, 2574, "TikiQuest3",     1, "Serpent Hunter" },
    { 3, 2575, 9999, "TikiQuest3",     2, "Skull Slayer" },
}

-- Bosses per sea (exact enemy names) - VERIFY / edit freely.
local BossBySea = {
    [1] = { "The Gorilla King", "Bobby", "Yeti", "Mob Leader", "Vice Admiral", "Saber Expert",
            "Warden", "Chief Warden", "Swan", "Magma Admiral", "Fishman Lord", "Wysper",
            "Thunder God", "Cyborg" },
    [2] = { "Diamond", "Jeremy", "Fajita", "Don Swan", "Smoke Admiral", "Awakened Ice Admiral",
            "Tide Keeper", "Darkbeard", "Cursed Captain", "Order" },
    [3] = { "Stone", "Island Empress", "Kilo Admiral", "Captain Elephant", "Beautiful Pirate",
            "Cake Queen", "Longma", "Dough King" },
}
local BossList = {}
do
    local seen = {}
    local function add(list)
        for _, n in ipairs(list) do
            if not seen[n] then seen[n] = true; BossList[#BossList + 1] = n end
        end
    end
    if BossBySea[Sea] then add(BossBySea[Sea]) else add(BossBySea[1]); add(BossBySea[2]); add(BossBySea[3]) end
end
local BossSet = {}
for _, n in ipairs(BossList) do BossSet[n] = true end

local EliteNames = { "Deandre", "Diablo", "Urban" } -- Elite Hunter bosses (Sea 3)
local EliteSet = {}
for _, n in ipairs(EliteNames) do EliteSet[n] = true end

-- Material -> enemies that drop it. From memory - VERIFY / use "Custom".
local MaterialMobs = {
    ["Fish Tail"]      = { "Fishman Warrior", "Fishman Commando" },
    ["Magma Ore"]      = { "Military Soldier", "Military Spy" },
    ["Mystic Droplet"] = { "Sea Soldier", "Water Fighter" },
    ["Vampire Fang"]   = { "Vampire" },
    ["Mini Tusk"]      = { "Mythological Pirate" },
    ["Leather"]        = { "Pirate", "Brute" },
    ["Bones"]          = { "Reborn Skeleton", "Living Zombie", "Demonic Soul", "Posessed Mummy" },
    ["Demonic Wisp"]   = { "Demonic Soul" },
    ["Conjured Cocoa"] = { "Cocoa Warrior", "Chocolate Bar Battler", "Sweet Thief", "Candy Rebel" },
}

-- Enemies that must NEVER be attacked, even if they somehow sit in the
-- enemy folder. Exact names. Add your own.
local NPC_BLOCK = {
    ["Quest Giver"] = true, ["Merchant"] = true, ["Sword Dealer"] = true,
    ["Blox Fruit Dealer"] = true, ["Fruit Dealer"] = true, ["Luxury Boat Dealer"] = true,
    ["Boat Dealer"] = true, ["Elite Hunter"] = true, ["Ability Teacher"] = true,
    ["Awakening Expert"] = true, ["Mysterious Man"] = true, ["Barista Cousin"] = true,
}

local Locations = {            -- TODO: real coordinates for your game
    ["Spawn"]    = Vector3.new(0, 10, 0),
    ["Island 1"] = Vector3.new(500, 10, 0),
    ["Island 2"] = Vector3.new(-500, 10, 300),
}
local SAFE_ZONE_POSITION = Vector3.new(0, 500, 0) -- TODO: safe place to flee to
local WeaponTips = { Melee = "Melee", Sword = "Sword", Fruit = "Blox Fruit", Gun = "Gun" }

--====================================================================--
-- 4. CORE UTILITIES
--====================================================================--
local Utils = {}
local Connections = {}
local Hooks = { Toast = nil, Refresh = nil }   -- filled in by the GUI
local ActiveTween = nil

local Status = { Farm = "idle", Boss = "idle", Elite = "idle", Tool = "none", Target = nil, LastBoss = nil }

local function Notify(text, force)
    if Hooks.Toast and (HubSettings.Notifications or force) then Hooks.Toast(text) end
end

function Utils.Char() return LocalPlayer.Character end
function Utils.Root() local c = Utils.Char(); return c and c:FindFirstChild("HumanoidRootPart") end
function Utils.Hum()  local c = Utils.Char(); return c and c:FindFirstChildOfClass("Humanoid") end

function Utils.HealthPct()
    local h = Utils.Hum()
    if h and h.MaxHealth > 0 then return h.Health / h.MaxHealth * 100 end
    return 100
end

function Utils.ModelRoot(m)
    if not m then return nil end
    if m:IsA("BasePart") then return m end
    return m:FindFirstChild("HumanoidRootPart") or m.PrimaryPart or m:FindFirstChildWhichIsA("BasePart", true)
end

-- "Bandit [Lv. 5]" -> "Bandit"
function Utils.StripLevel(name)
    return (name:gsub("%s*%[.-%]%s*$", ""))
end

function Utils.TweenTo(pos, speed)
    local root = Utils.Root()
    if not root then return nil end
    if ActiveTween then ActiveTween:Cancel() end
    local dist = (root.Position - pos).Magnitude
    local dur = math.max(dist / (speed or HubSettings.TweenSpeed), 0.05)
    ActiveTween = TweenService:Create(root, TweenInfo.new(dur, Enum.EasingStyle.Linear), { CFrame = CFrame.new(pos) })
    ActiveTween:Play()
    return ActiveTween
end

function Utils.CancelTween()
    if ActiveTween then ActiveTween:Cancel(); ActiveTween = nil end
end

function Utils.TweenWait(pos, speed)
    local t = Utils.TweenTo(pos, speed)
    if t then t.Completed:Wait() end
end

-- Long distance = tween (no rubberbanding). Short distance = direct set.
function Utils.Hover(targetRoot, offset)
    local root = Utils.Root()
    if not (root and targetRoot) then return end
    local goal = targetRoot.Position + Vector3.new(0, offset, 0)
    if (root.Position - goal).Magnitude > 60 then
        Utils.TweenWait(goal)
    else
        root.CFrame = CFrame.lookAt(goal, targetRoot.Position)
        root.AssemblyLinearVelocity = Vector3.zero
    end
end

function Utils.LocationNames()
    local n = {}
    for name in pairs(Locations) do n[#n + 1] = name end
    table.sort(n)
    return n
end

local function GetCommF()
    local remotes = ReplicatedStorage:FindFirstChild("Remotes")
    return remotes and remotes:FindFirstChild("CommF_")
end

local cachedEnemies
local function GetEnemies()
    if cachedEnemies and cachedEnemies.Parent then return cachedEnemies end
    cachedEnemies = Workspace:FindFirstChild("Enemies") -- VERIFY enemy folder
    return cachedEnemies
end

local function PlayerLevel()
    local data = LocalPlayer:FindFirstChild("Data")
    local lv = data and data:FindFirstChild("Level")
    return lv and lv.Value or 1
end

local function QuestFor(level)
    local list = {}
    for _, q in ipairs(QuestTable) do
        if Sea == 0 or q[1] == Sea then list[#list + 1] = q end
    end
    if #list == 0 then return nil end
    for _, q in ipairs(list) do
        if level >= q[2] and level <= q[3] then return q end
    end
    if level < list[1][2] then return list[1] end
    return list[#list]
end

--====================================================================--
-- 5. LOOP RUNNER (one loop per feature, error back-off, auto-stop)
--====================================================================--
local running = {}
local Starters = {}

local function RunLoop(key, interval, fn)
    if running[key] then return end -- prevents duplicate tasks
    running[key] = true
    task.spawn(function()
        local fails = 0
        while HubSettings[key] and not HubSettings._Unloaded do
            local ok, err = pcall(fn)
            if ok then
                fails = 0
            else
                fails += 1
                warn("[NAHIDULHUB] " .. key .. " error: " .. tostring(err))
                if fails >= 15 then
                    HubSettings[key] = false
                    Notify(key .. " stopped after repeated errors", true)
                    if Hooks.Refresh then Hooks.Refresh() end
                    break
                end
                task.wait(math.min(fails, 5)) -- back off
            end
            task.wait(type(interval) == "function" and interval() or interval)
        end
        running[key] = false
    end)
end

--====================================================================--
-- 6. ARBITER (movement features take turns instead of fighting)
--====================================================================--
local Arb = { owner = nil, beat = 0 }
local PRIORITY = {
    AutoFruit = 1, AutoBoss = 2, AutoElite = 3, AutoTerrorshark = 3, AutoLeviathan = 3,
    AutoFarmLevel = 4, AutoMaterial = 5, AutoKillPlayer = 5, AutoChest = 6,
}

function Arb.Claim(key)
    local now = os.clock()
    if Arb.owner and Arb.owner ~= key and now - Arb.beat < 2
        and (PRIORITY[key] or 9) >= (PRIORITY[Arb.owner] or 9) then
        return false
    end
    Arb.owner, Arb.beat = key, now
    return true
end

function Arb.Release(key)
    if Arb.owner == key then Arb.owner = nil end
end

local MOVE_KEYS = { "AutoFarmLevel", "AutoBoss", "AutoElite", "AutoMaterial", "AutoChest",
                    "AutoFruit", "AutoKillPlayer", "AutoTerrorshark", "AutoLeviathan" }
local function AnyFarmOn()
    for _, k in ipairs(MOVE_KEYS) do if HubSettings[k] then return true end end
    return false
end

-- Noclip while farming (cached part list - no per-frame GetDescendants)
do
    local parts, lastRefresh, lastChar = {}, 0, nil
    table.insert(Connections, RunService.Stepped:Connect(function()
        if HubSettings._Unloaded or not AnyFarmOn() then return end
        local char = Utils.Char()
        if not char then return end
        if char ~= lastChar or os.clock() - lastRefresh > 2 then
            lastChar, lastRefresh = char, os.clock()
            parts = {}
            for _, p in ipairs(char:GetDescendants()) do
                if p:IsA("BasePart") then parts[#parts + 1] = p end
            end
        end
        for i = 1, #parts do
            local p = parts[i]
            if p.CanCollide then p.CanCollide = false end
        end
    end))
end

--====================================================================--
-- 7. TARGETING / NPC PROTECTION
--====================================================================--
local Targeting = {}
local interactiveCache = setmetatable({}, { __mode = "k" })
local stick = {}

local function Matches(base, expected)
    if expected == nil then return true end
    if type(expected) == "string" then return base == expected end
    return expected[base] == true
end

-- Is `model` a verified hostile enemy?  Returns true, or false + reason.
-- Rules: must live in the enemy folder, must not be a player / NPC / merchant /
-- quest giver, must be alive, and (if given) must match the expected name(s)
-- EXACTLY (no substring matching).
function Targeting.IsHostileMob(model, expected)
    if typeof(model) ~= "Instance" or not model.Parent then return false, "target gone" end
    local folder = GetEnemies()
    if not folder or model.Parent ~= folder then return false, "not in enemy folder" end
    if Players:GetPlayerFromCharacter(model) then return false, "is a player" end
    local base = Utils.StripLevel(model.Name)
    if NPC_BLOCK[base] or NPC_BLOCK[model.Name] then return false, "protected NPC" end
    local npcs = Workspace:FindFirstChild("NPCs")
    if npcs and model:IsDescendantOf(npcs) then return false, "NPC area" end
    local hum = model:FindFirstChildOfClass("Humanoid")
    local root = model:FindFirstChild("HumanoidRootPart")
    if not hum or not root then return false, "no humanoid" end
    if hum.Health <= 0 then return false, "already dead" end
    if not Matches(base, expected) then return false, "wrong enemy (" .. base .. ")" end

    -- Anything you can talk to (quest giver / shop) is not hostile
    local inter = interactiveCache[model]
    if inter == nil then
        inter = false
        for _, d in ipairs(model:GetDescendants()) do
            if d:IsA("ProximityPrompt") or d:IsA("ClickDetector") then inter = true; break end
        end
        interactiveCache[model] = inter
    end
    if inter then return false, "interactive NPC" end
    return true
end

function Targeting.IsValidPlayer(char)
    if typeof(char) ~= "Instance" or not char.Parent then return false, "target gone" end
    local plr = Players:GetPlayerFromCharacter(char)
    if not plr or plr == LocalPlayer then return false, "not another player" end
    local hum = char:FindFirstChildOfClass("Humanoid")
    if not hum or hum.Health <= 0 then return false, "already dead" end
    if not char:FindFirstChild("HumanoidRootPart") then return false, "no root" end
    if char:FindFirstChildOfClass("ForceField") then return false, "protected (forcefield)" end
    return true
end

function Targeting.IsSeaMonster(model, pattern)
    if typeof(model) ~= "Instance" or not model.Parent then return false, "target gone" end
    if Players:GetPlayerFromCharacter(model) then return false, "is a player" end
    if not model:IsA("Model") or not model.Name:lower():find(pattern, 1, true) then return false, "not the monster" end
    local hum = model:FindFirstChildOfClass("Humanoid")
    if hum and hum.Health <= 0 then return false, "already dead" end
    return true
end

-- Keep the same target until it dies or becomes invalid (no jitter)
function Targeting.Sticky(slot, validator, finder)
    local cur = stick[slot]
    if cur and validator(cur) then return cur end
    stick[slot] = finder()
    return stick[slot]
end

--====================================================================--
-- 8. COMBAT
--====================================================================--
local Combat = {}

function Combat.Interval()
    local base = 0.34 - HubSettings.FarmSpeed * 0.03
    if HubSettings.FastAttack then base = base * 0.5 end
    return math.max(base, 0.02)
end

-- Equips the chosen weapon type; falls back to any tool.
function Combat.Equip()
    local char, hum = Utils.Char(), Utils.Hum()
    if not (char and hum) then return nil end
    local want = WeaponTips[HubSettings.Weapon] or HubSettings.Weapon
    for _, t in ipairs(char:GetChildren()) do
        if t:IsA("Tool") and t.ToolTip == want then Status.Tool = t.Name; return t end
    end
    for _, t in ipairs(LocalPlayer.Backpack:GetChildren()) do
        if t:IsA("Tool") and t.ToolTip == want then hum:EquipTool(t); Status.Tool = t.Name; return t end
    end
    local held = char:FindFirstChildOfClass("Tool")
    if held then Status.Tool = held.Name .. " (fallback)"; return held end
    local first = LocalPlayer.Backpack:FindFirstChildOfClass("Tool")
    if first then hum:EquipTool(first); Status.Tool = first.Name .. " (fallback)"; return first end
    Status.Tool = "NO TOOL FOUND"
    return nil
end

-- Best-effort call to the game's own attack remotes (VERIFY: names/args change).
function Combat.TryNetAttack(target)
    pcall(function()
        local modules = ReplicatedStorage:FindFirstChild("Modules")
        local net = modules and modules:FindFirstChild("Net")
        if not net then return end
        local atk, hit = net:FindFirstChild("RE/RegisterAttack"), net:FindFirstChild("RE/RegisterHit")
        local part = target:FindFirstChild("Head") or Utils.ModelRoot(target)
        if atk and hit and part then
            atk:FireServer(0.4)
            hit:FireServer(part, { { target, part } })
        end
    end)
end

-- Attacks ONLY if the validator confirms the target is still valid.
function Combat.Attack(target, validate)
    local ok, why = validate(target)
    if not ok then
        Utils.CancelTween()
        Status.Farm = "blocked: " .. tostring(why)
        return false
    end
    local tRoot = Utils.ModelRoot(target)
    if tRoot then pcall(function() Camera.CFrame = CFrame.lookAt(Camera.CFrame.Position, tRoot.Position) end) end

    local char = Utils.Char()
    local tool = char and char:FindFirstChildOfClass("Tool")
    if tool then pcall(function() tool:Activate() end) end
    pcall(function()
        local c = Camera.ViewportSize / 2
        VirtualInputManager:SendMouseButtonEvent(c.X, c.Y, 0, true, game, 0)
        VirtualInputManager:SendMouseButtonEvent(c.X, c.Y, 0, false, game, 0)
    end)
    pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:ClickButton1(Vector2.new(851, 158))
    end)
    Combat.TryNetAttack(target)
    return true
end

function Combat.FindEnemy(expected)
    local root, folder = Utils.Root(), GetEnemies()
    if not (root and folder) then return nil end
    local best, bestD = nil, math.huge
    for _, e in ipairs(folder:GetChildren()) do
        local eRoot = e:FindFirstChild("HumanoidRootPart")
        if eRoot then
            local d = (root.Position - eRoot.Position).Magnitude
            if d < bestD and Targeting.IsHostileMob(e, expected) then best, bestD = e, d end
        end
    end
    return best
end

-- Claim -> validate -> move -> RE-validate -> attack. Returns ok, message.
function Combat.Engage(key, target, validator, offset)
    if not Arb.Claim(key) then return false, "waiting (higher priority task)" end
    local ok, why = validator(target)
    if not ok then Arb.Release(key); return false, "blocked: " .. tostring(why) end
    Combat.Equip()
    Utils.Hover(Utils.ModelRoot(target), offset)
    ok, why = validator(target) -- target may have died while we moved
    if not ok then return false, "blocked: " .. tostring(why) end
    Status.Target = target
    Combat.Attack(target, validator)
    Arb.Claim(key)
    return true
end

--====================================================================--
-- 9. FEATURES
--====================================================================--

----------------------------------------------------------------------
-- 9A. LEVEL FARM (+ quest handling)
----------------------------------------------------------------------
do
    local lastQuestTry = 0

    local function QuestIsActiveFor(q)
        local pg = LocalPlayer:FindFirstChild("PlayerGui")
        local main = pg and pg:FindFirstChild("Main")
        local qGui = main and main:FindFirstChild("Quest") -- VERIFY GUI path
        if not qGui then return nil end
        if not qGui.Visible then return false end
        for _, d in ipairs(qGui:GetDescendants()) do
            if d:IsA("TextLabel") and d.Text:find(q[6], 1, true) then return true end
        end
        return false -- a different quest is showing
    end

    local function EnsureQuest(q)
        if os.clock() - lastQuestTry < 5 then return end
        lastQuestTry = os.clock()
        local commF = GetCommF()
        if not commF then return end
        local state = QuestIsActiveFor(q)
        if state == true then return end
        if state == nil then lastQuestTry = os.clock() + 10 end -- quest GUI not found: retry less often
        task.spawn(function()
            pcall(function()
                if state == false then commF:InvokeServer("AbandonQuest") end -- wrong/old quest
                commF:InvokeServer("StartQuest", q[4], q[5])                  -- VERIFY args
            end)
        end)
    end

    -- Travel toward the enemy spawn when none is nearby (VERIFY spawn folder)
    local function GoToSpawn(name)
        local root = Utils.Root()
        local origin = Workspace:FindFirstChild("_WorldOrigin")
        local spawns = origin and origin:FindFirstChild("EnemySpawns")
        if not (root and spawns) then return false end
        local best, bestD = nil, math.huge
        for _, s in ipairs(spawns:GetChildren()) do
            if s:IsA("BasePart") and s.Name:find(name, 1, true) then
                local d = (root.Position - s.Position).Magnitude
                if d < bestD then best, bestD = s, d end
            end
        end
        if best and bestD > 80 then
            Utils.TweenWait(best.Position + Vector3.new(0, HubSettings.FarmOffset, 0))
            return true
        end
        return false
    end

    Starters.AutoFarmLevel = function()
        RunLoop("AutoFarmLevel", Combat.Interval, function()
            if HubSettings._Retreating then Status.Farm = "retreating (low health)"; return end
            local level = PlayerLevel()
            local q = QuestFor(level)
            local expected = (not HubSettings.FarmNearest) and q and q[6] or nil
            if HubSettings.AutoQuest and expected then EnsureQuest(q) end

            local validator = function(m) return Targeting.IsHostileMob(m, expected) end
            local enemy = Targeting.Sticky("level", validator, function() return Combat.FindEnemy(expected) end)
            if enemy then
                local ok, msg = Combat.Engage("AutoFarmLevel", enemy, validator, HubSettings.FarmOffset)
                Status.Farm = ok and string.format("Lv %d | hitting %s", level, Utils.StripLevel(enemy.Name)) or msg
            else
                Arb.Release("AutoFarmLevel")
                Status.Target = nil
                if expected and GoToSpawn(expected) then
                    Status.Farm = "travelling to " .. expected .. " spawn"
                else
                    Status.Farm = string.format("Lv %d | looking for %s", level, expected or "any enemy")
                end
            end
        end)
    end
end

----------------------------------------------------------------------
-- 9B. MATERIAL FARM
----------------------------------------------------------------------
do
    local function MobSet()
        local set = {}
        if HubSettings.Material == "Custom" then
            for n in HubSettings.CustomMobs:gmatch("[^,]+") do
                n = n:match("^%s*(.-)%s*$")
                if n ~= "" then set[n] = true end
            end
        else
            for _, n in ipairs(MaterialMobs[HubSettings.Material] or {}) do set[n] = true end
        end
        return set
    end

    Starters.AutoMaterial = function()
        RunLoop("AutoMaterial", Combat.Interval, function()
            if HubSettings._Retreating then return end
            local set = MobSet()
            if next(set) == nil then Status.Farm = "material: no enemies set"; return end
            local validator = function(m) return Targeting.IsHostileMob(m, set) end
            local enemy = Targeting.Sticky("material", validator, function() return Combat.FindEnemy(set) end)
            if enemy then
                local ok, msg = Combat.Engage("AutoMaterial", enemy, validator, HubSettings.FarmOffset)
                Status.Farm = ok and ("material | hitting " .. Utils.StripLevel(enemy.Name)) or msg
            else
                Arb.Release("AutoMaterial")
                Status.Farm = "material | no matching enemy nearby"
            end
        end)
    end
end

----------------------------------------------------------------------
-- 9C. BOSSES: tracker, auto boss, elite hunter
----------------------------------------------------------------------
local BossState = {}
local Session = { beli = 0, frag = 0, startBeli = nil, startFrag = nil }

local function DataValue(name)
    local data = LocalPlayer:FindFirstChild("Data")
    local v = data and data:FindFirstChild(name)
    return v and v.Value or nil
end

do
    local trackSet = {}
    for n in pairs(BossSet) do trackSet[n] = true end
    for n in pairs(EliteSet) do trackSet[n] = true end
    local firstScan = true
    local fightStart = nil

    local function OnGone(name)
        if Status.LastBoss ~= name then return end
        local msg = "Defeated: " .. name
        local beli, frag = DataValue("Beli"), DataValue("Fragments")
        if fightStart then
            if beli and fightStart.beli and beli > fightStart.beli then msg = msg .. "  +" .. (beli - fightStart.beli) .. " Beli" end
            if frag and fightStart.frag and frag > fightStart.frag then msg = msg .. "  +" .. (frag - fightStart.frag) .. " Frag" end
        end
        Notify(msg)
        Status.LastBoss, fightStart = nil, nil
    end

    function Status.NoteFight(name)
        if Status.LastBoss ~= name then
            Status.LastBoss = name
            fightStart = { beli = DataValue("Beli"), frag = DataValue("Fragments") }
        end
    end

    local function Scan()
        local seen = {}
        local folder = GetEnemies()
        if folder then
            for _, m in ipairs(folder:GetChildren()) do
                local base = Utils.StripLevel(m.Name)
                if trackSet[base] then
                    local hum = m:FindFirstChildOfClass("Humanoid")
                    if hum and hum.Health > 0 then seen[base] = m end
                end
            end
        end
        for name in pairs(trackSet) do
            local st = BossState[name]
            if not st then st = { alive = false }; BossState[name] = st end
            local m = seen[name]
            if m then
                if not st.alive and not firstScan and (HubSettings.SelectedBosses[name] or HubSettings.BossAny or EliteSet[name]) then
                    Notify("Boss spawned: " .. name)
                end
                st.alive, st.model = true, m
            else
                if st.alive then
                    st.alive, st.model, st.deadAt = false, nil, os.clock()
                    OnGone(name)
                end
            end
        end
        firstScan = false
    end

    task.spawn(function()
        while not HubSettings._Unloaded do
            pcall(Scan)
            task.wait(1.5)
        end
    end)

    local function PickBoss()
        local root = Utils.Root()
        if not root then return nil end
        local best, bestName, bestD = nil, nil, math.huge
        for _, name in ipairs(BossList) do
            local st = BossState[name]
            if st and st.alive and st.model and (HubSettings.BossAny or HubSettings.SelectedBosses[name]) then
                local r = st.model:FindFirstChild("HumanoidRootPart")
                if r then
                    local d = (root.Position - r.Position).Magnitude
                    if d < bestD then best, bestName, bestD = st.model, name, d end
                end
            end
        end
        return best, bestName
    end

    Starters.AutoBoss = function()
        RunLoop("AutoBoss", Combat.Interval, function()
            if HubSettings._Retreating then Status.Boss = "retreating (low health)"; return end
            local boss, name = PickBoss()
            if not boss then
                Arb.Release("AutoBoss")
                Status.Boss = "waiting for a selected boss to spawn"
                return
            end
            Status.NoteFight(name)
            local validator = function(m) return Targeting.IsHostileMob(m, name) end
            local ok, msg = Combat.Engage("AutoBoss", boss, validator, HubSettings.FarmOffset + 4)
            Status.Boss = ok and ("fighting " .. name) or msg
        end)
    end

    local lastEliteQuest = 0
    Starters.AutoElite = function()
        RunLoop("AutoElite", Combat.Interval, function()
            if HubSettings._Retreating then return end
            local folder = GetEnemies()
            local found
            if folder then
                for _, m in ipairs(folder:GetChildren()) do
                    if EliteSet[Utils.StripLevel(m.Name)] and Targeting.IsHostileMob(m, EliteSet) then found = m; break end
                end
            end
            if found then
                local name = Utils.StripLevel(found.Name)
                Status.NoteFight(name)
                local validator = function(m) return Targeting.IsHostileMob(m, name) end
                local ok, msg = Combat.Engage("AutoElite", found, validator, HubSettings.FarmOffset + 4)
                Status.Elite = ok and ("fighting " .. name) or msg
            else
                Arb.Release("AutoElite")
                Status.Elite = "waiting for an Elite to spawn"
                if os.clock() - lastEliteQuest > 20 then
                    lastEliteQuest = os.clock()
                    local commF = GetCommF()
                    if commF then
                        task.spawn(function()
                            pcall(function() commF:InvokeServer("EliteHunter") end) -- VERIFY (Sea 3 only)
                        end)
                    end
                end
            end
        end)
    end
end

----------------------------------------------------------------------
-- 9D. ITEMS: chest, fruit, stats, equipment, haki, drop notifier
----------------------------------------------------------------------
do
    Starters.AutoChest = function()
        RunLoop("AutoChest", 0.5, function()
            local root = Utils.Root()
            if not root or HubSettings._Retreating then return end
            local best, bestD = nil, math.huge
            local sources = { Workspace }
            local cm = Workspace:FindFirstChild("ChestModels") -- VERIFY
            if cm then sources[#sources + 1] = cm end
            for _, src in ipairs(sources) do
                for _, obj in ipairs(src:GetChildren()) do
                    if obj.Name:lower():find("chest", 1, true) and (obj:IsA("Model") or obj:IsA("BasePart")) then
                        local part = Utils.ModelRoot(obj)
                        if part then
                            local d = (root.Position - part.Position).Magnitude
                            if d < bestD then best, bestD = part, d end
                        end
                    end
                end
            end
            if best and Arb.Claim("AutoChest") then
                Utils.TweenWait(best.Position + Vector3.new(0, 3, 0))
                Arb.Claim("AutoChest")
            else
                Arb.Release("AutoChest")
            end
        end)
    end

    local notifiedFruit = setmetatable({}, { __mode = "k" })
    Starters.AutoFruit = function()
        RunLoop("AutoFruit", 1, function()
            local root = Utils.Root()
            if not root then return end
            local best, bestD, bestObj = nil, math.huge, nil
            for _, obj in ipairs(Workspace:GetChildren()) do
                if (obj:IsA("Tool") or obj:IsA("Model")) and obj.Name:lower():find("fruit", 1, true) then -- VERIFY
                    local part = obj:FindFirstChild("Handle") or Utils.ModelRoot(obj)
                    if part then
                        local d = (root.Position - part.Position).Magnitude
                        if d < bestD then best, bestD, bestObj = part, d, obj end
                    end
                end
            end
            if best and Arb.Claim("AutoFruit") then
                if not notifiedFruit[bestObj] then
                    notifiedFruit[bestObj] = true
                    Notify("Fruit found: " .. bestObj.Name)
                end
                Utils.TweenWait(best.Position + Vector3.new(0, 2, 0))
                Arb.Claim("AutoFruit")
            else
                Arb.Release("AutoFruit")
            end
        end)
    end

    Starters.AutoStats = function()
        RunLoop("AutoStats", 2, function()
            local pts, commF = DataValue("Points"), GetCommF()
            if pts and pts > 0 and commF then
                commF:InvokeServer("AddPoint", HubSettings.StatChoice, math.min(pts, HubSettings.StatPoints)) -- VERIFY
            end
        end)
    end

    Starters.AutoEquipWeapon = function()
        RunLoop("AutoEquipWeapon", 2, function() Combat.Equip() end)
    end

    Starters.AutoHaki = function()
        RunLoop("AutoHaki", 2, function()
            local char, commF = Utils.Char(), GetCommF()
            if char and commF and not char:FindFirstChild("HasBuso") then
                commF:InvokeServer("Buso") -- VERIFY
            end
        end)
    end

    -- Drop / reward notifier + session earnings
    local function WatchBackpack(bp)
        table.insert(Connections, bp.ChildAdded:Connect(function(t)
            if HubSettings.NotifyDrops and t:IsA("Tool") then Notify("Item received: " .. t.Name) end
        end))
    end
    task.spawn(function()
        local bp = LocalPlayer:WaitForChild("Backpack", 10)
        if bp then WatchBackpack(bp) end
        Session.startBeli, Session.startFrag = DataValue("Beli"), DataValue("Fragments")
    end)
end

----------------------------------------------------------------------
-- 9E. PVP: auto kill, aim lock, safe retreat
----------------------------------------------------------------------
do
    local function NearestPlayerChar(maxRange)
        local root = Utils.Root()
        if not root then return nil end
        local best, bestD = nil, maxRange
        for _, plr in ipairs(Players:GetPlayers()) do
            local c = plr.Character
            local r = c and c:FindFirstChild("HumanoidRootPart")
            if plr ~= LocalPlayer and r then
                local d = (root.Position - r.Position).Magnitude
                if d < bestD and Targeting.IsValidPlayer(c) then best, bestD = c, d end
            end
        end
        return best
    end

    Starters.AutoKillPlayer = function()
        RunLoop("AutoKillPlayer", Combat.Interval, function()
            if HubSettings._Retreating then return end
            local validator = Targeting.IsValidPlayer
            local target = Targeting.Sticky("pvp", validator, function() return NearestPlayerChar(HubSettings.KillRange) end)
            if target then
                local ok, msg = Combat.Engage("AutoKillPlayer", target, validator, HubSettings.FarmOffset)
                Status.Farm = ok and ("PvP | hitting " .. target.Name) or msg
            else
                Arb.Release("AutoKillPlayer")
            end
        end)
    end

    Starters.AimLock = function()
        RunLoop("AimLock", 0, function()
            local center = Camera.ViewportSize / 2
            local best, bestD = nil, HubSettings.AimFOV
            for _, plr in ipairs(Players:GetPlayers()) do
                local c = plr.Character
                local head = c and c:FindFirstChild("Head")
                if plr ~= LocalPlayer and head and Targeting.IsValidPlayer(c) then
                    local sp, onScreen = Camera:WorldToViewportPoint(head.Position)
                    if onScreen then
                        local d = (Vector2.new(sp.X, sp.Y) - center).Magnitude
                        if d < bestD then best, bestD = head, d end
                    end
                end
            end
            if best then
                local goal = CFrame.lookAt(Camera.CFrame.Position, best.Position)
                Camera.CFrame = Camera.CFrame:Lerp(goal, 1 - HubSettings.AimSmooth / 100)
            end
        end)
    end

    Starters.SafeRetreat = function()
        RunLoop("SafeRetreat", 0.25, function()
            local hp = Utils.HealthPct()
            if hp <= HubSettings.RetreatHealthPct and not HubSettings._Retreating then
                HubSettings._Retreating = true
                Arb.owner = nil
                Notify("Low health - retreating")
                Utils.TweenTo(SAFE_ZONE_POSITION, HubSettings.TweenSpeed * 1.5)
            elseif HubSettings._Retreating and hp >= 90 then
                HubSettings._Retreating = false
                Notify("Recovered - resuming")
            end
        end)
    end
end

----------------------------------------------------------------------
-- 9F. SEA EVENTS
----------------------------------------------------------------------
do
    local function FindSeaMonster(pattern)
        local containers = { Workspace:FindFirstChild("SeaBeasts"), GetEnemies(), Workspace } -- VERIFY
        for _, folder in ipairs(containers) do
            if folder then
                for _, m in ipairs(folder:GetChildren()) do
                    if Targeting.IsSeaMonster(m, pattern) then return m end
                end
            end
        end
        return nil
    end

    local function SeaFightLoop(key, pattern)
        RunLoop(key, Combat.Interval, function()
            if HubSettings._Retreating then return end
            local validator = function(m) return Targeting.IsSeaMonster(m, pattern) end
            local monster = Targeting.Sticky(key, validator, function() return FindSeaMonster(pattern) end)
            if monster then
                local ok, msg = Combat.Engage(key, monster, validator, HubSettings.SeaOffset)
                Status.Farm = ok and ("sea | fighting " .. monster.Name) or msg
            else
                Arb.Release(key)
            end
        end)
    end

    Starters.AutoTerrorshark = function() SeaFightLoop("AutoTerrorshark", "terror") end
    Starters.AutoLeviathan   = function() SeaFightLoop("AutoLeviathan", "leviathan") end

    Starters.AutoBuyBoat = function()
        RunLoop("AutoBuyBoat", 5, function()
            local boats = Workspace:FindFirstChild("Boats")
            if boats and #boats:GetChildren() > 0 then return end
            local commF = GetCommF()
            if commF then commF:InvokeServer("BuyBoat", HubSettings.BoatName) end -- VERIFY
        end)
    end

    Starters.AutoSail = function()
        RunLoop("AutoSail", 0.5, function()
            local hum, root = Utils.Hum(), Utils.Root()
            if not (hum and root) then return end
            local seat = hum.SeatPart
            if seat and seat:IsA("VehicleSeat") then
                seat.Throttle = 1
                seat.Steer = 0
                return
            end
            local boats = Workspace:FindFirstChild("Boats") -- VERIFY
            if not boats then return end
            local best, bestD = nil, 200
            for _, d in ipairs(boats:GetDescendants()) do
                if d:IsA("VehicleSeat") and not d.Occupant then
                    local dist = (root.Position - d.Position).Magnitude
                    if dist < bestD then best, bestD = d, dist end
                end
            end
            if best then best:Sit(hum) end
        end)
    end
end

----------------------------------------------------------------------
-- 9G. ESP
----------------------------------------------------------------------
local ESPObjects, ItemObjects = {}, {}
local function RemovePlayerESP(plr)
    local o = ESPObjects[plr]
    if o then
        pcall(function() o.hl:Destroy() end)
        pcall(function() o.bb:Destroy() end)
        ESPObjects[plr] = nil
    end
end
local function ClearItemESP()
    for item, hl in pairs(ItemObjects) do
        pcall(function() hl:Destroy() end)
        ItemObjects[item] = nil
    end
end

do
    local function CreatePlayerESP(plr)
        local char = plr.Character
        local head = char and char:FindFirstChild("Head")
        if not head or ESPObjects[plr] then return end
        local hl = Instance.new("Highlight")
        hl.Name = "NH_ESP"; hl.FillTransparency = 0.7
        hl.OutlineColor = Color3.fromRGB(255, 50, 70); hl.Adornee = char; hl.Parent = char
        local bb = Instance.new("BillboardGui")
        bb.Name = "NH_ESP_Tag"; bb.Size = UDim2.fromOffset(170, 34)
        bb.StudsOffset = Vector3.new(0, 2.6, 0); bb.AlwaysOnTop = true; bb.Adornee = head; bb.Parent = head
        local label = Instance.new("TextLabel")
        label.Size = UDim2.fromScale(1, 1); label.BackgroundTransparency = 1
        label.TextColor3 = Color3.new(1, 1, 1); label.TextStrokeTransparency = 0.4
        label.Font = Enum.Font.GothamBold; label.TextSize = 13; label.Parent = bb
        ESPObjects[plr] = { hl = hl, bb = bb, label = label }
    end

    Starters.PlayerESP = function()
        RunLoop("PlayerESP", 0.5, function()
            for _, plr in ipairs(Players:GetPlayers()) do
                if plr ~= LocalPlayer then
                    local hum = plr.Character and plr.Character:FindFirstChildOfClass("Humanoid")
                    if hum then
                        CreatePlayerESP(plr)
                        local o = ESPObjects[plr]
                        if o then o.label.Text = string.format("%s [%d/%d]", plr.Name, math.floor(hum.Health), math.floor(hum.MaxHealth)) end
                    else
                        RemovePlayerESP(plr)
                    end
                end
            end
        end)
        task.spawn(function()
            while HubSettings.PlayerESP and not HubSettings._Unloaded do task.wait(0.5) end
            for plr in pairs(ESPObjects) do RemovePlayerESP(plr) end
        end)
    end

    Starters.FruitChestESP = function()
        RunLoop("FruitChestESP", 1, function()
            for _, obj in ipairs(Workspace:GetChildren()) do
                local n = obj.Name:lower()
                if (n:find("fruit", 1, true) or n:find("chest", 1, true)) and (obj:IsA("Model") or obj:IsA("Tool")) and not ItemObjects[obj] then
                    local hl = Instance.new("Highlight")
                    hl.Name = "NH_ItemESP"; hl.FillColor = Color3.fromRGB(255, 220, 0)
                    hl.FillTransparency = 0.5; hl.Adornee = obj; hl.Parent = obj
                    ItemObjects[obj] = hl
                end
            end
            for item, hl in pairs(ItemObjects) do
                if not item.Parent then hl:Destroy(); ItemObjects[item] = nil end
            end
        end)
        task.spawn(function()
            while HubSettings.FruitChestESP and not HubSettings._Unloaded do task.wait(0.5) end
            ClearItemESP()
        end)
    end
end

----------------------------------------------------------------------
-- 9H. MISC: anti-AFK, lag reducer, teleport, rejoin persistence
----------------------------------------------------------------------
Starters.ReduceLag = function()
    pcall(function()
        settings().Rendering.QualityLevel = Enum.QualityLevel.Level01
        game:GetService("Lighting").GlobalShadows = false
    end)
end

table.insert(Connections, LocalPlayer.Idled:Connect(function()
    if HubSettings.AntiAFK then
        pcall(function()
            VirtualUser:CaptureController()
            VirtualUser:ClickButton2(Vector2.new())
        end)
    end
end))

-- Save on leave / server hop and re-run the hub after teleporting
table.insert(Connections, LocalPlayer.OnTeleport:Connect(function()
    SaveConfig()
    if HubSettings.AutoReload and queue_on_teleport then
        pcall(queue_on_teleport, 'loadstring(game:HttpGet("' .. LOADER_URL .. '"))()')
    end
end))
table.insert(Connections, Players.PlayerRemoving:Connect(function(plr)
    if plr == LocalPlayer then SaveConfig() end
end))

local function TeleportToSelected()
    local pos = Locations[HubSettings.SelectedLocation]
    if not pos then return false, "Select a location first" end
    Utils.TweenTo(pos, HubSettings.TweenSpeed)
    return true
end

local function StopAllFarming()
    for _, k in ipairs(MOVE_KEYS) do HubSettings[k] = false end
    HubSettings._Retreating = false
    Arb.owner = nil
    Utils.CancelTween()
    Status.Farm, Status.Boss, Status.Elite, Status.Target = "idle", "idle", "idle", nil
end


--====================================================================--
-- 10. GUI
--====================================================================--
do
-- ====== LOGO (optional) ======
-- A) Upload your logo to Roblox, then:  LOGO_ASSET_ID = "rbxassetid://123456"
-- B) Or a direct image link (GitHub raw is best, Discord links expire):
--    LOGO_URL = "https://raw.githubusercontent.com/ohhh128/NAHIDULHUB/main/logo.png"
-- If both fail, a red "NH" badge is drawn. A downloaded logo is cached in
-- NAHIDULHUB/logo.png and reused next time.
local LOGO_ASSET_ID = ""
local LOGO_URL = "https://cdn.discordapp.com/attachments/1564094898926260224/1580116320035536957/image_195992dd-1.jpg?ex=6b1a4d7f&is=6b18fbff&hm=001264f901a6dfee791667788d1495cbb131b317589863245c0834d11fa75c1b&"

local function ResolveLogo()
    if LOGO_ASSET_ID ~= "" then return LOGO_ASSET_ID end
    if not (writefile and getcustomasset) then return nil end
    local cache = FOLDER .. "/logo.png"
    if isfile and isfile(cache) then
        local ok, res = pcall(getcustomasset, cache)
        if ok and res then return res end
    end
    if LOGO_URL ~= "" then
        local ok, res = pcall(function()
            local data = game:HttpGet(LOGO_URL)
            if makefolder and isfolder and not isfolder(FOLDER) then makefolder(FOLDER) end
            writefile(cache, data)
            return getcustomasset(cache)
        end)
        if ok and res then return res end
    end
    return nil
end
local LogoImage = ResolveLogo()

-- ====== THEMES ======
local Themes = {
    ["NH Red"]     = { Accent = Color3.fromRGB(230, 30, 55),  Bg = Color3.fromRGB(12, 12, 16), Panel = Color3.fromRGB(20, 20, 26), Item = Color3.fromRGB(32, 32, 40), Text = Color3.fromRGB(240, 240, 245), Sub = Color3.fromRGB(150, 150, 160) },
    ["Ocean Blue"] = { Accent = Color3.fromRGB(40, 140, 255), Bg = Color3.fromRGB(10, 13, 19), Panel = Color3.fromRGB(17, 23, 33), Item = Color3.fromRGB(27, 36, 50), Text = Color3.fromRGB(235, 242, 250), Sub = Color3.fromRGB(140, 155, 175) },
    ["Violet"]     = { Accent = Color3.fromRGB(150, 80, 255), Bg = Color3.fromRGB(13, 11, 19), Panel = Color3.fromRGB(22, 19, 33), Item = Color3.fromRGB(33, 29, 47), Text = Color3.fromRGB(240, 236, 250), Sub = Color3.fromRGB(155, 148, 175) },
    ["Emerald"]    = { Accent = Color3.fromRGB(30, 200, 120), Bg = Color3.fromRGB(10, 15, 13), Panel = Color3.fromRGB(17, 26, 22), Item = Color3.fromRGB(27, 39, 34), Text = Color3.fromRGB(235, 250, 242), Sub = Color3.fromRGB(140, 170, 155) },
}
local Theme = Themes[HubSettings.Theme] or Themes["NH Red"]

local Refreshers, TabRefresh = {}, {}
local function Reg(fn) fn(); Refreshers[#Refreshers + 1] = fn end
local function RegTab(fn) fn(); TabRefresh[#TabRefresh + 1] = fn end
local function RefreshAll()
    for _, fn in ipairs(Refreshers) do pcall(fn) end
    for _, fn in ipairs(TabRefresh) do pcall(fn) end
end
local function ApplyTheme(name)
    if not Themes[name] then return end
    Theme = Themes[name]
    HubSettings.Theme = name
    RefreshAll()
    MarkDirty()
end
Hooks.Refresh = RefreshAll

local function New(class, props, parent)
    local i = Instance.new(class)
    for k, v in pairs(props) do i[k] = v end
    i.Parent = parent
    return i
end
local function Corner(parent, r) return New("UICorner", { CornerRadius = UDim.new(0, r or 6) }, parent) end

-- ====== ROOT ======
local Gui = Instance.new("ScreenGui")
Gui.Name = "NAHIDULHUB"
Gui.ResetOnSpawn = false
Gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
local okParent = pcall(function() Gui.Parent = (gethui and gethui()) or game:GetService("CoreGui") end)
if not okParent or not Gui.Parent then Gui.Parent = LocalPlayer:WaitForChild("PlayerGui") end

local function MakeLogo(parent, size, pos)
    local holder = New("Frame", { Size = UDim2.fromOffset(size, size), Position = pos, BorderSizePixel = 0, ZIndex = 6 }, parent)
    Corner(holder, size / 2)
    Reg(function() holder.BackgroundColor3 = Theme.Bg end)
    local st = New("UIStroke", { Thickness = 2 }, holder)
    Reg(function() st.Color = Theme.Accent end)
    if LogoImage then
        local img = New("ImageLabel", {
            Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Image = LogoImage,
            ScaleType = Enum.ScaleType.Crop, ZIndex = 7,
        }, holder)
        Corner(img, size / 2)
    else
        local t = New("TextLabel", {
            Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "NH",
            Font = Enum.Font.GothamBlack, TextSize = math.floor(size * 0.42), ZIndex = 7,
        }, holder)
        Reg(function() t.TextColor3 = Theme.Accent end)
    end
    return holder
end

-- ====== WINDOW ======
local WIN_W, WIN_H = 540, 340
local Main = New("Frame", {
    Size = UDim2.fromOffset(WIN_W, WIN_H), Position = UDim2.new(0.5, -WIN_W / 2, 0.5, -WIN_H / 2),
    BorderSizePixel = 0, Visible = true,
}, Gui)
Corner(Main, 12)
Reg(function() Main.BackgroundColor3 = Theme.Bg end)
local mainStroke = New("UIStroke", { Thickness = 1.5 }, Main)
Reg(function() mainStroke.Color = Theme.Accent end)

local vp = Camera.ViewportSize
local baseScale = math.clamp(math.min((vp.X - 20) / WIN_W, (vp.Y - 30) / WIN_H), 0.5, 1)
local ScaleObj = New("UIScale", { Scale = baseScale }, Main)

local function SetOpen(open)
    if open then
        Main.Visible = true
        ScaleObj.Scale = baseScale * 0.85
        TweenService:Create(ScaleObj, TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = baseScale }):Play()
    else
        Main.Visible = false
    end
end

local Header = New("Frame", { Size = UDim2.new(1, 0, 0, 34), BackgroundTransparency = 1 }, Main)
local Title = New("TextLabel", {
    Size = UDim2.new(0, 300, 1, 0), Position = UDim2.fromOffset(14, 0), BackgroundTransparency = 1,
    Text = "NAHIDULHUB  |  Version: " .. VERSION, Font = Enum.Font.GothamBold, TextSize = 13,
    TextXAlignment = Enum.TextXAlignment.Left,
}, Header)
Reg(function() Title.TextColor3 = Theme.Accent end)
local Close = New("TextButton", {
    Size = UDim2.fromOffset(28, 24), Position = UDim2.new(1, -36, 0.5, -12),
    Text = "X", Font = Enum.Font.GothamBlack, TextSize = 16, BackgroundTransparency = 1,
}, Header)
Reg(function() Close.TextColor3 = Theme.Text end)
Close.MouseButton1Click:Connect(function() SetOpen(false) end)
MakeLogo(Main, 40, UDim2.new(0.5, -20, 0, -10))

do -- drag by header
    local dragging, dragStart, startPos
    Header.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
            dragging, dragStart, startPos = true, i.Position, Main.Position
        end
    end)
    table.insert(Connections, UserInputService.InputChanged:Connect(function(i)
        if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
            local d = i.Position - dragStart
            Main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
        end
    end))
    table.insert(Connections, UserInputService.InputEnded:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then dragging = false end
    end))
end

-- Sidebar: profile, search, tabs
local Sidebar = New("Frame", { Size = UDim2.new(0, 132, 1, -46), Position = UDim2.fromOffset(8, 38), BorderSizePixel = 0 }, Main)
Corner(Sidebar, 8)
Reg(function() Sidebar.BackgroundColor3 = Theme.Panel end)

local Profile = New("Frame", { Size = UDim2.new(1, -12, 0, 34), Position = UDim2.fromOffset(6, 4), BackgroundTransparency = 1 }, Sidebar)
local Avatar = New("ImageLabel", { Size = UDim2.fromOffset(28, 28), Position = UDim2.fromOffset(0, 3), BorderSizePixel = 0 }, Profile)
Corner(Avatar, 14)
Reg(function() Avatar.BackgroundColor3 = Theme.Item end)
task.spawn(function()
    pcall(function()
        Avatar.Image = Players:GetUserThumbnailAsync(LocalPlayer.UserId, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size48x48)
    end)
end)
local NameLabel = New("TextLabel", {
    Size = UDim2.new(1, -34, 1, 0), Position = UDim2.fromOffset(34, 0), BackgroundTransparency = 1,
    Text = string.sub(LocalPlayer.Name, 1, 3) .. "********", Font = Enum.Font.GothamMedium, TextSize = 12,
    TextXAlignment = Enum.TextXAlignment.Left,
}, Profile)
Reg(function() NameLabel.TextColor3 = Theme.Text end)

local SearchBox = New("TextBox", {
    Size = UDim2.new(1, -12, 0, 26), Position = UDim2.fromOffset(6, 40), BorderSizePixel = 0,
    PlaceholderText = "Search features...", Text = "", ClearTextOnFocus = false,
    Font = Enum.Font.Gotham, TextSize = 12, TextXAlignment = Enum.TextXAlignment.Left,
}, Sidebar)
Corner(SearchBox, 6)
New("UIPadding", { PaddingLeft = UDim.new(0, 8) }, SearchBox)
Reg(function()
    SearchBox.BackgroundColor3 = Theme.Item
    SearchBox.TextColor3 = Theme.Text
    SearchBox.PlaceholderColor3 = Theme.Sub
end)

local TabList = New("ScrollingFrame", {
    Size = UDim2.new(1, 0, 1, -72), Position = UDim2.fromOffset(0, 70), BackgroundTransparency = 1, BorderSizePixel = 0,
    ScrollBarThickness = 0, CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
}, Sidebar)
New("UIListLayout", { Padding = UDim.new(0, 3), SortOrder = Enum.SortOrder.LayoutOrder }, TabList)
New("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6) }, TabList)

local Content = New("Frame", { Size = UDim2.new(1, -156, 1, -46), Position = UDim2.fromOffset(148, 38), BorderSizePixel = 0 }, Main)
Corner(Content, 8)
Reg(function() Content.BackgroundColor3 = Theme.Panel end)

-- ====== TOASTS (stacked status notifications) ======
local Toasts = {}
local function LayoutToasts()
    for i, t in ipairs(Toasts) do
        TweenService:Create(t, TweenInfo.new(0.2), { Position = UDim2.new(0.5, -140, 1, -56 - (#Toasts - i) * 38) }):Play()
    end
end
Hooks.Toast = function(text)
    local t = New("TextLabel", {
        Size = UDim2.fromOffset(280, 32), Position = UDim2.new(0.5, -140, 1, 40),
        Text = text, Font = Enum.Font.GothamMedium, TextSize = 12, BorderSizePixel = 0, TextWrapped = true,
        BackgroundColor3 = Theme.Panel, TextColor3 = Theme.Text,
    }, Gui)
    Corner(t, 8)
    New("UIStroke", { Color = Theme.Accent, Thickness = 1 }, t)
    table.insert(Toasts, t)
    if #Toasts > 4 then
        local old = table.remove(Toasts, 1)
        old:Destroy()
    end
    LayoutToasts()
    task.delay(3.5, function()
        local i = table.find(Toasts, t)
        if i then table.remove(Toasts, i) end
        if t.Parent then
            local tw = TweenService:Create(t, TweenInfo.new(0.25), { Position = UDim2.new(0.5, -140, 1, 40) })
            tw:Play(); tw.Completed:Wait(); t:Destroy()
        end
        LayoutToasts()
    end)
end

-- ====== CONTROL BUILDERS ======
local Pages, TabButtons, TabSelected = {}, {}, {}
local Updaters, SearchIndex = {}, {}
local CurrentTab = "Main"

local function SelectTab(name)
    if name ~= "Search" then CurrentTab = name end
    for n, p in pairs(Pages) do p.Visible = (n == name) end
    for n in pairs(TabButtons) do TabSelected[n] = (n == name) end
    for _, fn in ipairs(TabRefresh) do pcall(fn) end
end

local function MakeControls(parent, scroller, ctx)
    local C = {}
    local order = 0

    local function Row(height)
        order += 1
        local r = New("Frame", { Size = UDim2.new(1, 0, 0, height), BorderSizePixel = 0, LayoutOrder = order }, parent)
        Corner(r, 7)
        Reg(function() r.BackgroundColor3 = Theme.Item end)
        return r
    end
    local function RowLabel(row, text)
        local l = New("TextLabel", {
            Size = UDim2.new(1, -70, 0, 34), Position = UDim2.fromOffset(10, 0), BackgroundTransparency = 1,
            Text = text, Font = Enum.Font.GothamMedium, TextSize = 13, TextXAlignment = Enum.TextXAlignment.Left,
            TextTruncate = Enum.TextTruncate.AtEnd,
        }, row)
        Reg(function() l.TextColor3 = Theme.Text end)
        return l
    end
    local function Index(text, row)
        SearchIndex[#SearchIndex + 1] = { text = text, row = row, tab = ctx.tab, group = ctx.group, open = ctx.open }
    end

    -- Toggle. `sub` = optional table key (e.g. SelectedBosses["Bobby"])
    function C.Toggle(text, key, sub)
        local row = Row(34)
        RowLabel(row, text)
        Index(text, row)
        local track = New("Frame", { Size = UDim2.fromOffset(40, 20), Position = UDim2.new(1, -50, 0.5, -10), BorderSizePixel = 0 }, row)
        Corner(track, 10)
        local knob = New("Frame", { Size = UDim2.fromOffset(14, 14), BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0 }, track)
        Corner(knob, 7)
        local function get() if sub then return HubSettings[key][sub] == true end return HubSettings[key] end
        local function render()
            local v = get()
            knob.Position = v and UDim2.fromOffset(23, 3) or UDim2.fromOffset(3, 3)
            track.BackgroundColor3 = v and Theme.Accent or Theme.Panel
        end
        Reg(render)
        local click = New("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "" }, row)
        click.MouseButton1Click:Connect(function()
            local nv = not get()
            if sub then HubSettings[key][sub] = nv else HubSettings[key] = nv end
            render()
            if nv and not sub and Starters[key] then Starters[key]() end
            MarkDirty()
        end)
    end

    function C.Slider(text, key, min, max, suffix)
        suffix = suffix or ""
        local row = Row(48)
        RowLabel(row, text)
        Index(text, row)
        local val = New("TextLabel", {
            Size = UDim2.fromOffset(90, 28), Position = UDim2.new(1, -100, 0, 0), BackgroundTransparency = 1,
            Font = Enum.Font.GothamBold, TextSize = 12, TextXAlignment = Enum.TextXAlignment.Right,
        }, row)
        Reg(function() val.TextColor3 = Theme.Accent end)
        local bar = New("Frame", { Size = UDim2.new(1, -20, 0, 6), Position = UDim2.new(0, 10, 0, 34), BorderSizePixel = 0 }, row)
        Corner(bar, 3)
        Reg(function() bar.BackgroundColor3 = Theme.Panel end)
        local fill = New("Frame", { Size = UDim2.fromScale(0, 1), BorderSizePixel = 0 }, bar)
        Corner(fill, 3)
        Reg(function() fill.BackgroundColor3 = Theme.Accent end)
        local function render()
            local v = HubSettings[key]
            fill.Size = UDim2.fromScale(math.clamp((v - min) / (max - min), 0, 1), 1)
            val.Text = tostring(v) .. suffix
        end
        Reg(render)
        local dragging = false
        local function setFromX(x)
            local rel = math.clamp((x - bar.AbsolutePosition.X) / math.max(bar.AbsoluteSize.X, 1), 0, 1)
            HubSettings[key] = math.floor(min + (max - min) * rel + 0.5)
            render()
            MarkDirty()
        end
        local hit = New("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "" }, row)
        hit.InputBegan:Connect(function(i)
            if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
                dragging = true
                scroller.ScrollingEnabled = false
                setFromX(i.Position.X)
            end
        end)
        table.insert(Connections, UserInputService.InputChanged:Connect(function(i)
            if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
                setFromX(i.Position.X)
            end
        end))
        table.insert(Connections, UserInputService.InputEnded:Connect(function(i)
            if dragging and (i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch) then
                dragging = false
                scroller.ScrollingEnabled = true
            end
        end))
    end

    function C.Dropdown(text, key, options, onPick)
        order += 1
        local holder = New("Frame", {
            Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, LayoutOrder = order,
        }, parent)
        New("UIListLayout", { Padding = UDim.new(0, 3), SortOrder = Enum.SortOrder.LayoutOrder }, holder)
        local head = New("Frame", { Size = UDim2.new(1, 0, 0, 34), BorderSizePixel = 0, LayoutOrder = 1 }, holder)
        Corner(head, 7)
        Reg(function() head.BackgroundColor3 = Theme.Item end)
        local lbl = RowLabel(head, text)
        lbl.Size = UDim2.new(0.5, -10, 0, 34)
        Index(text, holder)
        local cur = New("TextLabel", {
            Size = UDim2.new(0.5, -14, 0, 34), Position = UDim2.new(0.5, 4, 0, 0), BackgroundTransparency = 1,
            Font = Enum.Font.GothamBold, TextSize = 12, TextXAlignment = Enum.TextXAlignment.Right,
            TextTruncate = Enum.TextTruncate.AtEnd,
        }, head)
        Reg(function()
            cur.TextColor3 = Theme.Accent
            local v = HubSettings[key]
            cur.Text = ((v == nil or v == "") and "Select" or tostring(v)) .. "  v"
        end)
        local list = New("Frame", {
            Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1,
            Visible = false, LayoutOrder = 2,
        }, holder)
        New("UIListLayout", { Padding = UDim.new(0, 3) }, list)
        for _, opt in ipairs(options) do
            local ob = New("TextButton", {
                Size = UDim2.new(1, -12, 0, 28), Text = tostring(opt), Font = Enum.Font.Gotham, TextSize = 12, BorderSizePixel = 0,
            }, list)
            Corner(ob, 6)
            Reg(function() ob.BackgroundColor3 = Theme.Bg; ob.TextColor3 = Theme.Text end)
            ob.MouseButton1Click:Connect(function()
                HubSettings[key] = opt
                cur.Text = tostring(opt) .. "  v"
                list.Visible = false
                if onPick then onPick(opt) end
                MarkDirty()
            end)
        end
        local click = New("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "" }, head)
        click.MouseButton1Click:Connect(function() list.Visible = not list.Visible end)
    end

    function C.Input(text, key, placeholder)
        local row = Row(34)
        local lbl = RowLabel(row, text)
        lbl.Size = UDim2.new(1, -180, 0, 34)
        Index(text, row)
        local box = New("TextBox", {
            Size = UDim2.fromOffset(160, 24), Position = UDim2.new(1, -170, 0.5, -12), BorderSizePixel = 0,
            PlaceholderText = placeholder or "", ClearTextOnFocus = false, Font = Enum.Font.Gotham, TextSize = 12,
            Text = tostring(HubSettings[key] or ""),
        }, row)
        Corner(box, 6)
        Reg(function()
            box.BackgroundColor3 = Theme.Bg; box.TextColor3 = Theme.Text; box.PlaceholderColor3 = Theme.Sub
            if not box:IsFocused() then box.Text = tostring(HubSettings[key] or "") end
        end)
        box.FocusLost:Connect(function()
            HubSettings[key] = box.Text
            MarkDirty()
        end)
    end

    function C.Button(text, callback)
        local row = Row(34)
        Index(text, row)
        local b = New("TextButton", {
            Size = UDim2.fromScale(1, 1), Text = text, Font = Enum.Font.GothamBold, TextSize = 13, BorderSizePixel = 0,
        }, row)
        Corner(b, 7)
        Reg(function() b.BackgroundColor3 = Theme.Accent; b.TextColor3 = Color3.new(1, 1, 1) end)
        b.MouseButton1Click:Connect(function()
            local ok, err = pcall(callback)
            if not ok then warn("[NAHIDULHUB] button error: " .. tostring(err)) end
        end)
    end

    function C.Note(text)
        order += 1
        local l = New("TextLabel", {
            Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1,
            Text = text, Font = Enum.Font.Gotham, TextSize = 11, TextWrapped = true,
            TextXAlignment = Enum.TextXAlignment.Left, LayoutOrder = order,
        }, parent)
        Reg(function() l.TextColor3 = Theme.Sub end)
    end

    -- Live text line (updated twice a second while the menu is open)
    function C.Info(getText)
        order += 1
        local l = New("TextLabel", {
            Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, TextWrapped = true,
            BackgroundTransparency = 1, Font = Enum.Font.GothamMedium, TextSize = 12,
            TextXAlignment = Enum.TextXAlignment.Left, LayoutOrder = order,
        }, parent)
        Reg(function() l.TextColor3 = Theme.Text end)
        local function upd() l.Text = getText() end
        Updaters[#Updaters + 1] = upd
        pcall(upd)
    end

    -- Progress bar. getFn returns fraction (0-1), label text
    function C.Progress(text, getFn)
        local row = Row(44)
        local lbl = RowLabel(row, text)
        lbl.Size = UDim2.new(0.4, 0, 0, 26)
        local val = New("TextLabel", {
            Size = UDim2.new(0.6, -20, 0, 26), Position = UDim2.new(0.4, 10, 0, 0), BackgroundTransparency = 1,
            Font = Enum.Font.GothamBold, TextSize = 12, TextXAlignment = Enum.TextXAlignment.Right,
            TextTruncate = Enum.TextTruncate.AtEnd,
        }, row)
        Reg(function() val.TextColor3 = Theme.Accent end)
        local bar = New("Frame", { Size = UDim2.new(1, -20, 0, 8), Position = UDim2.new(0, 10, 0, 30), BorderSizePixel = 0 }, row)
        Corner(bar, 4)
        Reg(function() bar.BackgroundColor3 = Theme.Panel end)
        local fill = New("Frame", { Size = UDim2.fromScale(0, 1), BorderSizePixel = 0 }, bar)
        Corner(fill, 4)
        Reg(function() fill.BackgroundColor3 = Theme.Accent end)
        local function upd()
            local frac, txt = getFn()
            fill.Size = UDim2.fromScale(math.clamp(frac or 0, 0, 1), 1)
            val.Text = txt or ""
        end
        Updaters[#Updaters + 1] = upd
        pcall(upd)
    end

    -- Collapsible group
    function C.Group(title)
        order += 1
        local holder = New("Frame", {
            Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, LayoutOrder = order,
        }, parent)
        New("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, holder)
        local head = New("Frame", { Size = UDim2.new(1, 0, 0, 36), BorderSizePixel = 0, LayoutOrder = 1 }, holder)
        Corner(head, 8)
        Reg(function() head.BackgroundColor3 = Theme.Item end)
        local t = New("TextLabel", {
            Size = UDim2.new(1, -40, 1, 0), Position = UDim2.fromOffset(12, 0), BackgroundTransparency = 1,
            Text = title, Font = Enum.Font.GothamBold, TextSize = 13, TextXAlignment = Enum.TextXAlignment.Left,
        }, head)
        Reg(function() t.TextColor3 = Theme.Text end)
        local arrow = New("TextLabel", {
            Size = UDim2.fromOffset(26, 36), Position = UDim2.new(1, -30, 0, 0), BackgroundTransparency = 1,
            Text = ">", Font = Enum.Font.GothamBlack, TextSize = 15,
        }, head)
        Reg(function() arrow.TextColor3 = Theme.Accent end)
        local body = New("Frame", {
            Size = UDim2.new(1, -8, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1,
            Visible = false, LayoutOrder = 2,
        }, holder)
        New("UIListLayout", { Padding = UDim.new(0, 5), SortOrder = Enum.SortOrder.LayoutOrder }, body)
        New("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingTop = UDim.new(0, 2), PaddingBottom = UDim.new(0, 4) }, body)
        local function open() body.Visible = true; arrow.Text = "v" end
        local click = New("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "" }, head)
        click.MouseButton1Click:Connect(function()
            body.Visible = not body.Visible
            arrow.Text = body.Visible and "v" or ">"
        end)
        return MakeControls(body, scroller, { tab = ctx.tab, group = title, open = open })
    end

    return C
end

local tabOrder = 0
local function Tab(name, hidden)
    tabOrder += 1
    local page = New("ScrollingFrame", {
        Size = UDim2.new(1, -10, 1, -10), Position = UDim2.fromOffset(6, 5), BackgroundTransparency = 1, BorderSizePixel = 0,
        ScrollBarThickness = 3, CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y, Visible = false,
    }, Content)
    Reg(function() page.ScrollBarImageColor3 = Theme.Accent end)
    New("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, page)
    New("UIPadding", { PaddingRight = UDim.new(0, 6), PaddingBottom = UDim.new(0, 6) }, page)
    Pages[name] = page

    if not hidden then
        local btn = New("TextButton", {
            Size = UDim2.new(1, 0, 0, 30), Text = "  " .. name, Font = Enum.Font.GothamBold, TextSize = 12,
            BorderSizePixel = 0, LayoutOrder = tabOrder, AutoButtonColor = false, TextXAlignment = Enum.TextXAlignment.Left,
        }, TabList)
        Corner(btn, 6)
        TabButtons[name] = btn
        local bar = New("Frame", { Size = UDim2.new(0, 3, 0, 16), Position = UDim2.new(0, 3, 0.5, -8), BorderSizePixel = 0 }, btn)
        Corner(bar, 2)
        RegTab(function()
            local sel = TabSelected[name]
            btn.BackgroundColor3 = sel and Theme.Item or Theme.Panel
            btn.TextColor3 = sel and Theme.Text or Theme.Sub
            bar.BackgroundColor3 = Theme.Accent
            bar.Visible = sel and true or false
        end)
        btn.MouseButton1Click:Connect(function() SelectTab(name) end)
    end
    return MakeControls(page, page, { tab = name })
end

-- ====== SEARCH ======
local SearchPage
local function RunSearch(q)
    for _, c in ipairs(SearchPage:GetChildren()) do
        if c.Name == "Result" or c.Name == "Hint" then c:Destroy() end
    end
    q = q:lower()
    local shown = 0
    for _, e in ipairs(SearchIndex) do
        local hay = (e.text .. " " .. e.tab .. " " .. (e.group or "")):lower()
        if hay:find(q, 1, true) then
            shown += 1
            if shown > 20 then break end
            local b = New("TextButton", {
                Name = "Result", Size = UDim2.new(1, 0, 0, 40), BorderSizePixel = 0, LayoutOrder = shown,
                Text = "", AutoButtonColor = true,
            }, SearchPage)
            Corner(b, 7)
            b.BackgroundColor3 = Theme.Item
            New("TextLabel", {
                Size = UDim2.new(1, -16, 0, 20), Position = UDim2.fromOffset(10, 3), BackgroundTransparency = 1,
                Text = e.text, Font = Enum.Font.GothamBold, TextSize = 12, TextColor3 = Theme.Text,
                TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd,
            }, b)
            New("TextLabel", {
                Size = UDim2.new(1, -16, 0, 14), Position = UDim2.fromOffset(10, 22), BackgroundTransparency = 1,
                Text = e.tab .. (e.group and ("  >  " .. e.group) or ""), Font = Enum.Font.Gotham, TextSize = 11,
                TextColor3 = Theme.Accent, TextXAlignment = Enum.TextXAlignment.Left,
            }, b)
            b.MouseButton1Click:Connect(function()
                SelectTab(e.tab)
                if e.open then e.open() end
                SearchBox.Text = ""
                task.wait(0.05)
                local page = Pages[e.tab]
                if page and e.row and e.row.Parent then
                    local y = e.row.AbsolutePosition.Y - page.AbsolutePosition.Y + page.CanvasPosition.Y - 8
                    page.CanvasPosition = Vector2.new(0, math.max(y, 0))
                end
            end)
        end
    end
    if shown == 0 then
        New("TextLabel", {
            Name = "Hint", Size = UDim2.new(1, 0, 0, 30), BackgroundTransparency = 1, Text = "No features match.",
            Font = Enum.Font.Gotham, TextSize = 12, TextColor3 = Theme.Sub,
        }, SearchPage)
    end
end

--====================================================================--
-- 11. BUILD TABS
--====================================================================--
local function StartEnabled()
    for key, starter in pairs(Starters) do
        if HubSettings[key] then task.spawn(starter) end
    end
end

local function TargetProgress()
    local m = Status.Target
    local h = m and m.Parent and m:FindFirstChildOfClass("Humanoid")
    if h and h.MaxHealth > 0 then
        local f = h.Health / h.MaxHealth
        return f, string.format("%s  %d%%", Utils.StripLevel(m.Name), math.floor(f * 100))
    end
    return 0, "no target"
end

-- ---- Main ----
local MainTab = Tab("Main")
do
    local g = MainTab.Group("Overview")
    g.Info(function() return "Player: " .. string.sub(LocalPlayer.Name, 1, 3) .. "********" end)
    g.Info(function() return "Level: " .. PlayerLevel() .. "   |   Sea: " .. (Sea == 0 and "unknown" or Sea) end)
    g.Info(function() return "Health: " .. math.floor(Utils.HealthPct()) .. "%" end)
    g.Info(function()
        local b, f = DataValue("Beli"), DataValue("Fragments")
        local gb = (b and Session.startBeli) and (b - Session.startBeli) or 0
        local gf = (f and Session.startFrag) and (f - Session.startFrag) or 0
        return string.format("Session: %+d Beli   %+d Fragments", gb, gf)
    end)
    g.Note("Tap the round NH button any time to open / close this menu. Use the search box to find any feature.")

    local s = MainTab.Group("Live Status")
    s.Info(function() return "Farm: " .. Status.Farm end)
    s.Info(function() return "Boss: " .. Status.Boss end)
    s.Info(function() return "Elite: " .. Status.Elite end)
    s.Info(function() return "Weapon: " .. Status.Tool end)
    s.Info(function() return "Moving task: " .. (Arb.owner or "none") end)
    s.Progress("Target Health", TargetProgress)

    local q = MainTab.Group("Controls")
    q.Button("Stop All Farming", function()
        StopAllFarming()
        RefreshAll()
        Notify("All farming stopped", true)
    end)
end

-- ---- Level Farm ----
local LevelTab = Tab("Level Farm")
do
    local g = LevelTab.Group("Level Farm")
    g.Toggle("Auto Farm Level", "AutoFarmLevel")
    g.Toggle("Auto Quest", "AutoQuest")
    g.Toggle("Farm Any Hostile (ignore quest)", "FarmNearest")
    g.Progress("Target Health", TargetProgress)
    g.Info(function()
        local q = QuestFor(PlayerLevel())
        if not q then return "Quest: none for this sea" end
        return string.format("Quest: %s  (enemy: %s, Lv %d-%d)", q[4], q[6], q[2], q[3])
    end)
    g.Info(function() return "Status: " .. Status.Farm end)
    g.Note("Only verified hostile enemies of the active quest are attacked. NPCs, quest givers, shops and players are blocked.")

    local m = LevelTab.Group("Material Farm")
    local mats = { "Custom" }
    for n in pairs(MaterialMobs) do mats[#mats + 1] = n end
    table.sort(mats)
    m.Toggle("Auto Material Farm", "AutoMaterial")
    m.Dropdown("Material", "Material", mats)
    m.Input("Custom enemies", "CustomMobs", "Bandit, Monkey")
    m.Note("'Custom': type exact enemy names separated by commas.")
end

-- ---- Boss Farm ----
local BossTab = Tab("Boss Farm")
do
    local g = BossTab.Group("Auto Boss")
    g.Toggle("Auto Boss Farm", "AutoBoss")
    g.Toggle("Farm Any Detected Boss", "BossAny")
    g.Progress("Boss Health", TargetProgress)
    g.Info(function() return "Status: " .. Status.Boss end)

    local sel = BossTab.Group("Select Bosses")
    for _, name in ipairs(BossList) do sel.Toggle(name, "SelectedBosses", name) end

    local tr = BossTab.Group("Boss Tracker")
    for _, name in ipairs(BossList) do
        tr.Info(function()
            local st = BossState[name]
            if not st then return name .. ":  scanning..." end
            if st.alive and st.model then
                local h = st.model:FindFirstChildOfClass("Humanoid")
                local r = st.model:FindFirstChild("HumanoidRootPart")
                local pct = (h and h.MaxHealth > 0) and math.floor(h.Health / h.MaxHealth * 100) or 0
                local root = Utils.Root()
                local dist = (r and root) and math.floor((root.Position - r.Position).Magnitude) or 0
                local pos = r and string.format("%d, %d, %d", r.Position.X, r.Position.Y, r.Position.Z) or "?"
                return string.format("[ALIVE] %s  %d%%  %d studs  @ %s", name, pct, dist, pos)
            end
            if st.deadAt then return string.format("%s:  respawning (dead %ds ago)", name, math.floor(os.clock() - st.deadAt)) end
            return name .. ":  not spawned"
        end)
    end

    local e = BossTab.Group("Elite Hunter")
    e.Toggle("Auto Elite Hunter", "AutoElite")
    e.Info(function() return "Status: " .. Status.Elite end)
    for _, name in ipairs(EliteNames) do
        e.Info(function()
            local st = BossState[name]
            if st and st.alive and st.model then return "[ALIVE] " .. name end
            return name .. ":  not spawned"
        end)
    end
end

-- ---- Items ----
local ItemsTab = Tab("Items")
do
    local c = ItemsTab.Group("Collection")
    c.Toggle("Auto Chest Collection", "AutoChest")
    c.Toggle("Auto Fruit Collection", "AutoFruit")
    c.Toggle("Drop / Item Notifications", "NotifyDrops")

    local s = ItemsTab.Group("Auto Stats")
    s.Toggle("Auto Stats", "AutoStats")
    s.Dropdown("Stat", "StatChoice", { "Melee", "Defense", "Sword", "Gun", "Demon Fruit" })
    s.Slider("Points per tick", "StatPoints", 1, 50)
    s.Info(function() return "Unspent points: " .. tostring(DataValue("Points") or "?") end)

    local e = ItemsTab.Group("Equipment")
    e.Toggle("Auto Equip Weapon", "AutoEquipWeapon")
    e.Toggle("Auto Haki", "AutoHaki")
end

-- ---- Combat ----
local CombatTab = Tab("Combat")
do
    local w = CombatTab.Group("Weapon & Speed")
    w.Dropdown("Weapon", "Weapon", { "Melee", "Sword", "Fruit", "Gun" })
    w.Slider("Height Offset", "FarmOffset", 0, 30, " studs")
    w.Slider("Farm Speed", "FarmSpeed", 1, 10)
    w.Toggle("Fast Attack", "FastAttack")
    w.Button("Test Attack (nearest enemy)", function()
        local e = Combat.FindEnemy(nil)
        if not e then Notify("No hostile enemy found nearby", true); return end
        local validator = function(m) return Targeting.IsHostileMob(m, nil) end
        Combat.Equip()
        Notify("Weapon: " .. tostring(Status.Tool), true)
        for _ = 1, 10 do Combat.Attack(e, validator); task.wait(0.1) end
    end)

    local p = CombatTab.Group("PvP")
    p.Toggle("Auto Kill Player", "AutoKillPlayer")
    p.Slider("Kill Range", "KillRange", 50, 2000, " studs")
    p.Toggle("Aim Lock", "AimLock")
    p.Slider("Aim FOV", "AimFOV", 50, 600, " px")
    p.Slider("Aim Smoothness", "AimSmooth", 0, 90, " %")

    local s = CombatTab.Group("Safety")
    s.Toggle("Safe-Zone Retreat", "SafeRetreat")
    s.Slider("Retreat At Health", "RetreatHealthPct", 5, 90, " %")
end

-- ---- Settings ----
local SettingsTab = Tab("Settings")
do
    local cfg = SettingsTab.Group("Config")
    cfg.Toggle("Auto Save", "AutoSave")
    cfg.Button("Save Config Now", function()
        Notify(SaveConfig() and "Config saved" or "Saving not supported by this executor", true)
    end)
    cfg.Button("Load Saved Config", function()
        if LoadConfig() then
            ApplyTheme(HubSettings.Theme); RefreshAll(); StartEnabled()
            Notify("Config loaded", true)
        else
            Notify("No saved config found", true)
        end
    end)
    cfg.Button("Reset To Defaults", function()
        ResetConfig()
        StopAllFarming()
        ApplyTheme(HubSettings.Theme); RefreshAll()
        Notify("Settings reset to defaults", true)
    end)

    local look = SettingsTab.Group("Appearance")
    local names = {}
    for n in pairs(Themes) do names[#names + 1] = n end
    table.sort(names)
    look.Dropdown("Theme", "Theme", names, ApplyTheme)

    local n = SettingsTab.Group("Notifications")
    n.Toggle("Status Notifications", "Notifications")

    local sc = SettingsTab.Group("Script")
    sc.Toggle("Re-run hub after server hop", "AutoReload")
    sc.Note("Settings are saved to NAHIDULHUB/config.json in your executor's workspace folder and restored every time you run the script.")
    SettingsTab._script = sc
end

-- ---- Misc ----
local MiscTab = Tab("Misc")
do
    local sea = MiscTab.Group("Sea Events")
    sea.Dropdown("Boat", "BoatName", { "Beast Hunter", "Pirate Brigade", "Pirate Sloop" })
    sea.Toggle("Auto Buy Boat", "AutoBuyBoat")
    sea.Toggle("Auto Sail", "AutoSail")
    sea.Toggle("Auto Terrorshark", "AutoTerrorshark")
    sea.Toggle("Auto Leviathan", "AutoLeviathan")
    sea.Slider("Attack Height", "SeaOffset", 10, 80, " studs")

    local tp = MiscTab.Group("Teleport")
    tp.Dropdown("Location", "SelectedLocation", Utils.LocationNames())
    tp.Slider("Tween Speed", "TweenSpeed", 50, 400, " st/s")
    tp.Button("Tween To Location", function()
        local ok, msg = TeleportToSelected()
        if not ok then Notify(msg, true) end
    end)
    tp.Button("Cancel Movement", Utils.CancelTween)

    local esp = MiscTab.Group("ESP")
    esp.Toggle("Player ESP (Box/Name/Health)", "PlayerESP")
    esp.Toggle("Fruit / Chest ESP", "FruitChestESP")

    local m = MiscTab.Group("Misc")
    m.Toggle("Anti AFK", "AntiAFK")
    m.Toggle("Reduce Graphics Lag", "ReduceLag")
end

-- hidden search results page
Tab("Search", true)
SearchPage = Pages["Search"]

table.insert(Connections, SearchBox:GetPropertyChangedSignal("Text"):Connect(function()
    local q = SearchBox.Text
    if q == "" then
        SelectTab(CurrentTab)
    else
        SelectTab("Search")
        RunSearch(q)
    end
end))

--====================================================================--
-- 12. FLOATING LOGO BUTTON, UNLOAD, START
--====================================================================--
local FloatSize = 54
local FloatHolder = New("Frame", {
    Size = UDim2.fromOffset(FloatSize, FloatSize), Position = UDim2.fromOffset(14, 110), BackgroundTransparency = 1,
}, Gui)
MakeLogo(FloatHolder, FloatSize, UDim2.fromOffset(0, 0))
local FloatBtn = New("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "", ZIndex = 20 }, FloatHolder)

do
    local pressing, moved, startInput, startPos = false, 0, nil, nil
    FloatBtn.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
            pressing, moved, startInput, startPos = true, 0, i.Position, FloatHolder.Position
        end
    end)
    table.insert(Connections, UserInputService.InputChanged:Connect(function(i)
        if pressing and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
            local d = i.Position - startInput
            moved = math.max(moved, d.Magnitude)
            if moved > 8 then
                FloatHolder.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
            end
        end
    end))
    table.insert(Connections, UserInputService.InputEnded:Connect(function(i)
        if pressing and (i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch) then
            pressing = false
            if moved <= 8 then SetOpen(not Main.Visible) end
        end
    end))
end

-- One shared UI refresh loop (only works while the menu is visible)
task.spawn(function()
    while not HubSettings._Unloaded do
        if Main.Visible then
            for _, fn in ipairs(Updaters) do pcall(fn) end
        end
        task.wait(0.5)
    end
end)

local function Unload()
    if HubSettings.AutoSave then SaveConfig() end -- keep the user's settings before stopping loops
    HubSettings._Unloaded = true
    for k in pairs(Defaults) do
        if type(HubSettings[k]) == "boolean" then HubSettings[k] = false end
    end
    Utils.CancelTween()
    for plr in pairs(ESPObjects) do RemovePlayerESP(plr) end
    ClearItemESP()
    for _, c in ipairs(Connections) do pcall(function() c:Disconnect() end) end
    pcall(function() Gui:Destroy() end)
    getgenv().NH_Unload = nil
end
getgenv().NH_Unload = Unload
SettingsTab._script.Button("Unload Hub", Unload)

SelectTab("Main")
StartEnabled()
Notify("NAHIDULHUB v" .. VERSION .. " loaded. Tap the NH button to open/close", true)
end -- GUI
