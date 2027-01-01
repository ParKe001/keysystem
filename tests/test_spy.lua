-- 测试 spy 检测与文件清理逻辑
-- lua5.3 tests/test_spy.lua

local f = assert(io.open("/storage/emulated/0/keysystem/client/KeySystem.lua"))
local src = f:read("*a")
f:close()

-- 截到 HTTP 段之前（含 detectSpy / purgeRecentFiles / onSpyDetected）
local cut = src:find("%-%-%=+  HTTP")
assert(cut, "找不到 HTTP 段")
local head = src:sub(1, cut - 1)
local KS = assert(load(head .. "\nreturn KeySystem"))()

print("=== 1. CFG 默认值 ===")
print("refuseOnSpy :", KS.CFG.refuseOnSpy)
print("freezeOnSpy :", KS.CFG.freezeOnSpy)
print("spyScanEvery:", KS.CFG.spyScanEvery)
print("spyPurgeWindow:", KS.CFG.spyPurgeWindow)
assert(KS.CFG.refuseOnSpy == true, "refuseOnSpy 应为 true")
assert(KS.CFG.freezeOnSpy == true, "freezeOnSpy 应为 true")

print("\n=== 2. 暴露的函数 ===")
for _, name in ipairs({"detectSpy", "purgeRecentFiles", "onSpyDetected",
                       "startSpyWatch", "stopSpyWatch"}) do
  print(("  %-20s %s"):format(name, type(KS[name])))
  assert(type(KS[name]) == "function", name .. " 缺失")
end

print("\n=== 3. detectSpy 在纯净环境 ===")
local spied, hits = KS.detectSpy()
print("  spied:", spied, " hits:", #hits)
for i = 1, #hits do print("   -", hits[i]) end

print("\n=== 4. Lua 包装函数不再误报（v3.3 关键修复）===")
-- 执行器的 request / HttpGet 本来就是 Lua 包装函数，不能因此判为抓包
local fakeGame = { HttpGet = function() end }
_G.game = fakeGame
local spied2, hits2 = KS.detectSpy()
print("  spied:", spied2, " hits:", #hits2)
for i = 1, #hits2 do print("   -", hits2[i]) end
assert(spied2 == false, "Lua 包装函数不该误报")

print("\n=== 5. 模拟 hook：全局 HttpSpy 变量 ===")
_G.game = nil
_G.HttpSpy = { enabled = true }
local spied3, hits3 = KS.detectSpy()
print("  spied:", spied3, " hits:", #hits3)
for i = 1, #hits3 do print("   -", hits3[i]) end
assert(spied3 == true, "应检测到 HttpSpy 全局")

print("\n=== 6. 文件清理逻辑 ===")
-- 模拟 listfiles / delfile
local fakeFiles = {
  "keysystem_cache.json",           -- 自己的，不能删
  "keysystem_hwid.txt",             -- 自己的，不能删
  "keysystem_dev_abc12345.json",    -- 自己的，不能删
  "123974602339071-01_01_27-log.txt", -- HttpSpy 日志，要删
  "httpspy_config.txt",             -- 要删
  "random_new_file.txt",            -- 启动后新出现，要删
}
local deleted = {}
_G.listfiles = function() return fakeFiles end
_G.isfolder = function() return false end
_G.delfile = function(p) deleted[#deleted + 1] = p end

-- 先拍快照（模拟启动时已有 keysystem_* 和旧的随机文件）
KS.purgeRecentFiles()  -- 第一次调用，_startSnapshot 为 nil，只按文件名特征删

print("  第一次清理后删除:", #deleted)
for i = 1, #deleted do print("   -", deleted[i]) end

local mustKeep = {"keysystem_cache.json", "keysystem_hwid.txt", "keysystem_dev_abc12345.json"}
for _, k in ipairs(mustKeep) do
  for _, d in ipairs(deleted) do
    assert(d ~= k, "误删了自己的文件: " .. k)
  end
end
print("  [OK] 自己的文件没被误删")

local mustDelete = {"123974602339071-01_01_27-log.txt", "httpspy_config.txt"}
for _, k in ipairs(mustDelete) do
  local found = false
  for _, d in ipairs(deleted) do if d == k then found = true end end
  assert(found, "该删的没删: " .. k)
end
print("  [OK] 抓包日志被删了")

print("\n=== 7. 文件名特征识别 ===")
local names = {
  {"123974602339071-01_01_27-log.txt", true},
  {"httpspy.txt", true},
  {"http_spy.log", true},
  {"httplog.txt", true},
  {"my_log_file.txt", true},
  {"keysystem_cache.json", false},
  {"config.json", false},
  {"screenshot.png", false},
}
-- 通过 purge 的副作用间接验证
for _, c in ipairs(names) do
  deleted = {}
  fakeFiles = {c[1]}
  local n = KS.purgeRecentFiles()
  local got = n > 0
  print(("  %-34s -> %s"):format(c[1], got and "删" or "留"))
  assert(got == c[2], "判定错误: " .. c[1])
end

print("\n[全部通过]")