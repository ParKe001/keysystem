#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""v3.4 设备表：三端签名一致性 + 设备管理逻辑测试"""
import sys, json, subprocess
sys.path.insert(0, "/storage/emulated/0/keysystem/admin")
import keyadmin as K

pass_n = fail_n = 0
def check(name, cond):
    global pass_n, fail_n
    if cond: pass_n += 1; print("OK   " + name)
    else: fail_n += 1; print("FAIL " + name)

print("=== 1. devices 参与签名（Python）===")
kh = K.key_hash("AAAAA-BBBBB")
h1 = "a" * 64
h2 = "b" * 64

keysA = {kh: {"plan": "premium", "expires": 0, "hwidHash": "", "banned": False,
              "max_devices": 3, "devices": []}}
keysB = {kh: {"plan": "premium", "expires": 0, "hwidHash": "", "banned": False,
              "max_devices": 3, "devices": [h1]}}
keysC = {kh: {"plan": "premium", "expires": 0, "hwidHash": "", "banned": False,
              "max_devices": 3, "devices": [h1, h2]}}
keysD = {kh: {"plan": "premium", "expires": 0, "hwidHash": "", "banned": False,
              "max_devices": 3, "devices": [h2, h1]}}  # 顺序不同

sigA = K.sign_manifest(K.build_manifest(keysA))
sigB = K.sign_manifest(K.build_manifest(keysB))
sigC = K.sign_manifest(K.build_manifest(keysC))
sigD = K.sign_manifest(K.build_manifest(keysD))

print("  空设备  sig:", sigA)
print("  1 台    sig:", sigB)
print("  2 台    sig:", sigC)
print("  2台倒序 sig:", sigD)

check("加设备后签名变了", sigA != sigB)
check("设备数不同签名不同", sigB != sigC)
check("设备顺序不影响签名（排序后）", sigC == sigD)

print("\n=== 2. manifest 格式 ===")
m = K.build_manifest(keysC)
print("  " + repr(m))
parts = m.split("|")
check("manifest 有 7 个字段", len(parts) == 7)
check("第 7 个字段是设备列表", parts[6] == ",".join(sorted([h1, h2])))

print("\n=== 3. Lua 与 Python 签名一致 ===")
lua = f'''
local f = io.open("/storage/emulated/0/keysystem/client/KeySystem.lua")
local src = f:read("*a"); f:close()
local cut = src:find("%-%-%=+  响应解密")
local head = src:sub(1, cut - 1)
local KS = assert(load(head .. "\\nreturn KeySystem"))()

local h1 = string.rep("a", 64)
local h2 = string.rep("b", 64)
local keys = {{ ["{kh}"] = {{ plan="premium", expires=0, hwidHash="",
                          banned=false, max_devices=3, devices={{h1, h2}} }} }}
print(KS.signManifest(KS.buildManifest(keys)))
'''
open("/tmp/t_dev.lua", "w").write(lua)
out = subprocess.check_output(["lua5.3", "/tmp/t_dev.lua"]).decode().strip()
print("  py sig :", sigC)
print("  lua sig:", out)
check("Python/Lua 签名一致（含 devices）", out == sigC)

print("\n=== 4. JS 与 Python 签名一致 ===")
js = f'''
const fs = require("fs");
const html = fs.readFileSync("/storage/emulated/0/keysystem/admin/panel.html", "utf8");
let j = html.match(/<script>([\\s\\S]*?)<\\/script>/)[1];
j = j.slice(0, j.indexOf("/* ---------------- 渲染"));
const P = new Function(j + "return {{buildManifest, signManifest}};")();
const h1 = "a".repeat(64), h2 = "b".repeat(64);
const keys = {{}};
keys["{kh}"] = {{plan:"premium",expires:0,hwidHash:"",banned:false,max_devices:3,devices:[h1,h2]}};
console.log(P.signManifest(P.buildManifest(keys)));
'''
open("/tmp/t_dev.js", "w").write(js)
out2 = subprocess.check_output(["node", "/tmp/t_dev.js"]).decode().strip()
print("  py sig:", sigC)
print("  js sig:", out2)
check("Python/JS 签名一致（含 devices）", out2 == sigC)

print("\n=== 5. 空 devices 字段的向后兼容 ===")
keysOld = {kh: {"plan": "premium", "expires": 0, "hwidHash": "", "banned": False,
                "max_devices": 3}}
keysNoDev = {kh: {"plan": "premium", "expires": 0, "hwidHash": "", "banned": False,
                  "max_devices": 3, "devices": []}}
check("缺 devices 与空数组签名一致",
      K.sign_manifest(K.build_manifest(keysOld)) == K.sign_manifest(K.build_manifest(keysNoDev)))

print("\n=== 6. 设备哈希计算 ===")
raw_hwid = "abcdef1234567890"
hh = K.hwid_hash(raw_hwid)
print("  hwid     :", raw_hwid)
print("  hwidHash :", hh)
check("hwidHash 是 64 位 hex", len(hh) == 64 and all(c in "0123456789abcdef" for c in hh))
check("hwidHash 与已知值一致", hh == "030b2a9fee083102e77028e26e658342c12d04ba02bb7394935f4d256ca6da31")

print("\n=== 7. 设备增删模拟 ===")
devs = []
def add(raw):
    h = raw if (len(raw) == 64 and all(c in "0123456789abcdef" for c in raw.lower())) else K.hwid_hash(raw)
    if h not in devs: devs.append(h)
    return h

add("machine-one")
add("machine-two")
add("machine-one")   # 重复
check("去重后 2 台", len(devs) == 2)
check("能按哈希前缀找到", any(d.startswith(devs[0][:8]) for d in devs))

removed = devs.pop(0)
check("删除后剩 1 台", len(devs) == 1)
check("删掉的不是留下的", removed != devs[0])

print(f"\n通过 {pass_n} / {pass_n + fail_n}")
sys.exit(0 if fail_n == 0 else 1)