#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""测试 v3 加密/解密/签名，与客户端 Lua 交叉验证"""
import sys, json, subprocess, hashlib
sys.path.insert(0, "/storage/emulated/0/keysystem/admin")
import keyadmin as K

print("=== 1. 加解密往返 ===")
sample = json.dumps({
    "abc123": {"plan": "premium", "expires": 0, "hwidHash": "", "banned": False, "max_devices": 1}
}, sort_keys=True)
enc = K.encrypt_blob(sample)
dec = K.decrypt_blob(enc)
print("明文 :", sample)
print("密文 :", enc[:80] + ("..." if len(enc) > 80 else ""))
print("解密 :", dec)
assert dec == sample, "往返失败"
assert "abc123" not in enc, "密文里不该出现明文"
assert "premium" not in enc, "密文里不该出现 plan"
print("[OK] 往返一致，密文不含明文\n")

print("=== 2. 签名（与 Lua 交叉） ===")
keys = {"AAAAA-BBBBB|hash": {"plan": "premium", "expires": 0,
                            "hwidHash": "", "banned": False, "max_devices": 1}}
# 用真实 hash 键
kh = K.key_hash("AAAAA-BBBBB")
keys = {kh: {"plan": "premium", "expires": 0, "hwidHash": "", "banned": False, "max_devices": 1}}
m = K.build_manifest(keys)
sig = K.sign_manifest(m)
print("manifest:", repr(m))
print("py sig   :", sig)

# 交给 Lua 算
lua = f'''
local f = io.open("/storage/emulated/0/keysystem/client/KeySystem.lua")
local src = f:read("*a"); f:close()
local cut = src:find("%-%-%=+  响应解密")
local head = src:sub(1, cut - 1)
local KS = assert(load(head .. "\\nreturn KeySystem"))()
local keys = {{ ["{kh}"] = {{ plan="premium", expires=0, hwidHash="", banned=false, max_devices=1 }} }}
print(KS.signManifest(KS.buildManifest(keys)))
'''
open("/tmp/xcheck.lua", "w").write(lua)
out = subprocess.check_output(["lua5.3", "/tmp/xcheck.lua"]).decode().strip()
print("lua sig  :", out)
assert out == sig, "签名不一致"
print("[OK] Python / Lua 签名一致\n")

print("=== 3. 加密串交给 Lua 解密 ===")
lua2 = f'''
local f = io.open("/storage/emulated/0/keysystem/client/KeySystem.lua")
local src = f:read("*a"); f:close()
local cut = src:find("%-%-%=+  Hook 检测")
local head = src:sub(1, cut - 1)
local KS = assert(load(head .. "\\nreturn KeySystem"))()
local plain = KS.decryptBlob("{enc}")
print(plain)
'''
open("/tmp/xdec.lua", "w").write(lua2)
out2 = subprocess.check_output(["lua5.3", "/tmp/xdec.lua"]).decode().strip()
print("lua 解密 :", out2)
assert out2 == sample, "Lua 解密结果不符"
print("[OK] Lua 能正确解开 Python 的加密串")

print("\n=== 4. 抓包模拟：hex 串长什么样 ===")
print(enc[:200])
print("\n[全部通过]")