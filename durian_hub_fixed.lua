-- 2K | สวนทุเรียน Auto Hub (แก้ไข: ตัดรดน้ำออก + แก้บั๊ก)
if getgenv().TwoK then pcall(getgenv().TwoK.Stop) end

local Hub = {
  Running = true,
  Flags = {
    Harvest = true, HarvestDelay = 0.2,
    Sell = true, SellMode = "All", SellDelay = 6, SellTP = true, SellPos = nil,
    Buy = false, Seed = "Chanee", BuyDelay = 4,
    TP = true,
  },
  Threads = {},
  Conns = {},
  Stats = { H = 0, S = 0, B = 0 },
}
getgenv().TwoK = Hub

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local lp = Players.LocalPlayer

-- ================= Stop (ประกาศก่อน เพื่อให้เรียกได้แม้สคริปต์พังกลางทาง) =================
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

-- ================= โหลด UI (กันพังถ้าโหลดไม่ติด) =================
-- หมายเหตุ: โค้ดนี้รันสคริปต์จากเว็บภายนอก ถ้าเป็นไปได้ควรดาวน์โหลดมาเก็บเองแทน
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
-- หา Remote แบบ retry ทุกครั้งที่เรียก (ไม่ค้างเป็น nil ถ้าโหลดช้า)
local function getRemote(name)
  local folder = RS:FindFirstChild("Remotes")
  return folder and folder:FindFirstChild(name) or nil
end

local function getBase()
  local map = workspace:FindFirstChild("Map")
  local bases = map and map:FindFirstChild("Bases")
  if not bases then return nil end
  local id = lp:GetAttribute("BaseId")
  local b = id and bases:FindFirstChild("Base" .. tostring(id))
  if b then return b end
  for _, c in ipairs(bases:GetChildren()) do
    if c:GetAttribute("OwnerUserId") == lp.UserId then return c end
  end
  return nil
end

local function tpTo(pos)
  local char = lp.Character
  if not (char and pos) then return end
  local hum = char:FindFirstChildOfClass("Humanoid")
  if hum and hum.Health <= 0 then return end
  if not char:FindFirstChild("HumanoidRootPart") then return end
  pcall(function() char:PivotTo(CFrame.new(pos + Vector3.new(0, 3, 0))) end)
end

-- ดึงตำแหน่งจาก Parent ของ prompt ได้ทุกชนิด (Part / Attachment / Model)
local function getPromptPos(prompt)
  local p = prompt.Parent
  if not p then return nil end
  if p:IsA("BasePart") then return p.Position end
  if p:IsA("Attachment") then return p.WorldPosition end
  if p:IsA("Model") then return p:GetPivot().Position end
  return nil
end

-- แคชรายการ Harvest prompt (ไม่สแกนทั้ง Base ทุกรอบ)
local promptCache, promptCacheAt = {}, 0
local function getHarvestPrompts()
  local now = os.clock()
  if now - promptCacheAt < 1.5 then return promptCache end
  promptCacheAt = now
  local out = {}
  local base = getBase()
  if base then
    for _, d in ipairs(base:GetDescendants()) do
      if d:IsA("ProximityPrompt") and d.Name == "Harvest" then
        table.insert(out, d)
      end
    end
  end
  promptCache = out
  return out
end

-- ================= actions =================
local lastTried = setmetatable({}, { __mode = "k" }) -- prompt -> เวลาที่ลองล่าสุด
local RETRY_COOLDOWN = 2

local function doHarvest()
  local list = getHarvestPrompts()
  if #list == 0 then return end

  -- เลือกต้นที่ Enabled และไม่ได้ลองไปเมื่อกี้ (กันค้างอยู่ที่ต้นแรก)
  local now, target = os.clock(), nil
  for _, pr in ipairs(list) do
    if pr.Parent and pr.Enabled and (now - (lastTried[pr] or 0)) > RETRY_COOLDOWN then
      target = pr
      break
    end
  end
  if not target then return end
  lastTried[target] = now

  local tPos = getPromptPos(target)
  if Hub.Flags.TP and tPos then
    tpTo(tPos)
    task.wait(0.08)
  end

  local fired = false
  local r = getRemote("HarvestFruit")
  if r then
    fired = pcall(function() r:FireServer(target) end)
  elseif fireproximityprompt then
    fired = pcall(fireproximityprompt, target, 0)
  end
  if fired then Hub.Stats.H = Hub.Stats.H + 1 end
end

-- ล็อกกันงานชนกัน (เก็บเกี่ยว/ขาย ไม่วาร์ปแย่งกัน)
local function withLock(fn)
  if Hub.Busy then return end
  Hub.Busy = true
  local ok, err = pcall(fn)
  Hub.Busy = false
  if not ok then warn("[2K] error:", tostring(err)) end
end

local function waitFree()
  while Hub.Busy and Hub.Running do task.wait(0.05) end
end

-- หาจุดร้านขาย: ใช้จุดที่บันทึกไว้ก่อน ไม่มีก็ลองหา ProximityPrompt ที่ชื่อ/ข้อความเกี่ยวกับ Sell/ขาย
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

local function doSell()
  local r = getRemote("SellDurians")
  local char = lp.Character
  local hrp = char and char:FindFirstChild("HumanoidRootPart")
  local back = hrp and hrp.CFrame
  local pos, prompt = findSellSpot()
  local moved = false

  if Hub.Flags.SellTP then
    if pos then
      tpTo(pos)
      moved = true
      task.wait(0.35) -- รอให้เซิร์ฟเวอร์เห็นว่าอยู่ใกล้ร้านแล้ว
    else
      warn("[2K] หาร้านขายไม่เจอ: ยืนที่ร้านแล้วกดปุ่ม 'บันทึกจุดร้านขาย'")
    end
  end

  local fired = false
  if r then
    fired = pcall(function() r:FireServer(Hub.Flags.SellMode or "All") end)
  end
  if prompt and fireproximityprompt then
    pcall(fireproximityprompt, prompt, 0)
  end
  task.wait(0.3)

  if moved and back and char and char.Parent then
    pcall(function() char:PivotTo(back) end)
  end
  if fired then Hub.Stats.S = Hub.Stats.S + 1 end
end

local function doBuy()
  local r = getRemote("SeedShop")
  if not r then return end
  local ok = pcall(function() r:FireServer("Buy", Hub.Flags.Seed or "Chanee") end)
  if ok then Hub.Stats.B = Hub.Stats.B + 1 end
end

-- ================= UI =================
UI:SetTitle("2K | สวนทุเรียน")

local Main = UI:Tab("FARM")

local S1 = Main:Section("เก็บเกี่ยว")
S1:Toggle({ Name = "เก็บเกี่ยวอัตโนมัติ", Desc = "กด Harvest ทุกต้นที่สุก", Default = true,
  Callback = function(v) Hub.Flags.Harvest = v end })
S1:Slider({ Name = "หน่วงเก็บเกี่ยว", Min = 0.05, Max = 1, Step = 0.05, Default = 0.2,
  Callback = function(v) Hub.Flags.HarvestDelay = v end })

local S2 = Main:Section("ขาย")
S2:Toggle({ Name = "ขายอัตโนมัติ", Desc = "SellDurians", Default = true,
  Callback = function(v) Hub.Flags.Sell = v end })
S2:Dropdown({ Name = "โหมดขาย", Options = { "All", "PalmAll", "LumpAll" }, Default = "All",
  Callback = function(v) Hub.Flags.SellMode = v end })
S2:Slider({ Name = "หน่วงขาย (วิ)", Min = 1, Max = 60, Step = 1, Default = 6,
  Callback = function(v) Hub.Flags.SellDelay = v end })
S2:Toggle({ Name = "วาร์ปไปร้านตอนขาย", Desc = "เกมต้องอยู่ใกล้ร้านถึงจะขายได้ (ขายเสร็จวาร์ปกลับ)", Default = true,
  Callback = function(v) Hub.Flags.SellTP = v end })
S2:Button({ Name = "บันทึกจุดร้านขาย (ยืนที่ร้านแล้วกด)", Callback = function()
  local c = lp.Character
  local h = c and c:FindFirstChild("HumanoidRootPart")
  if h then Hub.Flags.SellPos = h.Position end
end })
S2:Button({ Name = "ขายเลย 1 ครั้ง", Callback = function()
  task.spawn(function() waitFree(); withLock(doSell) end)
end })

local S3 = Main:Section("ซื้อเมล็ด (เลือกพันธุ์)")
S3:Toggle({ Name = "ซื้อเมล็ดอัตโนมัติ", Default = false,
  Callback = function(v) Hub.Flags.Buy = v end })
S3:Dropdown({ Name = "พันธุ์ทุเรียน",
  Options = { "Chanee", "Monthong", "Kanyao", "Nokyip", "MusangKing", "IndoRed", "Kradumthong" },
  Default = "Chanee", Callback = function(v) Hub.Flags.Seed = v end })
S3:Slider({ Name = "หน่วงซื้อ (วิ)", Min = 1, Max = 60, Step = 1, Default = 4,
  Callback = function(v) Hub.Flags.BuyDelay = v end })
S3:Button({ Name = "ซื้อเลย 1 ครั้ง", Callback = function() task.spawn(doBuy) end })

local S4 = Main:Section("ตั้งค่า")
S4:Toggle({ Name = "วาร์ปไปจุดทำงาน (แนะนำ เปิด)", Desc = "กัน server ปฏิเสธการยิงระยะไกล", Default = true,
  Callback = function(v) Hub.Flags.TP = v end })
local statusLabel = S4:Label("สถานะ: เก็บ 0 | ขาย 0 | ซื้อ 0")

UI:AddSettingsTab()
UI:Toggle(true)

-- ================= loops =================
spawnLoop(function()
  while Hub.Running do
    if Hub.Flags.Harvest then withLock(doHarvest) end
    task.wait(Hub.Flags.HarvestDelay)
  end
end)

spawnLoop(function()
  while Hub.Running do
    if Hub.Flags.Sell then waitFree(); withLock(doSell) end
    task.wait(Hub.Flags.SellDelay)
  end
end)

spawnLoop(function()
  while Hub.Running do
    if Hub.Flags.Buy then pcall(doBuy) end
    task.wait(Hub.Flags.BuyDelay)
  end
end)

-- อัปเดตสถานะ: ลอง SetStatus ก่อน ถ้า lib ไม่มีก็ลองอัปเดต Label ที่เก็บไว้
spawnLoop(function()
  local warned = false
  while Hub.Running do
    local text = string.format("เก็บ %d | ขาย %d | ซื้อ %d", Hub.Stats.H, Hub.Stats.S, Hub.Stats.B)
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

-- Anti-AFK (เก็บ connection ไว้ให้ Stop ปิดได้ ไม่ซ้อนเมื่อรันซ้ำ)
table.insert(Hub.Conns, lp.Idled:Connect(function()
  pcall(function()
    local vu = game:GetService("VirtualUser")
    vu:CaptureController()
    vu:ClickButton2(Vector2.zero)
  end)
end))
