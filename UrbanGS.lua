local ok, Library = pcall(function()
    loadstring(game:HttpGet(
        "https://raw.githubusercontent.com/Interception-m/Matcha-UI-Shit/refs/heads/main/gamesense_lib.lua"
    ))()

    return _G.Library
end)

if not ok or type(Library) ~= "table" then
    warn("gamesense_lib.lua failed to load: " .. tostring(Library))
    return
end

local HUB = "Urban Reload"

Library.UI.Name = HUB
Library.UI.NameSplit = 4
Library.UI.WatermarkClock = false

local Window = Library:Window({
    Name = HUB,
    Size = {700, 560},
    CloseBind = Enum.KeyCode.Insert
})

local Main = Window:CreateTab({
    Name = "MAIN"
})

Window:SetTab(1)

local function Box(Tab, Name, Column, ColumnSpan, Row, RowSpan, Fixed)
    return Tab:Section({
        Name = Name,
        Grid = {
            Column,
            ColumnSpan,
            Row,
            RowSpan
        },
        Movable = not Fixed,
        Resizable = not Fixed
    })
end

local farmEnabled = false
local autoCollect = true
local useADS = true
local stationaryCheck = true
local snapEnabled = true

local AIM_SPEED = 0.80
local SHOOT_RADIUS = 22
local STILL_WAIT = 0.25
local SNAP_SPEED = 3.0

local unloading = false
local enabled = false
local wasDown = false

local leftHeld = false
local rightHeld = false
local adsSince = nil

local target = nil
local targetSince = 0
local lastHealth = 0
local lastDamage = 0
local shootingSince = nil

local lastPosition = nil
local lastSample = 0
local stillSince = nil
local targetStill = false

local pauseUntil = 0
local lastRefresh = 0
local lastCoin = 0

local savedForward = nil

local zombies = {}
local skipped = {}

local lastError = nil

local Farm = Box(
    Main,
    "Autofarm",
    0, 12, 0, 24
)

local FarmToggle = Farm:Toggle({
    Name = "Enabled",
    Flag = "ur_farm",
    Default = false,

    Callback = function(State)
        farmEnabled = State == true
    end
})

Farm:Label({
    Message = "F1 - On / Off"
})

Farm:Toggle({
    Name = "Auto Collect",
    Flag = "ur_collect",
    Default = true,

    Callback = function(State)
        autoCollect = State == true
    end
})

Farm:Toggle({
    Name = "Ads Setting",
    Flag = "ur_ads",
    Default = true,

    Callback = function(State)
        useADS = State == true
    end
})

Farm:Toggle({
    Name = "Stationary Check",
    Flag = "ur_stationary",
    Default = true,

    Callback = function(State)
        stationaryCheck = State == true
    end
})

local Aim = Box(
    Main,
    "Aiming",
    12, 12, 0, 24
)

Aim:Slider({
    Name = "Aim Speed",
    Flag = "ur_aim_speed",
    Min = 0.1,
    Max = 2,
    Default = 0.1,
    Decimal = 0.01,

    Callback = function(Value)
        AIM_SPEED = Value
    end
})

Aim:Slider({
    Name = "Shoot Radius",
    Flag = "ur_radius",
    Min = 5,
    Max = 100,
    Default = 22,
    Decimal = 1,

    Callback = function(Value)
        SHOOT_RADIUS = Value
    end
})

Aim:Slider({
    Name = "Stationary Wait",
    Flag = "ur_still_wait",
    Min = 0.05,
    Max = 1,
    Default = 0.25,
    Decimal = 0.01,

    Callback = function(Value)
        STILL_WAIT = Value
    end
})

local Camera = Box(
    Main,
    "Camera",
    12, 12, 24, 24
)

Camera:Toggle({
    Name = "Snap Back",
    Flag = "ur_snap",
    Default = true,

    Callback = function(State)
        snapEnabled = State == true
    end
})

Camera:Slider({
    Name = "Snap Speed",
    Flag = "ur_snap_speed",
    Min = 0.5,
    Max = 5,
    Default = 3,
    Decimal = 0.01,

    Callback = function(Value)
        SNAP_SPEED = Value
    end
})

local Control = Box(
    Main,
    "Control",
    0, 12, 24, 24
)

local MAX_STEP = 65
local MAX_SNAP_STEP = 500
local RETURN_DEADZONE = 0.015

local STILL_SPEED = 5
local SAMPLE_INTERVAL = 0.10

local REFRESH_INTERVAL = 0.15
local COIN_INTERVAL = 0.12
local KILL_PAUSE = 0.12

local AIM_TIMEOUT = 2.5
local DAMAGE_TIMEOUT = 2.5
local SKIP_DURATION = 4

local ADS_SETTLE_TIME = 0.12

local function clamp(Value, Limit)
    return math.max(
        -Limit,
        math.min(Value, Limit)
    )
end

local function releaseFire()
    if leftHeld then
        pcall(mouse1release)
        leftHeld = false
    end
end

local function releaseADS()
    if rightHeld then
        pcall(mouse2release)
        rightHeld = false
    end

    adsSince = nil
end

local function releaseAll()
    releaseFire()
    releaseADS()
end

local function holdADS(now)
    if not rightHeld then
        mouse2press()
        rightHeld = true
        adsSince = now
    end
end

local function isZombie(model)
    return model.Name == "Hood1"
        or model.Name == "Hood2"
        or model.Name == "Hood3"
        or model.Name == "Hood4"
end

local function getParts(model)
    if not model then
        return nil
    end

    local humanoid = model:FindFirstChild("Humanoid")
    local head = model:FindFirstChild("Head")
    local root = model:FindFirstChild("HumanoidRootPart")

    if not humanoid or not head or not root then
        return nil
    end

    if humanoid.Health <= 0 or root.Position.Y < -100 then
        return nil
    end

    return humanoid, head, root
end

local function refreshZombies()
    zombies = {}

    local hoodLocal = workspace:FindFirstChild("HoodLocal")

    if not hoodLocal then
        return
    end

    for _, enemy in ipairs(hoodLocal:GetChildren()) do
        if enemy:IsA("Model")
            and isZombie(enemy)
            and getParts(enemy)
        then
            table.insert(zombies, enemy)
        end
    end
end

local function screenError(model)
    local _, head = getParts(model)

    if not head then
        return nil
    end

    local camera = workspace.CurrentCamera

    if not camera then
        return nil
    end

    local screen, visible = WorldToScreen(head.Position)

    if not visible then
        return nil
    end

    local dx = screen.X - camera.ViewportSize.X / 2
    local dy = screen.Y - camera.ViewportSize.Y / 2

    return dx, dy, math.sqrt(dx * dx + dy * dy)
end

local function chooseTarget(now)
    local camera = workspace.CurrentCamera

    if not camera then
        return nil
    end

    local best = nil
    local bestScore = math.huge

    for _, model in ipairs(zombies) do
        if not skipped[model] or skipped[model] <= now then

            local _, _, root = getParts(model)

            if root then
                local _, _, error = screenError(model)

                if error then
                    local distance =
                        (root.Position - camera.CFrame.Position).Magnitude

                    local score = error + distance * 0.05

                    if score < bestScore then
                        bestScore = score
                        best = model
                    end
                end
            end
        end
    end

    return best
end

local function clearTarget(now, skip)
    if skip and target then
        skipped[target] = now + SKIP_DURATION
    end

    target = nil
    targetSince = 0
    lastHealth = 0
    lastDamage = 0
    shootingSince = nil

    lastPosition = nil
    lastSample = 0
    stillSince = nil
    targetStill = false

    releaseAll()

    pauseUntil = now + KILL_PAUSE
end

local function acquireTarget(now)
    local selected = chooseTarget(now)

    if not selected then
        return
    end

    local humanoid, _, root = getParts(selected)

    if not humanoid then
        return
    end

    target = selected
    targetSince = now
    lastHealth = humanoid.Health
    lastDamage = now
    shootingSince = nil

    lastPosition = root.Position
    lastSample = now
    stillSince = nil
    targetStill = false
end

local function updateStillness(now)
    local _, _, root = getParts(target)

    if not root then
        targetStill = false
        return
    end

    if now - lastSample < SAMPLE_INTERVAL then
        return
    end

    local dt = now - lastSample

    if dt <= 0 then
        return
    end

    local speed =
        (root.Position - lastPosition).Magnitude / dt

    lastPosition = root.Position
    lastSample = now

    if speed <= STILL_SPEED then
        if not stillSince then
            stillSince = now
        end

        targetStill = now - stillSince >= STILL_WAIT
    else
        stillSince = nil
        targetStill = false
    end
end

local function aimAtTarget()
    local dx, dy, error = screenError(target)

    if not error then
        return false
    end

    mousemoverel(
        clamp(dx * AIM_SPEED, MAX_STEP),
        clamp(dy * AIM_SPEED, MAX_STEP)
    )

    return error <= SHOOT_RADIUS
end

local function snapForward()
    if not savedForward then
        return
    end

    local camera = workspace.CurrentCamera

    if not camera then
        return
    end

    local cf = camera.CFrame

    local right = savedForward:Dot(cf.RightVector)
    local up = savedForward:Dot(cf.UpVector)
    local forward = savedForward:Dot(cf.LookVector)

    local yaw = math.atan2(right, forward)

    local pitch = math.atan2(
        up,
        math.sqrt(right * right + forward * forward)
    )

    if math.abs(yaw) < RETURN_DEADZONE
        and math.abs(pitch) < RETURN_DEADZONE
    then
        return
    end

    local turnX = clamp(
        yaw * 35 * SNAP_SPEED,
        MAX_SNAP_STEP
    )

    local turnY = clamp(
        -pitch * 35 * SNAP_SPEED,
        MAX_SNAP_STEP
    )

    mousemoverel(turnX, turnY)
end

local function updateTargetHealth(now)
    local humanoid = getParts(target)

    if not humanoid then
        clearTarget(now, false)
        return
    end

    if humanoid.Health < lastHealth then
        lastDamage = now
    end

    lastHealth = humanoid.Health

    if shootingSince then
        if now - lastDamage > DAMAGE_TIMEOUT then
            clearTarget(now, true)
        end

    elseif now - targetSince > AIM_TIMEOUT then

        local _, _, error = screenError(target)

        if not error or error > SHOOT_RADIUS then
            clearTarget(now, true)
        end
    end
end

local function collectCoins(now)
    if now - lastCoin >= COIN_INTERVAL then
        keypress(0x46)

        task.wait(0.025)

        keyrelease(0x46)

        lastCoin = now
    end
end

local function updateAutofarm()

    local down = iskeypressed(0x70)

    if down and not wasDown then
        FarmToggle:Set(not FarmToggle:Get())
    end

    wasDown = down

    local now = os.clock()

    local requested = farmEnabled

    if requested ~= enabled then
        enabled = requested

        clearTarget(now, false)

        if enabled then

            local camera = workspace.CurrentCamera

            if camera then
                savedForward = camera.CFrame.LookVector
            else
                savedForward = nil
            end

            print("Autofarm ON")

        else

            savedForward = nil
            releaseAll()

            print("Autofarm OFF")
        end
    end

    if enabled and isrbxactive() then

        if now - lastRefresh >= REFRESH_INTERVAL then
            refreshZombies()
            lastRefresh = now
        end

        if autoCollect then
            collectCoins(now)
        end

        if target then
            if not getParts(target) then
                clearTarget(now, false)
            else
                updateTargetHealth(now)
            end
        end

        if not target and now >= pauseUntil then
            acquireTarget(now)
        end

        if target then

            updateStillness(now)

            local aligned = aimAtTarget()

            local visible = screenError(target) ~= nil

            local readyToADS =
                visible
                and aligned
                and (
                    not stationaryCheck
                    or targetStill
                )

            if readyToADS then

                if useADS then
                    holdADS(now)
                else
                    releaseADS()
                end

                if not useADS
                    or (
                        adsSince
                        and now - adsSince >= ADS_SETTLE_TIME
                    )
                then

                    if not leftHeld then
                        mouse1press()
                        leftHeld = true

                        shootingSince = now
                        lastDamage = now
                    end

                else
                    releaseFire()
                end

            else

                releaseFire()
                releaseADS()

                shootingSince = nil
            end

        else

            releaseAll()

            if snapEnabled then
                snapForward()
            end
        end

    else
        releaseAll()
    end
end

Control:Button({
    Name = "Unload",
    Confirmation = true,

    Callback = function()
        unloading = true
    end
})

Library:Init()

print("Urban Reload GameSense UI Loaded")

while not unloading do

    local ok, err = pcall(function()
        updateAutofarm()
    end)

    if not ok and err ~= lastError then
        warn("Hub error:", tostring(err))
        lastError = err
    end

    task.wait(0.02)
end

enabled = false
farmEnabled = false

target = nil
savedForward = nil

releaseAll()

Library:Unload()

print("Urban Reload Unloaded")
