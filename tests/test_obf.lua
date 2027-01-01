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
local keys = { ["AAAAA-BBBBB"] = {plan="premium", expires=0, hwid="", banned=false, max_devices=1} }
local sig = KS.signManifest(KS.buildManifest(keys))
print("解出模块 sig = " .. sig)
assert(sig == "f98cdd78708cb5c8", "解出的模块签名不对!")
print("\n[OK] 混淆壳子解密 + 执行 + 签名 全部正确")