#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
KeySystem Admin CLI  v1.0.0
无服务器卡密管理端 —— 直接改 GitHub 仓库里的 keys.json

用法:
  python3 keyadmin.py init
  python3 keyadmin.py gen -n 10 -d 30 -p premium
  python3 keyadmin.py list
  python3 keyadmin.py info <KEY>
  python3 keyadmin.py ban <KEY>
  python3 keyadmin.py unban <KEY>
  python3 keyadmin.py del <KEY>
  python3 keyadmin.py renew <KEY> -d 30
  python3 keyadmin.py bind <KEY> <HWID>
  python3 keyadmin.py unbind <KEY>
  python3 keyadmin.py limit <KEY> <N>
"""

import os
import sys
import json
import time
import base64
import random
import string
import argparse
import urllib.request
import urllib.error

# ============================  配置  ================================
OWNER   = "ParKe001"
REPO    = "keysystem"
BRANCH  = "main"
PATH    = "keys.json"
SIG_SALT = "kS7xQ2mV9pLzR4tB"   # 必须与 client/KeySystem.lua 一致
TOKEN   = os.environ.get("GITHUB_TOKEN", "")

API = "https://api.github.com"
ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"   # 去掉了 I O 0 1，避免混淆

# ============================  签名  ================================
MASK = 0xFFFFFFFF

def mul32(a, b):
    a1, a2 = a & 0xFFFF, (a >> 16) & 0xFFFF
    b1, b2 = b & 0xFFFF, (b >> 16) & 0xFFFF
    low = a1 * b1
    mid = ((a1 * b2) & 0xFFFF) + ((a2 * b1) & 0xFFFF)
    mid &= 0xFFFF
    return (low + mid * 65536) & MASK

def fnv1a32(s: bytes) -> int:
    h = 2166136261
    for b in s:
        h ^= b
        h = mul32(h, 16777619)
    return h

def build_manifest(keys: dict) -> str:
    lines = []
    for k in sorted(keys):
        v = keys.get(k) or {}
        lines.append("|".join([
            k,
            str(v.get("plan", "basic")),
            str(int(v.get("expires", 0) or 0)),
            str(v.get("hwid", "") or ""),
            "true" if v.get("banned") else "false",
            str(int(v.get("max_devices", 1) or 1)),
        ]))
    return "\n".join(lines)

def sign_manifest(manifest: str) -> str:
    m = manifest.encode("utf-8")
    a = fnv1a32(SIG_SALT.encode() + m)
    b = fnv1a32(m + SIG_SALT.encode())
    return "%08x%08x" % (a, b)

# ============================  GitHub  ==============================

def api(method, path, body=None):
    if not TOKEN:
        die("GITHUB_TOKEN 未设置。 export GITHUB_TOKEN=ghp_xxx")
    url = API + path
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method)
    req.add_header("Authorization", "token " + TOKEN)
    req.add_header("Accept", "application/vnd.github+json")
    req.add_header("Content-Type", "application/json")
    req.add_header("User-Agent", "KeySystem-Admin/1.0")
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            raw = r.read().decode()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        detail = e.read().decode()[:400]
        die("HTTP %s %s -> %s" % (e.code, path, detail))

def die(msg):
    print("[!] " + str(msg), file=sys.stderr)
    sys.exit(1)

def load_remote():
    """返回 (data, sha)；文件不存在则返回 (None, None)"""
    try:
        r = api("GET", "/repos/%s/%s/contents/%s?ref=%s" % (OWNER, REPO, PATH, BRANCH))
    except SystemExit:
        return None, None
    content = base64.b64decode(r["content"]).decode("utf-8")
    return json.loads(content), r["sha"]

def save_remote(data, sha, message):
    data["updated"] = int(time.time())
    data["sig"] = sign_manifest(build_manifest(data.get("keys", {})))
    payload = json.dumps(data, ensure_ascii=False, indent=2)
    body = {
        "message": message,
        "content": base64.b64encode(payload.encode("utf-8")).decode(),
        "branch": BRANCH,
    }
    if sha:
        body["sha"] = sha
    api("PUT", "/repos/%s/%s/contents/%s" % (OWNER, REPO, PATH), body)
    print("[+] 已推送到 GitHub: %s/%s/%s  (%s)" % (OWNER, REPO, PATH, message))

# ============================  卡密生成  ============================

def make_key(groups=4, size=5):
    parts = []
    for _ in range(groups):
        parts.append("".join(random.SystemRandom().choice(ALPHABET) for _ in range(size)))
    return "-".join(parts)

def new_entry(plan, days, hwid="", max_devices=1):
    expires = 0 if days <= 0 else int(time.time()) + days * 86400
    return {
        "plan": plan,
        "expires": expires,
        "hwid": hwid,
        "banned": False,
        "max_devices": max_devices,
        "created": int(time.time()),
    }

# ============================  子命令  ==============================

def cmd_init(args):
    data = {"version": 1, "updated": int(time.time()), "keys": {}, "webhook": ""}
    data["sig"] = sign_manifest(build_manifest({}))
    payload = json.dumps(data, ensure_ascii=False, indent=2)
    try:
        r = api("GET", "/repos/%s/%s/contents/%s?ref=%s" % (OWNER, REPO, PATH, BRANCH))
        sha = r["sha"]
    except SystemExit:
        sha = None
    body = {
        "message": "init: keys.json",
        "content": base64.b64encode(payload.encode()).decode(),
        "branch": BRANCH,
    }
    if sha:
        body["sha"] = sha
    api("PUT", "/repos/%s/%s/contents/%s" % (OWNER, REPO, PATH), body)
    print("[+] keys.json 已初始化 (空卡密库)")

def cmd_gen(args):
    data, sha = load_remote()
    if data is None:
        data = {"version": 1, "keys": {}, "webhook": ""}
        sha = None

    keys = data.setdefault("keys", {})
    made = []
    for _ in range(args.count):
        while True:
            k = make_key()
            if k not in keys:
                break
        keys[k] = new_entry(args.plan, args.days, args.hwid or "", args.devices)
        made.append(k)

    save_remote(data, sha, "gen: +%d keys (%s / %dd)" % (args.count, args.plan, args.days))

    print("\n" + "=" * 46)
    print("  新生成的卡密 (%d 张 | 套餐 %s | %s)" % (
        len(made), args.plan,
        ("%d 天" % args.days) if args.days > 0 else "永久"))
    print("=" * 46)
    for k in made:
        print("  " + k)
    print("=" * 46 + "\n")

    if args.out:
        with open(args.out, "a", encoding="utf-8") as f:
            for k in made:
                f.write(k + "\n")
        print("[+] 已追加到 " + args.out)

def cmd_list(args):
    data, _ = load_remote()
    if not data:
        die("keys.json 不存在，先跑 init")
    keys = data.get("keys", {})
    if not keys:
        print("[i] 卡密库是空的")
        return

    now = time.time()
    print("%-24s %-10s %-12s %-8s %-20s" % ("KEY", "PLAN", "剩余", "状态", "HWID"))
    print("-" * 78)
    for k in sorted(keys):
        v = keys[k]
        exp = int(v.get("expires", 0) or 0)
        if v.get("banned"):
            state, left = "BANNED", "-"
        elif exp == 0:
            state, left = "OK", "永久"
        elif exp <= now:
            state, left = "EXPIRED", "0d"
        else:
            state, left = "OK", "%dd" % ((exp - now) // 86400)
        hw = (v.get("hwid") or "")[:18] or "-"
        print("%-24s %-10s %-12s %-8s %-20s" % (
            k, v.get("plan", "basic"), left, state, hw))
    print("-" * 78)
    print("总计 %d 张" % len(keys))

def cmd_info(args):
    data, _ = load_remote()
    keys = data.get("keys", {})
    k = args.key.upper()
    if k not in keys:
        die("找不到卡密: " + k)
    v = keys[k]
    exp = int(v.get("expires", 0) or 0)
    print(json.dumps({
        "key": k,
        "plan": v.get("plan"),
        "banned": bool(v.get("banned")),
        "hwid": v.get("hwid") or "",
        "max_devices": v.get("max_devices", 1),
        "created": time.strftime("%Y-%m-%d %H:%M:%S",
                                 time.localtime(v.get("created", 0))),
        "expires": "永久" if exp == 0 else time.strftime(
            "%Y-%m-%d %H:%M:%S", time.localtime(exp)),
    }, ensure_ascii=False, indent=2))

def cmd_ban(args):
    data, sha = load_remote()
    keys = data["keys"]
    k = args.key.upper()
    if k not in keys:
        die("找不到卡密: " + k)
    keys[k]["banned"] = True
    save_remote(data, sha, "ban: " + k)
    print("[+] 已封禁 " + k)

def cmd_unban(args):
    data, sha = load_remote()
    keys = data["keys"]
    k = args.key.upper()
    if k not in keys:
        die("找不到卡密: " + k)
    keys[k]["banned"] = False
    save_remote(data, sha, "unban: " + k)
    print("[+] 已解封 " + k)

def cmd_del(args):
    data, sha = load_remote()
    keys = data["keys"]
    k = args.key.upper()
    if k not in keys:
        die("找不到卡密: " + k)
    del keys[k]
    save_remote(data, sha, "del: " + k)
    print("[+] 已删除 " + k)

def cmd_renew(args):
    data, sha = load_remote()
    keys = data["keys"]
    k = args.key.upper()
    if k not in keys:
        die("找不到卡密: " + k)
    v = keys[k]
    if args.days <= 0:
        v["expires"] = 0
        msg = "renew: %s -> 永久" % k
    else:
        base = max(int(time.time()), int(v.get("expires", 0) or 0))
        v["expires"] = base + args.days * 86400
        msg = "renew: %s +%dd" % (k, args.days)
    save_remote(data, sha, msg)
    print("[+] " + msg)

def cmd_bind(args):
    data, sha = load_remote()
    keys = data["keys"]
    k = args.key.upper()
    if k not in keys:
        die("找不到卡密: " + k)
    keys[k]["hwid"] = args.hwid.lower()
    save_remote(data, sha, "bind: " + k)
    print("[+] %s 已绑定到 HWID %s" % (k, args.hwid))

def cmd_unbind(args):
    data, sha = load_remote()
    keys = data["keys"]
    k = args.key.upper()
    if k not in keys:
        die("找不到卡密: " + k)
    keys[k]["hwid"] = ""
    save_remote(data, sha, "unbind: " + k)
    print("[+] 已解除 %s 的 HWID 绑定" % k)

def cmd_limit(args):
    data, sha = load_remote()
    keys = data["keys"]
    k = args.key.upper()
    if k not in keys:
        die("找不到卡密: " + k)
    keys[k]["max_devices"] = max(1, args.devices)
    save_remote(data, sha, "limit: %s -> %d devices" % (k, args.devices))
    print("[+] %s 设备上限设为 %d" % (k, args.devices))

# ============================  入口  ================================

def main():
    p = argparse.ArgumentParser(
        description="KeySystem 无服务器卡密管理端",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=__doc__)
    sub = p.add_subparsers(dest="cmd", required=True)

    sub.add_parser("init", help="初始化 keys.json").set_defaults(fn=cmd_init)

    g = sub.add_parser("gen", help="批量生成卡密")
    g.add_argument("-n", "--count", type=int, default=1)
    g.add_argument("-d", "--days", type=int, default=30, help="0 = 永久")
    g.add_argument("-p", "--plan", default="basic")
    g.add_argument("-H", "--hwid", default="")
    g.add_argument("-D", "--devices", type=int, default=1)
    g.add_argument("-o", "--out", default="")
    g.set_defaults(fn=cmd_gen)

    sub.add_parser("list", help="列出所有卡密").set_defaults(fn=cmd_list)

    i = sub.add_parser("info", help="查看单张卡密详情")
    i.add_argument("key")
    i.set_defaults(fn=cmd_info)

    for name, fn in (("ban", cmd_ban), ("unban", cmd_unban),
                     ("del", cmd_del), ("unbind", cmd_unbind)):
        s = sub.add_parser(name, help=name + " 卡密")
        s.add_argument("key")
        s.set_defaults(fn=fn)

    r = sub.add_parser("renew", help="续期")
    r.add_argument("key")
    r.add_argument("-d", "--days", type=int, default=30, help="0 = 转永久")
    r.set_defaults(fn=cmd_renew)

    b = sub.add_parser("bind", help="绑定 HWID")
    b.add_argument("key")
    b.add_argument("hwid")
    b.set_defaults(fn=cmd_bind)

    w = sub.add_parser("limit", help="设置设备上限")
    w.add_argument("key")
    w.add_argument("devices", type=int)
    w.set_defaults(fn=cmd_limit)

    args = p.parse_args()
    args.fn(args)

if __name__ == "__main__":
    main()