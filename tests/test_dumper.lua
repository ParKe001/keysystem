-- 专门验证：dumper.lua (HTTPSPY_DUMPER / CcatSPY) 的特征能否被检出
-- lua5.3 tests/test_dumper.lua

local f = assert(io.open("/storage/emulated/0/keysystem/client/KeySystem.lua"))
local src = f:read("*a")
f:close()

local cut = src:find("%-%-%=+  HTTP")
local head = src:sub(1, cut - 1)
local KS = assert(load(head .. "\nreturn KeySystem"))()

local pass, fail = 0, 0
local function check(name, cond)
  if cond then pass = pass + 1; print("OK   " .. name)
  else fail = fail + 1; print("FAIL " .. name) end
end

print("=== 基线：干净环境 ===")
local s0, h0 = KS.detectSpy()
print("  spied:", s0, "hits:", #h0)
check("干净环境不误报", s0 == false)

print("\n=== 场景 A：dumper 挂了 HTTPSPY_DUMPER 全局表 ===")
_G.HTTPSPY_DUMPER = { destroy = function() end, records = {} }
local sA, hA = KS.detectSpy()
print("  spied:", sA)
for i = 1, #hA do print("   -", hA[i]) end
check("检出 HTTPSPY_DUMPER", sA == true)
_G.HTTPSPY_DUMPER = nil

print("\n=== 场景 B：CcatSPY 目录（v3.3 起不再据此判定）===")
_G.isfolder = function(p) return p == "CcatSPY" end
local sB, hB = KS.detectSpy()
print("  spied:", sB)
for i = 1, #hB do print("   -", hB[i]) end
-- 空目录可能是上次残留，不据此卡死
check("空 CcatSPY 目录不误报", sB == false)
_G.isfolder = nil

print("\n=== 场景 C：loadstring 被换（v3.3 起不再据此判定）===")
local fakeLoad = function(s) return load(s) end
_G.loadstring = fakeLoad
local sC, hC = KS.detectSpy()
print("  spied:", sC)
for i = 1, #hC do print("   -", hC[i]) end
-- 执行器自己就包装了 loadstring，不能据此判抓包
check("loadstring 被换不误报", sC == false)
_G.loadstring = nil

print("\n=== 场景 D：request 是 Lua 函数（v3.3 起不再据此判定）===")
_G.request = function() end
local sD, hD = KS.detectSpy()
print("  spied:", sD)
for i = 1, #hD do print("   -", hD[i]) end
-- 执行器的 request 本来就是 Lua 包装
check("Lua 包装的 request 不误报", sD == false)
_G.request = nil

print("\n=== 场景 E：isfunctionhooked 报告被 hook ===")
_G.request = print  -- 原生 C 函数
_G.isfunctionhooked = function() return true end
local sE, hE = KS.detectSpy()
print("  spied:", sE)
for i = 1, #hE do print("   -", hE[i]) end
check("检出 isfunctionhooked", sE == true)
_G.isfunctionhooked = nil
_G.request = nil

print("\n=== 场景 F：CcatSPY 目录里的日志文件被清理 ===")
local deleted = {}
-- 真实模拟：listfiles 按目录返回直接子项，isfolder 只对目录返回 true
local tree = {
  [""] = { "CcatSPY", "keysystem_cache.json" },
  ["CcatSPY"] = { "CcatSPY/settings.json", "CcatSPY/1234_place_job" },
  ["CcatSPY/1234_place_job"] = { "CcatSPY/1234_place_job/log.json" },
}
_G.listfiles = function(dir) return tree[dir or ""] or {} end
_G.isfolder = function(p)
  return tree[p] ~= nil
end
_G.delfile = function(p) deleted[#deleted + 1] = p end

local n = KS.purgeRecentFiles()
print("  删除数量:", n)
for i = 1, #deleted do print("   -", deleted[i]) end
local killedOwn = false
for i = 1, #deleted do
  if deleted[i] == "keysystem_cache.json" then killedOwn = true end
end
check("CcatSPY 文件被删", n >= 2)
check("自己的 cache 没被删", not killedOwn)

print("\n=== 场景 G：复检确认机制（瞬时误报被放过） ===")
-- 构造一个只在第一次调用时命中的假环境
_G.listfiles = nil
_G.isfolder = nil
_G.delfile = nil
_G.HTTPSPY_DUMPER = { x = 1 }
local origDetect = KS.detectSpy
local calls = 0
-- 直接测 onSpyDetected 的行为：把 freezeOnSpy 关掉，只看返回值
KS.CFG.freezeOnSpy = false
local r = KS.onSpyDetected({"global:HTTPSPY_DUMPER"})
check("freezeOnSpy=false 时不触发", r == false)
KS.CFG.freezeOnSpy = true
_G.HTTPSPY_DUMPER = nil

print(string.format("\n通过 %d / %d", pass, pass + fail))
if fail > 0 then os.exit(1) end