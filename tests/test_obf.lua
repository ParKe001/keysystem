-- 测试：混淆壳子能否正确解出并运行
-- 用 lua5.3 运行

local f = assert(io.open("/storage/emulated/0/keysystem/build/KeySystem.enc.lua"))
local shell = f:read("*a")
f:close()

-- 在无 game 的环境下，我们只验签名函数能不能解出来
-- 壳子最后 return _fn(_src)() 会执行整个模块，
-- 而模块里 game:GetService 只在函数体内，顶层不调用 → 安全

local chunk = assert(load(shell))
local ok, KS = pcall(chunk)

if not ok then
  print("[!] 壳子执行失败: " .. tostring(KS))
  os.exit(1)
end

print("解出的模块版本: " .. tostring(KS._VERSION))
print("verify 函数存在: " .. tostring(type(KS.verify)))
print("getHwid 函数存在: " .. tostring(type(KS.getHwid)))

-- 用解出的模块验签
local keys = { ["AAAAA-BBBBB"] = {plan="premium", expires=0, hwidHash="", banned=false, max_devices=1} }
local sig = KS.signManifest(KS.buildManifest(keys))
print("解出模块 sig = " .. sig)

-- 与源码版比对（不硬编码，避免 manifest 格式变更后失效）
local f2 = assert(io.open("/storage/emulated/0/keysystem/client/KeySystem.lua"))
local src2 = f2:read("*a")
f2:close()
local cut = src2:find("%-%-%=+  响应解密")
local head = src2:sub(1, cut - 1)
local KS2 = assert(load(head .. "\nreturn KeySystem"))()
local sig2 = KS2.signManifest(KS2.buildManifest(keys))
print("源码模块 sig = " .. sig2)
assert(sig == sig2, "混淆版与源码版签名不一致!")
print("[OK] 混淆壳子解密 + 执行 + 签名 全部正确")
print("\n[OK] 混淆壳子解密 + 执行 + 签名 全部正确")