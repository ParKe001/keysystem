-- 验证纯 Lua SHA-256 与 Python hashlib 一致
-- lua5.3 tests/test_sha256.lua

local f = assert(io.open("/storage/emulated/0/keysystem/client/KeySystem.lua"))
local src = f:read("*a")
f:close()

-- 只取到 "签名" 段之前的纯逻辑（含 sha256）
local cut = src:find("%-%-%=+  签名")
local head = src:sub(1, cut - 1)
local KS = assert(load(head .. "\nreturn KeySystem"))()

local cases = {
	{ "", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855" },
	{ "abc", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" },
	{ "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq",
	  "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1" },
	{ "The quick brown fox jumps over the lazy dog",
	  "d7a8fbb307d7809469ca9abcb0082e4f8d5651e46d3cdb762d02d0bf37c9e592" },
	{ string.rep("a", 1000),
	  "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3" },
}

local pass, fail = 0, 0
for i, c in ipairs(cases) do
	local got = KS.sha256(c[1])
	local ok = got == c[2]
	if ok then pass = pass + 1 else fail = fail + 1 end
	local label = #c[1] > 20 and (string.sub(c[1], 1, 17) .. "...(" .. #c[1] .. ")") or string.format("%q", c[1])
	print(string.format("%s %-24s %s", ok and "OK  " or "FAIL", label, got))
	if not ok then
		print("     期望: " .. c[2])
	end
end

print(string.format("\n通过 %d / %d", pass, pass + fail))
if fail > 0 then os.exit(1) end

-- 再验一次盐化哈希
print("\nkeyHash 测试:")
print("  " .. KS.keyHash("U8G3J-RLH29-2X89Z-FMR43"))
print("hwidHash 测试:")
print("  " .. KS.hwidHash("abcdef1234567890"))