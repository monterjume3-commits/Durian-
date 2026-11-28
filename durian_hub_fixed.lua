-- 2K | สวนทุเรียน Auto Hub (เหลือเฉพาะ ซื้อเมล็ด + ขาย)
if getgenv().TwoK then pcall(getgenv().TwoK.Stop) end

local Hub = {
  Running = true,
  Flags = {
    Sell = true, SellMode = "All", SellDelay = 30, SellMove = "เดิน", SellPos = nil,
    Buy = false, Seeds = {}, BuyDelay = 4,
  },
  Threads = {},
  Conns = {},
  Stats = { S = 0, B = 0 },
  Selling = false,
}
getgenv().TwoK = Hub

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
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

local NEAR = 10 -- ระยะ (studs) ที่ถือว่าอยู่ใกล้ร้านพอ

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

-- ลองวาร์ป แล้วเช็กว่าไปอยู่ใกล้จริงไหม (เซิร์ฟเวอร์อาจดึงกลับ)
local function tryTeleport(pos)
  local _, _, hrp = getRoot()
  if not hrp then return false end
  pcall(function() hrp.CFrame = CFrame.new(pos + Vector3.new(0, 3, 0)) end)
  task.wait(0.4)
  local _, _, h2 = getRoot()
  return h2 ~= nil and isNear(h2, pos)
end

-- เดินด้วย Humanoid:MoveTo (สั่งซ้ำเรื่อยๆ เพราะ MoveTo หมดอายุเอง)
local function walkTo(pos, timeout)
  local t0 = os.clock()
  while Hub.Running and os.clock() - t0 < timeout do
    local _, hum, hrp = getRoot()
    if not hrp then return false end
    if isNear(hrp, pos) then return true end
    hum:MoveTo(pos)
    task.wait(0.25)
  end
  local _, _, hrp = getRoot()
  return hrp ~= nil and isNear(hrp, pos)
end

local function goTo(pos)
  local mode = Hub.Flags.SellMove
  if mode ~= "เดิน" then
    if tryTeleport(pos) then return true end
    if mode == "วาร์ป" then return false end
  end
  return walkTo(pos, 25)
end

-- หาจุดร้านขาย: ใช้จุดที่บันทึกไว้ก่อน ไม่มีก็ลองหา ProximityPrompt ที่เกี่ยวกับ Sell/ขาย
local autoSellPrompt = nil
local function findSellSpot()
  if Hub.Flags.SellPos then return Hub.Flags.SellPos, nil end
  if autoSellPrompt and autoSellPrompt.Parent then
    return getPromptPos(autoSellPrompt), autoSellPrompt
  end
  for _, d in ipairs(workspace:GetDescendants()) do
    if d:IsA("ProximityPrompt") then
      local txt = (d.Name .. " " .. d.ActionText .. " " .. d.ObjectText):lower()
      local pn = d.Parent and d.Parent.Name:lower() or ""
      if txt:find("sell") or txt:find("ขาย") or pn:find("sell") then
        autoSellPrompt = d
        return getPromptPos(d), d
      end
    end
  end
  return nil, nil
end

-- ================= actions =================
local function doSell()
  if Hub.Selling then return end
  Hub.Selling = true
  local ok, err = pcall(function()
    local r = getRemote("SellDurians")
    local _, _, hrp = getRoot()
    local back = hrp and hrp.Position
    local pos, prompt = findSellSpot()
    local moved, arrived = false, true

    if pos and hrp and not isNear(hrp, pos) then
      moved = true
      arrived = goTo(pos)
      if not arrived then warn("[2K] ไปไม่ถึงร้านขาย (ลองเปลี่ยนวิธีไปร้าน หรือบันทึกจุดร้านใหม่)") end
    elseif not pos then
      warn("[2K] หาร้านขายไม่เจอ: ยืนที่ร้านแล้วกดปุ่ม 'บันทึกจุดร้านขาย'")
    end

    if arrived then
      local fired = false
      if r then
        fired = pcall(function() r:FireServer(Hub.Flags.SellMode or "All") end)
      end
      if prompt and fireproximityprompt then
        pcall(fireproximityprompt, prompt, 0)
      end
      task.wait(0.4)
      if fired then Hub.Stats.S = Hub.Stats.S + 1 end
    end

    if moved and back then goTo(back) end -- กลับที่เดิม
  end)
  Hub.Selling = false
  if not ok then warn("[2K] sell error:", tostring(err)) end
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

local S2 = Main:Section("ขาย")
S2:Toggle({ Name = "ขายอัตโนมัติ", Desc = "ไปร้าน → ขาย → กลับที่เดิม", Default = true,
  Callback = function(v) Hub.Flags.Sell = v end })
S2:Dropdown({ Name = "โหมดขาย", Options = { "All", "PalmAll", "LumpAll" }, Default = "All",
  Callback = function(v) Hub.Flags.SellMode = v end })
S2:Dropdown({ Name = "วิธีไปร้าน", Options = { "เดิน", "วาร์ป", "วาร์ป+เดินสำรอง" }, Default = "เดิน",
  Callback = function(v) Hub.Flags.SellMove = v end })
S2:Slider({ Name = "หน่วงขาย (วิ)", Min = 1, Max = 120, Step = 1, Default = 30,
  Callback = function(v) Hub.Flags.SellDelay = v end })
S2:Button({ Name = "บันทึกจุดร้านขาย (ยืนที่ร้านแล้วกด)", Callback = function()
  local _, _, h = getRoot()
  if h then Hub.Flags.SellPos = h.Position end
end })
S2:Button({ Name = "ขายเลย 1 ครั้ง", Callback = function() task.spawn(doSell) end })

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
    if Hub.Flags.Sell then doSell() end
    task.wait(Hub.Flags.SellDelay)
  end
end)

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
