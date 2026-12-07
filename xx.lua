--// Treasure Hunter + Anti-AFK (Standalone Mini UI)
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local VirtualUser = game:GetService("VirtualUser")

local lp = Players.LocalPlayer
if not lp then
    Players:GetPropertyChangedSignal("LocalPlayer"):Wait()
    lp = Players.LocalPlayer
end

--// Helper: Restore executor thread identity (mencegah error capability saat update UI setelah baca ModuleScript)
local function restoreIdentity()
    if type(setthreadidentity) == "function" then
        pcall(setthreadidentity, 8)
    elseif type(setidentity) == "function" then
        pcall(setidentity, 8)
    end
end

local function waitPath(root, ...)
    local cur = root
    for _, name in ipairs({ ... }) do
        cur = cur and cur:WaitForChild(name, 10)
        if not cur then return nil end
    end
    return cur
end

local function getHRP()
    local char = lp and lp.Character
    return char and char:FindFirstChild("HumanoidRootPart")
end

--// Game Modules & Remotes
local okDC, DataController = pcall(function() return require(RS.Controllers.Core.DataController) end)
local okTHCfg, TreasureHuntConfig = pcall(function() return require(RS.Shared.Minigames.TreasureHuntConfig) end)
local okDigCfg, DigConfig = pcall(function() return require(RS.Shared.Minigames.DigConfig) end)
local okICfg, IslandConfig = pcall(function() return require(RS.Shared.Progression.IslandConfig) end)
local okLandings, IslandLandings = pcall(function() return require(RS.Shared.Progression.IslandLandings) end)
local okRCfg, RiftIslandConfig = pcall(function() return require(RS.Shared.Progression.RiftIslandConfig) end)

local TreasureHuntService = waitPath(RS, "RemoteServices", "TreasureHuntService")
local THBegin = TreasureHuntService and waitPath(TreasureHuntService, "RF", "Begin")
local THHit = TreasureHuntService and waitPath(TreasureHuntService, "RF", "Hit")
local THCancel = TreasureHuntService and waitPath(TreasureHuntService, "RF", "Cancel")
local THUseMap = TreasureHuntService and waitPath(TreasureHuntService, "RF", "UseMap")
local THEnded = TreasureHuntService and TreasureHuntService:FindFirstChild("RE")
    and TreasureHuntService.RE:FindFirstChild("Ended")

-- Fallback landing positions (W1 & W2) jika lantai pulau belum stream
local islandLandingByName = {}
if okICfg and type(IslandConfig) == "table" and type(IslandConfig.Islands) == "table" then
    for key, info in pairs(IslandConfig.Islands) do
        if type(info) == "table" then
            local id = info.IslandName or key
            local landing = okLandings and type(IslandLandings) == "table" and IslandLandings[id]
            if type(landing) == "table" and typeof(landing.Position) == "Vector3" then
                islandLandingByName[id] = landing.Position
            end
        end
    end
end
if okRCfg and type(RiftIslandConfig) == "table" and type(RiftIslandConfig.Islands) == "table" then
    for key, info in pairs(RiftIslandConfig.Islands) do
        if type(info) == "table" then
            local id = info.IslandName or key
            if type(info.Landing) == "table" and typeof(info.Landing.Position) == "Vector3" then
                islandLandingByName[id] = info.Landing.Position
            end
        end
    end
end

local function getProfileData()
    if not (okDC and type(DataController) == "table" and type(DataController.GetReplica) == "function") then
        return nil
    end
    local ok, rep = pcall(DataController.GetReplica)
    if ok and type(rep) == "table" and type(rep.Data) == "table" then
        return rep.Data
    end
    return nil
end

local function getTreasureState()
    local data = getProfileData()
    local th = data and data.TreasureHunt
    local owned = data and data.Items and data.Items.Owned
    local maps = (type(owned) == "table" and tonumber(owned.TreasureMap)) or 0
    local active = false
    if type(th) == "table" then
        if okTHCfg and type(TreasureHuntConfig) == "table" and type(TreasureHuntConfig.HasMap) == "function" then
            local okH, v = pcall(TreasureHuntConfig.HasMap, th)
            active = okH and v == true
        else
            active = th.Held == true and th.Island ~= nil and th.Island ~= ""
        end
    end
    return th, maps, active
end

--// State
local alive = true
local connections = {}
local autoTreasureEnabled = false
local selectedMapBatch = "1"
local activeDigSessionId = nil
local digEndedFlag = false
local sessionDugCount = 0
local currentStatusText = "Idle"
local antiAfkEnabled = true
local antiAfkConn = nil

if THEnded then
    table.insert(connections, THEnded.OnClientEvent:Connect(function()
        digEndedFlag = true
        activeDigSessionId = nil
    end))
end

--// Anti-AFK Logic
local function setAntiAfk(enabled)
    antiAfkEnabled = enabled == true
    if antiAfkEnabled then
        if not antiAfkConn and lp then
            antiAfkConn = lp.Idled:Connect(function()
                if not antiAfkEnabled or not alive then return end
                pcall(function()
                    VirtualUser:CaptureController()
                    VirtualUser:ClickButton2(Vector2.new())
                end)
            end)
        end
    else
        if antiAfkConn then
            antiAfkConn:Disconnect()
            antiAfkConn = nil
        end
    end
end

--// UI Builder (Standalone Midnight Mini UI)
local Theme = {
    Bg = Color3.fromRGB(13, 15, 20),
    Topbar = Color3.fromRGB(18, 21, 28),
    Card = Color3.fromRGB(23, 27, 36),
    CardHover = Color3.fromRGB(30, 36, 48),
    Border = Color3.fromRGB(45, 53, 70),
    Accent = Color3.fromRGB(56, 189, 248),
    AccentSoft = Color3.fromRGB(20, 38, 52),
    Text = Color3.fromRGB(241, 245, 249),
    Muted = Color3.fromRGB(148, 163, 184),
    Success = Color3.fromRGB(52, 211, 153),
    Danger = Color3.fromRGB(248, 113, 113),
}

local TWEEN_FAST = TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local TWEEN_SMOOTH = TweenInfo.new(0.24, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)

local function getGuiParent()
    if typeof(gethui) == "function" then
        local ok, h = pcall(gethui)
        if ok and h then return h end
    end
    local ok, cg = pcall(function()
        local c = game:GetService("CoreGui")
        local f = Instance.new("Folder")
        f.Parent = c
        f:Destroy()
        return c
    end)
    if ok and cg then return cg end
    return lp:WaitForChild("PlayerGui")
end

local function make(cls, props, parent)
    local inst = Instance.new(cls)
    for k, v in pairs(props) do inst[k] = v end
    if parent then inst.Parent = parent end
    return inst
end

local function corner(p, r) return make("UICorner", { CornerRadius = UDim.new(0, r) }, p) end
local function stroke(p, col, trans, thick)
    return make("UIStroke", {
        Color = col or Theme.Border,
        Transparency = trans or 0.45,
        Thickness = thick or 1,
        ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
    }, p)
end

restoreIdentity()
local GUI_NAME = "TreasureMiniHub"
local guiParent = getGuiParent()
local oldGui = guiParent:FindFirstChild(GUI_NAME)
if oldGui then oldGui:Destroy() end

local screenGui = make("ScreenGui", {
    Name = GUI_NAME,
    ResetOnSpawn = false,
    IgnoreGuiInset = true,
    ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
}, guiParent)

-- Main Window
local main = make("Frame", {
    Name = "Main",
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromScale(0.5, 0.5),
    Size = UDim2.fromOffset(310, 268),
    BackgroundColor3 = Theme.Bg,
    ClipsDescendants = true,
}, screenGui)
corner(main, 12)
stroke(main, Theme.Border, 0.3, 1)

-- Responsive Scale (HP / PC)
local uiScale = make("UIScale", { Scale = 1 }, main)
local function updateScale()
    local cam = workspace.CurrentCamera
    if not cam then return end
    local vp = cam.ViewportSize
    if vp.X <= 0 or vp.Y <= 0 then return end
    uiScale.Scale = math.clamp(math.min(1, (vp.X * 0.85) / 310, (vp.Y * 0.8) / 268), 0.55, 1)
end
updateScale()
if workspace.CurrentCamera then
    table.insert(connections, workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(updateScale))
end

-- Top Accent Line
make("Frame", {
    Size = UDim2.new(1, 0, 0, 2),
    BackgroundColor3 = Theme.Accent,
    BorderSizePixel = 0,
    ZIndex = 5,
}, main)

-- Topbar
local topbar = make("Frame", {
    Size = UDim2.new(1, 0, 0, 40),
    BackgroundColor3 = Theme.Topbar,
    BorderSizePixel = 0,
    ZIndex = 3,
}, main)

make("Frame", {
    Size = UDim2.new(1, 0, 0, 1),
    Position = UDim2.new(0, 0, 1, -1),
    BackgroundColor3 = Theme.Border,
    BackgroundTransparency = 0.4,
    BorderSizePixel = 0,
    ZIndex = 4,
}, topbar)

local statusDot = make("Frame", {
    AnchorPoint = Vector2.new(0, 0.5),
    Position = UDim2.new(0, 14, 0.5, 0),
    Size = UDim2.fromOffset(8, 8),
    BackgroundColor3 = Theme.Muted,
    BorderSizePixel = 0,
    ZIndex = 4,
}, topbar)
corner(statusDot, 99)

make("TextLabel", {
    BackgroundTransparency = 1,
    Position = UDim2.fromOffset(28, 0),
    Size = UDim2.new(1, -96, 1, 0),
    Font = Enum.Font.GothamBold,
    Text = "Treasure Hub",
    TextColor3 = Theme.Text,
    TextSize = 14,
    TextXAlignment = Enum.TextXAlignment.Left,
    ZIndex = 4,
}, topbar)

local function makeTopBtn(txt, xOff, hoverCol)
    local b = make("TextButton", {
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, xOff, 0.5, 0),
        Size = UDim2.fromOffset(24, 24),
        BackgroundColor3 = Theme.Card,
        AutoButtonColor = false,
        Font = Enum.Font.GothamBold,
        Text = txt,
        TextColor3 = Theme.Muted,
        TextSize = 13,
        ZIndex = 5,
    }, topbar)
    corner(b, 6)
    b.MouseEnter:Connect(function()
        TweenService:Create(b, TWEEN_FAST, { BackgroundColor3 = Theme.CardHover, TextColor3 = hoverCol }):Play()
    end)
    b.MouseLeave:Connect(function()
        TweenService:Create(b, TWEEN_FAST, { BackgroundColor3 = Theme.Card, TextColor3 = Theme.Muted }):Play()
    end)
    return b
end

local minBtn = makeTopBtn("-", -38, Theme.Text)
local closeBtn = makeTopBtn("X", -10, Theme.Danger)

-- Body Content
local content = make("Frame", {
    BackgroundTransparency = 1,
    Position = UDim2.fromOffset(0, 40),
    Size = UDim2.new(1, 0, 1, -40),
}, main)
make("UIPadding", {
    PaddingTop = UDim.new(0, 10),
    PaddingBottom = UDim.new(0, 10),
    PaddingLeft = UDim.new(0, 12),
    PaddingRight = UDim.new(0, 12),
}, content)
make("UIListLayout", {
    SortOrder = Enum.SortOrder.LayoutOrder,
    Padding = UDim.new(0, 8),
}, content)

-- Helper: Toggle Card
local function createToggleCard(title, desc, defaultVal, order, onToggle)
    local state = defaultVal == true
    local card = make("TextButton", {
        Size = UDim2.new(1, 0, 0, 48),
        BackgroundColor3 = Theme.Card,
        AutoButtonColor = false,
        Text = "",
        LayoutOrder = order,
    }, content)
    corner(card, 9)
    local cStroke = stroke(card, Theme.Border, 0.5, 1)

    make("TextLabel", {
        BackgroundTransparency = 1,
        Position = UDim2.fromOffset(12, 7),
        Size = UDim2.new(1, -68, 0, 16),
        Font = Enum.Font.GothamSemibold,
        Text = title,
        TextColor3 = Theme.Text,
        TextSize = 13,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, card)

    make("TextLabel", {
        BackgroundTransparency = 1,
        Position = UDim2.fromOffset(12, 25),
        Size = UDim2.new(1, -68, 0, 14),
        Font = Enum.Font.Gotham,
        Text = desc,
        TextColor3 = Theme.Muted,
        TextSize = 11,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd,
    }, card)

    local track = make("Frame", {
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, -12, 0.5, 0),
        Size = UDim2.fromOffset(38, 20),
        BackgroundColor3 = state and Theme.Accent or Theme.Topbar,
        BorderSizePixel = 0,
    }, card)
    corner(track, 99)
    local tStroke = stroke(track, state and Theme.Accent or Theme.Border, 0.35, 1)

    local knob = make("Frame", {
        AnchorPoint = Vector2.new(0, 0.5),
        Position = state and UDim2.new(1, -18, 0.5, 0) or UDim2.new(0, 2, 0.5, 0),
        Size = UDim2.fromOffset(16, 16),
        BackgroundColor3 = state and Color3.new(1, 1, 1) or Theme.Muted,
        BorderSizePixel = 0,
    }, track)
    corner(knob, 99)

    local function apply()
        TweenService:Create(track, TWEEN_FAST, { BackgroundColor3 = state and Theme.Accent or Theme.Topbar }):Play()
        TweenService:Create(tStroke, TWEEN_FAST, { Color = state and Theme.Accent or Theme.Border }):Play()
        TweenService:Create(knob, TWEEN_FAST, {
            Position = state and UDim2.new(1, -18, 0.5, 0) or UDim2.new(0, 2, 0.5, 0),
            BackgroundColor3 = state and Color3.new(1, 1, 1) or Theme.Muted,
        }):Play()
    end

    card.MouseEnter:Connect(function()
        TweenService:Create(card, TWEEN_FAST, { BackgroundColor3 = Theme.CardHover }):Play()
        TweenService:Create(cStroke, TWEEN_FAST, { Color = Theme.Accent, Transparency = 0.5 }):Play()
    end)
    card.MouseLeave:Connect(function()
        TweenService:Create(card, TWEEN_FAST, { BackgroundColor3 = Theme.Card }):Play()
        TweenService:Create(cStroke, TWEEN_FAST, { Color = Theme.Border, Transparency = 0.5 }):Play()
    end)
    card.MouseButton1Click:Connect(function()
        state = not state
        apply()
        if onToggle then task.spawn(onToggle, state) end
    end)

    return function(newState)
        state = newState == true
        apply()
    end
end

-- 1) Live Status Card
local statusCard = make("Frame", {
    Size = UDim2.new(1, 0, 0, 56),
    BackgroundColor3 = Theme.Topbar,
    LayoutOrder = 1,
}, content)
corner(statusCard, 9)
stroke(statusCard, Theme.Border, 0.55, 1)

local statusTitleLbl = make("TextLabel", {
    BackgroundTransparency = 1,
    Position = UDim2.fromOffset(12, 8),
    Size = UDim2.new(1, -24, 0, 16),
    Font = Enum.Font.GothamSemibold,
    Text = "Status: Idle",
    TextColor3 = Theme.Accent,
    TextSize = 12,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextTruncate = Enum.TextTruncate.AtEnd,
}, statusCard)

local statusInfoLbl = make("TextLabel", {
    BackgroundTransparency = 1,
    Position = UDim2.fromOffset(12, 27),
    Size = UDim2.new(1, -24, 0, 22),
    Font = Enum.Font.Gotham,
    Text = "Maps: -  |  Pulau: -  |  Dug: 0",
    TextColor3 = Theme.Muted,
    TextSize = 11,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextTruncate = Enum.TextTruncate.AtEnd,
}, statusCard)

-- 2) Map Batch Selector (1 / 10 / 25 / Max)
local batchRow = make("Frame", {
    Size = UDim2.new(1, 0, 0, 34),
    BackgroundColor3 = Theme.Card,
    LayoutOrder = 2,
}, content)
corner(batchRow, 9)
stroke(batchRow, Theme.Border, 0.55, 1)

make("TextLabel", {
    BackgroundTransparency = 1,
    Position = UDim2.fromOffset(12, 0),
    Size = UDim2.new(0, 92, 1, 0),
    Font = Enum.Font.GothamSemibold,
    Text = "Map Amount",
    TextColor3 = Theme.Text,
    TextSize = 12,
    TextXAlignment = Enum.TextXAlignment.Left,
}, batchRow)

local batchHolder = make("Frame", {
    BackgroundTransparency = 1,
    AnchorPoint = Vector2.new(1, 0.5),
    Position = UDim2.new(1, -8, 0.5, 0),
    Size = UDim2.fromOffset(168, 24),
}, batchRow)
make("UIListLayout", {
    FillDirection = Enum.FillDirection.Horizontal,
    HorizontalAlignment = Enum.HorizontalAlignment.Right,
    VerticalAlignment = Enum.VerticalAlignment.Center,
    Padding = UDim.new(0, 4),
}, batchHolder)

local batchButtons = {}
local function refreshBatchButtons()
    for opt, btn in pairs(batchButtons) do
        local sel = (opt == selectedMapBatch)
        btn.BackgroundColor3 = sel and Theme.AccentSoft or Theme.Topbar
        btn.TextColor3 = sel and Theme.Accent or Theme.Muted
        local st = btn:FindFirstChildOfClass("UIStroke")
        if st then
            st.Color = sel and Theme.Accent or Theme.Border
            st.Transparency = sel and 0.35 or 0.6
        end
    end
end

for idx, opt in ipairs({ "1", "10", "25", "Max" }) do
    local b = make("TextButton", {
        Size = UDim2.fromOffset(38, 22),
        BackgroundColor3 = Theme.Topbar,
        AutoButtonColor = false,
        Font = Enum.Font.GothamBold,
        Text = opt,
        TextColor3 = Theme.Muted,
        TextSize = 11,
        LayoutOrder = idx,
    }, batchHolder)
    corner(b, 6)
    stroke(b, Theme.Border, 0.6, 1)
    b.MouseButton1Click:Connect(function()
        selectedMapBatch = opt
        refreshBatchButtons()
    end)
    batchButtons[opt] = b
end
refreshBatchButtons()

-- Minimized Floating Pill
local savedMainPos = main.Position
local savedPillPos = UDim2.new(0.5, 0, 0, 16)
local isMinimized = false
local isHidden = false

local pill = make("TextButton", {
    Name = "MiniPill",
    AnchorPoint = Vector2.new(0.5, 0),
    Position = savedPillPos,
    AutomaticSize = Enum.AutomaticSize.X,
    Size = UDim2.fromOffset(0, 32),
    BackgroundColor3 = Theme.Bg,
    AutoButtonColor = false,
    Text = "",
    Visible = false,
    ZIndex = 30,
}, screenGui)
corner(pill, 99)
stroke(pill, Theme.Accent, 0.3, 1.3)
make("UIPadding", { PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 12) }, pill)

local pillLabel = make("TextLabel", {
    BackgroundTransparency = 1,
    AutomaticSize = Enum.AutomaticSize.X,
    Size = UDim2.new(0, 0, 1, 0),
    Font = Enum.Font.GothamBold,
    Text = "Treasure Hub  •  OFF",
    TextColor3 = Theme.Text,
    TextSize = 12,
    ZIndex = 31,
}, pill)

-- Update UI Status Helper (Identity-Safe)
local function refreshStatusUI(statusText)
    if statusText then currentStatusText = statusText end
    local th, maps, active = getTreasureState()
    local isl = (active and th and th.Island) or "-"
    restoreIdentity()
    if not alive or not screenGui.Parent then return end
    statusTitleLbl.Text = "Status: " .. tostring(currentStatusText)
    statusInfoLbl.Text = string.format("Maps: %d  |  Pulau: %s  |  Dug: %d", maps, tostring(isl), sessionDugCount)
    statusDot.BackgroundColor3 = autoTreasureEnabled and Theme.Success or Theme.Muted
    pillLabel.Text = autoTreasureEnabled
        and ("Treasure Hub  •  ON (" .. tostring(maps) .. " Map)")
        or "Treasure Hub  •  OFF"
end

--// Treasure Hunter Core Logic (Teleport 1x + Jalan 10 Stud Tanpa Lompat + 100% Perfect Dig)
local function pickMapAmount(ownedCount)
    if selectedMapBatch == "Max" then
        if ownedCount >= 25 then return 25 end
        if ownedCount >= 10 then return 10 end
        return 1
    end
    local want = tonumber(selectedMapBatch) or 1
    if ownedCount >= want then return want end
    if ownedCount >= 10 then return 10 end
    return 1
end

local function hasGroundAt(spot)
    local char = lp and lp.Character
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.FilterDescendantsInstances = char and { char } or {}
    return workspace:Raycast(spot + Vector3.new(0, 6, 0), Vector3.new(0, -18, 0), params) ~= nil
end

local function walkToPoint(targetPos, stopDist, maxTime)
    local char = lp and lp.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    if not hum then
        task.wait(0.35)
        return
    end
    hum:MoveTo(targetPos)
    local t = 0
    while t < (maxTime or 1.3) and autoTreasureEnabled and alive do
        local hrp = getHRP()
        if not hrp then break end
        local d = Vector3.new(hrp.Position.X - targetPos.X, 0, hrp.Position.Z - targetPos.Z).Magnitude
        if d <= (stopDist or 2.2) then break end
        hum:MoveTo(targetPos)
        task.wait(0.1)
        t = t + 0.1
    end
end

local function teleportOnceToX(th, spot)
    local char = lp and lp.Character
    local hrp = getHRP()
    if not (char and hrp and typeof(spot) == "Vector3") then return false end

    if (hrp.Position - spot).Magnitude <= 12 and hasGroundAt(spot) then
        return true
    end

    refreshStatusUI("Teleport ke " .. tostring(th.Island or "X") .. "...")

    if not hasGroundAt(spot) then
        pcall(function()
            if lp and lp.RequestStreamAroundAsync then
                lp:RequestStreamAroundAsync(spot)
            end
        end)
        hrp.Anchored = true
        char:PivotTo(CFrame.new(spot + Vector3.new(0, 3, 0)))
        local t = 0
        while t < 2.0 and not hasGroundAt(spot) and autoTreasureEnabled and alive do
            task.wait(0.15)
            t = t + 0.15
        end
        hrp.Anchored = false
        if not hasGroundAt(spot) and th.Island and islandLandingByName[th.Island] then
            char:PivotTo(CFrame.new(islandLandingByName[th.Island] + Vector3.new(0, 4, 0)))
            task.wait(0.8)
            char = lp.Character
            hrp = getHRP()
            if not (char and hrp) then return false end
        end
    end

    hrp.Anchored = false
    char:PivotTo(CFrame.new(spot + Vector3.new(0, 3, 0)))
    task.wait(0.2)
    return true
end

local function walkStepToX(spot, offsetVec)
    walkToPoint(spot + (offsetVec or Vector3.new(10, 0, 0)), 2.2, 1.3)
    walkToPoint(spot, 2.0, 1.3)
    task.wait(0.15)
end

local function runPerfectDigSession(th)
    if not (THBegin and THHit and okTHCfg and type(TreasureHuntConfig) == "table") then
        return false
    end
    if type(th) ~= "table" or type(th.X) ~= "number" or type(th.Y) ~= "number" or type(th.Z) ~= "number" then
        return false
    end

    local spot = Vector3.new(th.X, th.Y, th.Z)
    if not teleportOnceToX(th, spot) then return false end

    local walkOffsets = {
        Vector3.new(10, 0, 0),
        Vector3.new(0, 0, 10),
        Vector3.new(-10, 0, 0),
    }
    refreshStatusUI("Jalan sync ke X...")
    walkStepToX(spot, walkOffsets[1])

    local res = nil
    for attempt = 1, 3 do
        if not autoTreasureEnabled or not alive then break end
        digEndedFlag = false
        local okB, r = pcall(function() return THBegin:InvokeServer() end)
        if okB and type(r) == "table" and not r.Error and r.Ok ~= false and r.Success ~= false then
            res = r
            break
        end
        local hrp = getHRP()
        if not hrp or (hrp.Position - spot).Magnitude > 20 then
            teleportOnceToX(th, spot)
        end
        walkStepToX(spot, walkOffsets[(attempt % #walkOffsets) + 1])
    end

    if type(res) ~= "table" then return false end

    local sessionId = res.Id or res.SessionId or (type(res.Session) == "table" and (res.Session.Id or res.Session.SessionId))
    local round = res.Round or (type(res.Session) == "table" and res.Session.Round)
    if not (sessionId and type(round) == "table") then return false end

    activeDigSessionId = sessionId
    local minInterval = (okDigCfg and type(DigConfig) == "table" and tonumber(DigConfig.MinHitInterval)) or 0.16
    local lastHitTime = 0
    local hitsDone = 0

    refreshStatusUI("Perfect Digging di " .. tostring(th.Island or "Map") .. "...")

    while autoTreasureEnabled and alive and not digEndedFlag and type(round) == "table" do
        local hitTime = nil
        local waitStart = tick()
        while autoTreasureEnabled and alive and not digEndedFlag and (tick() - waitStart) < 12 do
            local now = workspace:GetServerTimeNow()
            local epoch = tonumber(round.Epoch) or 0
            if now >= epoch and (now - lastHitTime) >= (minInterval + 0.02) then
                local isPerf = false
                if type(TreasureHuntConfig.IsPerfect) == "function" then
                    local okP, val = pcall(TreasureHuntConfig.IsPerfect, round, now)
                    isPerf = okP and val == true
                elseif okDigCfg and type(DigConfig) == "table" and type(DigConfig.Cursor) == "function" then
                    local okC, cur = pcall(DigConfig.Cursor, round, now)
                    if okC and type(cur) == "number" and round.Center and round.Width then
                        isPerf = math.abs(cur - round.Center) <= (round.Width * (TreasureHuntConfig.PerfectShare or 0.4) / 2)
                    end
                end
                if isPerf then
                    hitTime = now
                    break
                end
            end
            RunService.Heartbeat:Wait()
        end

        if not hitTime or not autoTreasureEnabled or not alive or digEndedFlag then break end

        lastHitTime = hitTime
        local okH, hitRes = pcall(function()
            return THHit:InvokeServer(sessionId, round.Sequence, hitTime)
        end)
        if not okH or type(hitRes) ~= "table" then break end

        hitsDone = hitsDone + 1
        if hitRes.Ok == false or hitRes.Success == false or hitRes.Done or hitRes.Completed or hitRes.Finished or hitRes.Ended then
            break
        end

        local nextRound = hitRes.Round or hitRes.NextRound
        if type(nextRound) ~= "table" then break end
        round = nextRound
    end

    if (not autoTreasureEnabled or not alive) and activeDigSessionId and THCancel then
        local sid = activeDigSessionId
        activeDigSessionId = nil
        pcall(function() THCancel:InvokeServer(sid) end)
    end
    activeDigSessionId = nil

    if hitsDone > 0 then
        sessionDugCount = sessionDugCount + 1
        refreshStatusUI("Selesai! (" .. hitsDone .. "x Perfect Hit)")
    end
    return hitsDone > 0
end

-- 3) Toggle: Auto Treasure Hunter
createToggleCard(
    "Auto Treasure Hunter",
    "Auto UseMap, Teleport X & 100% Perfect Dig",
    false,
    3,
    function(enabled)
        autoTreasureEnabled = enabled
        if not enabled then
            local hrp = getHRP()
            if hrp then hrp.Anchored = false end
            if activeDigSessionId and THCancel then
                local sid = activeDigSessionId
                activeDigSessionId = nil
                pcall(function() THCancel:InvokeServer(sid) end)
            end
            refreshStatusUI("Idle")
            return
        end

        refreshStatusUI("Memulai...")
        task.spawn(function()
            while autoTreasureEnabled and alive do
                local th, mapCount, hasActive = getTreasureState()
                if not hasActive then
                    if mapCount <= 0 then
                        refreshStatusUI("Menunggu Treasure Map...")
                        task.wait(2.5)
                    elseif THUseMap then
                        refreshStatusUI("Menggunakan Map...")
                        local amt = pickMapAmount(mapCount)
                        local okU, uRes = pcall(function() return THUseMap:InvokeServer(amt) end)
                        if not okU or (type(uRes) == "table" and (uRes.Ok == false or uRes.Success == false or uRes.Error)) then
                            local msg = type(uRes) == "table" and (uRes.Reason or uRes.Error or uRes.Message)
                            refreshStatusUI(msg and tostring(msg) or "Gagal pakai map")
                            task.wait(3)
                        else
                            local t = 0
                            while t < 2.5 and autoTreasureEnabled and alive do
                                local _, _, act = getTreasureState()
                                if act then break end
                                task.wait(0.15)
                                t = t + 0.15
                            end
                        end
                    else
                        task.wait(2)
                    end
                else
                    runPerfectDigSession(th)
                    task.wait(0.8)
                end
            end
        end)
    end
)

-- 4) Toggle: Anti-AFK (Default ON)
createToggleCard(
    "Anti-AFK",
    "Mencegah kick 20 menit diam (otomatis ON)",
    true,
    4,
    function(enabled)
        setAntiAfk(enabled)
    end
)
setAntiAfk(true)

--// Dragging (Main Window & Minimized Pill)
local function bindDrag(handle, target, onMove, onDragFlag)
    local dragging, dragStart, startPos = false, nil, nil
    table.insert(connections, handle.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            if onDragFlag then onDragFlag(false) end
            dragStart = input.Position
            startPos = target.Position
            local endConn
            endConn = input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End then
                    dragging = false
                    if endConn then endConn:Disconnect() end
                end
            end)
        end
    end))
    table.insert(connections, UserInputService.InputChanged:Connect(function(input)
        if not dragging or not dragStart or not startPos then return end
        if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
            local delta = input.Position - dragStart
            if onDragFlag and (math.abs(delta.X) > 6 or math.abs(delta.Y) > 6) then
                onDragFlag(true)
            end
            local nextPos = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
            target.Position = nextPos
            if onMove then onMove(nextPos) end
        end
    end))
end

local pillDragged = false
bindDrag(topbar, main, function(p) savedMainPos = p end)
bindDrag(pill, pill, function(p) savedPillPos = p end, function(f) pillDragged = f end)

--// Minimize / Restore / Close / Keybind (RightShift)
local function setMinimized(state)
    isMinimized = state == true
    restoreIdentity()
    if isMinimized then
        main.Visible = false
        pill.Position = savedPillPos
        pill.Visible = true
    else
        pill.Visible = false
        main.Position = savedMainPos
        main.Visible = true
    end
end

minBtn.MouseButton1Click:Connect(function()
    setMinimized(true)
end)

pill.MouseButton1Click:Connect(function()
    if not pillDragged then
        setMinimized(false)
    end
end)

closeBtn.MouseButton1Click:Connect(function()
    alive = false
    autoTreasureEnabled = false
    setAntiAfk(false)
    local hrp = getHRP()
    if hrp then hrp.Anchored = false end
    if activeDigSessionId and THCancel then
        local sid = activeDigSessionId
        activeDigSessionId = nil
        task.spawn(function() pcall(function() THCancel:InvokeServer(sid) end) end)
    end
    for _, c in ipairs(connections) do
        if c and c.Connected then c:Disconnect() end
    end
    connections = {}
    restoreIdentity()
    if screenGui then screenGui:Destroy() end
end)

table.insert(connections, UserInputService.InputBegan:Connect(function(input, gp)
    if gp or not alive then return end
    if input.KeyCode == Enum.KeyCode.RightShift then
        isHidden = not isHidden
        restoreIdentity()
        screenGui.Enabled = not isHidden
    end
end))

-- Live status refresher (tiap 2 detik, ringan)
task.spawn(function()
    while alive do
        pcall(refreshStatusUI)
        task.wait(2)
    end
end)
