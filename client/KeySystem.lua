--=====================================================================
--  KeySystem  Client  v3.0.0  ·  Anti-HTTP-Spy
--  无服务器卡密系统 · Serverless License System
--
--  威胁模型: httpspy / 抓包工具记录 game:HttpGet / request 的 URL 与响应
--
--  三层防护:
--    1. 卡密只存哈希 —— 库里没有明文卡密，用户输入的 key 永不上网
--    2. 响应整体加密 —— keys 对象 XOR 后转 hex，抓到的只有乱码
--    3. Hook 检测   —— game.HttpGet / request 被 Lua 包装时能识别出来
--
--  存储后端 : GitHub 仓库 raw 文件 (keys.json)
--  离线宽限 : 断网可继续使用 N 小时（本地缓存 + 时间回拨检测）
--  硬件绑定 : HWID 哈希绑定 / 多设备上限 / 封禁 / 到期时间
--=====================================================================

local KeySystem = {}
KeySystem._VERSION = "3.0.0"

--===========================  配置区  ===============================
local CFG = {
	owner          = "ParKe001",
	repo           = "keysystem",
	branch         = "main",
	path           = "keys.json",

	-- 签名盐（与 admin/keyadmin.py 一致）
	sigSalt        = "kS7xQ2mV9pLzR4tB",

	-- 卡密哈希盐（与 admin/keyadmin.py 一致）—— 库里存 sha256(KEY .. keySalt)
	keySalt        = "vN8mK3pQxZ2wLrT6",

	-- HWID 哈希盐 —— 库里存 sha256(HWID .. hwidSalt)
	hwidSalt       = "hR4tY9uI0oP7aS3d",

	-- 响应加密盐 —— keys 对象 XOR 用
	encSalt        = "eW5xQ1zC6vB8nM4k",

	cacheFile      = "keysystem_cache.json",
	offlineGrace   = 12 * 3600,
	heartbeatEvery = 300,
	strictHwid     = true,
	refuseOnSpy    = true,    -- 检测到抓包 hook 就拒绝运行
	freezeOnSpy    = true,    -- 检测到就卡死 + 删最近文件
	spyScanEvery   = 3,       -- 后台每 N 秒扫一次
	spyPurgeWindow = 600,     -- 删除 N 秒内创建的文件
	httpTimeout    = 10,

	-- v3.7：设备上报主题（ntfy.sh 公共主题，面板也读这个）
	-- 留空则不上报。改名后面板要同步改。
	reportTopic    = "ks_dev_2027_parke001_v2",
}
KeySystem.CFG = CFG

--===========================  位运算  ================================

local band, bor, bxor, bnot, rshift, rrotate

if bit32 then
	band    = bit32.band
	bor     = bit32.bor
	bxor    = bit32.bxor
	bnot    = bit32.bnot
	rshift  = bit32.rshift
	rrotate = bit32.rrotate
else
	-- 纯算术回退（部分执行器没有 bit32）
	band = function(a, b)
		local r, bit = 0, 1
		a = a % 4294967296
		b = b % 4294967296
		for _ = 1, 32 do
			local x, y = a % 2, b % 2
			if x == 1 and y == 1 then r = r + bit end
			a = (a - x) / 2
			b = (b - y) / 2
			bit = bit * 2
		end
		return r
	end

	bxor = function(a, b, c)
		local function op(x, y)
			local r, bit = 0, 1
			x = x % 4294967296
			y = y % 4294967296
			for _ = 1, 32 do
				local xx, yy = x % 2, y % 2
				if xx ~= yy then r = r + bit end
				x = (x - xx) / 2
				y = (y - yy) / 2
				bit = bit * 2
			end
			return r
		end
		local r = op(a, b)
		if c ~= nil then return op(r, c) end
		return r
	end

	bor = function(a, b)
		local r, bit = 0, 1
		a = a % 4294967296
		b = b % 4294967296
		for _ = 1, 32 do
			local x, y = a % 2, b % 2
			if x == 1 or y == 1 then r = r + bit end
			a = (a - x) / 2
			b = (b - y) / 2
			bit = bit * 2
		end
		return r
	end

	bnot = function(a)
		return 4294967295 - (a % 4294967296)
	end

	rshift = function(a, n)
		return math.floor((a % 4294967296) / 2 ^ n)
	end

	rrotate = function(a, n)
		a = a % 4294967296
		local low = a % 2 ^ n
		local high = (a - low) / 2 ^ n
		return low * 2 ^ (32 - n) + high
	end
end

--===========================  SHA-256  ===============================

local K256 = {
	0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
	0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
	0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
	0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
	0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
	0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
	0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
	0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}

local function sha256(msg)
	local h = {
		0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
		0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
	}

	local len = #msg
	local bits = len * 8
	local padlen = (56 - (len + 1) % 64) % 64
	local data = msg .. "\128" .. string.rep("\0", padlen)

	local hi = math.floor(bits / 4294967296)
	local lo = bits % 4294967296
	data = data .. string.char(
		math.floor(hi / 16777216) % 256, math.floor(hi / 65536) % 256,
		math.floor(hi / 256) % 256, hi % 256,
		math.floor(lo / 16777216) % 256, math.floor(lo / 65536) % 256,
		math.floor(lo / 256) % 256, lo % 256)

	local w = {}
	for off = 1, #data, 64 do
		for i = 0, 15 do
			local b1, b2, b3, b4 = string.byte(data, off + i * 4, off + i * 4 + 3)
			w[i] = b1 * 16777216 + b2 * 65536 + b3 * 256 + b4
		end

		for i = 16, 63 do
			local s0 = bxor(rrotate(w[i - 15], 7), rrotate(w[i - 15], 18), rshift(w[i - 15], 3))
			local s1 = bxor(rrotate(w[i - 2], 17), rrotate(w[i - 2], 19), rshift(w[i - 2], 10))
			w[i] = (w[i - 16] + s0 + w[i - 7] + s1) % 4294967296
		end

		local a, b, c, d, e, f, g, hh = h[1], h[2], h[3], h[4], h[5], h[6], h[7], h[8]

		for i = 0, 63 do
			local S1 = bxor(rrotate(e, 6), rrotate(e, 11), rrotate(e, 25))
			local ch = bxor(band(e, f), band(bnot(e), g))
			local t1 = (hh + S1 + ch + K256[i + 1] + w[i]) % 4294967296
			local S0 = bxor(rrotate(a, 2), rrotate(a, 13), rrotate(a, 22))
			local maj = bxor(band(a, b), band(a, c), band(b, c))
			local t2 = (S0 + maj) % 4294967296

			hh = g
			g = f
			f = e
			e = (d + t1) % 4294967296
			d = c
			c = b
			b = a
			a = (t1 + t2) % 4294967296
		end

		h[1] = (h[1] + a) % 4294967296
		h[2] = (h[2] + b) % 4294967296
		h[3] = (h[3] + c) % 4294967296
		h[4] = (h[4] + d) % 4294967296
		h[5] = (h[5] + e) % 4294967296
		h[6] = (h[6] + f) % 4294967296
		h[7] = (h[7] + g) % 4294967296
		h[8] = (h[8] + hh) % 4294967296
	end

	return string.format("%08x%08x%08x%08x%08x%08x%08x%08x",
		h[1], h[2], h[3], h[4], h[5], h[6], h[7], h[8])
end

KeySystem.sha256 = sha256

--===========================  哈希函数  ==============================

local function normalizeKey(k)
	return (tostring(k):gsub("%s", ""):upper())
end

local function keyHash(key)
	return sha256(normalizeKey(key) .. CFG.keySalt)
end

local function hwidHash(hwid)
	return sha256(tostring(hwid):lower() .. CFG.hwidSalt)
end

KeySystem.keyHash = keyHash
KeySystem.hwidHash = hwidHash

--===========================  签名  ==================================

local function mul32(a, b)
	local a1 = a % 65536
	local a2 = (a - a1) / 65536
	local b1 = b % 65536
	local b2 = (b - b1) / 65536
	local low = a1 * b1
	local mid = ((a1 * b2) % 65536 + (a2 * b1) % 65536) % 65536
	return (low + mid * 65536) % 4294967296
end

local function fnv1a32(s)
	local h = 2166136261
	for i = 1, #s do
		h = bxor(h, string.byte(s, i))
		h = mul32(h, 16777619)
	end
	return h
end

local function buildManifest(keys)
	local names = {}
	for k in pairs(keys) do names[#names + 1] = k end
	table.sort(names)

	local lines = {}
	for i = 1, #names do
		local k = names[i]
		local v = keys[k] or {}

		-- 设备表参与签名（v3.4）：devices 是哈希数组
		local devs = v.devices
		local devStr = ""
		if type(devs) == "table" and #devs > 0 then
			local sorted = {}
			for j = 1, #devs do sorted[j] = tostring(devs[j]) end
			table.sort(sorted)
			devStr = table.concat(sorted, ",")
		end

		lines[i] = table.concat({
			tostring(k),
			tostring(v.plan or "basic"),
			string.format("%d", tonumber(v.expires) or 0),
			tostring(v.hwidHash or ""),
			v.banned and "true" or "false",
			string.format("%d", tonumber(v.max_devices) or 1),
			devStr,
		}, "|")
	end
	return table.concat(lines, "\n")
end

local function signManifest(manifest)
	return string.format("%08x%08x",
		fnv1a32(CFG.sigSalt .. manifest),
		fnv1a32(manifest .. CFG.sigSalt))
end

KeySystem.signManifest = signManifest
KeySystem.buildManifest = buildManifest

--===========================  响应解密  ==============================

local function toHex(s)
	return (s:gsub(".", function(c)
		return string.format("%02x", string.byte(c))
	end))
end

local function fromHex(h)
	return (h:gsub("%x%x", function(cc)
		return string.char(tonumber(cc, 16))
	end))
end

local function keystream(salt, n)
	local out = {}
	local kl = #salt
	for i = 1, n do
		local a = string.byte(salt, (i - 1) % kl + 1)
		local b = string.byte(salt, ((i - 1) * 7 + 3) % kl + 1)
		out[i] = (a * 31 + b * 17 + (i - 1) * 13 + math.floor((i - 1) / 8)) % 256
	end
	return out
end

local function decryptBlob(blob)
	local raw = fromHex(blob)
	local ks = keystream(CFG.encSalt, #raw)

	local out = {}
	for i = 1, #raw do
		out[i] = string.char(bxor(string.byte(raw, i), ks[i]))
	end
	return table.concat(out)
end

KeySystem.decryptBlob = decryptBlob
KeySystem.toHex = toHex
KeySystem.fromHex = fromHex

--===========================  Hook 检测  =============================

function KeySystem.detectSpy()
	local hits = {}

	--[[
	  只保留「高置信度、绝不误报」的检测。

	  已删除的误报源（都是必然命中）：
	    · getmetatable(game) ~= nil        → Roblox 的 game 本来就有元表
	    · debug.info(fn,"n") 有名字         → C 函数也有名字
	    · 函数非原生（isNative）            → 执行器的 request / HttpGet 本来就是 Lua 包装
	    · isfolder("CcatSPY")               → 上次跑 dumper 留下的空目录
	    · loadstring hooked                 → 执行器自己就包装了 loadstring
	]]

	-- 1. getrenv 对比：全局引用被替换过（最可靠）
	if getrenv then
		local ok, renv = pcall(getrenv)
		if ok and type(renv) == "table" then
			local rg = renv.game
			if rg and rg.HttpGet and game and game.HttpGet and game.HttpGet ~= rg.HttpGet then
				hits[#hits + 1] = "game.HttpGet replaced (vs getrenv)"
			end
			if renv.request and request and renv.request ~= request then
				hits[#hits + 1] = "request replaced (vs getrenv)"
			end
		end
	end

	-- 2. isfunctionhooked（执行器自带，只在真被 hookfunction 过才 true）
	if isfunctionhooked then
		if request then
			local ok, h = pcall(isfunctionhooked, request)
			if ok and h == true then hits[#hits + 1] = "request hooked" end
		end
		if http_request then
			local ok, h = pcall(isfunctionhooked, http_request)
			if ok and h == true then hits[#hits + 1] = "http_request hooked" end
		end
	end

	-- 3. 已知抓包工具的全局变量（精确名，不靠模糊匹配）
	local spyNames = {
		"HTTPSPY_DUMPER", "HttpSpy", "HttpSpyLib", "http_spy", "_HttpSpy",
		"HttpLogger", "HttpLog", "Sniffer", "_httpspy",
		"LogHttp", "httpSpyEnabled", "HTTP_SPY", "HTTPSPY",
	}
	local env = _G
	if getgenv then
		local ok, g = pcall(getgenv)
		if ok and type(g) == "table" then env = g end
	end
	for i = 1, #spyNames do
		local v = rawget(env, spyNames[i])
		if v == nil then v = rawget(_G, spyNames[i]) end
		if v ~= nil then
			hits[#hits + 1] = "global:" .. spyNames[i]
		end
	end

	-- 4. 环境里出现了抓包工具特征的全局函数名
	for k, v in pairs(env) do
		if type(k) == "string" and type(v) == "function" then
			local lk = k:lower()
			if lk:find("httpspy") or lk:find("http_spy")
				or lk:find("httplogger") or lk:find("httpsniff")
				or lk:find("ccatspy") then
				hits[#hits + 1] = "env:" .. k
			end
		end
	end

	-- 5. 抓包工具挂的全局表
	for k, v in pairs(env) do
		if type(k) == "string" and type(v) == "table" then
			local lk = k:lower()
			if lk:find("httpspy") or lk:find("ccatspy") then
				hits[#hits + 1] = "table:" .. k
			end
		end
	end

	return #hits > 0, hits
end

--===========================  Spy 反制  ==============================

--[[
  检测到抓包工具后：
    1. 删除最近创建的日志文件（HttpSpy 的 log）
    2. 卡死当前线程
]]

-- 我们自己的文件，绝不能删
local OWN_FILES = {
	"keysystem_cache.json",
	"keysystem_hwid.txt",
	"keysystem_time.txt",
}

local function isOwnFile(name)
	local base = tostring(name):match("([^/\\]+)$") or tostring(name)
	for i = 1, #OWN_FILES do
		if base == OWN_FILES[i] then return true end
	end
	if base:find("^keysystem_dev_") then return true end
	if base:find("^keysystem_bind_") then return true end
	return false
end

-- 抓包工具写的日志文件名特征
local function looksLikeSpyLog(name)
	local n = tostring(name):lower()
	if n:find("log") and (n:find("%.txt$") or n:find("%.log$")) then return true end
	if n:find("httpspy") then return true end
	if n:find("http_spy") then return true end
	if n:find("httplog") then return true end
	if n:find("http_log") then return true end
	if n:find("ccatspy") then return true end
	if n:find("dumper") then return true end
	if n:find("capture") then return true end
	return false
end

-- 抓包工具写下的目录名
local SPY_DIRS = { "ccatspy", "dumper", "httpspy", "http_spy", "httplog" }

local function isSpyPath(path)
	local p = tostring(path):lower()
	for i = 1, #SPY_DIRS do
		if p:find(SPY_DIRS[i], 1, true) then return true end
	end
	return false
end

local function workspaceRoot()
	if getworkspace and pcall(getworkspace) then
		local ok, ws = pcall(getworkspace)
		if ok and type(ws) == "string" then return ws end
	end
	return ""
end

-- 递归列出所有文件（listfiles 支持子目录）
local function listAll(dir, out, depth)
	out = out or {}
	depth = depth or 0
	if depth > 6 then return out end
	if not listfiles then return out end

	local ok, items = pcall(listfiles, dir or "")
	if not ok or type(items) ~= "table" then return out end

	for i = 1, #items do
		local p = items[i]
		if type(p) == "string" then
			local isDir = false
			if isfolder then
				local okd, d = pcall(isfolder, p)
				isDir = okd and d == true
			end
			if isDir then
				listAll(p, out, depth + 1)
			else
				out[#out + 1] = p
			end
		end
	end
	return out
end

local _startSnapshot = nil

local function snapshotFiles()
	if not listfiles then return end
	_startSnapshot = {}
	local all = listAll("", {}, 0)
	for i = 1, #all do
		_startSnapshot[all[i]] = true
	end
end

--[[
  删除抓包日志：
    - 匹配日志文件名特征的
    - 启动后新出现的（快照差集）
  返回删除数量
]]
function KeySystem.purgeRecentFiles()
	if not delfile then return 0 end

	local removed = 0
	local all = listAll("", {}, 0)

	for i = 1, #all do
		local path = all[i]
		local base = tostring(path):match("([^/\\]+)$") or tostring(path)

		if not isOwnFile(base) then
			local isNew = _startSnapshot and not _startSnapshot[path]
			local isLog = looksLikeSpyLog(base) or isSpyPath(path)

			if isNew or isLog then
				local ok = pcall(delfile, path)
				if ok then removed = removed + 1 end
			end
		end
	end

	return removed
end

-- 卡死当前线程（不可恢复）
local function freezeForever()
	while true do end
end

--[[
  抓包工具被检测到时的统一处理
  返回 true 表示已触发反制（调用方应立即 return）

  confirm：复检确认次数。避免瞬时误报把人卡死。
]]

local _spyConfirmed = false

function KeySystem.onSpyDetected(hits, confirm)
	if not CFG.freezeOnSpy then return false end
	if _spyConfirmed then
		-- 已经确认过，直接卡死
		freezeForever()
		return true
	end

	-- 复检确认：再扫一次，仍然命中才算数
	local rounds = confirm or 2
	for _ = 1, rounds do
		local still, _ = KeySystem.detectSpy()
		if not still then
			return false   -- 瞬时误报，放过
		end
	end

	_spyConfirmed = true

	-- 先删日志，再卡死
	pcall(KeySystem.purgeRecentFiles)

	-- 尝试结束会话
	pcall(function()
		if game and game.Shutdown then game:Shutdown() end
	end)
	pcall(function()
		local pl = game:GetService("Players")
		if pl and pl.LocalPlayer then pl.LocalPlayer:Kick("spy") end
	end)

	-- 无限循环卡死
	freezeForever()
	return true
end

--===========================  后台扫描  ==============================

local _spyScanRunning = false

function KeySystem.startSpyWatch()
	if _spyScanRunning then return end
	if not (task and task.spawn) then return end
	_spyScanRunning = true

	snapshotFiles()

	task.spawn(function()
		while _spyScanRunning do
			local spied, hits = KeySystem.detectSpy()
			if spied then
				KeySystem.onSpyDetected(hits)
				return
			end
			task.wait(CFG.spyScanEvery)
		end
	end)
end

function KeySystem.stopSpyWatch()
	_spyScanRunning = false
end

--===========================  HTTP  ==================================

local function rawUrl()
	return string.format("https://raw.githubusercontent.com/%s/%s/%s/%s",
		CFG.owner, CFG.repo, CFG.branch, CFG.path)
end

local function httpGet(url)
	local body

	local ok = pcall(function()
		local fn = (syn and syn.request) or request or http_request
		if fn then
			local r = fn({
				Url = url,
				Method = "GET",
				Headers = { ["User-Agent"] = "KeySystem/3.0" },
			})
			if r and r.Body and #tostring(r.Body) > 0 then
				body = r.Body
				return
			end
		end
		if http and http.get then
			local r = http.get({
				Url = url,
				Headers = { ["User-Agent"] = "KeySystem/3.0" },
			})
			if r and r.Body then
				body = r.Body
				return
			end
		end
		body = game:HttpGet(url)
	end)

	if ok and type(body) == "string" and #body > 0 then
		return body
	end
	return nil
end

--[[
  v3.7：设备上报。

  客户端只有读权限，写不了 keys.json。
  所以把新绑定的设备哈希 POST 到一个公共主题，管理员在面板里拉取合并。

  主题名 = CFG.reportTopic，面板也用同一个。
  上报内容: {"kh":"<卡密哈希>","hh":"<设备哈希>","ts":<时间>}
]]
local function httpPost(url, payload)
	local ok = pcall(function()
		local fn = (syn and syn.request) or request or http_request
		if fn then
			fn({
				Url = url,
				Method = "POST",
				Headers = { ["Content-Type"] = "application/json", ["User-Agent"] = "KeySystem/3.7" },
				Body = payload,
			})
			return
		end
		if http and http.post then
			http.post({
				Url = url,
				Headers = { ["Content-Type"] = "application/json" },
				Body = payload,
			})
			return
		end
	end)
	return ok
end

-- 上报新设备（只报一次，同一设备不重复报）
local _reported = {}
local function reportDevice(kh, hh)
	if not CFG.reportTopic or CFG.reportTopic == "" then return end
	local tag = kh .. "|" .. hh
	if _reported[tag] then return end
	_reported[tag] = true
	local payload = string.format('{"kh":"%s","hh":"%s","ts":%d}', kh, hh, os.time())
	pcall(function()
		httpPost("https://ntfy.sh/" .. CFG.reportTopic, payload)
	end)
end

--[[
  v3.9：竞态仲裁。

  服务端 devices 要等 Action 落地（最多 5 分钟）。
  这段空窗期里，第二台设备也能看到 devices 为空。

  办法：上报后回读主题，看有没有更早的、同一卡密的、不同设备的记录。
  有 → 说明别人先占了，本机按无卡处理。
  没有 → 本机是第一台，放行。

  返回 true = 本机是首个；false = 已被别人占用。
]]
local function isFirstDevice(kh, hh, resetAt)
	if not CFG.reportTopic or CFG.reportTopic == "" then return true end
	resetAt = tonumber(resetAt) or 0

	local body = httpGet("https://ntfy.sh/" .. CFG.reportTopic .. "/json?poll=1")
	if not body then return true end   -- 拿不到就当放行，不卡死玩家

	local ok, lines = pcall(function()
		local out = {}
		for line in string.gmatch(body, "[^\n]+") do
			out[#out + 1] = line
		end
		return out
	end)
	if not ok or type(lines) ~= "table" then return true end

	local hs = game:GetService("HttpService")
	local earliest, earliestTs = nil, nil

	for i = 1, #lines do
		local ok2, obj = pcall(function() return hs:JSONDecode(lines[i]) end)
		if ok2 and type(obj) == "table" and obj.event == "message" and obj.message then
			local ok3, p = pcall(function() return hs:JSONDecode(obj.message) end)
			if ok3 and type(p) == "table" and p.kh == kh and type(p.hh) == "string" then
				-- 用 ntfy 的服务器时间排序，避免客户端时钟不准
				local ts = tonumber(obj.time) or tonumber(p.ts) or 0
				-- v3.10：忽略重置之前的旧上报
				if ts >= resetAt then
					if not earliestTs or ts < earliestTs then
						earliestTs = ts
						earliest = p.hh
					end
				end
			end
		end
	end

	if earliest and earliest ~= hh then
		return false   -- 别人先上报了
	end
	return true
end

--===========================  文件系统  ==============================

local function fsRead(name)
	if not readfile then return nil end
	local ok, d = pcall(function()
		if isfile and not isfile(name) then return nil end
		return readfile(name)
	end)
	if ok and type(d) == "string" and #d > 0 then return d end
	return nil
end

local function fsWrite(name, data)
	if not writefile then return false end
	return pcall(writefile, name, data)
end

--===========================  HWID  ==================================

local function getHwid()
	local v

	pcall(function()
		if gethwid then v = gethwid() end
		if not v and get_hwid then v = get_hwid() end
		if not v and syn and syn.get_hwid then v = syn.get_hwid() end
	end)

	if not v then
		pcall(function()
			local id = game:GetService("RbxAnalyticsService"):GetClientId()
			if id and #tostring(id) > 8 then v = id end
		end)
	end

	if not v then
		local f = "keysystem_hwid.txt"
		local stored = fsRead(f)
		if stored and #stored >= 16 then
			v = stored
		else
			local rnd = {}
			for i = 1, 32 do
				rnd[i] = string.format("%x", math.random(0, 15))
			end
			v = table.concat(rnd)
			fsWrite(f, v)
		end
	end

	v = tostring(v):gsub("[^%w]", ""):lower()
	return v:sub(1, 40)
end

KeySystem.getHwid = getHwid

--===========================  缓存  ==================================

local function now()
	return os.time()
end

local function readCache()
	local raw = fsRead(CFG.cacheFile)
	if not raw then return nil end
	local ok, data = pcall(function()
		return game:GetService("HttpService"):JSONDecode(raw)
	end)
	if ok and type(data) == "table" then return data end
	return nil
end

local function writeCache(tbl)
	local ok, enc = pcall(function()
		return game:GetService("HttpService"):JSONEncode(tbl)
	end)
	if ok then fsWrite(CFG.cacheFile, enc) end
end

--===========================  数据加载  ==============================

local function parseDb(data)
	if type(data.keysEnc) == "string" and #data.keysEnc > 0 then
		local ok, json = pcall(decryptBlob, data.keysEnc)
		if not ok or type(json) ~= "string" then return nil, "DECRYPT" end

		local ok2, keys = pcall(function()
			return game:GetService("HttpService"):JSONDecode(json)
		end)
		if not ok2 or type(keys) ~= "table" then return nil, "DECRYPT" end

		return { keys = keys, sig = data.sig, updated = data.updated }, nil
	end

	if type(data.keys) == "table" then
		return { keys = data.keys, sig = data.sig, updated = data.updated }, nil
	end

	return nil, "PARSE"
end

local function fetchRemote()
	local body = httpGet(rawUrl() .. "?t=" .. now())
	if not body then return nil, "NETWORK" end

	local ok, data = pcall(function()
		return game:GetService("HttpService"):JSONDecode(body)
	end)
	if not ok or type(data) ~= "table" then
		return nil, "PARSE"
	end

	local db, err = parseDb(data)
	if not db then return nil, err end

	if db.sig then
		local expect = signManifest(buildManifest(db.keys))
		if expect ~= tostring(db.sig) then
			return nil, "SIGNATURE"
		end
	end

	return db, nil
end

local function loadDb()
	local remote, err = fetchRemote()
	if remote then
		writeCache({
			fetchedAt = now(),
			sig       = remote.sig,
			updated   = remote.updated,
			keys      = remote.keys,
		})
		return remote, "REMOTE"
	end

	local cache = readCache()
	if cache and type(cache.keys) == "table" then
		return cache, "CACHE:" .. tostring(err)
	end

	return nil, err or "NO_DATA"
end

KeySystem.loadDb = loadDb

--===========================  时间回拨检测  ==========================

local TIME_KEY = "keysystem_time.txt"

local function checkClock()
	local stored = tonumber(fsRead(TIME_KEY) or "0") or 0
	local t = now()

	if stored > 0 and t < stored - 300 then
		return false, t
	end
	if t > stored then
		fsWrite(TIME_KEY, tostring(t))
	end
	return true, t
end

--===========================  设备表  ================================

--[[
  v3.4：设备表搬进 keys.json（entry.devices），由管理员在面板/CLI 里查看和改。
  本地文件只做缓存 —— 服务端是权威。

  格式：entry.devices = { "<hwidHash>", ... }
]]

local function devFile(kh)
	return "keysystem_dev_" .. kh:sub(1, 8) .. ".json"
end

-- 读服务端设备表（权威）
local function serverDevices(entry)
	local out = {}
	if type(entry) == "table" and type(entry.devices) == "table" then
		for i = 1, #entry.devices do
			if type(entry.devices[i]) == "string" then
				out[#out + 1] = entry.devices[i]
			end
		end
	end
	return out
end

-- 本地缓存（离线时用）
local function readLocalDevices(kh)
	local raw = fsRead(devFile(kh))
	if not raw then return {} end

	local ok, data = pcall(function()
		return game:GetService("HttpService"):JSONDecode(raw)
	end)
	if not ok or type(data) ~= "table" or type(data.devices) ~= "table" then
		return {}
	end

	local out = {}
	for i = 1, #data.devices do
		if type(data.devices[i]) == "string" then
			out[#out + 1] = data.devices[i]
		end
	end
	return out
end

local function writeLocalDevices(kh, devices)
	local ok, enc = pcall(function()
		return game:GetService("HttpService"):JSONEncode({
			devices = devices,
		})
	end)
	if ok then fsWrite(devFile(kh), enc) end
end

-- 取设备表：只认服务端（v3.9）
-- 本地缓存只用于离线容错，不再当作绑定依据。
local function readDevices(kh, entry)
	return serverDevices(entry)
end

local function writeDevices(kh, devices)
	writeLocalDevices(kh, devices)
end

--===========================  核心验证  ==============================

function KeySystem.verify(key, opts)
	opts = opts or {}

	if type(key) ~= "string" or #key < 8 then
		return nil, "KEY_MISSING"
	end

	if CFG.refuseOnSpy then
		local spied, hits = KeySystem.detectSpy()
		if spied then
			if CFG.freezeOnSpy then
				KeySystem.onSpyDetected(hits)
			end
			return nil, "SPY_DETECTED"
		end
	end

	local kh = keyHash(key)

	local db, source = loadDb()
	if not db then
		return nil, "NO_DB:" .. tostring(source)
	end

	local entry = db.keys[kh]
	if not entry then
		return nil, "KEY_INVALID"
	end

	if entry.banned then
		return nil, "KEY_BANNED"
	end

	local expires = tonumber(entry.expires) or 0
	local t = now()
	if expires > 0 and t >= expires then
		return nil, "KEY_EXPIRED"
	end

	local clockOk = checkClock()
	if not clockOk then
		return nil, "CLOCK_ROLLBACK"
	end

	local hwid = getHwid()
	local hh = hwidHash(hwid)
	local bound = false
	local devCount = 1
	local maxDevices = tonumber(entry.max_devices) or 1
	if maxDevices < 1 then maxDevices = 1 end

	if entry.hwidHash and #tostring(entry.hwidHash) > 0 then
		if tostring(entry.hwidHash) ~= hh then
			return nil, "HWID_MISMATCH"
		end
		bound = true
	elseif CFG.strictHwid and not opts.skipHwid then
		--[[
		  v3.9：服务端设备表是唯一权威。

		  三种情况：
		    1. 服务端 devices 为空 —— 没人用过。上报本机哈希，放行。
		       绑定由 GitHub Action 在 5 分钟内落地。
		    2. 服务端 devices 里有本机 —— 已绑定，放行。
		    3. 服务端 devices 里有别人 —— 已绑给别人，按无卡处理。
		]]
		local devices = readDevices(kh, entry)

		if #devices == 0 then
			-- 没人用过：先上报，再仲裁，确认本机是第一个
			reportDevice(kh, hh)
			if not isFirstDevice(kh, hh, entry.devResetAt) then
				-- 有更早的上报记录 —— 别人先占了
				return nil, "DEVICE_LIMIT"
			end
			devices[1] = hh
			writeDevices(kh, devices)
		else
			local found = false
			for i = 1, #devices do
				if devices[i] == hh then
					found = true
					break
				end
			end
			if not found then
				-- 已被别人绑定 —— 等同于卡密无效
				return nil, "DEVICE_LIMIT"
			end
		end

		devCount = #devices
		bound = true
	end

	local cache = readCache()
	if cache and cache.fetchedAt and source ~= "REMOTE" then
		if t - cache.fetchedAt > CFG.offlineGrace then
			return nil, "OFFLINE_EXPIRED"
		end
	end

	return {
		valid      = true,
		key        = normalizeKey(key),
		plan       = entry.plan or "basic",
		expires    = expires,
		days       = expires == 0 and -1 or math.floor((expires - t) / 86400),
		hwid       = hwid,
		source     = source,
		bound      = bound,
		devices    = devCount,
		maxDevices = maxDevices,
	}, nil
end

--===========================  心跳  ==================================

local _hbConn
local _hbAlive = false

function KeySystem.heartbeat(key, onFail)
	if _hbConn then pcall(function() _hbConn:Disconnect() end) end
	_hbAlive = true

	local rs = game:GetService("RunService")
	local last = now()

	_hbConn = rs.Heartbeat:Connect(function()
		if not _hbAlive then return end
		if now() - last < CFG.heartbeatEvery then return end
		last = now()

		local res, err = KeySystem.verify(key)
		if not res then
			_hbAlive = false
			if onFail then pcall(onFail, err) end
		end
	end)

	return function()
		_hbAlive = false
		if _hbConn then pcall(function() _hbConn:Disconnect() end) end
	end
end

--===========================  入口  ==================================

function KeySystem.init(opts)
	opts = opts or {}

	local key = opts.key
		or (getgenv and getgenv().KEY)
		or (getgenv and getgenv().SCRIPT_KEY)
		or SCRIPT_KEY

	local res, err = KeySystem.verify(key, opts)

	if res then
		if getgenv then getgenv().KEY_VERIFIED = true end
		if opts.auto ~= false then
			KeySystem.heartbeat(res.key, function(reason)
				if getgenv then getgenv().KEY_VERIFIED = false end
				if opts.onInvalid then pcall(opts.onInvalid, reason) end
			end)
			KeySystem.startSpyWatch()
		end
		if opts.onValid then pcall(opts.onValid, res) end
		return res, nil
	end

	if getgenv then getgenv().KEY_VERIFIED = false end
	if opts.onInvalid then pcall(opts.onInvalid, err) end
	return nil, err
end

return KeySystem