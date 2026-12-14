--=====================================================================
--  Illegal Soccer · AUTO AIM / AUTO SHOT GOL
--  Ngarahin tendangan ke gawang lawan, milih pojok yang jauh dari keeper,
--  dan (opsional) nulis ulang vektor arah di paket FireServer.
--
--  Jalan bareng hub akiradv atau tanpa hub.
--  loadstring(game:HttpGet("<url file ini>"))()
--
--  Author: REQ
--=====================================================================

local Players           = game:GetService("Players")
local RunService        = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace         = game:GetService("Workspace")
local UserInputService  = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer

if not game:IsLoaded() then game.Loaded:Wait() end

local Env = _G
pcall(function()
    if type(getgenv) == "function" then
        local g = getgenv()
        if type(g) == "table" then Env = g end
    end
end)

if type(Env.AutoAim_Unload) == "function" then pcall(Env.AutoAim_Unload) end

--=====================================================================
-- CONFIG
--=====================================================================
local CFG = {
    Enabled       = false,  -- master switch
    FarCorner     = true,   -- true = pojok jauh dari keeper, false = tengah
    Inset         = 2.2,    -- stud dari tiang biar nggak kena mistar
    SteerCamera   = true,   -- puter kamera ke gawang selama charge
    RotateChar    = false,  -- puter karakter juga (kalau kamera nggak ngefek)
    RewritePacket = true,   -- tulis ulang Vector3 arah di FireServer / fungsi shoot
    CurveBias     = true,   -- paksa sisi curve ke sisi yang kosong (kalau hub aktif)
    Loft          = 0.00,   -- 0 = tendangan datar; 0.15 = agak naik
    Range         = 60,     -- jarak maksimal dari gawang sebelum aim dimatikan
    Debug         = false,
}

--=====================================================================
-- MODULE LOADER
--=====================================================================
local M = {}

local function loadModule(path)
    local obj = ReplicatedStorage
    for name in string.gmatch(path, "[^%.]+") do
        obj = obj:FindFirstChild(name) or obj:WaitForChild(name, 3)
        if not obj then return nil end
    end
    local ok, res = pcall(require, obj)
    if ok and type(res) == "table" then return res end
    return nil
end

local MODULES = {
    ShootClient = "Client.Gameplay.Actions.Shoot",
    KickCore    = "Modules.Actions.KickCore",
    CurvedKicks = "Modules.CurvedKicks",
    Renderer    = "Client.Gameplay.Ball.Renderer",
    Teams       = "Client.Gameplay.ActorTeams",
    Match       = "Modules.Gameplay.MatchSettings",
}

for key, path in pairs(MODULES) do
    M[key] = loadModule(path)
end

--=====================================================================
-- HELPERS
--=====================================================================
local function finite(n)
    return type(n) == "number" and n == n and math.abs(n) < math.huge
end

local function flat(v)
    return Vector3.new(v.X, 0, v.Z)
end

local function hrpOf(character)
    return character and character:FindFirstChild("HumanoidRootPart")
end

local function myHRP()
    return hrpOf(LocalPlayer.Character)
end

local function ballPosition()
    local r = M.Renderer
    if r then
        if type(r.GetBall) == "function" then
            local ok, ball = pcall(r.GetBall)
            if ok and typeof(ball) == "Instance" and ball:IsA("BasePart") then
                return ball.Position
            end
        end
        if type(r.GetPosition) == "function" then
            local ok, pos = pcall(r.GetPosition)
            if ok and typeof(pos) == "Vector3" then return pos end
        end
    end
    local folder = Workspace:FindFirstChild("Ball")
    if folder then
        local part = folder:FindFirstChildWhichIsA("BasePart", true)
        if part then return part.Position end
    end
    return nil
end

-- fallback kalau module ShootClient nggak ada / API-nya beda versi:
-- charge dideteksi dari tombol mouse kiri yang ditahan sambil bawa bola.
local mouseHeld = false

local function isCharging()
    local sc = M.ShootClient
    if not (sc and type(sc.IsCharging) == "function") then return mouseHeld end
    local ok, v = pcall(sc.IsCharging)
    if not ok then return mouseHeld end
    if v ~= true then return false end
    if type(sc.IsForcedClearCharging) == "function" then
        local ok2, c = pcall(sc.IsForcedClearCharging)
        if ok2 and c == true then return false end
    end
    return true
end

-- sumber mouseHeld buat fallback di atas
local mouseConns = {}
if UserInputService then
    mouseConns[#mouseConns + 1] = UserInputService.InputBegan:Connect(function(input, processed)
        if processed then return end
        local t = input.UserInputType
        if t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch then
            mouseHeld = true
        end
    end)
    mouseConns[#mouseConns + 1] = UserInputService.InputEnded:Connect(function(input)
        local t = input.UserInputType
        if t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch then
            mouseHeld = false
        end
    end)
end

local function myTeam()
    local t = M.Teams
    if t and type(t.GetActorTeamName) == "function" then
        local ok, name = pcall(t.GetActorTeamName, LocalPlayer)
        if ok and type(name) == "string" then return name end
    end
    return nil
end

--=====================================================================
-- GOAL RESOLUTION
--=====================================================================
local goalCache = { goal = nil, at = 0 }

local function goalOfTeam(teamName)
    local map  = Workspace:FindFirstChild("Map")
    local data = map and map:FindFirstChild("Data")
    local f    = data and teamName and data:FindFirstChild(teamName)
    local g    = f and f:FindFirstChild("Goal")
    if g and g:IsA("BasePart") then return g end
    return nil
end

local function attackGoal()
    local now = os.clock()
    local g = goalCache.goal
    if g and g.Parent and now - goalCache.at < 1 then return g end

    local team = myTeam()
    local target = nil

    if team then
        local opp = nil
        if M.Match and type(M.Match.GetOpposingTeamName) == "function" then
            local ok, v = pcall(M.Match.GetOpposingTeamName, team)
            if ok then opp = v end
        end
        if opp then target = goalOfTeam(opp) end

        if not target then
            local map  = Workspace:FindFirstChild("Map")
            local data = map and map:FindFirstChild("Data")
            if data then
                for _, f in ipairs(data:GetChildren()) do
                    if f.Name ~= team then
                        local cand = f:FindFirstChild("Goal")
                        if cand and cand:IsA("BasePart") then
                            target = cand
                            break
                        end
                    end
                end
            end
        end
    end

    goalCache.goal = target
    goalCache.at   = now
    return target
end

-- mouth of the goal: lateral axis + half width
local function goalFrame(goal)
    local size, cf = goal.Size, goal.CFrame
    local thinX = size.X < size.Z * 0.5
    local lateral = thinX and cf.LookVector or cf.RightVector
    local width   = thinX and size.Z or size.X
    local l = flat(lateral)
    if l.Magnitude < 1e-3 then l = Vector3.new(1, 0, 0) end
    return l.Unit, width * 0.5, cf
end

local function keeperLateral(goalPos, lateral)
    local best = nil
    local function consider(character)
        if not character then return end
        local hrp = hrpOf(character)
        if not hrp then return end
        local isGK = false
        if M.Match and type(M.Match.IsGoalkeeperCharacter) == "function" then
            local ok, v = pcall(M.Match.IsGoalkeeperCharacter, character)
            isGK = ok and v == true
        end
        if isGK then
            local lat = (hrp.Position - goalPos):Dot(lateral)
            if best == nil or math.abs(lat) < math.abs(best) then best = lat end
        end
    end

    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LocalPlayer then consider(plr.Character) end
    end
    local folder = Workspace:FindFirstChild("Characters")
    if folder then
        local npcs = folder:FindFirstChild("NPCs") or folder
        for _, c in ipairs(npcs:GetChildren()) do
            if c:IsA("Model") then consider(c) end
        end
    end
    return best
end

--=====================================================================
-- AIM
--=====================================================================
local aim = { dir = nil, at = 0, side = 0, target = nil }

local function computeAim(fromPos, goal)
    local lateral, halfW, cf = goalFrame(goal)
    local goalPos = goal.Position
    local side = 0

    if CFG.FarCorner then
        local keeperLat = keeperLateral(goalPos, lateral)
        if keeperLat and math.abs(keeperLat) > 0.3 then
            side = keeperLat > 0 and -1 or 1
        else
            side = 1
        end
    end

    local offset = side * math.max(0, halfW - CFG.Inset)
    local target = goalPos + lateral * offset + Vector3.new(0, 0.9, 0)

    local toTarget = target - fromPos
    local l = flat(toTarget)
    if l.Magnitude < 1 then return nil end

    local dir = l.Unit
    if CFG.Loft > 0 then
        local d = toTarget.Magnitude
        dir = (l + Vector3.new(0, d * CFG.Loft, 0)).Unit
    end

    local forward = flat(cf.LookVector)
    if forward.Magnitude > 1e-3 and dir:Dot(forward.Unit) < -0.2 then
        if CFG.Debug then warn("[AutoAim] target behind, skip") end
        return nil
    end

    if (goalPos - fromPos).Magnitude > CFG.Range then return nil end

    return dir, { side = side, target = target, halfW = halfW }
end

local function steerCamera(dir)
    local cam = Workspace.CurrentCamera
    if not cam then return end
    local look = cam.CFrame.LookVector
    local newLook = Vector3.new(dir.X, look.Y, dir.Z)
    if newLook.Magnitude < 1e-3 then return end
    cam.CFrame = CFrame.lookAt(cam.CFrame.Position, cam.CFrame.Position + newLook.Unit * 10)
end

local function applyCurve(side)
    if not CFG.CurveBias or side == 0 then return end
    local shared = (type(getgenv) == "function" and getgenv().IS_HubShared) or nil
    if type(shared) ~= "table" or type(shared.Config) ~= "table" then return end
    if type(shared.Roll) == "table" then shared.Roll.active = false end
    shared.Config.CurveSide = side > 0 and "Right" or "Left"
end

--=====================================================================
-- INJECTION
--=====================================================================
local ballRemotes = {}
local hookedRemotes = false
local wrappedFns = {}

local function refreshRemotes()
    ballRemotes = {}
    local remotes = ReplicatedStorage:FindFirstChild("Remotes")
    local ball = remotes and remotes:FindFirstChild("Ball")
    if not ball then return end
    for _, c in ipairs(ball:GetChildren()) do
        if c:IsA("RemoteEvent") or c:IsA("UnreliableRemoteEvent") then
            ballRemotes[c] = true
        end
    end
end

-- jendela tembak: rewrite HANYA boleh jalan saat charge / tepat setelah release.
-- tanpa ini, arah unit apa pun di paket (pass, tackle, emot) ikut ketimpa.
local shotWindow = 0

local function aimFresh()
    return aim.dir ~= nil
        and (os.clock() - aim.at) < 0.35
        and os.clock() <= shotWindow
end

-- yang dipilih: Vector3 unit dlm argumen diganti arah aim
local function rewriteArgs(args, n)
    local replaced = false
    for i = 1, n do
        local v = args[i]
        if typeof(v) == "Vector3" then
            local mag = v.Magnitude
            if mag > 0.9 and mag < 1.1 then
                args[i] = aim.dir
                replaced = true
                break
            end
        end
    end
    return replaced
end

local function installNamecallHook()
    if hookedRemotes then return true end
    if type(getrawmetatable) ~= "function" then return false end

    local ok = pcall(function()
        local mt  = getrawmetatable(game)
        local old = mt.__namecall
        if type(old) ~= "function" then error("no namecall") end
        if type(setreadonly) == "function" then setreadonly(mt, false) end

        local fn = function(self, ...)
            if CFG.Enabled and CFG.RewritePacket and ballRemotes[self] and aimFresh() then
                local method = type(getnamecallmethod) == "function" and getnamecallmethod() or nil
                if method == "FireServer" then
                    local n = select("#", ...)
                    local args = { ... }
                    if rewriteArgs(args, n) then
                        if CFG.Debug then print("[AutoAim] packet rewritten", aim.dir) end
                        return old(self, table.unpack(args, 1, n))
                    end
                end
            end
            return old(self, ...)
        end

        if type(newcclosure) == "function" then fn = newcclosure(fn) end
        mt.__namecall = fn
        if type(setreadonly) == "function" then setreadonly(mt, true) end
    end)

    hookedRemotes = ok
    if not ok and CFG.Debug then
        warn("[AutoAim] namecall hook gagal (executor limitation)")
    end
    return ok
end

-- hook langsung ke fungsi module shoot: kalau game ngirim arah lewat fungsi
-- (bukan lewat remote dari script kita), ini yang nangkep.
local function hookModuleFunctions(mod, label)
    if type(mod) ~= "table" then return end
    for key, value in pairs(mod) do
        local name = type(key) == "string" and key or ""
        local interesting = string.find(name, "hoot") or string.find(name, "ick")
            or string.find(name, "elease") or string.find(name, "ire")
        if type(value) == "function" and interesting then
            local original = value
            local wrapped = function(...)
                if CFG.Enabled and CFG.RewritePacket and aimFresh() then
                    local n = select("#", ...)
                    local args = { ... }
                    if rewriteArgs(args, n) then
                        if CFG.Debug then print("[AutoAim] " .. label .. "." .. key .. " rewritten") end
                        return original(table.unpack(args, 1, n))
                    end
                end
                return original(...)
            end
            local ok = pcall(function() mod[key] = wrapped end)
            if ok and mod[key] == wrapped then
                wrappedFns[#wrappedFns + 1] = { mod = mod, key = key, original = original }
            end
        end
    end
end

refreshRemotes()
task.spawn(function()
    task.wait(4)
    refreshRemotes()
    installNamecallHook()
    hookModuleFunctions(M.ShootClient, "ShootClient")
    hookModuleFunctions(M.KickCore, "KickCore")
end)

--=====================================================================
-- MAIN LOOP
--=====================================================================
local status = { text = "idle" }

local renderConn = RunService.RenderStepped:Connect(function()
    if not CFG.Enabled then
        aim.dir = nil
        status.text = "off"
        return
    end

    local hrp = myHRP()
    if not hrp then status.text = "no character"; return end

    local goal = attackGoal()
    if not goal then status.text = "goal not found"; return end

    local ballPos = ballPosition()
    local carrying = ballPos and (ballPos - hrp.Position).Magnitude <= 9
    if not carrying then
        aim.dir = nil
        status.text = "no ball"
        return
    end

    local dir, meta = computeAim(hrp.Position, goal)
    if not dir then status.text = "no angle"; return end

    aim.dir    = dir
    aim.at     = os.clock()
    aim.side   = meta.side
    aim.target = meta.target

    if isCharging() then
        shotWindow = os.clock() + 0.5
        status.text = string.format("charging · %s",
            meta.side > 0 and "corner R" or (meta.side < 0 and "corner L" or "center"))
        if CFG.SteerCamera then pcall(steerCamera, dir) end
        if CFG.RotateChar then
            pcall(function()
                hrp.CFrame = CFrame.lookAt(hrp.Position, hrp.Position + dir)
            end)
        end
        pcall(applyCurve, meta.side)
    else
        status.text = "ready"
    end
end)

--=====================================================================
-- GUI
--=====================================================================
local gui = Instance.new("ScreenGui")
gui.Name = "AutoAimGoal"
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.DisplayOrder = 500
local okCore = pcall(function() gui.Parent = game:GetService("CoreGui") end)
if not (okCore and gui.Parent) then
    gui.Parent = LocalPlayer:WaitForChild("PlayerGui")
end

local frame = Instance.new("Frame")
frame.Size = UDim2.fromOffset(250, 300)
frame.Position = UDim2.new(0, 24, 0, 140)
frame.BackgroundColor3 = Color3.fromRGB(16, 17, 21)
frame.BorderSizePixel = 0
frame.Active = true
frame.Parent = gui

local stroke = Instance.new("UIStroke")
stroke.Color = Color3.fromRGB(48, 50, 58)
stroke.Thickness = 1
stroke.Parent = frame

local corner = Instance.new("UICorner")
corner.CornerRadius = UDim.new(0, 6)
corner.Parent = frame

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, 0, 0, 30)
title.BackgroundTransparency = 1
title.Text = "  Auto Aim · Shot on Goal"
title.Font = Enum.Font.GothamMedium
title.TextSize = 13
title.TextColor3 = Color3.fromRGB(230, 231, 236)
title.TextXAlignment = Enum.TextXAlignment.Left
title.Parent = frame

local list = Instance.new("Frame")
list.Position = UDim2.fromOffset(10, 34)
list.Size = UDim2.new(1, -20, 1, -44)
list.BackgroundTransparency = 1
list.Parent = frame

local layout = Instance.new("UIListLayout")
layout.Padding = UDim.new(0, 6)
layout.SortOrder = Enum.SortOrder.LayoutOrder
layout.Parent = list

local function makeRow(text, order)
    local b = Instance.new("TextButton")
    b.Size = UDim2.new(1, 0, 0, 26)
    b.BackgroundColor3 = Color3.fromRGB(26, 27, 33)
    b.BorderSizePixel = 0
    b.AutoButtonColor = true
    b.LayoutOrder = order
    b.Font = Enum.Font.Gotham
    b.TextSize = 12
    b.TextXAlignment = Enum.TextXAlignment.Left
    b.Text = "   [ ] " .. text
    b.TextColor3 = Color3.fromRGB(170, 172, 182)
    b.Parent = list

    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, 4)
    c.Parent = b
    return b
end

local toggleRefs = {}

local function bindToggle(key, label, order)
    local b = makeRow(label, order)
    b.MouseButton1Click:Connect(function()
        CFG[key] = not CFG[key]
        if key == "Enabled" and CFG.Enabled then
            refreshRemotes()
            installNamecallHook()
        end
    end)
    toggleRefs[key] = { button = b, label = label }
end

bindToggle("Enabled",       "Enabled",            1)
bindToggle("FarCorner",     "Far corner",         2)
bindToggle("SteerCamera",   "Steer camera",       3)
bindToggle("RotateChar",    "Rotate character",   4)
bindToggle("RewritePacket", "Rewrite packet",     5)
bindToggle("CurveBias",     "Curve bias (hub)",   6)

local statusLabel = Instance.new("TextLabel")
statusLabel.Size = UDim2.new(1, 0, 0, 22)
statusLabel.BackgroundTransparency = 1
statusLabel.LayoutOrder = 7
statusLabel.Font = Enum.Font.Code
statusLabel.TextSize = 11
statusLabel.TextColor3 = Color3.fromRGB(110, 200, 130)
statusLabel.TextXAlignment = Enum.TextXAlignment.Left
statusLabel.Text = "   idle"
statusLabel.Parent = list

local unloadBtn = makeRow("Unload", 8)
unloadBtn.TextColor3 = Color3.fromRGB(220, 140, 140)

-- drag
local dragging, dragStart, startPos
title.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging, dragStart, startPos = true, input.Position, frame.Position
        input.Changed:Connect(function()
            if input.UserInputState == Enum.UserInputState.End then dragging = false end
        end)
    end
end)
frame.InputChanged:Connect(function(input)
    if dragging and input.UserInputType == Enum.UserInputType.MouseMovement then
        local d = input.Position - dragStart
        frame.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X,
                                   startPos.Y.Scale, startPos.Y.Offset + d.Y)
    end
end)

task.spawn(function()
    while gui.Parent do
        for key, ref in pairs(toggleRefs) do
            local on = CFG[key]
            ref.button.Text = (on and "   [x] " or "   [ ] ") .. ref.label
            ref.button.TextColor3 = on and Color3.fromRGB(150, 220, 160) or Color3.fromRGB(170, 172, 182)
        end
        statusLabel.Text = "   " .. status.text
        task.wait(0.2)
    end
end)

--=====================================================================
-- UNLOAD
--=====================================================================
local function unload()
    CFG.Enabled = false
    aim.dir = nil
    if renderConn then pcall(function() renderConn:Disconnect() end) end
    for _, c in ipairs(mouseConns) do
        pcall(function() c:Disconnect() end)
    end
    mouseConns = {}
    for _, rec in ipairs(wrappedFns) do
        pcall(function()
            if rec.mod[rec.key] ~= nil then rec.mod[rec.key] = rec.original end
        end)
    end
    pcall(function() gui:Destroy() end)
    Env.AutoAim_Unload = nil
end

unloadBtn.MouseButton1Click:Connect(unload)
Env.AutoAim_Unload = unload

if CFG.Debug then
    for k, v in pairs(M) do
        print("[AutoAim] module", k, v ~= nil)
    end
    print("[AutoAim] remotes:", (function()
        local n = 0
        for _ in pairs(ballRemotes) do n = n + 1 end
        return n
    end)())
end
