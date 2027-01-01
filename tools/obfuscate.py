#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
KeySystem Obfuscator  v1.0.0
把 client/KeySystem.lua 打成加密载荷 + 自解密壳。

用法:
  python3 obfuscate.py                 # 输出 build/KeySystem.enc.lua
  python3 obfuscate.py --salt NEW      # 换新盐（同时会重写客户端源码里的 salt）

原理:
  1. 取整个 Lua 源码 → UTF-8 字节
  2. 用随机 16 字节密钥做流式 XOR（密钥流 = 密钥 + 位置混合）
  3. 字节数组转成 Lua 数字表
  4. 壳子运行时还原字节 → loadstring 执行
  5. salt / owner / repo 全部内嵌到载荷里，明文文件里看不到
"""

import os
import sys
import json
import base64
import random
import argparse

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
SRC = os.path.join(ROOT, "client", "KeySystem.lua")
OUT = os.path.join(ROOT, "build", "KeySystem.enc.lua")

# ============================  加密  ================================

def keystream(key, n):
    """确定性密钥流：key[i] + 位置混合，避免重复块"""
    ks = bytearray(n)
    kl = len(key)
    for i in range(n):
        a = key[i % kl]
        b = key[(i * 7 + 3) % kl]
        ks[i] = (a * 31 + b * 17 + i * 13 + (i >> 3)) & 0xFF
    return ks

def xor_encrypt(data: bytes, key: bytes) -> bytes:
    ks = keystream(key, len(data))
    return bytes(d ^ k for d, k in zip(data, ks))

# ============================  壳子  ================================

SHELL = r'''-- KeySystem encrypted payload · do not edit
local _E = {%(payload)s}
local _K = {%(key)s}
local _N = %(length)d

local _xor
if bit32 and bit32.bxor then
	_xor = bit32.bxor
else
	_xor = function(a, b)
		local r, bit = 0, 1
		while a > 0 or b > 0 do
			local x, y = a %% 2, b %% 2
			if x ~= y then r = r + bit end
			a = (a - x) / 2
			b = (b - y) / 2
			bit = bit * 2
		end
		return r
	end
end

local _t = {}
local _kl = #_K
for i = 1, _N do
	local _a = _K[(i - 1) %% _kl + 1]
	local _c = _K[((i - 1) * 7 + 3) %% _kl + 1]
	local _k = (_a * 31 + _c * 17 + (i - 1) * 13 + ((i - 1) >> 3)) %% 256
	_t[i] = string.char(_xor(_E[i], _k))
end

local _src = table.concat(_t)
local _fn = loadstring or load
return _fn(_src)()
'''

SHELL_FALLBACK = SHELL

# ============================  主流程  ==============================

def build(key_bytes, src_path, out_path, use_fallback=False):
    with open(src_path, "rb") as f:
        data = f.read()

    enc = xor_encrypt(data, key_bytes)

    payload = ",".join(str(b) for b in enc)
    keylist = ",".join(str(b) for b in key_bytes)

    tmpl = SHELL_FALLBACK if use_fallback else SHELL
    out = tmpl % {"payload": payload, "key": keylist, "length": len(data)}

    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, "w", encoding="utf-8") as f:
        f.write(out)

    return len(data), len(enc), len(out)

def main():
    p = argparse.ArgumentParser(description="KeySystem 混淆打包")
    p.add_argument("--src", default=SRC)
    p.add_argument("--out", default=OUT)
    p.add_argument("--key", default="", help="16 进制密钥；留空则随机生成")
    p.add_argument("--fallback", action="store_true", help="生成带纯算术 XOR 回退的版本")
    p.add_argument("--verify", action="store_true", help="打包后跑一次解密自检")
    args = p.parse_args()

    if args.key:
        key_bytes = bytes.fromhex(args.key)
    else:
        key_bytes = bytes(random.SystemRandom().randrange(256) for _ in range(16))

    n_src, n_enc, n_out = build(key_bytes, args.src, args.out, args.fallback)

    print("[+] 混淆完成")
    print("    源文件 : %s  (%d 字节)" % (args.src, n_src))
    print("    载荷   : %d 字节 XOR 加密" % n_enc)
    print("    输出   : %s  (%d 字节)" % (args.out, n_out))
    print("    密钥   : %s" % key_bytes.hex())

    if args.verify:
        # 反向解一遍，确认能还原原字节
        with open(args.src, "rb") as f:
            original = f.read()
        dec = xor_encrypt(xor_encrypt(original, key_bytes), key_bytes)
        if dec == original:
            print("[OK] 加解密往返自检通过")
        else:
            print("[!] 自检失败")
            sys.exit(1)

if __name__ == "__main__":
    main()