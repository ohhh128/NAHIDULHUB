--[[
    NAHIDULHUB v5.0
    =====================================================================
    Categories : Main | Combat | Level Farm | Boss Farm | Raid | Sea Events |
                 Items | Visuals | Monitor | Settings | Misc
    Design     : one scheduler runs every feature (no duplicate tasks, every
                 task has a token + its own event connections, so turning a
                 feature OFF really stops it and disconnects its events).
    Safety     : * Automation only starts after you tick
                   Settings > Safety > "Authorized environment"
                   (your own game or an explicitly authorized test place).
                 * v5 NEVER calls the game's RemoteEvents / RemoteFunctions and
                   does not touch anti-cheat. It reads game state and uses
                   ordinary input (tool activation, mouse/touch click, key press).
                 * Owners of their own game can plug their own functions into
                   the `Adapter.Hooks` table (e.g. a quest-start function).
                 * Targets are verified hostile enemies only; the check is
                   repeated before every hit.
    See NAHIDULHUB_V5_DOCS.md for bug list, usage and editing guide.
    =====================================================================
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
local GuiService          = game:GetService("GuiService")
local Lighting            = game:GetService("Lighting")
local StatsService        = game:GetService("Stats")

local LocalPlayer = Players.LocalPlayer

local VERSION    = "5.0"
local BUILD      = "2026-12-10"
local LOADER_URL = "https://raw.githubusercontent.com/ohhh128/NAHIDULHUB/main/NAHIDULHUB.lua"
local FOLDER     = "NAHIDULHUB"
local FILE       = FOLDER .. "/config.json"

local function Cam() return Workspace.CurrentCamera end

-- What this executor supports (shown in Settings > Version Info)
local Caps = {
    save      = (writefile and readfile and isfile) and true or false,
    asset     = getcustomasset ~= nil,
    clipboard = setclipboard ~= nil,
    queue     = queue_on_teleport ~= nil,
    prompt    = fireproximityprompt ~= nil,
    click     = fireclickdetector ~= nil,
}

--====================================================================--
-- 2. LOG (debug logging ring buffer)
--====================================================================--
local Log = { lines = {}, debug = false }
function Log.add(level, msg)
    msg = tostring(msg)
    Log.lines[#Log.lines + 1] = string.format("%s %s %s", os.date("%H:%M:%S"), level, msg)
    if #Log.lines > 60 then table.remove(Log.lines, 1) end
    if level == "E" then
        warn("[NAHIDULHUB] " .. msg)
    elseif Log.debug then
        print("[NAHIDULHUB] " .. msg)
    end
end
function Log.i(m) Log.add("I", m) end
function Log.w(m) Log.add("W", m) end
function Log.e(m) Log.add("E", m) end
function Log.d(m) if Log.debug then Log.add("D", m) end end

--====================================================================--
-- 3. SETTINGS + SAVE / LOAD / RESET
--====================================================================--
local function DeepCopy(t)
    if type(t) ~= "table" then return t end
    local o = {}
    for k, v in pairs(t) do o[k] = DeepCopy(v) end
    return o
end

local Defaults = {
    -- Safety
    AuthorizedMode = false,
    -- Combat
    Weapon = "Melee", FarmOffset = 6, FarmSpeed = 7, FastAttack = true,
    AutoTarget = false, AutoBossTarget = false, KillAura = false, AutoAttack = false, AttackOnlyInRange = true,
    ChaseTarget = false, FaceTarget = true,
    AttackRange = 40, ScanRange = 300,
    TargetMode = "Nearest", TargetType = "Enemies", HPMin = 0, HPMax = 100,
    SafeRetreat = false, RetreatHealthPct = 30,
    -- Skills
    AutoSkill = false, SkillZ = true, SkillX = false, SkillC = false, SkillV = false, SkillF = false,
    SkillDelay = 3, SkillOnlyBoss = false,
    -- Level farm
    AutoFarmLevel = false, AutoQuest = true, LevelEnemyMode = "Quest (auto)",
    CustomEnemies = "", LevelHPMin = 0, LevelHPMax = 100,
    AutoMaterial = false, Material = "Fish Tail", CustomMobs = "",
    -- Boss farm
    AutoBoss = false, BossAny = false, SelectedBosses = {}, BossTargetMode = "Nearest", BossTracker = true,
    -- Raid
    RaidTracker = true, AutoRaid = false, RaidRadius = 250, RaidStuckTimeout = 25,
    -- Sea events
    SeaTracker = true, AutoSeaBeast = false, AutoSail = false,
    SeaOffset = 35, SeaDetectRange = 2000,
    SeaPatterns = "sea beast,seabeast,terrorshark,leviathan,piranha",
    -- Items
    ItemTracker = true, AutoChest = false, AutoFruit = false, AutoStoreFruit = true,
    AutoEquipWeapon = false, EquipMelee = "", EquipSword = "", EquipGun = "", EquipFruit = "",
    -- Visuals
    EnemyESP = false, BossESP = false, PlayerESP = false, FruitChestESP = false, ESPRange = 500,
    FruitNotify = true,
    -- Teleport / misc
    SelectedLocation = "", TweenSpeed = 150,
    AntiAFK = true, ReduceLag = false, AutoReload = true,
    -- Monitor / UI
    ShowHUD = false, UIScale = 100, Theme = "NH Red",
    -- Notifications
    Notifications = true, NotifyStatus = true, NotifyBoss = true, NotifySea = true,
    NotifyRaid = true, NotifyFruit = true, NotifyItems = true, ToastTime = 3,
    -- Settings
    AutoSave = true, DebugMode = false,
}

getgenv().HubSettings = DeepCopy(Defaults)
local HubSettings = getgenv().HubSettings
HubSettings._Retreating = false
HubSettings._Unloaded   = false

local function SaveConfig()
    if not Caps.save then return false end
    local ok, err = pcall(function()
        if makefolder and isfolder and not isfolder(FOLDER) then makefolder(FOLDER) end
        local out = {}
        for k in pairs(Defaults) do out[k] = HubSettings[k] end
        writefile(FILE, HttpService:JSONEncode(out))
    end)
    if not ok then Log.e("save failed: " .. tostring(err)) end
    return ok
end

local function LoadConfig()
    if not Caps.save or not isfile(FILE) then return false end
    local okRead, raw = pcall(readfile, FILE)
    if not okRead then return false end
    local okJson, data = pcall(function() return HttpService:JSONDecode(raw) end)
    if not okJson or type(data) ~= "table" then
        pcall(function() writefile(FOLDER .. "/config.bak", raw) end) -- keep corrupt copy
        Log.w("config unreadable - backed up to config.bak, using defaults")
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
    HubSettings.FarmSpeed  = math.clamp(HubSettings.FarmSpeed, 1, 10)
    HubSettings.FarmOffset = math.clamp(HubSettings.FarmOffset, 0, 30)
    HubSettings.TweenSpeed = math.clamp(HubSettings.TweenSpeed, 50, 400)
    HubSettings.UIScale    = math.clamp(HubSettings.UIScale, 50, 130)
    return true
end

local function ResetConfig()
    for k, v in pairs(Defaults) do HubSettings[k] = DeepCopy(v) end
    if delfile and Caps.save and isfile(FILE) then pcall(delfile, FILE) end
end

local MarkDirty
do
    local savePending = false
    MarkDirty = function() -- debounced auto-save
        if not HubSettings.AutoSave or savePending then return end
        savePending = true
        task.delay(1, function()
            savePending = false
            if not HubSettings._Unloaded then SaveConfig() end
        end)
    end
end

LoadConfig()
Log.debug = HubSettings.DebugMode

--====================================================================--
-- 4. NOTIFICATIONS (categories can be switched off in Settings)
--====================================================================--
local Hooks = { Toast = nil, Refresh = nil }
local NOTIFY_KEY = {
    status = "NotifyStatus", boss = "NotifyBoss", sea = "NotifySea",
    raid = "NotifyRaid", fruit = "NotifyFruit", item = "NotifyItems",
}
local function Notify(text, cat)
    Log.d("notify: " .. text)
    if not Hooks.Toast then return end
    if cat ~= "force" then
        if not HubSettings.Notifications then return end
        local key = NOTIFY_KEY[cat or "status"]
        if key and not HubSettings[key] then return end
    end
    Hooks.Toast(text)
end

--====================================================================--
-- 5. ADAPTER (the ONLY place with game-specific names)
-- Defaults describe a Blox Fruits style data model and are used to READ
-- game state. Owners of their own game: edit these names, and plug your own
-- functions into Adapter.Hooks (nothing here calls a RemoteEvent).
--====================================================================--
local Adapter = {
    EnemiesFolder   = "Enemies",
    SeaBeastFolder  = "SeaBeasts",
    BoatsFolder     = "Boats",
    NPCFolder       = "NPCs",
    ChestFolders    = { "ChestModels" },
    EnemySpawns     = { "_WorldOrigin", "EnemySpawns" },
    RaidLocations   = { "_WorldOrigin", "Locations" },
    QuestGui        = { "Main", "Quest" },      -- under PlayerGui
    RaidTimerGui    = { "Main", "Timer" },      -- under PlayerGui
    DataFolder      = "Data",
    QuestNPCNames   = {},                        -- names of quest-giver NPCs (optional)
    HakiKey         = Enum.KeyCode.J,
    SkillKeys       = { Z = Enum.KeyCode.Z, X = Enum.KeyCode.X, C = Enum.KeyCode.C, V = Enum.KeyCode.V, F = Enum.KeyCode.F },
    -- Optional functions you provide for a game you own. Example:
    --   Adapter.Hooks.StartQuest = function(questName, questNumber) ... end
    Hooks           = { StartQuest = nil },
}

local function Path(root, list)
    local cur = root
    for _, n in ipairs(list) do
        if not cur then return nil end
        cur = cur:FindFirstChild(n)
    end
    return cur
end

local Sea = 0 -- 0 = unknown map
do
    local byPlace = { [2753915549] = 1, [4442272183] = 2, [7449423635] = 3 }
    Sea = byPlace[game.PlaceId] or 0
end

--====================================================================--
-- 6. GAME DATA (edit freely)
--====================================================================--
-- { sea, min level, max level, quest name, quest number, enemy name }
local QuestTable = {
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

local BossBySea = {
    [1] = { "The Gorilla King", "Bobby", "Yeti", "Mob Leader", "Vice Admiral", "Saber Expert", "Warden",
            "Chief Warden", "Swan", "Magma Admiral", "Fishman Lord", "Wysper", "Thunder God", "Cyborg" },
    [2] = { "Diamond", "Jeremy", "Fajita", "Don Swan", "Smoke Admiral", "Awakened Ice Admiral",
            "Tide Keeper", "Darkbeard", "Cursed Captain", "Order" },
    [3] = { "Stone", "Island Empress", "Kilo Admiral", "Captain Elephant", "Beautiful Pirate",
            "Cake Queen", "Longma", "Dough King", "Deandre", "Diablo", "Urban" },
}
local BossList, BossSet = {}, {}
do
    local function add(list)
        for _, n in ipairs(list) do
            if not BossSet[n] then BossSet[n] = true; BossList[#BossList + 1] = n end
        end
    end
    if BossBySea[Sea] then add(BossBySea[Sea]) else add(BossBySea[1]); add(BossBySea[2]); add(BossBySea[3]) end
end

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

-- Exact names that must NEVER be attacked.
local NPC_BLOCK = {
    ["Quest Giver"] = true, ["Merchant"] = true, ["Sword Dealer"] = true, ["Blox Fruit Dealer"] = true,
    ["Fruit Dealer"] = true, ["Luxury Boat Dealer"] = true, ["Boat Dealer"] = true, ["Elite Hunter"] = true,
    ["Ability Teacher"] = true, ["Awakening Expert"] = true, ["Mysterious Man"] = true, ["Barista Cousin"] = true,
}

local Locations = {            -- TODO: your coordinates
    ["Spawn"]    = Vector3.new(0, 10, 0),
    ["Island 1"] = Vector3.new(500, 10, 0),
    ["Island 2"] = Vector3.new(-500, 10, 300),
}
local SAFE_ZONE_POSITION = Vector3.new(0, 500, 0) -- TODO: safe place to retreat to
local WeaponTips = { Melee = "Melee", Sword = "Sword", Fruit = "Blox Fruit", Gun = "Gun" }

--====================================================================--
-- 7. SHARED STATE
--====================================================================--
local Status = {
    Combat = "idle", Farm = "idle", Boss = "idle", Raid = "idle", Sea = "idle", Items = "idle",
    Tool = "none", Target = nil, Kills = 0, ChestsCollected = 0, FruitsCollected = 0,
}
local Connections = {}   -- global (feature-independent) connections
local Utils = {}
local ActiveTween = nil

--====================================================================--
-- 8. UTILITIES
--====================================================================--
function Utils.Char() return LocalPlayer.Character end
function Utils.Root() local c = Utils.Char(); return c and c:FindFirstChild("HumanoidRootPart") end
function Utils.Hum()  local c = Utils.Char(); return c and c:FindFirstChildOfClass("Humanoid") end

function Utils.Alive()
    local h = Utils.Hum()
    return h ~= nil and h.Health > 0 and Utils.Root() ~= nil
end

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

function Utils.StripLevel(name) return (name:gsub("%s*%[.-%]%s*$", "")) end

function Utils.HPPercent(model)
    local h = model and model:FindFirstChildOfClass("Humanoid")
    if h and h.MaxHealth > 0 then return h.Health / h.MaxHealth * 100 end
    return 100
end

function Utils.Dist(a, b) return (a - b).Magnitude end

function Utils.CancelTween()
    if ActiveTween then pcall(function() ActiveTween:Cancel() end); ActiveTween = nil end
end

function Utils.TweenTo(pos, speed)
    local root = Utils.Root()
    if not (root and Utils.Alive()) then return nil end
    Utils.CancelTween()
    local dist = (root.Position - pos).Magnitude
    local dur = math.max(dist / (speed or HubSettings.TweenSpeed), 0.05)
    ActiveTween = TweenService:Create(root, TweenInfo.new(dur, Enum.EasingStyle.Linear), { CFrame = CFrame.new(pos) })
    ActiveTween:Play()
    return ActiveTween
end

-- Tween and wait; safe against respawn / cancel (never hangs).
function Utils.TweenWait(pos, speed)
    local t = Utils.TweenTo(pos, speed)
    if not t then return false end
    local done = false
    local c = t.Completed:Connect(function() done = true end)
    local limit = os.clock() + t.TweenInfo.Time + 1.5
    while not done and os.clock() < limit and Utils.Alive() do task.wait(0.05) end
    c:Disconnect()
    return done
end

-- Far = tween (no rubberbanding). Near = direct set.
function Utils.Hover(targetRoot, offset)
    local root = Utils.Root()
    if not (root and targetRoot and targetRoot.Parent) then return end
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

local function PlayerData(name)
    local data = LocalPlayer:FindFirstChild(Adapter.DataFolder)
    local v = data and data:FindFirstChild(name)
    return v and v.Value or nil
end
local function PlayerLevel() return PlayerData("Level") or 1 end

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

local function ParseNames(csv)
    local set, any = {}, false
    for n in tostring(csv):gmatch("[^,]+") do
        n = n:match("^%s*(.-)%s*$")
        if n ~= "" then set[n] = true; any = true end
    end
    return set, any
end

--====================================================================--
-- 9. ARBITER (movement features take turns)
--====================================================================--
local Arb = { owner = nil, beat = 0 }
local PRIORITY = {
    AutoFruit = 1, AutoBoss = 2, AutoRaid = 2, AutoSeaBeast = 3, KillAura = 4,
    AutoFarmLevel = 4, AutoMaterial = 5, AutoChest = 6,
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
function Arb.Release(key) if Arb.owner == key then Arb.owner = nil end end

--====================================================================--
-- 10. SCHEDULER (one place that starts / stops every feature)
-- Loop task : { interval=, run=fn, needChar=bool, auth=bool, onStart=, onStop= }
-- Flag task : no interval -> onStart / onStop only (no thread at all)
-- run() may return "wait" to show the yellow "waiting" indicator.
--====================================================================--
local Sched = { tasks = {}, dry = false, quiet = false }

function Sched.define(key, def)
    def.key, def.state, def.runs, def.errors, def.fails = key, "off", 0, 0, 0
    def.conns = {}
    Sched.tasks[key] = def
end

-- Attach an event connection to a task; it is disconnected when the task stops.
function Sched.conn(key, connection)
    local t = Sched.tasks[key]
    if t then t.conns[#t.conns + 1] = connection else Connections[#Connections + 1] = connection end
    return connection
end

local function finish(t, token)
    if token.done then return end
    token.done, token.cancelled = true, true
    for _, c in ipairs(t.conns) do pcall(function() c:Disconnect() end) end
    t.conns = {}
    if t.onStop then
        local ok, err = pcall(t.onStop)
        if not ok then Log.e(t.key .. " onStop: " .. tostring(err)) end
    end
    Arb.Release(t.key)
    if t.token == token then t.token, t.thread, t.state = nil, nil, "off" end
end

function Sched.isRunning(key)
    local t = Sched.tasks[key]
    return t ~= nil and t.token ~= nil and not t.token.cancelled
end

function Sched.start(key, force)
    local t = Sched.tasks[key]
    if not t then return false end
    if t.token and not t.token.cancelled then return true end -- never run twice
    if t.auth and not force and not HubSettings.AuthorizedMode then
        HubSettings[key] = false
        if not Sched.quiet then
            Notify("Turn on Settings > Safety > Authorized environment first", "force")
            if Hooks.Refresh then Hooks.Refresh() end
        end
        return false
    end
    local token = { cancelled = false, done = false }
    t.token, t.state, t.startedAt, t.runs, t.errors, t.fails = token, "wait", os.clock(), 0, 0, 0
    if t.onStart then
        local ok, err = pcall(t.onStart)
        if not ok then Log.e(key .. " onStart: " .. tostring(err)) end
    end
    Log.d("start " .. key)
    if not t.interval then t.state = "ok"; return true end -- flag task
    t.thread = task.spawn(function()
        while not token.cancelled and not HubSettings._Unloaded and HubSettings[key] do
            if Sched.dry then
                task.wait(0.05)
            elseif t.needChar and not Utils.Alive() then
                t.state = "wait"
                task.wait(0.5)
            else
                local ok, res = xpcall(t.run, function(e) return debug.traceback(tostring(e), 2) end)
                if ok then
                    t.fails, t.runs = 0, t.runs + 1
                    t.state = (res == "wait") and "wait" or "ok"
                else
                    t.fails, t.errors = t.fails + 1, t.errors + 1
                    t.state = "err"
                    t.lastError = tostring(res):sub(1, 140)
                    Log.e(key .. ": " .. tostring(res):sub(1, 300))
                    if t.fails >= 12 then
                        HubSettings[key] = false
                        Notify(key .. " stopped after repeated errors (see Settings > Debug)", "force")
                        break
                    end
                    task.wait(math.min(t.fails, 5)) -- back off
                end
                if token.cancelled then break end
                local iv = type(t.interval) == "function" and t.interval() or t.interval
                task.wait(iv)
            end
        end
        finish(t, token)
        if Hooks.Refresh and not HubSettings[key] then pcall(Hooks.Refresh) end
    end)
    return true
end

function Sched.stop(key)
    local t = Sched.tasks[key]
    if not (t and t.token) then return end
    local token, thread = t.token, t.thread
    token.cancelled = true
    finish(t, token)
    if thread and thread ~= coroutine.running() then pcall(task.cancel, thread) end
    Log.d("stop " .. key)
end

function Sched.stopAll() for key in pairs(Sched.tasks) do Sched.stop(key) end end

-- Single entry point used by every toggle in the GUI.
function Sched.set(key, value)
    HubSettings[key] = value and true or false
    MarkDirty()
    if Sched.tasks[key] then
        if value then Sched.start(key) else Sched.stop(key) end
    end
end

function Sched.startEnabled()
    local blocked = false
    for key, t in pairs(Sched.tasks) do
        if HubSettings[key] then
            if t.auth and not HubSettings.AuthorizedMode then
                HubSettings[key], blocked = false, true
            else
                Sched.start(key)
            end
        end
    end
    if blocked then Notify("Automation is off until you enable Settings > Safety > Authorized environment", "force") end
end

-- Stops every movement / combat feature (Main > Stop All Farming)
local AUTO_KEYS = { "AutoFarmLevel", "AutoBoss", "AutoMaterial", "AutoRaid", "AutoSeaBeast", "KillAura",
                    "AutoAttack", "AutoTarget", "AutoBossTarget", "AutoSkill", "AutoChest", "AutoFruit",
                    "AutoSail", "AutoEquipWeapon" }
local function StopAllAutomation()
    for _, k in ipairs(AUTO_KEYS) do HubSettings[k] = false; Sched.stop(k) end
    HubSettings._Retreating = false
    Arb.owner = nil
    Utils.CancelTween()
    Status.Combat, Status.Farm, Status.Boss, Status.Raid, Status.Sea, Status.Items = "idle", "idle", "idle", "idle", "idle", "idle"
    Status.Target = nil
    MarkDirty()
end

--====================================================================--
-- 11. TARGETING / NPC PROTECTION
--====================================================================--
local Targeting = {}
do
local interactiveCache = setmetatable({}, { __mode = "k" })
local stick = {}

function Targeting.Enemies()
    return Workspace:FindFirstChild(Adapter.EnemiesFolder)
end

local function Matches(base, expected)
    if expected == nil then return true end
    if type(expected) == "string" then return base == expected end
    return expected[base] == true
end

-- Verified hostile enemy? Returns true, or false + reason.
function Targeting.IsHostileMob(model, expected)
    if typeof(model) ~= "Instance" or not model.Parent then return false, "target gone" end
    local folder = Targeting.Enemies()
    if not folder or model.Parent ~= folder then return false, "not in enemy folder" end
    if Players:GetPlayerFromCharacter(model) then return false, "is a player" end
    local base = Utils.StripLevel(model.Name)
    if NPC_BLOCK[base] or NPC_BLOCK[model.Name] then return false, "protected NPC" end
    local npcs = Workspace:FindFirstChild(Adapter.NPCFolder)
    if npcs and model:IsDescendantOf(npcs) then return false, "NPC area" end
    local hum = model:FindFirstChildOfClass("Humanoid")
    if not hum or not model:FindFirstChild("HumanoidRootPart") then return false, "no humanoid" end
    if hum.Health <= 0 then return false, "already dead" end
    if not Matches(base, expected) then return false, "wrong enemy (" .. base .. ")" end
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

function Targeting.IsSeaMonster(model, patterns)
    if typeof(model) ~= "Instance" or not model.Parent then return false, "target gone" end
    if Players:GetPlayerFromCharacter(model) then return false, "is a player" end
    if not model:IsA("Model") then return false, "not a model" end
    local lname, hit = model.Name:lower(), false
    for _, p in ipairs(patterns) do
        if lname:find(p, 1, true) then hit = true; break end
    end
    if not hit then return false, "not a sea monster" end
    local hum = model:FindFirstChildOfClass("Humanoid")
    if hum and hum.Health <= 0 then return false, "already dead" end
    return true
end

function Targeting.Sticky(slot, validator, finder)
    local cur = stick[slot]
    if cur and validator(cur) then return cur end
    stick[slot] = finder()
    return stick[slot]
end
function Targeting.Reset() stick = {} end
end -- Targeting

--====================================================================--
-- 12. CHARACTER MANAGER (respawn handling)
--====================================================================--
local function OnCharacter(char)
    Utils.CancelTween()
    Arb.owner = nil
    Targeting.Reset()
    HubSettings._Retreating = false
    Status.Target = nil
    local hum = char:WaitForChild("Humanoid", 10)
    char:WaitForChild("HumanoidRootPart", 10)
    if hum then
        hum.Died:Connect(function()
            Utils.CancelTween()
            Status.Combat, Status.Farm = "character died - waiting for respawn", "character died - waiting for respawn"
            Notify("Character died - features resume after respawn")
        end)
    end
    for key, t in pairs(Sched.tasks) do
        if t.token and t.auth then Notify("Respawned - resuming features"); break end
    end
    Log.i("character ready")
end
Connections[#Connections + 1] = LocalPlayer.CharacterAdded:Connect(function(c) task.spawn(OnCharacter, c) end)
if LocalPlayer.Character then task.spawn(OnCharacter, LocalPlayer.Character) end

--====================================================================--
-- 13. COMBAT
--====================================================================--
local Combat = {}
local EquipKey = { Melee = "EquipMelee", Sword = "EquipSword", Gun = "EquipGun", Fruit = "EquipFruit" }

function Combat.Interval()
    local base = 0.34 - HubSettings.FarmSpeed * 0.03
    if HubSettings.FastAttack then base = base * 0.5 end
    return math.max(base, 0.02)
end

local function IsBoss(model) return BossSet[Utils.StripLevel(model.Name)] == true end

-- Choose a target. p = { expected, kind = "Enemies"|"Bosses"|"Both", range, mode, hpMin, hpMax, origin }
function Combat.Select(p)
    local root, folder = Utils.Root(), Targeting.Enemies()
    if not (root and folder) then return nil end
    local origin = p.origin or root.Position
    local range = p.range or math.huge
    local kind = p.kind or "Enemies"
    local best, bestScore = nil, math.huge
    for _, e in ipairs(folder:GetChildren()) do
        local eRoot = e:FindFirstChild("HumanoidRootPart")
        if eRoot then
            local d = (origin - eRoot.Position).Magnitude
            if d <= range then
                local boss = IsBoss(e)
                if kind == "Both" or (kind == "Bosses" and boss) or (kind == "Enemies" and not boss) then
                    if Targeting.IsHostileMob(e, p.expected) then
                        local hp = Utils.HPPercent(e)
                        if hp >= (p.hpMin or 0) and hp <= (p.hpMax or 100) then
                            local score = d
                            if p.mode == "Lowest HP" then score = hp + d * 0.001
                            elseif p.mode == "Highest HP" then score = -hp + d * 0.001
                            elseif p.mode == "Boss first" then score = (boss and -1e6 or 0) + d end
                            if score < bestScore then best, bestScore = e, score end
                        end
                    end
                end
            end
        end
    end
    return best
end

-- Equipment Manager aware equip (specific tool name > tool type > any tool)
function Combat.Equip()
    local char, hum = Utils.Char(), Utils.Hum()
    if not (char and hum) then return nil end
    local category = HubSettings.Weapon
    local want = WeaponTips[category] or category
    local prefer = HubSettings[EquipKey[category] or "EquipMelee"] or ""
    local function wanted(t)
        if not t:IsA("Tool") then return false end
        if prefer ~= "" then return t.Name == prefer end
        return t.ToolTip == want
    end
    local held = char:FindFirstChildOfClass("Tool")
    if held and wanted(held) then Status.Tool = held.Name; return held end
    for _, t in ipairs(LocalPlayer.Backpack:GetChildren()) do
        if wanted(t) then hum:EquipTool(t); Status.Tool = t.Name; return t end
    end
    if held then Status.Tool = held.Name .. " (fallback)"; return held end
    local first = LocalPlayer.Backpack:FindFirstChildOfClass("Tool")
    if first then hum:EquipTool(first); Status.Tool = first.Name .. " (fallback)"; return first end
    Status.Tool = "NO TOOL FOUND"
    return nil
end

function Combat.Face(target)
    if not HubSettings.FaceTarget then return end
    local tRoot, cam = Utils.ModelRoot(target), Cam()
    if tRoot and cam then
        pcall(function() cam.CFrame = CFrame.lookAt(cam.CFrame.Position, tRoot.Position) end)
    end
end

-- Ordinary input only: tool activation + simulated click. If `validate` and a
-- target are given, the target is re-checked first and nothing is sent if invalid.
function Combat.Attack(target, validate)
    if target and validate then
        local ok, why = validate(target)
        if not ok then
            Utils.CancelTween()
            Status.Combat = "blocked: " .. tostring(why)
            return false
        end
    end
    local char = Utils.Char()
    local tool = char and char:FindFirstChildOfClass("Tool")
    if tool then pcall(function() tool:Activate() end) end
    pcall(function()
        local cam = Cam()
        local c = cam.ViewportSize / 2
        VirtualInputManager:SendMouseButtonEvent(c.X, c.Y, 0, true, game, 0)
        VirtualInputManager:SendMouseButtonEvent(c.X, c.Y, 0, false, game, 0)
    end)
    pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:ClickButton1(Vector2.new(851, 158))
    end)
    return true
end

-- Claim -> validate -> move -> RE-validate -> face + attack
function Combat.Engage(key, target, validator, offset)
    if not Arb.Claim(key) then return false, "waiting (higher priority task)" end
    local ok, why = validator(target)
    if not ok then Arb.Release(key); return false, "blocked: " .. tostring(why) end
    Combat.Equip()
    Utils.Hover(Utils.ModelRoot(target), offset)
    ok, why = validator(target)
    if not ok then return false, "blocked: " .. tostring(why) end
    Status.Target = target
    Combat.Face(target)
    Combat.Attack(target, validator)
    Arb.Claim(key)
    return true
end

local function TargetParams(range, kindOverride)
    return {
        kind = kindOverride or HubSettings.TargetType, range = range, mode = HubSettings.TargetMode,
        hpMin = HubSettings.HPMin, hpMax = HubSettings.HPMax,
    }
end
local function AnyHostile(m) return Targeting.IsHostileMob(m, nil) end
local function InRange(model, range)
    local r, mr = Utils.Root(), Utils.ModelRoot(model)
    return r ~= nil and mr ~= nil and (r.Position - mr.Position).Magnitude <= range
end
local function DescribeTarget(t)
    local r, mr = Utils.Root(), Utils.ModelRoot(t)
    local d = (r and mr) and math.floor((r.Position - mr.Position).Magnitude) or 0
    return string.format("%s (%d studs, %d%% HP)", Utils.StripLevel(t.Name), d, math.floor(Utils.HPPercent(t)))
end

-- Auto Enemy Targeting / Auto Boss Targeting: select + face, no movement.
local function DefineTargeter(key, kind, label)
    Sched.define(key, { interval = 0.25, needChar = true, run = function()
        local params = TargetParams(HubSettings.ScanRange, kind)
        local t = Targeting.Sticky(key, function(m)
            return AnyHostile(m) and InRange(m, params.range)
        end, function() return Combat.Select(params) end)
        if t then
            Status.Target = t
            Status.Combat = label .. ": " .. DescribeTarget(t)
            Combat.Face(t)
        else
            Status.Combat = label .. ": none in range"
            return "wait"
        end
    end, onStop = function() Status.Target = nil end })
end
DefineTargeter("AutoTarget", nil, "enemy target")
DefineTargeter("AutoBossTarget", "Bosses", "boss target")

-- Kill Aura: attacks the best target inside AttackRange (or chases within ScanRange)
Sched.define("KillAura", { interval = Combat.Interval, needChar = true, auth = true, run = function()
    if HubSettings._Retreating then Status.Combat = "retreating (low health)"; return "wait" end
    local chase = HubSettings.ChaseTarget
    local range = chase and HubSettings.ScanRange or HubSettings.AttackRange
    local params = TargetParams(range)
    local t = Targeting.Sticky("aura", function(m) return AnyHostile(m) and InRange(m, range) end,
        function() return Combat.Select(params) end)
    if not t then
        Arb.Release("KillAura")
        Status.Combat, Status.Target = "kill aura: no target in range", nil
        return "wait"
    end
    if chase then
        local ok, msg = Combat.Engage("KillAura", t, AnyHostile, HubSettings.FarmOffset)
        Status.Combat = ok and ("kill aura: chasing " .. DescribeTarget(t)) or msg
    else
        Status.Target = t
        Combat.Equip()
        Combat.Face(t)
        Combat.Attack(t, AnyHostile)
        Status.Combat = "kill aura: " .. DescribeTarget(t)
    end
end, onStop = function() Status.Target = nil end })

-- Auto Attack: attack input loop (optionally only while something is in range)
Sched.define("AutoAttack", { interval = Combat.Interval, needChar = true, auth = true, run = function()
    if HubSettings._Retreating then return "wait" end
    local t
    if HubSettings.AttackOnlyInRange then
        t = Combat.Select(TargetParams(HubSettings.AttackRange))
        if not t then Status.Combat = "auto attack: nothing in range"; return "wait" end
    end
    Combat.Equip()
    if t then Combat.Face(t) end
    Combat.Attack(t, t and AnyHostile or nil)
    Status.Combat = t and ("auto attack: " .. DescribeTarget(t)) or "auto attack: clicking"
end })

-- Safe retreat at low health (safety feature, no authorization needed)
Sched.define("SafeRetreat", { interval = 0.25, needChar = true, run = function()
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
end, onStop = function() HubSettings._Retreating = false end })

-- Auto Skill Selection: presses the ticked skill keys while a valid target is close
do
local Skills = { last = {} }
local SKILL_ORDER = { "Z", "X", "C", "V", "F" }
Sched.define("AutoSkill", { interval = 0.35, needChar = true, auth = true, run = function()
    local t = Status.Target
    if not (t and t.Parent and AnyHostile(t) and InRange(t, 80)) then
        t = Combat.Select({ kind = "Both", range = math.max(HubSettings.AttackRange, 40), mode = "Nearest" })
    end
    if not t then return "wait" end
    if HubSettings.SkillOnlyBoss and not IsBoss(t) then return "wait" end
    local now = os.clock()
    for _, name in ipairs(SKILL_ORDER) do
        if HubSettings["Skill" .. name] and now - (Skills.last[name] or 0) >= HubSettings.SkillDelay then
            Skills.last[name] = now
            local key = Adapter.SkillKeys[name]
            pcall(function()
                VirtualInputManager:SendKeyEvent(true, key, false, game)
                task.wait(0.06)
                VirtualInputManager:SendKeyEvent(false, key, false, game)
            end)
            Status.Combat = "skill " .. name .. " on " .. Utils.StripLevel(t.Name)
            return
        end
    end
end })

end -- skills

--====================================================================--
-- 14. QUEST DETECTION
--====================================================================--
local Quest = { cache = nil, at = 0, lastAccept = 0 }
do

local function NameVariants(plural)
    local set = { [plural] = true }
    set[(plural:gsub("s$", ""))] = true
    set[(plural:gsub("ies$", "y"))] = true
    set[(plural:gsub("men$", "man"))] = true
    return set
end

-- Reads "Defeat 8 Water Fighters (0/8)" from the quest panel.
function Quest.Detect()
    if os.clock() - Quest.at < 0.4 then return Quest.cache end
    Quest.at = os.clock()
    local info
    local pg = LocalPlayer:FindFirstChild("PlayerGui")
    local gui = pg and Path(pg, Adapter.QuestGui)
    if gui and gui.Visible ~= false then
        for _, d in ipairs(gui:GetDescendants()) do
            if d:IsA("TextLabel") and d.Visible then
                local text = (d.Text:gsub("<[^>]+>", ""))
                local need, name, cur = text:match("Defeat%s+(%d+)%s+(.-)%s*%((%d+)/%d+%)")
                if name then
                    info = { need = tonumber(need), cur = tonumber(cur), display = name, names = NameVariants(name) }
                    break
                end
            end
        end
    end
    Quest.cache = info
    return info
end

-- Optional: start a quest only through things you configured yourself
-- (Adapter.Hooks.StartQuest, or a quest NPC prompt). Throttled.
function Quest.TryAccept(q)
    if not q or os.clock() - Quest.lastAccept < 8 then return false, nil end
    Quest.lastAccept = os.clock()
    if Adapter.Hooks.StartQuest then
        local ok, err = pcall(Adapter.Hooks.StartQuest, q[4], q[5])
        if not ok then Log.e("StartQuest hook: " .. tostring(err)) end
        return ok, "quest hook"
    end
    if #Adapter.QuestNPCNames == 0 then return false, "no quest active - accept one in game" end
    local npcs = Workspace:FindFirstChild(Adapter.NPCFolder)
    local root = Utils.Root()
    if not (npcs and root) then return false, "quest NPC folder not found" end
    for _, npc in ipairs(npcs:GetChildren()) do
        for _, want in ipairs(Adapter.QuestNPCNames) do
            if npc.Name:lower():find(want:lower(), 1, true) then
                local part = Utils.ModelRoot(npc)
                if part then
                    Utils.TweenWait(part.Position + Vector3.new(0, 3, 4))
                    for _, d in ipairs(npc:GetDescendants()) do
                        if d:IsA("ProximityPrompt") and fireproximityprompt then fireproximityprompt(d); return true, "prompt" end
                        if d:IsA("ClickDetector") and fireclickdetector then fireclickdetector(d); return true, "click" end
                    end
                end
            end
        end
    end
    return false, "quest NPC not found"
end

end -- quest

--====================================================================--
-- 15. LEVEL FARM + MATERIAL FARM
--====================================================================--
do
local function GoToSpawn(name)
    local root = Utils.Root()
    local spawns = Path(Workspace, Adapter.EnemySpawns)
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

local function CountKill(prev, current)
    if prev and prev ~= current then
        local h = prev.Parent and prev:FindFirstChildOfClass("Humanoid")
        if not prev.Parent or (h and h.Health <= 0) then Status.Kills += 1 end
    end
end

local lastLevelTarget
Sched.define("AutoFarmLevel", { interval = Combat.Interval, needChar = true, auth = true, run = function()
    if HubSettings._Retreating then Status.Farm = "retreating (low health)"; return "wait" end
    local level = PlayerLevel()
    local q = QuestFor(level)
    local quest = Quest.Detect()
    local mode = HubSettings.LevelEnemyMode
    local expected, label
    if mode == "Nearest any" then
        expected, label = nil, "any enemy"
    elseif mode == "Custom names" then
        local set, any = ParseNames(HubSettings.CustomEnemies)
        if not any then Status.Farm = "type enemy names in Level Farm > Enemy Selection"; return "wait" end
        expected, label = set, "custom list"
    elseif mode == "Level table" then
        expected, label = q and q[6], q and q[6] or "?"
    else -- Quest (auto): follow the active quest, else fall back to the level table
        if quest then expected, label = quest.names, quest.display
        else expected, label = q and q[6], q and q[6] or "?" end
    end

    if HubSettings.AutoQuest and not quest and mode ~= "Nearest any" and mode ~= "Custom names" then
        local ok, msg = Quest.TryAccept(q)
        if not ok and msg then Status.Farm = "Lv " .. level .. " | " .. msg end
    end

    local validator = function(m) return Targeting.IsHostileMob(m, expected) end
    local enemy = Targeting.Sticky("level", validator, function()
        return Combat.Select({
            expected = expected, kind = expected and "Both" or "Enemies", mode = "Nearest",
            hpMin = HubSettings.LevelHPMin, hpMax = HubSettings.LevelHPMax,
        })
    end)
    CountKill(lastLevelTarget, enemy)
    lastLevelTarget = enemy
    if enemy then
        local ok, msg = Combat.Engage("AutoFarmLevel", enemy, validator, HubSettings.FarmOffset)
        Status.Farm = ok and string.format("Lv %d | hitting %s", level, Utils.StripLevel(enemy.Name)) or msg
        if not ok then return "wait" end
    else
        Arb.Release("AutoFarmLevel")
        Status.Target = nil
        local spawnName = (type(expected) == "string" and expected) or (quest and quest.display)
        if spawnName and GoToSpawn(spawnName) then
            Status.Farm = "travelling to " .. spawnName .. " spawn"
        else
            Status.Farm = string.format("Lv %d | looking for %s", level, label)
        end
        return "wait"
    end
end, onStop = function() lastLevelTarget = nil; Status.Target = nil end })

Sched.define("AutoMaterial", { interval = Combat.Interval, needChar = true, auth = true, run = function()
    if HubSettings._Retreating then return "wait" end
    local set = {}
    if HubSettings.Material == "Custom" then
        set = ParseNames(HubSettings.CustomMobs)
    else
        for _, n in ipairs(MaterialMobs[HubSettings.Material] or {}) do set[n] = true end
    end
    if next(set) == nil then Status.Farm = "material: no enemies set"; return "wait" end
    local validator = function(m) return Targeting.IsHostileMob(m, set) end
    local enemy = Targeting.Sticky("material", validator, function()
        return Combat.Select({ expected = set, kind = "Both", mode = "Nearest" })
    end)
    if enemy then
        local ok, msg = Combat.Engage("AutoMaterial", enemy, validator, HubSettings.FarmOffset)
        Status.Farm = ok and ("material | hitting " .. Utils.StripLevel(enemy.Name)) or msg
    else
        Arb.Release("AutoMaterial")
        Status.Farm = "material | no matching enemy nearby"
        return "wait"
    end
end })

end -- level farm

--====================================================================--
-- 16. BOSS FARM (tracker + auto boss)
--====================================================================--
local BossState = {}
local Session = { startBeli = nil, startFrag = nil, fightStart = nil, lastBoss = nil }
do

local firstBossScan = true
Sched.define("BossTracker", { interval = 1.5, run = function()
    local seen = {}
    local folder = Targeting.Enemies()
    if folder then
        for _, m in ipairs(folder:GetChildren()) do
            local base = Utils.StripLevel(m.Name)
            if BossSet[base] then
                local hum = m:FindFirstChildOfClass("Humanoid")
                if hum and hum.Health > 0 then seen[base] = m end
            end
        end
    end
    for _, name in ipairs(BossList) do
        local st = BossState[name]
        if not st then st = { alive = false }; BossState[name] = st end
        local m = seen[name]
        if m then
            if not st.alive and not firstBossScan and (HubSettings.SelectedBosses[name] or HubSettings.BossAny) then
                Notify("Boss spawned: " .. name, "boss")
            end
            st.alive, st.model = true, m
        elseif st.alive then
            st.alive, st.model, st.deadAt = false, nil, os.clock()
            if Session.lastBoss == name then
                local msg = "Defeated: " .. name
                local beli, frag = PlayerData("Beli"), PlayerData("Fragments")
                local fs = Session.fightStart
                if fs and beli and fs.beli and beli > fs.beli then msg = msg .. "  +" .. (beli - fs.beli) .. " Beli" end
                if fs and frag and fs.frag and frag > fs.frag then msg = msg .. "  +" .. (frag - fs.frag) .. " Fragments" end
                Notify(msg, "boss")
                Session.lastBoss, Session.fightStart = nil, nil
            end
        end
    end
    firstBossScan = false
end, onStop = function() firstBossScan = true end })

local function NoteBossFight(name)
    if Session.lastBoss ~= name then
        Session.lastBoss = name
        Session.fightStart = { beli = PlayerData("Beli"), frag = PlayerData("Fragments") }
    end
end

local function PickBoss()
    local root = Utils.Root()
    if not root then return nil end
    local best, bestName, bestScore = nil, nil, math.huge
    for _, name in ipairs(BossList) do
        local st = BossState[name]
        if st and st.alive and st.model and (HubSettings.BossAny or HubSettings.SelectedBosses[name]) then
            local r = st.model:FindFirstChild("HumanoidRootPart")
            if r then
                local d = (root.Position - r.Position).Magnitude
                local score = (HubSettings.BossTargetMode == "Lowest HP") and (Utils.HPPercent(st.model) + d * 0.001) or d
                if score < bestScore then best, bestName, bestScore = st.model, name, score end
            end
        end
    end
    return best, bestName
end

Sched.define("AutoBoss", { interval = Combat.Interval, needChar = true, auth = true, run = function()
    if HubSettings._Retreating then Status.Boss = "retreating (low health)"; return "wait" end
    local boss, name = PickBoss()
    if not boss then
        Arb.Release("AutoBoss")
        Status.Boss = Sched.isRunning("BossTracker") and "waiting for a selected boss to spawn" or "boss tracker is off (Boss Farm > Auto Boss)"
        return "wait"
    end
    NoteBossFight(name)
    local validator = function(m) return Targeting.IsHostileMob(m, name) end
    local ok, msg = Combat.Engage("AutoBoss", boss, validator, HubSettings.FarmOffset + 4)
    Status.Boss = ok and ("fighting " .. name .. " (" .. math.floor(Utils.HPPercent(boss)) .. "%)") or msg
    if not ok then return "wait" end
end })

end -- boss

--====================================================================--
-- 17. RAID
--====================================================================--
local Raid = { active = false, stage = 0, maxStage = 0, total = 5, islands = {}, startedAt = 0, lastEngaged = 0 }
do

local function ScanRaid()
    local pg = LocalPlayer:FindFirstChild("PlayerGui")
    local timer = pg and Path(pg, Adapter.RaidTimerGui)
    local timerVisible = timer ~= nil and timer.Visible == true
    local locs = Path(Workspace, Adapter.RaidLocations)
    local islands, maxN = {}, 0
    if locs then
        for _, c in ipairs(locs:GetChildren()) do
            local n = tonumber(c.Name:match("^Island%s*(%d+)$"))
            if n then islands[n] = c; if n > maxN then maxN = n end end
        end
    end
    Raid.islands = islands
    local active = timerVisible or maxN > 0
    local stage = maxN > 0 and maxN or (timerVisible and 1 or 0)
    return active, stage
end

Sched.define("RaidTracker", { interval = 2, run = function()
    local active, stage = ScanRaid()
    if active and not Raid.active then
        Raid.startedAt, Raid.maxStage = os.clock(), 0
        Notify("Raid started", "raid")
    end
    if active and stage > Raid.maxStage then
        Raid.maxStage = stage
        Notify("Raid stage " .. stage .. " / " .. Raid.total, "raid")
    end
    if Raid.active and not active then
        if Raid.maxStage >= Raid.total then Notify("Raid completed!", "raid")
        else Notify("Raid ended at stage " .. Raid.maxStage, "raid") end
    end
    Raid.active, Raid.stage = active, stage
    if not active then Status.Raid = "no raid running" end
end })

local function IslandCenter(island)
    local ok, cf = pcall(function() return island:GetPivot() end)
    return ok and cf.Position or nil
end

Sched.define("AutoRaid", { interval = Combat.Interval, needChar = true, auth = true, run = function()
    if HubSettings._Retreating then Status.Raid = "retreating (low health)"; return "wait" end
    if not Raid.active then
        Arb.Release("AutoRaid")
        Status.Raid = "waiting for a raid to start (start it in game)"
        return "wait"
    end
    local island = Raid.islands[Raid.stage]
    local center = island and IslandCenter(island)
    local enemy = Combat.Select({ kind = "Both", range = center and HubSettings.RaidRadius or math.huge,
        origin = center, mode = "Nearest" })
    if enemy then
        Raid.lastEngaged = os.clock()
        local ok, msg = Combat.Engage("AutoRaid", enemy, AnyHostile, HubSettings.FarmOffset)
        Status.Raid = ok and string.format("stage %d | fighting %s", Raid.stage, Utils.StripLevel(enemy.Name)) or msg
        return
    end
    Arb.Release("AutoRaid")
    if center and os.clock() - Raid.lastEngaged > HubSettings.RaidStuckTimeout then
        -- error recovery: nothing to fight for a while -> go to the island centre
        Raid.lastEngaged = os.clock()
        Log.w("raid: no enemies, moving to island " .. Raid.stage)
        Status.Raid = "recovering: moving to island " .. Raid.stage
        Utils.TweenWait(center + Vector3.new(0, HubSettings.FarmOffset + 15, 0))
    else
        Status.Raid = string.format("stage %d | waiting for enemies", Raid.stage)
    end
    return "wait"
end })

end -- raid

--====================================================================--
-- 18. SEA EVENTS
--====================================================================--
local SeaState = { beasts = {}, spawned = 0, defeated = 0, patterns = {}, patSrc = nil }
local NearestSeaBeast
do

local function SeaPatterns()
    if SeaState.patSrc ~= HubSettings.SeaPatterns then
        SeaState.patSrc, SeaState.patterns = HubSettings.SeaPatterns, {}
        for p in HubSettings.SeaPatterns:lower():gmatch("[^,]+") do
            p = p:match("^%s*(.-)%s*$")
            if p ~= "" then SeaState.patterns[#SeaState.patterns + 1] = p end
        end
    end
    return SeaState.patterns
end

local function FindSeaMonsters()
    local found, root = {}, Utils.Root()
    local pats = SeaPatterns()
    local containers = { Workspace:FindFirstChild(Adapter.SeaBeastFolder), Targeting.Enemies(), Workspace }
    for _, folder in ipairs(containers) do
        if folder then
            for _, m in ipairs(folder:GetChildren()) do
                if not found[m] and Targeting.IsSeaMonster(m, pats) then
                    local part = Utils.ModelRoot(m)
                    if part and (not root or (root.Position - part.Position).Magnitude <= HubSettings.SeaDetectRange) then
                        found[m] = true
                    end
                end
            end
        end
    end
    return found
end

local function BoatInfo()
    local boats = Workspace:FindFirstChild(Adapter.BoatsFolder)
    local hum, root = Utils.Hum(), Utils.Root()
    if not (boats and root) then return nil end
    local best, bestD = nil, math.huge
    for _, boat in ipairs(boats:GetChildren()) do
        local seat = boat:FindFirstChildWhichIsA("VehicleSeat", true)
        local part = seat or Utils.ModelRoot(boat)
        if part then
            local mine = seat and hum and seat.Occupant == hum
            local d = (root.Position - part.Position).Magnitude
            if mine then return { name = boat.Name, seated = true, dist = 0, model = boat } end
            if d < bestD then best, bestD = boat, d end
        end
    end
    if best then return { name = best.Name, seated = false, dist = math.floor(bestD), model = best } end
    return nil
end

Sched.define("SeaTracker", { interval = 1.5, run = function()
    local now = FindSeaMonsters()
    for m in pairs(now) do
        if not SeaState.beasts[m] then
            SeaState.beasts[m] = { name = m.Name, since = os.clock() }
            SeaState.spawned += 1
            Notify("Sea event: " .. m.Name .. " detected", "sea")
        end
    end
    for m, info in pairs(SeaState.beasts) do
        local hum = m.Parent and m:FindFirstChildOfClass("Humanoid")
        if not now[m] and (not m.Parent or (hum and hum.Health <= 0)) then
            SeaState.beasts[m] = nil
            SeaState.defeated += 1
            Notify("Sea event: " .. info.name .. " defeated", "sea")
        elseif not now[m] then
            SeaState.beasts[m] = nil -- out of detection range, forget it
        end
    end
    local boat = BoatInfo()
    SeaState.boat = boat
end, onStop = function() SeaState.beasts = {} end })

function NearestSeaBeast()
    local root, best, bestD = Utils.Root(), nil, math.huge
    if not root then return nil end
    for m in pairs(SeaState.beasts) do
        local part = m.Parent and Utils.ModelRoot(m)
        if part then
            local d = (root.Position - part.Position).Magnitude
            if d < bestD then best, bestD = m, d end
        end
    end
    return best
end

Sched.define("AutoSeaBeast", { interval = Combat.Interval, needChar = true, auth = true, run = function()
    if HubSettings._Retreating then return "wait" end
    local validator = function(m) return Targeting.IsSeaMonster(m, SeaPatterns()) end
    local m = Targeting.Sticky("sea", validator, NearestSeaBeast)
    if not m then
        Arb.Release("AutoSeaBeast")
        Status.Sea = Sched.isRunning("SeaTracker") and "no sea beast detected" or "sea tracker is off (Sea Events)"
        return "wait"
    end
    local ok, msg = Combat.Engage("AutoSeaBeast", m, validator, HubSettings.SeaOffset)
    Status.Sea = ok and ("fighting " .. m.Name) or msg
    if not ok then return "wait" end
end })

Sched.define("AutoSail", { interval = 0.5, needChar = true, auth = true, run = function()
    local hum, root = Utils.Hum(), Utils.Root()
    local seat = hum and hum.SeatPart
    if seat and seat:IsA("VehicleSeat") then
        seat.Throttle, seat.Steer = 1, 0
        Status.Sea = "sailing"
        return
    end
    local boats = Workspace:FindFirstChild(Adapter.BoatsFolder)
    if not (boats and root and hum) then return "wait" end
    local best, bestD = nil, 200
    for _, d in ipairs(boats:GetDescendants()) do
        if d:IsA("VehicleSeat") and not d.Occupant then
            local dist = (root.Position - d.Position).Magnitude
            if dist < bestD then best, bestD = d, dist end
        end
    end
    if best then best:Sit(hum); Status.Sea = "boarding boat" else return "wait" end
end })

end -- sea

--====================================================================--
-- 19. ITEMS: inventory tracker, chest, fruit, equipment
--====================================================================--
local Items = { counts = {}, names = {}, present = nil, fruitSeen = setmetatable({}, { __mode = "k" }) }
do

local function Category(tool)
    local tip = tool.ToolTip
    if tip == "Melee" or tip == "Sword" or tip == "Gun" or tip == "Blox Fruit" then return tip end
    return "Other"
end

local function IsShown(gui)
    local cur = gui
    while cur and cur ~= game do
        if cur:IsA("GuiObject") and not cur.Visible then return false end
        if cur:IsA("ScreenGui") and not cur.Enabled then return false end
        cur = cur.Parent
    end
    return true
end

-- Clicks the game's own "Store" button after a fruit pickup (ordinary UI click).
function Items.StoreFruit()
    local deadline = os.clock() + 4
    while os.clock() < deadline and not HubSettings._Unloaded do
        local pg = LocalPlayer:FindFirstChild("PlayerGui")
        if pg then
            for _, d in ipairs(pg:GetDescendants()) do
                if d:IsA("TextButton") and d.Text:lower():match("^%s*store%s*$") and IsShown(d) and d.AbsoluteSize.X > 0 then
                    local pos = d.AbsolutePosition + d.AbsoluteSize / 2
                    local sg = d:FindFirstAncestorWhichIsA("ScreenGui")
                    if sg and not sg.IgnoreGuiInset then pos += GuiService:GetGuiInset() end
                    pcall(function()
                        VirtualInputManager:SendMouseButtonEvent(pos.X, pos.Y, 0, true, game, 0)
                        task.wait(0.05)
                        VirtualInputManager:SendMouseButtonEvent(pos.X, pos.Y, 0, false, game, 0)
                    end)
                    Log.i("clicked Store")
                    return true
                end
            end
        end
        task.wait(0.25)
    end
    return false
end

-- Scans every 1.5s (no event connections to leak across respawns).
-- Notifies only when an item NAME newly appears - equipping/unequipping is ignored.
Sched.define("ItemTracker", { interval = 1.5, run = function()
    local counts, present = { Melee = 0, Sword = 0, Gun = 0, ["Blox Fruit"] = 0, Other = 0 }, {}
    local names = { Melee = {}, Sword = {}, Gun = {}, ["Blox Fruit"] = {}, Other = {} }
    local function scan(container)
        if not container then return end
        for _, t in ipairs(container:GetChildren()) do
            if t:IsA("Tool") then
                local cat = Category(t)
                counts[cat] += 1
                present[t.Name] = cat
                table.insert(names[cat], t.Name)
            end
        end
    end
    scan(LocalPlayer:FindFirstChild("Backpack"))
    scan(Utils.Char())
    Items.counts, Items.names = counts, names
    if Items.present then
        for name, cat in pairs(present) do
            if not Items.present[name] then
                Notify((cat == "Blox Fruit" and "Fruit received: " or "Item received: ") .. name, cat == "Blox Fruit" and "fruit" or "item")
                if cat == "Blox Fruit" then
                    Status.FruitsCollected += 1
                    if HubSettings.AutoStoreFruit then task.spawn(Items.StoreFruit) end
                end
            end
        end
    end
    Items.present = present

    -- fruits lying in the world
    if HubSettings.FruitNotify then
        local root = Utils.Root()
        for _, obj in ipairs(Workspace:GetChildren()) do
            if (obj:IsA("Tool") or obj:IsA("Model")) and obj.Name:lower():find("fruit", 1, true) and not Items.fruitSeen[obj] then
                Items.fruitSeen[obj] = true
                local part = obj:FindFirstChild("Handle") or Utils.ModelRoot(obj)
                local d = (root and part) and math.floor((root.Position - part.Position).Magnitude) or 0
                Notify("Fruit spawned: " .. obj.Name .. " (" .. d .. " studs)", "fruit")
            end
        end
    end
end, onStop = function() Items.present = nil end })

Sched.define("AutoEquipWeapon", { interval = 1.5, needChar = true, run = function() Combat.Equip() end })

Sched.define("AutoChest", { interval = 0.5, needChar = true, auth = true, run = function()
    local root = Utils.Root()
    if not root or HubSettings._Retreating then return "wait" end
    local best, bestD, bestObj = nil, math.huge, nil
    local sources = { Workspace }
    for _, name in ipairs(Adapter.ChestFolders) do
        local f = Workspace:FindFirstChild(name)
        if f then sources[#sources + 1] = f end
    end
    for _, src in ipairs(sources) do
        for _, obj in ipairs(src:GetChildren()) do
            if obj.Name:lower():find("chest", 1, true) and (obj:IsA("Model") or obj:IsA("BasePart")) then
                local part = Utils.ModelRoot(obj)
                if part then
                    local d = (root.Position - part.Position).Magnitude
                    if d < bestD then best, bestD, bestObj = part, d, obj end
                end
            end
        end
    end
    if best and Arb.Claim("AutoChest") then
        Status.Items = "collecting chest (" .. math.floor(bestD) .. " studs)"
        Utils.TweenWait(best.Position + Vector3.new(0, 3, 0))
        if not bestObj.Parent then Status.ChestsCollected += 1 end
        Arb.Claim("AutoChest")
    else
        Arb.Release("AutoChest")
        Status.Items = "no chest found"
        return "wait"
    end
end })

Sched.define("AutoFruit", { interval = 1, needChar = true, auth = true, run = function()
    local root = Utils.Root()
    if not root then return "wait" end
    local best, bestD, bestObj = nil, math.huge, nil
    for _, obj in ipairs(Workspace:GetChildren()) do
        if (obj:IsA("Tool") or obj:IsA("Model")) and obj.Name:lower():find("fruit", 1, true) then
            local part = obj:FindFirstChild("Handle") or Utils.ModelRoot(obj)
            if part then
                local d = (root.Position - part.Position).Magnitude
                if d < bestD then best, bestD, bestObj = part, d, obj end
            end
        end
    end
    if best and Arb.Claim("AutoFruit") then
        Status.Items = "collecting " .. bestObj.Name
        Utils.TweenWait(best.Position + Vector3.new(0, 2, 0))
        Arb.Claim("AutoFruit")
    else
        Arb.Release("AutoFruit")
        Status.Items = "no fruit found"
        return "wait"
    end
end })

end -- items

--====================================================================--
-- 20. ESP (pooled, capped, fully removed when switched off)
--====================================================================--
do
local ESP = { objs = {} }

function ESP.Clear(kind)
    for inst, o in pairs(ESP.objs) do
        if o.kind == kind then
            pcall(function() o.hl:Destroy() end)
            pcall(function() o.bb:Destroy() end)
            ESP.objs[inst] = nil
        end
    end
end

function ESP.Ensure(kind, inst, adornee, headPart, color, text)
    local o = ESP.objs[inst]
    if not o then
        local hl = Instance.new("Highlight")
        hl.Name = "NH_ESP"; hl.FillTransparency = 0.65; hl.FillColor = color; hl.OutlineColor = color
        hl.Adornee = adornee; hl.Parent = adornee
        local bb = Instance.new("BillboardGui")
        bb.Name = "NH_ESP_Tag"; bb.Size = UDim2.fromOffset(190, 30); bb.StudsOffset = Vector3.new(0, 3, 0)
        bb.AlwaysOnTop = true; bb.Adornee = headPart; bb.Parent = headPart
        local label = Instance.new("TextLabel")
        label.Size = UDim2.fromScale(1, 1); label.BackgroundTransparency = 1
        label.TextColor3 = Color3.new(1, 1, 1); label.TextStrokeTransparency = 0.4
        label.Font = Enum.Font.GothamBold; label.TextSize = 12; label.Parent = bb
        o = { kind = kind, hl = hl, bb = bb, label = label }
        ESP.objs[inst] = o
    end
    o.label.Text = text
end

function ESP.Sweep(kind, keep)
    for inst, o in pairs(ESP.objs) do
        if o.kind == kind and (not keep[inst] or not inst.Parent) then
            pcall(function() o.hl:Destroy() end)
            pcall(function() o.bb:Destroy() end)
            ESP.objs[inst] = nil
        end
    end
end

local function EnemyESPTask(key, kind, color, wantBoss)
    Sched.define(key, { interval = 0.7, run = function()
        local root, folder = Utils.Root(), Targeting.Enemies()
        if not (root and folder) then return "wait" end
        local list = {}
        for _, e in ipairs(folder:GetChildren()) do
            local r = e:FindFirstChild("HumanoidRootPart")
            if r and IsBoss(e) == wantBoss and Targeting.IsHostileMob(e, nil) then
                local d = (root.Position - r.Position).Magnitude
                if d <= HubSettings.ESPRange then list[#list + 1] = { e = e, d = d } end
            end
        end
        table.sort(list, function(a, b) return a.d < b.d end)
        local keep = {}
        for i = 1, math.min(#list, 25) do -- Roblox renders max ~31 highlights
            local e = list[i].e
            keep[e] = true
            ESP.Ensure(kind, e, e, e:FindFirstChild("HumanoidRootPart"), color,
                string.format("%s  %d%%  %dm", Utils.StripLevel(e.Name), math.floor(Utils.HPPercent(e)), math.floor(list[i].d)))
        end
        ESP.Sweep(kind, keep)
    end, onStop = function() ESP.Clear(kind) end })
end
EnemyESPTask("EnemyESP", "enemy", Color3.fromRGB(255, 70, 70), false)
EnemyESPTask("BossESP", "boss", Color3.fromRGB(255, 200, 40), true)

Sched.define("PlayerESP", { interval = 0.7, run = function()
    local keep = {}
    for _, plr in ipairs(Players:GetPlayers()) do
        local c = plr.Character
        local head = c and c:FindFirstChild("Head")
        local hum = c and c:FindFirstChildOfClass("Humanoid")
        if plr ~= LocalPlayer and head and hum then
            keep[c] = true
            ESP.Ensure("player", c, c, head, Color3.fromRGB(80, 170, 255),
                string.format("%s [%d/%d]", plr.Name, math.floor(hum.Health), math.floor(hum.MaxHealth)))
        end
    end
    ESP.Sweep("player", keep)
end, onStop = function() ESP.Clear("player") end })

Sched.define("FruitChestESP", { interval = 1, run = function()
    local keep = {}
    for _, obj in ipairs(Workspace:GetChildren()) do
        local n = obj.Name:lower()
        if (n:find("fruit", 1, true) or n:find("chest", 1, true)) and (obj:IsA("Model") or obj:IsA("Tool")) then
            local part = obj:FindFirstChild("Handle") or Utils.ModelRoot(obj)
            if part then
                keep[obj] = true
                ESP.Ensure("item", obj, obj, part, Color3.fromRGB(255, 220, 0), obj.Name)
            end
        end
    end
    ESP.Sweep("item", keep)
end, onStop = function() ESP.Clear("item") end })

end -- esp

--====================================================================--
-- 21. MISC: anti-AFK, lag reducer, debug, teleport, server hop saving
--====================================================================--
Sched.define("AntiAFK", {
    onStart = function()
        Sched.conn("AntiAFK", LocalPlayer.Idled:Connect(function()
            pcall(function()
                VirtualUser:CaptureController()
                VirtualUser:ClickButton2(Vector2.new())
            end)
        end))
    end,
})

do
local lagBackup
Sched.define("ReduceLag", {
    onStart = function()
        pcall(function()
            lagBackup = { quality = settings().Rendering.QualityLevel, shadows = Lighting.GlobalShadows }
            settings().Rendering.QualityLevel = Enum.QualityLevel.Level01
            Lighting.GlobalShadows = false
        end)
    end,
    onStop = function()
        pcall(function()
            if lagBackup then
                settings().Rendering.QualityLevel = lagBackup.quality
                Lighting.GlobalShadows = lagBackup.shadows
                lagBackup = nil
            end
        end)
    end,
})

end -- lag

Sched.define("DebugMode", {
    onStart = function() Log.debug = true; Log.i("debug mode on") end,
    onStop = function() Log.debug = false end,
})

Connections[#Connections + 1] = LocalPlayer.OnTeleport:Connect(function()
    SaveConfig()
    if HubSettings.AutoReload and queue_on_teleport then
        pcall(queue_on_teleport, 'loadstring(game:HttpGet("' .. LOADER_URL .. '"))()')
    end
end)
Connections[#Connections + 1] = Players.PlayerRemoving:Connect(function(plr)
    if plr == LocalPlayer then SaveConfig() end
end)

local function TeleportToSelected()
    local pos = Locations[HubSettings.SelectedLocation]
    if not pos then return false, "Select a location first" end
    if not Utils.Alive() then return false, "Character not ready" end
    Utils.TweenTo(pos, HubSettings.TweenSpeed)
    return true
end

-- Always-on, low-cost background trackers start when enabled in Settings
-- (they are normal scheduler tasks, so they obey the same stop rules).
Session.startBeli, Session.startFrag = PlayerData("Beli"), PlayerData("Fragments")


--====================================================================--
-- 22. GUI
--====================================================================--
do
-- ====== LOGO (optional) ======
-- A) Roblox image:  LOGO_ASSET_ID = "rbxassetid://123456"
-- B) Direct link (GitHub raw is best, Discord links expire):  LOGO_URL = "https://..."
-- A downloaded logo is cached in NAHIDULHUB/logo.png and reused.
local LOGO_ASSET_ID = ""
local LOGO_URL = "https://cdn.discordapp.com/attachments/1564094898926260224/1580116320035536957/image_195992dd-1.jpg?ex=6b1a4d7f&is=6b18fbff&hm=001264f901a6dfee791667788d1495cbb131b317589863245c0834d11fa75c1b&"

local function ResolveLogo()
    if LOGO_ASSET_ID ~= "" then return LOGO_ASSET_ID end
    if not (Caps.save and Caps.asset) then return nil end
    local cache = FOLDER .. "/logo.png"
    if isfile(cache) then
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

-- ====== THEMES (red + black identity) ======
local Themes = {
    ["NH Red"]     = { Accent = Color3.fromRGB(230, 30, 55),  Bg = Color3.fromRGB(11, 11, 14), Panel = Color3.fromRGB(19, 19, 24), Item = Color3.fromRGB(30, 30, 38), Text = Color3.fromRGB(240, 240, 245), Sub = Color3.fromRGB(150, 150, 160) },
    ["Crimson"]    = { Accent = Color3.fromRGB(190, 20, 40),  Bg = Color3.fromRGB(8, 8, 8),    Panel = Color3.fromRGB(16, 14, 14), Item = Color3.fromRGB(28, 24, 24), Text = Color3.fromRGB(240, 236, 236), Sub = Color3.fromRGB(160, 148, 148) },
    ["Ocean Blue"] = { Accent = Color3.fromRGB(40, 140, 255), Bg = Color3.fromRGB(10, 13, 19),  Panel = Color3.fromRGB(17, 23, 33), Item = Color3.fromRGB(27, 36, 50), Text = Color3.fromRGB(235, 242, 250), Sub = Color3.fromRGB(140, 155, 175) },
    ["Violet"]     = { Accent = Color3.fromRGB(150, 80, 255), Bg = Color3.fromRGB(13, 11, 19),  Panel = Color3.fromRGB(22, 19, 33), Item = Color3.fromRGB(33, 29, 47), Text = Color3.fromRGB(240, 236, 250), Sub = Color3.fromRGB(155, 148, 175) },
    ["Emerald"]    = { Accent = Color3.fromRGB(30, 200, 120), Bg = Color3.fromRGB(10, 15, 13),  Panel = Color3.fromRGB(17, 26, 22), Item = Color3.fromRGB(27, 39, 34), Text = Color3.fromRGB(235, 250, 242), Sub = Color3.fromRGB(140, 170, 155) },
}
local Theme = Themes[HubSettings.Theme] or Themes["NH Red"]
local GREEN, YELLOW, RED, GREY = Color3.fromRGB(60, 205, 110), Color3.fromRGB(240, 190, 50), Color3.fromRGB(235, 70, 70), Color3.fromRGB(95, 95, 105)

local Refreshers, TabRefresh, Updaters = {}, {}, {}
local function Reg(fn) fn(); Refreshers[#Refreshers + 1] = fn end
local function RegTab(fn) fn(); TabRefresh[#TabRefresh + 1] = fn end
local function RefreshAll()
    for _, fn in ipairs(Refreshers) do pcall(fn) end
    for _, fn in ipairs(TabRefresh) do pcall(fn) end
    for _, fn in ipairs(Updaters) do pcall(fn) end
end
Hooks.Refresh = RefreshAll

local function New(class, props, parent)
    local i = Instance.new(class)
    for k, v in pairs(props) do i[k] = v end
    i.Parent = parent
    return i
end
local function Corner(parent, r) return New("UICorner", { CornerRadius = UDim.new(0, r or 6) }, parent) end
local function Tween(inst, props, t)
    local tw = TweenService:Create(inst, TweenInfo.new(t or 0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), props)
    tw:Play()
    return tw
end

-- ====== ROOT GUI ======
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

-- ====== RESPONSIVE LAYOUT CONSTANTS ======
local COMPACT  = Cam().ViewportSize.Y < 460   -- small phone in landscape
local WIN_W, WIN_H = 570, 350
local HEADER_H = COMPACT and 32 or 38
local SIDE_W   = COMPACT and 112 or 134
local ROW_H    = COMPACT and 32 or 36
local TXT      = COMPACT and 12 or 13

-- ====== WINDOW ======
local Main = New("Frame", {
    Size = UDim2.fromOffset(WIN_W, WIN_H), AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromScale(0.5, 0.5), BorderSizePixel = 0,
}, Gui)
Corner(Main, 12)
Reg(function() Main.BackgroundColor3 = Theme.Bg end)
do
    local mainStroke = New("UIStroke", { Thickness = 1.5 }, Main)
    Reg(function() mainStroke.Color = Theme.Accent end)
end

local function AutoScale()
    local v = Cam().ViewportSize
    return math.clamp(math.min((v.X - 16) / WIN_W, (v.Y - 16) / WIN_H), 0.55, 1.2)
end
local ScaleObj = New("UIScale", { Scale = AutoScale() * HubSettings.UIScale / 100 }, Main)
local function ApplyScale() ScaleObj.Scale = AutoScale() * HubSettings.UIScale / 100 end
do
    local okVP, vpSignal = pcall(function() return Cam():GetPropertyChangedSignal("ViewportSize") end)
    if okVP then Connections[#Connections + 1] = vpSignal:Connect(ApplyScale) end
end

local WinState = { min = false, max = false }
local Body -- forward
local function ApplyWindowState()
    local avail = Cam().ViewportSize / ScaleObj.Scale - Vector2.new(20, 20)
    local w = WinState.max and math.min(avail.X, 820) or WIN_W
    local h = WinState.max and math.min(avail.Y, 520) or WIN_H
    if WinState.min then
        Body.Visible = false
        Tween(Main, { Size = UDim2.fromOffset(math.min(w, 340), HEADER_H) }, 0.18)
    else
        Body.Visible = true
        Tween(Main, { Size = UDim2.fromOffset(w, h) }, 0.2)
    end
end

local function SetOpen(open)
    if open then
        Main.Visible = true
        ScaleObj.Scale = AutoScale() * HubSettings.UIScale / 100 * 0.85
        Tween(ScaleObj, { Scale = AutoScale() * HubSettings.UIScale / 100 }, 0.22)
    else
        Main.Visible = false
    end
end

-- Header
do
local Header = New("Frame", { Size = UDim2.new(1, 0, 0, HEADER_H), BackgroundTransparency = 1 }, Main)
MakeLogo(Header, HEADER_H - 10, UDim2.fromOffset(8, 5))
local Title = New("TextLabel", {
    Size = UDim2.new(0, 220, 1, 0), Position = UDim2.fromOffset(HEADER_H + 6, 0), BackgroundTransparency = 1,
    Text = "NAHIDULHUB  v" .. VERSION, Font = Enum.Font.GothamBlack, TextSize = TXT + 1,
    TextXAlignment = Enum.TextXAlignment.Left,
}, Header)
Reg(function() Title.TextColor3 = Theme.Accent end)

local function HeaderButton(xFromRight, drawIcon)
    local b = New("TextButton", {
        Size = UDim2.fromOffset(28, 22), Position = UDim2.new(1, -xFromRight, 0.5, -11), Text = "",
        BorderSizePixel = 0, AutoButtonColor = false,
    }, Header)
    Corner(b, 6)
    Reg(function() b.BackgroundColor3 = Theme.Item end)
    drawIcon(b)
    b.MouseEnter:Connect(function() Tween(b, { BackgroundColor3 = Theme.Accent }, 0.12) end)
    b.MouseLeave:Connect(function() Tween(b, { BackgroundColor3 = Theme.Item }, 0.12) end)
    return b
end
local CloseBtn = HeaderButton(36, function(b)
    local t = New("TextLabel", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "X", Font = Enum.Font.GothamBlack, TextSize = 13 }, b)
    Reg(function() t.TextColor3 = Theme.Text end)
end)
local MaxBtn = HeaderButton(68, function(b)
    local sq = New("Frame", { Size = UDim2.fromOffset(10, 10), Position = UDim2.new(0.5, -5, 0.5, -5), BackgroundTransparency = 1, BorderSizePixel = 0 }, b)
    local st = New("UIStroke", { Thickness = 1.5 }, sq)
    Reg(function() st.Color = Theme.Text end)
end)
local MinBtn = HeaderButton(100, function(b)
    local ln = New("Frame", { Size = UDim2.fromOffset(10, 2), Position = UDim2.new(0.5, -5, 0.5, -1), BorderSizePixel = 0 }, b)
    Reg(function() ln.BackgroundColor3 = Theme.Text end)
end)
CloseBtn.MouseButton1Click:Connect(function() SetOpen(false) end)
MinBtn.MouseButton1Click:Connect(function() WinState.min = not WinState.min; ApplyWindowState() end)
MaxBtn.MouseButton1Click:Connect(function() WinState.max = not WinState.max; WinState.min = false; ApplyWindowState() end)

do -- drag by header
    local dragging, dragStart, startPos
    Header.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
            dragging, dragStart, startPos = true, i.Position, Main.Position
        end
    end)
    Connections[#Connections + 1] = UserInputService.InputChanged:Connect(function(i)
        if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
            local d = i.Position - dragStart
            Main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
        end
    end)
    Connections[#Connections + 1] = UserInputService.InputEnded:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then dragging = false end
    end)
end

end -- header

Body = New("Frame", { Size = UDim2.new(1, 0, 1, -HEADER_H), Position = UDim2.fromOffset(0, HEADER_H), BackgroundTransparency = 1 }, Main)

-- Sidebar
local Sidebar = New("Frame", { Size = UDim2.new(0, SIDE_W, 1, -10), Position = UDim2.fromOffset(8, 0), BorderSizePixel = 0 }, Body)
Corner(Sidebar, 8)
Reg(function() Sidebar.BackgroundColor3 = Theme.Panel end)

local SearchBox = New("TextBox", {
    Size = UDim2.new(1, -12, 0, 26), Position = UDim2.fromOffset(6, 6), BorderSizePixel = 0,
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

local PROFILE_H = COMPACT and 0 or 38
local TabList = New("ScrollingFrame", {
    Size = UDim2.new(1, 0, 1, -(38 + PROFILE_H)), Position = UDim2.fromOffset(0, 36), BackgroundTransparency = 1,
    BorderSizePixel = 0, ScrollBarThickness = 0, CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
}, Sidebar)
New("UIListLayout", { Padding = UDim.new(0, 3), SortOrder = Enum.SortOrder.LayoutOrder }, TabList)
New("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6) }, TabList)

if not COMPACT then
    local Profile = New("Frame", { Size = UDim2.new(1, -12, 0, 32), Position = UDim2.new(0, 6, 1, -36), BackgroundTransparency = 1 }, Sidebar)
    local Avatar = New("ImageLabel", { Size = UDim2.fromOffset(28, 28), Position = UDim2.fromOffset(0, 2), BorderSizePixel = 0 }, Profile)
    Corner(Avatar, 14)
    Reg(function() Avatar.BackgroundColor3 = Theme.Item end)
    task.spawn(function()
        pcall(function()
            Avatar.Image = Players:GetUserThumbnailAsync(LocalPlayer.UserId, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size48x48)
        end)
    end)
    local nm = New("TextLabel", {
        Size = UDim2.new(1, -34, 1, 0), Position = UDim2.fromOffset(34, 0), BackgroundTransparency = 1,
        Text = string.sub(LocalPlayer.Name, 1, 3) .. "********", Font = Enum.Font.GothamMedium, TextSize = 12,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, Profile)
    Reg(function() nm.TextColor3 = Theme.Text end)
end

local Content = New("Frame", {
    Size = UDim2.new(1, -(SIDE_W + 24), 1, -10), Position = UDim2.fromOffset(SIDE_W + 16, 0), BorderSizePixel = 0,
}, Body)
Corner(Content, 8)
Reg(function() Content.BackgroundColor3 = Theme.Panel end)

-- ====== TOASTS (stacked) ======
do
local Toasts = {}
local function LayoutToasts()
    for i, t in ipairs(Toasts) do
        Tween(t, { Position = UDim2.new(0.5, -150, 1, -60 - (#Toasts - i) * 38) }, 0.2)
    end
end
Hooks.Toast = function(text)
    local t = New("TextLabel", {
        Size = UDim2.fromOffset(300, 32), AnchorPoint = Vector2.new(0, 0), Position = UDim2.new(0.5, -150, 1, 40),
        Text = text, Font = Enum.Font.GothamMedium, TextSize = 12, BorderSizePixel = 0, TextWrapped = true,
        BackgroundColor3 = Theme.Panel, TextColor3 = Theme.Text, ZIndex = 100,
    }, Gui)
    Corner(t, 8)
    New("UIStroke", { Color = Theme.Accent, Thickness = 1 }, t)
    table.insert(Toasts, t)
    if #Toasts > 4 then table.remove(Toasts, 1):Destroy() end
    LayoutToasts()
    task.delay(HubSettings.ToastTime, function()
        local i = table.find(Toasts, t)
        if i then table.remove(Toasts, i) end
        if t.Parent then
            local tw = Tween(t, { Position = UDim2.new(0.5, -150, 1, 40) }, 0.25)
            tw.Completed:Wait()
            t:Destroy()
        end
        LayoutToasts()
    end)
end
end -- toasts

-- ====== DROPDOWN POPUP (overlay, scrollable, never pushes the page) ======
local Blocker = New("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "", Visible = false, ZIndex = 59 }, Main)
local Popup = New("Frame", { Visible = false, BorderSizePixel = 0, ZIndex = 60 }, Main)
Corner(Popup, 8)
Reg(function() Popup.BackgroundColor3 = Theme.Bg end)
do
    local popStroke = New("UIStroke", { Thickness = 1 }, Popup)
    Reg(function() popStroke.Color = Theme.Accent end)
end
local PopList = New("ScrollingFrame", {
    Size = UDim2.new(1, -6, 1, -6), Position = UDim2.fromOffset(3, 3), BackgroundTransparency = 1, BorderSizePixel = 0,
    ScrollBarThickness = 3, CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y, ZIndex = 61,
}, Popup)
New("UIListLayout", { Padding = UDim.new(0, 2) }, PopList)
local function ClosePopup() Popup.Visible = false; Blocker.Visible = false end
Blocker.MouseButton1Click:Connect(ClosePopup)

local function OpenPopup(anchor, options, current, onPick)
    for _, c in ipairs(PopList:GetChildren()) do
        if c:IsA("TextButton") then c:Destroy() end
    end
    for _, opt in ipairs(options) do
        local label = opt.label
        local selected = (opt.value == current)
        local b = New("TextButton", {
            Size = UDim2.new(1, -6, 0, 28), Text = label, Font = selected and Enum.Font.GothamBold or Enum.Font.Gotham,
            TextSize = 12, BorderSizePixel = 0, ZIndex = 62, AutoButtonColor = false,
            BackgroundColor3 = selected and Theme.Accent or Theme.Item,
            TextColor3 = selected and Color3.new(1, 1, 1) or Theme.Text,
        }, PopList)
        Corner(b, 6)
        b.MouseButton1Click:Connect(function()
            ClosePopup()
            onPick(opt.value, opt.label)
        end)
    end
    local s = ScaleObj.Scale
    local ax = (anchor.AbsolutePosition.X - Main.AbsolutePosition.X) / s
    local ay = (anchor.AbsolutePosition.Y - Main.AbsolutePosition.Y) / s
    local aw, ah = anchor.AbsoluteSize.X / s, anchor.AbsoluteSize.Y / s
    local mh = Main.AbsoluteSize.Y / s
    local h = math.min(#options * 30 + 10, 176)
    local y = ay + ah + 3
    if y + h > mh - 4 then y = math.max(ay - h - 3, 4) end
    Popup.Position = UDim2.fromOffset(ax, y)
    Popup.Size = UDim2.fromOffset(math.max(aw, 150), h)
    Blocker.Visible, Popup.Visible = true, true
end

-- ====== CONTROL BUILDERS ======
local Pages, TabButtons, TabSelected = {}, {}, {}
local SearchIndex, UIKeys = {}, {}
local CurrentTab = "Main"

local function SelectTab(name)
    if name ~= "Search" then CurrentTab = name end
    ClosePopup()
    for n, p in pairs(Pages) do p.Visible = (n == name) end
    for n in pairs(TabButtons) do TabSelected[n] = (n == name) end
    for _, fn in ipairs(TabRefresh) do pcall(fn) end
    local page = Pages[name]
    if page then
        page.Position = UDim2.fromOffset(6, 16)
        Tween(page, { Position = UDim2.fromOffset(6, 5) }, 0.18)
    end
end

local function DotColor(key)
    local t = Sched.tasks[key]
    if not (t and t.token) then return GREY end
    if t.state == "err" then return RED end
    if t.state == "wait" then return YELLOW end
    return GREEN
end

local function MakeControls(parent, scroller, ctx)
    local C = {}
    local order = 0

    local function Row(height)
        order += 1
        local r = New("Frame", { Size = UDim2.new(1, 0, 0, height or ROW_H), BorderSizePixel = 0, LayoutOrder = order }, parent)
        Corner(r, 7)
        Reg(function() r.BackgroundColor3 = Theme.Item end)
        return r
    end
    local function RowLabel(row, text, x)
        local l = New("TextLabel", {
            Size = UDim2.new(1, -(x or 10) - 60, 0, ROW_H), Position = UDim2.fromOffset(x or 10, 0), BackgroundTransparency = 1,
            Text = text, Font = Enum.Font.GothamMedium, TextSize = TXT, TextXAlignment = Enum.TextXAlignment.Left,
            TextTruncate = Enum.TextTruncate.AtEnd,
        }, row)
        Reg(function() l.TextColor3 = Theme.Text end)
        return l
    end
    local function Index(text, row)
        SearchIndex[#SearchIndex + 1] = { text = text, row = row, tab = ctx.tab, group = ctx.group, open = ctx.open }
    end

    -- Animated toggle with a status dot (grey off / green running / yellow waiting / red error).
    -- `sub` = optional table key, e.g. SelectedBosses["Bobby"]
    function C.Toggle(text, key, sub)
        UIKeys[key] = true
        local isTask = (not sub) and Sched.tasks[key] ~= nil
        local row = Row()
        RowLabel(row, text, isTask and 26 or 10)
        Index(text, row)
        local dot
        if isTask then
            dot = New("Frame", { Size = UDim2.fromOffset(8, 8), Position = UDim2.new(0, 10, 0.5, -4), BorderSizePixel = 0 }, row)
            Corner(dot, 4)
        end
        local track = New("Frame", { Size = UDim2.fromOffset(40, 20), Position = UDim2.new(1, -50, 0.5, -10), BorderSizePixel = 0 }, row)
        Corner(track, 10)
        local knob = New("Frame", { Size = UDim2.fromOffset(14, 14), BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0 }, track)
        Corner(knob, 7)
        local function get() if sub then return HubSettings[key][sub] == true end return HubSettings[key] == true end
        local shown
        local function render(instant)
            local v = get()
            if shown == v and not instant then
                if dot then dot.BackgroundColor3 = DotColor(key) end
                return
            end
            shown = v
            local kp = v and UDim2.fromOffset(23, 3) or UDim2.fromOffset(3, 3)
            local tc = v and Theme.Accent or Theme.Panel
            if instant then knob.Position, track.BackgroundColor3 = kp, tc
            else Tween(knob, { Position = kp }, 0.14); Tween(track, { BackgroundColor3 = tc }, 0.14) end
            if dot then dot.BackgroundColor3 = DotColor(key) end
        end
        Reg(function() render(true) end)
        Updaters[#Updaters + 1] = function() render(false) end
        local click = New("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "" }, row)
        click.MouseButton1Click:Connect(function()
            local nv = not get()
            if sub then
                HubSettings[key][sub] = nv
                MarkDirty()
            else
                Sched.set(key, nv) -- starts / stops the task (or just saves a plain flag)
            end
            render(false)
        end)
    end

    function C.Slider(text, key, min, max, suffix, onChange)
        UIKeys[key] = true
        suffix = suffix or ""
        local row = Row(COMPACT and 46 or 50)
        RowLabel(row, text)
        Index(text, row)
        local val = New("TextLabel", {
            Size = UDim2.fromOffset(90, 26), Position = UDim2.new(1, -100, 0, 0), BackgroundTransparency = 1,
            Font = Enum.Font.GothamBold, TextSize = 12, TextXAlignment = Enum.TextXAlignment.Right,
        }, row)
        Reg(function() val.TextColor3 = Theme.Accent end)
        local bar = New("Frame", { Size = UDim2.new(1, -24, 0, 6), Position = UDim2.new(0, 12, 1, -16), BorderSizePixel = 0 }, row)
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
        Updaters[#Updaters + 1] = render
        local dragging = false
        local function setFromX(x)
            local rel = math.clamp((x - bar.AbsolutePosition.X) / math.max(bar.AbsoluteSize.X, 1), 0, 1)
            local nv = math.floor(min + (max - min) * rel + 0.5)
            if nv ~= HubSettings[key] then
                HubSettings[key] = nv
                render()
                MarkDirty()
                if onChange then pcall(onChange, nv) end
            end
        end
        -- touch area is only the bar strip, so the rest of the row still scrolls the page
        local hit = New("TextButton", {
            Size = UDim2.new(1, 0, 0, 26), Position = UDim2.new(0, 0, 1, -28), BackgroundTransparency = 1, Text = "",
        }, row)
        hit.InputBegan:Connect(function(i)
            if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
                dragging = true
                scroller.ScrollingEnabled = false
                setFromX(i.Position.X)
            end
        end)
        Connections[#Connections + 1] = UserInputService.InputChanged:Connect(function(i)
            if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
                setFromX(i.Position.X)
            end
        end)
        Connections[#Connections + 1] = UserInputService.InputEnded:Connect(function(i)
            if dragging and (i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch) then
                dragging = false
                scroller.ScrollingEnabled = true
                if onChange then pcall(onChange, HubSettings[key]) end
            end
        end)
    end

    -- options: array of strings, or a function returning an array of {label=, value=}
    function C.Dropdown(text, key, options, onPick, emptyLabel)
        UIKeys[key] = true
        local row = Row()
        local lbl = RowLabel(row, text)
        lbl.Size = UDim2.new(0.5, -10, 0, ROW_H)
        Index(text, row)
        local cur = New("TextLabel", {
            Size = UDim2.new(0.5, -22, 0, ROW_H), Position = UDim2.new(0.5, 4, 0, 0), BackgroundTransparency = 1,
            Font = Enum.Font.GothamBold, TextSize = 12, TextXAlignment = Enum.TextXAlignment.Right,
            TextTruncate = Enum.TextTruncate.AtEnd,
        }, row)
        local arrow = New("TextLabel", {
            Size = UDim2.fromOffset(16, ROW_H), Position = UDim2.new(1, -18, 0, 0), BackgroundTransparency = 1,
            Text = "v", Font = Enum.Font.GothamBlack, TextSize = 12,
        }, row)
        local function render()
            local v = HubSettings[key]
            cur.TextColor3, arrow.TextColor3 = Theme.Accent, Theme.Accent
            if v == nil or v == "" then cur.Text = emptyLabel or "Select" else cur.Text = tostring(v) end
        end
        Reg(render)
        Updaters[#Updaters + 1] = render
        local click = New("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "" }, row)
        click.MouseButton1Click:Connect(function()
            local list = {}
            local raw = type(options) == "function" and options() or options
            for _, o in ipairs(raw) do
                if type(o) == "table" then list[#list + 1] = o else list[#list + 1] = { label = tostring(o), value = o } end
            end
            OpenPopup(row, list, HubSettings[key], function(value)
                HubSettings[key] = value
                render()
                MarkDirty()
                if onPick then pcall(onPick, value) end
            end)
        end)
    end

    function C.Input(text, key, placeholder)
        UIKeys[key] = true
        local row = Row()
        local lbl = RowLabel(row, text)
        lbl.Size = UDim2.new(1, -190, 0, ROW_H)
        Index(text, row)
        local box = New("TextBox", {
            Size = UDim2.fromOffset(168, 24), Position = UDim2.new(1, -176, 0.5, -12), BorderSizePixel = 0,
            PlaceholderText = placeholder or "", ClearTextOnFocus = false, Font = Enum.Font.Gotham, TextSize = 12,
            Text = tostring(HubSettings[key] or ""), TextTruncate = Enum.TextTruncate.AtEnd,
        }, row)
        Corner(box, 6)
        Reg(function()
            box.BackgroundColor3, box.TextColor3, box.PlaceholderColor3 = Theme.Bg, Theme.Text, Theme.Sub
            if not box:IsFocused() then box.Text = tostring(HubSettings[key] or "") end
        end)
        box.FocusLost:Connect(function()
            HubSettings[key] = box.Text
            MarkDirty()
        end)
    end

    function C.Button(text, callback)
        local row = Row()
        Index(text, row)
        local b = New("TextButton", {
            Size = UDim2.fromScale(1, 1), Text = text, Font = Enum.Font.GothamBold, TextSize = TXT, BorderSizePixel = 0,
            AutoButtonColor = false,
        }, row)
        Corner(b, 7)
        Reg(function() b.BackgroundColor3 = Theme.Accent; b.TextColor3 = Color3.new(1, 1, 1) end)
        b.MouseButton1Down:Connect(function() Tween(b, { BackgroundTransparency = 0.35 }, 0.08) end)
        b.MouseButton1Up:Connect(function() Tween(b, { BackgroundTransparency = 0 }, 0.12) end)
        b.MouseLeave:Connect(function() b.BackgroundTransparency = 0 end)
        b.MouseButton1Click:Connect(function()
            local ok, err = pcall(callback)
            if not ok then Log.e("button '" .. text .. "': " .. tostring(err)); Notify("Button error - see Settings > Debug", "force") end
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

    -- Progress bar. getFn returns fraction (0-1) and a label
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
            Tween(fill, { Size = UDim2.fromScale(math.clamp(frac or 0, 0, 1), 1) }, 0.25)
            val.Text = txt or ""
        end
        Updaters[#Updaters + 1] = upd
        pcall(upd)
    end

    -- Collapsible group (open = expanded at start)
    function C.Group(title, open)
        order += 1
        local holder = New("Frame", {
            Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, LayoutOrder = order,
        }, parent)
        New("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, holder)
        local head = New("Frame", { Size = UDim2.new(1, 0, 0, ROW_H + 2), BorderSizePixel = 0, LayoutOrder = 1 }, holder)
        Corner(head, 8)
        Reg(function() head.BackgroundColor3 = Theme.Item end)
        local bar = New("Frame", { Size = UDim2.fromOffset(3, 16), Position = UDim2.new(0, 0, 0.5, -8), BorderSizePixel = 0 }, head)
        Reg(function() bar.BackgroundColor3 = Theme.Accent end)
        local t = New("TextLabel", {
            Size = UDim2.new(1, -44, 1, 0), Position = UDim2.fromOffset(12, 0), BackgroundTransparency = 1,
            Text = title, Font = Enum.Font.GothamBold, TextSize = TXT, TextXAlignment = Enum.TextXAlignment.Left,
        }, head)
        Reg(function() t.TextColor3 = Theme.Text end)
        local arrow = New("TextLabel", {
            Size = UDim2.fromOffset(26, ROW_H + 2), Position = UDim2.new(1, -30, 0, 0), BackgroundTransparency = 1,
            Text = ">", Font = Enum.Font.GothamBlack, TextSize = 15, Rotation = open and 90 or 0,
        }, head)
        Reg(function() arrow.TextColor3 = Theme.Accent end)
        local body = New("Frame", {
            Size = UDim2.new(1, -8, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1,
            Visible = open and true or false, LayoutOrder = 2,
        }, holder)
        New("UIListLayout", { Padding = UDim.new(0, 5), SortOrder = Enum.SortOrder.LayoutOrder }, body)
        New("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingTop = UDim.new(0, 2), PaddingBottom = UDim.new(0, 4) }, body)
        local function setOpen(v)
            body.Visible = v
            Tween(arrow, { Rotation = v and 90 or 0 }, 0.15)
        end
        local click = New("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "" }, head)
        click.MouseButton1Click:Connect(function() setOpen(not body.Visible) end)
        return MakeControls(body, scroller, { tab = ctx.tab, group = title, open = function() setOpen(true) end })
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
            Size = UDim2.new(1, 0, 0, COMPACT and 28 or 30), Text = "  " .. name, Font = Enum.Font.GothamBold, TextSize = 12,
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
            if shown > 24 then break end
            local b = New("TextButton", {
                Name = "Result", Size = UDim2.new(1, 0, 0, 40), BorderSizePixel = 0, LayoutOrder = shown,
                Text = "", AutoButtonColor = true, BackgroundColor3 = Theme.Item,
            }, SearchPage)
            Corner(b, 7)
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
                SearchBox.Text = ""
                SelectTab(e.tab)
                if e.open then e.open() end
                task.wait(0.08)
                local page = Pages[e.tab]
                if page and e.row and e.row.Parent then
                    local y = e.row.AbsolutePosition.Y - page.AbsolutePosition.Y + page.CanvasPosition.Y - 8
                    page.CanvasPosition = Vector2.new(0, math.max(y / ScaleObj.Scale, 0))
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
-- 23. DISPLAY HELPERS (monitor data)
--====================================================================--
local Hud = { fps = nil, frames = 0, last = 0, frame = nil, label = nil }

local function Ping()
    local ok, v = pcall(function() return StatsService.Network.ServerStatsItem["Data Ping"]:GetValue() end)
    return ok and math.floor(v) or nil
end

local function Executor()
    local ok, name = pcall(function() return identifyexecutor and identifyexecutor() or "unknown" end)
    return ok and tostring(name) or "unknown"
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

local function QuestProgress()
    local q = Quest.Detect()
    if q and q.need and q.need > 0 then
        return q.cur / q.need, string.format("%s  %d/%d", q.display, q.cur, q.need)
    end
    return 0, "no active quest"
end

local function BossProgress()
    local pick
    if Session.lastBoss and BossState[Session.lastBoss] and BossState[Session.lastBoss].model then
        pick = BossState[Session.lastBoss].model
    else
        for _, name in ipairs(BossList) do
            local st = BossState[name]
            if st and st.alive and st.model and (HubSettings.BossAny or HubSettings.SelectedBosses[name]) then pick = st.model; break end
        end
    end
    local h = pick and pick.Parent and pick:FindFirstChildOfClass("Humanoid")
    if h and h.MaxHealth > 0 then
        local f = h.Health / h.MaxHealth
        return f, string.format("%s  %d%%", Utils.StripLevel(pick.Name), math.floor(f * 100))
    end
    return 0, "no boss"
end

local function SeaBeastProgress()
    local m = NearestSeaBeast()
    local h = m and m:FindFirstChildOfClass("Humanoid")
    if h and h.MaxHealth > 0 then
        local f = h.Health / h.MaxHealth
        return f, string.format("%s  %d%%", m.Name, math.floor(f * 100))
    end
    if m then return 1, m.Name end
    return 0, "no sea beast"
end

local function ToolOptions(category)
    return function()
        local list, seen = { { label = "(auto)", value = "" } }, {}
        for _, name in ipairs((Items.names and Items.names[category]) or {}) do
            if not seen[name] then seen[name] = true; list[#list + 1] = { label = name, value = name } end
        end
        return list
    end
end

local function ActivityText()
    local lines = {}
    for key, t in pairs(Sched.tasks) do
        if t.token then
            lines[#lines + 1] = string.format("%s  [%s]  runs %d  errors %d  %ds%s", key, t.state, t.runs, t.errors,
                math.floor(os.clock() - (t.startedAt or os.clock())), t.lastError and t.state == "err" and ("  " .. t.lastError:sub(1, 50)) or "")
        end
    end
    table.sort(lines)
    return #lines == 0 and "No features running" or table.concat(lines, "\n")
end

--====================================================================--
-- 24. HUD (FPS / ping / status overlay) - Heartbeat only while it is ON
--====================================================================--
Sched.define("ShowHUD", {
    interval = 0.5,
    onStart = function()
        Hud.frames, Hud.last = 0, os.clock()
        local f = New("Frame", {
            Size = UDim2.fromOffset(210, 78), AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -10, 0, 56),
            BackgroundColor3 = Theme.Bg, BackgroundTransparency = 0.2, BorderSizePixel = 0, ZIndex = 40,
        }, Gui)
        Corner(f, 8)
        New("UIStroke", { Color = Theme.Accent, Thickness = 1 }, f)
        local l = New("TextLabel", {
            Size = UDim2.new(1, -12, 1, -8), Position = UDim2.fromOffset(8, 4), BackgroundTransparency = 1,
            Font = Enum.Font.GothamMedium, TextSize = 11, TextColor3 = Theme.Text, TextXAlignment = Enum.TextXAlignment.Left,
            TextYAlignment = Enum.TextYAlignment.Top, ZIndex = 41,
        }, f)
        Hud.frame, Hud.label = f, l
        Sched.conn("ShowHUD", RunService.Heartbeat:Connect(function() Hud.frames += 1 end))
    end,
    run = function()
        local now = os.clock()
        local dt = now - Hud.last
        if dt > 0 then Hud.fps = math.floor(Hud.frames / dt + 0.5) end
        Hud.frames, Hud.last = 0, now
        local ping = Ping()
        local active = 0
        for _, t in pairs(Sched.tasks) do if t.token and t.interval then active += 1 end end
        if Hud.label then
            Hud.label.Text = string.format("FPS %s   Ping %s ms\nPlayers %d/%d   Sea %s\nHP %d%%   Tasks %d\n%s",
                tostring(Hud.fps or "?"), tostring(ping or "?"), #Players:GetPlayers(), Players.MaxPlayers,
                Sea == 0 and "?" or tostring(Sea), math.floor(Utils.HealthPct()), active, Status.Combat:sub(1, 34))
        end
    end,
    onStop = function()
        if Hud.frame then Hud.frame:Destroy() end
        Hud.frame, Hud.label, Hud.fps = nil, nil, nil
    end,
})

-- Authorization switch. Turning it OFF immediately stops all automation.
Sched.define("AuthorizedMode", {
    onStart = function() Log.i("authorized environment confirmed by user") end,
    onStop = function()
        if not HubSettings.AuthorizedMode then StopAllAutomation(); Log.i("authorization removed - automation stopped") end
    end,
})

--====================================================================--
-- 25. WINDOW UTILITIES + SELF-TEST
--====================================================================--
local FloatHolder -- forward

local function ResetGui()
    WinState.min, WinState.max = false, false
    Main.Position = UDim2.fromScale(0.5, 0.5)
    ApplyScale()
    ApplyWindowState()
    if FloatHolder then FloatHolder.Position = UDim2.fromOffset(14, 110) end
    Main.Visible = true
    Notify("GUI position reset", "force")
end

local LastSelfTest = "Self-test not run yet"
local selfTestRunning = false
local function SelfTest()
    if selfTestRunning then return end
    selfTestRunning = true
    local pass, total, fails = 0, 0, {}
    local function rec(ok, name)
        total += 1
        if ok then pass += 1 else fails[#fails + 1] = name end
    end

    -- 1) every setting used by the GUI exists in Defaults
    for key in pairs(UIKeys) do rec(Defaults[key] ~= nil, "setting " .. key) end

    -- 2) every task starts, runs and stops completely (dry run: no gameplay actions)
    Sched.dry, Sched.quiet = true, true
    local snapshot = {}
    for key in pairs(Sched.tasks) do snapshot[key] = HubSettings[key] end
    for key, t in pairs(Sched.tasks) do
        HubSettings[key] = true
        local started = Sched.start(key, true)
        task.wait(0.1)
        local running = Sched.isRunning(key)
        local th = t.thread
        HubSettings[key] = false
        Sched.stop(key)
        task.wait(0.1)
        local stopped = (not Sched.isRunning(key)) and t.token == nil and #t.conns == 0
        local threadDead = (th == nil) or coroutine.status(th) == "dead"
        rec(started and running and stopped and threadDead, "task " .. key)
    end
    Sched.dry = false
    for key, v in pairs(snapshot) do
        HubSettings[key] = v
        if v then Sched.start(key) end
    end

    -- 3) config round trip
    if Caps.save then
        local okSave = SaveConfig()
        local okRead, data = pcall(function() return HttpService:JSONDecode(readfile(FILE)) end)
        rec(okSave and okRead and data.Theme == HubSettings.Theme and data.UIScale == HubSettings.UIScale, "config save/load")
    end

    -- 4) no automation without authorization
    local was = HubSettings.AuthorizedMode
    HubSettings.AuthorizedMode = false
    HubSettings.KillAura = true
    local started = Sched.start("KillAura")
    rec(started == false and not Sched.isRunning("KillAura"), "authorization gate")
    HubSettings.AuthorizedMode = was
    HubSettings.KillAura = snapshot.KillAura or false
    Sched.stop("KillAura")
    if HubSettings.KillAura then Sched.start("KillAura") end

    Sched.quiet = false
    RefreshAll()
    LastSelfTest = string.format("Self-test: %d/%d passed%s", pass, total,
        #fails > 0 and ("\nFailed: " .. table.concat(fails, ", ")) or "")
    Log.i(LastSelfTest)
    Notify(string.format("Self-test: %d/%d passed", pass, total), "force")
    selfTestRunning = false
end

--====================================================================--
-- 26. BUILD TABS
--====================================================================--
local function StartCombat()
    if not HubSettings.AuthorizedMode then Notify("Turn on Settings > Safety > Authorized environment first", "force"); return end
    Sched.set("AutoTarget", true)
    Sched.set("KillAura", true)
    RefreshAll()
end
local function StopCombat()
    for _, k in ipairs({ "AutoTarget", "AutoBossTarget", "KillAura", "AutoAttack", "AutoSkill" }) do Sched.set(k, false) end
    Status.Target, Status.Combat = nil, "idle"
    RefreshAll()
end

local function ThemeNames()
    local names = {}
    for n in pairs(Themes) do names[#names + 1] = n end
    table.sort(names)
    return names
end

-- ---- Main ----
local MainTab = Tab("Main")
do
    local g = MainTab.Group("Overview", true)
    g.Info(function() return "Player: " .. string.sub(LocalPlayer.Name, 1, 3) .. "********" end)
    g.Info(function() return "Level " .. PlayerLevel() .. "   |   Sea: " .. (Sea == 0 and "unknown" or tostring(Sea)) end)
    g.Info(function()
        local b, f = PlayerData("Beli"), PlayerData("Fragments")
        local gb = (b and Session.startBeli) and (b - Session.startBeli) or 0
        local gf = (f and Session.startFrag) and (f - Session.startFrag) or 0
        return string.format("Session: %+d Beli   %+d Fragments   Kills %d", gb, gf, Status.Kills)
    end)
    g.Info(function() return "Automation: " .. (HubSettings.AuthorizedMode and "UNLOCKED" or "LOCKED (Settings > Safety)") end)
    g.Progress("Target", TargetProgress)

    local s = MainTab.Group("Live Status")
    s.Info(function() return "Combat: " .. Status.Combat end)
    s.Info(function() return "Farm: " .. Status.Farm end)
    s.Info(function() return "Boss: " .. Status.Boss end)
    s.Info(function() return "Raid: " .. Status.Raid end)
    s.Info(function() return "Sea: " .. Status.Sea end)
    s.Info(function() return "Items: " .. Status.Items end)
    s.Info(function() return "Weapon: " .. Status.Tool .. "   |   Moving task: " .. (Arb.owner or "none") end)

    local c = MainTab.Group("Controls")
    c.Toggle("Authorized environment", "AuthorizedMode")
    c.Toggle("Safe retreat at low health", "SafeRetreat")
    c.Slider("Retreat at health", "RetreatHealthPct", 5, 90, " %")
    c.Button("Stop All Automation", function()
        StopAllAutomation()
        RefreshAll()
        Notify("All automation stopped", "force")
    end)
end

-- ---- Combat ----
local CombatTab = Tab("Combat")
do
    local t = CombatTab.Group("Targeting", true)
    t.Toggle("Auto Enemy Targeting", "AutoTarget")
    t.Toggle("Auto Boss Targeting", "AutoBossTarget")
    t.Dropdown("Target type", "TargetType", { "Enemies", "Bosses", "Both" })
    t.Dropdown("Target selection", "TargetMode", { "Nearest", "Lowest HP", "Highest HP", "Boss first" })
    t.Slider("Only targets with HP at least", "HPMin", 0, 100, " %")
    t.Slider("Only targets with HP at most", "HPMax", 0, 100, " %")
    t.Slider("Scan range", "ScanRange", 50, 1000, " studs")
    t.Progress("Target Health", TargetProgress)
    t.Info(function() return "Status: " .. Status.Combat end)

    local k = CombatTab.Group("Kill Aura & Attack")
    k.Toggle("Auto Kill Aura", "KillAura")
    k.Toggle("Chase target (move to it)", "ChaseTarget")
    k.Toggle("Face target", "FaceTarget")
    k.Toggle("Auto Attack", "AutoAttack")
    k.Toggle("Attack only when enemy in range", "AttackOnlyInRange")
    k.Slider("Attack range", "AttackRange", 5, 150, " studs")
    k.Dropdown("Weapon", "Weapon", { "Melee", "Sword", "Fruit", "Gun" })
    k.Slider("Height offset", "FarmOffset", 0, 30, " studs")
    k.Slider("Attack speed", "FarmSpeed", 1, 10)
    k.Toggle("Fast attack", "FastAttack")
    k.Button("Test Attack (10 hits on nearest enemy)", function()
        if not HubSettings.AuthorizedMode then Notify("Turn on Settings > Safety > Authorized environment first", "force"); return end
        local e = Combat.Select({ kind = "Both", range = 300, mode = "Nearest" })
        if not e then Notify("No hostile enemy within 300 studs", "force"); return end
        Combat.Equip()
        Notify("Weapon: " .. tostring(Status.Tool), "force")
        for _ = 1, 10 do
            if not Combat.Attack(e, AnyHostile) then break end
            task.wait(0.1)
        end
    end)

    local s = CombatTab.Group("Skills")
    s.Toggle("Auto Skill Selection", "AutoSkill")
    s.Toggle("Skill Z", "SkillZ")
    s.Toggle("Skill X", "SkillX")
    s.Toggle("Skill C", "SkillC")
    s.Toggle("Skill V", "SkillV")
    s.Toggle("Skill F", "SkillF")
    s.Slider("Delay between uses", "SkillDelay", 1, 20, " s")
    s.Toggle("Only use skills on bosses", "SkillOnlyBoss")

    local c = CombatTab.Group("Start / Stop")
    c.Button("Start Combat (targeting + kill aura)", StartCombat)
    c.Button("Stop Combat", StopCombat)
end

-- ---- Level Farm ----
local LevelTab = Tab("Level Farm")
do
    local g = LevelTab.Group("Level Farm", true)
    g.Toggle("Auto Farm Level", "AutoFarmLevel")
    g.Toggle("Auto Quest", "AutoQuest")
    g.Progress("Quest Progress", QuestProgress)
    g.Progress("Target Health", TargetProgress)
    g.Info(function()
        local q = QuestFor(PlayerLevel())
        local det = Quest.cache
        return string.format("Quest detected: %s\nLevel table: %s", det and (det.display .. " (" .. det.cur .. "/" .. det.need .. ")") or "none",
            q and (q[4] .. " -> " .. q[6]) or "n/a")
    end)
    g.Info(function() return "Status: " .. Status.Farm end)

    local e = LevelTab.Group("Enemy Selection")
    e.Dropdown("Enemy mode", "LevelEnemyMode", { "Quest (auto)", "Level table", "Nearest any", "Custom names" })
    e.Input("Custom enemies", "CustomEnemies", "Bandit, Monkey")
    e.Info(function()
        local root, folder = Utils.Root(), Targeting.Enemies()
        if not (root and folder) then return "Nearby enemies: none" end
        local counts = {}
        for _, en in ipairs(folder:GetChildren()) do
            local r = en:FindFirstChild("HumanoidRootPart")
            if r and (r.Position - root.Position).Magnitude <= 300 then
                local n = Utils.StripLevel(en.Name)
                counts[n] = (counts[n] or 0) + 1
            end
        end
        local parts = {}
        for n, c in pairs(counts) do parts[#parts + 1] = n .. " x" .. c end
        table.sort(parts)
        return "Nearby enemies: " .. (#parts > 0 and table.concat(parts, ", ") or "none")
    end)
    e.Note("Quest (auto) follows the quest panel text. Auto Quest only starts quests through a hook or quest NPC you configure in the Adapter (see docs).")

    local h = LevelTab.Group("Target Health")
    h.Slider("Only enemies with HP at least", "LevelHPMin", 0, 100, " %")
    h.Slider("Only enemies with HP at most", "LevelHPMax", 0, 100, " %")
    h.Slider("Height offset", "FarmOffset", 0, 30, " studs")

    local m = LevelTab.Group("Material Farm")
    local mats = { "Custom" }
    for n in pairs(MaterialMobs) do mats[#mats + 1] = n end
    table.sort(mats)
    m.Toggle("Auto Material Farm", "AutoMaterial")
    m.Dropdown("Material", "Material", mats)
    m.Input("Custom enemies", "CustomMobs", "Bandit, Monkey")
end

-- ---- Boss Farm ----
local BossTab = Tab("Boss Farm")
do
    local g = BossTab.Group("Auto Boss", true)
    g.Toggle("Auto Boss Farm", "AutoBoss")
    g.Toggle("Farm any detected boss", "BossAny")
    g.Dropdown("Boss selection", "BossTargetMode", { "Nearest", "Lowest HP" })
    g.Toggle("Boss tracker (detection + notifications)", "BossTracker")
    g.Progress("Boss Health", BossProgress)
    g.Info(function() return "Status: " .. Status.Boss end)

    local sel = BossTab.Group("Select Bosses")
    for _, name in ipairs(BossList) do sel.Toggle(name, "SelectedBosses", name) end

    local tr = BossTab.Group("Boss Tracker")
    for _, name in ipairs(BossList) do
        tr.Info(function()
            local st = BossState[name]
            if not st then return name .. ":  tracker off / scanning" end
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
end

-- ---- Raid ----
local RaidTab = Tab("Raid")
do
    local g = RaidTab.Group("Auto Raid", true)
    g.Toggle("Auto Raid", "AutoRaid")
    g.Toggle("Raid tracker (status + notifications)", "RaidTracker")
    g.Slider("Fight radius around island", "RaidRadius", 50, 600, " studs")
    g.Slider("Recover after idle", "RaidStuckTimeout", 5, 90, " s")
    g.Info(function() return "Status: " .. Status.Raid end)

    local s = RaidTab.Group("Raid Status", true)
    s.Progress("Raid Progress", function()
        if not Raid.active then return 0, "no raid" end
        return math.clamp(Raid.stage / Raid.total, 0, 1), string.format("stage %d / %d", Raid.stage, Raid.total)
    end)
    s.Info(function()
        if not Raid.active then return "Raid: not running" end
        return string.format("Raid: running  |  stage %d / %d  |  %ds", Raid.stage, Raid.total, math.floor(os.clock() - Raid.startedAt))
    end)
    s.Note("Start the raid yourself in game. Auto Raid takes over once the raid timer / islands appear and notifies on every stage and when it ends.")
end

-- ---- Sea Events ----
local SeaTab = Tab("Sea Events")
do
    local g = SeaTab.Group("Sea Beasts", true)
    g.Toggle("Sea event tracker", "SeaTracker")
    g.Toggle("Auto Sea Beast combat", "AutoSeaBeast")
    g.Slider("Attack height", "SeaOffset", 10, 100, " studs")
    g.Slider("Detection range", "SeaDetectRange", 200, 5000, " studs")
    g.Input("Name patterns", "SeaPatterns", "sea beast,leviathan")
    g.Progress("Beast Health", SeaBeastProgress)
    g.Progress("Event Progress", function()
        if SeaState.spawned == 0 then return 0, "none seen" end
        return SeaState.defeated / SeaState.spawned, string.format("%d / %d defeated", SeaState.defeated, SeaState.spawned)
    end)
    g.Info(function()
        local lines, root = {}, Utils.Root()
        for m in pairs(SeaState.beasts) do
            local part = m.Parent and Utils.ModelRoot(m)
            if part then
                local h = m:FindFirstChildOfClass("Humanoid")
                lines[#lines + 1] = string.format("%s  %s  %d studs", m.Name,
                    h and (math.floor(h.Health / math.max(h.MaxHealth, 1) * 100) .. "%") or "?",
                    root and math.floor((root.Position - part.Position).Magnitude) or 0)
            end
        end
        table.sort(lines)
        return #lines > 0 and ("Tracked:\n" .. table.concat(lines, "\n")) or "Tracked: none"
    end)
    g.Info(function() return "Status: " .. Status.Sea end)

    local b = SeaTab.Group("Boat")
    b.Toggle("Auto Sail (drive boat forward)", "AutoSail")
    b.Info(function()
        local boat = SeaState.boat
        if not boat then return "Boat: none nearby" end
        return string.format("Boat: %s  |  %s", boat.name, boat.seated and "you are seated" or (boat.dist .. " studs away"))
    end)
end

-- ---- Items ----
local ItemsTab = Tab("Items")
do
    local c = ItemsTab.Group("Collection", true)
    c.Toggle("Auto Chest Collection", "AutoChest")
    c.Toggle("Auto Fruit Collection", "AutoFruit")
    c.Toggle("Auto store picked-up fruit", "AutoStoreFruit")
    c.Toggle("Inventory tracker + item notifications", "ItemTracker")
    c.Toggle("Fruit spawn notifications", "FruitNotify")
    c.Info(function()
        return string.format("Collected: %d chests, %d fruits\nStatus: %s", Status.ChestsCollected, Status.FruitsCollected, Status.Items)
    end)

    local inv = ItemsTab.Group("Inventory")
    inv.Info(function()
        local cts = Items.counts or {}
        return string.format("Melee %d  |  Sword %d  |  Gun %d  |  Fruit %d  |  Other %d",
            cts.Melee or 0, cts.Sword or 0, cts.Gun or 0, cts["Blox Fruit"] or 0, cts.Other or 0)
    end)
    inv.Info(function()
        local n = Items.names or {}
        local function join(l) return (l and #l > 0) and table.concat(l, ", ") or "-" end
        return "Fruits: " .. join(n["Blox Fruit"]) .. "\nSwords: " .. join(n.Sword) .. "\nGuns: " .. join(n.Gun)
    end)
    inv.Info(function()
        return string.format("Beli %s   |   Fragments %s", tostring(PlayerData("Beli") or "?"), tostring(PlayerData("Fragments") or "?"))
    end)

    local e = ItemsTab.Group("Equipment Manager")
    e.Dropdown("Weapon type", "Weapon", { "Melee", "Sword", "Fruit", "Gun" })
    e.Dropdown("Preferred melee", "EquipMelee", ToolOptions("Melee"), nil, "(auto)")
    e.Dropdown("Preferred sword", "EquipSword", ToolOptions("Sword"), nil, "(auto)")
    e.Dropdown("Preferred gun", "EquipGun", ToolOptions("Gun"), nil, "(auto)")
    e.Dropdown("Preferred fruit", "EquipFruit", ToolOptions("Blox Fruit"), nil, "(auto)")
    e.Toggle("Auto Equip Weapon", "AutoEquipWeapon")
    e.Button("Equip now", function()
        Combat.Equip()
        Notify("Equipped: " .. tostring(Status.Tool), "force")
    end)
end

-- ---- Visuals ----
local VisTab = Tab("Visuals")
do
    local g = VisTab.Group("ESP", true)
    g.Toggle("Enemy ESP", "EnemyESP")
    g.Toggle("Boss ESP", "BossESP")
    g.Toggle("Player ESP", "PlayerESP")
    g.Toggle("Fruit / Chest ESP", "FruitChestESP")
    g.Slider("ESP range", "ESPRange", 50, 2000, " studs")
end

-- ---- Monitor ----
local MonTab = Tab("Monitor")
do
    local p = MonTab.Group("Performance", true)
    p.Toggle("Show HUD overlay (FPS / ping)", "ShowHUD")
    p.Info(function() return "FPS: " .. (Hud.fps and tostring(Hud.fps) or "turn on Show HUD") end)
    p.Info(function() return "Ping: " .. (Ping() and (Ping() .. " ms") or "n/a") end)

    local s = MonTab.Group("Server")
    s.Info(function()
        return string.format("Players: %d / %d\nPlace: %s   |   Sea: %s\nServer age: %d min\nJob: %s", #Players:GetPlayers(), Players.MaxPlayers,
            tostring(game.PlaceId), Sea == 0 and "unknown" or tostring(Sea), math.floor(Workspace.DistributedGameTime / 60),
            game.JobId ~= "" and game.JobId:sub(1, 13) or "studio")
    end)

    local ps = MonTab.Group("Player Status")
    ps.Progress("Health", function()
        local h = Utils.Hum()
        if not h or h.MaxHealth <= 0 then return 0, "n/a" end
        return h.Health / h.MaxHealth, string.format("%d / %d", math.floor(h.Health), math.floor(h.MaxHealth))
    end)
    ps.Info(function()
        local r = Utils.Root()
        return string.format("Level %d   |   Beli %s   |   Fragments %s\nPosition: %s", PlayerLevel(), tostring(PlayerData("Beli") or "?"),
            tostring(PlayerData("Fragments") or "?"), r and string.format("%d, %d, %d", r.Position.X, r.Position.Y, r.Position.Z) or "n/a")
    end)

    local a = MonTab.Group("Feature Activity Monitor")
    a.Info(ActivityText)
end

-- ---- Settings ----
local SetTab = Tab("Settings")
local DangerGroup
do
    local s = SetTab.Group("Safety", true)
    s.Toggle("Authorized environment", "AuthorizedMode")
    s.Note("Automation (combat, farming, raid, sea, collection) only starts after you confirm this is your own game or a test place you are allowed to automate. Turning it off stops everything immediately. v5 never calls game remotes and does not touch anti-cheat.")

    local cfg = SetTab.Group("Configuration")
    cfg.Toggle("Auto Save", "AutoSave")
    cfg.Button("Save Configuration", function()
        Notify(SaveConfig() and "Configuration saved" or "Saving is not supported by this executor", "force")
    end)
    cfg.Button("Load Configuration", function()
        if LoadConfig() then
            ApplyTheme(HubSettings.Theme); ApplyScale(); Sched.stopAll(); Sched.startEnabled(); RefreshAll()
            Notify("Configuration loaded", "force")
        else
            Notify("No saved configuration found", "force")
        end
    end)
    cfg.Button("Reset Configuration", function()
        Sched.stopAll()
        ResetConfig()
        ApplyTheme(HubSettings.Theme); ApplyScale()
        Sched.startEnabled(); RefreshAll()
        Notify("Configuration reset to defaults", "force")
    end)

    local look = SetTab.Group("Appearance")
    look.Dropdown("Theme", "Theme", ThemeNames, ApplyTheme)
    look.Slider("UI scale", "UIScale", 50, 130, " %", ApplyScale)
    look.Button("Reset GUI Position", ResetGui)

    local n = SetTab.Group("Notifications")
    n.Toggle("Notifications", "Notifications")
    n.Toggle("Status messages", "NotifyStatus")
    n.Toggle("Boss", "NotifyBoss")
    n.Toggle("Sea events", "NotifySea")
    n.Toggle("Raid", "NotifyRaid")
    n.Toggle("Fruit", "NotifyFruit")
    n.Toggle("Items", "NotifyItems")
    n.Slider("Show for", "ToastTime", 1, 10, " s")

    local d = SetTab.Group("Debug")
    d.Toggle("Debug mode (verbose log)", "DebugMode")
    d.Info(function()
        local n2, out = #Log.lines, {}
        for i = math.max(1, n2 - 7), n2 do out[#out + 1] = Log.lines[i] end
        return #out > 0 and table.concat(out, "\n") or "log empty"
    end)
    d.Button("Copy Log", function()
        if setclipboard then setclipboard(table.concat(Log.lines, "\n")); Notify("Log copied", "force")
        else Notify("Clipboard not supported by this executor", "force") end
    end)
    d.Button("Run Self-Test", function() task.spawn(SelfTest) end)
    d.Info(function() return LastSelfTest end)

    local v = SetTab.Group("Version Information")
    v.Info(function()
        local running = 0
        for _, t in pairs(Sched.tasks) do if t.token then running += 1 end end
        return string.format("NAHIDULHUB v%s  (build %s)\nExecutor: %s\nSave: %s   Logo: %s   Prompts: %s\nTasks defined: %d   running: %d",
            VERSION, BUILD, Executor(), Caps.save and "yes" or "no", Caps.asset and "yes" or "no", Caps.prompt and "yes" or "no",
            (function() local c = 0; for _ in pairs(Sched.tasks) do c += 1 end return c end)(), running)
    end)
end

-- ---- Misc ----
local MiscTab = Tab("Misc")
do
    local tp = MiscTab.Group("Teleport", true)
    tp.Dropdown("Location", "SelectedLocation", Utils.LocationNames)
    tp.Slider("Tween speed", "TweenSpeed", 50, 400, " st/s")
    tp.Button("Tween To Location", function()
        local ok, msg = TeleportToSelected()
        if not ok then Notify(msg, "force") end
    end)
    tp.Button("Cancel Movement", Utils.CancelTween)

    local u = MiscTab.Group("Utilities")
    u.Toggle("Anti AFK", "AntiAFK")
    u.Toggle("Reduce graphics lag", "ReduceLag")
    u.Toggle("Re-run hub after server hop", "AutoReload")
end

-- hidden search results page
Tab("Search", true)
SearchPage = Pages["Search"]
Connections[#Connections + 1] = SearchBox:GetPropertyChangedSignal("Text"):Connect(function()
    local q = SearchBox.Text
    if q == "" then SelectTab(CurrentTab) else SelectTab("Search"); RunSearch(q) end
end)

--====================================================================--
-- 27. FLOATING LOGO BUTTON, UNLOAD, START
--====================================================================--
local FloatSize = 52
FloatHolder = New("Frame", {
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
    Connections[#Connections + 1] = UserInputService.InputChanged:Connect(function(i)
        if pressing and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
            local d = i.Position - startInput
            moved = math.max(moved, d.Magnitude)
            if moved > 8 then
                FloatHolder.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
            end
        end
    end)
    Connections[#Connections + 1] = UserInputService.InputEnded:Connect(function(i)
        if pressing and (i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch) then
            pressing = false
            if moved <= 8 then SetOpen(not Main.Visible) end
        end
    end)
end

-- One shared UI refresh loop, only while the menu is open
task.spawn(function()
    while not HubSettings._Unloaded do
        if Main.Visible and not WinState.min then
            for _, fn in ipairs(Updaters) do pcall(fn) end
        end
        task.wait(0.5)
    end
end)

local function Unload()
    if HubSettings.AutoSave then SaveConfig() end -- keep the user's settings first
    HubSettings._Unloaded = true
    Sched.stopAll()                              -- stops tasks, disconnects their events, removes ESP/HUD, restores lag settings
    Utils.CancelTween()
    for _, c in ipairs(Connections) do pcall(function() c:Disconnect() end) end
    pcall(function() Gui:Destroy() end)
    getgenv().NH_Unload = nil
    Log.i("unloaded")
end
getgenv().NH_Unload = Unload
SetTab.Group("Script").Button("Unload Hub", Unload)

SelectTab("Main")
Sched.startEnabled()
if HubSettings.AuthorizedMode then
    Notify("NAHIDULHUB v" .. VERSION .. " loaded. Tap the NH button to open/close", "force")
else
    Notify("NAHIDULHUB v" .. VERSION .. " loaded. Automation is locked: Settings > Safety", "force")
end
Log.i("loaded v" .. VERSION)
end -- GUI

