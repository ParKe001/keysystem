-- v3.9 竞态仲裁：isFirstDevice 逻辑测试
-- lua5.3 tests/test_first_device.lua

local pass, fail = 0, 0
local function check(name, cond)
	if cond then pass = pass + 1; print("OK   " .. name)
	else fail = fail + 1; print("FAIL " .. name) end
end

-- 复刻 isFirstDevice 的核心逻辑（纯 Lua，不依赖 Roblox）
local function parseReports(body)
	local out = {}
	for line in string.gmatch(body, "[^\n]+") do
		out[#out + 1] = line
	end
	return out
end

-- 极简 JSON 提取（测试用，格式固定）
local function extractField(s, key)
	local pat = '"' .. key .. '"%s*:%s*"([^"]*)"'
	return string.match(s, pat)
end

local function extractNum(s, key)
	local pat = '"' .. key .. '"%s*:%s*(%-?%d+)'
	return tonumber(string.match(s, pat))
end

local function isFirst(body, kh, hh)
	if not body then return true end
	local lines = parseReports(body)
	local earliest, earliestTs = nil, nil

	for i = 1, #lines do
		local line = lines[i]
		if string.find(line, '"event"%s*:%s*"message"') then
			local msg = string.match(line, '"message"%s*:%s*"(.*)"%s*}')
			if msg then
				-- 解转义
				msg = msg:gsub('\\"', '"')
				local pkh = extractField(msg, "kh")
				local phh = extractField(msg, "hh")
				-- ntfy 服务器时间优先，其次 payload 里的 ts
				local ts = extractNum(line, "time") or extractNum(msg, "ts") or 0
				if pkh == kh and phh then
					if not earliestTs or ts < earliestTs then
						earliestTs = ts
						earliest = phh
					end
				end
			end
		end
	end

	if earliest and earliest ~= hh then return false end
	return true
end

local KH = "aaaa"
local H1 = "1111"
local H2 = "2222"

local function line(kh, hh, ts)
	-- ntfy 的 time 是服务器时间，优先用它
	return string.format(
		'{"time":%d,"event":"message","message":"{\\"kh\\":\\"%s\\",\\"hh\\":\\"%s\\",\\"ts\\":%d}"}',
		ts, kh, hh, ts)
end

print("=== 1. 主题为空：放行 ===")
check("空 body 放行", isFirst("", KH, H1) == true)
check("nil body 放行", isFirst(nil, KH, H1) == true)

print("\n=== 2. 只有自己上报：放行 ===")
local b = line(KH, H1, 100)
check("自己是唯一记录", isFirst(b, KH, H1) == true)

print("\n=== 3. 别人先上报：拒绝 ===")
b = line(KH, H1, 100) .. "\n" .. line(KH, H2, 200)
check("H1 先到 → H2 被拒", isFirst(b, KH, H2) == false)
check("H1 先到 → H1 放行", isFirst(b, KH, H1) == true)

print("\n=== 4. 同一设备重复上报：放行 ===")
b = line(KH, H1, 100) .. "\n" .. line(KH, H1, 200)
check("H1 两条 → H1 放行", isFirst(b, KH, H1) == true)

print("\n=== 5. 不同卡密互不影响 ===")
b = line("bbbb", H2, 100) .. "\n" .. line(KH, H1, 200)
check("别的卡密的记录不影响", isFirst(b, KH, H1) == true)

print("\n=== 6. 时间戳比较：取最早的 ===")
b = line(KH, H2, 50) .. "\n" .. line(KH, H1, 100)
check("H2 更早(50) → H1 被拒", isFirst(b, KH, H1) == false)
check("H2 更早(50) → H2 放行", isFirst(b, KH, H2) == true)

print("\n=== 7. 畸形消息被跳过 ===")
b = "not json\n" .. line(KH, H1, 100) .. '\n{"event":"open"}'
check("畸形消息不影响判定", isFirst(b, KH, H1) == true)

print("\n=== 8. 缺 ts 字段：当作 0 ===")
local noTs = string.format(
	'{"event":"message","message":"{\\"kh\\":\\"%s\\",\\"hh\\":\\"%s\\"}"}', KH, H1)
check("缺 ts 仍能识别", isFirst(noTs, KH, H1) == true)
check("缺 ts 也是最早 → 别人被拒", isFirst(noTs .. "\n" .. line(KH, H2, 100), KH, H2) == false)

print("\n=== 9. 只有别人的记录（自己没上报）===")
b = line(KH, H2, 100)
check("只有 H2 → H1 被拒", isFirst(b, KH, H1) == false)

print(string.format("\n通过 %d / %d", pass, pass + fail))
os.exit(fail == 0 and 0 or 1)