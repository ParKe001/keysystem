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
assert(sig == "f98cdd78708cb5c8", "回退路径结果不一致!")
print("[OK] 无 bit32 回退路径正确")