#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Dump the front-row leader (zhen shou) of two game zones side by side, with every input
that feeds its attributes, so the difference can be traced to a source.

Run: python tools/compare-front.py 2 8
"""
import io
import json
import os
import socket
import struct
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CFG = os.path.join(ROOT, "decomp", "cfg")
KEY = b"d30c2c41b808ab97"


def rc4(k, d):
    S = list(range(256)); j = 0
    for i in range(256):
        j = (j + S[i] + k[i % len(k)]) & 0xFF; S[i], S[j] = S[j], S[i]
    i = j = 0
    o = bytearray(len(d))
    for n in range(len(d)):
        i = (i + 1) & 0xFF; j = (j + S[i]) & 0xFF; S[i], S[j] = S[j], S[i]
        o[n] = d[n] ^ S[(S[i] + S[j]) & 0xFF]
    return bytes(o)


def probe(zone):
    s = socket.create_connection(("127.0.0.1", 8081), timeout=60)
    s.settimeout(180)

    def send(t, body="{}"):
        p = rc4(KEY, body.encode())
        s.sendall(struct.pack(">IIHB", 11 + len(p), 1, t, 2) + p)
        lh = b""
        while len(lh) < 4:
            c = s.recv(4 - len(lh))
            if not c:
                return None
            lh += c
        L = struct.unpack(">I", lh)[0]
        r = b""
        while len(r) < L - 4:
            c = s.recv(L - 4 - len(r))
            if not c:
                break
            r += c
        return rc4(KEY, r[7:]).decode("utf-8", "replace")

    send(1, '{"platform":"android","market":"","sdk":"quick","ip":"127.0.0.1",'
            '"texSize":"normal","version":"","clientTime":1}')
    send(1121, json.dumps({"platform": "android", "zone": zone, "id": "10001",
                           "isGuest": False, "deviceId": "cmp", "token": "t"}))
    o = json.loads(send(51, '{"clientTime":1}'))
    s.close()
    return o


def load_cfg(name):
    rows = {}
    p = os.path.join(CFG, name + ".txt")
    if not os.path.exists(p):
        return rows
    for line in io.open(p, encoding="utf-8"):
        line = line.rstrip("\n")
        if not line.strip():
            continue
        i = line.find("\t")
        if i <= 0:
            continue
        try:
            rows[line[:i]] = json.loads(line[i + 1:])
        except ValueError:
            pass
    return rows


MAIN = ("hp", "ap", "mp", "dex", "dp")
SPECIAL = ("hr", "dr", "chr", "crr", "cm", "lianji", "xixue", "zhansha", "podan",
           "tuxi", "hunhou", "huti", "poji", "houjia", "jianding")


def main():
    zones = [int(a) for a in sys.argv[1:]] or [2, 8]
    heroes = load_cfg("heroes")
    equips = load_cfg("equips")
    jl = load_cfg("jingluos")
    jlb = load_cfg("jingluosBiguan")
    forms = load_cfg("formations")
    mar = load_cfg("marriages")
    ch = load_cfg("chenghao")
    strings = json.loads(io.open(os.path.join(CFG, "strings.json"), encoding="utf-8").read())

    out = []
    for zone in zones:
        o = probe(zone)
        slots = o.get("slots") or []
        hs = o.get("heroes") or {}
        # front row is 0-based cell 1 (H-SlotRow)
        tid = slots[1] if len(slots) > 1 else None
        if not tid:
            out.append("区%d: slots 里没有阵首" % zone)
            continue
        h = hs.get(tid) or {}
        name = strings.get((heroes.get(tid) or {}).get("name") or "", "?")
        out.append("")
        out.append("#" * 74)
        out.append("区%d  阵首 = %s (%s)" % (zone, name, tid))
        out.append("#" * 74)

        out.append("  最终属性:")
        out.append("    " + "  ".join("%s=%s" % (k, h.get(k)) for k in MAIN))
        out.append("    " + "  ".join("%s=%s" % (k, h.get(k)) for k in ("hr", "dr", "chr", "crr", "cm")))
        out.append("    特殊: " + "  ".join("%s=%s" % (k, h.get(k)) for k in SPECIAL[5:]))
        out.append("    potentialLevel=%s potentialValue=%s" % (h.get("potentialLevel"), h.get("potentialValue")))

        # base from cfg
        c = heroes.get(tid) or {}
        lv = int(h.get("level") or 1); tp = int(h.get("tpLevel") or 0); pk = int(h.get("potentialLevel") or 0)
        n = lv + tp + pk - 1
        g = c.get("growth") or {}
        base = {k: round(float(c.get(k) or 0) + float(g.get(k) or 0) * n, 1) for k in MAIN}
        out.append("")
        out.append("  基础(cfg base + growth x (lv+tp+peak-1) = %d):" % n)
        out.append("    " + "  ".join("%s=%.0f" % (k, base[k]) for k in MAIN))

        # worn equips
        worn = []
        for eid in (h.get("eids") or []):
            eq = (o.get("equips") or {}).get(eid)
            if eq:
                worn.append(eq)
        out.append("")
        out.append("  装备 %d 件:" % len(worn))
        for eq in worn:
            out.append("    %-8s lv=%-4s tp=%-3s base=%s growth=%s" % (
                eq.get("tid"), eq.get("level"), eq.get("tpLevel"),
                json.dumps(eq.get("base"), ensure_ascii=False)[:60],
                json.dumps(eq.get("growth"), ensure_ascii=False)[:60]))

        # active marriages
        fm = [str(x) for x in (h.get("fmids") or [])]
        out.append("")
        out.append("  激活缘分 %d 条:" % len(fm))
        for mid in fm:
            mc = mar.get(mid) or {}
            out.append("    %-10s type=%-9s benefit=%s skillBonus=%s" % (
                mid, mc.get("type"),
                json.dumps(mc.get("benefit"), ensure_ascii=False)[:70],
                mc.get("skillBonus")))

        # formation front bonus
        fid = o.get("currentFid")
        f = (o.get("formations") or {}).get(fid) or {}
        fc = forms.get(f.get("tid") or "")
        out.append("")
        out.append("  阵法: fid=%s tid=%s level=%s" % (fid, f.get("tid"), f.get("level")))
        if f:
            out.append("    front=%s middle=%s back=%s" % (
                json.dumps(f.get("front"), ensure_ascii=False),
                json.dumps(f.get("middle"), ensure_ascii=False),
                json.dumps(f.get("back"), ensure_ascii=False)))

        # jingluo
        out.append("")
        out.append("  经脉 普通 %d / 特殊 %d:" % (len(h.get("jingluos") or []), len(h.get("jingluos_biguan") or [])))
        for e in (h.get("jingluos") or []):
            out.append("    普通 %-10s lv=%-3s %s" % (e.get("tid"), e.get("level"), json.dumps(e.get("benefit"), ensure_ascii=False)))
        for e in (h.get("jingluos_biguan") or []):
            out.append("    特殊 %-10s lv=%-3s %s" % (e.get("tid"), e.get("level"), json.dumps(e.get("benefit"), ensure_ascii=False)))

        # biguan / rendu / awake
        bg = h.get("biguan") or {}
        out.append("")
        out.append("  闭关: stage=%s level=%s exp=%s" % (bg.get("stage"), bg.get("level"), bg.get("exp")))
        out.append("    attrs=%s" % json.dumps(bg.get("attrs"), ensure_ascii=False)[:300])
        out.append("  内修: %s" % json.dumps(h.get("rendu"), ensure_ascii=False)[:140])
        out.append("  觉醒: %s" % json.dumps(h.get("awake"), ensure_ascii=False)[:140])

        # soul stones worn
        worn_st = [s for s in (o.get("soulStones") or {}).values() if s.get("hid") == tid]
        out.append("")
        out.append("  魂石 %d 颗:" % len(worn_st))
        for s in worn_st:
            out.append("    %-8s %s" % (s.get("tid"), json.dumps(s.get("mainAttr"), ensure_ascii=False)[:180]))

        # titles (front row bucket)
        ce = (o.get("chenghao") or {}).get("entries") or {}
        active = [e for e in ce.values() if int(e.get("level") or 0) > 0]
        front = []
        for e in active:
            for pr in (e.get("props") or []):
                if pr.get("attrPosition") == "front" and pr.get("attrVal"):
                    front.append("%s %s+%s" % (e.get("tid"), pr.get("attrName"), pr.get("attrVal")))
        out.append("")
        out.append("  称号: 激活 %d 条，阵首(front)加成 %d 项" % (len(active), len(front)))
        out.append("    " + "; ".join(front[:12]))

        # heroine + xiulian
        out.append("")
        out.append("  侠女: currentHeroine=%s" % o.get("currentHeroine"))
        out.append("  修炼状态: %s" % json.dumps(h.get("xiulian_status"), ensure_ascii=False)[:260])

    txt = "\n".join(out)
    io.open(os.path.join(ROOT, "notes", "front-cmp.txt"), "w", encoding="utf-8").write(txt)
    print(txt)


if __name__ == "__main__":
    main()
