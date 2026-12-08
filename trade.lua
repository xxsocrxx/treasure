--// ============================================================
--// AUTO TRADE MINI HUB (STANDALONE)
--// Khusus Pets | Max 40/Trade | Filter Mutasi | Auto Ready & Confirm
--// ============================================================

if type(_G.__AutoTradeMiniHubCleanup) == "function" then
    pcall(_G.__AutoTradeMiniHubCleanup)
end

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local CoreGui = game:GetService("CoreGui")

local LocalPlayer = Players.LocalPlayer

--// Identity helper (anti error "lacking capability Plugin" saat update UI)
local function elevateIdentity()
    if type(setthreadidentity) == "function" then
        pcall(setthreadidentity, 8)
    elseif type(setidentity) == "function" then
        pcall(setidentity, 8)
    end
end

local function safeParentGui(gui)
    elevateIdentity()
    if type(gethui) == "function" then
        local ok, hui = pcall(gethui)
        if ok and hui then
            gui.Parent = hui
            return
        end
    end
    local ok = pcall(function() gui.Parent = CoreGui end)
    if not ok then
        gui.Parent = LocalPlayer:WaitForChild("PlayerGui")
    end
end

--// Remotes & DataController
local function waitPath(root, ...)
    local cur = root
    for i = 1, select("#", ...) do
        if not cur then return nil end
        cur = cur:WaitForChild(select(i, ...), 10)
    end
    return cur
end

local TradingService = waitPath(ReplicatedStorage, "RemoteServices", "TradingService")
local TradeRequested = TradingService and waitPath(TradingService, "RE", "TradeRequested")
local TradeUpdate = TradingService and waitPath(TradingService, "RE", "TradeUpdate")

local okDC, DataController = pcall(function()
    return require(ReplicatedStorage.Controllers.Core.DataController)
end)

local function getProfileData()
    if not okDC or not DataController or not DataController.GetReplica then return nil end
    local ok, replica = pcall(function() return DataController.GetReplica() end)
    return ok and replica and replica.Data or nil
end

--// ============================================================
--// STATE
--// ============================================================
local destroyed = false
local connections = {}

local function trackConn(conn)
    if conn then table.insert(connections, conn) end
    return conn
end

local mutationFilters = {
    Normal = true,
    Gold = false,
    Shiny = false,
    Diamond = false,
    Rainbow = false,
}

local selectedPetNames = {} -- [petName] = true
local targetUserId = nil
local targetDisplayName = nil
local maxPerTrade = 40

local autoTradeSender = false
local autoTradeReceiver = false

--// Trade Session State
local tradeActive = false
local tradePartnerId = nil
local tradeRevision = 0
local tradeOfferSent = false
local tradeReadyUnlockAt = 0
local tradeMyLocked = false
local tradeInReview = false
local tradeMyConfirmed = false
local lastOfferBatchCount = 0
local totalTradedCount = 0
local lastStatusTitle = "Idle"
local lastStatusDetail = "Pilih target player & pet, lalu nyalakan Auto Trade."

--// ============================================================
--// PET SCANNING & MUTATION MATCHING
--// ============================================================
local function classifyTier(tierValue)
    if tierValue == nil or tierValue == "" then
        return "Normal"
    end
    local t = string.lower(tostring(tierValue))
    if t == "normal" or t == "none" or t == "regular" then
        return "Normal"
    elseif t:find("gold") then
        return "Gold"
    elseif t:find("shiny") then
        return "Shiny"
    elseif t:find("diamond") then
        return "Diamond"
    elseif t:find("rainbow") then
        return "Rainbow"
    end
    return "Normal"
end

local function isPetTradeable(pet, uid, equippedSet)
    if type(pet) ~= "table" then return false end
    -- Skip Equipped
    if pet.Equip == true or equippedSet[uid] then return false end
    -- Skip Frozen / At sea
    if pet.Frozen ~= nil then return false end
    -- Skip Locked
    if pet.Locked == true then return false end
    -- Cek filter mutasi
    local tierKey = classifyTier(pet.Tier)
    if not mutationFilters[tierKey] then return false end
    return true
end

local function buildEquippedSet(petsData)
    local set = {}
    if type(petsData) == "table" and type(petsData.Equipped) == "table" then
        for _, uid in pairs(petsData.Equipped) do
            if type(uid) == "string" then
                set[uid] = true
            end
        end
    end
    return set
end

-- Return:
--   groups: { { Name = "...", Count = N, Tiers = { Normal = x, ... } }, ... }
--   matchingUids: { uid1, uid2, ... } (hanya pet yang namanya dicentang di selectedPetNames)
local function scanTradeablePets()
    local data = getProfileData()
    local petsData = data and data.Pets
    local owned = petsData and petsData.Owned
    if type(owned) ~= "table" then
        return {}, {}
    end

    local equippedSet = buildEquippedSet(petsData)
    local byName = {}
    local matchingList = {}

    for uid, pet in pairs(owned) do
        local realUid = (type(pet) == "table" and type(pet.Id) == "string" and pet.Id) or tostring(uid)
        if isPetTradeable(pet, realUid, equippedSet) then
            local petName = tostring(pet.Name or pet.Nickname or "Unknown Pet")
            local entry = byName[petName]
            if not entry then
                entry = { Name = petName, Count = 0, Power = tonumber(pet.Power) or 0 }
                byName[petName] = entry
            end
            entry.Count += 1
            if (tonumber(pet.Power) or 0) > entry.Power then
                entry.Power = tonumber(pet.Power) or 0
            end

            if selectedPetNames[petName] then
                table.insert(matchingList, {
                    Uid = realUid,
                    Name = petName,
                    Power = tonumber(pet.Power) or 0,
                })
            end
        end
    end

    local groups = {}
    for _, entry in pairs(byName) do
        table.insert(groups, entry)
    end
    table.sort(groups, function(a, b)
        if a.Count ~= b.Count then return a.Count > b.Count end
        return a.Name < b.Name
    end)

    -- Urutkan dari power kecil ke besar biar konsisten
    table.sort(matchingList, function(a, b)
        if a.Name ~= b.Name then return a.Name < b.Name end
        return a.Power < b.Power
    end)

    local uids = {}
    for _, item in ipairs(matchingList) do
        table.insert(uids, item.Uid)
    end

    return groups, uids
end

--// ============================================================
--// UI BUILDER (Midnight Mini Standalone)
--// ============================================================
local Theme = {
    Bg = Color3.fromRGB(14, 16, 22),
    Topbar = Color3.fromRGB(19, 22, 31),
    Card = Color3.fromRGB(22, 26, 36),
    CardHover = Color3.fromRGB(30, 36, 50),
    Border = Color3.fromRGB(46, 55, 74),
    Accent = Color3.fromRGB(56, 189, 248),
    AccentDim = Color3.fromRGB(24, 52, 72),
    Success = Color3.fromRGB(52, 211, 153),
    Warning = Color3.fromRGB(251, 191, 36),
    Danger = Color3.fromRGB(248, 113, 113),
    Text = Color3.fromRGB(241, 245, 249),
    Subtext = Color3.fromRGB(148, 163, 184),
    Muted = Color3.fromRGB(100, 116, 139),
}

local function make(className, props, children)
    local inst = Instance.new(className)
    local parent = nil
    for k, v in pairs(props) do
        if k == "Parent" then
            parent = v
        else
            inst[k] = v
        end
    end
    if children then
        for _, child in ipairs(children) do
            child.Parent = inst
        end
    end
    if parent then inst.Parent = parent end
    return inst
end

local function tween(inst, t, props)
    local tw = TweenService:Create(inst, TweenInfo.new(t, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), props)
    tw:Play()
    return tw
end

-- Hapus GUI lama jika ada
pcall(function()
    elevateIdentity()
    local roots = { CoreGui, LocalPlayer:FindFirstChild("PlayerGui") }
    if type(gethui) == "function" then
        local ok, hui = pcall(gethui)
        if ok and hui then table.insert(roots, 1, hui) end
    end
    for _, r in ipairs(roots) do
        if r then
            local old = r:FindFirstChild("AutoTradeMiniHub")
            if old then old:Destroy() end
        end
    end
end)

local ScreenGui = make("ScreenGui", {
    Name = "AutoTradeMiniHub",
    ResetOnSpawn = false,
    ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
    IgnoreGuiInset = true,
})
safeParentGui(ScreenGui)

-- Responsive UIScale
local UIScale = make("UIScale", { Scale = 1, Parent = ScreenGui })
local function updateScale()
    local cam = workspace.CurrentCamera
    if not cam then return end
    local vp = cam.ViewportSize
    local s = math.clamp(math.min(vp.X / 1280, vp.Y / 720), 0.72, 1.05)
    if vp.X < 750 then
        s = math.clamp(vp.Y / 620, 0.72, 0.92)
    end
    UIScale.Scale = s
end
updateScale()
if workspace.CurrentCamera then
    trackConn(workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(updateScale))
end

-- Main Window
local MainFrame = make("Frame", {
    Name = "MainFrame",
    Size = UDim2.fromOffset(355, 510),
    Position = UDim2.new(0.5, -177, 0.5, -255),
    BackgroundColor3 = Theme.Bg,
    BorderSizePixel = 0,
    ClipsDescendants = true,
    Parent = ScreenGui,
}, {
    make("UICorner", { CornerRadius = UDim.new(0, 12) }),
    make("UIStroke", { Color = Theme.Border, Thickness = 1.2 }),
})

-- Floating Pill (saat Minimize)
local PillBtn = make("TextButton", {
    Name = "MinimizedPill",
    Size = UDim2.fromOffset(170, 34),
    Position = UDim2.new(0.5, -85, 0, 18),
    BackgroundColor3 = Theme.Topbar,
    Text = "  Auto Trade Hub",
    TextColor3 = Theme.Text,
    Font = Enum.Font.GothamBold,
    TextSize = 12,
    TextXAlignment = Enum.TextXAlignment.Left,
    Visible = false,
    AutoButtonColor = false,
    Parent = ScreenGui,
}, {
    make("UICorner", { CornerRadius = UDim.new(1, 0) }),
    make("UIStroke", { Color = Theme.Accent, Thickness = 1.2 }),
})

local PillDot = make("Frame", {
    Size = UDim2.fromOffset(8, 8),
    Position = UDim2.new(1, -18, 0.5, -4),
    BackgroundColor3 = Theme.Muted,
    BorderSizePixel = 0,
    Parent = PillBtn,
}, {
    make("UICorner", { CornerRadius = UDim.new(1, 0) }),
})

-- Topbar
local Topbar = make("Frame", {
    Name = "Topbar",
    Size = UDim2.new(1, 0, 0, 42),
    BackgroundColor3 = Theme.Topbar,
    BorderSizePixel = 0,
    Parent = MainFrame,
}, {
    make("Frame", {
        Size = UDim2.new(1, 0, 0, 1),
        Position = UDim2.new(0, 0, 1, -1),
        BackgroundColor3 = Theme.Border,
        BorderSizePixel = 0,
    }),
})

make("TextLabel", {
    Size = UDim2.new(1, -90, 0, 20),
    Position = UDim2.fromOffset(14, 5),
    BackgroundTransparency = 1,
    Text = "Auto Trade Hub",
    TextColor3 = Theme.Text,
    Font = Enum.Font.GothamBold,
    TextSize = 14,
    TextXAlignment = Enum.TextXAlignment.Left,
    Parent = Topbar,
})

make("TextLabel", {
    Size = UDim2.new(1, -90, 0, 14),
    Position = UDim2.fromOffset(14, 23),
    BackgroundTransparency = 1,
    Text = "Pets • Max 40 • Skip Equip & At Sea",
    TextColor3 = Theme.Subtext,
    Font = Enum.Font.Gotham,
    TextSize = 10,
    TextXAlignment = Enum.TextXAlignment.Left,
    Parent = Topbar,
})

local function makeTopBtn(text, offsetX, hoverColor)
    local btn = make("TextButton", {
        Size = UDim2.fromOffset(26, 26),
        Position = UDim2.new(1, offsetX, 0.5, -13),
        BackgroundColor3 = Theme.Card,
        Text = text,
        TextColor3 = Theme.Text,
        Font = Enum.Font.GothamBold,
        TextSize = 13,
        AutoButtonColor = false,
        Parent = Topbar,
    }, {
        make("UICorner", { CornerRadius = UDim.new(0, 7) }),
    })
    btn.MouseEnter:Connect(function() tween(btn, 0.12, { BackgroundColor3 = hoverColor }) end)
    btn.MouseLeave:Connect(function() tween(btn, 0.12, { BackgroundColor3 = Theme.Card }) end)
    return btn
end

local MinBtn = makeTopBtn("-", -64, Theme.CardHover)
local CloseBtn = makeTopBtn("X", -34, Theme.Danger)

-- Dragging helper (MainFrame & PillBtn)
local function makeDraggable(handle, target)
    local dragging = false
    local dragStart, startPos
    trackConn(handle.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            dragStart = input.Position
            startPos = target.Position
        end
    end))
    trackConn(UserInputService.InputChanged:Connect(function(input)
        if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
            local delta = (input.Position - dragStart) / math.max(0.1, UIScale.Scale)
            target.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
        end
    end))
    trackConn(UserInputService.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging = false
        end
    end))
end
makeDraggable(Topbar, MainFrame)
makeDraggable(PillBtn, PillBtn)

-- Scrollable Content
local Body = make("ScrollingFrame", {
    Name = "Body",
    Size = UDim2.new(1, 0, 1, -42),
    Position = UDim2.fromOffset(0, 42),
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    ScrollBarThickness = 4,
    ScrollBarImageColor3 = Theme.Border,
    CanvasSize = UDim2.new(0, 0, 0, 0),
    AutomaticCanvasSize = Enum.AutomaticSize.Y,
    Parent = MainFrame,
}, {
    make("UIPadding", {
        PaddingTop = UDim.new(0, 10),
        PaddingBottom = UDim.new(0, 12),
        PaddingLeft = UDim.new(0, 12),
        PaddingRight = UDim.new(0, 12),
    }),
    make("UIListLayout", {
        Padding = UDim.new(0, 8),
        SortOrder = Enum.SortOrder.LayoutOrder,
    }),
})

local orderCounter = 0
local function nextOrder()
    orderCounter += 1
    return orderCounter
end

local function createSectionTitle(text)
    return make("TextLabel", {
        Size = UDim2.new(1, 0, 0, 16),
        BackgroundTransparency = 1,
        Text = string.upper(text),
        TextColor3 = Theme.Accent,
        Font = Enum.Font.GothamBold,
        TextSize = 10,
        TextXAlignment = Enum.TextXAlignment.Left,
        LayoutOrder = nextOrder(),
        Parent = Body,
    })
end

local function createToggleRow(labelText, defaultVal, callback)
    local state = defaultVal == true
    local card = make("TextButton", {
        Size = UDim2.new(1, 0, 0, 34),
        BackgroundColor3 = Theme.Card,
        Text = "",
        AutoButtonColor = false,
        LayoutOrder = nextOrder(),
        Parent = Body,
    }, {
        make("UICorner", { CornerRadius = UDim.new(0, 8) }),
        make("UIStroke", { Color = Theme.Border, Thickness = 1 }),
    })

    make("TextLabel", {
        Size = UDim2.new(1, -60, 1, 0),
        Position = UDim2.fromOffset(10, 0),
        BackgroundTransparency = 1,
        Text = labelText,
        TextColor3 = Theme.Text,
        Font = Enum.Font.GothamMedium,
        TextSize = 11.5,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd,
        Parent = card,
    })

    local track = make("Frame", {
        Size = UDim2.fromOffset(36, 18),
        Position = UDim2.new(1, -46, 0.5, -9),
        BackgroundColor3 = state and Theme.Accent or Theme.Border,
        BorderSizePixel = 0,
        Parent = card,
    }, {
        make("UICorner", { CornerRadius = UDim.new(1, 0) }),
    })

    local knob = make("Frame", {
        Size = UDim2.fromOffset(14, 14),
        Position = state and UDim2.fromOffset(20, 2) or UDim2.fromOffset(2, 2),
        BackgroundColor3 = Theme.Text,
        BorderSizePixel = 0,
        Parent = track,
    }, {
        make("UICorner", { CornerRadius = UDim.new(1, 0) }),
    })

    local function setState(newVal, silent)
        state = newVal == true
        elevateIdentity()
        tween(track, 0.14, { BackgroundColor3 = state and Theme.Accent or Theme.Border })
        tween(knob, 0.14, { Position = state and UDim2.fromOffset(20, 2) or UDim2.fromOffset(2, 2) })
        if not silent and callback then
            callback(state)
        end
    end

    card.MouseButton1Click:Connect(function()
        setState(not state, false)
    end)

    return {
        Set = setState,
        Get = function() return state end,
    }
end

--// 1. LIVE STATUS CARD
local StatusCard = make("Frame", {
    Size = UDim2.new(1, 0, 0, 56),
    BackgroundColor3 = Theme.Card,
    BorderSizePixel = 0,
    LayoutOrder = nextOrder(),
    Parent = Body,
}, {
    make("UICorner", { CornerRadius = UDim.new(0, 9) }),
    make("UIStroke", { Color = Theme.Border, Thickness = 1 }),
})

local StatusTitle = make("TextLabel", {
    Size = UDim2.new(1, -20, 0, 18),
    Position = UDim2.fromOffset(10, 6),
    BackgroundTransparency = 1,
    Text = "Status: Idle",
    TextColor3 = Theme.Accent,
    Font = Enum.Font.GothamBold,
    TextSize = 12,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextTruncate = Enum.TextTruncate.AtEnd,
    Parent = StatusCard,
})

local StatusDetail = make("TextLabel", {
    Size = UDim2.new(1, -20, 0, 28),
    Position = UDim2.fromOffset(10, 24),
    BackgroundTransparency = 1,
    Text = lastStatusDetail,
    TextColor3 = Theme.Subtext,
    Font = Enum.Font.Gotham,
    TextSize = 10.5,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextYAlignment = Enum.TextYAlignment.Top,
    TextWrapped = true,
    Parent = StatusCard,
})

local function setStatus(title, detail, color)
    lastStatusTitle = title
    lastStatusDetail = detail
    if destroyed then return end
    elevateIdentity()
    pcall(function()
        StatusTitle.Text = "Status: " .. tostring(title)
        StatusTitle.TextColor3 = color or Theme.Accent
        StatusDetail.Text = tostring(detail)
        PillDot.BackgroundColor3 = (autoTradeSender or autoTradeReceiver) and Theme.Success or Theme.Muted
    end)
end

--// 2. TARGET PLAYER (SCAN SERVER)
createSectionTitle("1. Target Player (Server)")

local PlayerHeader = make("Frame", {
    Size = UDim2.new(1, 0, 0, 28),
    BackgroundTransparency = 1,
    LayoutOrder = nextOrder(),
    Parent = Body,
})

local SelectedPlayerLabel = make("TextLabel", {
    Size = UDim2.new(1, -78, 1, 0),
    BackgroundColor3 = Theme.Card,
    Text = "  Target: (Belum dipilih)",
    TextColor3 = Theme.Subtext,
    Font = Enum.Font.GothamMedium,
    TextSize = 11,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextTruncate = Enum.TextTruncate.AtEnd,
    Parent = PlayerHeader,
}, {
    make("UICorner", { CornerRadius = UDim.new(0, 7) }),
    make("UIStroke", { Color = Theme.Border, Thickness = 1 }),
})

local RefreshPlayerBtn = make("TextButton", {
    Size = UDim2.fromOffset(72, 28),
    Position = UDim2.new(1, -72, 0, 0),
    BackgroundColor3 = Theme.AccentDim,
    Text = "Refresh",
    TextColor3 = Theme.Accent,
    Font = Enum.Font.GothamBold,
    TextSize = 11,
    AutoButtonColor = false,
    Parent = PlayerHeader,
}, {
    make("UICorner", { CornerRadius = UDim.new(0, 7) }),
    make("UIStroke", { Color = Theme.Accent, Thickness = 1 }),
})

local PlayerListFrame = make("ScrollingFrame", {
    Size = UDim2.new(1, 0, 0, 86),
    BackgroundColor3 = Theme.Card,
    BorderSizePixel = 0,
    ScrollBarThickness = 3,
    ScrollBarImageColor3 = Theme.Border,
    CanvasSize = UDim2.new(0, 0, 0, 0),
    AutomaticCanvasSize = Enum.AutomaticSize.Y,
    LayoutOrder = nextOrder(),
    Parent = Body,
}, {
    make("UICorner", { CornerRadius = UDim.new(0, 8) }),
    make("UIStroke", { Color = Theme.Border, Thickness = 1 }),
    make("UIPadding", { PaddingTop = UDim.new(0, 4), PaddingBottom = UDim.new(0, 4), PaddingLeft = UDim.new(0, 4), PaddingRight = UDim.new(0, 4) }),
    make("UIListLayout", { Padding = UDim.new(0, 3) }),
})

local function refreshPlayerList()
    if destroyed then return end
    elevateIdentity()
    for _, ch in ipairs(PlayerListFrame:GetChildren()) do
        if ch:IsA("TextButton") or ch:IsA("TextLabel") then ch:Destroy() end
    end

    local others = {}
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LocalPlayer then
            table.insert(others, plr)
        end
    end
    table.sort(others, function(a, b) return a.Name:lower() < b.Name:lower() end)

    if #others == 0 then
        make("TextLabel", {
            Size = UDim2.new(1, 0, 0, 24),
            BackgroundTransparency = 1,
            Text = "Tidak ada player lain di server.",
            TextColor3 = Theme.Muted,
            Font = Enum.Font.Gotham,
            TextSize = 11,
            Parent = PlayerListFrame,
        })
        return
    end

    for _, plr in ipairs(others) do
        local isSel = (targetUserId == plr.UserId)
        local label = (plr.DisplayName ~= plr.Name)
            and (plr.DisplayName .. " (@" .. plr.Name .. ")")
            or plr.Name
        local btn = make("TextButton", {
            Size = UDim2.new(1, 0, 0, 24),
            BackgroundColor3 = isSel and Theme.AccentDim or Theme.Bg,
            Text = (isSel and "  [✓] " or "  ") .. label,
            TextColor3 = isSel and Theme.Accent or Theme.Text,
            Font = isSel and Enum.Font.GothamBold or Enum.Font.Gotham,
            TextSize = 11,
            TextXAlignment = Enum.TextXAlignment.Left,
            TextTruncate = Enum.TextTruncate.AtEnd,
            AutoButtonColor = false,
            Parent = PlayerListFrame,
        }, {
            make("UICorner", { CornerRadius = UDim.new(0, 6) }),
        })

        btn.MouseButton1Click:Connect(function()
            targetUserId = plr.UserId
            targetDisplayName = label
            SelectedPlayerLabel.Text = "  Target: " .. label
            SelectedPlayerLabel.TextColor3 = Theme.Success
            refreshPlayerList()
        end)
    end
end

RefreshPlayerBtn.MouseButton1Click:Connect(refreshPlayerList)
trackConn(Players.PlayerAdded:Connect(function() task.defer(refreshPlayerList) end))
trackConn(Players.PlayerRemoving:Connect(function(plr)
    if plr.UserId == targetUserId then
        targetUserId = nil
        targetDisplayName = nil
        elevateIdentity()
        pcall(function()
            SelectedPlayerLabel.Text = "  Target: (Player keluar server)"
            SelectedPlayerLabel.TextColor3 = Theme.Warning
        end)
    end
    task.defer(refreshPlayerList)
end))

--// 3. FILTER MUTASI (TOGGLE INDIVIDUAL)
createSectionTitle("2. Filter Mutasi Pet")

local refreshPetList -- forward declaration

local function bindMutationToggle(text, key, defaultVal)
    return createToggleRow(text, defaultVal, function(val)
        mutationFilters[key] = val
        if refreshPetList then refreshPetList() end
    end)
end

bindMutationToggle("Include Non Mutasi To Trade", "Normal", true)
bindMutationToggle("Include Mutasi Gold To Trade", "Gold", false)
bindMutationToggle("Include Mutasi Shiny To Trade", "Shiny", false)
bindMutationToggle("Include Mutasi Diamond To Trade", "Diamond", false)
bindMutationToggle("Include Mutasi Rainbow To Trade", "Rainbow", false)

--// 4. PET LIST (SCAN BAG)
createSectionTitle("3. Daftar Pet di Bag (Skip Equip & At Sea)")

local PetToolbar = make("Frame", {
    Size = UDim2.new(1, 0, 0, 26),
    BackgroundTransparency = 1,
    LayoutOrder = nextOrder(),
    Parent = Body,
})

local function makeSmallBtn(text, posX, width, bg, fg)
    return make("TextButton", {
        Size = UDim2.fromOffset(width, 26),
        Position = UDim2.fromOffset(posX, 0),
        BackgroundColor3 = bg,
        Text = text,
        TextColor3 = fg,
        Font = Enum.Font.GothamBold,
        TextSize = 10.5,
        AutoButtonColor = false,
        Parent = PetToolbar,
    }, {
        make("UICorner", { CornerRadius = UDim.new(0, 6) }),
        make("UIStroke", { Color = Theme.Border, Thickness = 1 }),
    })
end

local ScanBagBtn = makeSmallBtn("Scan Bag", 0, 82, Theme.AccentDim, Theme.Accent)
local SelectAllBtn = makeSmallBtn("Select All", 88, 76, Theme.Card, Theme.Success)
local ClearAllBtn = makeSmallBtn("Clear", 170, 58, Theme.Card, Theme.Danger)

local SelectedCountLabel = make("TextLabel", {
    Size = UDim2.new(1, -234, 1, 0),
    Position = UDim2.fromOffset(234, 0),
    BackgroundTransparency = 1,
    Text = "0 pet",
    TextColor3 = Theme.Subtext,
    Font = Enum.Font.GothamBold,
    TextSize = 10.5,
    TextXAlignment = Enum.TextXAlignment.Right,
    Parent = PetToolbar,
})

local PetListFrame = make("ScrollingFrame", {
    Size = UDim2.new(1, 0, 0, 128),
    BackgroundColor3 = Theme.Card,
    BorderSizePixel = 0,
    ScrollBarThickness = 3,
    ScrollBarImageColor3 = Theme.Border,
    CanvasSize = UDim2.new(0, 0, 0, 0),
    AutomaticCanvasSize = Enum.AutomaticSize.Y,
    LayoutOrder = nextOrder(),
    Parent = Body,
}, {
    make("UICorner", { CornerRadius = UDim.new(0, 8) }),
    make("UIStroke", { Color = Theme.Border, Thickness = 1 }),
    make("UIPadding", { PaddingTop = UDim.new(0, 4), PaddingBottom = UDim.new(0, 4), PaddingLeft = UDim.new(0, 4), PaddingRight = UDim.new(0, 4) }),
    make("UIListLayout", { Padding = UDim.new(0, 3) }),
})

local cachedGroups = {}

refreshPetList = function()
    if destroyed then return end
    elevateIdentity()
    local groups, matchingUids = scanTradeablePets()
    cachedGroups = groups

    for _, ch in ipairs(PetListFrame:GetChildren()) do
        if ch:IsA("TextButton") or ch:IsA("TextLabel") then ch:Destroy() end
    end

    SelectedCountLabel.Text = tostring(#matchingUids) .. " siap"

    if #groups == 0 then
        make("TextLabel", {
            Size = UDim2.new(1, 0, 0, 26),
            BackgroundTransparency = 1,
            Text = "Tidak ada pet yang cocok dengan filter.",
            TextColor3 = Theme.Muted,
            Font = Enum.Font.Gotham,
            TextSize = 11,
            Parent = PetListFrame,
        })
        return
    end

    for _, g in ipairs(groups) do
        local checked = selectedPetNames[g.Name] == true
        local row = make("TextButton", {
            Size = UDim2.new(1, 0, 0, 25),
            BackgroundColor3 = checked and Theme.AccentDim or Theme.Bg,
            Text = string.format("  %s %s  (x%d)", checked and "[✓]" or "[  ]", g.Name, g.Count),
            TextColor3 = checked and Theme.Accent or Theme.Text,
            Font = checked and Enum.Font.GothamBold or Enum.Font.Gotham,
            TextSize = 11,
            TextXAlignment = Enum.TextXAlignment.Left,
            TextTruncate = Enum.TextTruncate.AtEnd,
            AutoButtonColor = false,
            Parent = PetListFrame,
        }, {
            make("UICorner", { CornerRadius = UDim.new(0, 6) }),
        })

        row.MouseButton1Click:Connect(function()
            if selectedPetNames[g.Name] then
                selectedPetNames[g.Name] = nil
            else
                selectedPetNames[g.Name] = true
            end
            refreshPetList()
        end)
    end
end

ScanBagBtn.MouseButton1Click:Connect(refreshPetList)
SelectAllBtn.MouseButton1Click:Connect(function()
    for _, g in ipairs(cachedGroups) do
        selectedPetNames[g.Name] = true
    end
    refreshPetList()
end)
ClearAllBtn.MouseButton1Click:Connect(function()
    table.clear(selectedPetNames)
    refreshPetList()
end)

--// 5. MAX PET PER TRADE (MAKS 40)
createSectionTitle("4. Jumlah Pet Per Trade (Maks 40)")

local BatchRow = make("Frame", {
    Size = UDim2.new(1, 0, 0, 28),
    BackgroundTransparency = 1,
    LayoutOrder = nextOrder(),
    Parent = Body,
}, {
    make("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6) }),
})

local batchButtons = {}
local function updateBatchVisuals()
    elevateIdentity()
    for val, btn in pairs(batchButtons) do
        local active = (maxPerTrade == val)
        btn.BackgroundColor3 = active and Theme.AccentDim or Theme.Card
        btn.TextColor3 = active and Theme.Accent or Theme.Subtext
    end
end

for _, val in ipairs({ 10, 20, 30, 40 }) do
    local b = make("TextButton", {
        Size = UDim2.new(0.25, -4.5, 1, 0),
        BackgroundColor3 = Theme.Card,
        Text = tostring(val) .. " Pet",
        TextColor3 = Theme.Subtext,
        Font = Enum.Font.GothamBold,
        TextSize = 11,
        AutoButtonColor = false,
        Parent = BatchRow,
    }, {
        make("UICorner", { CornerRadius = UDim.new(0, 7) }),
        make("UIStroke", { Color = Theme.Border, Thickness = 1 }),
    })
    batchButtons[val] = b
    b.MouseButton1Click:Connect(function()
        maxPerTrade = val
        updateBatchVisuals()
    end)
end
updateBatchVisuals()

--// 6. AUTO TRADE CONTROLS
createSectionTitle("5. Kontrol Auto Trade")

local senderToggleRef
local receiverToggleRef

local function resetTradeSession()
    tradeActive = false
    tradePartnerId = nil
    tradeRevision = 0
    tradeOfferSent = false
    tradeReadyUnlockAt = 0
    tradeMyLocked = false
    tradeInReview = false
    tradeMyConfirmed = false
    lastOfferBatchCount = 0
end

local function fireTrade(payload)
    if not TradeRequested then return false end
    local ok = pcall(function()
        TradeRequested:FireServer(payload)
    end)
    return ok
end

local function sendNextPetOffer()
    if not tradeActive or tradeOfferSent then return end
    local _, uids = scanTradeablePets()
    if #uids == 0 then
        setStatus("Bag Kosong", "Tidak ada pet tersisa sesuai filter. Membatalkan trade...", Theme.Warning)
        fireTrade({ Action = "Cancel" })
        return
    end

    local count = math.min(#uids, math.clamp(maxPerTrade, 1, 40))
    local refs = {}
    for i = 1, count do
        table.insert(refs, {
            TypeName = "Pet",
            Uid = uids[i],
            Amount = 1,
        })
    end

    tradeRevision += 1
    tradeOfferSent = true
    lastOfferBatchCount = count
    tradeReadyUnlockAt = os.clock() + 5.2

    setStatus("Mengisi Pet (" .. count .. ")", "Memasukkan " .. count .. " pet ke trade... Tunggu CD 5 detik.", Theme.Accent)
    fireTrade({
        Action = "Offer",
        Refs = refs,
        Revision = tradeRevision,
    })
end

-- Listener TradeUpdate dari server
if TradeUpdate then
    trackConn(TradeUpdate.OnClientEvent:Connect(function(msg)
        if destroyed or type(msg) ~= "table" then return end
        local t = msg.Type
        if type(t) ~= "string" then return end

        if t == "Request" then
            -- Auto accept kalau mode Receiver aktif
            if autoTradeReceiver and not tradeActive then
                setStatus("Incoming Trade", "Menerima request trade masuk...", Theme.Accent)
                task.delay(0.25, function()
                    if not destroyed and autoTradeReceiver and not tradeActive then
                        fireTrade({ Action = "Respond", Accepted = true })
                    end
                end)
            end

        elseif t == "Started" then
            resetTradeSession()
            tradeActive = true
            tradePartnerId = msg.OtherUserId or msg.PartnerUserId or msg.TargetUserId or targetUserId
            tradeReadyUnlockAt = os.clock() + 5.2

            if autoTradeSender then
                setStatus("Trade Dimulai", "Menyiapkan batch pet (maks " .. maxPerTrade .. ")...", Theme.Accent)
                task.delay(0.35, function()
                    if not destroyed and tradeActive and autoTradeSender then
                        sendNextPetOffer()
                    end
                end)
            elseif autoTradeReceiver then
                setStatus("Trade Dimulai (Receiver)", "Menunggu pengirim mengisi pet...", Theme.Accent)
            end

        elseif t == "Offer" then
            local cd = tonumber(msg.Cooldown) or 5
            tradeReadyUnlockAt = math.max(tradeReadyUnlockAt, os.clock() + cd + 0.35)
            tradeMyLocked = false
            tradeInReview = false
            tradeMyConfirmed = false

        elseif t == "OfferRejected" then
            tradeOfferSent = false
            local reason = tostring(msg.Message or "Offer ditolak server")
            setStatus("Offer Ditolak", reason, Theme.Danger)

        elseif t == "Lock" then
            if msg.UserId == LocalPlayer.UserId then
                tradeMyLocked = (msg.Locked == true)
            end

        elseif t == "Review" then
            tradeInReview = true
            tradeMyConfirmed = false
            if autoTradeSender or autoTradeReceiver then
                setStatus("Review Phase", "Kedua player Ready! Mengirim Confirm...", Theme.Success)
                task.delay(0.35, function()
                    if not destroyed and tradeActive and tradeInReview and not tradeMyConfirmed then
                        fireTrade({ Action = "Confirm" })
                    end
                end)
            end

        elseif t == "Confirm" then
            if msg.UserId == LocalPlayer.UserId then
                tradeMyConfirmed = true
                setStatus("Confirmed!", "Menunggu partner / proses selesai...", Theme.Success)
            end

        elseif t == "Processing" or t == "Securing" then
            setStatus("Memproses Trade", "Server sedang mengamankan item...", Theme.Warning)

        elseif t == "Completed" then
            totalTradedCount += lastOfferBatchCount
            resetTradeSession()
            setStatus("Trade Selesai!", "Total terkirim sesi ini: " .. totalTradedCount .. " pet.", Theme.Success)
            task.delay(0.6, refreshPetList)

        elseif t == "Cancelled" or t == "Declined" or t == "Denied" or t == "FailedValidation" then
            local reason = tostring(msg.Message or msg.Reason or t)
            resetTradeSession()
            setStatus("Trade Berakhir", reason, Theme.Warning)
            task.delay(0.5, refreshPetList)
        end
    end))
end

-- Loop utama untuk Request, Countdown Ready (5s), dan Confirm
task.spawn(function()
    local lastRequestSent = 0
    local lastReadyAttempt = 0
    local lastConfirmAttempt = 0

    while not destroyed do
        task.wait(0.25)

        if autoTradeSender or autoTradeReceiver then
            if tradeActive then
                local now = os.clock()

                -- Fase Review -> Confirm
                if tradeInReview then
                    if not tradeMyConfirmed and (now - lastConfirmAttempt) >= 1.2 then
                        lastConfirmAttempt = now
                        fireTrade({ Action = "Confirm" })
                    end

                -- Fase Offer -> Tunggu CD 5 detik -> Ready (Lock)
                elseif not tradeMyLocked then
                    -- Untuk Sender: pastikan offer sudah dikirim
                    if autoTradeSender and not tradeOfferSent then
                        sendNextPetOffer()
                    else
                        local remain = tradeReadyUnlockAt - now
                        if remain > 0 then
                            setStatus(
                                string.format("CD Ready (%ds)", math.ceil(remain)),
                                string.format("Menunggu cooldown %.1f detik sebelum klik Ready...", remain),
                                Theme.Warning
                            )
                        elseif (now - lastReadyAttempt) >= 1.2 then
                            lastReadyAttempt = now
                            setStatus("Clicking Ready", "Mengunci trade (Lock = true)...", Theme.Success)
                            fireTrade({ Action = "Lock", Locked = true })
                        end
                    end
                end

            elseif autoTradeSender then
                -- Belum dalam trade -> cek apakah target valid & masih ada pet
                local targetPlr = targetUserId and Players:GetPlayerByUserId(targetUserId) or nil
                local _, uids = scanTradeablePets()

                if not targetPlr then
                    setStatus("Menunggu Target", "Pilih target player di server terlebih dahulu.", Theme.Warning)
                elseif #uids == 0 then
                    setStatus("Selesai!", "Semua pet sesuai filter sudah habis / tidak ada pet dicentang.", Theme.Success)
                    autoTradeSender = false
                    if senderToggleRef then senderToggleRef.Set(false, true) end
                    refreshPetList()
                elseif (os.clock() - lastRequestSent) >= 3.0 then
                    lastRequestSent = os.clock()
                    setStatus(
                        "Mengirim Request",
                        string.format("Request trade ke %s (%d pet tersisa)...", tostring(targetDisplayName or targetPlr.Name), #uids),
                        Theme.Accent
                    )
                    fireTrade({
                        Action = "Request",
                        TargetUserId = targetPlr.UserId,
                    })
                end
            end
        end
    end
end)

senderToggleRef = createToggleRow("Auto Trade (Sender — Kirim Pet)", false, function(on)
    autoTradeSender = on
    if on then
        autoTradeReceiver = false
        if receiverToggleRef then receiverToggleRef.Set(false, true) end
        totalTradedCount = 0
        local _, uids = scanTradeablePets()
        if not targetUserId then
            setStatus("Target Kosong", "Pilih target player di atas dulu ya!", Theme.Warning)
        elseif #uids == 0 then
            setStatus("Pet Kosong", "Centang minimal 1 jenis pet di daftar Bag dulu!", Theme.Warning)
        else
            setStatus("Auto Trade ON", "Siap mengirim " .. #uids .. " pet (batch maks " .. maxPerTrade .. ").", Theme.Success)
        end
    else
        setStatus("Idle", "Auto Trade dimatikan.", Theme.Subtext)
    end
end)

receiverToggleRef = createToggleRow("Auto Accept & Confirm (Receiver)", false, function(on)
    autoTradeReceiver = on
    if on then
        autoTradeSender = false
        if senderToggleRef then senderToggleRef.Set(false, true) end
        setStatus("Receiver Mode ON", "Otomatis Accept request masuk → Ready → Confirm.", Theme.Success)
    else
        setStatus("Idle", "Receiver Mode dimatikan.", Theme.Subtext)
    end
end)

--// Minimize, Close, & Keybind (RightControl)
local function setMinimized(min)
    elevateIdentity()
    MainFrame.Visible = not min
    PillBtn.Visible = min
end

MinBtn.MouseButton1Click:Connect(function() setMinimized(true) end)
PillBtn.MouseButton1Click:Connect(function() setMinimized(false) end)

trackConn(UserInputService.InputBegan:Connect(function(input, gp)
    if gp or destroyed then return end
    if input.KeyCode == Enum.KeyCode.RightControl then
        elevateIdentity()
        if PillBtn.Visible then
            setMinimized(false)
        else
            MainFrame.Visible = not MainFrame.Visible
        end
    end
end))

local function cleanup()
    if destroyed then return end
    destroyed = true
    autoTradeSender = false
    autoTradeReceiver = false
    for _, c in ipairs(connections) do
        pcall(function() c:Disconnect() end)
    end
    table.clear(connections)
    elevateIdentity()
    pcall(function() ScreenGui:Destroy() end)
end

_G.__AutoTradeMiniHubCleanup = cleanup
CloseBtn.MouseButton1Click:Connect(cleanup)

-- Initial Scan
refreshPlayerList()
refreshPetList()
setStatus("Siap Digunakan", "Pilih target player & centang pet dari Bag. (RightCtrl = Hide/Show)", Theme.Accent)
