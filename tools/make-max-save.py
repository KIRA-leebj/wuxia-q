#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Build server/state.template.json - the "everything maxed" starting save.

A new game zone (state.zN.json) is created from this template instead of being a
copy of state.json, so a new character starts fully geared:

  * every hero: level 220, tp 22, talent skill 6, training (xiulian) at the cap
  * soul stones: 10 atkSoul ("wu hun") + 10 defSoul ("yu hun"), 8 attributes each
  * every skill at level 6
  * every equip at level 213 / tp 20
  * every heroine at max level / tp 4, every heroine equip at max level
  * every formation at level 10
  * a deployed line-up, so arena / ladder actually sees the character

Run:  python tools/make-max-save.py
"""
import io
import json
import os
import random

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CFG = os.path.join(ROOT, "decomp", "cfg")
OUT = os.path.join(ROOT, "server", "state.template.json")

HERO_LEVEL = 220
HERO_TP = 22
TALENT_LV = 6
SKILL_LV = 6
SKILL_COPIES = 2   # every skill comes as two copies
# SA920 (yin-yang da bei jue) and SA924 (da bei jue yao) are unobtainable in the real game and their
# cfg data breaks the client's skill panel, so a new save must never be given them.
# The rest are enemy-only rows: nothing outside skills.txt/enemies.txt refers to them, the client has
# no icon art for the SA9xx group, and a player can never obtain them in the real game. Handing them
# out puts duplicates in the bag whose cards fall back to a baked hero portrait (e.g. SA916 vs the
# player-facing SA539 "tian xia gui yi gong").
SKILL_EXCLUDE = ("SA920", "SA924", "SA607", "SA903", "SA909", "SA911", "SA912", "SA913", "SA914", "SA915", "SA916", "SA921")
KOJUE_COPIES = 7   # every koujue (formula) comes as seven copies
GEM_COPIES = 7     # every gem (22 kinds x 11 levels) comes as seven copies
EQUIP_LV = 213
EQUIP_TP = 20
HEROINE_TP = 4
FORMATION_LV = 10
STONE_EACH = 10
ITEM_STOCK = 9999
PILL_NINGQI = 270   # ning qi dan per hero
PILL_ZHUYAN = 3     # zhu yan dan per hero

# training ground (xiulian) at the cap, copied from a fully trained hero
XST_MAX = {
    "hp": 100000, "ap": 42000, "mp": 60000, "dex": 42000, "dp": 40000,
    "hr": 2000, "dr": 2000, "chr": 2000, "crr": 2000, "cm": 2000,
    "skill_add_rate": 170, "skill_add_ap": 170,
    "absorb_add_rate": 170, "absorb_add_dp": 170,
    "absorb_del_rate": 170, "absorb_del_dp": 170,
    "used_shengwang": 0, "success_chance": 1,
}


def load_cfg(name):
    """cfg tables are one 'key<TAB>json' row per line."""
    rows = {}
    path = os.path.join(CFG, name + ".txt")
    if not os.path.exists(path):
        return rows
    for line in io.open(path, encoding="utf-8"):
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


def main():
    rng = random.Random(20261210)
    heroes = load_cfg("heroes")
    skills = load_cfg("skills")
    equips = load_cfg("equips")
    stones = load_cfg("soulstones")
    stone_attrs = load_cfg("soulstoneattrs")
    heroines = load_cfg("heroines")
    hn_equips = load_cfg("heroineEquips")
    formations = load_cfg("formations")

    # ---- heroes: the main hero plus every other playable one -------------------------------
    main_hero = "HA002" if "HA002" in heroes else sorted(heroes)[0]
    others = sorted(t for t in heroes if t != main_hero)

    hlv, htp, tlv, tfa, xst = {}, {}, {}, {}, {}
    for t in [main_hero] + others:
        hlv[t] = HERO_LEVEL
        htp[t] = HERO_TP
        tlv[t] = TALENT_LV
        tfa[t] = {"type": "hp", "num": 12000}
        xst[t] = dict(XST_MAX)

    # ---- equips: every cfg equip, maxed ----------------------------------------------------
    eq_rows = []
    for n, tid in enumerate(sorted(equips), start=1):
        c = equips[tid]
        ma = c.get("mainAttr") or {}
        mt = ma.get("type") or "ap"
        lo, hi = float(ma.get("initMin") or 10), float(ma.get("initMax") or 20)
        glo, ghi = float(ma.get("upgradeMin") or 1), float(ma.get("upgradeMax") or 1.5)
        eq_rows.append({
            "id": "E%d" % n,
            "tid": tid,
            "value": int(c.get("value") or 100),
            "ben": json.dumps(c.get("benefit") or {}, ensure_ascii=False, separators=(",", ":")),
            "attr": int(round(hi)),
            "grow": round(ghi, 2),
            "mt": mt,
            "lv": EQUIP_LV,
            "tp": EQUIP_TP,
        })
        assert lo <= hi and glo <= ghi

    # ---- skills: every cfg skill at level 6, TWO copies each, none worn --------------------
    # two copies per skill is what the live save carries, and the client lists duplicates
    # separately (the skill screen shows "198/99" style counts)
    sk_rows = []
    for n, tid in enumerate(sorted(t for t in skills if t not in SKILL_EXCLUDE), start=1):
        for _ in range(SKILL_COPIES):
            sk_rows.append({"id": "s%d" % (len(sk_rows) + 1), "tid": tid, "level": SKILL_LV})

    # ---- soul stones: 10 atkSoul (wu hun) + 10 defSoul (yu hun) ----------------------------
    by_type = {}
    for tid, c in stone_attrs.items():
        st = c.get("soulType")
        if st:
            by_type.setdefault(st, []).append((tid, c))

    ss_rows = []
    osid = 0
    for soul_tid in sorted(stones):
        sub = stones[soul_tid].get("subtype") or "atkSoul"
        pool = by_type.get(sub) or []
        if not pool:
            continue
        for _ in range(STONE_EACH):
            osid += 1
            attrs = []
            for tid, c in rng.sample(pool, min(8, len(pool))):
                lo = float(c.get("attrMin") or 0)
                hi = float(c.get("attrMax") or 1)
                v = lo + (hi - lo) * rng.uniform(0.55, 1.0)
                if (c.get("attrType") or "value") == "value":
                    v = max(1, int(round(v)))
                else:
                    v = max(0.001, round(v, 3))
                attrs.append({"t": tid, "v": v})
            ss_rows.append({"id": "OS%d" % osid, "tid": soul_tid, "hid": "", "at": attrs})

    # ---- heroines: every one at max level / tp 4 -------------------------------------------
    hn_lv_cfg = load_cfg("heroineLevelup")
    hn_max_level = len(hn_lv_cfg.get("exp") or []) or 50

    xn = {}
    for tid in sorted(heroines):
        xn[tid] = {"level": hn_max_level, "tpLevel": HEROINE_TP, "exp": 0,
                   "charm": 0, "friendLevel": 0, "friendExp": 0}

    # ---- heroine equips: every piece at max level, spread over the heroines ----------------
    hn_eq_up = load_cfg("heroineEquipsLevelup").get("equipsLevelup") or []
    hn_eq_max = len(hn_eq_up) if isinstance(hn_eq_up, list) else (max(hn_eq_up) if hn_eq_up else 30)

    hn_ids = sorted(heroines)
    xneq = []
    for n, tid in enumerate(sorted(hn_equips)):
        owner = hn_ids[n % len(hn_ids)] if hn_ids else ""
        xneq.append({"id": "x%d" % (900 + n), "tid": tid, "level": hn_eq_max,
                     "exp": 0, "hid": owner, "slot": n % 3})

    # ---- formations: every cfg formation at level 10 ---------------------------------------
    f_rows = []
    for n, tid in enumerate(sorted(formations)):
        f_rows.append({"id": "F%d" % (900 + n), "tid": tid, "level": FORMATION_LV})

    # ---- per-hero pills: <hero>ning qi dan x270 and <hero>zhu yan dan x3 --------------------
    # Both pills exist as one item per hero, but the cfg carries no hero field and the pill name
    # is often an abbreviation of the hero name ("dong fang zhu yan dan" for a hero that is not
    # literally called "dong fang"), so matching pill name to hero name silently drops entries.
    # Instead take EVERY item whose display name ends with the pill suffix.
    strings = {}
    sp = os.path.join(CFG, "strings.json")
    if os.path.exists(sp):
        try:
            strings = json.loads(io.open(sp, encoding="utf-8").read())
        except ValueError:
            strings = {}
    hero_pills = {}
    for tid, c in load_cfg("items").items():
        nm = strings.get(c.get("name") or "")
        if not isinstance(nm, str):
            continue
        if nm.endswith("凝气丹") and len(nm) > 3:
            hero_pills[tid] = PILL_NINGQI
        elif nm.endswith("驻颜丹") and len(nm) > 3:
            hero_pills[tid] = PILL_ZHUYAN

    # ---- koujue (formulas): every one of them, seven copies each ---------------------------
    # koujues is the bag (tid -> how many copies), kjs is the seven wear slots of the line-up
    # (null = empty). Levels live in kjl and are not seeded, so every formula starts at level 1
    # with seven copies available to feed into rpcUpgradeKoujue.
    koujues = {}
    for tid in load_cfg("koujue"):
        koujues[tid] = KOJUE_COPIES

    # ---- titles: every chenghao entry at its top level --------------------------------------
    # the server caps a title at len(cfg.levelExp) (server2.ps1: "while ($lv -lt $levExp.Count)"),
    # and the panel scales attrVal by (level - 1), so this is what "title fully maxed" means
    ch = {}
    for tid, c in load_cfg("chenghao").items():
        ch[tid] = {"level": len(c.get("levelExp") or []), "exp": 0}

    # ---- deployed line-up: the arena model reads slots -------------------------------------
    line_up = ([main_hero] + others)[:7]

    # ---- bags: a generous stock of everything the live save has keys for -------------------
    live = os.path.join(ROOT, "server", "state.json")
    item_keys = []
    if os.path.exists(live):
        try:
            lo = json.loads(io.open(live, encoding="utf-8").read())
            item_keys = sorted((lo.get("items") or {}).keys())
        except ValueError:
            pass
    for extra in ("ID003", "ID004", "ID081", "ID1315", "ID1317", "ID1319", "ID237", "ID238", "ID181"):
        if extra not in item_keys:
            item_keys.append(extra)
    items = {k: ITEM_STOCK for k in item_keys}
    for tid, n in hero_pills.items():
        items[tid] = n

    # every gem in the cfg (22 bonus kinds x 11 levels = 242), seven copies each
    gems = {}
    for tid in (load_cfg("gems").get("gems") or {}):
        gems[tid] = GEM_COPIES

    state = {
        "hero": main_hero,
        "heroLevel": HERO_LEVEL,
        "heroExp": 0,
        "level": 71,
        "exp": 0,
        "coins": 1000000000,
        "credits": 10000000,
        "vipLevel": 26,
        "nextEquipId": len(eq_rows) + 1,
        "fights": 0,
        "levels": [],
        "xheroes": others,
        "hlv": hlv,
        "hexp": {t: 0 for t in hlv},
        "htp": htp,
        "tlv": tlv,
        "tfa": tfa,
        "xst": xst,
        "equips": eq_rows,
        "skills": sk_rows,
        "ss": ss_rows,
        "xn": xn,
        "curXn": hn_ids[0] if hn_ids else "",
        "xneq": xneq,
        "forms": f_rows,
        "fid": f_rows[0]["id"] if f_rows else "",
        "slots": line_up,
        "items": items,
        "ch": ch,
        "gems": gems,
        "souls": {},
        "parts": {},
        "koujues": koujues,
        "kjs": [None] * 7,
        # the acupoints and the seclusion track are rolled by the server on first load, so the
        # template only has to say how far the hero got
        # seclusion: stage 3 (reincarnated) but ZERO levels done, so the peak level is 0 and the
        # potential pool is untouched: stage-2 rows pay 30 points, each stage-3 level spends 1
        # (server2.ps1 H-BiguanPotential), hence peak 0 / 30 points left.
        "bg": {t: {"stage": 3, "level": 0, "exp": 0, "max": 1} for t in hlv},
        # a brand new character starts with no reputation; appearing in the arena ladder comes from
        # the save file existing, not from the score. The name is left out so the zone number is
        # appended automatically.
        "shengwang": 0,
        "awn": 0,
        "adw": 0,
        "als": 0,
        "adl": 0,
    }

    txt = json.dumps(state, ensure_ascii=False, separators=(",", ":"))
    io.open(OUT, "w", encoding="utf-8", newline="").write(txt)
    print("wrote %s" % OUT)
    print("  heroes      %d (main %s, level %d tp %d talent %d)"
          % (len(hlv), main_hero, HERO_LEVEL, HERO_TP, TALENT_LV))
    print("  equips      %d at lv %d / tp %d" % (len(eq_rows), EQUIP_LV, EQUIP_TP))
    print("  skills      %d at level %d (%d copies of %d; excluded %s)"
          % (len(sk_rows), SKILL_LV, SKILL_COPIES, len(skills) - len(SKILL_EXCLUDE), ",".join(SKILL_EXCLUDE)))
    print("  soul stones %d (%d each type)" % (len(ss_rows), STONE_EACH))
    print("  heroines    %d at level %d / tp %d" % (len(xn), hn_max_level, HEROINE_TP))
    print("  hn equips   %d at level %d" % (len(xneq), hn_eq_max))
    print("  formations  %d at level %d" % (len(f_rows), FORMATION_LV))
    print("  koujue      %d kinds x %d copies" % (len(koujues), KOJUE_COPIES))
    print("  gems        %d kinds x %d copies" % (len(gems), GEM_COPIES))
    print("  titles      %d at max level" % len(ch))
    print("  line-up     %s" % ",".join(line_up))
    print("  items       %d kinds at %d" % (len(items), ITEM_STOCK))
    print("  hero pills  %d (ning qi x%d, zhu yan x%d)" % (len(hero_pills), PILL_NINGQI, PILL_ZHUYAN))
    print("  size        %.1f KB" % (len(txt) / 1024.0))


if __name__ == "__main__":
    main()
