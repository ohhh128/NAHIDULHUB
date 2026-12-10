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
    AutoTarget = false, KillAura = false, AutoAttack = false, AttackOnlyInRange = true,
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
    AutoBoss = false, BossAny = false, SelectedBosses = {}, BossTargetMode = "Nearest",
    -- Raid
    RaidTracker = true, AutoRaid = false, RaidRadius = 250, RaidStuckTimeout = 25,
    -- Sea events
    SeaTracker = true, AutoSeaBeast = false, AutoSail = false,
    SeaOffset = 35, SeaDetectRange = 2000,
    SeaPatterns = "sea beast,seabeast,terrorshark,leviathan,piranha",
    -- Items
    AutoChest = false, AutoFruit = false, AutoStoreFruit = true,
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

local SEA_BY_PLACE = { [2753915549] = 1, [4442272183] = 2, [7449423635] = 3 }
local Sea = SEA_BY_PLACE[game.PlaceId] or 0 -- 0 = unknown map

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
local Sched = { tasks = {}, dry = false }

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
        Notify("Turn on Settings > Safety > Authorized environment first", "force")
        if Hooks.Refresh then Hooks.Refresh() end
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
                    "AutoAttack", "AutoTarget", "AutoSkill", "AutoChest", "AutoFruit", "AutoSail", "AutoEquipWeapon" }
local function StopAllAutomation()
    for _, k in ipairs(AUTO_KEYS) do HubSettings[k] = false; Sched.stop(k) end
    HubSettings._Retreating = false
    Arb.owner = nil
    Utils.CancelTween()
    Status.Combat, Status.Farm, Status.Boss, Status.Raid, Status.Sea, Status.Items = "idle", "idle", "idle", "idle", "idle", "idle"
    Status.Target = nil
end

--====================================================================--
-- 11. TARGETING / NPC PROTECTION
--====================================================================--
local Targeting = {}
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

