--// ============================================================
--// AUTO TRADE MINI HUB (STANDALONE) - v1.2
--// 1 Toggle All-in-One (Auto Request, Accept, Offer, Ready, Confirm)
--// Dropdown Player & Pet | Wider UI | Larger Text | Max 40 Pets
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

--// Identity helper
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

local selectedPetNames = {}
local targetUserId = nil
local targetDisplayName = nil
local maxPerTrade = 40

local autoTradeEnabled = false

--// Trade Session State
local tradeActive = false
local tradePartnerId = nil
local tradeRevision = 0
local tradeOfferSent = false
local tradeHasAnyOffer = false
local tradeReadyUnlockAt = 0
local tradeMyLocked = false
local tradeInReview = false
local tradeMyConfirmed = false
local lastOfferBatchCount = 0
local totalTradedCount = 0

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
    if pet.Equip == true or equippedSet[uid] then return false end
    if pet.Frozen ~= nil then return false end
    if pet.Locked == true then return false end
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
--// UI BUILDER (Wider + Larger Text + Dropdowns)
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
    local s = math.clamp(math.min(vp.X / 1150, vp.Y / 680), 0.85, 1.08)
    if vp.X < 750 then
        s = math.clamp(vp.Y / 600, 0.8, 0.96)
    end
    UIScale.Scale = s
end
updateScale()
if workspace.CurrentCamera then
    trackConn(workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(updateScale))
end

-- Main Window (430 x 510)
local MainFrame = make("Frame", {
    Name = "MainFrame",
    Size = UDim2.fromOffset(430, 510),
    Position = UDim2.new(0.5, -215, 0.5, -255),
    BackgroundColor3 = Theme.Bg,
    BorderSizePixel = 0,
    ClipsDescendants = true,
    Parent = ScreenGui,
}, {
    make("UICorner", { CornerRadius = UDim.new(0, 12) }),
    make("UIStroke", { Color = Theme.Border, Thickness = 1.4 }),
})

-- Floating Pill (saat Minimize)
local PillBtn = make("TextButton", {
    Name = "MinimizedPill",
    Size = UDim2.fromOffset(195, 38),
    Position = UDim2.new(0.5, -97, 0, 18),
    BackgroundColor3 = Theme.Topbar,
    Text = "   Auto Trade Hub",
    TextColor3 = Theme.Text,
    Font = Enum.Font.GothamBold,
    TextSize = 14,
    TextXAlignment = Enum.TextXAlignment.Left,
    Visible = false,
    AutoButtonColor = false,
    Parent = ScreenGui,
}, {
    make("UICorner", { CornerRadius = UDim.new(1, 0) }),
    make("UIStroke", { Color = Theme.Accent, Thickness = 1.4 }),
})

local PillDot = make("Frame", {
    Size = UDim2.fromOffset(10, 10),
    Position = UDim2.new(1, -20, 0.5, -5),
    BackgroundColor3 = Theme.Muted,
    BorderSizePixel = 0,
    Parent = PillBtn,
}, {
    make("UICorner", { CornerRadius = UDim.new(1, 0) }),
})

-- Topbar
local Topbar = make("Frame", {
    Name = "Topbar",
    Size = UDim2.new(1, 0, 0, 48),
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
    Size = UDim2.new(1, -100, 0, 22),
    Position = UDim2.fromOffset(14, 6),
    BackgroundTransparency = 1,
    Text = "Auto Trade Hub",
    TextColor3 = Theme.Text,
    Font = Enum.Font.GothamBold,
    TextSize = 16,
    TextXAlignment = Enum.TextXAlignment.Left,
    Parent = Topbar,
})

make("TextLabel", {
    Size = UDim2.new(1, -100, 0, 16),
    Position = UDim2.fromOffset(14, 27),
    BackgroundTransparency = 1,
    Text = "Pets • Max 40 • Skip Equip & At Sea",
    TextColor3 = Theme.Subtext,
    Font = Enum.Font.Gotham,
    TextSize = 12,
    TextXAlignment = Enum.TextXAlignment.Left,
    Parent = Topbar,
})

local function makeTopBtn(text, offsetX, hoverColor)
    local btn = make("TextButton", {
        Size = UDim2.fromOffset(30, 30),
        Position = UDim2.new(1, offsetX, 0.5, -15),
        BackgroundColor3 = Theme.Card,
        Text = text,
        TextColor3 = Theme.Text,
        Font = Enum.Font.GothamBold,
        TextSize = 15,
        AutoButtonColor = false,
        Parent = Topbar,
    }, {
        make("UICorner", { CornerRadius = UDim.new(0, 8) }),
    })
    btn.MouseEnter:Connect(function() tween(btn, 0.12, { BackgroundColor3 = hoverColor }) end)
    btn.MouseLeave:Connect(function() tween(btn, 0.12, { BackgroundColor3 = Theme.Card }) end)
    return btn
end

local MinBtn = makeTopBtn("-", -74, Theme.CardHover)
local CloseBtn = makeTopBtn("X", -38, Theme.Danger)

-- Dragging helper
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
    Size = UDim2.new(1, 0, 1, -48),
    Position = UDim2.fromOffset(0, 48),
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    ScrollBarThickness = 5,
    ScrollBarImageColor3 = Theme.Border,
    CanvasSize = UDim2.new(0, 0, 0, 0),
    AutomaticCanvasSize = Enum.AutomaticSize.Y,
    Parent = MainFrame,
}, {
    make("UIPadding", {
        PaddingTop = UDim.new(0, 12),
        PaddingBottom = UDim.new(0, 14),
        PaddingLeft = UDim.new(0, 14),
        PaddingRight = UDim.new(0, 14),
    }),
    make("UIListLayout", {
        Padding = UDim.new(0, 9),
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
        Size = UDim2.new(1, 0, 0, 18),
        BackgroundTransparency = 1,
        Text = string.upper(text),
        TextColor3 = Theme.Accent,
        Font = Enum.Font.GothamBold,
        TextSize = 12,
        TextXAlignment = Enum.TextXAlignment.Left,
        LayoutOrder = nextOrder(),
        Parent = Body,
    })
end

local function createToggleRow(labelText, defaultVal, callback)
    local state = defaultVal == true
    local card = make("TextButton", {
        Size = UDim2.new(1, 0, 0, 38),
        BackgroundColor3 = Theme.Card,
        Text = "",
        AutoButtonColor = false,
        LayoutOrder = nextOrder(),
        Parent = Body,
    }, {
        make("UICorner", { CornerRadius = UDim.new(0, 9) }),
        make("UIStroke", { Color = Theme.Border, Thickness = 1 }),
    })

    make("TextLabel", {
        Size = UDim2.new(1, -68, 1, 0),
        Position = UDim2.fromOffset(12, 0),
        BackgroundTransparency = 1,
        Text = labelText,
        TextColor3 = Theme.Text,
        Font = Enum.Font.GothamMedium,
        TextSize = 13.5,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd,
        Parent = card,
    })

    local track = make("Frame", {
        Size = UDim2.fromOffset(42, 22),
        Position = UDim2.new(1, -54, 0.5, -11),
        BackgroundColor3 = state and Theme.Accent or Theme.Border,
        BorderSizePixel = 0,
        Parent = card,
    }, {
        make("UICorner", { CornerRadius = UDim.new(1, 0) }),
    })

    local knob = make("Frame", {
        Size = UDim2.fromOffset(16, 16),
        Position = state and UDim2.fromOffset(23, 3) or UDim2.fromOffset(3, 3),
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
        tween(knob, 0.14, { Position = state and UDim2.fromOffset(23, 3) or UDim2.fromOffset(3, 3) })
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
    Size = UDim2.new(1, 0, 0, 64),
    BackgroundColor3 = Theme.Card,
    BorderSizePixel = 0,
    LayoutOrder = nextOrder(),
    Parent = Body,
}, {
    make("UICorner", { CornerRadius = UDim.new(0, 9) }),
    make("UIStroke", { Color = Theme.Border, Thickness = 1 }),
})

local StatusTitle = make("TextLabel", {
    Size = UDim2.new(1, -22, 0, 20),
    Position = UDim2.fromOffset(12, 8),
    BackgroundTransparency = 1,
    Text = "Status: Idle",
    TextColor3 = Theme.Accent,
    Font = Enum.Font.GothamBold,
    TextSize = 14,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextTruncate = Enum.TextTruncate.AtEnd,
    Parent = StatusCard,
})

local StatusDetail = make("TextLabel", {
    Size = UDim2.new(1, -22, 0, 32),
    Position = UDim2.fromOffset(12, 28),
    BackgroundTransparency = 1,
    Text = "Pilih target & pet (atau langsung ON untuk auto accept).",
    TextColor3 = Theme.Subtext,
    Font = Enum.Font.Gotham,
    TextSize = 12.5,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextYAlignment = Enum.TextYAlignment.Top,
    TextWrapped = true,
    Parent = StatusCard,
})

local function setStatus(title, detail, color)
    if destroyed then return end
    elevateIdentity()
    pcall(function()
        StatusTitle.Text = "Status: " .. tostring(title)
        StatusTitle.TextColor3 = color or Theme.Accent
        StatusDetail.Text = tostring(detail)
        PillDot.BackgroundColor3 = autoTradeEnabled and Theme.Success or Theme.Muted
    end)
end

--// 2. TARGET PLAYER (DROPDOWN)
createSectionTitle("1. Target Player (Server)")

local playerDropdownOpen = false

local PlayerDropRow = make("Frame", {
    Size = UDim2.new(1, 0, 0, 38),
    BackgroundTransparency = 1,
    LayoutOrder = nextOrder(),
    Parent = Body,
})

local PlayerDropBtn = make("TextButton", {
    Size = UDim2.new(1, -86, 1, 0),
    BackgroundColor3 = Theme.Card,
    Text = "",
    AutoButtonColor = false,
    Parent = PlayerDropRow,
}, {
    make("UICorner", { CornerRadius = UDim.new(0, 9) }),
    make("UIStroke", { Color = Theme.Border, Thickness = 1 }),
})

local PlayerDropLabel = make("TextLabel", {
    Size = UDim2.new(1, -34, 1, 0),
    Position = UDim2.fromOffset(12, 0),
    BackgroundTransparency = 1,
    Text = "Pilih Target Player...",
    TextColor3 = Theme.Subtext,
    Font = Enum.Font.GothamMedium,
    TextSize = 13.5,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextTruncate = Enum.TextTruncate.AtEnd,
    Parent = PlayerDropBtn,
})

local PlayerDropArrow = make("TextLabel", {
    Size = UDim2.fromOffset(24, 38),
    Position = UDim2.new(1, -28, 0, 0),
    BackgroundTransparency = 1,
    Text = "▼",
    TextColor3 = Theme.Accent,
    Font = Enum.Font.GothamBold,
    TextSize = 12,
    Parent = PlayerDropBtn,
})

local RefreshPlayerBtn = make("TextButton", {
    Size = UDim2.fromOffset(80, 38),
    Position = UDim2.new(1, -80, 0, 0),
    BackgroundColor3 = Theme.AccentDim,
    Text = "Refresh",
    TextColor3 = Theme.Accent,
    Font = Enum.Font.GothamBold,
    TextSize = 13,
    AutoButtonColor = false,
    Parent = PlayerDropRow,
}, {
    make("UICorner", { CornerRadius = UDim.new(0, 9) }),
    make("UIStroke", { Color = Theme.Accent, Thickness = 1 }),
})

local PlayerDropPanel = make("ScrollingFrame", {
    Size = UDim2.new(1, 0, 0, 124),
    BackgroundColor3 = Theme.Card,
    BorderSizePixel = 0,
    ScrollBarThickness = 4,
    ScrollBarImageColor3 = Theme.Border,
    CanvasSize = UDim2.new(0, 0, 0, 0),
    AutomaticCanvasSize = Enum.AutomaticSize.Y,
    Visible = false,
    LayoutOrder = nextOrder(),
    Parent = Body,
}, {
    make("UICorner", { CornerRadius = UDim.new(0, 9) }),
    make("UIStroke", { Color = Theme.Accent, Thickness = 1 }),
    make("UIPadding", { PaddingTop = UDim.new(0, 6), PaddingBottom = UDim.new(0, 6), PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6) }),
    make("UIListLayout", { Padding = UDim.new(0, 4) }),
})

local function setPlayerDropdown(open)
    playerDropdownOpen = open
    elevateIdentity()
    PlayerDropPanel.Visible = open
    PlayerDropArrow.Text = open and "▲" or "▼"
end

local function refreshPlayerList()
    if destroyed then return end
    elevateIdentity()
    for _, ch in ipairs(PlayerDropPanel:GetChildren()) do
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
            Size = UDim2.new(1, 0, 0, 28),
            BackgroundTransparency = 1,
            Text = "Tidak ada player lain di server.",
            TextColor3 = Theme.Muted,
            Font = Enum.Font.Gotham,
            TextSize = 13,
            Parent = PlayerDropPanel,
        })
        return
    end

    for _, plr in ipairs(others) do
        local isSel = (targetUserId == plr.UserId)
        local label = (plr.DisplayName ~= plr.Name)
            and (plr.DisplayName .. " (@" .. plr.Name .. ")")
            or plr.Name
        local btn = make("TextButton", {
            Size = UDim2.new(1, 0, 0, 30),
            BackgroundColor3 = isSel and Theme.AccentDim or Theme.Bg,
            Text = (isSel and "  [✓] " or "  ") .. label,
            TextColor3 = isSel and Theme.Accent or Theme.Text,
            Font = isSel and Enum.Font.GothamBold or Enum.Font.Gotham,
            TextSize = 13,
            TextXAlignment = Enum.TextXAlignment.Left,
            TextTruncate = Enum.TextTruncate.AtEnd,
            AutoButtonColor = false,
            Parent = PlayerDropPanel,
        }, {
            make("UICorner", { CornerRadius = UDim.new(0, 7) }),
        })

        btn.MouseButton1Click:Connect(function()
            targetUserId = plr.UserId
            targetDisplayName = label
            PlayerDropLabel.Text = "Target: " .. label
            PlayerDropLabel.TextColor3 = Theme.Success
            refreshPlayerList()
            setPlayerDropdown(false)
        end)
    end
end

PlayerDropBtn.MouseButton1Click:Connect(function()
    if not playerDropdownOpen then refreshPlayerList() end
    setPlayerDropdown(not playerDropdownOpen)
end)

RefreshPlayerBtn.MouseButton1Click:Connect(function()
    refreshPlayerList()
    setPlayerDropdown(true)
end)

trackConn(Players.PlayerAdded:Connect(function() task.defer(refreshPlayerList) end))
trackConn(Players.PlayerRemoving:Connect(function(plr)
    if plr.UserId == targetUserId then
        targetUserId = nil
        targetDisplayName = nil
        elevateIdentity()
        pcall(function()
            PlayerDropLabel.Text = "Target keluar server — pilih ulang"
            PlayerDropLabel.TextColor3 = Theme.Warning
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

--// 4. PET LIST (DROPDOWN)
createSectionTitle("3. Daftar Pet di Bag (Skip Equip & At Sea)")

local petDropdownOpen = false

local PetDropRow = make("Frame", {
    Size = UDim2.new(1, 0, 0, 38),
    BackgroundTransparency = 1,
    LayoutOrder = nextOrder(),
    Parent = Body,
})

local PetDropBtn = make("TextButton", {
    Size = UDim2.new(1, -86, 1, 0),
    BackgroundColor3 = Theme.Card,
    Text = "",
    AutoButtonColor = false,
    Parent = PetDropRow,
}, {
    make("UICorner", { CornerRadius = UDim.new(0, 9) }),
    make("UIStroke", { Color = Theme.Border, Thickness = 1 }),
})

local PetDropLabel = make("TextLabel", {
    Size = UDim2.new(1, -34, 1, 0),
    Position = UDim2.fromOffset(12, 0),
    BackgroundTransparency = 1,
    Text = "Pilih Pet... (0 siap)",
    TextColor3 = Theme.Subtext,
    Font = Enum.Font.GothamMedium,
    TextSize = 13.5,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextTruncate = Enum.TextTruncate.AtEnd,
    Parent = PetDropBtn,
})

local PetDropArrow = make("TextLabel", {
    Size = UDim2.fromOffset(24, 38),
    Position = UDim2.new(1, -28, 0, 0),
    BackgroundTransparency = 1,
    Text = "▼",
    TextColor3 = Theme.Accent,
    Font = Enum.Font.GothamBold,
    TextSize = 12,
    Parent = PetDropBtn,
})

local ScanBagBtn = make("TextButton", {
    Size = UDim2.fromOffset(80, 38),
    Position = UDim2.new(1, -80, 0, 0),
    BackgroundColor3 = Theme.AccentDim,
    Text = "Scan Bag",
    TextColor3 = Theme.Accent,
    Font = Enum.Font.GothamBold,
    TextSize = 13,
    AutoButtonColor = false,
    Parent = PetDropRow,
}, {
    make("UICorner", { CornerRadius = UDim.new(0, 9) }),
    make("UIStroke", { Color = Theme.Accent, Thickness = 1 }),
})

local PetDropContainer = make("Frame", {
    Size = UDim2.new(1, 0, 0, 186),
    BackgroundColor3 = Theme.Card,
    BorderSizePixel = 0,
    Visible = false,
    LayoutOrder = nextOrder(),
    Parent = Body,
}, {
    make("UICorner", { CornerRadius = UDim.new(0, 9) }),
    make("UIStroke", { Color = Theme.Accent, Thickness = 1 }),
})

local PetDropTools = make("Frame", {
    Size = UDim2.new(1, -12, 0, 30),
    Position = UDim2.fromOffset(6, 6),
    BackgroundTransparency = 1,
    Parent = PetDropContainer,
})

local SelectAllBtn = make("TextButton", {
    Size = UDim2.new(0.5, -3, 1, 0),
    Position = UDim2.fromOffset(0, 0),
    BackgroundColor3 = Theme.Bg,
    Text = "Select All",
    TextColor3 = Theme.Success,
    Font = Enum.Font.GothamBold,
    TextSize = 12.5,
    AutoButtonColor = false,
    Parent = PetDropTools,
}, {
    make("UICorner", { CornerRadius = UDim.new(0, 7) }),
    make("UIStroke", { Color = Theme.Border, Thickness = 1 }),
})

local ClearAllBtn = make("TextButton", {
    Size = UDim2.new(0.5, -3, 1, 0),
    Position = UDim2.new(0.5, 3, 0, 0),
    BackgroundColor3 = Theme.Bg,
    Text = "Clear",
    TextColor3 = Theme.Danger,
    Font = Enum.Font.GothamBold,
    TextSize = 12.5,
    AutoButtonColor = false,
    Parent = PetDropTools,
}, {
    make("UICorner", { CornerRadius = UDim.new(0, 7) }),
    make("UIStroke", { Color = Theme.Border, Thickness = 1 }),
})

local PetListScroll = make("ScrollingFrame", {
    Size = UDim2.new(1, -12, 1, -46),
    Position = UDim2.fromOffset(6, 40),
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    ScrollBarThickness = 4,
    ScrollBarImageColor3 = Theme.Border,
    CanvasSize = UDim2.new(0, 0, 0, 0),
    AutomaticCanvasSize = Enum.AutomaticSize.Y,
    Parent = PetDropContainer,
}, {
    make("UIListLayout", { Padding = UDim.new(0, 4) }),
})

local function setPetDropdown(open)
    petDropdownOpen = open
    elevateIdentity()
    PetDropContainer.Visible = open
    PetDropArrow.Text = open and "▲" or "▼"
end

local cachedGroups = {}

refreshPetList = function()
    if destroyed then return end
    elevateIdentity()
    local groups, matchingUids = scanTradeablePets()
    cachedGroups = groups

    for _, ch in ipairs(PetListScroll:GetChildren()) do
        if ch:IsA("TextButton") or ch:IsA("TextLabel") then ch:Destroy() end
    end

    local selectedTypes = 0
    for _, g in ipairs(groups) do
        if selectedPetNames[g.Name] then selectedTypes += 1 end
    end

    if #matchingUids > 0 then
        PetDropLabel.Text = string.format("%d jenis pet • %d siap trade", selectedTypes, #matchingUids)
        PetDropLabel.TextColor3 = Theme.Success
    else
        PetDropLabel.Text = string.format("Pilih Pet... (%d jenis tersedia)", #groups)
        PetDropLabel.TextColor3 = Theme.Subtext
    end

    if #groups == 0 then
        make("TextLabel", {
            Size = UDim2.new(1, 0, 0, 30),
            BackgroundTransparency = 1,
            Text = "Tidak ada pet yang cocok dengan filter.",
            TextColor3 = Theme.Muted,
            Font = Enum.Font.Gotham,
            TextSize = 13,
            Parent = PetListScroll,
        })
        return
    end

    for _, g in ipairs(groups) do
        local checked = selectedPetNames[g.Name] == true
        local row = make("TextButton", {
            Size = UDim2.new(1, 0, 0, 30),
            BackgroundColor3 = checked and Theme.AccentDim or Theme.Bg,
            Text = string.format("  %s %s  (x%d)", checked and "[✓]" or "[  ]", g.Name, g.Count),
            TextColor3 = checked and Theme.Accent or Theme.Text,
            Font = checked and Enum.Font.GothamBold or Enum.Font.Gotham,
            TextSize = 13,
            TextXAlignment = Enum.TextXAlignment.Left,
            TextTruncate = Enum.TextTruncate.AtEnd,
            AutoButtonColor = false,
            Parent = PetListScroll,
        }, {
            make("UICorner", { CornerRadius = UDim.new(0, 7) }),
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

PetDropBtn.MouseButton1Click:Connect(function()
    if not petDropdownOpen then refreshPetList() end
    setPetDropdown(not petDropdownOpen)
end)

ScanBagBtn.MouseButton1Click:Connect(function()
    refreshPetList()
    setPetDropdown(true)
end)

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
    Size = UDim2.new(1, 0, 0, 34),
    BackgroundTransparency = 1,
    LayoutOrder = nextOrder(),
    Parent = Body,
}, {
    make("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 7) }),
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
        Size = UDim2.new(0.25, -5.25, 1, 0),
        BackgroundColor3 = Theme.Card,
        Text = tostring(val) .. " Pet",
        TextColor3 = Theme.Subtext,
        Font = Enum.Font.GothamBold,
        TextSize = 13,
        AutoButtonColor = false,
        Parent = BatchRow,
    }, {
        make("UICorner", { CornerRadius = UDim.new(0, 8) }),
        make("UIStroke", { Color = Theme.Border, Thickness = 1 }),
    })
    batchButtons[val] = b
    b.MouseButton1Click:Connect(function()
        maxPerTrade = val
        updateBatchVisuals()
    end)
end
updateBatchVisuals()

--// 6. AUTO TRADE (1 TOGGLE ALL-IN-ONE)
createSectionTitle("5. Kontrol Auto Trade")

local autoTradeToggleRef
local NEXT_TRADE_DELAY = 4.5 -- jeda (detik) setelah 1 trade selesai sebelum kirim request berikutnya
local nextTradeAllowedAt = 0

local function resetTradeSession()
    tradeActive = false
    tradePartnerId = nil
    tradeRevision = 0
    tradeOfferSent = false
    tradeHasAnyOffer = false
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
    if not tradeActive or tradeOfferSent then return false end
    local _, uids = scanTradeablePets()
    if #uids == 0 then
        return false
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
    tradeHasAnyOffer = true
    lastOfferBatchCount = count
    tradeReadyUnlockAt = os.clock() + 5.2

    setStatus("Mengisi Pet (" .. count .. ")", "Memasukkan " .. count .. " pet ke trade... Tunggu CD 5 detik.", Theme.Accent)
    fireTrade({
        Action = "Offer",
        Refs = refs,
        Revision = tradeRevision,
    })
    return true
end

-- Listener TradeUpdate dari server
if TradeUpdate then
    trackConn(TradeUpdate.OnClientEvent:Connect(function(msg)
        if destroyed or type(msg) ~= "table" then return end
        local t = msg.Type
        if type(t) ~= "string" then return end

        if t == "Request" then
            if autoTradeEnabled and not tradeActive then
                setStatus("Incoming Trade", "Otomatis menerima request trade masuk...", Theme.Accent)
                task.delay(0.4, function()
                    if not destroyed and autoTradeEnabled and not tradeActive then
                        fireTrade({ Action = "Respond", Accepted = true })
                    end
                end)
            end

        elseif t == "Started" then
            resetTradeSession()
            tradeActive = true
            tradePartnerId = msg.OtherUserId or msg.PartnerUserId or msg.TargetUserId or targetUserId
            tradeReadyUnlockAt = os.clock() + 5.2

            if autoTradeEnabled then
                local _, uids = scanTradeablePets()
                if #uids > 0 then
                    setStatus("Trade Dimulai", "Mengisi batch pet (maks " .. maxPerTrade .. ")...", Theme.Accent)
                    task.delay(0.45, function()
                        if not destroyed and tradeActive and autoTradeEnabled then
                            sendNextPetOffer()
                        end
                    end)
                else
                    setStatus("Trade Dimulai", "Menunggu partner mengisi pet...", Theme.Accent)
                end
            end

        elseif t == "Offer" then
            tradeHasAnyOffer = true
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
            if autoTradeEnabled then
                setStatus("Review Phase", "Kedua player Ready! Otomatis Confirm...", Theme.Success)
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
            nextTradeAllowedAt = os.clock() + NEXT_TRADE_DELAY
            if totalTradedCount > 0 then
                setStatus("Trade Selesai!", "Total terkirim: " .. totalTradedCount .. " pet. Jeda " .. NEXT_TRADE_DELAY .. "s...", Theme.Success)
            else
                setStatus("Trade Selesai!", "Trade berhasil! Standby untuk trade berikutnya.", Theme.Success)
            end
            task.delay(1.0, refreshPetList)

        elseif t == "Cancelled" or t == "Declined" or t == "Denied" or t == "FailedValidation" then
            local reason = tostring(msg.Message or msg.Reason or t)
            resetTradeSession()
            nextTradeAllowedAt = os.clock() + 3.5
            setStatus("Trade Berakhir", reason .. " (Jeda 3.5s)", Theme.Warning)
            task.delay(0.8, refreshPetList)
        end
    end))
end

-- Loop utama (All-in-One + Jeda Antar Trade)
task.spawn(function()
    local lastRequestSent = 0
    local lastReadyAttempt = 0
    local lastConfirmAttempt = 0

    while not destroyed do
        task.wait(0.25)

        if autoTradeEnabled then
            if tradeActive then
                local now = os.clock()

                if tradeInReview then
                    if not tradeMyConfirmed and (now - lastConfirmAttempt) >= 1.2 then
                        lastConfirmAttempt = now
                        fireTrade({ Action = "Confirm" })
                    end

                elseif not tradeMyLocked then
                    local _, uids = scanTradeablePets()
                    if #uids > 0 and not tradeOfferSent then
                        sendNextPetOffer()
                    elseif tradeHasAnyOffer then
                        local remain = tradeReadyUnlockAt - now
                        if remain > 0 then
                            setStatus(
                                string.format("CD Ready (%ds)", math.ceil(remain)),
                                string.format("Menunggu cooldown %.1f detik sebelum klik Ready...", remain),
                                Theme.Warning
                            )
                        elseif (now - lastReadyAttempt) >= 1.2 then
                            lastReadyAttempt = now
                            setStatus("Clicking Ready", "Mengunci trade (Ready)...", Theme.Success)
                            fireTrade({ Action = "Lock", Locked = true })
                        end
                    end
                end

            else
                local now = os.clock()
                local targetPlr = targetUserId and Players:GetPlayerByUserId(targetUserId) or nil
                local _, uids = scanTradeablePets()

                if targetPlr and #uids > 0 then
                    local waitRemain = nextTradeAllowedAt - now
                    if waitRemain > 0 then
                        setStatus(
                            string.format("Jeda Trade (%ds)", math.ceil(waitRemain)),
                            string.format("Menunggu %.1f detik sebelum request berikutnya (%d pet tersisa)...", waitRemain, #uids),
                            Theme.Warning
                        )
                    elseif (now - lastRequestSent) >= 3.5 then
                        lastRequestSent = now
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
                elseif targetPlr and #uids == 0 and totalTradedCount > 0 then
                    setStatus("Selesai!", "Semua pet terpilih (" .. totalTradedCount .. " pet) sudah terkirim.", Theme.Success)
                    autoTradeEnabled = false
                    if autoTradeToggleRef then autoTradeToggleRef.Set(false, true) end
                    refreshPetList()
                else
                    setStatus("Standby (Auto Accept)", "Menunggu request trade masuk (atau pilih Target & Pet untuk mengirim).", Theme.Success)
                end
            end
        end
    end
end)

autoTradeToggleRef = createToggleRow("Auto Trade (All-in-One)", false, function(on)
    autoTradeEnabled = on
    if on then
        totalTradedCount = 0
        nextTradeAllowedAt = 0
        local targetPlr = targetUserId and Players:GetPlayerByUserId(targetUserId) or nil
        local _, uids = scanTradeablePets()
        if targetPlr and #uids > 0 then
            setStatus("Auto Trade ON", "Otomatis kirim " .. #uids .. " pet ke " .. tostring(targetDisplayName or targetPlr.Name) .. ".", Theme.Success)
        else
            setStatus("Standby (Auto Accept)", "Otomatis terima trade masuk → Ready → Confirm.", Theme.Success)
        end
    else
        setStatus("Idle", "Auto Trade dimatikan.", Theme.Subtext)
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
    autoTradeEnabled = false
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
setStatus("Siap Digunakan", "Pilih target & pet, atau langsung nyalakan Auto Trade. (RightCtrl = Hide/Show)", Theme.Accent)
