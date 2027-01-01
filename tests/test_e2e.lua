-- 端到端验证：拿线上真实 keys.json，用客户端库验签 + 模拟 verify 逻辑

local f = assert(io.open("/storage/emulated/0/keysystem/client/KeySystem.lua"))
local src = f:read("*a")
f:close()

local cut = src:find("%-%-%=+  HTTP")
local head = src:sub(1, cut - 1)
local KS = assert(load(head .. "\nreturn KeySystem"))()

-- 读线上文件
local p = io.popen("curl -s https://raw.githubusercontent.com/ParKe001/keysystem/main/keys.json")
local body = p:read("*a")
p:close()

-- 极简 JSON 解析（只够这个结构）
local data = {}
for k, v in body:gmatch('"([A-Z0-9%-]+)"%s*:%s*{([^}]*)}') do
	local e = {}
	e.plan    = v:match('"plan"%s*:%s*"([^"]*)"')
	e.expires = tonumber(v:match('"expires"%s*:%s*(%d+)')) or 0
	e.hwid    = v:match('"hwid"%s*:%s*"([^"]*)"') or ""
	e.banned  = v:match('"banned"%s*:%s*(%a+)') == "true"
	e.max_devices = tonumber(v:match('"max_devices"%s*:%s*(%d+)')) or 1
	data[k] = e
end

local sig = body:match('"sig"%s*:%s*"([0-9a-f]+)"')
print("线上 sig   = " .. tostring(sig))

local manifest = KS.buildManifest(data)
local expect = KS.signManifest(manifest)
print("重算 sig   = " .. expect)

assert(sig == expect, "线上签名不匹配！")

print("\n卡密条目数: " .. tostring(#manifest:gsub("[^\n]+", "")) + 1)
for k, v in pairs(data) do
	print(string.format("  %s  plan=%s  expires=%d  banned=%s",
		k, v.plan, v.expires, tostring(v.banned)))
end

print("\n[OK] 端到端签名验证通过 — 客户端能正确校验线上 keys.json")