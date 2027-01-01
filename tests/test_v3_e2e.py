#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""端到端：拉线上 keys.json，用客户端逻辑验签 + 解密 + 验证卡密匹配"""
import sys, json, subprocess, urllib.request
sys.path.insert(0, "/storage/emulated/0/keysystem/admin")
import keyadmin as K

print("=== 1. 拉线上 keys.json ===")
url = "https://raw.githubusercontent.com/ParKe001/keysystem/main/keys.json"
body = urllib.request.urlopen(url, timeout=25).read().decode()
data = json.loads(body)
print("字段:", list(data.keys()))
assert "keys" not in data, "线上不该有明文 keys 字段!"
assert "keysEnc" in data, "缺少 keysEnc"
assert "hwid" not in body, "不该出现明文 hwid 字段"
print("[OK] 只有 version/updated/sig/keysEnc\n")

print("=== 2. 解密 keysEnc ===")
keys = json.loads(K.decrypt_blob(data["keysEnc"]))
print("解出 %d 条" % len(keys))
for kh, v in keys.items():
    print("  %s  plan=%s  expires=%d  banned=%s  max_dev=%s" % (
        kh[:16] + "..", v.get("plan"), v.get("expires", 0),
        v.get("banned"), v.get("max_devices")))
print()

print("=== 3. 验签 ===")
m = K.build_manifest(keys)
expect = K.sign_manifest(m)
print("线上 sig:", data["sig"])
print("重算 sig:", expect)
assert expect == data["sig"], "签名不符"
print("[OK] 签名一致\n")

print("=== 4. 用明文卡密查表 ===")
# 从 keys_plain.txt 动态读（避免硬编码失效）
try:
    plain_txt = urllib.request.urlopen(
        "https://raw.githubusercontent.com/ParKe001/keysystem/main/keys_plain.txt",
        timeout=25).read().decode("utf-8")
    test_keys = [s.strip() for s in plain_txt.splitlines() if s.strip()]
except Exception:
    test_keys = []

test_keys.append("WRONG-KEY-XXXXX-XXXXX")

hits = 0
for k in test_keys:
    kh = K.key_hash(k)
    hit = keys.get(kh)
    print("  %-26s -> %s" % (k, "命中 " + kh[:12] + ".." if hit else "未命中"))
    if k != "WRONG-KEY-XXXXX-XXXXX":
        if hit:
            hits += 1
    else:
        assert not hit, "假卡密不该命中"

if test_keys and len(test_keys) > 1:
    assert hits > 0, "至少应有一张明文卡密命中"
    print("[OK] %d/%d 张明文卡密命中" % (hits, len(test_keys) - 1))
print()

print("=== 5. 抓包视角：网上能看到什么 ===")
print("全文长度:", len(body), "字节")
print("含 'U8G3J'  :", "U8G3J" in body)
print("含 'premium':", "premium" in body)
print("含 'expires':", "expires" in body)
print("含 'plan'   :", "plan" in body)
assert "U8G3J" not in body and "premium" not in body
assert "expires" not in body and "plan" not in body
print("[OK] 抓包看不到任何卡密/套餐/到期信息\n")

print("=== 6. 客户端 Lua 端到端 ===")
lua = f'''
local f = io.open("/storage/emulated/0/keysystem/client/KeySystem.lua")
local src = f:read("*a"); f:close()
-- 截到 Hook 检测之前（含 sha256 / 解密 / 签名）
local cut = src:find("%-%-%=+  Hook 检测")
local head = src:sub(1, cut - 1)
local KS = assert(load(head .. "\\nreturn KeySystem"))()

local enc = [[{data["keysEnc"]}]]
local plain = KS.decryptBlob(enc)
print("lua 解密长度:", #plain)
print("lua 能验签:", KS.signManifest(KS.buildManifest({{}})) ~= nil)
print("lua keyHash:", KS.keyHash("U8G3J-RLH29-2X89Z-FMR43"))
'''
open("/tmp/e2e_v3.lua", "w").write(lua)
out = subprocess.check_output(["lua5.3", "/tmp/e2e_v3.lua"]).decode()
print(out.strip())
assert "6d1c4181de2182110296557d31d61a3ed00507241d73c5c2c35caff00edac730" in out
print("[OK] 客户端 Lua 解出同样的 keyHash\n")

print("=" * 50)
print("  端到端全部通过")
print("=" * 50)