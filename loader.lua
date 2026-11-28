-- 2K | สวนทุเรียน Loader
local URL = "https://raw.githubusercontent.com/monterjume3-commits/Durian-/main/durian_hub_fixed.lua"

local ok, src = pcall(game.HttpGet, game, URL .. "?t=" .. os.time())
if not ok or type(src) ~= "string" or #src < 50 then
  return warn("[2K] โหลดสคริปต์ไม่สำเร็จ:", tostring(src))
end

local fn, err = loadstring(src)
if not fn then
  return warn("[2K] สคริปต์มี error:", tostring(err))
end

local ran, runErr = pcall(fn)
if not ran then warn("[2K] รันไม่สำเร็จ:", tostring(runErr)) end
