-- ============================================================================
-- 🩸 RONOVA HUB  |  AUTO CHEST + SERVER HOP + STOP ON CHALICE / KEY
-- Tính năng:
-- [1] Tự động tìm và bay nhặt rương (Chest1, Chest2, Chest3 / ChestModels).
-- [2] Tự chỉnh số lượng rương cần nhặt trên mỗi server trước khi Hop (-5 / -1 / +1 / +5).
-- [3] Tự động Hop Server khi nhặt đủ số rương đã chỉnh (hoặc khi hết rương).
-- [4] Tự động DỪNG NGAY LẬP TỨC khi nhận được Cup (God's Chalice / Chén Thánh)
--     hoặc Key Râu Đen (Fist of Darkness / Nắm Đấm Bóng Tối).
-- ============================================================================

local env = (getgenv and getgenv()) or _G
if env.__AutoChestHopCleanup then
    pcall(env.__AutoChestHopCleanup)
end

if not game:IsLoaded() then
    game.Loaded:Wait()
end

local function safeGetService(name)
    local ok, svc = pcall(function()
        return game:GetService(name)
    end)
    return ok and svc or nil
end

local Players = safeGetService("Players")
local ReplicatedStorage = safeGetService("ReplicatedStorage")
local RunService = safeGetService("RunService")
local TeleportService = safeGetService("TeleportService")
local HttpService = safeGetService("HttpService")
local UserInputService = safeGetService("UserInputService")
local CoreGui = safeGetService("CoreGui")
local CollectionService = safeGetService("CollectionService")

local LocalPlayer = Players.LocalPlayer or Players.PlayerAdded:Wait()
local PlaceId = game.PlaceId
local CurrentJobId = game.JobId
local CurrentSea = 1
if PlaceId == 4442272183 or PlaceId == 79091703265657 then
    CurrentSea = 2
elseif PlaceId == 7449423635 or PlaceId == 100117331123089 then
    CurrentSea = 3
end

-- ============================================================================
-- 1. CẤU HÌNH & TRẠNG THÁI
-- ============================================================================
local Config = {
    Enabled = false,
    TargetChestsBeforeHop = 15, -- Số rương nhặt đủ rồi mới Hop (chỉnh tự do trên UI)
    HopWhenNoChestLeft = true,  -- Tự Hop nếu server không còn rương nào
    StopOnSpecialItem = true,   -- Tự động dừng khi ra Cup (God's Chalice) hoặc Key Râu Đen (Fist of Darkness)
    AutoLegendaryHakiPlates = false, -- Tự bật màu Haki Huyền Thoại & đạp 3 ô màu ở Pháo Đài
    AutoSummonAndFightIndra = false, -- Tự dùng Cup triệu hồi & đánh Boss rip_indra
    AutoKataV2 = false,         -- Tự động Farm Cacao -> Đổi Cup -> Farm 500 quái -> Triệu hồi & đánh Kata V2
    BringMob = true,            -- Gom quái lại 1 chỗ khi farm Cacao & 500 quái
    SelectWeapon = "Melee",     -- Vũ khí đánh: "Melee" (Võ), "Blox Fruit" (Trái), "Sword" (Kiếm), "Gun" (Súng)
    DebugKataCounter = false,   -- Bật/tắt Debug Counter cho Auto Kata V2
    AutoSelectTeam = true,
    DebugChest = false,
    DebugHop = false,      -- Tự động chọn phe ngay khi vào server để không bị kẹt màn hình chọn phe
    SelectedTeam = "Pirates",   -- "Pirates" (Hải Tặc) hoặc "Marines" (Hải Quân)
    WebhookEnabled = false,     -- Gửi thông báo về Discord Webhook khi ra Cup / Key
    WebhookUrl = "",            -- Dán link Discord Webhook của bạn vào đây
    FlySpeed = 280,             -- Tốc độ bay tới rương (studs/s)
    EmptyChestTimeout = 5.0,    -- Chờ 5s nếu không thấy rương nào -> Hop
    AutoOpenUI = true,          -- Tự động mở giao diện khi thực thi script
    UIOpenDelay = 3,            -- Thời gian chờ (giây) trước khi tự động mở giao diện (0..300)
    ToggleKey = Enum.KeyCode.RightControl
}

local ConfigFile = "AutoChestHop_Config_" .. tostring(LocalPlayer.Name or "Player"):gsub("[^%w_]", "") .. ".json"
local SavedKeys = { "Enabled", "TargetChestsBeforeHop", "HopWhenNoChestLeft", "StopOnSpecialItem", "AutoLegendaryHakiPlates", "AutoSummonAndFightIndra", "AutoKataV2", "BringMob", "SelectWeapon", "DebugKataCounter", "AutoSelectTeam", "SelectedTeam", "WebhookEnabled", "WebhookUrl", "FlySpeed", "AutoOpenUI", "UIOpenDelay" }

local function saveConfig()
    if not writefile then return end
    pcall(function()
        local out = {}
        for _, k in ipairs(SavedKeys) do out[k] = Config[k] end
        writefile(ConfigFile, HttpService:JSONEncode(out))
    end)
end

local function loadConfig()
Config.UIOpenDelay = math.floor(math.max(0, math.min(300, tonumber(Config.UIOpenDelay) or 3)))
    if not readfile or not isfile then return end
    pcall(function()
        if not isfile(ConfigFile) then return end
        local raw = readfile(ConfigFile)
        local dec = HttpService:JSONDecode(raw)
        if type(dec) == "table" then
            for _, k in ipairs(SavedKeys) do
                if dec[k] ~= nil and type(dec[k]) == type(Config[k]) then
                    Config[k] = dec[k]
                end
            end
        end
    end)
end
loadConfig()

local State = {
    Running = true,
    IsHopping = false,
    Hop = {
        Phase = "IDLE",
        SessionId = 0,
        ActiveTasks = 0,
        TargetJobId = nil,
        Source = "None",
        Attempts = 0,
        StartedClock = 0,
        TeleportSentClock = 0,
        CooldownUntil = 0,
        LastError = "None",
        LastEvent = "None",
        FailedFlag = false,
        TeleportingFlag = false
    },
    CollectedInServer = 0,
    TotalCollected = 0,
    FoundSpecialItem = nil,
    MoveTargetPos = nil,
    VisitedChests = {},
    VisitedServers = { [CurrentJobId] = os.time() },
    NoChestSince = nil,
    PatrolIslandIdx = 1,
    PatrolSubIdx = 1,
    PatrolOrder = nil,
    PatrolArrivedClock = nil,
    CurrentChestObj = nil,
    CurrentChestPart = nil,
    ChestTargetSince = nil,
    ChestBestDist = math.huge,
    ChestLastProgressClock = nil,
    ChestInteractAttempts = 0,
    CurrentChestTouched = false,
    PendingChestVerify = {},
    ChestBlacklistUntil = {},
    LastStreamRequestClock = 0,
    LastStreamRequestPos = nil,
    LastMoveOwner = "None",
    PatrolBestDist = math.huge,
    PatrolLastProgressClock = nil,
    ChestDebug = {
        Sea = CurrentSea,
        Island = "None",
        Target = "None",
        TargetType = "None",
        TargetPos = "None",
        PrevTarget = "None",
        TargetChangeReason = "None",
        Dist = 0,
        NoProgressSec = 0,
        MoveState = "Idle",
        InteractState = "Idle",
        ConfirmReason = "None",
        BeforeCount = 0,
        AfterCount = 0,
        LastStatsUpdateClock = 0,
        CancelReason = "None",
        NextIslandReason = "None"
    },
    Connections = {}
}

local updateStatusUI
local updateStatsUI
local syncToggleVisual
local updateKataUI

-- ============================================================================
-- 2. NHẬN DIỆN CUP (GOD'S CHALICE) & KEY RÂU ĐEN (FIST OF DARKNESS)
-- ============================================================================
local SpecialItemKeywords = {
    { Keyword = "god's chalice",    Label = "Cup (God's Chalice)" },
    { Keyword = "sweet chalice",    Label = "Cup (Sweet Chalice)" },
    { Keyword = "chén thánh",       Label = "Cup (Chén Thánh)" },
    { Keyword = "fist of darkness", Label = "Key Râu Đen (Fist of Darkness)" },
    { Keyword = "nắm đấm bóng tối", Label = "Key Râu Đen (Nắm Đấm Bóng Tối)" }
}

local function checkSpecialItemInInventory()
    local containers = { LocalPlayer:FindFirstChild("Backpack"), LocalPlayer.Character }
    for _, cont in ipairs(containers) do
        if cont then
            for _, item in ipairs(cont:GetChildren()) do
                if item:IsA("Tool") then
                    local low = string.lower(tostring(item.Name or ""))
                    for _, entry in ipairs(SpecialItemKeywords) do
                        if string.find(low, entry.Keyword, 1, true) then
                            return entry.Label, item.Name
                        end
                    end
                end
            end
        end
    end
    return nil, nil
end

local function sendWebhookNotification(titleText, descText, embedColor, isManualTest)
    local url = tostring(Config.WebhookUrl or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if url == "" or not (string.find(url, "^https://") or string.find(url, "^http://")) then
        if isManualTest and updateStatusUI then
            updateStatusUI("⚠️ Chưa nhập đúng link Discord Webhook!", Color3.fromRGB(250, 204, 96))
        end
        return false
    end

    local reqFn = (syn and syn.request) or http_request or request or (fluxus and fluxus.request) or (http and http.request)
    if not reqFn then
        if isManualTest and updateStatusUI then
            updateStatusUI("⚠️ Executor không hỗ trợ HTTP POST (request)", Color3.fromRGB(220, 76, 98))
        end
        return false
    end

    task.spawn(function()
        local payload = {
            username = "Ronova Hub",
            embeds = {
                {
                    title = tostring(titleText),
                    description = tostring(descText),
                    color = embedColor or 5431962,
                    fields = {
                        { name = "Người chơi", value = tostring(LocalPlayer.Name or "Player"), inline = true },
                        { name = "Tổng rương", value = tostring(State.TotalCollected or 0), inline = true },
                        { name = "PlaceId", value = tostring(PlaceId), inline = true },
                        { name = "JobId", value = "`" .. tostring(CurrentJobId) .. "`", inline = false }
                    },
                    footer = { text = "Ronova Hub • " .. os.date("%H:%M:%S") }
                }
            }
        }
        local ok, resp = pcall(reqFn, {
            Url = url,
            Method = "POST",
            Headers = { ["Content-Type"] = "application/json" },
            Body = HttpService:JSONEncode(payload)
        })
        if isManualTest and updateStatusUI then
            local statusCode = (type(resp) == "table" and tonumber(resp.StatusCode)) or 0
            if ok and (statusCode == 200 or statusCode == 204 or statusCode == 0) then
                updateStatusUI("✅ Đã gửi tin nhắn Test Webhook thành công!", Color3.fromRGB(82, 226, 154))
            else
                updateStatusUI("⚠️ Gửi Webhook thất bại (Mã: " .. tostring(statusCode) .. ")", Color3.fromRGB(220, 76, 98))
            end
        end
    end)
    return true
end

local function triggerStopOnSpecialItem(label, rawName)
    Config.Enabled = false
    Config.AutoKataV2 = false
    State.IsHopping = false
    State.MoveTargetPos = nil
    State.FoundSpecialItem = rawName or label
    saveConfig()
    if Config.WebhookEnabled then
        sendWebhookNotification(
            "🎉 ĐÃ TÌM THẤY VẬT PHẨM HIẾM!",
            string.format("Đã nhặt được **%s** (`%s`) và tự động dừng script!", tostring(label), tostring(rawName or label)),
            5431962,
            false
        )
    end
    if syncToggleVisual then pcall(syncToggleVisual) end
    if updateStatsUI then pcall(updateStatsUI) end
    if updateStatusUI then
        updateStatusUI("🎉 ĐÃ NHẶT ĐƯỢC: " .. tostring(label) .. " -> ĐÃ DỪNG TỰ ĐỘNG!", Color3.fromRGB(82, 226, 154))
    end
end

-- Lắng nghe tức thì khi có vật phẩm mới vào Backpack hoặc Character
local function watchContainerForSpecialItem(container)
    if not container then return end
    table.insert(State.Connections, container.ChildAdded:Connect(function(child)
        if not Config.StopOnSpecialItem or not Config.Enabled then return end
        if child and child:IsA("Tool") then
            local low = string.lower(tostring(child.Name or ""))
            for _, entry in ipairs(SpecialItemKeywords) do
                if string.find(low, entry.Keyword, 1, true) then
                    triggerStopOnSpecialItem(entry.Label, child.Name)
                    break
                end
            end
        end
    end))
end

watchContainerForSpecialItem(LocalPlayer:FindFirstChild("Backpack"))
watchContainerForSpecialItem(LocalPlayer.Character)
table.insert(State.Connections, LocalPlayer.CharacterAdded:Connect(function(newChar)
    State.MoveTargetPos = nil
    if State.KataV2 then
        State.KataV2.NeedsPortalEntry = true
        State.KataV2.LastInventoryClock = 0
        State.KataV2.LastProgressCheckClock = 0
        State.KataV2.PortalTouchedClock = nil
        State.KataV2.PortalEntryStartPos = nil
        State.KataV2.BossMissingSince = nil
        if Config.AutoKataV2 and State.KataV2.Phase ~= "COMPLETED" then
            State.KataV2.Phase = "CHECK_CUP"
        end
    end
    watchContainerForSpecialItem(newChar)
    task.delay(0.5, function()
        watchContainerForSpecialItem(LocalPlayer:FindFirstChild("Backpack"))
    end)
end))

-- ============================================================================
-- 3. HỆ THỐNG BAY MƯỢT & TÌM RƯƠNG
-- ============================================================================
local function getCharacterRoot()
    local char = LocalPlayer.Character
    if not char then return nil, nil end
    local root = char:FindFirstChild("HumanoidRootPart")
    local hum = char:FindFirstChildOfClass("Humanoid")
    if root and hum and hum.Health > 0 then
        return root, hum
    end
    return nil, nil
end

local function removeAntiFall()
    local char = LocalPlayer.Character
    if not char then return end
    for _, partName in ipairs({ "HumanoidRootPart", "Head" }) do
        local p = char:FindFirstChild(partName)
        local bv = p and p:FindFirstChild("AutoChestAntiFall")
        if bv then bv:Destroy() end
    end
    for _, obj in ipairs(char:GetDescendants()) do
        if obj:IsA("BasePart") and (obj.Name == "HumanoidRootPart" or obj.Name == "Head" or obj.Name == "Torso" or obj.Name == "UpperTorso" or obj.Name == "LowerTorso") then
            obj.CanCollide = true
        end
    end
end

table.insert(State.Connections, RunService.Stepped:Connect(function()
    if (not Config.Enabled and not Config.AutoLegendaryHakiPlates and not Config.AutoSummonAndFightIndra and not Config.AutoKataV2) or not State.MoveTargetPos then return end
    local char = LocalPlayer.Character
    if not char then return end
    for _, obj in ipairs(char:GetDescendants()) do
        if obj:IsA("BasePart") and obj.CanCollide then
            obj.CanCollide = false
        end
    end
end))

table.insert(State.Connections, RunService.Heartbeat:Connect(function(dt)
    if not State.Running then return end
    local root, hum = getCharacterRoot()
    if not root or not hum then return end

    if (not Config.Enabled and not Config.AutoLegendaryHakiPlates and not Config.AutoSummonAndFightIndra and not Config.AutoKataV2) or State.IsHopping or not State.MoveTargetPos then
        removeAntiFall()
        return
    end

    if hum.Sit then hum.Sit = false end

    local bv = root:FindFirstChild("AutoChestAntiFall")
    if not bv then
        bv = Instance.new("BodyVelocity")
        bv.Name = "AutoChestAntiFall"
        bv.P = 1500
        bv.MaxForce = Vector3.new(9e9, 9e9, 9e9)
        bv.Velocity = Vector3.zero
        bv.Parent = root
    else
        bv.Velocity = Vector3.zero
    end

    local frameDt = (dt and dt > 0 and dt <= 0.5) and dt or (1 / 60)
    local curPos = root.Position
    local targetPos = State.MoveTargetPos
    local diff = targetPos - curPos
    local dist = diff.Magnitude

    if dist > 1400 then
        local nowClk = os.clock()
        local lastPos = State.LastStreamRequestPos
        if (nowClk - (State.LastStreamRequestClock or 0)) >= 2.0 and (not lastPos or (targetPos - lastPos).Magnitude >= 450) then
            State.LastStreamRequestClock = nowClk
            State.LastStreamRequestPos = targetPos
            task.spawn(function()
                pcall(function() LocalPlayer:RequestStreamAroundAsync(targetPos) end)
            end)
        end
    end

    local maxStep = math.max(50, tonumber(Config.FlySpeed) or 280) * frameDt
    if dist <= maxStep or dist <= 0.5 then
        root.CFrame = CFrame.new(targetPos.X, targetPos.Y, targetPos.Z)
    else
        local nx = curPos.X + (diff.X / dist) * maxStep
        local ny = curPos.Y + (diff.Y / dist) * maxStep
        local nz = curPos.Z + (diff.Z / dist) * maxStep
        root.CFrame = CFrame.new(nx, ny, nz)
    end
    root.AssemblyLinearVelocity = Vector3.zero
    root.AssemblyAngularVelocity = Vector3.zero
end))

local function requestStreamSafe(pos, minInterval, minMove)
    if not pos then return end
    local nowClk = os.clock()
    local interval = minInterval or 2.0
    local moveDelta = minMove or 350
    local lastPos = State.LastStreamRequestPos
    if (nowClk - (State.LastStreamRequestClock or 0)) < interval then return end
    if lastPos and (pos - lastPos).Magnitude < moveDelta then return end
    State.LastStreamRequestClock = nowClk
    State.LastStreamRequestPos = pos
    task.spawn(function()
        pcall(function() LocalPlayer:RequestStreamAroundAsync(pos) end)
    end)
end

local function isChestNameMatch(obj)
    if not obj then return false end
    local n = tostring(obj.Name or "")
    if n == "Chest1" or n == "Chest2" or n == "Chest3" then return true end
    if string.find(n, "Chest", 1, true) then
        if obj:IsA("Model") or obj:IsA("BasePart") then
            return true
        end
    end
    return false
end

local function isChestValid(chestObj)
    if not chestObj or not chestObj.Parent then return false, nil, false end
    if not (chestObj:IsA("Model") or chestObj:IsA("BasePart")) then return false, nil, false end
    if State.VisitedChests[chestObj] then return false, nil, false end

    local blUntil = State.ChestBlacklistUntil and State.ChestBlacklistUntil[chestObj]
    if blUntil and os.clock() < blUntil then
        return false, nil, false
    elseif blUntil then
        State.ChestBlacklistUntil[chestObj] = nil
    end

    -- Kiểm tra rương chưa bị mở / vô hiệu hóa
    local okOpened, isOpened = pcall(function()
        return chestObj:GetAttribute("IsOpened") == true
            or chestObj:GetAttribute("IsDisabled") == true
            or (chestObj:FindFirstChild("IsOpened") and chestObj.IsOpened.Value == true)
            or (chestObj:FindFirstChild("IsDisabled") and chestObj.IsDisabled.Value == true)
    end)
    if okOpened and isOpened then return false, nil, false end

    -- Tìm đúng BasePart chứa TouchTransmitter (TouchInterest) để chạm nhặt rương chính xác
    local touchTrans = chestObj:FindFirstChildWhichIsA("TouchTransmitter", true)
    local hasTouch = (touchTrans ~= nil)
    local part = (touchTrans and touchTrans.Parent and touchTrans.Parent:IsA("BasePart")) and touchTrans.Parent or nil

    if not part then
        if chestObj:IsA("BasePart") then
            part = chestObj
        elseif chestObj:IsA("Model") then
            local candRoot = chestObj:FindFirstChild("RootPart")
            local candMain = chestObj:FindFirstChild("Main")
            if candRoot and candRoot:IsA("BasePart") then
                part = candRoot
            elseif candMain and candMain:IsA("BasePart") then
                part = candMain
            elseif chestObj.PrimaryPart and chestObj.PrimaryPart:IsA("BasePart") then
                part = chestObj.PrimaryPart
            else
                part = chestObj:FindFirstChildWhichIsA("BasePart", true)
            end
        end
    end
    if not (part and part:IsA("BasePart")) then return false, nil, false end

    -- Bỏ qua rương rỗng / đã biến mất phần thân hiển thị
    if not hasTouch then
        local hasVisiblePart = false
        if chestObj:IsA("BasePart") then
            hasVisiblePart = (chestObj.Transparency < 0.99)
        else
            for _, d in ipairs(chestObj:GetDescendants()) do
                if d:IsA("BasePart") and d.Transparency < 0.99 then
                    hasVisiblePart = true
                    break
                end
            end
        end
        if not hasVisiblePart then return false, nil, false end
    end

    return true, part, hasTouch
end

local function findNearestChest()
    local root = getCharacterRoot()
    if not root then return nil, nil, math.huge end

    local bestTouchChest, bestTouchPart, bestTouchDist = nil, nil, math.huge
    local bestFallbackChest, bestFallbackPart, bestFallbackDist = nil, nil, math.huge
    local seen = {}

    local function considerChest(obj)
        if not obj or seen[obj] then return end
        seen[obj] = true
        local ok, part, hasTouch = isChestValid(obj)
        if not (ok and part) then return end
        local d = (part.Position - root.Position).Magnitude
        if hasTouch then
            if d < bestTouchDist then
                bestTouchDist = d
                bestTouchChest = obj
                bestTouchPart = part
            end
        else
            if d < bestFallbackDist then
                bestFallbackDist = d
                bestFallbackChest = obj
                bestFallbackPart = part
            end
        end
    end

    local function scanContainer(container)
        if not container then return end
        for _, obj in ipairs(container:GetDescendants()) do
            if isChestNameMatch(obj) then
                considerChest(obj)
            end
        end
    end

    -- Quét ĐỒNG THỜI tất cả nguồn (không dừng sớm khi _ChestTagged trả về rương xa / chưa tải TouchInterest)
    if CollectionService and CollectionService.GetTagged then
        local okTag, tagged = pcall(function() return CollectionService:GetTagged("_ChestTagged") end)
        if okTag and type(tagged) == "table" then
            for _, obj in ipairs(tagged) do
                if obj and obj.Parent and (obj:IsA("Model") or obj:IsA("BasePart")) then
                    considerChest(obj)
                end
            end
        end
    end

    scanContainer(workspace:FindFirstChild("ChestModels"))
    scanContainer(workspace:FindFirstChild("Map"))

    for _, child in ipairs(workspace:GetChildren()) do
        if isChestNameMatch(child) then
            considerChest(child)
        end
    end

    -- Ưu tiên rương CÓ TouchTransmitter trong khu vực hiện tại (<= 1500 studs) để tránh bay qua bay lại giữa 2 đảo
    if bestTouchChest then
        if bestTouchDist <= 1500 then
            return bestTouchChest, bestTouchPart, bestTouchDist
        end
        if bestFallbackChest and bestFallbackDist <= 650 then
            return bestFallbackChest, bestFallbackPart, bestFallbackDist
        end
        return bestTouchChest, bestTouchPart, bestTouchDist
    end

    return bestFallbackChest, bestFallbackPart, bestFallbackDist
end

local IslandPatrolBySea = {
    [1] = {
        { Name = "Starter",          Pos = Vector3.new(1059, 45, 1549) },
        { Name = "Middle Town",      Pos = Vector3.new(-655, 45, 1436) },
        { Name = "Jungle",           Pos = Vector3.new(-1598, 60, 153) },
        { Name = "Pirate Village",   Pos = Vector3.new(-1140, 45, 3829) },
        { Name = "Desert",           Pos = Vector3.new(894, 45, 4392) },
        { Name = "Frozen Village",   Pos = Vector3.new(1389, 105, -1298) },
        { Name = "Marine Fortress",  Pos = Vector3.new(-5039, 60, 4324), SubPoints = { Vector3.new(-4860, 80, 4210), Vector3.new(-5200, 80, 4430) } },
        { Name = "Skylands",         Pos = Vector3.new(-4839, 735, -2617), SubPoints = { Vector3.new(-4980, 755, -2740), Vector3.new(-4700, 735, -2490) } },
        { Name = "Prison",           Pos = Vector3.new(5308, 45, 474) },
        { Name = "Colosseum",        Pos = Vector3.new(-1580, 45, -2986) },
        { Name = "Magma Village",    Pos = Vector3.new(-5313, 45, 8515) },
        { Name = "Fountain City",    Pos = Vector3.new(5259, 65, 4050) }
    },
    [2] = {
        { Name = "Kingdom of Rose",  Pos = Vector3.new(-380, 95, 297),   SubPoints = { Vector3.new(-160, 105, 420), Vector3.new(-620, 105, 180) } },
        { Name = "Green Zone",       Pos = Vector3.new(-2440, 95, -3216) },
        { Name = "Graveyard",        Pos = Vector3.new(-5497, 70, -795) },
        { Name = "Snow Mountain",    Pos = Vector3.new(609, 420, -5372), SubPoints = { Vector3.new(470, 425, -5250), Vector3.new(750, 425, -5490) } },
        { Name = "Hot and Cold",     Pos = Vector3.new(-5800, 50, -5100) },
        { Name = "Ice Castle",       Pos = Vector3.new(5667, 55, -6486), SubPoints = { Vector3.new(5520, 75, -6360), Vector3.new(5810, 75, -6600) } },
        { Name = "Forgotten Island", Pos = Vector3.new(-3054, 255, -10142), SubPoints = { Vector3.new(-2920, 265, -10010), Vector3.new(-3190, 265, -10280) } }
    },
    [3] = {
        { Name = "Port Town",        Pos = Vector3.new(-290, 65, 5581) },
        { Name = "Hydra Island",     Pos = Vector3.new(5448, 620, 751),    SubPoints = { Vector3.new(5290, 625, 600),   Vector3.new(5610, 625, 900) } },
        { Name = "Great Tree",       Pos = Vector3.new(2180, 60, -6741) },
        { Name = "Floating Turtle",  Pos = Vector3.new(-13234, 355, -7625),SubPoints = { Vector3.new(-13050, 365, -7460), Vector3.new(-13410, 365, -7790) } },
        { Name = "Castle on the Sea",Pos = Vector3.new(-5075, 335, -3150), SubPoints = { Vector3.new(-4910, 345, -3010),  Vector3.new(-5240, 345, -3290) } },
        { Name = "Haunted Castle",   Pos = Vector3.new(-9516, 195, 6078),  SubPoints = { Vector3.new(-9360, 205, 5940),   Vector3.new(-9680, 205, 6210) } },
        { Name = "Peanut Land",      Pos = Vector3.new(-2104, 65, -10194), SubPoints = { Vector3.new(-2280, 65, -10050), Vector3.new(-1940, 65, -10340) } },
        { Name = "Ice Cream Land",   Pos = Vector3.new(-820, 85, -10965),  SubPoints = { Vector3.new(-980, 85, -10820),  Vector3.new(-660, 85, -11120) } },
        { Name = "Cake Land",        Pos = Vector3.new(-2021, 65, -12028), SubPoints = { Vector3.new(-2220, 75, -11880), Vector3.new(-1820, 75, -12180) } },
        { Name = "Chocolate Land",   Pos = Vector3.new(233, 55, -12200),   SubPoints = { Vector3.new(60, 65, -12060),    Vector3.new(420, 65, -12340) } },
        { Name = "Tiki Outpost",     Pos = Vector3.new(-16547, 80, -173) }
    }
}

local function buildNearestIslandOrder(rootPos)
    local patrolList = IslandPatrolBySea[CurrentSea] or IslandPatrolBySea[1]
    local sorted = {}
    for _, wp in ipairs(patrolList) do
        table.insert(sorted, {
            Name = wp.Name,
            Pos = wp.Pos,
            SubPoints = wp.SubPoints,
            Dist = (wp.Pos - rootPos).Magnitude
        })
    end
    table.sort(sorted, function(a, b)
        return a.Dist < b.Dist
    end)
    return sorted
end

-- ============================================================================
-- 4. HỆ THỐNG HOP SERVER
-- ============================================================================
local function httpGetUrl(url)
    local ok, res = pcall(game.HttpGet, game, url)
    if ok and type(res) == "string" and #res > 0 then return res end
    local reqFn = (syn and syn.request) or http_request or request or (fluxus and fluxus.request)
    if reqFn then
        local rOk, resp = pcall(reqFn, { Url = url, Method = "GET" })
        if rOk and type(resp) == "table" and type(resp.Body) == "string" then
            return resp.Body
        end
    end
    return nil
end

-- Lắng nghe sự kiện Teleport chính thức của Roblox để biết chính xác khi nào thất bại hoặc đang chuyển server
pcall(function()
    if TeleportService and TeleportService.TeleportInitFailed then
        table.insert(State.Connections, TeleportService.TeleportInitFailed:Connect(function(player, teleportResult, errorMessage)
            if player ~= LocalPlayer then return end
            local hop = State.Hop
            hop.FailedFlag = true
            hop.TeleportingFlag = false
            hop.Phase = "FAILED"
            hop.LastError = string.format("%s: %s", tostring(teleportResult), tostring(errorMessage or ""))
            hop.LastEvent = "TeleportInitFailed"
            if Config.DebugHop then
                warn("[Ronova Hub][Hop] Thất bại:", hop.LastError)
            end
        end))
    end
end)

pcall(function()
    if LocalPlayer and LocalPlayer.OnTeleport then
        table.insert(State.Connections, LocalPlayer.OnTeleport:Connect(function(teleportState)
            local hop = State.Hop
            local stName = tostring(teleportState)
            hop.LastEvent = stName
            if teleportState == Enum.TeleportState.Started or teleportState == Enum.TeleportState.InProgress then
                hop.TeleportingFlag = true
                hop.Phase = "TELEPORTING"
            elseif teleportState == Enum.TeleportState.Failed then
                hop.FailedFlag = true
                hop.TeleportingFlag = false
                hop.Phase = "FAILED"
                hop.LastError = "OnTeleport Failed"
            end
        end))
    end
end)

local function fetchServersFromApi()
    local list = {}
    local cursor = ""
    for _ = 1, 2 do
        local url = string.format(
            "https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=Asc&limit=100&excludeFullGames=true%s",
            PlaceId,
            cursor ~= "" and ("&cursor=" .. HttpService:UrlEncode(cursor)) or ""
        )
        local raw = httpGetUrl(url)
        if not raw then break end
        local ok, data = pcall(HttpService.JSONDecode, HttpService, raw)
        if not ok or type(data) ~= "table" or type(data.data) ~= "table" then break end

        for _, srv in ipairs(data.data) do
            if type(srv) == "table" and type(srv.id) == "string" then
                local count = tonumber(srv.playing) or 0
                local maxP = tonumber(srv.maxPlayers) or 12
                if srv.id ~= CurrentJobId and not State.VisitedServers[srv.id] and count > 0 and count < maxP then
                    table.insert(list, { id = srv.id, playing = count })
                    if #list >= 10 then break end
                end
            end
        end
        if #list >= 1 then break end
        if data.nextPageCursor and data.nextPageCursor ~= "" then
            cursor = data.nextPageCursor
            task.wait(0.2)
        else
            break
        end
    end
    return list
end

local function hopServer(reason)
    local hop = State.Hop
    local nowClk = os.clock()

    -- Chống gọi trùng & đảm bảo tôn trọng cooldown sau khi thất bại
    if State.IsHopping or hop.ActiveTasks > 0 then return end
    if hop.CooldownUntil and nowClk < hop.CooldownUntil then
        if updateStatusUI then
            local left = math.max(1, math.ceil(hop.CooldownUntil - nowClk))
            updateStatusUI(string.format("⏳ Đang chờ cooldown Hop Server (%ds)...", left), Color3.fromRGB(250, 204, 96))
        end
        return
    end

    -- Chặn Hop nếu đã có Cup hoặc Key Râu Đen
    if Config.StopOnSpecialItem then
        local spLabel, spRaw = checkSpecialItemInInventory()
        if spLabel then
            triggerStopOnSpecialItem(spLabel, spRaw)
            return
        end
    end

    hop.SessionId = (hop.SessionId or 0) + 1
    local mySession = hop.SessionId
    hop.ActiveTasks = hop.ActiveTasks + 1
    hop.Phase = "SEARCHING"
    hop.StartedClock = nowClk
    hop.TeleportSentClock = 0
    hop.TargetJobId = nil
    hop.Source = "None"
    hop.FailedFlag = false
    hop.TeleportingFlag = false
    hop.LastError = "None"
    hop.Attempts = (hop.Attempts or 0) + 1

    State.IsHopping = true
    State.MoveTargetPos = nil
    State.CurrentChestObj = nil
    State.CurrentChestPart = nil
    State.CurrentChestTouched = false
    State.NoChestSince = nil
    removeAntiFall()

    if updateStatusUI then
        updateStatusUI("🌐 Đang tìm server mới (" .. tostring(reason or "Đủ rương") .. ")...", Color3.fromRGB(250, 204, 96))
    end

    task.spawn(function()
        local function isSessionValid()
            return State.Running and hop.SessionId == mySession
        end

        local okRun, errRun = pcall(function()
            local serverBrowser = ReplicatedStorage:FindFirstChild("__ServerBrowser") or ReplicatedStorage:WaitForChild("__ServerBrowser", 2)

            local function pickOneFromBrowser(allowVisited)
                if not serverBrowser then return nil end
                for page = 1, 5 do
                    if not isSessionValid() then return nil end
                    local ok, servers = pcall(function() return serverBrowser:InvokeServer(page) end)
                    if not ok or type(servers) ~= "table" or next(servers) == nil then break end

                    for jobId, info in pairs(servers) do
                        if type(jobId) == "string" and jobId ~= CurrentJobId and (allowVisited or not State.VisitedServers[jobId]) and type(info) == "table" then
                            local count = tonumber(info.Count or info["Count"] or info.playing) or 0
                            if count > 0 and count < 11 then
                                return jobId
                            end
                        end
                    end
                    task.wait(0.1)
                end
                return nil
            end

            -- 1. Chọn DUY NHẤT MỘT server mục tiêu trước khi gửi bất kỳ yêu cầu teleport nào
            local chosenJobId = pickOneFromBrowser(false)
            local chosenSource = chosenJobId and "__ServerBrowser" or nil

            if not chosenJobId and isSessionValid() then
                local apiServers = fetchServersFromApi()
                if apiServers[1] and apiServers[1].id then
                    chosenJobId = tostring(apiServers[1].id)
                    chosenSource = "RobloxAPI"
                end
            end

            if not chosenJobId and isSessionValid() then
                -- Xóa lịch sử RAM đúng 1 lần rồi thử chọn lại 1 server duy nhất
                State.VisitedServers = { [CurrentJobId] = os.time() }
                chosenJobId = pickOneFromBrowser(true)
                if chosenJobId then
                    chosenSource = "__ServerBrowser(Reset)"
                end
            end

            if not isSessionValid() then return end

            if not chosenJobId and not serverBrowser then
                chosenSource = "TeleportService:Teleport"
            elseif not chosenJobId then
                hop.Phase = "COOLDOWN"
                hop.LastError = "Không tìm thấy server phù hợp"
                hop.CooldownUntil = os.clock() + 10.0
                if updateStatusUI then
                    updateStatusUI("⚠️ Không tìm thấy server trống -> Chờ 10s rồi thử lại", Color3.fromRGB(250, 204, 96))
                end
                return
            end

            -- 2. Gửi DUY NHẤT MỘT yêu cầu teleport cho server đã chọn
            hop.Phase = "TELEPORT_PENDING"
            hop.TargetJobId = chosenJobId
            hop.Source = chosenSource or "Unknown"
            hop.TeleportSentClock = os.clock()
            if chosenJobId then
                State.VisitedServers[chosenJobId] = os.time()
            end

            if updateStatusUI then
                updateStatusUI(string.format("🌐 Đang chuyển server [%s]...", tostring(hop.Source)), Color3.fromRGB(250, 204, 96))
            end

            local sentOk, sentErr = pcall(function()
                if chosenJobId and serverBrowser then
                    serverBrowser:InvokeServer("teleport", chosenJobId)
                elseif chosenJobId then
                    TeleportService:TeleportToPlaceInstance(PlaceId, chosenJobId, LocalPlayer)
                else
                    TeleportService:Teleport(PlaceId, LocalPlayer)
                end
            end)

            if not sentOk then
                hop.Phase = "FAILED"
                hop.LastError = tostring(sentErr)
                hop.CooldownUntil = os.clock() + 6.0
                if updateStatusUI then
                    updateStatusUI("⚠️ Gửi lệnh Hop thất bại -> Chờ 6s thử lại", Color3.fromRGB(220, 76, 98))
                end
                return
            end

            -- 3. Chờ kết quả thực tế (KHÔNG gửi thêm lệnh teleport chồng chéo!)
            local maxWait = 18.0
            while isSessionValid() do
                local elapsed = os.clock() - hop.TeleportSentClock
                if hop.FailedFlag then
                    hop.CooldownUntil = os.clock() + 6.0
                    if updateStatusUI then
                        updateStatusUI("⚠️ Teleport bị từ chối (" .. tostring(hop.LastError):sub(1, 32) .. ") -> Chờ 6s", Color3.fromRGB(220, 76, 98))
                    end
                    return
                end
                if hop.TeleportingFlag then
                    maxWait = 28.0
                end
                if elapsed >= maxWait then
                    hop.Phase = "FAILED"
                    hop.LastError = "Timeout chờ phản hồi Teleport"
                    hop.CooldownUntil = os.clock() + 6.0
                    if updateStatusUI then
                        updateStatusUI("⚠️ Quá thời gian chờ Hop -> Chờ 6s thử lại", Color3.fromRGB(250, 204, 96))
                    end
                    return
                end
                task.wait(0.25)
            end
        end)

        if not okRun then
            hop.Phase = "FAILED"
            hop.LastError = tostring(errRun)
            hop.CooldownUntil = os.clock() + 6.0
        end

        hop.ActiveTasks = math.max(0, (hop.ActiveTasks or 1) - 1)
        if hop.SessionId == mySession then
            State.IsHopping = false
            if hop.Phase ~= "FAILED" and hop.Phase ~= "COOLDOWN" then
                hop.Phase = "IDLE"
            end
        end
    end)
end

-- ============================================================================
-- 4B. TỰ ĐỘNG CHỌN PHE (TRÁNH KẸT MÀN HÌNH CHỌN PHE KHI HOP SERVER)
-- ============================================================================
local function ensureSelectedTeam(forceNow)
    if not Config.AutoSelectTeam then return end
    local targetTeam = (Config.SelectedTeam == "Marines") and "Marines" or "Pirates"

    local currentTeamName = nil
    pcall(function()
        if LocalPlayer.Team then
            currentTeamName = tostring(LocalPlayer.Team.Name)
        end
    end)

    local chooseTeamVisible = false
    pcall(function()
        local pGui = LocalPlayer:FindFirstChild("PlayerGui")
        local mainGui = pGui and pGui:FindFirstChild("Main")
        local chooseTeam = mainGui and mainGui:FindFirstChild("ChooseTeam")
        if chooseTeam and chooseTeam.Visible then
            chooseTeamVisible = true
        end
    end)

    if currentTeamName == targetTeam and not chooseTeamVisible then
        return
    end
    if not forceNow and State.LastSelectTeamClock and (os.clock() - State.LastSelectTeamClock) < 1.2 then
        return
    end
    State.LastSelectTeamClock = os.clock()

    pcall(function()
        local rem = ReplicatedStorage:FindFirstChild("Remotes")
        local commF = rem and rem:FindFirstChild("CommF_")
        if commF then
            commF:InvokeServer("SetTeam", targetTeam)
        end
    end)
end

if Config.AutoSelectTeam then
    task.spawn(function()
        ensureSelectedTeam(true)
    end)
end

-- ============================================================================
-- 4C. TÍNH NĂNG PHÁO ĐÀI SEA 3: BẬT HAKI HUYỀN THOẠI ĐẠP Ô MÀU & ĐÁNH RIP_INDRA
-- ============================================================================
State.CastleSystem = {}

function State.CastleSystem.ensureBusoHaki()
    local now = os.clock()
    if State.LastBusoClock and (now - State.LastBusoClock) < 3.5 then return end
    local char = LocalPlayer.Character
    if char and not char:FindFirstChild("HasBuso") then
        State.LastBusoClock = now
        task.spawn(function()
            pcall(function()
                local rem = ReplicatedStorage:FindFirstChild("Remotes")
                local commF = rem and rem:FindFirstChild("CommF_")
                if commF then commF:InvokeServer("Buso") end
            end)
        end)
    end
end

function State.CastleSystem.getSummonerFolder()
    local map = workspace:FindFirstChild("Map")
    local boatCastle = map and map:FindFirstChild("Boat Castle")
    return boatCastle and boatCastle:FindFirstChild("Summoner") or nil
end

function State.CastleSystem.isPlateActivated(platePart)
    if not platePart or not platePart:IsA("BasePart") then return true end
    local bc = platePart.BrickColor
    if bc == BrickColor.new("Lime green") or bc == BrickColor.new("Bright green") then
        return true
    end
    local col = platePart.Color
    if col and col.G > 0.65 and col.R < 0.45 and col.B < 0.45 then
        return true
    end
    return false
end

function State.CastleSystem.guessHakiColorFromPlate(platePart)
    local pCol = platePart.Color
    local nLow = string.lower(tostring(platePart.Name or ""))
    if string.find(nLow, "red", 1, true) or (pCol and pCol.R > 0.6 and pCol.G < 0.4 and pCol.B < 0.4) then
        return "Pure Red"
    elseif string.find(nLow, "pink", 1, true) or string.find(nLow, "winter", 1, true) or (pCol and pCol.R > 0.6 and pCol.B > 0.5 and pCol.G < 0.65) then
        return "Winter Sky"
    elseif string.find(nLow, "white", 1, true) or string.find(nLow, "snow", 1, true) or (pCol and pCol.R > 0.75 and pCol.G > 0.75 and pCol.B > 0.75) then
        return "Snow White"
    end
    local pos = platePart.Position
    if pos.Y > 900 then
        return "Pure Red"
    elseif pos.Z > -2500 then
        return "Winter Sky"
    else
        return "Snow White"
    end
end

function State.CastleSystem.getUnlitPlates()
    local unlit = {}
    local summoner = State.CastleSystem.getSummonerFolder()
    local circle = summoner and summoner:FindFirstChild("Circle")
    if circle then
        for _, obj in ipairs(circle:GetDescendants()) do
            if obj:IsA("BasePart") and not State.CastleSystem.isPlateActivated(obj) then
                table.insert(unlit, obj)
            end
        end
    end
    return unlit
end

function State.CastleSystem.stepLegendaryHakiPlates()
    local root = getCharacterRoot()
    if not root then return false end

    local unlit = State.CastleSystem.getUnlitPlates()
    if #unlit == 0 then
        return false
    end

    State.CastleSystem.ensureBusoHaki()

    table.sort(unlit, function(a, b)
        return (a.Position - root.Position).Magnitude < (b.Position - root.Position).Magnitude
    end)

    local targetPlate = unlit[1]
    local hakiColor = State.CastleSystem.guessHakiColorFromPlate(targetPlate)

    if not State.LastColorActivateClock or (os.clock() - State.LastColorActivateClock) >= 1.2 or State.LastColorActivated ~= hakiColor then
        State.LastColorActivateClock = os.clock()
        State.LastColorActivated = hakiColor
        pcall(function()
            local rem = ReplicatedStorage:FindFirstChild("Remotes")
            local commF = rem and rem:FindFirstChild("CommF_")
            if commF then
                commF:InvokeServer("activateColor", hakiColor)
            end
        end)
    end

    local dist = (root.Position - targetPlate.Position).Magnitude
    State.MoveTargetPos = targetPlate.Position + Vector3.new(0, 1.5, 0)
    if updateStatusUI then
        updateStatusUI(string.format("🌈 Bật Haki [%s] & bay đạp ô màu (%dm)...", hakiColor, math.floor(dist)), Color3.fromRGB(88, 166, 255))
    end

    if dist <= 18 and firetouchinterest then
        pcall(firetouchinterest, root, targetPlate, 0)
        pcall(firetouchinterest, root, targetPlate, 1)
    end
    return true
end

function State.CastleSystem.findChaliceTool()
    local containers = { LocalPlayer.Character, LocalPlayer:FindFirstChild("Backpack") }
    for _, cont in ipairs(containers) do
        if cont then
            for _, item in ipairs(cont:GetChildren()) do
                if item:IsA("Tool") then
                    local low = string.lower(tostring(item.Name or ""))
                    if string.find(low, "god's chalice", 1, true) or string.find(low, "chén thánh", 1, true) then
                        return item
                    end
                end
            end
        end
    end
    return nil
end

function State.CastleSystem.findRipIndraBoss()
    local enemies = workspace:FindFirstChild("Enemies")
    if enemies then
        for _, mob in ipairs(enemies:GetChildren()) do
            local nLow = string.lower(tostring(mob.Name or ""))
            if string.find(nLow, "rip_indra", 1, true) then
                local mRoot = mob:FindFirstChild("HumanoidRootPart")
                local mHum = mob:FindFirstChildOfClass("Humanoid")
                if mRoot and mHum and mHum.Health > 0 then
                    return mob, mRoot, mHum, true
                end
            end
        end
    end
    for _, obj in ipairs(ReplicatedStorage:GetChildren()) do
        if obj:IsA("Model") then
            local nLow = string.lower(tostring(obj.Name or ""))
            if string.find(nLow, "rip_indra", 1, true) then
                local mRoot = obj:FindFirstChild("HumanoidRootPart")
                local mHum = obj:FindFirstChildOfClass("Humanoid")
                if mRoot and mHum and mHum.Health > 0 then
                    return obj, mRoot, mHum, false
                end
            end
        end
    end
    return nil, nil, nil, false
end

function State.CastleSystem.matchesWeaponType(tool, targetType)
    if not tool or not tool:IsA("Tool") then return false end
    local tip = tostring(tool.ToolTip or "")
    local lowTip = string.lower(tip)
    if targetType == "Melee" then
        return tip == "Melee" or string.find(lowTip, "cận chiến", 1, true) ~= nil
    elseif targetType == "Blox Fruit" then
        return tip == "Blox Fruit" or string.find(lowTip, "fruit", 1, true) ~= nil or string.find(lowTip, "trái", 1, true) ~= nil
    elseif targetType == "Sword" then
        return tip == "Sword" or string.find(lowTip, "kiếm", 1, true) ~= nil
    elseif targetType == "Gun" then
        return tip == "Gun" or string.find(lowTip, "súng", 1, true) ~= nil
    end
    return false
end

function State.CastleSystem.equipCombatWeapon()
    local char = LocalPlayer.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    local bp = LocalPlayer:FindFirstChild("Backpack")
    if not char or not hum or not bp then return nil end

    local wanted = Config.SelectWeapon or "Melee"
    local held = char:FindFirstChildOfClass("Tool")
    if held and State.CastleSystem.matchesWeaponType(held, wanted) then
        return held
    end
    local now = os.clock()
    if not State.LastEquipWeaponClock or (now - State.LastEquipWeaponClock) >= 0.4 then
        for _, item in ipairs(bp:GetChildren()) do
            if State.CastleSystem.matchesWeaponType(item, wanted) then
                State.LastEquipWeaponClock = now
                pcall(function() hum:EquipTool(item) end)
                return item
            end
        end
    end
    -- Fallback nếu không có loại vũ khí đã chọn -> ưu tiên Melee / Sword
    if held and (State.CastleSystem.matchesWeaponType(held, "Melee") or State.CastleSystem.matchesWeaponType(held, "Sword")) then
        return held
    end
    if not State.LastEquipWeaponClock or (now - State.LastEquipWeaponClock) >= 0.4 then
        for _, item in ipairs(bp:GetChildren()) do
            if State.CastleSystem.matchesWeaponType(item, "Melee") or State.CastleSystem.matchesWeaponType(item, "Sword") then
                State.LastEquipWeaponClock = now
                pcall(function() hum:EquipTool(item) end)
                return item
            end
        end
    end
    return held
end

function State.CastleSystem.attackBoss(bossModel, bossRoot, extraMobNames)
    local char = LocalPlayer.Character
    local root = getCharacterRoot()
    if not char or not root or not bossModel or not bossRoot then return end

    local held = State.CastleSystem.equipCombatWeapon()
    if not held then return end

    pcall(function()
        local net = ReplicatedStorage:FindFirstChild("Modules") and ReplicatedStorage.Modules:FindFirstChild("Net")
        local reAtk = net and net:FindFirstChild("RE/RegisterAttack")
        local reHit = net and net:FindFirstChild("RE/RegisterHit")
        if reAtk and reHit then
            local bHead = bossModel:FindFirstChild("Head") or bossRoot
            local netTargetsHead = { { bossModel, bHead } }
            local netTargetsRoot = { { bossModel, bossRoot } }
            local seen = { [bossModel] = true }

            local enemies = workspace:FindFirstChild("Enemies")
            if enemies then
                for _, m in ipairs(enemies:GetChildren()) do
                    if m:IsA("Model") and not seen[m] then
                        local mr = m:FindFirstChild("HumanoidRootPart")
                        local mh = m:FindFirstChildOfClass("Humanoid")
                        if mr and mh and mh.Health > 0 and (mr.Position - root.Position).Magnitude <= 75 then
                            seen[m] = true
                            local mHead = m:FindFirstChild("Head") or mr
                            table.insert(netTargetsHead, { m, mHead })
                            table.insert(netTargetsRoot, { m, mr })
                        end
                    end
                end
            end

            reAtk:FireServer(0)
            reHit:FireServer(bHead, netTargetsHead)
            reAtk:FireServer(0)
            reHit:FireServer(bossRoot, netTargetsRoot)
        end
    end)

    if (os.clock() - (State.LastIndraActivateClock or 0)) >= 0.22 then
        State.LastIndraActivateClock = os.clock()
        pcall(function() held:Activate() end)
    end
end

function State.CastleSystem.stepSummonAndFightIndra()
    local root, hum = getCharacterRoot()
    if not root or not hum then return false end

    local boss, bRoot, bHum, inWorkspace = State.CastleSystem.findRipIndraBoss()
    if boss and bRoot then
        State.CastleSystem.ensureBusoHaki()
        State.MoveTargetPos = bRoot.Position + Vector3.new(0, 16, 0)
        local dist = (root.Position - bRoot.Position).Magnitude
        if updateStatusUI then
            local hpText = (bHum and bHum.Health) and (" [HP: " .. tostring(math.floor(bHum.Health)) .. "]") or ""
            updateStatusUI("⚔️ Đang đánh Boss rip_indra" .. hpText .. string.format(" (%dm)", math.floor(dist)), Color3.fromRGB(220, 76, 98))
        end
        if inWorkspace and dist <= 75 then
            State.CastleSystem.attackBoss(boss, bRoot)
        end
        return true
    end

    local chalice = State.CastleSystem.findChaliceTool()
    if chalice then
        local summoner = State.CastleSystem.getSummonerFolder()
        local detectPart = summoner and summoner:FindFirstChild("Detection")
        local targetPos = (detectPart and detectPart:IsA("BasePart")) and detectPart.Position or Vector3.new(-5561, 314, -2663)
        local dist = (root.Position - targetPos).Magnitude

        State.MoveTargetPos = targetPos + Vector3.new(0, 1.5, 0)
        if updateStatusUI then
            updateStatusUI(string.format("🏆 Đang mang Cup tới bệ triệu hồi rip_indra (%dm)...", math.floor(dist)), Color3.fromRGB(250, 204, 96))
        end

        if dist <= 20 then
            if chalice.Parent ~= LocalPlayer.Character then
                pcall(function() hum:EquipTool(chalice) end)
                task.wait(0.15)
            end
            if detectPart and detectPart:IsA("BasePart") and firetouchinterest then
                pcall(firetouchinterest, root, detectPart, 0)
                pcall(firetouchinterest, root, detectPart, 1)
            end
        end
        return true
    end

    return false
end

-- ============================================================================
-- 4D. HỆ THỐNG AUTO KATA V2 (STATE MACHINE: CACAO -> CUP -> 500 QUÁI -> BOSS)
-- ============================================================================
State.KataV2 = {
    Phase = "CHECK_CACAO",
    CocoaCount = nil,
    InventorySynced = false,
    InventoryStatus = "Đang chờ Remote",
    InventorySource = "Chưa xác định",
    InventoryCommFStatus = "Not Found",
    InventoryRemoteClass = "Không xác định",
    InventoryInvokeStatus = "Chưa gọi",
    InventoryReturnType = "nil",
    InventoryItemCount = 0,
    InventoryMatchedNames = "None",
    InventoryParseError = nil,
    InventoryFailStreak = 0,
    InventoryBackoffUntil = 0,
    InventorySyncInFlight = false,
    HasSweetChalice = false,
    HasGodsChalice = false,
    RemainingMobs = nil,
    KilledMobs = nil,
    ProgressVerified = false,
    ProgressSyncError = nil,
    ProgressFailStreak = 0,
    ProgressSyncInFlight = false,
    ProgressSource = "Chưa xác định",
    LastProgressUpdateClock = nil,
    ProgressNoChangeReason = "Chưa kiểm tra",
    LastSpawnerStatus = "Chưa gọi",
    LastSpawnerRaw = "nil",
    LastSpawnerType = "nil",
    LastStepError = nil,
    LastStepErrorTrace = nil,
    CacaoStatus = "Chờ kiểm tra",
    SummonStatus = "Chờ đủ 500 quái",
    PortalStatus = "Chưa mở",
    FightStatus = "Chưa giao chiến",
    LastInventoryClock = 0,
    LastProgressCheckClock = 0,
    LastSummonCallClock = 0,
    SummonAttempts = 0,
    MaxSummonAttempts = 5,
    SummonFailedLimit = false,
    NeedsPortalEntry = true,
    PortalTouchedClock = nil,
    PortalEntryStartPos = nil,
    BossSeenInFight = false,
    BossDeadEvidence = false,
    BossMissingSince = nil,
    CocoaPatrolIdx = 1,
    CocoaPatrolClock = nil,
    CakePatrolIdx = 1,
    CakePatrolClock = nil
}

State.KataV2.CocoaHubs = {
    Vector3.new(-21, 80, -12352),   -- Bãi Cocoa Warrior (đảo ngoài)
    Vector3.new(582, 77, -12463)    -- Bãi Chocolate Bar Battler (đảo ngoài)
}
State.KataV2.CocoaMobs = { "Cocoa Warrior", "Chocolate Bar Battler" }
State.KataV2.BringPos = nil
State.KataV2.BringMobList = nil

State.KataV2.CakeHubs = {
    Vector3.new(-2374, 37, -12125),
    Vector3.new(-1598, 43, -12244),
    Vector3.new(-1887, 77, -12998),
    Vector3.new(-2216, 82, -12869)
}
State.KataV2.CakeMobs = { "Cookie Crafter", "Cake Guard", "Baking Staff", "Head Baker" }

function State.KataV2.getCommF()
    local rem = ReplicatedStorage:FindFirstChild("Remotes")
    local commF = rem and rem:FindFirstChild("CommF_") or nil
    if commF then
        State.KataV2.InventoryCommFStatus = "Found"
        State.KataV2.InventoryRemoteClass = tostring(commF.ClassName)
        if commF:IsA("RemoteFunction") then
            return commF
        end
        return nil
    end
    State.KataV2.InventoryCommFStatus = "Not Found"
    State.KataV2.InventoryRemoteClass = "Không xác định"
    return nil
end

function State.KataV2.hasToolByName(nameKeywords)
    local containers = { LocalPlayer.Character, LocalPlayer:FindFirstChild("Backpack") }
    for _, cont in ipairs(containers) do
        if cont then
            for _, item in ipairs(cont:GetChildren()) do
                if item:IsA("Tool") then
                    local low = string.lower(tostring(item.Name or ""))
                    for _, kw in ipairs(nameKeywords) do
                        if string.find(low, kw, 1, true) then
                            return item
                        end
                    end
                end
            end
        end
    end
    return nil
end

function State.KataV2.classifyItemName(rawName)
    if type(rawName) ~= "string" then return nil end
    local low = string.lower(rawName):gsub("^%s+", ""):gsub("%s+$", "")
    if low == "conjured cocoa" or low == "conjuredcocoa" or low == "ca cao phép thuật" or low == "ca cao" or string.find(low, "conjured cocoa", 1, true) then
        return "Conjured Cocoa"
    elseif low == "sweet chalice" or string.find(low, "sweet chalice", 1, true) then
        return "Sweet Chalice"
    elseif low == "god's chalice" or low == "chén thánh" or string.find(low, "god's chalice", 1, true) then
        return "God's Chalice"
    end
    return nil
end

function State.KataV2.extractItemNameAndCount(item, fallbackKey)
    if type(item) ~= "table" then return nil, nil end
    local d = (type(item.details) == "table") and item.details or nil
    local rawName = (d and (d.Name or d.name or d.DisplayName or d.ItemName))
        or item.Name or item.name or item.DisplayName or item.ItemName
        or ((type(item[1]) == "string") and item[1] or nil)
        or ((type(fallbackKey) == "string") and fallbackKey or nil)
    if not rawName then return nil, nil end

    local rawCount = (d and (d.Count or d.count or d.Value or d.value or d.Amount or d.amount or d.Quantity or d.quantity or d.Stack or d.stack))
        or item.Count or item.count or item.Value or item.value or item.Amount or item.amount or item.Quantity or item.quantity or item.Stack or item.stack
        or item[2]
    local count = tonumber(rawCount)
    if count == nil and type(rawCount) == "string" then
        local digits = string.match(rawCount, "(%d+)")
        count = digits and tonumber(digits) or nil
    end
    if count == nil then return nil, nil end
    return tostring(rawName), count
end

function State.KataV2.syncInventory(forceNow)
    if State.KataV2.InventorySyncInFlight then
        return
    end
    local now = os.clock()
    -- Sweet Chalice & God's Chalice có thể nằm ở Backpack/Character dạng Tool (Conjured Cocoa là Material, không mặc định là Tool)
    local sweetTool = State.KataV2.hasToolByName({ "sweet chalice" })
    local godsTool = State.KataV2.hasToolByName({ "god's chalice", "chén thánh" })
    local cocoaTool = State.KataV2.hasToolByName({ "conjured cocoa" })
    if sweetTool then State.KataV2.HasSweetChalice = true end
    if godsTool then State.KataV2.HasGodsChalice = true end

    local minInterval = State.KataV2.InventorySynced and 2.5 or 1.5
    if not forceNow then
        if (now - (State.KataV2.LastInventoryClock or 0)) < minInterval then
            return
        end
        if now < (State.KataV2.InventoryBackoffUntil or 0) then
            return
        end
    else
        if (now - (State.KataV2.LastInventoryClock or 0)) < 1.0 then
            return
        end
    end

    State.KataV2.InventorySyncInFlight = true
    State.KataV2.LastInventoryClock = now

    local foundCocoa = nil
    local hasSweet = (sweetTool ~= nil)
    local hasGods = (godsTool ~= nil)
    local parsedRecords = 0
    local totalElements = 0
    local matchedNames = {}
    local seenMatched = {}

    local function recordCanon(canon, cnt)
        if not canon or type(cnt) ~= "number" then return end
        if not seenMatched[canon] then
            seenMatched[canon] = true
            table.insert(matchedNames, canon .. "(" .. tostring(cnt) .. ")")
        end
        if canon == "Conjured Cocoa" then
            foundCocoa = (foundCocoa == nil) and cnt or math.max(foundCocoa, cnt)
        elseif canon == "Sweet Chalice" and cnt > 0 then
            hasSweet = true
        elseif canon == "God's Chalice" and cnt > 0 then
            hasGods = true
        end
    end

    if cocoaTool then
        local cVal = cocoaTool:FindFirstChild("Count") or cocoaTool:FindFirstChild("Amount")
        local cNum = (cVal and tonumber(cVal.Value)) or 1
        recordCanon("Conjured Cocoa", cNum)
    end

    local commF = State.KataV2.getCommF()
    local invStatus = "Đang chờ Remote"
    local invSource = "Chưa xác định"
    local invInvokeStatus = "Chưa gọi"
    local invType = "nil"
    local parseErr = nil

    if not commF or not LocalPlayer:FindFirstChild("Data") or not LocalPlayer.Team then
        invStatus = "Đang chờ Remote"
        parseErr = (not commF) and "Chưa có CommF_ (RemoteFunction)" or "Chưa tải xong LocalPlayer.Data / Team"
    else
        local ok, inv = pcall(function() return commF:InvokeServer("getInventory") end)
        invType = type(inv)
        if not ok then
            invInvokeStatus = "Failed"
            invStatus = "Remote gọi thất bại"
            parseErr = tostring(inv):sub(1, 50)
        elseif inv == nil then
            invInvokeStatus = "Success (nil)"
            invStatus = "Remote trả về nil"
            parseErr = "getInventory trả về nil (server cooldown hoặc chưa sẵn sàng)"
        elseif type(inv) ~= "table" then
            invInvokeStatus = "Success (" .. invType .. ")"
            invStatus = "Không nhận diện được cấu trúc dữ liệu"
            parseErr = "Kiểu trả về: " .. invType
        elseif next(inv) == nil then
            invInvokeStatus = "Success (empty)"
            invStatus = "Inventory trả về table rỗng"
            parseErr = "getInventory trả về {}"
        else
            invInvokeStatus = "Success"
            invSource = "CommF_('getInventory')"
            for k, item in pairs(inv) do
                totalElements = totalElements + 1
                if type(item) == "table" then
                    local rawName, cnt = State.KataV2.extractItemNameAndCount(item, k)
                    if rawName and cnt ~= nil then
                        parsedRecords = parsedRecords + 1
                        recordCanon(State.KataV2.classifyItemName(rawName), cnt)
                    end
                elseif type(k) == "string" and tonumber(item) ~= nil then
                    parsedRecords = parsedRecords + 1
                    recordCanon(State.KataV2.classifyItemName(k), tonumber(item))
                end
            end
            if parsedRecords > 0 then
                invStatus = "Inventory hợp lệ"
            else
                invStatus = "Không nhận diện được cấu trúc dữ liệu"
                parseErr = string.format("Table có %d phần tử nhưng không khớp Name/Count", totalElements)
            end
        end
    end

    -- Nguồn thay thế đã xác minh trong Blox Fruits: UIController.Inventory & PlayerGui.Main.Inventory
    if parsedRecords == 0 then
        pcall(function()
            local pGui = LocalPlayer:FindFirstChild("PlayerGui")
            local mainGui = pGui and pGui:FindFirstChild("Main")
            local uiCtrl = mainGui and mainGui:FindFirstChild("UIController")
            local invScript = uiCtrl and uiCtrl:FindFirstChild("Inventory")
            local getUpval = (debug and debug.getupvalue) or getupvalue
            if invScript then
                local okM, invMod = pcall(require, invScript)
                if okM and type(invMod) == "table" then
                    local function scanTable(tbl)
                        if type(tbl) ~= "table" then return end
                        for k, item in pairs(tbl) do
                            if type(item) == "table" then
                                local rawName, cnt = State.KataV2.extractItemNameAndCount(item, k)
                                if rawName and cnt ~= nil then
                                    parsedRecords = parsedRecords + 1
                                    totalElements = totalElements + 1
                                    recordCanon(State.KataV2.classifyItemName(rawName), cnt)
                                end
                            elseif type(k) == "string" and tonumber(item) ~= nil then
                                parsedRecords = parsedRecords + 1
                                totalElements = totalElements + 1
                                recordCanon(State.KataV2.classifyItemName(k), tonumber(item))
                            end
                        end
                    end
                    for _, fieldVal in pairs(invMod) do
                        if type(fieldVal) == "table" then
                            scanTable(fieldVal)
                        elseif type(fieldVal) == "function" and getUpval then
                            for idx = 1, 25 do
                                local uOk, upval = pcall(getUpval, fieldVal, idx)
                                if uOk and type(upval) == "table" then
                                    scanTable(upval)
                                end
                            end
                        end
                    end
                end
            end
            if parsedRecords > 0 then
                invStatus = "Inventory hợp lệ (UIController)"
                invSource = "UIController.Inventory"
                parseErr = nil
            end
        end)
    end

    if parsedRecords == 0 then
        pcall(function()
            local pGui = LocalPlayer:FindFirstChild("PlayerGui")
            local mainGui = pGui and pGui:FindFirstChild("Main")
            local invGui = mainGui and mainGui:FindFirstChild("Inventory")
            if invGui then
                for _, frame in ipairs(invGui:GetDescendants()) do
                    if frame:IsA("Frame") or frame:IsA("ImageButton") or frame:IsA("TextButton") then
                        local titleObj = frame:FindFirstChild("Title", true) or frame:FindFirstChild("ItemName", true) or frame:FindFirstChild("Name", true)
                        local countObj = frame:FindFirstChild("Counter", true) or frame:FindFirstChild("Count", true) or frame:FindFirstChild("Quantity", true) or frame:FindFirstChild("Amount", true)
                        local rawName = (titleObj and titleObj:IsA("TextLabel") and titleObj.Text ~= "" and titleObj.Text) or frame.Name
                        if countObj and countObj:IsA("TextLabel") and countObj.Text then
                            local num = tonumber(string.match(tostring(countObj.Text), "(%d+)"))
                            if num then
                                local canon = State.KataV2.classifyItemName(rawName)
                                if canon then
                                    parsedRecords = parsedRecords + 1
                                    totalElements = totalElements + 1
                                    recordCanon(canon, num)
                                end
                            end
                        end
                    end
                end
            end
            if parsedRecords > 0 then
                invStatus = "Inventory hợp lệ (PlayerGui)"
                invSource = "PlayerGui.Main.Inventory"
                parseErr = nil
            end
        end)
    end

    State.KataV2.InventoryStatus = invStatus
    State.KataV2.InventorySource = invSource
    State.KataV2.InventoryInvokeStatus = invInvokeStatus
    State.KataV2.InventoryReturnType = invType
    State.KataV2.InventoryItemCount = totalElements
    State.KataV2.InventoryMatchedNames = (#matchedNames > 0) and table.concat(matchedNames, ", ") or "None"
    State.KataV2.InventoryParseError = parseErr

    if parsedRecords > 0 then
        State.KataV2.MaterialsCache = State.KataV2.MaterialsCache or {}
        State.KataV2.MaterialsCache["Conjured Cocoa"] = foundCocoa or 0
        State.KataV2.CocoaCount = foundCocoa or 0
        State.KataV2.HasSweetChalice = hasSweet
        State.KataV2.HasGodsChalice = hasGods
        State.KataV2.InventorySynced = true
        State.KataV2.InventoryFailStreak = 0
        State.KataV2.InventoryBackoffUntil = 0
    else
        -- Tuyệt đối KHÔNG ghi đè CocoaCount = 0 khi dữ liệu chưa hợp lệ / trả nil / rỗng
        State.KataV2.InventoryFailStreak = (State.KataV2.InventoryFailStreak or 0) + 1
        local waitSec = math.min(10, 2 + (State.KataV2.InventoryFailStreak * 2))
        State.KataV2.InventoryBackoffUntil = now + waitSec
    end
    State.KataV2.InventorySyncInFlight = false
end

function State.KataV2.syncCakeProgress(forceNow)
    if State.KataV2.ProgressSyncInFlight then
        return
    end
    local now = os.clock()
    local interval = (State.KataV2.Phase == "FARM_500_ENEMIES" or State.KataV2.Phase == "SUMMON_KATA") and 0.8 or 2.0
    if not forceNow and (now - (State.KataV2.LastProgressCheckClock or 0)) < interval then
        return
    end
    State.KataV2.ProgressSyncInFlight = true
    State.KataV2.LastProgressCheckClock = now

    local commF = State.KataV2.getCommF()
    if not commF then
        State.KataV2.ProgressVerified = false
        State.KataV2.ProgressFailStreak = (State.KataV2.ProgressFailStreak or 0) + 1
        State.KataV2.ProgressSyncError = "Không tìm thấy CommF_"
        State.KataV2.ProgressNoChangeReason = "Thiếu CommF_"
        State.KataV2.LastSpawnerStatus = "Thiếu CommF_"
        State.KataV2.LastSpawnerRaw = "nil"
        State.KataV2.LastSpawnerType = "nil"
        State.KataV2.ProgressSyncInFlight = false
        return
    end

    -- Trong Blox Fruits, InvokeServer("CakePrinceSpawner", true) dùng để đọc tiến trình quái còn lại (không kích hoạt triệu hồi)
    local ok, r = pcall(function() return commF:InvokeServer("CakePrinceSpawner", true) end)
    State.KataV2.ProgressSource = "CommF_('CakePrinceSpawner', true)"
    State.KataV2.LastSpawnerType = type(r)
    State.KataV2.LastSpawnerRaw = tostring(r):sub(1, 60)

    if not ok then
        State.KataV2.ProgressVerified = false
        State.KataV2.ProgressFailStreak = (State.KataV2.ProgressFailStreak or 0) + 1
        State.KataV2.LastSpawnerStatus = "Lỗi InvokeServer"
        State.KataV2.ProgressSyncError = "Lỗi gọi CakePrinceSpawner"
        State.KataV2.ProgressNoChangeReason = tostring(r):sub(1, 40)
        State.KataV2.ProgressSyncInFlight = false
        return
    end

    if r == nil then
        State.KataV2.ProgressVerified = false
        State.KataV2.ProgressFailStreak = (State.KataV2.ProgressFailStreak or 0) + 1
        State.KataV2.LastSpawnerStatus = "Nil"
        State.KataV2.ProgressSyncError = "CakePrinceSpawner trả về nil"
        State.KataV2.ProgressNoChangeReason = "Remote trả về nil"
        State.KataV2.ProgressSyncInFlight = false
        return
    end

    State.KataV2.LastSpawnerStatus = "OK"

    if type(r) == "table" then
        local remVal = tonumber(r.Remaining or r.EnemiesLeft or r.MobsLeft or r.Left or r.Count)
        if remVal and remVal >= 0 and remVal <= 500 then
            local remInt = math.floor(remVal)
            State.KataV2.ProgressNoChangeReason = (State.KataV2.RemainingMobs == remInt) and "Giá trị không đổi từ server" or "Đã cập nhật"
            State.KataV2.RemainingMobs = remInt
            State.KataV2.KilledMobs = math.clamp(500 - remInt, 0, 500)
            State.KataV2.ProgressVerified = true
            State.KataV2.ProgressFailStreak = 0
            State.KataV2.ProgressSyncError = nil
            State.KataV2.LastProgressUpdateClock = now
        else
            State.KataV2.ProgressVerified = false
            State.KataV2.ProgressFailStreak = (State.KataV2.ProgressFailStreak or 0) + 1
            State.KataV2.ProgressSyncError = "Table thiếu trường số quái còn lại"
            State.KataV2.ProgressNoChangeReason = State.KataV2.ProgressSyncError
        end
        State.KataV2.ProgressSyncInFlight = false
        return
    end

    if type(r) == "number" then
        if r >= 0 and r <= 500 and math.floor(r) == r then
            State.KataV2.ProgressNoChangeReason = (State.KataV2.RemainingMobs == r) and "Giá trị không đổi từ server" or "Đã cập nhật"
            State.KataV2.RemainingMobs = r
            State.KataV2.KilledMobs = math.clamp(500 - r, 0, 500)
            State.KataV2.ProgressVerified = true
            State.KataV2.ProgressFailStreak = 0
            State.KataV2.ProgressSyncError = nil
            State.KataV2.LastProgressUpdateClock = now
        else
            State.KataV2.ProgressVerified = false
            State.KataV2.ProgressFailStreak = (State.KataV2.ProgressFailStreak or 0) + 1
            State.KataV2.ProgressSyncError = "Số ngoài khoảng 0..500"
            State.KataV2.ProgressNoChangeReason = State.KataV2.ProgressSyncError
        end
        State.KataV2.ProgressSyncInFlight = false
        return
    end

    if type(r) ~= "string" then
        State.KataV2.ProgressVerified = false
        State.KataV2.ProgressFailStreak = (State.KataV2.ProgressFailStreak or 0) + 1
        State.KataV2.ProgressSyncError = "Kiểu trả về chưa hỗ trợ (" .. type(r) .. ")"
        State.KataV2.ProgressNoChangeReason = State.KataV2.ProgressSyncError
        State.KataV2.ProgressSyncInFlight = false
        return
    end

    local low = string.lower(r)
    if string.find(low, "open the portal", 1, true) or string.find(low, "dimension", 1, true) or string.find(low, "open", 1, true) or string.find(low, "portal", 1, true) or string.find(low, "đã mở", 1, true) then
        State.KataV2.ProgressNoChangeReason = (State.KataV2.RemainingMobs == 0) and "Cổng đã sẵn sàng (500/500)" or "Đã cập nhật (500/500)"
        State.KataV2.RemainingMobs = 0
        State.KataV2.KilledMobs = 500
        State.KataV2.ProgressVerified = true
        State.KataV2.ProgressFailStreak = 0
        State.KataV2.ProgressSyncError = nil
        State.KataV2.LastProgressUpdateClock = now
        State.KataV2.ProgressSyncInFlight = false
        return
    end

    if (string.find(low, "killed", 1, true) or string.find(low, "defeated", 1, true) or string.find(low, "đã tiêu diệt", 1, true))
        and not string.find(low, "left", 1, true) and not string.find(low, "more", 1, true) and not string.find(low, "còn", 1, true) and not string.find(low, "thêm", 1, true) then
        State.KataV2.ProgressVerified = false
        State.KataV2.ProgressFailStreak = (State.KataV2.ProgressFailStreak or 0) + 1
        State.KataV2.ProgressSyncError = "Chuỗi báo đã diệt, không phải số còn lại"
        State.KataV2.ProgressNoChangeReason = State.KataV2.ProgressSyncError
        State.KataV2.ProgressSyncInFlight = false
        return
    end

    local remStr = string.match(low, "^%s*(%d+)%s*$")
        or string.match(low, "(%d+)%s*enem")
        or string.match(low, "(%d+)%s*more")
        or string.match(low, "(%d+)%s*left")
        or string.match(low, "(%d+)%s*remain")
        or string.match(low, "còn[^%d]*(%d+)")
        or string.match(low, "thêm[^%d]*(%d+)")
        or string.match(low, "(%d+)%s*quái")
        or string.match(low, "(%d+)%s*kẻ")
        or string.match(low, "(%d+)%s*tên")
        or string.match(low, "(%d+)")

    local remNum = remStr and tonumber(remStr) or nil
    if remNum and remNum >= 0 and remNum <= 500 then
        State.KataV2.ProgressNoChangeReason = (State.KataV2.RemainingMobs == remNum) and "Giá trị không đổi từ server" or "Đã cập nhật"
        State.KataV2.RemainingMobs = remNum
        State.KataV2.KilledMobs = math.clamp(500 - remNum, 0, 500)
        State.KataV2.ProgressVerified = true
        State.KataV2.ProgressFailStreak = 0
        State.KataV2.ProgressSyncError = nil
        State.KataV2.LastProgressUpdateClock = now
    else
        State.KataV2.ProgressVerified = false
        State.KataV2.ProgressFailStreak = (State.KataV2.ProgressFailStreak or 0) + 1
        State.KataV2.ProgressSyncError = "Không phân tích được: " .. tostring(r):sub(1, 24)
        State.KataV2.ProgressNoChangeReason = State.KataV2.ProgressSyncError
    end
    State.KataV2.ProgressSyncInFlight = false
end

function State.KataV2.findNearestMobFromList(mobNames)
    local root = getCharacterRoot()
    if not root then return nil, nil, math.huge, false end

    local bestMob, bestRoot, bestDist, inWs = nil, nil, math.huge, false
    local enemies = workspace:FindFirstChild("Enemies")
    if enemies then
        for _, mob in ipairs(enemies:GetChildren()) do
            if mob:IsA("Model") then
                local mName = tostring(mob.Name or "")
                local matched = false
                for _, target in ipairs(mobNames) do
                    if string.find(mName, target, 1, true) then
                        matched = true
                        break
                    end
                end
                if matched then
                    local mRoot = mob:FindFirstChild("HumanoidRootPart")
                    local mHum = mob:FindFirstChildOfClass("Humanoid")
                    if mRoot and mHum and mHum.Health > 0 then
                        local d = (root.Position - mRoot.Position).Magnitude
                        if d < bestDist then
                            bestMob, bestRoot, bestDist, inWs = mob, mRoot, d, true
                        end
                    end
                end
            end
        end
    end
    return bestMob, bestRoot, bestDist, inWs
end

-- Trả về: model, root, hum, inWorkspace, isDead
function State.KataV2.findKataV2Boss()
    local bossNames = { "Dough King", "Vua Bột" }
    local containers = {
        { parent = workspace:FindFirstChild("Enemies"), inWs = true },
        { parent = ReplicatedStorage, inWs = false }
    }
    for _, c in ipairs(containers) do
        if c.parent then
            for _, mob in ipairs(c.parent:GetChildren()) do
                if mob:IsA("Model") then
                    local low = string.lower(tostring(mob.Name or ""))
                    local isKataV2 = false
                    for _, bn in ipairs(bossNames) do
                        if string.find(low, string.lower(bn), 1, true) then
                            isKataV2 = true
                            break
                        end
                    end
                    if isKataV2 then
                        local mRoot = mob:FindFirstChild("HumanoidRootPart")
                        local mHum = mob:FindFirstChildOfClass("Humanoid")
                        if mHum and mHum.Health <= 0 then
                            return mob, mRoot, mHum, c.inWs, true
                        elseif mRoot and mHum and mHum.Health > 0 then
                            return mob, mRoot, mHum, c.inWs, false
                        end
                    end
                end
            end
        end
    end
    return nil, nil, nil, false, false
end

-- Trả về: portalPart, portalState ("OPEN" | "CLOSED" | "UNKNOWN")
function State.KataV2.getMirrorPortal()
    local ok, portal = pcall(function()
        return workspace.Map.CakeLoaf.BigMirror.Other
    end)
    if not ok or not portal or not portal:IsA("BasePart") then
        return nil, "UNKNOWN"
    end
    local hasTouch = (portal:FindFirstChildOfClass("TouchTransmitter") ~= nil)
    local canTouch = (portal.CanTouch == true)
    local isVisible = (portal.Transparency < 0.99)
    if hasTouch and canTouch and isVisible then
        return portal, "OPEN"
    elseif (not hasTouch) or (not canTouch) or (not isVisible) then
        return portal, "CLOSED"
    end
    return portal, "UNKNOWN"
end

function State.KataV2.findSweetCrafterNpc()
    local npcs = workspace:FindFirstChild("NPCs")
    if npcs then
        for _, npc in ipairs(npcs:GetChildren()) do
            local low = string.lower(tostring(npc.Name or ""))
            if string.find(low, "sweet", 1, true) or string.find(low, "crafter", 1, true) then
                local nRoot = npc:FindFirstChild("HumanoidRootPart") or npc:FindFirstChildWhichIsA("BasePart")
                if nRoot then
                    return npc, nRoot
                end
            end
        end
    end
    return nil, nil
end

function State.KataV2.patrolAndAttack(mobList, hubs, idxKey, clockKey, statusPrefix)
    local root = getCharacterRoot()
    if not root then
        State.KataV2.BringPos = nil
        State.KataV2.BringMobList = nil
        return
    end

    local mob, mRoot, dist = State.KataV2.findNearestMobFromList(mobList)
    if mob and mRoot then
        State.CastleSystem.ensureBusoHaki()
        -- Giữ điểm BringPos cố định, chỉ cập nhật khi chưa có hoặc tâm quái dịch quá xa (> 25 studs)
        if not State.KataV2.BringPos or (mRoot.Position - State.KataV2.BringPos.Position).Magnitude > 25 then
            State.KataV2.BringPos = CFrame.new(mRoot.Position)
        end
        State.KataV2.BringMobList = mobList
        State.MoveTargetPos = State.KataV2.BringPos.Position + Vector3.new(0, 14, 0)
        local dTarget = (root.Position - State.KataV2.BringPos.Position).Magnitude
        if updateStatusUI then
            updateStatusUI(string.format("%s: %s (%dm)", statusPrefix, tostring(mob.Name), math.floor(dTarget)), Color3.fromRGB(82, 226, 154))
        end
        if dTarget <= 65 then
            State.CastleSystem.attackBoss(mob, mRoot, mobList)
        end
    else
        State.KataV2.BringPos = nil
        State.KataV2.BringMobList = nil
        local idx = State.KataV2[idxKey] or 1
        if idx > #hubs then idx = 1 end
        local hubPos = hubs[idx]
        State.MoveTargetPos = hubPos + Vector3.new(0, 12, 0)
        pcall(function() LocalPlayer:RequestStreamAroundAsync(hubPos) end)
        local dHub = (root.Position - hubPos).Magnitude
        if updateStatusUI then
            updateStatusUI(string.format("%s (tìm bãi %d/%d - %dm)...", statusPrefix, idx, #hubs, math.floor(dHub)), Color3.fromRGB(88, 166, 255))
        end
        if dHub <= 90 then
            if not State.KataV2[clockKey] then
                State.KataV2[clockKey] = os.clock()
            elseif (os.clock() - State.KataV2[clockKey]) >= 1.5 then
                State.KataV2[clockKey] = nil
                State.KataV2[idxKey] = (idx % #hubs) + 1
            end
        else
            State.KataV2[clockKey] = nil
        end
    end
end

function State.KataV2.resetOnDisable()
    State.KataV2.BringPos = nil
    State.KataV2.BringMobList = nil
    State.KataV2.PortalTouchedClock = nil
    State.KataV2.PortalEntryStartPos = nil
    State.KataV2.LastSummonCallClock = 0
    State.KataV2.LastProgressCheckClock = 0
    State.KataV2.BossMissingSince = nil
    State.KataV2.CacaoStatus = "Đã tạm dừng"
    State.KataV2.FightStatus = "Đã tạm dừng"
    if updateKataUI then pcall(updateKataUI) end
end

function State.KataV2.step()
    if CurrentSea ~= 3 then
        State.MoveTargetPos = nil
        State.KataV2.CacaoStatus = "Cần ở Sea 3"
        if updateStatusUI then
            updateStatusUI("⚠️ Auto Kata V2 chỉ hoạt động ở Sea 3!", Color3.fromRGB(250, 204, 96))
        end
        if updateKataUI then pcall(updateKataUI) end
        return
    end

    local root, hum = getCharacterRoot()
    if not root or not hum then
        State.MoveTargetPos = nil
        if updateKataUI then pcall(updateKataUI) end
        return
    end

    State.KataV2.syncInventory(false)
    State.KataV2.syncCakeProgress(false)

    local boss, bRoot, bHum, bossInWs, bossIsDead = State.KataV2.findKataV2Boss()
    local portalPart, portalState = State.KataV2.getMirrorPortal()
    if portalState == "OPEN" then
        State.KataV2.PortalStatus = "Cổng Gương đang mở"
    elseif portalState == "CLOSED" then
        State.KataV2.PortalStatus = "Cổng Gương đang đóng"
    else
        State.KataV2.PortalStatus = "Trạng thái cổng chưa xác định"
    end

    if boss and bRoot and not bossIsDead and (State.KataV2.Phase == "SUMMON_KATA" or State.KataV2.Phase == "ENTER_PORTAL" or State.KataV2.Phase == "FIGHT_KATA_V2" or State.KataV2.Phase == "CHECK_CUP") then
        State.KataV2.SummonAttempts = 0
        State.KataV2.SummonFailedLimit = false
        local dBoss = (root.Position - bRoot.Position).Magnitude
        if not bossInWs or State.KataV2.NeedsPortalEntry or dBoss > 420 then
            State.KataV2.Phase = "ENTER_PORTAL"
        else
            State.KataV2.Phase = "FIGHT_KATA_V2"
        end
    end

    local phase = State.KataV2.Phase
    if phase ~= "FARM_CACAO" and phase ~= "FARM_500_ENEMIES" then
        State.KataV2.BringPos = nil
        State.KataV2.BringMobList = nil
    end

    if phase == "CHECK_CACAO" then
        if not State.KataV2.InventorySynced then
            State.KataV2.syncInventory(true)
        end
        if State.KataV2.HasSweetChalice then
            State.KataV2.CacaoStatus = "Đã có Sweet Chalice -> Bỏ qua farm"
            State.KataV2.Phase = "CHECK_CUP"
        elseif State.KataV2.CocoaCount ~= nil and State.KataV2.CocoaCount >= 10 then
            if State.KataV2.HasGodsChalice then
                State.KataV2.CacaoStatus = "Đủ 10/10 bột & God's Chalice -> Đi đổi Cup"
                State.KataV2.Phase = "EXCHANGE_CUP"
            else
                State.KataV2.CacaoStatus = "Đủ 10/10 bột nhưng thiếu God's Chalice"
                State.KataV2.Phase = "WAIT_FOR_GODS_CHALICE"
            end
        elseif State.KataV2.CocoaCount ~= nil then
            State.KataV2.CacaoStatus = string.format("Thiếu %d bột -> Đang farm", 10 - State.KataV2.CocoaCount)
            State.KataV2.Phase = "FARM_CACAO"
        else
            State.KataV2.CacaoStatus = "Đang đồng bộ Inventory..."
            if (State.KataV2.InventoryFailStreak or 0) >= 2 then
                State.KataV2.Phase = "FARM_CACAO"
            end
        end

    elseif phase == "FARM_CACAO" then
        if State.KataV2.HasSweetChalice then
            State.MoveTargetPos = nil
            State.KataV2.CacaoStatus = "Đã có Sweet Chalice"
            State.KataV2.Phase = "CHECK_CUP"
        elseif State.KataV2.CocoaCount ~= nil and State.KataV2.CocoaCount >= 10 then
            State.MoveTargetPos = nil
            if State.KataV2.HasGodsChalice then
                State.KataV2.CacaoStatus = "Đủ 10/10 bột -> Tới Sweet Crafter"
                State.KataV2.Phase = "EXCHANGE_CUP"
            else
                State.KataV2.CacaoStatus = "Đủ 10/10 bột -> Chờ God's Chalice"
                State.KataV2.Phase = "WAIT_FOR_GODS_CHALICE"
            end
        else
            local cocoaVal = State.KataV2.CocoaCount
            local prefixTxt
            if cocoaVal ~= nil then
                State.KataV2.CacaoStatus = string.format("Đang farm thêm %d bột", 10 - cocoaVal)
                prefixTxt = string.format("🍫 Farm Bột Cacao (%d/10)", cocoaVal)
            else
                State.KataV2.CacaoStatus = "Đang farm (chờ đồng bộ số bột)"
                prefixTxt = "🍫 Farm Bột Cacao (Chưa xác định)"
            end
            State.KataV2.patrolAndAttack(
                State.KataV2.CocoaMobs,
                State.KataV2.CocoaHubs,
                "CocoaPatrolIdx",
                "CocoaPatrolClock",
                prefixTxt
            )
        end

    elseif phase == "WAIT_FOR_GODS_CHALICE" then
        State.MoveTargetPos = nil
        removeAntiFall()
        if State.KataV2.HasSweetChalice then
            State.KataV2.CacaoStatus = "Đã có Sweet Chalice"
            State.KataV2.Phase = "CHECK_CUP"
        elseif State.KataV2.CocoaCount ~= nil and State.KataV2.CocoaCount < 10 then
            State.KataV2.CacaoStatus = "Thiếu Bột Cacao -> Quay lại farm"
            State.KataV2.Phase = "FARM_CACAO"
        elseif State.KataV2.HasGodsChalice then
            State.KataV2.CacaoStatus = "Đã đủ 10 Bột + God's Chalice -> Tới đổi Cup"
            State.KataV2.Phase = "EXCHANGE_CUP"
        else
            State.KataV2.CacaoStatus = "Đủ 10/10 bột, thiếu God's Chalice (đang chờ)"
            if updateStatusUI then
                updateStatusUI("⏳ Đủ 10/10 Bột Cacao nhưng thiếu God's Chalice!", Color3.fromRGB(250, 204, 96))
            end
        end

    elseif phase == "EXCHANGE_CUP" then
        if State.KataV2.HasSweetChalice then
            State.MoveTargetPos = nil
            State.KataV2.CacaoStatus = "Xác nhận đã có Sweet Chalice!"
            State.KataV2.Phase = "CHECK_CUP"
        elseif State.KataV2.CocoaCount ~= nil and State.KataV2.CocoaCount < 10 then
            State.MoveTargetPos = nil
            State.KataV2.CacaoStatus = "Chưa đủ 10 bột -> Quay lại farm"
            State.KataV2.Phase = "FARM_CACAO"
        elseif not State.KataV2.HasGodsChalice then
            State.MoveTargetPos = nil
            State.KataV2.CacaoStatus = "Thiếu God's Chalice -> Dừng đổi"
            State.KataV2.Phase = "WAIT_FOR_GODS_CHALICE"
        else
            local npc, nRoot = State.KataV2.findSweetCrafterNpc()
            if npc and nRoot then
                local dNpc = (root.Position - nRoot.Position).Magnitude
                if dNpc <= 18 then
                    State.MoveTargetPos = nil
                    removeAntiFall()
                    State.KataV2.CacaoStatus = "Đã tới Sweet Crafter — hãy đối thoại thủ công đổi Cup"
                    if updateStatusUI then
                        updateStatusUI("🍬 Đã tới Sweet Crafter — hãy bấm đối thoại thủ công đổi Sweet Chalice!", Color3.fromRGB(250, 204, 96))
                    end
                else
                    State.MoveTargetPos = nRoot.Position + Vector3.new(0, 2, 0)
                    State.KataV2.CacaoStatus = string.format("Đang tới Sweet Crafter (%dm)", math.floor(dNpc))
                    if updateStatusUI then
                        updateStatusUI(string.format("🍬 Đang tới Sweet Crafter (%dm)...", math.floor(dNpc)), Color3.fromRGB(250, 204, 96))
                    end
                end
            else
                -- Không thấy NPC Sweet Crafter trong Workspace.NPCs
                local chocoZone = Vector3.new(233, 35, -12200)
                local dZone = (root.Position - chocoZone).Magnitude
                pcall(function() LocalPlayer:RequestStreamAroundAsync(chocoZone) end)
                if dZone > 180 then
                    State.MoveTargetPos = chocoZone + Vector3.new(0, 12, 0)
                    State.KataV2.CacaoStatus = string.format("Đang tới Chocolate Land tìm NPC (%dm)", math.floor(dZone))
                    if updateStatusUI then
                        updateStatusUI(string.format("🔍 Chưa thấy Sweet Crafter — tới Chocolate Land (%dm)...", math.floor(dZone)), Color3.fromRGB(250, 204, 96))
                    end
                else
                    State.MoveTargetPos = nil
                    removeAntiFall()
                    State.KataV2.CacaoStatus = "Không tìm thấy NPC Sweet Crafter (chờ người chơi)"
                    if updateStatusUI then
                        updateStatusUI("⚠️ Không tìm thấy NPC Sweet Crafter — hãy kiểm tra & đối thoại thủ công", Color3.fromRGB(220, 76, 98))
                    end
                end
            end
        end

    elseif phase == "CHECK_CUP" then
        State.KataV2.syncInventory(true)
        if not State.KataV2.HasSweetChalice then
            State.KataV2.Phase = "CHECK_CACAO"
        else
            State.KataV2.syncCakeProgress(true)
            if boss and bRoot and not bossIsDead then
                State.KataV2.Phase = "ENTER_PORTAL"
            elseif portalState == "OPEN" then
                State.KataV2.Phase = "ENTER_PORTAL"
            elseif State.KataV2.ProgressVerified and State.KataV2.RemainingMobs ~= nil and State.KataV2.RemainingMobs <= 0 then
                State.KataV2.Phase = "SUMMON_KATA"
            else
                State.KataV2.Phase = "FARM_500_ENEMIES"
            end
        end

    elseif phase == "FARM_500_ENEMIES" then
        if not State.KataV2.HasSweetChalice then
            State.MoveTargetPos = nil
            State.KataV2.Phase = "CHECK_CACAO"
        else
            State.KataV2.syncCakeProgress(false)
            if State.KataV2.ProgressVerified and State.KataV2.RemainingMobs ~= nil and State.KataV2.RemainingMobs <= 0 then
                State.MoveTargetPos = nil
                State.KataV2.SummonAttempts = 0
                State.KataV2.SummonFailedLimit = false
                State.KataV2.SummonStatus = "Đủ 500/500 quái -> Chuẩn bị triệu hồi"
                State.KataV2.Phase = "SUMMON_KATA"
            else
                local killVal = State.KataV2.KilledMobs
                if State.KataV2.ProgressSyncError then
                    State.KataV2.SummonStatus = "Lỗi đồng bộ: " .. tostring(State.KataV2.ProgressSyncError)
                elseif killVal ~= nil then
                    State.KataV2.SummonStatus = string.format("Đang tích quái (%d/500)", killVal)
                else
                    State.KataV2.SummonStatus = "Đang đồng bộ tiến trình quái..."
                end
                local mobPrefix = (killVal ~= nil)
                    and string.format("🍰 Farm 500 Quái (%d/500)", killVal)
                    or "🍰 Farm 500 Quái (Chưa xác định)"
                State.KataV2.patrolAndAttack(
                    State.KataV2.CakeMobs,
                    State.KataV2.CakeHubs,
                    "CakePatrolIdx",
                    "CakePatrolClock",
                    mobPrefix
                )
            end
        end

    elseif phase == "SUMMON_KATA" then
        State.KataV2.syncCakeProgress(false)
        if not State.KataV2.HasSweetChalice then
            State.KataV2.SummonStatus = "Mất Sweet Chalice -> Kiểm tra lại"
            State.KataV2.Phase = "CHECK_CACAO"
        elseif State.KataV2.ProgressVerified and State.KataV2.RemainingMobs ~= nil and State.KataV2.RemainingMobs > 0 then
            State.KataV2.SummonStatus = "Chưa đủ 500 quái"
            State.KataV2.Phase = "FARM_500_ENEMIES"
        elseif boss and bRoot and not bossIsDead then
            State.KataV2.SummonAttempts = 0
            State.KataV2.SummonFailedLimit = false
            State.KataV2.SummonStatus = "Xác nhận Boss đã xuất hiện!"
            State.KataV2.Phase = "ENTER_PORTAL"
        elseif portalState == "OPEN" then
            State.KataV2.SummonAttempts = 0
            State.KataV2.SummonFailedLimit = false
            State.KataV2.SummonStatus = "Xác nhận Cổng Gương đã mở!"
            State.KataV2.Phase = "ENTER_PORTAL"
        elseif State.KataV2.SummonFailedLimit then
            State.MoveTargetPos = nil
            removeAntiFall()
            State.KataV2.SummonStatus = string.format("Đã thử %d/%d lần chưa mở cổng — chờ người chơi", State.KataV2.SummonAttempts, State.KataV2.MaxSummonAttempts)
            if updateStatusUI then
                updateStatusUI("⚠️ Hết lượt thử triệu hồi Kata V2 — hãy kiểm tra thủ công!", Color3.fromRGB(220, 76, 98))
            end
        else
            local summonPos = Vector3.new(-2091.91, 70.01, -12142.84)
            local dSum = (root.Position - summonPos).Magnitude
            State.MoveTargetPos = summonPos + Vector3.new(0, 3, 0)
            if dSum <= 80 then
                local backoff = 4.0 + ((State.KataV2.SummonAttempts or 0) * 2.0)
                if (os.clock() - (State.KataV2.LastSummonCallClock or 0)) >= backoff then
                    local commF = State.KataV2.getCommF()
                    if not commF then
                        State.KataV2.SummonStatus = "Lỗi: Không tìm thấy Remote CommF_"
                    else
                        local cupTool = State.KataV2.hasToolByName({ "sweet chalice" })
                        if cupTool and cupTool.Parent ~= LocalPlayer.Character then
                            pcall(function() hum:EquipTool(cupTool) end)
                            task.wait(0.15)
                        end
                        State.KataV2.LastSummonCallClock = os.clock()
                        local okCall, callRes = pcall(function()
                            return commF:InvokeServer("CakePrinceSpawner")
                        end)
                        if okCall then
                            State.KataV2.SummonAttempts = (State.KataV2.SummonAttempts or 0) + 1
                            State.KataV2.SummonStatus = string.format("Đã gửi triệu hồi (%d/%d) — chờ cổng mở...", State.KataV2.SummonAttempts, State.KataV2.MaxSummonAttempts)
                            if updateStatusUI then
                                updateStatusUI("🔔 Đang dùng Sweet Chalice triệu hồi Kata V2...", Color3.fromRGB(250, 204, 96))
                            end
                            if State.KataV2.SummonAttempts >= State.KataV2.MaxSummonAttempts then
                                State.KataV2.SummonFailedLimit = true
                            end
                        else
                            State.KataV2.SummonStatus = "Lỗi gọi Remote triệu hồi: " .. tostring(callRes)
                        end
                    end
                end
            else
                State.KataV2.SummonStatus = string.format("Đang tới bệ triệu hồi (%dm)", math.floor(dSum))
            end
        end

    elseif phase == "ENTER_PORTAL" then
        -- Chỉ xác nhận đã vào phòng Boss khi thực sự thấy Boss gần hoặc nhân vật đã dịch chuyển rõ rệt sau khi chạm cổng
        local enteredConfirmed = false
        if boss and bRoot and not bossIsDead and bossInWs and (root.Position - bRoot.Position).Magnitude <= 420 then
            enteredConfirmed = true
        elseif State.KataV2.PortalEntryStartPos and (root.Position - State.KataV2.PortalEntryStartPos).Magnitude >= 80 then
            enteredConfirmed = true
        end

        if enteredConfirmed then
            State.KataV2.NeedsPortalEntry = false
            State.KataV2.PortalTouchedClock = nil
            State.KataV2.PortalEntryStartPos = nil
            State.KataV2.BossSeenInFight = (boss ~= nil and bossInWs)
            State.KataV2.BossDeadEvidence = false
            State.KataV2.BossMissingSince = nil
            State.KataV2.PortalStatus = "Xác nhận đã vào phòng Boss!"
            State.KataV2.Phase = "FIGHT_KATA_V2"
        elseif portalPart and portalState == "OPEN" then
            local dPort = (root.Position - portalPart.Position).Magnitude
            State.MoveTargetPos = portalPart.Position
            if dPort <= 20 then
                if not State.KataV2.PortalEntryStartPos then
                    State.KataV2.PortalEntryStartPos = root.Position
                end
                if firetouchinterest then
                    pcall(firetouchinterest, root, portalPart, 0)
                    pcall(firetouchinterest, root, portalPart, 1)
                end
                State.KataV2.PortalStatus = "Đã chạm cổng — đang chờ xác nhận vào phòng..."
                if updateStatusUI then
                    updateStatusUI("🌀 Đã chạm Cổng Gương, đang chờ chuyển phòng...", Color3.fromRGB(255, 195, 90))
                end
            else
                State.KataV2.PortalEntryStartPos = nil
                State.KataV2.PortalStatus = string.format("Đang bay vào Cổng Gương (%dm)", math.floor(dPort))
                if updateStatusUI then
                    updateStatusUI("🌀 Đang vào Cổng Gương đánh Kata V2...", Color3.fromRGB(255, 195, 90))
                end
            end
        elseif portalState == "CLOSED" then
            State.MoveTargetPos = nil
            State.KataV2.PortalStatus = "Cổng Gương đang đóng — chờ mở"
        else
            State.MoveTargetPos = nil
            State.KataV2.PortalStatus = "Trạng thái Cổng Gương chưa xác định"
        end

    elseif phase == "FIGHT_KATA_V2" then
        if boss and bRoot and not bossIsDead then
            State.KataV2.BossSeenInFight = true
            State.KataV2.BossMissingSince = nil
            local dBoss = (root.Position - bRoot.Position).Magnitude
            if not bossInWs or dBoss > 420 then
                State.KataV2.NeedsPortalEntry = true
                State.KataV2.FightStatus = "Ra ngoài phòng -> Vào lại cổng"
                State.KataV2.Phase = "ENTER_PORTAL"
            else
                State.CastleSystem.ensureBusoHaki()
                State.MoveTargetPos = bRoot.Position + Vector3.new(0, 16, 0)
                local hpText = (bHum and bHum.Health) and tostring(math.floor(bHum.Health)) or "?"
                State.KataV2.FightStatus = string.format("Đang đánh %s [HP: %s]", tostring(boss.Name), hpText)
                if updateStatusUI then
                    updateStatusUI("👑 " .. State.KataV2.FightStatus, Color3.fromRGB(220, 76, 98))
                end
                if dBoss <= 75 then
                    State.CastleSystem.attackBoss(boss, bRoot)
                end
            end
        elseif bossIsDead then
            State.MoveTargetPos = nil
            removeAntiFall()
            State.KataV2.BossDeadEvidence = true
            State.KataV2.FightStatus = "Xác nhận Kata V2 đã bị hạ (HP <= 0)!"
            State.KataV2.Phase = "COMPLETED"
        else
            State.MoveTargetPos = nil
            if not State.KataV2.BossMissingSince then
                State.KataV2.BossMissingSince = os.clock()
            end
            local missingElapsed = os.clock() - State.KataV2.BossMissingSince
            if not State.KataV2.BossSeenInFight then
                if portalState == "OPEN" and missingElapsed >= 6.0 then
                    State.KataV2.NeedsPortalEntry = true
                    State.KataV2.BossMissingSince = nil
                    State.KataV2.FightStatus = "Chưa thấy Boss -> Thử vào lại cổng"
                    State.KataV2.Phase = "ENTER_PORTAL"
                else
                    State.KataV2.FightStatus = string.format("Đang chờ tải Boss Kata V2 (%.1fs)...", missingElapsed)
                end
            else
                if portalState == "OPEN" and missingElapsed >= 4.0 then
                    State.KataV2.NeedsPortalEntry = true
                    State.KataV2.BossMissingSince = nil
                    State.KataV2.FightStatus = "Mất dấu Boss (cổng vẫn mở) -> Vào lại cổng"
                    State.KataV2.Phase = "ENTER_PORTAL"
                elseif missingElapsed >= 6.0 and portalState == "CLOSED" then
                    -- Chỉ đánh dấu hoàn thành nếu có BossDeadEvidence; nếu không thì báo chưa xác minh
                    removeAntiFall()
                    if State.KataV2.BossDeadEvidence then
                        State.KataV2.FightStatus = "Xác nhận đã hạ Kata V2!"
                        State.KataV2.Phase = "COMPLETED"
                    else
                        State.KataV2.FightStatus = "Chưa xác minh Boss đã chết (mất model & cổng đóng)"
                        State.KataV2.Phase = "COMPLETED"
                    end
                else
                    State.KataV2.FightStatus = string.format("Đang kiểm tra trạng thái Boss (%.1fs)...", missingElapsed)
                end
            end
        end

    elseif phase == "COMPLETED" then
        State.MoveTargetPos = nil
        removeAntiFall()
        if State.KataV2.BossDeadEvidence then
            State.KataV2.FightStatus = "Hoàn thành hạ Kata V2 (đã xác nhận HP <= 0)!"
            if updateStatusUI then
                updateStatusUI("🎉 Đã hoàn thành tiêu diệt Kata V2!", Color3.fromRGB(82, 226, 154))
            end
        else
            State.KataV2.FightStatus = "Kết thúc chưa xác minh (không thấy bằng chứng HP <= 0)"
            if updateStatusUI then
                updateStatusUI("⚠️ Boss & Cổng đã đóng nhưng chưa xác minh được kết quả hạ Boss", Color3.fromRGB(250, 204, 96))
            end
        end
    end

    if updateKataUI then pcall(updateKataUI) end
end


-- Gom quái (Bring Mob) tối ưu chống lag/khựng (10Hz thay vì 60Hz, không phóng to RootPart 60x60x60)
State.KataV2.LastBringClock = 0
State.KataV2.LastSimRadiusClock = 0
table.insert(State.Connections, RunService.Heartbeat:Connect(function()
    if not State.Running or State.IsHopping or not Config.AutoKataV2 or not Config.BringMob then
        return
    end
    local bringCf = State.KataV2.BringPos
    local mobList = State.KataV2.BringMobList
    if not bringCf or not mobList then return end

    local now = os.clock()
    if (now - (State.KataV2.LastBringClock or 0)) < 0.10 then
        return
    end
    State.KataV2.LastBringClock = now

    if (now - (State.KataV2.LastSimRadiusClock or 0)) >= 1.0 then
        State.KataV2.LastSimRadiusClock = now
        pcall(function()
            if sethiddenproperty then
                sethiddenproperty(LocalPlayer, "SimulationRadius", 1000000)
            end
        end)
    end

    local enemies = workspace:FindFirstChild("Enemies")
    if not enemies then return end

    for _, mob in ipairs(enemies:GetChildren()) do
        if mob:IsA("Model") then
            local mName = tostring(mob.Name or "")
            local low = string.lower(mName)
            if not string.find(low, "dough king", 1, true) and not string.find(low, "cake prince", 1, true) and not string.find(low, "rip_indra", 1, true) then
                local matched = false
                for _, target in ipairs(mobList) do
                    if string.find(mName, target, 1, true) then
                        matched = true
                        break
                    end
                end
                if matched then
                    local mRoot = mob:FindFirstChild("HumanoidRootPart")
                    local mHum = mob:FindFirstChildOfClass("Humanoid")
                    local mHead = mob:FindFirstChild("Head")
                    if mRoot and mHum and mHum.Health > 0 and (not mHead or (mHead.Transparency or 0) < 0.99) then
                        local d = (mRoot.Position - bringCf.Position).Magnitude
                        if d <= 260 then
                            pcall(function()
                                if d > 4 then
                                    mRoot.CFrame = bringCf
                                end
                                mRoot.CanCollide = false
                                mRoot.AssemblyLinearVelocity = Vector3.zero
                                mRoot.AssemblyAngularVelocity = Vector3.zero
                                if mHum.WalkSpeed ~= 0 then mHum.WalkSpeed = 0 end
                                if mHum.JumpPower ~= 0 then mHum.JumpPower = 0 end
                            end)
                        end
                    end
                end
            end
        end
    end
end))

-- Cập nhật tức thì khi có thông báo nhặt vật phẩm từ Server (CommE)
pcall(function()
    local rem = ReplicatedStorage:FindFirstChild("Remotes")
    local commE = rem and rem:FindFirstChild("CommE")
    if commE and commE.OnClientEvent then
        table.insert(State.Connections, commE.OnClientEvent:Connect(function(method, arg1)
            if not Config.AutoKataV2 then return end
            if method == "ItemChanged" or method == "ItemAdded" or method == "ItemUpdated" or method == "UpdateInventory" or method == "InventoryChanged" then
                State.KataV2.LastInventoryClock = math.min(State.KataV2.LastInventoryClock or 0, os.clock() - 1.5)
                State.KataV2.InventoryBackoffUntil = 0
                State.KataV2.InventoryFailStreak = 0
            elseif method == "Notify" and type(arg1) == "string" then
                if State.KataV2.classifyItemName(arg1) then
                    State.KataV2.LastInventoryClock = math.min(State.KataV2.LastInventoryClock or 0, os.clock() - 1.5)
                    State.KataV2.InventoryBackoffUntil = 0
                end
            end
        end))
    end
end)

-- ============================================================================
-- 5. VÒNG LẶP CHÍNH NHẶT RƯƠNG & KIỂM TRA ĐỦ SỐ LƯỢNG -> HOP
-- ============================================================================
task.spawn(function()
    while State.Running do
        task.wait(0.12)
        if Config.AutoSelectTeam then
            ensureSelectedTeam(false)
        end

        local handledCastleTask = false
        if not State.IsHopping then
            if Config.AutoKataV2 then
                local okK, errK
                if xpcall and debug and debug.traceback then
                    okK, errK = xpcall(State.KataV2.step, function(e)
                        return tostring(e) .. " | " .. tostring(debug.traceback("", 2)):gsub("%s+", " "):sub(1, 120)
                    end)
                else
                    okK, errK = pcall(State.KataV2.step)
                end
                if not okK then
                    local errMsg = tostring(errK)
                    if State.KataV2.LastStepError ~= errMsg then
                        State.KataV2.LastStepError = errMsg
                        State.KataV2.LastStepErrorTrace = errMsg:sub(1, 90)
                        warn(string.format("[Ronova Hub][State.KataV2.step | Phase=%s | Cocoa=%s | Rem=%s] Lỗi: %s",
                            tostring(State.KataV2.Phase),
                            tostring(State.KataV2.CocoaCount),
                            tostring(State.KataV2.RemainingMobs),
                            errMsg))
                    end
                    State.KataV2.FightStatus = "Lỗi [" .. tostring(State.KataV2.Phase) .. "]: " .. errMsg:sub(1, 40)
                    if updateKataUI then pcall(updateKataUI) end
                else
                    State.KataV2.LastStepError = nil
                    State.KataV2.LastStepErrorTrace = nil
                end
                handledCastleTask = true
            end
            if not handledCastleTask and Config.AutoLegendaryHakiPlates then
                local okH, busyH = pcall(State.CastleSystem.stepLegendaryHakiPlates)
                if okH and busyH then
                    handledCastleTask = true
                end
            end
            if not handledCastleTask and Config.AutoSummonAndFightIndra then
                local okI, busyI = pcall(State.CastleSystem.stepSummonAndFightIndra)
                if okI and busyI then
                    handledCastleTask = true
                end
            end
        end

        if handledCastleTask then
            State.LastMoveOwner = "CastleTask"
        end

        if not handledCastleTask and Config.Enabled and not State.IsHopping then
            if State.LastMoveOwner == "CastleTask" then
                State.LastMoveOwner = "Chest"
                State.CurrentChestObj = nil
                State.CurrentChestPart = nil
                State.CurrentChestTouched = false
                State.PatrolOrder = nil
                State.PatrolIslandIdx = 1
                State.PatrolSubIdx = 1
                State.PatrolArrivedClock = nil
                State.PatrolBestDist = math.huge
                State.PatrolLastProgressClock = nil
                State.ChestDebug.TargetChangeReason = "Chuyển quyền từ CastleTask -> Auto Chest (reset mốc gần nhất)"
            end
            -- 1. Kiểm tra Cup / Key Râu Đen liên tục
            if Config.StopOnSpecialItem then
                local spLabel, spRaw = checkSpecialItemInInventory()
                if spLabel then
                    triggerStopOnSpecialItem(spLabel, spRaw)
                    continue
                end
            end

            -- 2. Kiểm tra đã nhặt đủ số lượng rương để Hop chưa
            if State.CollectedInServer >= Config.TargetChestsBeforeHop then
                hopServer(string.format("Đã nhặt đủ %d/%d rương", State.CollectedInServer, Config.TargetChestsBeforeHop))
                continue
            end

            -- 3. Giữ khóa mục tiêu rương hiện tại nếu vẫn hợp lệ; tránh đảo hướng liên tục giữa rương và waypoint
            local root = getCharacterRoot()
            if not root then
                State.MoveTargetPos = nil
                State.CurrentChestObj = nil
                State.CurrentChestPart = nil
                State.NoChestSince = nil
                if updateStatusUI then
                    updateStatusUI("⏳ Đang chờ nhân vật vào bản đồ...", Color3.fromRGB(88, 166, 255))
                end
                continue
            end

            local dbg = State.ChestDebug
            local function confirmChestCollected(obj, part, reason)
                if not obj or State.VisitedChests[obj] then return false end
                local beforeSrv = State.CollectedInServer or 0
                State.VisitedChests[obj] = true
                if State.PendingChestVerify then
                    State.PendingChestVerify[obj] = nil
                end
                if State.ChestBlacklistUntil then
                    State.ChestBlacklistUntil[obj] = nil
                end
                State.CollectedInServer = beforeSrv + 1
                State.TotalCollected = (State.TotalCollected or 0) + 1
                dbg.BeforeCount = beforeSrv
                dbg.AfterCount = State.CollectedInServer
                dbg.ConfirmReason = tostring(reason or "Xác nhận đã nhặt")
                dbg.InteractState = "Đã nhặt thành công"
                dbg.LastStatsUpdateClock = os.clock()
                if updateStatsUI then pcall(updateStatsUI) end
                if State.CurrentChestObj == obj then
                    State.CurrentChestObj = nil
                    State.CurrentChestPart = nil
                    State.CurrentChestTouched = false
                    State.ChestTargetSince = nil
                    State.ChestBestDist = math.huge
                    State.ChestLastProgressClock = nil
                    State.ChestInteractAttempts = 0
                end
                return true
            end

            -- 3A. Quét lại danh sách rương đang chờ xác nhận từ server (xử lý độ trễ replication, chống đếm thiếu/trùng)
            if State.PendingChestVerify then
                local nowV = os.clock()
                local toClear = {}
                for pObj, meta in pairs(State.PendingChestVerify) do
                    if not pObj or State.VisitedChests[pObj] then
                        table.insert(toClear, pObj)
                    else
                        local pPart = meta and meta.Part
                        local okOpened, isOpened = pcall(function()
                            return pObj:GetAttribute("IsOpened") == true
                                or pObj:GetAttribute("IsDisabled") == true
                                or (pObj:FindFirstChild("IsOpened") and pObj.IsOpened.Value == true)
                                or (pObj:FindFirstChild("IsDisabled") and pObj.IsDisabled.Value == true)
                        end)
                        local hasTouchNow = (pObj.Parent ~= nil) and (pObj:FindFirstChildWhichIsA("TouchTransmitter", true) ~= nil)
                        local lostTouch = (meta and meta.HadTouch == true) and (not hasTouchNow)
                        local isGoneOrOpened = (pObj.Parent == nil) or (pPart and pPart.Parent == nil) or (okOpened and isOpened) or lostTouch
                        if isGoneOrOpened then
                            confirmChestCollected(pObj, pPart, "Server đồng bộ rương đã mở/biến mất")
                        elseif meta and meta.TouchedAt and (nowV - meta.TouchedAt) > 3.5 then
                            table.insert(toClear, pObj)
                        end
                    end
                end
                for _, cObj in ipairs(toClear) do
                    State.PendingChestVerify[cObj] = nil
                end
            end

            local chestObj, chestPart, dist = nil, nil, math.huge

            if State.CurrentChestObj then
                local lockedObj = State.CurrentChestObj
                local lockedOldPart = State.CurrentChestPart
                local okValid, lockedPart = isChestValid(lockedObj)
                if okValid and lockedPart then
                    chestObj = lockedObj
                    chestPart = lockedPart
                    dist = (lockedPart.Position - root.Position).Magnitude
                    if dist <= 26 then
                        State.CurrentChestTouched = true
                        State.PendingChestVerify[lockedObj] = State.PendingChestVerify[lockedObj] or {
                            Part = lockedPart,
                            TouchedAt = os.clock(),
                            HadTouch = (lockedObj:FindFirstChildWhichIsA("TouchTransmitter", true) ~= nil)
                        }
                    end
                else
                    -- Nếu nhân vật đã tiếp cận/chạm rương này mà rương biến mất giữa 2 tick -> GHI NHẬN NGAY +1!
                    if State.CurrentChestTouched or (State.PendingChestVerify and State.PendingChestVerify[lockedObj]) then
                        confirmChestCollected(lockedObj, lockedOldPart, "Rương biến mất sau khi tiếp cận/chạm")
                    else
                        dbg.CancelReason = "Mục tiêu rương cũ không còn hợp lệ (chưa tiếp cận)"
                        State.CurrentChestObj = nil
                        State.CurrentChestPart = nil
                        State.CurrentChestTouched = false
                        State.ChestTargetSince = nil
                        State.ChestBestDist = math.huge
                        State.ChestLastProgressClock = nil
                        State.ChestInteractAttempts = 0
                    end
                end
            end

            if not chestObj then
                local okScan, foundObj, foundPart, foundDist = pcall(findNearestChest)
                if okScan and foundObj and foundPart then
                    chestObj = foundObj
                    chestPart = foundPart
                    dist = foundDist
                    State.CurrentChestObj = chestObj
                    State.CurrentChestPart = chestPart
                    State.CurrentChestTouched = false
                    State.ChestTargetSince = os.clock()
                    State.ChestBestDist = dist
                    State.ChestLastProgressClock = os.clock()
                    State.ChestInteractAttempts = 0
                    dbg.Target = tostring(chestObj.Name)
                    dbg.CancelReason = "None"
                end
            end

            if chestObj and chestPart then
                State.NoChestSince = nil
                State.PatrolArrivedClock = nil
                dbg.Target = tostring(chestObj.Name)
                dbg.Dist = math.floor(dist)

                -- Phát hiện kẹt khi tiếp cận rương (không giảm khoảng cách trong 4.5s)
                if dist < (State.ChestBestDist - 6) then
                    State.ChestBestDist = dist
                    State.ChestLastProgressClock = os.clock()
                elseif dist > 22 and State.ChestLastProgressClock and (os.clock() - State.ChestLastProgressClock) >= 4.5 then
                    dbg.CancelReason = string.format("Kẹt đường tới %s (%.0fm)", tostring(chestObj.Name), dist)
                    State.ChestBlacklistUntil[chestObj] = os.clock() + 15.0
                    State.CurrentChestObj = nil
                    State.CurrentChestPart = nil
                    State.CurrentChestTouched = false
                    State.ChestTargetSince = nil
                    State.ChestBestDist = math.huge
                    State.ChestLastProgressClock = nil
                    State.ChestInteractAttempts = 0
                    continue
                end

                if not State.MoveTargetPos or (State.MoveTargetPos - chestPart.Position).Magnitude > 1.5 then
                    dbg.PrevTarget = tostring(dbg.Target or "None")
                    dbg.TargetType = "Chest"
                    dbg.TargetPos = string.format("%.0f, %.0f, %.0f", chestPart.Position.X, chestPart.Position.Y, chestPart.Position.Z)
                    dbg.TargetChangeReason = "Khóa mục tiêu rương hợp lệ"
                    State.MoveTargetPos = chestPart.Position
                    State.LastMoveOwner = "Chest"
                end
                dbg.NoProgressSec = State.ChestLastProgressClock and math.max(0, os.clock() - State.ChestLastProgressClock) or 0
                dbg.MoveState = string.format("Tiếp cận rương (%dm)", math.floor(dist))

                if updateStatusUI then
                    updateStatusUI(string.format("🪙 Đang nhặt %s (%dm)...", tostring(chestObj.Name), math.floor(dist)), Color3.fromRGB(82, 226, 154))
                end

                if dist <= 26 then
                    State.CurrentChestTouched = true
                    State.PendingChestVerify[chestObj] = {
                        Part = chestPart,
                        TouchedAt = os.clock(),
                        HadTouch = (chestObj:FindFirstChildWhichIsA("TouchTransmitter", true) ~= nil)
                    }
                    dbg.InteractState = string.format("Đang chạm thử lần %d", (State.ChestInteractAttempts or 0) + 1)
                    if firetouchinterest then
                        pcall(firetouchinterest, root, chestPart, 0)
                        pcall(firetouchinterest, root, chestPart, 1)
                    end

                    -- Kiểm tra nhanh nhiều nhịp (tối đa 6 lần x 0.08s = 0.48s) để cộng +1 & cập nhật UI NGAY khi server xác nhận
                    local confirmed = false
                    for _ = 1, 6 do
                        task.wait(0.08)
                        local stillValid = isChestValid(chestObj)
                        if (not stillValid) or (chestPart.Parent == nil) or (chestObj.Parent == nil) then
                            confirmChestCollected(chestObj, chestPart, "Xác nhận ngay sau khi chạm")
                            confirmed = true
                            break
                        end
                    end

                    if not confirmed then
                        State.ChestInteractAttempts = (State.ChestInteractAttempts or 0) + 1
                        dbg.ConfirmReason = string.format("Chưa biến mất sau lần %d (tiếp tục chờ)", State.ChestInteractAttempts)
                        if State.ChestInteractAttempts >= 4 then
                            dbg.CancelReason = "Không mở được sau 4 lần chạm (giữ chờ đồng bộ 3.5s)"
                            dbg.InteractState = "Chờ xác nhận trễ"
                            State.ChestBlacklistUntil[chestObj] = os.clock() + 15.0
                            State.CurrentChestObj = nil
                            State.CurrentChestPart = nil
                            State.CurrentChestTouched = false
                            State.ChestTargetSince = nil
                            State.ChestBestDist = math.huge
                            State.ChestLastProgressClock = nil
                            State.ChestInteractAttempts = 0
                        end
                    end
                else
                    dbg.InteractState = "Chưa tới tầm"
                end
            else
                -- Không có rương hợp lệ -> Tuần tra đảo theo thứ tự gần nhất (có các điểm quét phụ cho cụm Đảo Bánh)
                if not State.PatrolOrder then
                    State.PatrolOrder = buildNearestIslandOrder(root.Position)
                    State.PatrolIslandIdx = 1
                    State.PatrolSubIdx = 1
                end
                local patrolList = State.PatrolOrder
                if State.PatrolIslandIdx > #patrolList then
                    if Config.HopWhenNoChestLeft then
                        State.MoveTargetPos = nil
                        if not State.NoChestSince then
                            State.NoChestSince = os.clock()
                        end
                        local elapsed = os.clock() - State.NoChestSince
                        dbg.NextIslandReason = "Đã quét hết đảo -> chờ Hop"
                        if updateStatusUI then
                            updateStatusUI(string.format("🔍 Đã quét hết đảo (chờ %.1fs -> Hop)...", math.max(0, Config.EmptyChestTimeout - elapsed)), Color3.fromRGB(250, 204, 96))
                        end
                        if elapsed >= Config.EmptyChestTimeout then
                            State.NoChestSince = nil
                            State.PatrolOrder = nil
                            State.PatrolIslandIdx = 1
                            State.PatrolSubIdx = 1
                            hopServer("Đã quét hết các đảo, không còn rương")
                        end
                    else
                        State.PatrolOrder = nil
                        State.PatrolIslandIdx = 1
                        State.PatrolSubIdx = 1
                    end
                else
                    State.NoChestSince = nil
                    local wp = patrolList[State.PatrolIslandIdx]
                    local scanPos = wp.Pos
                    local subCount = (type(wp.SubPoints) == "table") and #wp.SubPoints or 0
                    if State.PatrolSubIdx > 1 and subCount > 0 and wp.SubPoints[State.PatrolSubIdx - 1] then
                        scanPos = wp.SubPoints[State.PatrolSubIdx - 1]
                    end
                    local dWp = (root.Position - scanPos).Magnitude
                    dbg.Island = wp.Name
                    dbg.TargetType = "Waypoint"
                    dbg.TargetPos = string.format("%.0f, %.0f, %.0f", scanPos.X, scanPos.Y, scanPos.Z)
                    dbg.Dist = math.floor(dWp)
                    dbg.MoveState = string.format("Tuần tra %s (%d/%d)", wp.Name, State.PatrolSubIdx, 1 + subCount)
                    if not State.MoveTargetPos or (State.MoveTargetPos - scanPos).Magnitude > 2.0 then
                        dbg.PrevTarget = tostring(dbg.Target or "None")
                        dbg.Target = wp.Name
                        dbg.TargetChangeReason = "Chuyển điểm tuần tra đảo"
                        State.MoveTargetPos = scanPos
                        State.LastMoveOwner = "Waypoint"
                        State.PatrolBestDist = dWp
                        State.PatrolLastProgressClock = os.clock()
                    end
                    requestStreamSafe(scanPos, 2.0, 350)

                    -- Theo dõi tiến độ di chuyển tới waypoint: tránh kẹt vô hạn trên đảo cao / nhiều tầng (Pháo Đài, Skylands, Hydra...)
                    if dWp < (State.PatrolBestDist - 8) then
                        State.PatrolBestDist = dWp
                        State.PatrolLastProgressClock = os.clock()
                    end
                    dbg.NoProgressSec = State.PatrolLastProgressClock and math.max(0, os.clock() - State.PatrolLastProgressClock) or 0

                    if updateStatusUI then
                        local prefix = (State.PatrolIslandIdx == 1) and "🏝️ Đang quét đảo hiện tại" or string.format("🗺️ Sang đảo khác [%d/%d]", State.PatrolIslandIdx, #patrolList)
                        local dbgSuffix = Config.DebugChest and string.format(" | %s %.1fs", dbg.TargetType, dbg.NoProgressSec) or ""
                        updateStatusUI(string.format("%s: %s [%d/%d] (%dm)%s", prefix, wp.Name, State.PatrolSubIdx, 1 + subCount, math.floor(dWp), dbgSuffix), Color3.fromRGB(88, 166, 255))
                    end
                    local stuckOnWp = (dWp > 110 and dbg.NoProgressSec >= 7.0)
                    if dWp <= 110 or stuckOnWp then
                        if stuckOnWp then
                            dbg.CancelReason = string.format("Kẹt đường tới waypoint %s (%.0fm)", wp.Name, dWp)
                        end
                        if not State.PatrolArrivedClock then
                            State.PatrolArrivedClock = os.clock()
                        elseif stuckOnWp or (os.clock() - State.PatrolArrivedClock) >= 2.8 then
                            State.PatrolArrivedClock = nil
                            State.PatrolBestDist = math.huge
                            State.PatrolLastProgressClock = nil
                            if State.PatrolSubIdx <= subCount then
                                State.PatrolSubIdx = State.PatrolSubIdx + 1
                                dbg.NextIslandReason = stuckOnWp and ("Bỏ qua điểm kẹt trên " .. wp.Name) or ("Chuyển điểm quét phụ trên " .. wp.Name)
                            else
                                State.PatrolSubIdx = 1
                                State.PatrolIslandIdx = State.PatrolIslandIdx + 1
                                dbg.NextIslandReason = stuckOnWp and ("Kẹt đường -> sang đảo sau " .. wp.Name) or ("Đã quét xong " .. wp.Name .. " (không còn rương)")
                            end
                        end
                    else
                        State.PatrolArrivedClock = nil
                    end
                end
            end
        elseif not handledCastleTask then
            State.MoveTargetPos = nil
            removeAntiFall()
        end
    end
end)

-- ============================================================================
-- 6. GIAO DIỆN ĐIỀU KHIỂN (DARK SLATE)
-- ============================================================================
local ScreenGui = Instance.new("ScreenGui")
ScreenGui.Name = "RonovaHub_GUI"
ScreenGui.ResetOnSpawn = false
ScreenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

local function mountGui(gui)
    if gethui then
        local ok = pcall(function() gui.Parent = gethui() end)
        if ok and gui.Parent then return end
    end
    if CoreGui then
        local ok = pcall(function() gui.Parent = CoreGui end)
        if ok and gui.Parent then return end
    end
    local pGui = LocalPlayer:FindFirstChildOfClass("PlayerGui") or LocalPlayer:WaitForChild("PlayerGui", 5)
    if pGui then pcall(function() gui.Parent = pGui end) end
end
mountGui(ScreenGui)

local RonovaAvatarFileName = "RonovaHub_Avatar_Circle.png"
local RonovaAvatarBase64 = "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"

local function decodeBase64(data)
    local b = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    local lookup = {}
    for i = 1, #b do
        lookup[string.byte(b, i)] = i - 1
    end
    data = string.gsub(data, "[^" .. b .. "=]", "")
    local out = {}
    local n = #data
    for i = 1, n, 4 do
        local c1 = lookup[string.byte(data, i)] or 0
        local c2 = lookup[string.byte(data, i + 1)] or 0
        local b3 = string.byte(data, i + 2)
        local b4 = string.byte(data, i + 3)
        local c3 = (b3 and b3 ~= 61) and (lookup[b3] or 0) or 0
        local c4 = (b4 and b4 ~= 61) and (lookup[b4] or 0) or 0
        local triple = c1 * 262144 + c2 * 4096 + c3 * 64 + c4
        local byte1 = math.floor(triple / 65536) % 256
        local byte2 = math.floor(triple / 256) % 256
        local byte3 = triple % 256
        if b3 == 61 then
            out[#out + 1] = string.char(byte1)
        elseif b4 == 61 then
            out[#out + 1] = string.char(byte1, byte2)
        else
            out[#out + 1] = string.char(byte1, byte2, byte3)
        end
    end
    return table.concat(out)
end

local function loadRonovaAvatarAsset()
    local assetUrl = ""
    pcall(function()
        local pngBytes = decodeBase64(RonovaAvatarBase64)
        if writefile then
            writefile(RonovaAvatarFileName, pngBytes)
        end
        local customAssetFn = getcustomasset or getsynasset
        if customAssetFn then
            local ok, res = pcall(customAssetFn, RonovaAvatarFileName)
            if ok and type(res) == "string" and #res > 0 then
                assetUrl = res
            end
        end
    end)
    return assetUrl
end

local function buildUI()
    local ronovaAvatarAsset = loadRonovaAvatarAsset()
    -- Bảng màu Dark Slate đồng bộ theo giao diện Maid Hub
    local C = {
        Bg          = Color3.fromRGB(11, 15, 23),
        Header      = Color3.fromRGB(13, 17, 26),
        TabBar      = Color3.fromRGB(14, 19, 29),
        Card        = Color3.fromRGB(17, 22, 34),
        Btn         = Color3.fromRGB(26, 34, 49),
        Border      = Color3.fromRGB(31, 41, 58),
        BorderFocus = Color3.fromRGB(56, 118, 214),
        Blue        = Color3.fromRGB(88, 166, 255),
        Green       = Color3.fromRGB(82, 226, 154),
        Gold        = Color3.fromRGB(250, 204, 96),
        Red         = Color3.fromRGB(220, 76, 98),
        White       = Color3.fromRGB(240, 245, 252),
        Muted       = Color3.fromRGB(132, 146, 168)
    }

    -- Khung cửa sổ chính kiểu Maid Hub (mặc định 620x420, bấm □ để thu gọn / mở rộng)
    local isWideMode = true
    local Main = Instance.new("Frame")
    Main.Name = "MainFrame"
    Main.Size = UDim2.new(0, 620, 0, 420)
    Main.Position = UDim2.new(0.5, -310, 0.5, -210)
    Main.BackgroundColor3 = C.Bg
    Main.BorderSizePixel = 0
    Main.ClipsDescendants = true
    Main.Visible = false
    Main.Parent = ScreenGui
    local autoOpenExecuted = false
    local userInteractedUI = false
    Instance.new("UICorner", Main).CornerRadius = UDim.new(0, 12)
    local st = Instance.new("UIStroke", Main)
    st.Color = C.Border
    st.Thickness = 1.3

    -- Header Bar kiểu Maid Hub
    local Top = Instance.new("Frame")
    Top.Name = "TopBar"
    Top.Size = UDim2.new(1, 0, 0, 40)
    Top.BackgroundColor3 = C.Header
    Top.BorderSizePixel = 0
    Top.Parent = Main

    -- Nút tròn Avatar Ronova nổi trên màn hình để bật/tắt UI (hỗ trợ kéo thả PC & Mobile)
    local FloatBtn = Instance.new("TextButton")
    FloatBtn.Name = "RonovaHubToggleButton"
    FloatBtn.Size = UDim2.new(0, 52, 0, 52)
    FloatBtn.Position = UDim2.new(0, 18, 0.44, 0)
    FloatBtn.BackgroundColor3 = C.Card
    FloatBtn.Text = (ronovaAvatarAsset ~= "" and "") or "R"
    FloatBtn.TextColor3 = C.Blue
    FloatBtn.TextSize = 20
    FloatBtn.Font = Enum.Font.GothamBold
    FloatBtn.ClipsDescendants = true
    FloatBtn.Parent = ScreenGui
    Instance.new("UICorner", FloatBtn).CornerRadius = UDim.new(1, 0)
    local FloatStroke = Instance.new("UIStroke", FloatBtn)
    FloatStroke.Color = C.Blue
    FloatStroke.Thickness = 2

    local FloatAvatar = Instance.new("ImageLabel")
    FloatAvatar.Name = "RonovaAvatarCircle"
    FloatAvatar.Size = UDim2.new(1, 0, 1, 0)
    FloatAvatar.BackgroundTransparency = 1
    FloatAvatar.Image = ronovaAvatarAsset
    FloatAvatar.Parent = FloatBtn
    Instance.new("UICorner", FloatAvatar).CornerRadius = UDim.new(1, 0)

    local TopAvatar = Instance.new("ImageLabel")
    TopAvatar.Name = "TopRonovaAvatar"
    TopAvatar.Size = UDim2.new(0, 24, 0, 24)
    TopAvatar.Position = UDim2.new(0, 14, 0.5, -12)
    TopAvatar.BackgroundColor3 = C.Card
    TopAvatar.Image = ronovaAvatarAsset
    TopAvatar.ClipsDescendants = true
    TopAvatar.Parent = Top
    Instance.new("UICorner", TopAvatar).CornerRadius = UDim.new(1, 0)
    local TopAvStroke = Instance.new("UIStroke", TopAvatar)
    TopAvStroke.Color = C.Blue
    TopAvStroke.Thickness = 1.2

    local Title = Instance.new("TextLabel")
    Title.Size = UDim2.new(0, 96, 1, 0)
    Title.Position = UDim2.new(0, 46, 0, 0)
    Title.BackgroundTransparency = 1
    Title.Text = "Ronova Hub"
    Title.TextColor3 = C.White
    Title.Font = Enum.Font.GothamBold
    Title.TextSize = 14
    Title.TextXAlignment = Enum.TextXAlignment.Left
    Title.Parent = Top

    local BrandSub = Instance.new("TextLabel")
    BrandSub.Size = UDim2.new(0, 160, 1, 0)
    BrandSub.Position = UDim2.new(0, 138, 0, 0)
    BrandSub.BackgroundTransparency = 1
    BrandSub.Text = "Blox Fruits  •  Maid Menu"
    BrandSub.TextColor3 = C.Muted
    BrandSub.Font = Enum.Font.GothamMedium
    BrandSub.TextSize = 11
    BrandSub.TextXAlignment = Enum.TextXAlignment.Left
    BrandSub.Parent = Top

    local function makeTopIconBtn(text, xOffset, sizePx)
        local b = Instance.new("TextButton")
        b.Size = UDim2.new(0, 26, 0, 26)
        b.Position = UDim2.new(1, xOffset, 0.5, -13)
        b.BackgroundTransparency = 1
        b.Text = text
        b.TextColor3 = C.Muted
        b.Font = Enum.Font.GothamBold
        b.TextSize = sizePx or 13
        b.Parent = Top
        return b
    end

    local TopDivider = Instance.new("Frame")
    TopDivider.Size = UDim2.new(0, 1, 0, 16)
    TopDivider.Position = UDim2.new(1, -86, 0.5, -8)
    TopDivider.BackgroundColor3 = C.Border
    TopDivider.BorderSizePixel = 0
    TopDivider.Parent = Top

    local MinBtn = makeTopIconBtn("—", -80, 12)
    local ResizeBtn = makeTopIconBtn("□", -54, 13)
    local CloseBtn = makeTopIconBtn("×", -28, 16)

    ResizeBtn.MouseButton1Click:Connect(function()
        isWideMode = not isWideMode
        if isWideMode then
            Main.Size = UDim2.new(0, 620, 0, 420)
            Main.Position = UDim2.new(0.5, -310, 0.5, -210)
        else
            Main.Size = UDim2.new(0, 400, 0, 560)
            Main.Position = UDim2.new(0.5, -200, 0.5, -280)
        end
    end)
    CloseBtn.MouseButton1Click:Connect(function()
        userInteractedUI = true
        Main.Visible = false
    end)

    do
        local dragging, dragStart, startPos = false, nil, nil
        table.insert(State.Connections, Top.InputBegan:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                dragging = true
                dragStart = input.Position
                startPos = Main.Position
            end
        end))
        table.insert(State.Connections, UserInputService.InputChanged:Connect(function(input)
            if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
                local d = input.Position - dragStart
                Main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
            end
        end))
        table.insert(State.Connections, UserInputService.InputEnded:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                dragging = false
            end
        end))
    end

    -- Horizontal Pill Tab Bar kiểu Maid Hub
    local TabBar = Instance.new("Frame")
    TabBar.Name = "TabBarHolder"
    TabBar.Size = UDim2.new(1, -24, 0, 38)
    TabBar.Position = UDim2.new(0, 12, 0, 44)
    TabBar.BackgroundColor3 = C.TabBar
    TabBar.BorderSizePixel = 0
    TabBar.Parent = Main
    Instance.new("UICorner", TabBar).CornerRadius = UDim.new(0, 10)
    local TabBarStroke = Instance.new("UIStroke", TabBar)
    TabBarStroke.Color = C.Border
    TabBarStroke.Thickness = 1

    local TabChestBtn = Instance.new("TextButton")
    TabChestBtn.Size = UDim2.new(0.3333, -6, 1, -8)
    TabChestBtn.Position = UDim2.new(0, 4, 0, 4)
    TabChestBtn.BackgroundColor3 = C.Btn
    TabChestBtn.Text = "🪙 Chest & Hop"
    TabChestBtn.TextColor3 = C.White
    TabChestBtn.Font = Enum.Font.GothamBold
    TabChestBtn.TextSize = 11
    TabChestBtn.Parent = TabBar
    Instance.new("UICorner", TabChestBtn).CornerRadius = UDim.new(0, 7)
    local TabChestStroke = Instance.new("UIStroke", TabChestBtn)
    TabChestStroke.Color = C.BorderFocus
    TabChestStroke.Thickness = 1

    local TabIndraBtn = Instance.new("TextButton")
    TabIndraBtn.Size = UDim2.new(0.3333, -4, 1, -8)
    TabIndraBtn.Position = UDim2.new(0.3333, 2, 0, 4)
    TabIndraBtn.BackgroundColor3 = C.TabBar
    TabIndraBtn.Text = "⚔️ RIP_INDRA"
    TabIndraBtn.TextColor3 = C.Muted
    TabIndraBtn.Font = Enum.Font.GothamBold
    TabIndraBtn.TextSize = 11
    TabIndraBtn.Parent = TabBar
    Instance.new("UICorner", TabIndraBtn).CornerRadius = UDim.new(0, 7)
    local TabIndraStroke = Instance.new("UIStroke", TabIndraBtn)
    TabIndraStroke.Color = C.BorderFocus
    TabIndraStroke.Thickness = 1
    TabIndraStroke.Transparency = 1

    local TabKataBtn = Instance.new("TextButton")
    TabKataBtn.Size = UDim2.new(0.3333, -6, 1, -8)
    TabKataBtn.Position = UDim2.new(0.6666, 2, 0, 4)
    TabKataBtn.BackgroundColor3 = C.TabBar
    TabKataBtn.Text = "🍰 AUTO KATA V2"
    TabKataBtn.TextColor3 = C.Muted
    TabKataBtn.Font = Enum.Font.GothamBold
    TabKataBtn.TextSize = 11
    TabKataBtn.Parent = TabBar
    Instance.new("UICorner", TabKataBtn).CornerRadius = UDim.new(0, 7)
    local TabKataStroke = Instance.new("UIStroke", TabKataBtn)
    TabKataStroke.Color = C.BorderFocus
    TabKataStroke.Thickness = 1
    TabKataStroke.Transparency = 1

    local PageMain = Instance.new("ScrollingFrame")
    PageMain.Size = UDim2.new(1, -12, 1, -96)
    PageMain.Position = UDim2.new(0, 6, 0, 88)
    PageMain.BackgroundTransparency = 1
    PageMain.BorderSizePixel = 0
    PageMain.ScrollBarThickness = 4
    PageMain.ScrollBarImageColor3 = C.BorderFocus
    PageMain.CanvasSize = UDim2.new(0, 0, 0, 504)
    PageMain.Parent = Main

    local PageIndra = Instance.new("ScrollingFrame")
    PageIndra.Size = UDim2.new(1, -12, 1, -96)
    PageIndra.Position = UDim2.new(0, 6, 0, 88)
    PageIndra.BackgroundTransparency = 1
    PageIndra.BorderSizePixel = 0
    PageIndra.ScrollBarThickness = 4
    PageIndra.ScrollBarImageColor3 = C.BorderFocus
    PageIndra.CanvasSize = UDim2.new(0, 0, 0, 320)
    PageIndra.Visible = false
    PageIndra.Parent = Main

    local PageKata = Instance.new("ScrollingFrame")
    PageKata.Size = UDim2.new(1, -12, 1, -96)
    PageKata.Position = UDim2.new(0, 6, 0, 88)
    PageKata.BackgroundTransparency = 1
    PageKata.BorderSizePixel = 0
    PageKata.ScrollBarThickness = 4
    PageKata.ScrollBarImageColor3 = C.BorderFocus
    PageKata.CanvasSize = UDim2.new(0, 0, 0, 620)
    PageKata.Visible = false
    PageKata.Parent = Main

    local function switchTab(tabName)
        local isMain  = (tabName == "main")
        local isIndra = (tabName == "indra")
        local isKata  = (tabName == "kata")

        PageMain.Visible  = isMain
        PageIndra.Visible = isIndra
        PageKata.Visible  = isKata

        TabChestBtn.BackgroundColor3 = isMain and C.Btn or C.TabBar
        TabChestBtn.TextColor3 = isMain and C.White or C.Muted
        TabChestStroke.Transparency = isMain and 0 or 1

        TabIndraBtn.BackgroundColor3 = isIndra and C.Btn or C.TabBar
        TabIndraBtn.TextColor3 = isIndra and C.Red or C.Muted
        TabIndraStroke.Transparency = isIndra and 0 or 1

        TabKataBtn.BackgroundColor3 = isKata and C.Btn or C.TabBar
        TabKataBtn.TextColor3 = isKata and C.Gold or C.Muted
        TabKataStroke.Transparency = isKata and 0 or 1
    end

    TabChestBtn.MouseButton1Click:Connect(function() switchTab("main") end)
    TabIndraBtn.MouseButton1Click:Connect(function() switchTab("indra") end)
    TabKataBtn.MouseButton1Click:Connect(function() switchTab("kata") end)

    -- Stats & Status Card
    local InfoCard = Instance.new("Frame")
    InfoCard.Size = UDim2.new(1, -24, 0, 56)
    InfoCard.Position = UDim2.new(0, 12, 0, 4)
    InfoCard.BackgroundColor3 = C.Card
    InfoCard.Parent = PageMain
    Instance.new("UICorner", InfoCard).CornerRadius = UDim.new(0, 8)

    local StatsLbl = Instance.new("TextLabel")
    StatsLbl.Size = UDim2.new(1, -16, 0, 22)
    StatsLbl.Position = UDim2.new(0, 8, 0, 6)
    StatsLbl.BackgroundTransparency = 1
    StatsLbl.Text = "Rương server này: 0 / 15  |  Tổng: 0"
    StatsLbl.TextColor3 = C.White
    StatsLbl.Font = Enum.Font.GothamBold
    StatsLbl.TextSize = 12
    StatsLbl.TextXAlignment = Enum.TextXAlignment.Left
    StatsLbl.Parent = InfoCard

    local StatusLbl = Instance.new("TextLabel")
    StatusLbl.Size = UDim2.new(1, -16, 0, 22)
    StatusLbl.Position = UDim2.new(0, 8, 0, 28)
    StatusLbl.BackgroundTransparency = 1
    StatusLbl.Text = "Trạng thái: Đang chờ bật..."
    StatusLbl.TextColor3 = C.Muted
    StatusLbl.Font = Enum.Font.GothamMedium
    StatusLbl.TextSize = 11
    StatusLbl.TextXAlignment = Enum.TextXAlignment.Left
    StatusLbl.TextTruncate = Enum.TextTruncate.AtEnd
    StatusLbl.Parent = InfoCard

    updateStatusUI = function(msg, col)
        StatusLbl.Text = tostring(msg or "")
        StatusLbl.TextColor3 = col or C.White
    end

    updateStatsUI = function()
        StatsLbl.Text = string.format(
            "Rương server này: %d / %d  |  Tổng: %d",
            State.CollectedInServer, tonumber(Config.TargetChestsBeforeHop) or 15, State.TotalCollected
        )
    end
    updateStatsUI()

    -- Toggle Auto Chest
    local ToggleBtn = Instance.new("TextButton")
    ToggleBtn.Size = UDim2.new(1, -24, 0, 38)
    ToggleBtn.Position = UDim2.new(0, 12, 0, 68)
    ToggleBtn.BackgroundColor3 = C.Btn
    ToggleBtn.TextColor3 = C.White
    ToggleBtn.Font = Enum.Font.GothamBold
    ToggleBtn.TextSize = 12
    ToggleBtn.Parent = PageMain
    Instance.new("UICorner", ToggleBtn).CornerRadius = UDim.new(0, 8)
    local tStroke = Instance.new("UIStroke", ToggleBtn)
    tStroke.Thickness = 1.2

    syncToggleVisual = function()
        if Config.Enabled then
            ToggleBtn.Text = "🟢 ĐANG BẬT: Auto Nhặt Rương & Hop"
            tStroke.Color = C.Green
        else
            ToggleBtn.Text = "⚪ ĐANG TẮT: Bấm Để Bắt Đầu Nhặt Rương"
            tStroke.Color = C.Border
        end
    end
    syncToggleVisual()

    ToggleBtn.MouseButton1Click:Connect(function()
        Config.Enabled = not Config.Enabled
        State.FoundSpecialItem = nil
        State.NoChestSince = nil
        State.PatrolOrder = nil
        State.PatrolIslandIdx = 1
        saveConfig()
        syncToggleVisual()
        if Config.Enabled then
            updateStatusUI("🚀 Bắt đầu tìm và nhặt rương...", C.Blue)
        else
            State.IsHopping = false
            State.MoveTargetPos = nil
            removeAntiFall()
            updateStatusUI("🛑 Đã dừng Auto Nhặt Rương", C.Gold)
        end
    end)

    -- Chỉnh số lượng rương trước khi Hop
    local TargetRow = Instance.new("Frame")
    TargetRow.Size = UDim2.new(1, -24, 0, 38)
    TargetRow.Position = UDim2.new(0, 12, 0, 114)
    TargetRow.BackgroundColor3 = C.Card
    TargetRow.Parent = PageMain
    Instance.new("UICorner", TargetRow).CornerRadius = UDim.new(0, 8)

    local function makeStepBtn(parent, txt, pos, w, col)
        local b = Instance.new("TextButton")
        b.Size = UDim2.new(0, w, 1, -10)
        b.Position = pos
        b.BackgroundColor3 = C.Btn
        b.Text = txt
        b.TextColor3 = col
        b.Font = Enum.Font.GothamBold
        b.TextSize = 11
        b.ZIndex = 3
        b.Parent = parent
        Instance.new("UICorner", b).CornerRadius = UDim.new(0, 6)
        return b
    end

    local m5 = makeStepBtn(TargetRow, "-5", UDim2.new(0, 6, 0, 5), 34, C.Gold)
    local m1 = makeStepBtn(TargetRow, "-1", UDim2.new(0, 44, 0, 5), 32, C.Gold)
    local p1 = makeStepBtn(TargetRow, "+1", UDim2.new(1, -76, 0, 5), 32, C.Green)
    local p5 = makeStepBtn(TargetRow, "+5", UDim2.new(1, -40, 0, 5), 34, C.Green)

    local TargetLbl = Instance.new("TextLabel")
    TargetLbl.Size = UDim2.new(1, -168, 1, 0)
    TargetLbl.Position = UDim2.new(0, 82, 0, 0)
    TargetLbl.BackgroundTransparency = 1
    TargetLbl.Text = "Số rương rồi Hop: " .. tostring(Config.TargetChestsBeforeHop)
    TargetLbl.TextColor3 = C.White
    TargetLbl.Font = Enum.Font.GothamBold
    TargetLbl.TextSize = 11
    TargetLbl.ZIndex = 2
    TargetLbl.Parent = TargetRow

    local function adjustTargetChests(delta)
        local cur = tonumber(Config.TargetChestsBeforeHop) or 15
        Config.TargetChestsBeforeHop = math.max(1, math.min(999, cur + delta))
        TargetLbl.Text = "Số rương rồi Hop: " .. tostring(Config.TargetChestsBeforeHop)
        saveConfig()
        updateStatsUI()
        updateStatusUI("🎯 Đã chỉnh mục tiêu Hop -> " .. tostring(Config.TargetChestsBeforeHop) .. " rương", C.Blue)
    end
    m5.MouseButton1Click:Connect(function() adjustTargetChests(-5) end)
    m1.MouseButton1Click:Connect(function() adjustTargetChests(-1) end)
    p1.MouseButton1Click:Connect(function() adjustTargetChests(1) end)
    p5.MouseButton1Click:Connect(function() adjustTargetChests(5) end)

    -- Chỉnh tốc độ bay
    local SpeedRow = Instance.new("Frame")
    SpeedRow.Size = UDim2.new(1, -24, 0, 38)
    SpeedRow.Position = UDim2.new(0, 12, 0, 160)
    SpeedRow.BackgroundColor3 = C.Card
    SpeedRow.Parent = PageMain
    Instance.new("UICorner", SpeedRow).CornerRadius = UDim.new(0, 8)

    local sm10 = makeStepBtn(SpeedRow, "-20", UDim2.new(0, 6, 0, 5), 40, C.Gold)
    local sp10 = makeStepBtn(SpeedRow, "+20", UDim2.new(1, -46, 0, 5), 40, C.Green)
    local SpeedLbl = Instance.new("TextLabel")
    SpeedLbl.Size = UDim2.new(1, -104, 1, 0)
    SpeedLbl.Position = UDim2.new(0, 52, 0, 0)
    SpeedLbl.BackgroundTransparency = 1
    SpeedLbl.Text = "Tốc độ bay: " .. tostring(Config.FlySpeed)
    SpeedLbl.TextColor3 = C.Blue
    SpeedLbl.Font = Enum.Font.GothamBold
    SpeedLbl.TextSize = 11
    SpeedLbl.Parent = SpeedRow

    local function adjustSpeed(delta)
        Config.FlySpeed = math.max(80, math.min(450, Config.FlySpeed + delta))
        SpeedLbl.Text = "Tốc độ bay: " .. tostring(Config.FlySpeed)
        saveConfig()
    end
    sm10.MouseButton1Click:Connect(function() adjustSpeed(-20) end)
    sp10.MouseButton1Click:Connect(function() adjustSpeed(20) end)

    -- Toggle dừng khi ra Cup / Key Râu Đen
    local StopSpecialBtn = Instance.new("TextButton")
    StopSpecialBtn.Size = UDim2.new(1, -24, 0, 34)
    StopSpecialBtn.Position = UDim2.new(0, 12, 0, 206)
    StopSpecialBtn.BackgroundColor3 = C.Card
    StopSpecialBtn.Text = "🏆 Dừng Khi Ra Cup / Key Râu Đen: " .. (Config.StopOnSpecialItem and "BẬT" or "TẮT")
    StopSpecialBtn.TextColor3 = Config.StopOnSpecialItem and C.Green or C.Muted
    StopSpecialBtn.Font = Enum.Font.GothamBold
    StopSpecialBtn.TextSize = 11
    StopSpecialBtn.Parent = PageMain
    Instance.new("UICorner", StopSpecialBtn).CornerRadius = UDim.new(0, 8)
    StopSpecialBtn.MouseButton1Click:Connect(function()
        Config.StopOnSpecialItem = not Config.StopOnSpecialItem
        StopSpecialBtn.Text = "🏆 Dừng Khi Ra Cup / Key Râu Đen: " .. (Config.StopOnSpecialItem and "BẬT" or "TẮT")
        StopSpecialBtn.TextColor3 = Config.StopOnSpecialItem and C.Green or C.Muted
    end)

    -- Hàng nút Hop Ngay & Đóng
    local HopNowBtn = Instance.new("TextButton")
    HopNowBtn.Size = UDim2.new(0.48, -14, 0, 32)
    HopNowBtn.Position = UDim2.new(0, 12, 0, 248)
    HopNowBtn.BackgroundColor3 = C.Btn
    HopNowBtn.Text = "🌐 Hop Ngay"
    HopNowBtn.TextColor3 = C.Blue
    HopNowBtn.Font = Enum.Font.GothamBold
    HopNowBtn.TextSize = 11
    HopNowBtn.Parent = PageMain
    Instance.new("UICorner", HopNowBtn).CornerRadius = UDim.new(0, 8)
    HopNowBtn.MouseButton1Click:Connect(function()
        State.IsHopping = false
        hopServer("Hop thủ công")
    end)

    local ResetCountBtn = Instance.new("TextButton")
    ResetCountBtn.Size = UDim2.new(0.52, -14, 0, 32)
    ResetCountBtn.Position = UDim2.new(0.48, 2, 0, 248)
    ResetCountBtn.BackgroundColor3 = C.Btn
    ResetCountBtn.Text = "🔄 Đặt Lại Đếm Rương"
    ResetCountBtn.TextColor3 = C.Gold
    ResetCountBtn.Font = Enum.Font.GothamBold
    ResetCountBtn.TextSize = 11
    ResetCountBtn.Parent = PageMain
    Instance.new("UICorner", ResetCountBtn).CornerRadius = UDim.new(0, 8)
    ResetCountBtn.MouseButton1Click:Connect(function()
        State.CollectedInServer = 0
        State.VisitedChests = {}
        State.PendingChestVerify = {}
        State.CurrentChestTouched = false
        State.PatrolOrder = nil
        State.PatrolIslandIdx = 1
        updateStatsUI()
        updateStatusUI("🔄 Đã đặt lại bộ đếm rương server này", C.Blue)
    end)

    -- Webhook URL TextBox
    local WebhookBox = Instance.new("TextBox")
    WebhookBox.Size = UDim2.new(1, -24, 0, 32)
    WebhookBox.Position = UDim2.new(0, 12, 0, 288)
    WebhookBox.BackgroundColor3 = C.Card
    WebhookBox.PlaceholderText = "Dán link Discord Webhook vào đây..."
    WebhookBox.PlaceholderColor3 = C.Muted
    WebhookBox.Text = tostring(Config.WebhookUrl or "")
    WebhookBox.TextColor3 = C.White
    WebhookBox.Font = Enum.Font.GothamMedium
    WebhookBox.TextSize = 11
    WebhookBox.ClearTextOnFocus = false
    WebhookBox.TextTruncate = Enum.TextTruncate.AtEnd
    WebhookBox.Parent = PageMain
    Instance.new("UICorner", WebhookBox).CornerRadius = UDim.new(0, 8)
    local wbStroke = Instance.new("UIStroke", WebhookBox)
    wbStroke.Color = C.Border
    wbStroke.Thickness = 1

    WebhookBox.FocusLost:Connect(function()
        Config.WebhookUrl = tostring(WebhookBox.Text or ""):gsub("^%s+", ""):gsub("%s+$", "")
        saveConfig()
    end)

    -- Toggle Webhook + Test Webhook
    local WebhookToggleBtn = Instance.new("TextButton")
    WebhookToggleBtn.Size = UDim2.new(0.64, -14, 0, 32)
    WebhookToggleBtn.Position = UDim2.new(0, 12, 0, 328)
    WebhookToggleBtn.BackgroundColor3 = C.Card
    WebhookToggleBtn.Text = "🔔 Webhook: " .. (Config.WebhookEnabled and "BẬT" or "TẮT")
    WebhookToggleBtn.TextColor3 = Config.WebhookEnabled and C.Green or C.Muted
    WebhookToggleBtn.Font = Enum.Font.GothamBold
    WebhookToggleBtn.TextSize = 11
    WebhookToggleBtn.Parent = PageMain
    Instance.new("UICorner", WebhookToggleBtn).CornerRadius = UDim.new(0, 8)

    WebhookToggleBtn.MouseButton1Click:Connect(function()
        Config.WebhookUrl = tostring(WebhookBox.Text or ""):gsub("^%s+", ""):gsub("%s+$", "")
        Config.WebhookEnabled = not Config.WebhookEnabled
        saveConfig()
        WebhookToggleBtn.Text = "🔔 Webhook: " .. (Config.WebhookEnabled and "BẬT" or "TẮT")
        WebhookToggleBtn.TextColor3 = Config.WebhookEnabled and C.Green or C.Muted
        if Config.WebhookEnabled then
            updateStatusUI("🔔 Đã BẬT thông báo Webhook khi ra Cup / Key", C.Green)
        else
            updateStatusUI("🔕 Đã tắt thông báo Webhook", C.Gold)
        end
    end)

    local WebhookTestBtn = Instance.new("TextButton")
    WebhookTestBtn.Size = UDim2.new(0.36, -14, 0, 32)
    WebhookTestBtn.Position = UDim2.new(0.64, 2, 0, 328)
    WebhookTestBtn.BackgroundColor3 = C.Btn
    WebhookTestBtn.Text = "📨 Test"
    WebhookTestBtn.TextColor3 = C.Blue
    WebhookTestBtn.Font = Enum.Font.GothamBold
    WebhookTestBtn.TextSize = 11
    WebhookTestBtn.Parent = PageMain
    Instance.new("UICorner", WebhookTestBtn).CornerRadius = UDim.new(0, 8)
    WebhookTestBtn.MouseButton1Click:Connect(function()
        Config.WebhookUrl = tostring(WebhookBox.Text or ""):gsub("^%s+", ""):gsub("%s+$", "")
        sendWebhookNotification(
            "🔔 Test Webhook Thành Công",
            "Kết nối Webhook cho **Ronova Hub** đang hoạt động bình thường!",
            5810175,
            true
        )
    end)

    -- Auto Chọn Phe + Chọn Phe (Pirates / Marines)
    local AutoTeamBtn = Instance.new("TextButton")
    AutoTeamBtn.Size = UDim2.new(0.58, -14, 0, 32)
    AutoTeamBtn.Position = UDim2.new(0, 12, 0, 368)
    AutoTeamBtn.BackgroundColor3 = C.Card
    AutoTeamBtn.Text = "🏴‍☠️ Tự Chọn Phe: " .. (Config.AutoSelectTeam and "BẬT" or "TẮT")
    AutoTeamBtn.TextColor3 = Config.AutoSelectTeam and C.Green or C.Muted
    AutoTeamBtn.Font = Enum.Font.GothamBold
    AutoTeamBtn.TextSize = 11
    AutoTeamBtn.Parent = PageMain
    Instance.new("UICorner", AutoTeamBtn).CornerRadius = UDim.new(0, 8)

    local TeamSideBtn = Instance.new("TextButton")
    TeamSideBtn.Size = UDim2.new(0.42, -14, 0, 32)
    TeamSideBtn.Position = UDim2.new(0.58, 2, 0, 368)
    TeamSideBtn.BackgroundColor3 = C.Btn
    TeamSideBtn.Font = Enum.Font.GothamBold
    TeamSideBtn.TextSize = 11
    TeamSideBtn.Parent = PageMain
    Instance.new("UICorner", TeamSideBtn).CornerRadius = UDim.new(0, 8)

    local function syncTeamSideBtn()
        if Config.SelectedTeam == "Marines" then
            TeamSideBtn.Text = "⚓ Hải Quân"
            TeamSideBtn.TextColor3 = C.Blue
        else
            TeamSideBtn.Text = "🏴‍☠️ Hải Tặc"
            TeamSideBtn.TextColor3 = C.Gold
        end
    end
    syncTeamSideBtn()

    AutoTeamBtn.MouseButton1Click:Connect(function()
        Config.AutoSelectTeam = not Config.AutoSelectTeam
        AutoTeamBtn.Text = "🏴‍☠️ Tự Chọn Phe: " .. (Config.AutoSelectTeam and "BẬT" or "TẮT")
        AutoTeamBtn.TextColor3 = Config.AutoSelectTeam and C.Green or C.Muted
        saveConfig()
        if Config.AutoSelectTeam then
            ensureSelectedTeam(true)
            updateStatusUI("🏴‍☠️ Đã BẬT Tự Chọn Phe (" .. tostring(Config.SelectedTeam) .. ")", C.Green)
        else
            updateStatusUI("Đã tắt Tự Chọn Phe", C.Gold)
        end
    end)

    TeamSideBtn.MouseButton1Click:Connect(function()
        Config.SelectedTeam = (Config.SelectedTeam == "Pirates") and "Marines" or "Pirates"
        syncTeamSideBtn()
        saveConfig()
        if Config.AutoSelectTeam then
            ensureSelectedTeam(true)
        end
        updateStatusUI("Đã đổi phe mặc định -> " .. tostring(Config.SelectedTeam), C.Blue)
    end)

    -- Auto Open UI Toggle
    local AutoOpenBtn = Instance.new("TextButton")
    AutoOpenBtn.Size = UDim2.new(1, -24, 0, 34)
    AutoOpenBtn.Position = UDim2.new(0, 12, 0, 408)
    AutoOpenBtn.BackgroundColor3 = C.Card
    AutoOpenBtn.Font = Enum.Font.GothamBold
    AutoOpenBtn.TextSize = 11
    AutoOpenBtn.Parent = PageMain
    Instance.new("UICorner", AutoOpenBtn).CornerRadius = UDim.new(0, 8)
    local aoStroke = Instance.new("UIStroke", AutoOpenBtn)
    aoStroke.Thickness = 1

    local function syncAutoOpenBtn()
        if Config.AutoOpenUI then
            AutoOpenBtn.Text = "🔘 Auto Open UI: BẬT"
            AutoOpenBtn.TextColor3 = C.Green
            aoStroke.Color = C.Green
        else
            AutoOpenBtn.Text = "🔘 Auto Open UI: TẮT"
            AutoOpenBtn.TextColor3 = C.Muted
            aoStroke.Color = C.Border
        end
    end
    syncAutoOpenBtn()

    AutoOpenBtn.MouseButton1Click:Connect(function()
        Config.AutoOpenUI = not Config.AutoOpenUI
        syncAutoOpenBtn()
        saveConfig()
        if Config.AutoOpenUI then
            updateStatusUI("🔘 Đã BẬT Auto Open UI (Delay: " .. tostring(Config.UIOpenDelay) .. " giây)", C.Green)
        else
            updateStatusUI("Đã tắt Auto Open UI (mở thủ công bằng nút nổi / RightControl)", C.Gold)
        end
    end)

    -- Auto Open Delay Stepper (tăng / giảm chính xác 1 giây, giới hạn 0..300)
    local DelayRow = Instance.new("Frame")
    DelayRow.Size = UDim2.new(1, -24, 0, 38)
    DelayRow.Position = UDim2.new(0, 12, 0, 448)
    DelayRow.BackgroundColor3 = C.Card
    DelayRow.Parent = PageMain
    Instance.new("UICorner", DelayRow).CornerRadius = UDim.new(0, 8)
    local dRowStroke = Instance.new("UIStroke", DelayRow)
    dRowStroke.Color = C.Border
    dRowStroke.Thickness = 1

    local DelayMinusBtn = makeStepBtn(DelayRow, "−", UDim2.new(0, 6, 0, 5), 36, C.Gold)
    local DelayPlusBtn  = makeStepBtn(DelayRow, "+", UDim2.new(1, -42, 0, 5), 36, C.Green)
    DelayMinusBtn.TextSize = 14
    DelayPlusBtn.TextSize = 14

    local DelayLbl = Instance.new("TextLabel")
    DelayLbl.Size = UDim2.new(1, -96, 1, 0)
    DelayLbl.Position = UDim2.new(0, 48, 0, 0)
    DelayLbl.BackgroundTransparency = 1
    DelayLbl.TextColor3 = C.White
    DelayLbl.Font = Enum.Font.GothamBold
    DelayLbl.TextSize = 11
    DelayLbl.ZIndex = 2
    DelayLbl.Parent = DelayRow

    local function syncDelayUI()
        local cur = math.floor(math.max(0, math.min(300, tonumber(Config.UIOpenDelay) or 3)))
        Config.UIOpenDelay = cur
        DelayLbl.Text = string.format("⏱️ Auto Open Delay: %d giây", cur)
        DelayMinusBtn.TextColor3 = (cur <= 0) and C.Muted or C.Gold
        DelayPlusBtn.TextColor3  = (cur >= 300) and C.Muted or C.Green
    end
    syncDelayUI()

    DelayMinusBtn.MouseButton1Click:Connect(function()
        local cur = math.floor(tonumber(Config.UIOpenDelay) or 3)
        if cur <= 0 then return end
        Config.UIOpenDelay = math.max(0, cur - 1)
        syncDelayUI()
        saveConfig()
    end)

    DelayPlusBtn.MouseButton1Click:Connect(function()
        local cur = math.floor(tonumber(Config.UIOpenDelay) or 3)
        if cur >= 300 then return end
        Config.UIOpenDelay = math.min(300, cur + 1)
        syncDelayUI()
        saveConfig()
    end)


    -- ========================================================================
    -- GIAO DIỆN TAB RIP_INDRA
    -- ========================================================================
    local SummonIndraBtn = Instance.new("TextButton")
    SummonIndraBtn.Size = UDim2.new(1, -24, 0, 40)
    SummonIndraBtn.Position = UDim2.new(0, 12, 0, 6)
    SummonIndraBtn.BackgroundColor3 = C.Btn
    SummonIndraBtn.TextColor3 = C.White
    SummonIndraBtn.Font = Enum.Font.GothamBold
    SummonIndraBtn.TextSize = 12
    SummonIndraBtn.Parent = PageIndra
    Instance.new("UICorner", SummonIndraBtn).CornerRadius = UDim.new(0, 8)
    local iStroke = Instance.new("UIStroke", SummonIndraBtn)
    iStroke.Thickness = 1.2

    local function syncIndraToggleVisual()
        if Config.AutoSummonAndFightIndra then
            SummonIndraBtn.Text = "🟢 ĐANG BẬT: Triệu Hồi & Đánh rip_indra"
            iStroke.Color = C.Green
        else
            SummonIndraBtn.Text = "⚪ ĐANG TẮT: Bấm Để Triệu Hồi & Đánh rip_indra"
            iStroke.Color = C.Border
        end
    end
    syncIndraToggleVisual()

    local HakiPlatesBtn = Instance.new("TextButton")
    HakiPlatesBtn.Size = UDim2.new(1, -24, 0, 36)
    HakiPlatesBtn.Position = UDim2.new(0, 12, 0, 54)
    HakiPlatesBtn.BackgroundColor3 = C.Card
    HakiPlatesBtn.Text = "🌈 Bật Haki & Đạp Ô Màu Pháo Đài: " .. (Config.AutoLegendaryHakiPlates and "BẬT" or "TẮT")
    HakiPlatesBtn.TextColor3 = Config.AutoLegendaryHakiPlates and C.Green or C.Muted
    HakiPlatesBtn.Font = Enum.Font.GothamBold
    HakiPlatesBtn.TextSize = 11
    HakiPlatesBtn.Parent = PageIndra
    Instance.new("UICorner", HakiPlatesBtn).CornerRadius = UDim.new(0, 8)
    local hStroke = Instance.new("UIStroke", HakiPlatesBtn)
    hStroke.Thickness = 1
    hStroke.Color = Config.AutoLegendaryHakiPlates and C.Green or C.Border

    local function makeIndraInfoRow(labelText, yPos, textCol)
        local row = Instance.new("Frame")
        row.Size = UDim2.new(1, -24, 0, 34)
        row.Position = UDim2.new(0, 12, 0, yPos)
        row.BackgroundColor3 = C.Card
        row.Parent = PageIndra
        Instance.new("UICorner", row).CornerRadius = UDim.new(0, 8)

        local lbl = Instance.new("TextLabel")
        lbl.Size = UDim2.new(1, -16, 1, 0)
        lbl.Position = UDim2.new(0, 8, 0, 0)
        lbl.BackgroundTransparency = 1
        lbl.Text = labelText
        lbl.TextColor3 = textCol or C.White
        lbl.Font = Enum.Font.GothamMedium
        lbl.TextSize = 11
        lbl.TextXAlignment = Enum.TextXAlignment.Left
        lbl.TextTruncate = Enum.TextTruncate.AtEnd
        lbl.Parent = row
        return lbl
    end

    local IndraBossStatusLbl = makeIndraInfoRow(
        "⚔️ Auto đánh rip_indra: " .. (Config.AutoSummonAndFightIndra and "ĐANG BẬT" or "ĐANG TẮT"),
        98,
        Config.AutoSummonAndFightIndra and C.Green or C.Muted
    )
    local IndraHakiStatusLbl = makeIndraInfoRow(
        "🌈 Haki & Ô màu Pháo Đài: " .. (Config.AutoLegendaryHakiPlates and "ĐANG BẬT" or "ĐANG TẮT"),
        138,
        Config.AutoLegendaryHakiPlates and C.Green or C.Muted
    )
    makeIndraInfoRow(
        "💡 Vũ khí đánh dùng chung với cài đặt ở tab AUTO KATA V2",
        178,
        C.Gold
    )

    SummonIndraBtn.MouseButton1Click:Connect(function()
        Config.AutoSummonAndFightIndra = not Config.AutoSummonAndFightIndra
        saveConfig()
        syncIndraToggleVisual()
        IndraBossStatusLbl.Text = "⚔️ Auto đánh rip_indra: " .. (Config.AutoSummonAndFightIndra and "ĐANG BẬT" or "ĐANG TẮT")
        IndraBossStatusLbl.TextColor3 = Config.AutoSummonAndFightIndra and C.Green or C.Muted
        if Config.AutoSummonAndFightIndra then
            updateStatusUI("⚔️ Đã BẬT Tự Dùng Cup Triệu Hồi & Đánh rip_indra", C.Green)
        else
            if not Config.Enabled and not Config.AutoLegendaryHakiPlates then
                State.MoveTargetPos = nil
                removeAntiFall()
            end
            updateStatusUI("Đã tắt Triệu Hồi & Đánh rip_indra", C.Gold)
        end
    end)

    HakiPlatesBtn.MouseButton1Click:Connect(function()
        Config.AutoLegendaryHakiPlates = not Config.AutoLegendaryHakiPlates
        saveConfig()
        HakiPlatesBtn.Text = "🌈 Bật Haki & Đạp Ô Màu Pháo Đài: " .. (Config.AutoLegendaryHakiPlates and "BẬT" or "TẮT")
        HakiPlatesBtn.TextColor3 = Config.AutoLegendaryHakiPlates and C.Green or C.Muted
        hStroke.Color = Config.AutoLegendaryHakiPlates and C.Green or C.Border
        IndraHakiStatusLbl.Text = "🌈 Haki & Ô màu Pháo Đài: " .. (Config.AutoLegendaryHakiPlates and "ĐANG BẬT" or "ĐANG TẮT")
        IndraHakiStatusLbl.TextColor3 = Config.AutoLegendaryHakiPlates and C.Green or C.Muted
        if Config.AutoLegendaryHakiPlates then
            updateStatusUI("🌈 Đã BẬT Tự Bật Haki Huyền Thoại & Đạp Ô Màu Pháo Đài", C.Green)
        else
            if not Config.Enabled and not Config.AutoSummonAndFightIndra then
                State.MoveTargetPos = nil
                removeAntiFall()
            end
            updateStatusUI("Đã tắt Bật Haki & Đạp Ô Màu", C.Gold)
        end
    end)

    -- ========================================================================
    -- GIAO DIỆN TAB AUTO KATA V2
    -- ========================================================================
    local KataToggleBtn = Instance.new("TextButton")
    KataToggleBtn.Size = UDim2.new(1, -24, 0, 40)
    KataToggleBtn.Position = UDim2.new(0, 12, 0, 6)
    KataToggleBtn.BackgroundColor3 = C.Btn
    KataToggleBtn.TextColor3 = C.White
    KataToggleBtn.Font = Enum.Font.GothamBold
    KataToggleBtn.TextSize = 12
    KataToggleBtn.Parent = PageKata
    Instance.new("UICorner", KataToggleBtn).CornerRadius = UDim.new(0, 8)
    local kStroke = Instance.new("UIStroke", KataToggleBtn)
    kStroke.Thickness = 1.2

    local function syncKataToggleVisual()
        if Config.AutoKataV2 then
            KataToggleBtn.Text = "🟢 ĐANG BẬT: AUTO KATA V2"
            kStroke.Color = C.Green
        else
            KataToggleBtn.Text = "⚪ ĐANG TẮT: Bấm Để Bật AUTO KATA V2"
            kStroke.Color = C.Border
        end
    end
    syncKataToggleVisual()

    local function makeKataInfoRow(labelText, yPos)
        local row = Instance.new("Frame")
        row.Size = UDim2.new(1, -24, 0, 34)
        row.Position = UDim2.new(0, 12, 0, yPos)
        row.BackgroundColor3 = C.Card
        row.Parent = PageKata
        Instance.new("UICorner", row).CornerRadius = UDim.new(0, 8)

        local lbl = Instance.new("TextLabel")
        lbl.Size = UDim2.new(1, -16, 1, 0)
        lbl.Position = UDim2.new(0, 8, 0, 0)
        lbl.BackgroundTransparency = 1
        lbl.Text = labelText
        lbl.TextColor3 = C.White
        lbl.Font = Enum.Font.GothamMedium
        lbl.TextSize = 11
        lbl.TextXAlignment = Enum.TextXAlignment.Left
        lbl.TextTruncate = Enum.TextTruncate.AtEnd
        lbl.Parent = row
        return lbl
    end

    local KataPhaseLbl   = makeKataInfoRow("Giai đoạn: CHECK_CACAO", 54)
    local KataCacaoLbl   = makeKataInfoRow("Auto Farm Cacao: Chờ kiểm tra", 94)
    local KataCocoaLbl   = makeKataInfoRow("Bột Cacao: 0/10", 134)
    local KataCupLbl     = makeKataInfoRow("Cup Cacao: Chưa có", 174)
    local KataMobsLbl    = makeKataInfoRow("Tiến trình quái: 0/500", 214)
    local KataSummonLbl  = makeKataInfoRow("Triệu hồi: Chờ đủ 500 quái", 254)
    local KataPortalLbl  = makeKataInfoRow("Vào cổng: Chưa mở", 294)
    local KataFightLbl   = makeKataInfoRow("Chiến đấu Kata V2: Chưa giao chiến", 334)

    local BringMobBtn = Instance.new("TextButton")
    BringMobBtn.Size = UDim2.new(1, -24, 0, 34)
    BringMobBtn.Position = UDim2.new(0, 12, 0, 374)
    BringMobBtn.BackgroundColor3 = C.Card
    BringMobBtn.Text = "🧲 Bring Mob (Gom Quái Đảo Ngoài): " .. (Config.BringMob and "BẬT" or "TẮT")
    BringMobBtn.TextColor3 = Config.BringMob and C.Green or C.Muted
    BringMobBtn.Font = Enum.Font.GothamBold
    BringMobBtn.TextSize = 11
    BringMobBtn.Parent = PageKata
    Instance.new("UICorner", BringMobBtn).CornerRadius = UDim.new(0, 8)
    BringMobBtn.MouseButton1Click:Connect(function()
        Config.BringMob = not Config.BringMob
        saveConfig()
        BringMobBtn.Text = "🧲 Bring Mob (Gom Quái Đảo Ngoài): " .. (Config.BringMob and "BẬT" or "TẮT")
        BringMobBtn.TextColor3 = Config.BringMob and C.Green or C.Muted
        if not Config.BringMob then
            State.KataV2.BringPos = nil
        end
    end)

    -- Chọn vũ khí đánh (Võ / Trái / Kiếm / Súng)
    local WeaponRow = Instance.new("Frame")
    WeaponRow.Size = UDim2.new(1, -24, 0, 34)
    WeaponRow.Position = UDim2.new(0, 12, 0, 414)
    WeaponRow.BackgroundColor3 = C.Card
    WeaponRow.Parent = PageKata
    Instance.new("UICorner", WeaponRow).CornerRadius = UDim.new(0, 8)

    local weaponOpts = {
        { Key = "Melee",      Label = "🥊 Võ" },
        { Key = "Blox Fruit", Label = "🍈 Trái" },
        { Key = "Sword",      Label = "⚔️ Kiếm" },
        { Key = "Gun",        Label = "🔫 Súng" }
    }
    local weaponBtns = {}
    local function syncWeaponButtons()
        for _, entry in ipairs(weaponBtns) do
            local active = (Config.SelectWeapon == entry.Key)
            entry.Btn.BackgroundColor3 = active and C.Btn or C.Card
            entry.Btn.TextColor3 = active and C.Green or C.Muted
        end
    end
    for idx, opt in ipairs(weaponOpts) do
        local wb = Instance.new("TextButton")
        wb.Size = UDim2.new(0.25, -4, 1, -6)
        wb.Position = UDim2.new((idx - 1) * 0.25, 2, 0, 3)
        wb.BackgroundColor3 = C.Card
        wb.Text = opt.Label
        wb.TextColor3 = C.Muted
        wb.Font = Enum.Font.GothamBold
        wb.TextSize = 11
        wb.Parent = WeaponRow
        Instance.new("UICorner", wb).CornerRadius = UDim.new(0, 6)
        table.insert(weaponBtns, { Key = opt.Key, Btn = wb })
        wb.MouseButton1Click:Connect(function()
            Config.SelectWeapon = opt.Key
            saveConfig()
            syncWeaponButtons()
            updateStatusUI("⚔️ Đã chọn vũ khí đánh: " .. opt.Label, C.Blue)
        end)
    end
    syncWeaponButtons()

    local DebugToggleBtn = Instance.new("TextButton")
    DebugToggleBtn.Size = UDim2.new(1, -24, 0, 26)
    DebugToggleBtn.Position = UDim2.new(0, 12, 0, 454)
    DebugToggleBtn.BackgroundColor3 = C.Card
    DebugToggleBtn.Text = "🐞 Debug Counter: " .. (Config.DebugKataCounter and "BẬT" or "TẮT")
    DebugToggleBtn.TextColor3 = Config.DebugKataCounter and C.Green or C.Muted
    DebugToggleBtn.Font = Enum.Font.GothamBold
    DebugToggleBtn.TextSize = 10
    DebugToggleBtn.Parent = PageKata
    Instance.new("UICorner", DebugToggleBtn).CornerRadius = UDim.new(0, 6)

    local DebugInfoLbl = Instance.new("TextLabel")
    DebugInfoLbl.Size = UDim2.new(1, -24, 0, 74)
    DebugInfoLbl.Position = UDim2.new(0, 12, 0, 484)
    DebugInfoLbl.BackgroundColor3 = C.Card
    DebugInfoLbl.TextColor3 = C.Gold
    DebugInfoLbl.Font = Enum.Font.Code
    DebugInfoLbl.TextSize = 9
    DebugInfoLbl.TextWrapped = true
    DebugInfoLbl.TextXAlignment = Enum.TextXAlignment.Left
    DebugInfoLbl.TextYAlignment = Enum.TextYAlignment.Top
    DebugInfoLbl.Visible = Config.DebugKataCounter
    DebugInfoLbl.Text = "Debug Counter đang chờ dữ liệu..."
    DebugInfoLbl.Parent = PageKata
    Instance.new("UICorner", DebugInfoLbl).CornerRadius = UDim.new(0, 6)
    local DebugPad = Instance.new("UIPadding", DebugInfoLbl)
    DebugPad.PaddingLeft = UDim.new(0, 4)
    DebugPad.PaddingRight = UDim.new(0, 4)
    DebugPad.PaddingTop = UDim.new(0, 3)

    DebugToggleBtn.MouseButton1Click:Connect(function()
        Config.DebugKataCounter = not Config.DebugKataCounter
        saveConfig()
        DebugToggleBtn.Text = "🐞 Debug Counter: " .. (Config.DebugKataCounter and "BẬT" or "TẮT")
        DebugToggleBtn.TextColor3 = Config.DebugKataCounter and C.Green or C.Muted
        DebugInfoLbl.Visible = Config.DebugKataCounter
        if updateKataUI then pcall(updateKataUI) end
    end)

    updateKataUI = function()
        local k = State.KataV2
        if not k then return end
        KataPhaseLbl.Text  = "Giai đoạn: " .. tostring(k.Phase)
        KataPhaseLbl.TextColor3 = Config.AutoKataV2 and C.Blue or C.Muted
        KataCacaoLbl.Text  = "Auto Farm Cacao: " .. tostring(k.CacaoStatus)

        if k.InventorySynced and k.CocoaCount ~= nil then
            KataCocoaLbl.Text  = string.format("Bột Cacao: %d/10", k.CocoaCount)
            KataCocoaLbl.TextColor3 = (k.CocoaCount >= 10) and C.Green or C.Gold
        elseif (k.InventoryFailStreak or 0) >= 3 then
            KataCocoaLbl.Text  = "Bột Cacao: Chưa xác định (" .. tostring(k.InventoryStatus) .. ")"
            KataCocoaLbl.TextColor3 = C.Red
        else
            KataCocoaLbl.Text  = "Bột Cacao: Đang đồng bộ... (" .. tostring(k.InventoryStatus) .. ")"
            KataCocoaLbl.TextColor3 = C.Gold
        end

        local godsTag = k.HasGodsChalice and " | God's Chalice: Có" or " | God's Chalice: Chưa"
        KataCupLbl.Text    = "Cup Cacao: " .. (k.HasSweetChalice and "Đã có" or "Chưa có") .. godsTag
        KataCupLbl.TextColor3 = k.HasSweetChalice and C.Green or (k.HasGodsChalice and C.Gold or C.Red)

        if k.RemainingMobs == nil or k.KilledMobs == nil then
            if (k.ProgressFailStreak or 0) >= 3 and k.ProgressSyncError then
                KataMobsLbl.Text = "Tiến trình quái: Chưa xác định (" .. tostring(k.ProgressSyncError) .. ")"
                KataMobsLbl.TextColor3 = C.Red
            else
                KataMobsLbl.Text = "Tiến trình quái: Đang đồng bộ..."
                KataMobsLbl.TextColor3 = C.Gold
            end
        elseif k.ProgressSyncError then
            KataMobsLbl.Text   = string.format("Tiến trình quái: %d/500 (%s)", k.KilledMobs, tostring(k.ProgressSyncError))
            KataMobsLbl.TextColor3 = C.Gold
        else
            KataMobsLbl.Text   = string.format("Tiến trình quái: %d/500", k.KilledMobs)
            KataMobsLbl.TextColor3 = (k.KilledMobs >= 500) and C.Green or C.White
        end

        KataSummonLbl.Text = "Triệu hồi: " .. tostring(k.SummonStatus)
        KataPortalLbl.Text = "Vào cổng: " .. tostring(k.PortalStatus)
        KataFightLbl.Text  = "Chiến đấu Kata V2: " .. tostring(k.FightStatus)

        if Config.DebugKataCounter then
            local updAge = k.LastProgressUpdateClock and string.format("%.1fs", math.max(0, os.clock() - k.LastProgressUpdateClock)) or "nil"
            DebugInfoLbl.Text = string.format(
                "INV[%s|%s] %s | Type:%s | Rec:%s | Match:%s | Cocoa:%s\nSrc:%s | InvErr:%s\nKILL[%s|%s] Raw:%s | Rem:%s Kill:%s | Upd:%s\nKillSrc:%s | Reason:%s | StepErr:%s",
                tostring(k.InventoryCommFStatus), tostring(k.InventoryRemoteClass),
                tostring(k.InventoryInvokeStatus), tostring(k.InventoryReturnType),
                tostring(k.InventoryItemCount), tostring(k.InventoryMatchedNames),
                tostring(k.CocoaCount ~= nil and k.CocoaCount or "nil"),
                tostring(k.InventorySource), tostring(k.InventoryParseError or "None"),
                tostring(k.LastSpawnerStatus), tostring(k.LastSpawnerType), tostring(k.LastSpawnerRaw),
                tostring(k.RemainingMobs ~= nil and k.RemainingMobs or "nil"),
                tostring(k.KilledMobs ~= nil and k.KilledMobs or "nil"),
                updAge,
                tostring(k.ProgressSource), tostring(k.ProgressNoChangeReason),
                tostring(k.LastStepErrorTrace or k.LastStepError or "None")
            )
        end
    end
    updateKataUI()

    KataToggleBtn.MouseButton1Click:Connect(function()
        Config.AutoKataV2 = not Config.AutoKataV2
        saveConfig()
        syncKataToggleVisual()
        if Config.AutoKataV2 then
            State.KataV2.Phase = "CHECK_CACAO"
            State.KataV2.SummonAttempts = 0
            State.KataV2.SummonFailedLimit = false
            State.KataV2.BossSeenInFight = false
            State.KataV2.BossDeadEvidence = false
            State.KataV2.BossMissingSince = nil
            State.KataV2.PortalEntryStartPos = nil
            State.KataV2.ProgressSyncError = nil
            State.KataV2.LastInventoryClock = 0
            State.KataV2.InventoryBackoffUntil = 0
            State.KataV2.InventoryFailStreak = 0
            State.KataV2.LastProgressCheckClock = 0
            State.KataV2.ProgressFailStreak = 0
            State.KataV2.LastSummonCallClock = 0
            State.KataV2.LastStepError = nil
            State.KataV2.LastStepErrorTrace = nil
            updateStatusUI("🍰 Đã BẬT AUTO KATA V2", C.Green)
        else
            State.MoveTargetPos = nil
            removeAntiFall()
            State.KataV2.resetOnDisable()
            updateStatusUI("🛑 Đã TẮT AUTO KATA V2", C.Gold)
        end
        updateKataUI()
    end)
    do
        local fDrag, fMoved, fStart, fPos = false, false, nil, nil
        table.insert(State.Connections, FloatBtn.InputBegan:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                fDrag = true
                fMoved = false
                fStart = input.Position
                fPos = FloatBtn.Position
            end
        end))
        table.insert(State.Connections, UserInputService.InputChanged:Connect(function(input)
            if fDrag and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
                local d = input.Position - fStart
                if d.Magnitude > 5 then
                    fMoved = true
                end
                FloatBtn.Position = UDim2.new(fPos.X.Scale, fPos.X.Offset + d.X, fPos.Y.Scale, fPos.Y.Offset + d.Y)
            end
        end))
        table.insert(State.Connections, UserInputService.InputEnded:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                fDrag = false
            end
        end))
        FloatBtn.MouseButton1Click:Connect(function()
            if not fMoved then
                userInteractedUI = true
                Main.Visible = not Main.Visible
            end
        end)
    end

    MinBtn.MouseButton1Click:Connect(function()
        userInteractedUI = true
        Main.Visible = not Main.Visible
    end)
    table.insert(State.Connections, UserInputService.InputBegan:Connect(function(input, gp)
        if not gp and input.KeyCode == Config.ToggleKey then
            userInteractedUI = true
            Main.Visible = not Main.Visible
        end
    end))

    -- Tự động mở MainFrame một lần sau thời gian Delay (bất đồng bộ, tự hủy nếu người dùng thao tác thủ công)
    if Config.AutoOpenUI and not autoOpenExecuted then
        autoOpenExecuted = true
        local delaySec = math.floor(math.max(0, math.min(300, tonumber(Config.UIOpenDelay) or 3)))
        task.spawn(function()
            if delaySec > 0 then
                local elapsed = 0
                while elapsed < delaySec do
                    if not State.Running or userInteractedUI then
                        return
                    end
                    local step = math.min(0.25, delaySec - elapsed)
                    task.wait(step)
                    elapsed = elapsed + step
                end
            end
            if State.Running and not userInteractedUI and Main and Main.Parent then
                Main.Visible = true
            end
        end)
    end
end
buildUI()

local function cleanup()
    State.Running = false
    Config.Enabled = false
    State.IsHopping = false
    State.MoveTargetPos = nil
    removeAntiFall()
    for _, c in ipairs(State.Connections) do
        pcall(function() c:Disconnect() end)
    end
    pcall(function()
        if ScreenGui then ScreenGui:Destroy() end
    end)
end

env.__AutoChestHopCleanup = cleanup
