--=====================================================================
--  KeySystem  Client  v2.0.0
--  无服务器卡密系统 · Serverless License System
--
--  存储后端 : GitHub 仓库 raw 文件 (keys.json)
--  远程增删 : GitHub API / Web 面板改 keys.json，客户端自动同步
--  离线宽限 : 断网可继续使用 N 小时（本地缓存 + 时间回拨检测）
--  硬件绑定 : HWID 绑定 / 多设备上限 / 封禁 / 到期时间
--=====================================================================

local KeySystem = {}
KeySystem._VERSION = "2.0.0"

--===========================  配置区  ===============================
local CFG = {
	owner          = "ParKe001",          -- GitHub 用户名
	repo           = "keysystem",         -- 仓库名
	branch         = "main",              -- 分支
	path           = "keys.json",         -- 卡密库路径
	sigSalt        = "kS7xQ2mV9pLzR4tB",  -- 签名盐（与 admin/keyadmin.py 一致）
	cacheFile      = "keysystem_cache.json",
	offlineGrace   = 12 * 3600,           -- 断网宽限秒数
	heartbeatEvery = 300,                 -- 心跳重验间隔（秒）
	strictHwid     = true,                -- 强制硬件绑定
	httpTimeout    = 10,
}
KeySystem.CFG = CFG

--===========================  基础工具  ==============================

local function now()
	return os.time()
end

local function mul32(a, b)
	local a1 = a % 65536
	local a2 = (a - a1) / 65536
	local b1 = b % 65536
	local b2 = (b - b1) / 65536
	local low = a1 * b1
	local mid = ((a1 * b2) % 65536 + (a2 * b1) % 65536) % 65536
	return (low + mid * 65536) % 4294967296
end

-- XOR：优先 bit32，缺失时纯算术回退（部分执行器没有 bit32）
local bxor
if bit32 and bit32.bxor then
	bxor = bit32.bxor
else
	bxor = function(a, b)
		local r, bit = 0, 1
		while a > 0 or b > 0 do
			local x, y = a % 2, b % 2
			if x ~= y then r = r + bit end
			a = (a - x) / 2
			b = (b - y) / 2
			bit = bit * 2
		end
		return r
	end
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
		lines[i] = table.concat({
			k,
			tostring(v.plan or "basic"),
			string.format("%d", tonumber(v.expires) or 0),
			tostring(v.hwid or ""),
			v.banned and "true" or "false",
			string.format("%d", tonumber(v.max_devices) or 1),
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
			local r = fn({ Url = url, Method = "GET", Headers = { ["User-Agent"] = "KeySystem/2.0" } })
			if r and r.Body and #tostring(r.Body) > 0 then
				body = r.Body
				return
			end
		end
		if http and http.get then
			body = http.get({ Url = url, Headers = { ["User-Agent"] = "KeySystem/2.0" } }).Body
			return
		end
		body = game:HttpGet(url)
	end)

	if ok and type(body) == "string" and #body > 0 then
		return body
	end
	return nil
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
		-- 无硬件 API：生成本地持久 UUID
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

local function fetchRemote()
	local body = httpGet(rawUrl() .. "?t=" .. now())
	if not body then return nil, "NETWORK" end

	local ok, data = pcall(function()
		return game:GetService("HttpService"):JSONDecode(body)
	end)
	if not ok or type(data) ~= "table" or type(data.keys) ~= "table" then
		return nil, "PARSE"
	end

	if data.sig then
		local expect = signManifest(buildManifest(data.keys))
		if expect ~= tostring(data.sig) then
			return nil, "SIGNATURE"
		end
	end

	return data, nil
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
  每张卡密一份设备表，记录绑定过的 HWID（上限 = keys.json 里的 max_devices）。
  文件带签名，随手改会失配 → 当空表处理。

  文件: keysystem_dev_<KEY前8位>.json
  结构: { "devices": ["hwid1","hwid2"], "sig": "xxxxxxxx" }
]]

local function devFile(key)
	return "keysystem_dev_" .. key:sub(1, 8) .. ".json"
end

local function devSig(key, devices)
	local sorted = {}
	for i = 1, #devices do sorted[i] = devices[i] end
	table.sort(sorted)
	return signManifest(key .. "|" .. table.concat(sorted, ","))
end

local function readDevices(key)
	local raw = fsRead(devFile(key))
	if not raw then return {} end

	local ok, data = pcall(function()
		return game:GetService("HttpService"):JSONDecode(raw)
	end)
	if not ok or type(data) ~= "table" or type(data.devices) ~= "table" then
		return {}
	end

	if data.sig and data.sig ~= devSig(key, data.devices) then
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

local function writeDevices(key, devices)
	local ok, enc = pcall(function()
		return game:GetService("HttpService"):JSONEncode({
			devices = devices,
			sig     = devSig(key, devices),
		})
	end)
	if ok then fsWrite(devFile(key), enc) end
end

--===========================  核心验证  ==============================

--[[
  KeySystem.verify(key, opts) -> result, err

  result = {
     valid      = true,
     key        = "XXXX-...",
     plan       = "premium",
     expires    = 1790000000,   -- 0 = 永久
     days       = 365,          -- 剩余天数 (-1 = 永久)
     hwid       = "ab12...",
     source     = "REMOTE" / "CACHE:NETWORK",
     bound      = true,
     devices    = 1,            -- 当前已绑设备数
     maxDevices = 3,
  }
]]
function KeySystem.verify(key, opts)
	opts = opts or {}

	if type(key) ~= "string" or #key < 8 then
		return nil, "KEY_MISSING"
	end
	key = key:gsub("%s", ""):upper()

	local db, source = loadDb()
	if not db then
		return nil, "NO_DB:" .. tostring(source)
	end

	local entry = db.keys[key]
	if not entry then
		return nil, "KEY_INVALID"
	end

	if entry.banned then
		return nil, "KEY_BANNED"
	end

	-- 到期
	local expires = tonumber(entry.expires) or 0
	local t = now()
	if expires > 0 and t >= expires then
		return nil, "KEY_EXPIRED"
	end

	-- 时间回拨
	local clockOk = checkClock()
	if not clockOk then
		return nil, "CLOCK_ROLLBACK"
	end

	-- HWID
	local hwid = getHwid()
	local bound = false
	local devCount = 1
	local maxDevices = tonumber(entry.max_devices) or 1
	if maxDevices < 1 then maxDevices = 1 end

	if entry.hwid and #tostring(entry.hwid) > 0 then
		-- 服务端强制指定的唯一 HWID
		local expect = tostring(entry.hwid):lower()
		if expect ~= hwid then
			return nil, "HWID_MISMATCH"
		end
		bound = true
	elseif CFG.strictHwid and not opts.skipHwid then
		-- 本地设备表：最多 maxDevices 台
		local devices = readDevices(key)

		local found = false
		for i = 1, #devices do
			if devices[i] == hwid then
				found = true
				break
			end
		end

		if not found then
			if #devices >= maxDevices then
				return nil, "DEVICE_LIMIT"
			end
			devices[#devices + 1] = hwid
			writeDevices(key, devices)
		end

		devCount = #devices
		bound = true
	end

	-- 离线宽限
	local cache = readCache()
	if cache and cache.fetchedAt and source ~= "REMOTE" then
		if t - cache.fetchedAt > CFG.offlineGrace then
			return nil, "OFFLINE_EXPIRED"
		end
	end

	return {
		valid      = true,
		key        = key,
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
		end
		if opts.onValid then pcall(opts.onValid, res) end
		return res, nil
	end

	if getgenv then getgenv().KEY_VERIFIED = false end
	if opts.onInvalid then pcall(opts.onInvalid, err) end
	return nil, err
end

return KeySystem