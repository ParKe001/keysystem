#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
设备上报同步（v3.8）

客户端绑定时 POST 到 ntfy 主题，本脚本拉取并合并进 keys.json。
只记第一次使用：一张卡密只绑第一个上报的设备，后续上报一律忽略。
管理员可在面板/CLI 里「重置设备」来清掉重新绑。

在 GitHub Action 里定时跑（每 5 分钟），也可手动跑：
  python3 admin/sync_reports.py
"""
import os
import sys
import json
import time
import urllib.request
import urllib.error

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import keyadmin as K

REPORT_TOPIC = "ks_dev_2027_parke001_v2"
NTFY_POLL = "https://ntfy.sh/%s/json?poll=1" % REPORT_TOPIC

# 只记第一次：一张卡密只允许自动绑一个设备
FIRST_ONLY = True


def fetch_reports():
    """拉取 ntfy 消息，返回 [{kh, hh, ts}, ...]"""
    try:
        r = urllib.request.Request(NTFY_POLL, headers={"User-Agent": "KeySystem-Sync/3.8"})
        with urllib.request.urlopen(r, timeout=25) as x:
            body = x.read().decode("utf-8", "replace")
    except Exception as e:
        print("[!] 拉取失败: %s" % e)
        return []

    out = []
    for line in body.splitlines():
        line = line.strip()
        if not line:
            continue
        try:
            obj = json.loads(line)
        except Exception:
            continue
        if obj.get("event") != "message":
            continue
        msg = obj.get("message")
        if not msg:
            continue
        try:
            payload = json.loads(msg)
        except Exception:
            continue
        if not isinstance(payload, dict):
            continue
        kh = payload.get("kh")
        hh = payload.get("hh")
        if not kh or not hh:
            continue
        # v3.10：优先用 ntfy 服务器时间，避免客户端时钟不准
        ts = int(obj.get("time") or payload.get("ts") or 0)
        out.append({"kh": str(kh), "hh": str(hh), "ts": ts})
    return out


def merge(reports, keys):
    """合并上报进 keys，返回新增数量"""
    added = 0
    for r in reports:
        kh, hh = r["kh"], r["hh"]
        v = keys.get(kh)
        if not isinstance(v, dict):
            continue

        # v3.10：忽略重置之前的旧上报
        reset_at = int(v.get("devResetAt") or 0)
        if reset_at and r.get("ts", 0) < reset_at:
            continue

        devs = v.get("devices")
        if not isinstance(devs, list):
            devs = []

        if hh in devs:
            continue

        mx = int(v.get("max_devices") or 1)
        if mx < 1:
            mx = 1

        if FIRST_ONLY and len(devs) >= 1:
            # 只记第一次使用 —— 已经有设备就不再自动加
            continue

        if len(devs) >= mx:
            continue

        devs.append(hh)
        v["devices"] = devs
        added += 1
    return added


def main():
    print("[*] 拉取 %s" % NTFY_POLL)
    reports = fetch_reports()
    print("[*] 收到 %d 条上报" % len(reports))

    if not reports:
        print("[i] 没有上报，结束")
        return 0

    data, sha = K.load_remote()
    keys = data.get("keys", {})

    added = merge(reports, keys)
    print("[*] 新增 %d 台设备" % added)

    if added == 0:
        print("[i] 无需变更")
        return 0

    K.save_remote(data, sha, "auto-bind: +%d device(s)" % added)

    # 打印结果
    for kh, v in keys.items():
        devs = v.get("devices") or []
        if devs:
            print("  %s.. -> %d/%s 台" % (kh[:16], len(devs), v.get("max_devices", 1)))
    return 0


if __name__ == "__main__":
    sys.exit(main())