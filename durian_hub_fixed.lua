-- 2K | สวนทุเรียน Auto Hub (ซื้อเมล็ด + ขาย + เดินกลับบ้าน)
if getgenv().TwoK then pcall(getgenv().TwoK.Stop) end

local Hub = {
  Running = true,
  Flags = {
    HomePos = nil,
    Buy = false, Seeds = {}, BuyDelay = 4,
  },
  Threads = {},
  Conns = {},
  Stats = { S = 0, B = 0 },
  Walking = false,
}
getgenv().TwoK = Hub

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local PFS = game:GetService("PathfindingService")
local lp = Players.LocalPlayer

-- ================= Stop =================
function Hub.Stop()
  Hub.Running = false
  for _, th in ipairs(Hub.Threads) do pcall(task.cancel, th) end
  for _, c in ipairs(Hub.Conns) do pcall(function() c:Disconnect() end) end
  Hub.Threads, Hub.Conns = {}, {}
  if Hub.UI then pcall(function() Hub.UI:Destroy() end) end
end

local function spawnLoop(fn)
  local th = task.spawn(fn)
  table.insert(Hub.Threads, th)
  return th
end

-- ================= โหลด UI =================
local okUI, UI = pcall(function()
  return loadstring(game:HttpGet("https://ai.zeinstore.xyz/prism.luau"))()
end)
if not okUI or not UI then
  warn("[2K] โหลด UI ไม่สำเร็จ:", tostring(UI))
  Hub.Stop()
  return
end
Hub.UI = UI

-- ================= helpers =================
local function getRemote(name)
  local folder = RS:FindFirstChild("Remotes")
  return folder and folder:FindFirstChild(name) or nil
end

local function getRoot()
  local char = lp.Character
  local hum = char and char:FindFirstChildOfClass("Humanoid")
  local hrp = char and char:FindFirstChild("HumanoidRootPart")
  if hum and hrp and hum.Health > 0 then return char, hum, hrp end
  return nil
end

local NEAR = 8

local function isNear(hrp, pos)
  return (hrp.Position - pos).Magnitude <= NEAR
end

local function getPromptPos(prompt)
  local p = prompt.Parent
  if not p then return nil end
  if p:IsA("BasePart") then return p.Position end
  if p:IsA("Attachment") then return p.WorldPosition end
  if p:IsA("Model") then return p:GetPivot().Position end
  return nil
end

-- ---------- เดินตรง (มีกระโดดเมื่อติด) ----------
local function walkStraight(pos, timeout)
  local t0 = os.clock()
  local lastPos, lastMove = nil, os.clock()
  while Hub.Running and os.clock() - t0 < timeout do
    local _, hum, hrp = getRoot()
    if not hrp then return false end
    if isNear(hrp, pos) then return true end
    hum:MoveTo(pos)
    -- ถ้าไม่ขยับเกิน 1.2 วิ ให้กระโดด (ติดขอบ/สิ่งกีดขวางเตี้ย)
    if not lastPos or (hrp.Position - lastPos).Magnitude > 0.5 then
      lastPos, lastMove = hrp.Position, os.clock()
    elseif os.clock() - lastMove > 1.2 then
      hum.Jump = true
      lastMove = os.clock()
    end
    task.wait(0.2)
  end
  local _, _, hrp = getRoot()
  return hrp ~= nil and isNear(hrp, pos)
end

-- ---------- เดินตามเส้นทาง Pathfinding (หลบสิ่งกีดขวาง) ----------
local function walkPath(pos, timeout)
  local t0 = os.clock()
  for _ = 1, 3 do -- คำนวณเส้นทางใหม่ได้สูงสุด 3 รอบ
    if not Hub.Running or os.clock() - t0 > timeout then break end
    local _, _, hrp = getRoot()
    if not hrp then return false end
    if isNear(hrp, pos) then return true end

    local path = PFS:CreatePath({ AgentRadius = 2, AgentHeight = 5, AgentCanJump = true })
    local ok = pcall(function() path:ComputeAsync(hrp.Position, pos) end)
    if ok and path.Status == Enum.PathStatus.Success then
      for _, wp in ipairs(path:GetWaypoints()) do
        if not Hub.Running or os.clock() - t0 > timeout then break end
        local _, h, r = getRoot()
        if not r then return false end
        if wp.Action == Enum.PathWaypointAction.Jump then h.Jump = true end
        h:MoveTo(wp.Position)
        local done = false
        local con = h.MoveToFinished:Connect(function() done = true end)
        local t1 = os.clock()
        while not done and os.clock() - t1 < 2.5 and Hub.Running do task.wait(0.05) end
        con:Disconnect()
        if not done then h.Jump = true end
      end
    else
      break -- คำนวณเส้นทางไม่ได้ → ไปเดินตรงแทน
    end
  end
  local _, _, hrp = getRoot()
  if hrp and isNear(hrp, pos) then return true end
  return walkStraight(pos, math.max(5, timeout - (os.clock() - t0)))
end

-- ---------- หาตำแหน่งบ้าน ----------
local function getHomePos()
  if Hub.Flags.HomePos then return Hub.Flags.HomePos end
  local map = workspace:FindFirstChild("Map")
  local bases = map and map:FindFirstChild("Bases")
  if not bases then return nil end
  local id = lp:GetAttribute("BaseId")
  local b = id and bases:FindFirstChild("Base" .. tostring(id))
  if not b then
    for _, c in ipairs(bases:GetChildren()) do
      if c:GetAttribute("OwnerUserId") == lp.UserId then b = c break end
    end
  end
  if not b then return nil end
  local sp = b:FindFirstChild("Spawn", true) or b:FindFirstChild("SpawnLocation", true)
  if sp and sp:IsA("BasePart") then return sp.Position end
  if b:IsA("Model") then return b:GetPivot().Position end
  local part = b:FindFirstChildWhichIsA("BasePart", true)
  return part and part.Position or nil
end

-- ---------- หา prompt ร้านขาย (ไว้กดให้ถ้าอยู่ใกล้) ----------
local autoSellPrompt = nil
local function findSellPrompt()
  if autoSellPrompt and autoSellPrompt.Parent then return autoSellPrompt end
  for _, d in ipairs(workspace:GetDescendants()) do
    if d:IsA("ProximityPrompt") then
      local txt = (d.Name .. " " .. d.ActionText .. " " .. d.ObjectText):lower()
      local pn = d.Parent and d.Parent.Name:lower() or ""
      if txt:find("sell") or txt:find("ขาย") or pn:find("sell") then
        autoSellPrompt = d
        return d
      end
    end
  end
  return nil
end

-- ================= actions =================
-- ขายทั้งหมด ณ จุดที่ยืนอยู่ (ต้องยืนใกล้ร้านเอง)
local function doSell()
  local r = getRemote("SellDurians")
  local prompt = findSellPrompt()
  local _, _, hrp = getRoot()
  local ppos = prompt and getPromptPos(prompt)
  if hrp and ppos and not isNear(hrp, ppos) and (hrp.Position - ppos).Magnitude > 20 then
    warn("[2K] ดูเหมือนยังอยู่ไกลร้านขาย (เกมอาจไม่ให้ขาย)")
  end
  local fired = false
  if r then
    fired = pcall(function() r:FireServer("All") end)
  end
  if prompt and fireproximityprompt and hrp and ppos and (hrp.Position - ppos).Magnitude <= 20 then
    pcall(fireproximityprompt, prompt, 0)
  end
  if fired then Hub.Stats.S = Hub.Stats.S + 1 end
end

local function goHome()
  if Hub.Walking then return end
  Hub.Walking = true
  local ok, err = pcall(function()
    local pos = getHomePos()
    if not pos then
      return warn("[2K] หาบ้านไม่เจอ: ยืนที่บ้านแล้วกดปุ่ม 'บันทึกจุดบ้าน'")
    end
    if not walkPath(pos, 90) then
      warn("[2K] เดินไม่ถึงบ้าน (ลองบันทึกจุดบ้านใหม่ให้อยู่บนพื้นที่เดินได้)")
    end
  end)
  Hub.Walking = false
  if not ok then warn("[2K] goHome error:", tostring(err)) end
end

local SEED_LIST = { "Chanee", "Monthong", "Kanyao", "Nokyip", "MusangKing", "IndoRed", "Kradumthong" }

-- ซื้อเฉพาะพันธุ์ที่เปิดสวิตช์ไว้ (ไม่ได้เลือกอะไร = ไม่ซื้อ)
local function doBuy()
  local r = getRemote("SeedShop")
  if not r then return end
  for _, seed in ipairs(SEED_LIST) do
    if Hub.Flags.Seeds[seed] then
      local ok = pcall(function() r:FireServer("Buy", seed) end)
      if ok then Hub.Stats.B = Hub.Stats.B + 1 end
      task.wait(0.15)
    end
  end
end

-- ================= UI =================
UI:SetTitle("2K | สวนทุเรียน")

local Main = UI:Tab("FARM")

local S2 = Main:Section("ขาย / กลับบ้าน")
S2:Button({ Name = "ขายทั้งหมด (ยืนใกล้ร้านก่อน)", Callback = function() task.spawn(doSell) end })
S2:Button({ Name = "เดินกลับบ้าน", Callback = function() task.spawn(goHome) end })
S2:Button({ Name = "บันทึกจุดบ้าน (ยืนที่บ้านแล้วกด)", Callback = function()
  local _, _, h = getRoot()
  if h then Hub.Flags.HomePos = h.Position end
end })

local S3 = Main:Section("ซื้อเมล็ด")
S3:Toggle({ Name = "ซื้อเมล็ดอัตโนมัติ", Desc = "ซื้อเฉพาะพันธุ์ที่เปิดไว้ด้านล่าง", Default = false,
  Callback = function(v) Hub.Flags.Buy = v end })
S3:Slider({ Name = "หน่วงซื้อ (วิ)", Min = 1, Max = 60, Step = 1, Default = 4,
  Callback = function(v) Hub.Flags.BuyDelay = v end })
S3:Button({ Name = "ซื้อเลย 1 ครั้ง (เฉพาะที่เลือก)", Callback = function() task.spawn(doBuy) end })

local S3b = Main:Section("เลือกพันธุ์ที่จะซื้อ")
for _, seed in ipairs(SEED_LIST) do
  S3b:Toggle({ Name = seed, Default = false,
    Callback = function(v) Hub.Flags.Seeds[seed] = v or nil end })
end

local S4 = Main:Section("สถานะ")
local statusLabel = S4:Label("สถานะ: ขาย 0 | ซื้อ 0")

UI:AddSettingsTab()
UI:Toggle(true)

-- ================= loops =================
spawnLoop(function()
  while Hub.Running do
    if Hub.Flags.Buy then pcall(doBuy) end
    task.wait(Hub.Flags.BuyDelay)
  end
end)

spawnLoop(function()
  local warned = false
  while Hub.Running do
    local text = string.format("ขาย %d | ซื้อ %d", Hub.Stats.S, Hub.Stats.B)
    local ok = pcall(function() UI:SetStatus(text) end)
    if not ok and statusLabel then
      ok = pcall(function()
        local full = "สถานะ: " .. text
        if statusLabel.Set then statusLabel:Set(full)
        elseif statusLabel.SetText then statusLabel:SetText(full)
        else error("no setter") end
      end)
    end
    if not ok and not warned then
      warned = true
      warn("[2K] อัปเดตสถานะไม่ได้ (lib อาจไม่มี SetStatus/Set/SetText)")
    end
    task.wait(1)
  end
end)

-- Anti-AFK
table.insert(Hub.Conns, lp.Idled:Connect(function()
  pcall(function()
    local vu = game:GetService("VirtualUser")
    vu:CaptureController()
    vu:ClickButton2(Vector2.zero)
  end)
end))
