--// ============================================================
--// AUTO TRADE HUB v2.0 (STANDALONE — 2-COLUMN + POP-UP DROPDOWN)
--// 1 Toggle All-in-One | Compact 2 Columns | Larger Mobile Font
--// Pop-Up Modal Dropdowns | Skip Equip & At Sea | Max 40 Pets
--// Pure Lua 5.1 (Obfuscator-Safe)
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
local delayBetweenTrades = 4.0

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
local nextTradeAllowedAt = 0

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
            entry.Count = entry.Count + 1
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
--// UI BUILDER (2-Column Horizontal + Pop-Up Modals + Large Mobile Font)
--// ============================================================
local FONT_BOLD = Enum.Font.SourceSansBold
local FONT_SEMI = Enum.Font.SourceSansSemibold

local Theme = {
    Bg = Color3.fromRGB(13, 16, 23),
    Topbar = Color3.fromRGB(20, 26, 39),
    Box = Color3.fromRGB(18, 22, 32),
    Card = Color3.fromRGB(24, 30, 44),
    CardHover = Color3.fromRGB(32, 40, 58),
    InputBg = Color3.fromRGB(14, 17, 25),
    Border = Color3.fromRGB(50, 62, 86),
    Divider = Color3.fromRGB(36, 44, 62),
    Accent = Color3.fromRGB(56, 189, 248),
    Accent2 = Color3.fromRGB(52, 211, 153),
    AccentDim = Color3.fromRGB(20, 48, 68),
    Success = Color3.fromRGB(52, 211, 153),
    Warning = Color3.fromRGB(251, 191, 36),
    Danger = Color3.fromRGB(248, 113, 113),
    Text = Color3.fromRGB(255, 255, 255),
    Subtext = Color3.fromRGB(190, 204, 224),
    Muted = Color3.fromRGB(130, 146, 170),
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

-- Main Window (Compact 2-Column: 560 x 352)
local baseW, baseH = 560, 352
local MainFrame = make("Frame", {
    Name = "MainFrame",
    AnchorPoint = Vector2.new(0.5, 0.5),
    Size = UDim2.fromOffset(baseW, baseH),
    Position = UDim2.fromScale(0.5, 0.5),
    BackgroundColor3 = Theme.Bg,
    BorderSizePixel = 0,
    ClipsDescendants = true,
    Parent = ScreenGui,
}, {
    make("UICorner", { CornerRadius = UDim.new(0, 13) }),
    make("UIStroke", { Color = Theme.Border, Thickness = 1.4 }),
})

-- Responsive UIScale (Sharp on Mobile & PC)
local UIScale = make("UIScale", { Scale = 1, Parent = MainFrame })
local function updateScale()
    local cam = workspace.CurrentCamera
    if not cam then return end
    local vp = cam.ViewportSize
    if vp.X <= 0 or vp.Y <= 0 then return end
    local isMobile = (UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled)
        or (vp.X < 960 or vp.Y < 580)
    if isMobile then
        local s = math.min(0.92, (vp.X * 0.86) / baseW, (vp.Y * 0.80) / baseH)
        UIScale.Scale = math.clamp(s, 0.55, 0.92)
    else
        local s = math.min(1.06, (vp.X * 0.72) / baseW, (vp.Y * 0.72) / baseH)
        UIScale.Scale = math.clamp(s, 0.85, 1.06)
    end
end
updateScale()
if workspace.CurrentCamera then
    trackConn(workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(updateScale))
end

-- Top Accent Line
local AccentLine = make("Frame", {
    Size = UDim2.new(1, 0, 0, 3),
    BorderSizePixel = 0,
    BackgroundColor3 = Color3.new(1, 1, 1),
    ZIndex = 12,
    Parent = MainFrame,
}, {
    make("UIGradient", {
        Color = ColorSequence.new(Theme.Accent, Theme.Accent2),
    }),
})

-- Floating Pill (saat Minimize)
local PillBtn = make("TextButton", {
    Name = "MinimizedPill",
    AnchorPoint = Vector2.new(0.5, 0),
    Size = UDim2.fromOffset(186, 36),
    Position = UDim2.new(0.5, 0, 0, 16),
    BackgroundColor3 = Theme.Topbar,
    Text = "   Auto Trade Hub",
    TextColor3 = Theme.Text,
    Font = FONT_BOLD,
    TextSize = 15,
    TextXAlignment = Enum.TextXAlignment.Left,
    Visible = false,
    AutoButtonColor = false,
    ZIndex = 40,
    Parent = ScreenGui,
}, {
    make("UICorner", { CornerRadius = UDim.new(1, 0) }),
    make("UIStroke", { Color = Theme.Accent, Thickness = 1.4 }),
    make("Frame", {
        Size = UDim2.fromOffset(8, 8),
        Position = UDim2.new(1, -18, 0.5, -4),
        BackgroundColor3 = Theme.Success,
        BorderSizePixel = 0,
    }, { make("UICorner", { CornerRadius = UDim.new(1, 0) }) }),
})

-- Topbar
local Topbar = make("Frame", {
    Size = UDim2.new(1, 0, 0, 44),
    BackgroundColor3 = Theme.Topbar,
    BorderSizePixel = 0,
    Parent = MainFrame,
}, {
    make("Frame", {
        Size = UDim2.new(1, 0, 0, 1),
        Position = UDim2.new(0, 0, 1, -1),
        BackgroundColor3 = Theme.Divider,
        BorderSizePixel = 0,
    }),
})

make("TextLabel", {
    Size = UDim2.new(1, -100, 0, 20),
    Position = UDim2.fromOffset(14, 5),
    BackgroundTransparency = 1,
    Text = "Auto Trade Hub",
    TextColor3 = Theme.Text,
    Font = FONT_BOLD,
    TextSize = 17,
    TextXAlignment = Enum.TextXAlignment.Left,
    Parent = Topbar,
})

make("TextLabel", {
    Size = UDim2.new(1, -100, 0, 15),
    Position = UDim2.fromOffset(14, 24),
    BackgroundTransparency = 1,
    Text = "Pets • Max 40 • Skip Equip & At Sea",
    TextColor3 = Theme.Accent,
    Font = FONT_SEMI,
    TextSize = 12.5,
    TextXAlignment = Enum.TextXAlignment.Left,
    Parent = Topbar,
})

local MinBtn = make("TextButton", {
    Size = UDim2.fromOffset(28, 26),
    Position = UDim2.new(1, -68, 0.5, -13),
    BackgroundColor3 = Theme.Card,
    Text = "-",
    TextColor3 = Theme.Text,
    Font = FONT_BOLD,
    TextSize = 18,
    AutoButtonColor = false,
    Parent = Topbar,
}, {
    make("UICorner", { CornerRadius = UDim.new(0, 7) }),
    make("UIStroke", { Color = Theme.Border, Thickness = 1 }),
})

local CloseBtn = make("TextButton", {
    Size = UDim2.fromOffset(28, 26),
    Position = UDim2.new(1, -34, 0.5, -13),
    BackgroundColor3 = Theme.Card,
    Text = "X",
    TextColor3 = Theme.Danger,
    Font = FONT_BOLD,
    TextSize = 14,
    AutoButtonColor = false,
    Parent = Topbar,
}, {
    make("UICorner", { CornerRadius = UDim.new(0, 7) }),
    make("UIStroke", { Color = Theme.Border, Thickness = 1 }),
})

-- Dragging Topbar & Pill
local function makeDraggable(handle, target)
    local dragging, dragStart, startPos = false, nil, nil
    trackConn(handle.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            dragStart = input.Position
            startPos = target.Position
        end
    end))
    trackConn(UserInputService.InputChanged:Connect(function(input)
        if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
            local delta = input.Position - dragStart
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

--// ============================================================
--// 2-COLUMN BODY (Left: Mutasi | Right: Target, Bag, Max, Kontrol)
--// ============================================================
local Body = make("Frame", {
    Position = UDim2.fromOffset(10, 52),
    Size = UDim2.new(1, -20, 1, -62),
    BackgroundTransparency = 1,
    Parent = MainFrame,
})

local LeftCol = make("Frame", {
    Name = "LeftColumn",
    Position = UDim2.fromOffset(0, 0),
    Size = UDim2.new(0.47, -5, 1, 0),
    BackgroundColor3 = Theme.Box,
    BorderSizePixel = 0,
    Parent = Body,
}, {
    make("UICorner", { CornerRadius = UDim.new(0, 10) }),
    make("UIStroke", { Color = Theme.Border, Transparency = 0.3, Thickness = 1.1 }),
    make("UIPadding", { PaddingTop = UDim.new(0, 9), PaddingBottom = UDim.new(0, 9), PaddingLeft = UDim.new(0, 9), PaddingRight = UDim.new(0, 9) }),
    make("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 7) }),
})

local RightCol = make("Frame", {
    Name = "RightColumn",
    Position = UDim2.new(0.47, 5, 0, 0),
    Size = UDim2.new(0.53, -5, 1, 0),
    BackgroundColor3 = Theme.Box,
    BorderSizePixel = 0,
    Parent = Body,
}, {
    make("UICorner", { CornerRadius = UDim.new(0, 10) }),
    make("UIStroke", { Color = Theme.Border, Transparency = 0.3, Thickness = 1.1 }),
    make("UIPadding", { PaddingTop = UDim.new(0, 9), PaddingBottom = UDim.new(0, 9), PaddingLeft = UDim.new(0, 9), PaddingRight = UDim.new(0, 9) }),
    make("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 7) }),
})

local function makeSectionLabel(parent, text, order)
    return make("TextLabel", {
        Size = UDim2.new(1, 0, 0, 16),
        BackgroundTransparency = 1,
        Text = text,
        TextColor3 = Theme.Accent,
        Font = FONT_BOLD,
        TextSize = 13,
        TextXAlignment = Enum.TextXAlignment.Left,
        LayoutOrder = order,
        Parent = parent,
    })
end

local function createToggleRow(parent, labelText, defaultVal, order, onChange)
    local state = defaultVal == true
    local row = make("TextButton", {
        Size = UDim2.new(1, 0, 0, 36),
        BackgroundColor3 = Theme.Card,
        Text = "",
        AutoButtonColor = false,
        LayoutOrder = order,
        Parent = parent,
    }, {
        make("UICorner", { CornerRadius = UDim.new(0, 8) }),
    })
    local stroke = make("UIStroke", { Color = state and Theme.Accent or Theme.Border, Transparency = 0.3, Thickness = 1.1, Parent = row })

    make("TextLabel", {
        Size = UDim2.new(1, -56, 1, 0),
        Position = UDim2.fromOffset(10, 0),
        BackgroundTransparency = 1,
        Text = labelText,
        TextColor3 = Theme.Text,
        Font = FONT_SEMI,
        TextSize = 14.5,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd,
        Parent = row,
    })

    local track = make("Frame", {
        Size = UDim2.fromOffset(40, 20),
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, -8, 0.5, 0),
        BackgroundColor3 = state and Theme.Accent or Theme.Divider,
        BorderSizePixel = 0,
        Parent = row,
    }, { make("UICorner", { CornerRadius = UDim.new(1, 0) }) })

    local knob = make("Frame", {
        Size = UDim2.fromOffset(14, 14),
        Position = state and UDim2.fromOffset(23, 3) or UDim2.fromOffset(3, 3),
        BackgroundColor3 = Theme.Text,
        BorderSizePixel = 0,
        Parent = track,
    }, { make("UICorner", { CornerRadius = UDim.new(1, 0) }) })

    local function setVal(v, silent)
        state = v == true
        elevateIdentity()
        tween(track, 0.14, { BackgroundColor3 = state and Theme.Accent or Theme.Divider })
        tween(knob, 0.14, { Position = state and UDim2.fromOffset(23, 3) or UDim2.fromOffset(3, 3) })
        tween(stroke, 0.14, { Color = state and Theme.Accent or Theme.Border })
        if not silent and onChange then
            task.spawn(onChange, state)
        end
    end

    row.MouseButton1Click:Connect(function() setVal(not state, false) end)

    return {
        Set = setVal,
        Get = function() return state end,
    }
end

--// ============================================================
--// POP-UP DROPDOWN MODAL (Shared for Player & Pet Lists)
--// ============================================================
local ModalOverlay = make("TextButton", {
    Name = "PopupOverlay",
    Size = UDim2.fromScale(1, 1),
    BackgroundColor3 = Color3.fromRGB(4, 6, 12),
    BackgroundTransparency = 0.32,
    Text = "",
    AutoButtonColor = false,
    Visible = false,
    ZIndex = 30,
    Parent = MainFrame,
})

local ModalBox = make("Frame", {
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromScale(0.5, 0.5),
    Size = UDim2.fromOffset(330, 265),
    BackgroundColor3 = Theme.Topbar,
    ClipsDescendants = true,
    ZIndex = 31,
    Parent = ModalOverlay,
}, {
    make("UICorner", { CornerRadius = UDim.new(0, 12) }),
    make("UIStroke", { Color = Theme.Accent, Transparency = 0.2, Thickness = 1.4 }),
})

local ModalTitle = make("TextLabel", {
    Size = UDim2.new(1, -46, 0, 36),
    Position = UDim2.fromOffset(12, 0),
    BackgroundTransparency = 1,
    Text = "Pilih Item",
    TextColor3 = Theme.Text,
    Font = FONT_BOLD,
    TextSize = 16,
    TextXAlignment = Enum.TextXAlignment.Left,
    ZIndex = 32,
    Parent = ModalBox,
})

local ModalCloseBtn = make("TextButton", {
    Size = UDim2.fromOffset(26, 24),
    Position = UDim2.new(1, -34, 0, 6),
    BackgroundColor3 = Theme.Card,
    Text = "X",
    TextColor3 = Theme.Danger,
    Font = FONT_BOLD,
    TextSize = 13,
    AutoButtonColor = false,
    ZIndex = 32,
    Parent = ModalBox,
}, {
    make("UICorner", { CornerRadius = UDim.new(0, 6) }),
})

local ModalSearch = make("TextBox", {
    Size = UDim2.new(1, -24, 0, 30),
    Position = UDim2.fromOffset(12, 38),
    BackgroundColor3 = Theme.InputBg,
    Text = "",
    PlaceholderText = "Cari...",
    PlaceholderColor3 = Theme.Muted,
    TextColor3 = Theme.Text,
    Font = FONT_SEMI,
    TextSize = 14.5,
    TextXAlignment = Enum.TextXAlignment.Left,
    ClearTextOnFocus = false,
    Visible = false,
    ZIndex = 32,
    Parent = ModalBox,
}, {
    make("UICorner", { CornerRadius = UDim.new(0, 7) }),
    make("UIStroke", { Color = Theme.Border, Thickness = 1 }),
    make("UIPadding", { PaddingLeft = UDim.new(0, 9), PaddingRight = UDim.new(0, 9) }),
})

local ModalScroll = make("ScrollingFrame", {
    Position = UDim2.fromOffset(10, 40),
    Size = UDim2.new(1, -20, 1, -50),
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    ScrollBarThickness = 4,
    ScrollBarImageColor3 = Theme.Accent,
    CanvasSize = UDim2.fromOffset(0, 0),
    AutomaticCanvasSize = Enum.AutomaticSize.Y,
    VerticalScrollBarInset = Enum.ScrollBarInset.ScrollBar,
    ZIndex = 32,
    Parent = ModalBox,
}, {
    make("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 5) }),
})

local ModalFooter = make("Frame", {
    Size = UDim2.new(1, -20, 0, 32),
    Position = UDim2.new(0, 10, 1, -38),
    BackgroundTransparency = 1,
    Visible = false,
    ZIndex = 32,
    Parent = ModalBox,
})

local ModalSelectAllBtn = make("TextButton", {
    Size = UDim2.new(0.48, 0, 1, 0),
    Position = UDim2.fromOffset(0, 0),
    BackgroundColor3 = Theme.AccentDim,
    Text = "Pilih Semua",
    TextColor3 = Theme.Accent,
    Font = FONT_BOLD,
    TextSize = 14,
    AutoButtonColor = false,
    ZIndex = 33,
    Parent = ModalFooter,
}, {
    make("UICorner", { CornerRadius = UDim.new(0, 7) }),
    make("UIStroke", { Color = Theme.Accent, Transparency = 0.35, Thickness = 1 }),
})

local ModalDoneBtn = make("TextButton", {
    Size = UDim2.new(0.48, 0, 1, 0),
    Position = UDim2.new(0.52, 0, 0, 0),
    BackgroundColor3 = Theme.Success,
    Text = "Selesai",
    TextColor3 = Theme.Bg,
    Font = FONT_BOLD,
    TextSize = 14,
    AutoButtonColor = false,
    ZIndex = 33,
    Parent = ModalFooter,
}, {
    make("UICorner", { CornerRadius = UDim.new(0, 7) }),
})

local currentModalRenderer = nil
local currentSelectAllCb = nil

local function closePopupModal()
    elevateIdentity()
    ModalOverlay.Visible = false
    currentModalRenderer = nil
    currentSelectAllCb = nil
end

ModalOverlay.MouseButton1Click:Connect(closePopupModal)
ModalCloseBtn.MouseButton1Click:Connect(closePopupModal)
ModalDoneBtn.MouseButton1Click:Connect(closePopupModal)
ModalSelectAllBtn.MouseButton1Click:Connect(function()
    if currentSelectAllCb then currentSelectAllCb() end
    if currentModalRenderer then currentModalRenderer() end
end)
trackConn(ModalSearch:GetPropertyChangedSignal("Text"):Connect(function()
    if currentModalRenderer then currentModalRenderer() end
end))

local function openPopupModal(title, getItems, isSelectedFn, onPickFn, isMulti, onSelectAllFn)
    elevateIdentity()
    ModalTitle.Text = title
    ModalSearch.Text = ""
    currentSelectAllCb = onSelectAllFn

    local allItems = getItems()
    local showSearch = (#allItems > 6)
    ModalSearch.Visible = showSearch
    ModalFooter.Visible = (isMulti == true)

    local topOff = showSearch and 74 or 40
    local botPad = (isMulti == true) and 44 or 10
    local rowCount = math.clamp(#allItems, 1, 5)
    local calcH = topOff + (rowCount * 39) + botPad + 8
    ModalBox.Size = UDim2.fromOffset(330, math.clamp(calcH, 130, 305))
    ModalScroll.Position = UDim2.fromOffset(10, topOff)
    ModalScroll.Size = UDim2.new(1, -20, 1, -(topOff + botPad))

    local function render()
        elevateIdentity()
        for _, child in ipairs(ModalScroll:GetChildren()) do
            if child:IsA("GuiObject") then child:Destroy() end
        end
        local q = showSearch and string.lower(ModalSearch.Text or "") or ""
        local items = getItems()
        local shown = 0
        for idx, item in ipairs(items) do
            local lbl = tostring(item.Label or item)
            if q == "" or string.find(string.lower(lbl), q, 1, true) ~= nil then
                shown = shown + 1
                local sel = isSelectedFn(item)
                local btn = make("TextButton", {
                    Size = UDim2.new(1, -4, 0, 34),
                    BackgroundColor3 = sel and Theme.AccentDim or Theme.Card,
                    Text = (sel and "  [✓]  " or "  ") .. lbl,
                    TextColor3 = sel and Theme.Accent or Theme.Text,
                    Font = sel and FONT_BOLD or FONT_SEMI,
                    TextSize = 15,
                    TextXAlignment = Enum.TextXAlignment.Left,
                    TextTruncate = Enum.TextTruncate.AtEnd,
                    AutoButtonColor = false,
                    LayoutOrder = idx,
                    ZIndex = 33,
                    Parent = ModalScroll,
                }, {
                    make("UICorner", { CornerRadius = UDim.new(0, 7) }),
                })
                if sel then
                    make("UIStroke", { Color = Theme.Accent, Transparency = 0.3, Thickness = 1, Parent = btn })
                end
                btn.MouseButton1Click:Connect(function()
                    onPickFn(item)
                    if isMulti then render() else closePopupModal() end
                end)
            end
        end
        if shown == 0 then
            make("TextLabel", {
                Size = UDim2.new(1, 0, 0, 32),
                BackgroundTransparency = 1,
                Text = "Tidak ada data.",
                TextColor3 = Theme.Muted,
                Font = FONT_SEMI,
                TextSize = 14.5,
                ZIndex = 33,
                Parent = ModalScroll,
            })
        end
    end

    currentModalRenderer = render
    render()
    ModalOverlay.Visible = true
end

--// ============================================================
--// LEFT COLUMN: FILTER MUTASI
--// ============================================================
local refreshPetSummary

makeSectionLabel(LeftCol, "1. FILTER MUTASI PET", 1)

local mutationSpecs = {
    { key = "Normal",  text = "Include Non Mutasi To Trade",     def = true },
    { key = "Gold",    text = "Include Mutasi Gold To Trade",    def = false },
    { key = "Shiny",   text = "Include Mutasi Shiny To Trade",   def = false },
    { key = "Diamond", text = "Include Mutasi Diamond To Trade", def = false },
    { key = "Rainbow", text = "Include Mutasi Rainbow To Trade", def = false },
}

for idx, spec in ipairs(mutationSpecs) do
    createToggleRow(LeftCol, spec.text, spec.def, idx + 1, function(v)
        mutationFilters[spec.key] = v
        if refreshPetSummary then refreshPetSummary() end
    end)
end

--// ============================================================
--// RIGHT COLUMN: TARGET PLAYER, PET BAG, MAX, AUTO TRADE, STATUS
--// ============================================================

-- Helper row: [ Dropdown Button ] [ Scan Button ]
local function createDropdownWithScan(parent, placeholder, scanText, order, onOpen, onScan)
    local row = make("Frame", {
        Size = UDim2.new(1, 0, 0, 34),
        BackgroundTransparency = 1,
        LayoutOrder = order,
        Parent = parent,
    })

    local dropBtn = make("TextButton", {
        Size = UDim2.new(1, -68, 1, 0),
        BackgroundColor3 = Theme.InputBg,
        Text = "",
        AutoButtonColor = false,
        Parent = row,
    }, {
        make("UICorner", { CornerRadius = UDim.new(0, 8) }),
        make("UIStroke", { Color = Theme.Border, Thickness = 1.1 }),
    })

    local valLbl = make("TextLabel", {
        Size = UDim2.new(1, -24, 1, 0),
        Position = UDim2.fromOffset(9, 0),
        BackgroundTransparency = 1,
        Text = placeholder,
        TextColor3 = Theme.Text,
        Font = FONT_BOLD,
        TextSize = 14.5,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd,
        Parent = dropBtn,
    })

    make("TextLabel", {
        Size = UDim2.fromOffset(18, 34),
        Position = UDim2.new(1, -20, 0, 0),
        BackgroundTransparency = 1,
        Text = "▼",
        TextColor3 = Theme.Accent,
        Font = FONT_BOLD,
        TextSize = 11,
        Parent = dropBtn,
    })

    local scanBtn = make("TextButton", {
        Size = UDim2.fromOffset(62, 34),
        Position = UDim2.new(1, -62, 0, 0),
        BackgroundColor3 = Theme.AccentDim,
        Text = scanText,
        TextColor3 = Theme.Accent,
        Font = FONT_BOLD,
        TextSize = 14,
        AutoButtonColor = false,
        Parent = row,
    }, {
        make("UICorner", { CornerRadius = UDim.new(0, 8) }),
        make("UIStroke", { Color = Theme.Accent, Transparency = 0.35, Thickness = 1 }),
    })

    dropBtn.MouseButton1Click:Connect(onOpen)
    scanBtn.MouseButton1Click:Connect(onScan)

    return valLbl
end

-- 2. Target Player
makeSectionLabel(RightCol, "2. TARGET PLAYER", 1)

local playerValLbl
local function getServerPlayersList()
    local list = {}
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LocalPlayer then
            local lbl = (plr.DisplayName ~= plr.Name)
                and (plr.DisplayName .. " (@" .. plr.Name .. ")")
                or plr.Name
            table.insert(list, { UserId = plr.UserId, Name = plr.Name, DisplayName = plr.DisplayName, Label = lbl })
        end
    end
    table.sort(list, function(a, b) return a.Label < b.Label end)
    return list
end

local function refreshPlayerSummary()
    elevateIdentity()
    if targetUserId then
        local plr = Players:GetPlayerByUserId(targetUserId)
        if plr then
            playerValLbl.Text = plr.DisplayName .. " (@" .. plr.Name .. ")"
            playerValLbl.TextColor3 = Theme.Success
            return
        else
            targetUserId = nil
            targetDisplayName = nil
        end
    end
    local count = #getServerPlayersList()
    playerValLbl.Text = (count > 0) and ("Pilih Player (" .. count .. " online)") or "Tidak ada player lain"
    playerValLbl.TextColor3 = Theme.Subtext
end

playerValLbl = createDropdownWithScan(RightCol, "Pilih Player...", "Scan", 2, function()
    openPopupModal(
        "Pilih Target Player",
        getServerPlayersList,
        function(item) return item.UserId == targetUserId end,
        function(item)
            targetUserId = item.UserId
            targetDisplayName = item.DisplayName
            refreshPlayerSummary()
        end,
        false
    )
end, function()
    refreshPlayerSummary()
end)

-- 3. Daftar Pet di Bag
makeSectionLabel(RightCol, "3. DAFTAR PET DI BAG (SKIP EQUIP & AT SEA)", 3)

local petValLbl
local function getPetPopupItems()
    local groups = scanTradeablePets()
    local list = {}
    for _, g in ipairs(groups) do
        table.insert(list, {
            Name = g.Name,
            Count = g.Count,
            Label = string.format("%s (x%d)", g.Name, g.Count),
        })
    end
    return list
end

refreshPetSummary = function()
    elevateIdentity()
    local groups, uids = scanTradeablePets()
    local selectedKindCount = 0
    local validSet = {}
    for _, g in ipairs(groups) do
        validSet[g.Name] = true
        if selectedPetNames[g.Name] then
            selectedKindCount = selectedKindCount + 1
        end
    end
    for k, _ in pairs(selectedPetNames) do
        if not validSet[k] then selectedPetNames[k] = nil end
    end

    if #groups == 0 then
        petValLbl.Text = "0 pet siap trade"
        petValLbl.TextColor3 = Theme.Warning
    elseif selectedKindCount == 0 then
        petValLbl.Text = "Pilih Pet (" .. #groups .. " jenis di bag)"
        petValLbl.TextColor3 = Theme.Subtext
    else
        petValLbl.Text = string.format("%d jenis • %d pet siap", selectedKindCount, #uids)
        petValLbl.TextColor3 = Theme.Success
    end
end

petValLbl = createDropdownWithScan(RightCol, "Scan Bag...", "Scan", 4, function()
    openPopupModal(
        "Pilih Pet Untuk Trade (Multi)",
        getPetPopupItems,
        function(item) return selectedPetNames[item.Name] == true end,
        function(item)
            selectedPetNames[item.Name] = not selectedPetNames[item.Name]
            refreshPetSummary()
        end,
        true,
        function()
            local items = getPetPopupItems()
            local allOn = true
            for _, it in ipairs(items) do
                if not selectedPetNames[it.Name] then allOn = false break end
            end
            for _, it in ipairs(items) do
                selectedPetNames[it.Name] = not allOn
            end
            refreshPetSummary()
        end
    )
end, function()
    refreshPetSummary()
end)

-- 4. Jumlah Pet Per Trade (Maks 40)
makeSectionLabel(RightCol, "4. JUMLAH PET PER TRADE (MAKS 40)", 5)

local amtRow = make("Frame", {
    Size = UDim2.new(1, 0, 0, 32),
    BackgroundTransparency = 1,
    LayoutOrder = 6,
    Parent = RightCol,
}, {
    make("UIListLayout", {
        FillDirection = Enum.FillDirection.Horizontal,
        SortOrder = Enum.SortOrder.LayoutOrder,
        Padding = UDim.new(0, 6),
    }),
})

local amtButtons = {}
local amtValues = { 10, 20, 30, 40 }
local function refreshAmtButtons()
    elevateIdentity()
    for _, b in ipairs(amtButtons) do
        local active = (b.Val == maxPerTrade)
        b.Btn.BackgroundColor3 = active and Theme.AccentDim or Theme.Card
        b.Btn.TextColor3 = active and Theme.Accent or Theme.Subtext
        b.Stroke.Color = active and Theme.Accent or Theme.Border
    end
end

for idx, val in ipairs(amtValues) do
    local b = make("TextButton", {
        Size = UDim2.new(0.25, -4.5, 1, 0),
        BackgroundColor3 = Theme.Card,
        Text = tostring(val) .. " Pet",
        TextColor3 = Theme.Subtext,
        Font = FONT_BOLD,
        TextSize = 14,
        AutoButtonColor = false,
        LayoutOrder = idx,
        Parent = amtRow,
    }, {
        make("UICorner", { CornerRadius = UDim.new(0, 7) }),
    })
    local st = make("UIStroke", { Color = Theme.Border, Thickness = 1, Parent = b })
    table.insert(amtButtons, { Val = val, Btn = b, Stroke = st })
    b.MouseButton1Click:Connect(function()
        maxPerTrade = val
        refreshAmtButtons()
    end)
end
refreshAmtButtons()

-- 5. Kontrol Auto Trade + Live Status
makeSectionLabel(RightCol, "5. KONTROL AUTO TRADE", 7)

local autoTradeToggleRef

-- Status Card
local StatusCard = make("Frame", {
    Size = UDim2.new(1, 0, 0, 50),
    BackgroundColor3 = Theme.InputBg,
    LayoutOrder = 9,
    Parent = RightCol,
}, {
    make("UICorner", { CornerRadius = UDim.new(0, 8) }),
})
local StatusStroke = make("UIStroke", { Color = Theme.Accent, Transparency = 0.4, Thickness = 1, Parent = StatusCard })

local StatusTitle = make("TextLabel", {
    Size = UDim2.new(1, -16, 0, 18),
    Position = UDim2.fromOffset(8, 5),
    BackgroundTransparency = 1,
    Text = "Siap Digunakan",
    TextColor3 = Theme.Accent,
    Font = FONT_BOLD,
    TextSize = 14.5,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextTruncate = Enum.TextTruncate.AtEnd,
    Parent = StatusCard,
})

local StatusDetail = make("TextLabel", {
    Size = UDim2.new(1, -16, 0, 22),
    Position = UDim2.fromOffset(8, 23),
    BackgroundTransparency = 1,
    Text = "Pilih target & pet, lalu aktifkan Auto Trade.",
    TextColor3 = Theme.Subtext,
    Font = FONT_SEMI,
    TextSize = 13.5,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextTruncate = Enum.TextTruncate.AtEnd,
    Parent = StatusCard,
})

local function setStatus(title, detail, col)
    if destroyed then return end
    elevateIdentity()
    pcall(function()
        StatusTitle.Text = tostring(title or "")
        StatusDetail.Text = tostring(detail or "")
        local c = col or Theme.Accent
        StatusTitle.TextColor3 = c
        StatusStroke.Color = c
    end)
end

--// ============================================================
--// TRADE LOGIC (ALL-IN-ONE + DELAY ANTAR TRADE)
--// ============================================================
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

    tradeRevision = tradeRevision + 1
    tradeOfferSent = true
    tradeHasAnyOffer = true
    lastOfferBatchCount = count
    tradeReadyUnlockAt = os.clock() + 5.2

    setStatus("Mengisi Pet (" .. count .. ")", "Memasukkan " .. count .. " pet... Tunggu CD 5 detik.", Theme.Accent)
    fireTrade({
        Action = "Offer",
        Refs = refs,
        Revision = tradeRevision,
    })
    return true
end

if TradeUpdate then
    trackConn(TradeUpdate.OnClientEvent:Connect(function(msg)
        if destroyed or type(msg) ~= "table" then return end
        local t = msg.Type
        if type(t) ~= "string" then return end

        if t == "Request" then
            if autoTradeEnabled and not tradeActive then
                setStatus("Incoming Trade", "Otomatis menerima request trade masuk...", Theme.Accent)
                task.delay(0.25, function()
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
                    task.delay(0.35, function()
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
            totalTradedCount = totalTradedCount + lastOfferBatchCount
            resetTradeSession()
            nextTradeAllowedAt = os.clock() + delayBetweenTrades
            if totalTradedCount > 0 then
                setStatus("Trade Selesai!", "Terkirim: " .. totalTradedCount .. " pet • Jeda " .. delayBetweenTrades .. "s...", Theme.Success)
            else
                setStatus("Trade Selesai!", "Trade berhasil! Standby untuk berikutnya.", Theme.Success)
            end
            task.delay(0.6, refreshPetSummary)

        elseif t == "Cancelled" or t == "Declined" or t == "Denied" or t == "FailedValidation" then
            local reason = tostring(msg.Message or msg.Reason or t)
            resetTradeSession()
            nextTradeAllowedAt = os.clock() + 3.0
            setStatus("Trade Berakhir", reason, Theme.Warning)
            task.delay(0.5, refreshPetSummary)
        end
    end))
end

-- Loop utama (All-in-One)
task.spawn(function()
    local lastRequestSent = 0
    local lastReadyAttempt = 0
    local lastConfirmAttempt = 0

    while not destroyed do
        task.wait(0.25)

        if autoTradeEnabled then
            local now = os.clock()
            if tradeActive then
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
                                string.format("Menunggu %.1f detik sebelum klik Ready...", remain),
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
                local targetPlr = targetUserId and Players:GetPlayerByUserId(targetUserId) or nil
                local _, uids = scanTradeablePets()

                if targetPlr and #uids > 0 then
                    if now < nextTradeAllowedAt then
                        local waitRem = math.ceil(nextTradeAllowedAt - now)
                        setStatus("Jeda Trade (" .. waitRem .. "s)", "Tunggu " .. waitRem .. " detik sebelum batch berikutnya...", Theme.Warning)
                    elseif (now - lastRequestSent) >= 3.5 then
                        lastRequestSent = now
                        setStatus(
                            "Mengirim Request",
                            string.format("Ke %s (%d pet tersisa)...", tostring(targetDisplayName or targetPlr.Name), #uids),
                            Theme.Accent
                        )
                        fireTrade({
                            Action = "Request",
                            TargetUserId = targetPlr.UserId,
                        })
                    end
                elseif targetPlr and #uids == 0 and totalTradedCount > 0 then
                    setStatus("Selesai!", "Semua pet terpilih (" .. totalTradedCount .. " pet) terkirim.", Theme.Success)
                    autoTradeEnabled = false
                    if autoTradeToggleRef then autoTradeToggleRef.Set(false, true) end
                    refreshPetSummary()
                else
                    setStatus("Standby (Auto Accept)", "Menunggu request masuk (atau pilih Target & Pet).", Theme.Success)
                end
            end
        end
    end
end)

autoTradeToggleRef = createToggleRow(RightCol, "Auto Trade (All-in-One)", false, 8, function(on)
    autoTradeEnabled = on
    if on then
        totalTradedCount = 0
        nextTradeAllowedAt = 0
        local targetPlr = targetUserId and Players:GetPlayerByUserId(targetUserId) or nil
        local _, uids = scanTradeablePets()
        if targetPlr and #uids > 0 then
            setStatus("Auto Trade ON", "Kirim " .. #uids .. " pet ke " .. tostring(targetDisplayName or targetPlr.Name) .. ".", Theme.Success)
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
    if min then closePopupModal() end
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
    connections = {}
    elevateIdentity()
    pcall(function() ScreenGui:Destroy() end)
end

_G.__AutoTradeMiniHubCleanup = cleanup
CloseBtn.MouseButton1Click:Connect(cleanup)

-- Auto-refresh player list saat ada player join/leave
trackConn(Players.PlayerAdded:Connect(function() task.delay(0.5, refreshPlayerSummary) end))
trackConn(Players.PlayerRemoving:Connect(function() task.delay(0.5, refreshPlayerSummary) end))

-- Initial Scan
refreshPlayerSummary()
refreshPetSummary()
setStatus("Siap Digunakan", "Pilih target & pet, lalu nyalakan Auto Trade. (RightCtrl)", Theme.Accent)
