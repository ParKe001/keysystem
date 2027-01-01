-- 测试：用 KeySystem 自己的 buildManifest/signManifest 验证与 Python 一致
-- 用 lua5.3 运行（有 bit32）

local f = assert(io.open("/storage/emulated/0/keysystem/client/KeySystem.lua"))
local src = f:read("*a")
f:close()

-- 剥掉依赖 game / 执行器 API 的部分：只加载到签名段为止
local cut = src:find("%-%-%=+  HTTP")
assert(cut, "找不到 HTTP 段")

local head = src:sub(1, cut - 1)
head = head:gsub("return KeySystem%s*$", "")

local chunk = assert(load(head .. "\nreturn KeySystem"))
local KS = chunk()

local keys = {
	["AAAAA-BBBBB"] = { plan = "premium", expires = 0, hwid = "", banned = false, max_devices = 1 },
}

local manifest = KS.buildManifest(keys)
print("manifest = " .. string.format("%q", manifest))
print("lua  sig = " .. KS.signManifest(manifest))
print("py   sig = f98cdd78708cb5c8")

assert(KS.signManifest(manifest) == "f98cdd78708cb5c8", "签名不一致!")
print("\n[OK] 客户端 / 管理端签名算法一致")