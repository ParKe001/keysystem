-- 测试：模拟无 bit32 环境，验证纯算术 bxor 回退是否得到相同结果

local f = assert(io.open("/storage/emulated/0/keysystem/client/KeySystem.lua"))
local src = f:read("*a")
f:close()

local cut = src:find("%-%-%=+  HTTP")
local head = src:sub(1, cut - 1)

-- 抹掉 bit32，强制走回退分支
local chunk = assert(load("bit32 = nil\n" .. head .. "\nreturn KeySystem"))
local KS = chunk()

local keys = {
	["AAAAA-BBBBB"] = { plan = "premium", expires = 0, hwid = "", banned = false, max_devices = 1 },
}
local sig = KS.signManifest(KS.buildManifest(keys))
print("no-bit32 sig = " .. sig)
-- 期望值与「有 bit32」路径对比，而不是硬编码（manifest 格式会变）
local f2 = assert(io.open("/storage/emulated/0/keysystem/client/KeySystem.lua"))
local src2 = f2:read("*a")
f2:close()
local cut2 = src2:find("%-%-%=+  HTTP")
local KS_ok = assert(load(src2:sub(1, cut2 - 1) .. "\nreturn KeySystem"))()
local sig_ok = KS_ok.signManifest(KS_ok.buildManifest(keys))
print("bit32    sig = " .. sig_ok)
assert(sig == sig_ok, "回退路径结果不一致!")
print("[OK] 无 bit32 回退路径正确")