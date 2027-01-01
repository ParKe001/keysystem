#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
KeySystem Admin CLI  v3.0.0  ·  Anti-HTTP-Spy

卡密库里存的是 sha256(KEY .. keySalt)，不是明文卡密。
响应里的 keys 对象整体 XOR 加密后转 hex，抓包只能看到乱码。

用法:
  python3 keyadmin.py init
  python3 keyadmin.py gen -n 10 -d 30 -p premium
  python3 keyadmin.py list
  python3 keyadmin.py info <KEY>
  python3 keyadmin.py ban <KEY>
  python3 keyadmin.py unban <KEY>
  python3 keyadmin.py del <KEY>
  python3 keyadmin.py renew <KEY> -d 30
  python3 keyadmin.py limit <KEY> <N>
  python3 keyadmin.py bind <KEY> <HWID>
  python3 keyadmin.py unbind <KEY>
  python3 keyadmin.py migrate           # 把旧版明文库升级到 v3
  python3 keyadmin.py export            # 导出明文卡密清单（仅本地）
"""

import os
import sys
import json
import time
import base64
import random
import hashlib
import argparse
import urllib.request
import urllib.error

# ============================  配置  ================================
OWNER   = "ParKe001"
REPO    = "keysystem"
BRANCH  = "main"
PATH    = "keys.json"

SIG_SALT  = "kS7xQ2mV9pLzR4tB"   # 与 client 一致
KEY_SALT  = "vN8mK3pQxZ2wLrT6"   # 与 client 一致
HWID_SALT = "hR4tY9uI0oP7aS3d"   # 与 client 一致
ENC_SALT  = "eW5xQ1zC6vB8nM4k"   # 与 client 一致

TOKEN = os.environ.get("GITHUB_TOKEN", "")
API = "https://api.github.com"
ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"

# ============================  哈希  ================================

def normalize_key(k):
    return "".join(str(k).split()).upper()

def key_hash(k):
    return hashlib.sha256((normalize_key(k) + KEY_SALT).encode()).hexdigest()

def hwid_hash(h):
    return hashlib.sha256((str(h).lower() + HWID_SALT).encode()).hexdigest()

# ============================  签名  ================================
MASK = 0xFFFFFFFF

def mul32(a, b):
    a1, a2 = a & 0xFFFF, (a >> 16) & 0xFFFF
    b1, b2 = b & 0xFFFF, (b >> 16) & 0xFFFF
    low = a1 * b1
    mid = ((a1 * b2) & 0xFFFF) + ((a2 * b1) & 0xFFFF)
    mid &= 0xFFFF
    return (low + mid * 65536) & MASK

def fnv1a32(s):
    h = 2166136261
    for b in s:
        h ^= b
        h = mul32(h, 16777619)
    return h

def build_manifest(keys):
    lines = []
    for k in sorted(keys):
        v = keys.get(k) or {}
        devs = v.get("devices") or []
        dev_str = ",".join(sorted(str(d) for d in devs)) if devs else ""
        lines.append("|".join([
            str(k),
            str(v.get("plan", "basic")),
            str(int(v.get("expires", 0) or 0)),
            str(v.get("hwidHash", "") or ""),
            "true" if v.get("banned") else "false",
            str(int(v.get("max_devices", 1) or 1)),
            dev_str,
        ]))
    return "\n".join(lines)

def sign_manifest(manifest):
    m = manifest.encode("utf-8")
    return "%08x%08x" % (
        fnv1a32(SIG_SALT.encode() + m),
        fnv1a32(m + SIG_SALT.encode()),
    )

# ============================  响应加密  ============================

def keystream(salt: str, n: int) -> bytes:
    s = salt.encode()
    kl = len(s)
    out = bytearray(n)
    for i in range(n):
        a = s[i % kl]
        b = s[(i * 7 + 3) % kl]
        out[i] = (a * 31 + b * 17 + i * 13 + (i >> 3)) & 0xFF
    return bytes(out)

def encrypt_blob(text: str) -> str:
    raw = text.encode("utf-8")
    ks = keystream(ENC_SALT, len(raw))
    return bytes(b ^ k for b, k in zip(raw, ks)).hex()

def decrypt_blob(hexstr: str) -> str:
    raw = bytes.fromhex(hexstr)
    ks = keystream(ENC_SALT, len(raw))
    return bytes(b ^ k for b, k in zip(raw, ks)).decode("utf-8")

# ============================  GitHub  ==============================

def die(msg):
    print("[!] " + str(msg), file=sys.stderr)
    sys.exit(1)

def api(method, path, body=None, tries=4):
    if not TOKEN:
        die("GITHUB_TOKEN 未设置。 export GITHUB_TOKEN=ghp_xxx")
    data = json.dumps(body).encode() if body is not None else None

    for attempt in range(tries):
        try:
            req = urllib.request.Request(API + path, data=data, method=method)
            req.add_header("Authorization", "token " + TOKEN)
            req.add_header("Accept", "application/vnd.github+json")
            req.add_header("Content-Type", "application/json")
            req.add_header("User-Agent", "KeySystem-Admin/3.0")
            with urllib.request.urlopen(req, timeout=30) as r:
                raw = r.read().decode()
                return json.loads(raw) if raw else {}
        except urllib.error.HTTPError as e:
            detail = e.read().decode()[:300]
            if e.code == 404:
                return {"__404": True}
            die("HTTP %s %s -> %s" % (e.code, path, detail))
        except Exception as e:
            if attempt == tries - 1:
                die("网络失败: " + str(e))
            time.sleep(3)

def load_remote():
    """返回 (data, sha)；不存在则 (None, None)"""
    r = api("GET", "/repos/%s/%s/contents/%s?ref=%s" % (OWNER, REPO, PATH, BRANCH))
    if r.get("__404"):
        return None, None
    content = base64.b64decode(r["content"]).decode("utf-8")
    data = json.loads(content)

    # v3：keysEnc 是加密串，解开得到 keys
    if "keysEnc" in data and data["keysEnc"]:
        data["keys"] = json.loads(decrypt_blob(data["keysEnc"]))
    elif "keys" not in data:
        data["keys"] = {}

    return data, r["sha"]

def save_remote(data, sha, message):
    keys = data.get("keys", {})

    data["version"] = 3
    data["updated"] = int(time.time())
    data["sig"] = sign_manifest(build_manifest(keys))

    # keys 加密后写入 keysEnc，明文 keys 字段删掉
    data.pop("keys", None)
    data["keysEnc"] = encrypt_blob(json.dumps(keys, ensure_ascii=False, sort_keys=True))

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
    rng = random.SystemRandom()
    return "-".join("".join(rng.choice(ALPHABET) for _ in range(size)) for _ in range(groups))

def new_entry(plan, days, max_devices=1, hwid_hash_val=""):
    expires = 0 if days <= 0 else int(time.time()) + days * 86400
    return {
        "plan": plan,
        "expires": expires,
        "hwidHash": hwid_hash_val,
        "banned": False,
        "max_devices": max_devices,
        "created": int(time.time()),
    }

def resolve_hash(keys, token):
    """用户可能给明文 key 或 hash 前缀；返回完整的 hash 键"""
    t = token.strip()
    if t in keys:
        return t
    kh = key_hash(t)
    if kh in keys:
        return kh
    low = t.lower()
    for k in keys:
        if k.startswith(low) and len(low) >= 8:
            return k
    return None

# ============================  子命令  ==============================

def cmd_init(args):
    data = {"version": 3, "updated": int(time.time()), "sig": "", "keysEnc": "", "keys": {}}
    save_remote(data, None if args.force else None, "init: keys.json v3")
    print("[+] keys.json 已初始化为 v3 空库")

def cmd_gen(args):
    data, sha = load_remote()
    if data is None:
        data = {"version": 3, "keys": {}}
        sha = None

    keys = data.setdefault("keys", {})
    made = []

    for _ in range(args.count):
        while True:
            k = make_key()
            kh = key_hash(k)
            if kh not in keys:
                break
        keys[kh] = new_entry(args.plan, args.days, args.devices,
                             hwid_hash(args.hwid) if args.hwid else "")
        made.append(k)

    save_remote(data, sha, "gen: +%d keys (%s / %dd)" % (args.count, args.plan, args.days))

    print("\n" + "=" * 46)
    print("  新生成的卡密 (%d 张 | %s | %s)" % (
        len(made), args.plan,
        ("%d 天" % args.days) if args.days > 0 else "永久"))
    print("=" * 46)
    for k in made:
        print("  " + k)
    print("=" * 46)
    print("  ⚠ 只显示这一次，库里只存哈希\n")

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
    print("%-18s %-10s %-8s %-8s %-6s %s" % ("HASH", "PLAN", "剩余", "状态", "设备", "HWID"))
    print("-" * 74)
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
        hh = (v.get("hwidHash") or "")[:10] or "-"
        print("%-18s %-10s %-8s %-8s %-6s %s" % (
            k[:16] + "..", v.get("plan", "basic"), left, state,
            v.get("max_devices", 1), hh))
    print("-" * 74)
    print("总计 %d 张" % len(keys))

def cmd_info(args):
    data, _ = load_remote()
    keys = data.get("keys", {})
    kh = resolve_hash(keys, args.key)
    if not kh:
        die("找不到卡密（库里只有哈希，需提供完整卡密或哈希前缀）")
    v = keys[kh]
    exp = int(v.get("expires", 0) or 0)
    print(json.dumps({
        "hash": kh,
        "plan": v.get("plan"),
        "banned": bool(v.get("banned")),
        "hwidHash": v.get("hwidHash") or "",
        "max_devices": v.get("max_devices", 1),
        "devices": v.get("devices") or [],
        "created": time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(v.get("created", 0))),
        "expires": "永久" if exp == 0 else time.strftime(
            "%Y-%m-%d %H:%M:%S", time.localtime(exp)),
    }, ensure_ascii=False, indent=2))

def cmd_devices(args):
    """列出某张卡密绑定的所有设备"""
    data, _ = load_remote()
    keys = data.get("keys", {})
    kh = resolve_hash(keys, args.key)
    if not kh:
        die("找不到卡密")
    v = keys[kh]
    devs = v.get("devices") or []
    print("卡密哈希: %s" % kh)
    print("套餐    : %s" % v.get("plan", "basic"))
    print("上限    : %d 台" % int(v.get("max_devices", 1) or 1))
    print("已绑    : %d 台" % len(devs))
    if not devs:
        print("\n(没有设备)")
        return
    print("\n%-4s %-66s" % ("#", "HWID HASH"))
    print("-" * 74)
    for i, d in enumerate(devs, 1):
        print("%-4d %s" % (i, d))

def cmd_adddev(args):
    """手动给卡密添加一个设备（输入 HWID 或 HWID 哈希）"""
    data, sha = load_remote()
    keys = data["keys"]
    kh = resolve_hash(keys, args.key)
    if not kh:
        die("找不到卡密")
    v = keys[kh]

    devs = list(v.get("devices") or [])
    raw = args.hwid.strip()
    # 64 位 hex 视为已经是哈希，否则当作原始 HWID 去哈希
    if len(raw) == 64 and all(c in "0123456789abcdef" for c in raw.lower()):
        hh = raw.lower()
    else:
        hh = hwid_hash(raw)

    if hh in devs:
        print("[i] 这个设备已经在列表里了")
        return
    devs.append(hh)
    v["devices"] = devs
    save_remote(data, sha, "adddev: %s +1" % kh[:16])
    print("[+] 已添加设备 %s" % hh[:16] + "..")

def cmd_deldev(args):
    """从卡密里删掉一个设备（按序号或哈希前缀）"""
    data, sha = load_remote()
    keys = data["keys"]
    kh = resolve_hash(keys, args.key)
    if not kh:
        die("找不到卡密")
    v = keys[kh]
    devs = list(v.get("devices") or [])
    if not devs:
        die("这张卡密没有绑定设备")

    target = args.device.strip()
    idx = None

    # 纯数字 → 序号
    if target.isdigit():
        n = int(target)
        if 1 <= n <= len(devs):
            idx = n - 1
    else:
        low = target.lower()
        for i, d in enumerate(devs):
            if d.startswith(low):
                idx = i
                break

    if idx is None:
        die("找不到这个设备：%s" % target)

    removed = devs.pop(idx)
    v["devices"] = devs
    save_remote(data, sha, "deldev: %s -1" % kh[:16])
    print("[+] 已移除设备 %s" % removed[:16] + "..")

def cmd_cleardev(args):
    """清空某张卡密的所有设备（换机用）"""
    data, sha = load_remote()
    keys = data["keys"]
    kh = resolve_hash(keys, args.key)
    if not kh:
        die("找不到卡密")
    v = keys[kh]
    n = len(v.get("devices") or [])
    v["devices"] = []
    # v3.10：记下重置时间，客户端仲裁时忽略这之前的旧上报
    v["devResetAt"] = int(time.time())
    save_remote(data, sha, "cleardev: %s" % kh[:16])
    print("[+] 已清空 %d 台设备" % n)
    print("[+] 重置时间 %d（旧上报会被忽略）" % v["devResetAt"])

def cmd_mydevices(args):
    """列出所有卡密的设备绑定情况"""
    data, _ = load_remote()
    keys = data.get("keys", {})
    if not keys:
        print("[i] 卡密库是空的")
        return

    print("%-18s %-10s %-8s %s" % ("HASH", "PLAN", "设备", "设备哈希"))
    print("-" * 78)
    for kh in sorted(keys):
        v = keys[kh]
        devs = v.get("devices") or []
        mx = int(v.get("max_devices", 1) or 1)
        if not devs:
            print("%-18s %-10s %-8s %s" % (kh[:16] + "..", v.get("plan", "basic"),
                                           "0/%d" % mx, "—"))
        else:
            first = devs[0][:16] + ".."
            print("%-18s %-10s %-8s %s" % (kh[:16] + "..", v.get("plan", "basic"),
                                           "%d/%d" % (len(devs), mx), first))
            for d in devs[1:]:
                print("%-18s %-10s %-8s %s" % ("", "", "", d[:16] + ".."))

def _mutate(args, fn, msg_fmt):
    data, sha = load_remote()
    keys = data["keys"]
    kh = resolve_hash(keys, args.key)
    if not kh:
        die("找不到卡密")
    fn(keys[kh])
    save_remote(data, sha, msg_fmt % kh[:16])

def cmd_ban(args):
    _mutate(args, lambda v: v.__setitem__("banned", True), "ban: %s")
    print("[+] 已封禁")

def cmd_unban(args):
    _mutate(args, lambda v: v.__setitem__("banned", False), "unban: %s")
    print("[+] 已解封")

def cmd_del(args):
    data, sha = load_remote()
    keys = data["keys"]
    kh = resolve_hash(keys, args.key)
    if not kh:
        die("找不到卡密")
    del keys[kh]
    save_remote(data, sha, "del: " + kh[:16])
    print("[+] 已删除")

def cmd_renew(args):
    def fn(v):
        if args.days <= 0:
            v["expires"] = 0
        else:
            base = max(int(time.time()), int(v.get("expires", 0) or 0))
            v["expires"] = base + args.days * 86400
    _mutate(args, fn, "renew: %s")
    print("[+] 已续期")

def cmd_limit(args):
    _mutate(args, lambda v: v.__setitem__("max_devices", max(1, args.devices)), "limit: %s")
    print("[+] 设备上限设为 %d" % args.devices)

def cmd_bind(args):
    _mutate(args, lambda v: v.__setitem__("hwidHash", hwid_hash(args.hwid)), "bind: %s")
    print("[+] 已绑定 HWID（存哈希）")

def cmd_unbind(args):
    _mutate(args, lambda v: v.__setitem__("hwidHash", ""), "unbind: %s")
    print("[+] 已解绑 HWID")

def cmd_migrate(args):
    """把旧版明文 keys 库升级成 v3 哈希库"""
    data, sha = load_remote()
    if not data:
        die("keys.json 不存在")
    if data.get("version") == 3 and data.get("keysEnc"):
        print("[i] 已经是 v3 了")
        return

    old = data.get("keys", {})
    if not old:
        die("旧库里没有卡密")

    new_keys = {}
    print("\n迁移 %d 条：" % len(old))
    for k, v in old.items():
        kh = key_hash(k)
        entry = dict(v)
        # 旧字段 hwid → hwidHash
        hw = entry.pop("hwid", "") or ""
        entry["hwidHash"] = hwid_hash(hw) if hw else ""
        new_keys[kh] = entry
        print("  %-24s -> %s" % (k, kh[:16] + ".."))

    data["keys"] = new_keys
    save_remote(data, sha, "migrate: plaintext -> hashed (%d keys)" % len(old))
    print("\n[+] 迁移完成。旧明文卡密仍可用，客户端会本地哈希后匹配。")

def cmd_export(args):
    """导出明文卡密清单 —— 只对本地记录有效，库里无法反推"""
    print("""
[!] 卡密库里只存哈希，无法反推明文卡密。

要导出明文清单，请从生成时保存的文件里读：
  - keys_issued.txt
  - 或 gen 命令的 -o 输出文件

如果两份都没有，那些卡密就永久找不回了 —— 只能重新生成。
""")

# ============================  入口  ================================

def main():
    p = argparse.ArgumentParser(
        description="KeySystem v3 无服务器卡密管理端（哈希存储 + 加密响应）",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=__doc__)
    sub = p.add_subparsers(dest="cmd", required=True)

    i = sub.add_parser("init", help="初始化 keys.json")
    i.add_argument("--force", action="store_true")
    i.set_defaults(fn=cmd_init)

    g = sub.add_parser("gen", help="批量生成卡密")
    g.add_argument("-n", "--count", type=int, default=1)
    g.add_argument("-d", "--days", type=int, default=30, help="0 = 永久")
    g.add_argument("-p", "--plan", default="basic")
    g.add_argument("-H", "--hwid", default="")
    g.add_argument("-D", "--devices", type=int, default=1)
    g.add_argument("-o", "--out", default="")
    g.set_defaults(fn=cmd_gen)

    sub.add_parser("list", help="列出所有卡密").set_defaults(fn=cmd_list)

    inf = sub.add_parser("info", help="查看单张卡密详情")
    inf.add_argument("key")
    inf.set_defaults(fn=cmd_info)

    for name, fn in (("ban", cmd_ban), ("unban", cmd_unban),
                     ("del", cmd_del), ("unbind", cmd_unbind)):
        s = sub.add_parser(name, help=name + " 卡密")
        s.add_argument("key")
        s.set_defaults(fn=fn)

    r = sub.add_parser("renew", help="续期")
    r.add_argument("key")
    r.add_argument("-d", "--days", type=int, default=30, help="0 = 转永久")
    r.set_defaults(fn=cmd_renew)

    l = sub.add_parser("limit", help="设置设备上限")
    l.add_argument("key")
    l.add_argument("devices", type=int)
    l.set_defaults(fn=cmd_limit)

    b = sub.add_parser("bind", help="绑定 HWID")
    b.add_argument("key")
    b.add_argument("hwid")
    b.set_defaults(fn=cmd_bind)

    dv = sub.add_parser("devices", help="查看某张卡密的设备列表")
    dv.add_argument("key")
    dv.set_defaults(fn=cmd_devices)

    ad = sub.add_parser("adddev", help="给卡密添加一个设备")
    ad.add_argument("key")
    ad.add_argument("hwid", help="HWID 或 64 位 HWID 哈希")
    ad.set_defaults(fn=cmd_adddev)

    dd = sub.add_parser("deldev", help="删除卡密的一个设备")
    dd.add_argument("key")
    dd.add_argument("device", help="序号（从 1 开始）或哈希前缀")
    dd.set_defaults(fn=cmd_deldev)

    cd = sub.add_parser("cleardev", help="清空卡密的所有设备")
    cd.add_argument("key")
    cd.set_defaults(fn=cmd_cleardev)

    sub.add_parser("mydevices", help="所有卡密的设备绑定情况").set_defaults(fn=cmd_mydevices)

    sub.add_parser("migrate", help="旧明文库 → v3 哈希库").set_defaults(fn=cmd_migrate)
    sub.add_parser("export", help="说明：明文无法反推").set_defaults(fn=cmd_export)

    args = p.parse_args()
    args.fn(args)

if __name__ == "__main__":
    main()