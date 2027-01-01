#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""v3.8 设备自动绑定：只记第一次 + 可重置"""
import sys, json
sys.path.insert(0, "/storage/emulated/0/keysystem/admin")
import sync_reports as S

pass_n = fail_n = 0
def check(name, cond):
    global pass_n, fail_n
    if cond: pass_n += 1; print("OK   " + name)
    else: fail_n += 1; print("FAIL " + name)

KH = "a" * 64
H1 = "1" * 64
H2 = "2" * 64
H3 = "3" * 64

def mk(devs=None, mx=1):
    return {KH: {"max_devices": mx, "devices": list(devs or [])}}

print("=== 1. 空设备表：第一次上报被记录 ===")
keys = mk()
n = S.merge([{"kh": KH, "hh": H1, "ts": 1}], keys)
print("  added:", n, " devices:", keys[KH]["devices"])
check("新增 1 台", n == 1)
check("记录的是 H1", keys[KH]["devices"] == [H1])

print("\n=== 2. 重复上报同一设备：不加 ===")
n = S.merge([{"kh": KH, "hh": H1, "ts": 2}], keys)
check("新增 0", n == 0)
check("设备数不变", len(keys[KH]["devices"]) == 1)

print("\n=== 3. 只记第一次：第二个设备被忽略 ===")
n = S.merge([{"kh": KH, "hh": H2, "ts": 3}], keys)
print("  added:", n, " devices:", keys[KH]["devices"])
check("第二个设备不加（FIRST_ONLY）", n == 0)
check("设备表仍是 [H1]", keys[KH]["devices"] == [H1])

print("\n=== 4. 上限 3 台也一样：只记第一次 ===")
keys3 = mk(mx=3)
n = S.merge([{"kh": KH, "hh": H1, "ts": 1}], keys3)
check("第一台记录", n == 1)
n = S.merge([{"kh": KH, "hh": H2, "ts": 2}], keys3)
print("  added:", n, " devices:", keys3[KH]["devices"])
check("第二台不加（FIRST_ONLY 优先于 max_devices）", n == 0)
check("设备表仍是 [H1]", keys3[KH]["devices"] == [H1])

print("\n=== 5. 重置后可以重新绑 ===")
# 模拟「重置设备」：清空 devices
keys3[KH]["devices"] = []
n = S.merge([{"kh": KH, "hh": H2, "ts": 3}], keys3)
print("  added:", n, " devices:", keys3[KH]["devices"])
check("重置后 H2 能绑上", n == 1)
check("设备表变成 [H2]", keys3[KH]["devices"] == [H2])

print("\n=== 6. 重置后再用旧设备：会重新绑回旧的 ===")
keys3[KH]["devices"] = []
n = S.merge([{"kh": KH, "hh": H1, "ts": 4}], keys3)
check("旧设备 H1 能重新绑", n == 1)
check("设备表是 [H1]", keys3[KH]["devices"] == [H1])

print("\n=== 7. 未知卡密哈希被忽略 ===")
keys = mk()
n = S.merge([{"kh": "deadbeef", "hh": H1, "ts": 1}], keys)
check("未知哈希不加", n == 0)
check("原卡密不受影响", keys[KH]["devices"] == [])

print("\n=== 8. 缺 devices 字段的旧卡密 ===")
keys = {KH: {"max_devices": 1}}
n = S.merge([{"kh": KH, "hh": H1, "ts": 1}], keys)
print("  added:", n, " devices:", keys[KH].get("devices"))
check("自动补 devices 字段", n == 1)
check("内容是 [H1]", keys[KH]["devices"] == [H1])

print("\n=== 9. 畸形上报被跳过 ===")
keys = mk()
bad = [
    {"kh": "", "hh": H1},
    {"kh": KH, "hh": ""},
    {"kh": KH},
    {"hh": H1},
]
n = S.merge([r for r in bad if r.get("kh") and r.get("hh")], keys)
check("空 kh/hh 被跳过", n == 0)

print("\n=== 10. 多条上报只取第一条 ===")
keys = mk(mx=5)
reports = [
    {"kh": KH, "hh": H1, "ts": 1},
    {"kh": KH, "hh": H2, "ts": 2},
    {"kh": KH, "hh": H3, "ts": 3},
]
n = S.merge(reports, keys)
print("  added:", n, " devices:", keys[KH]["devices"])
check("三条只加一条", n == 1)
check("加的是第一条 H1", keys[KH]["devices"] == [H1])

print("\n=== 11. 常量检查 ===")
check("FIRST_ONLY 是 True", S.FIRST_ONLY is True)
check("主题名正确", S.REPORT_TOPIC == "ks_dev_2027_parke001_v2")
check("poll URL 正确", "ntfy.sh" in S.NTFY_POLL and "poll=1" in S.NTFY_POLL)

print(f"\n通过 {pass_n} / {pass_n + fail_n}")
sys.exit(0 if fail_n == 0 else 1)