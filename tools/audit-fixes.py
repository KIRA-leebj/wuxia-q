#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Audit that this session's fixes are still present in server2.ps1.

For every feature we check:
  * is the marker in the working tree (what the server actually runs)?
  * is it in HEAD?
  * did it ever disappear between commits (i.e. got rolled back by another session)?

Run: python tools/audit-fixes.py
"""
import io
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GIT = os.path.join(ROOT, "tools", "PortableGit", "cmd", "git.exe")
TARGET = "server/server2.ps1"

# (label, marker that must be present, why it matters)
CHECKS = [
    ("银两不扣 (强化)",           '"coins":0,"levelCoinList"',                      "equip upgrade must not deduct money"),
    ("银两不扣 (进阶)",           '"coins":0,"itemTid":"ID003"',                    "equip cast must not deduct money"),
    ("银两刷新 chief",            ',"chief":\' + (H-Chief $st) + $tail',            "responses must refresh chief after a cost"),
    ("装备进阶 291->35",          "291  { $type = 35 }",                            "rpcTpEquip arrives as 291"),
    ("铸炼优先已装备",            "Prefer equipment the heroes are actually wearing", "zhulian stones pick worn gear"),
    ("魂石只有专属需仙灵",        "condition such as ID1319",                      "only exclusive attrs need the fairy"),
    ("魂石激活扣仙灵",            "$left9 = (H-BagGet $st.items 'ID1319') - 1",     "fairy must actually be consumed"),
    ("魂石空槽发 {}",             "an empty slot must be {}",                       "JSON null crashes the client"),
    ("三重闭关 10 属性补齐",      "'lianji', 'xixue', 'zhansha', 'podan', 'tuxi'",  "biguan panel needs all ten names"),
    ("特殊穴位 配置加载",         "$jlBiguanCfg = @{}",                             "jingluosBiguan table"),
    ("特殊穴位 数量计算",         "function H-JlBiguanCount($peak)",                "unlock by potential level"),
    ("特殊穴位 下发数组",         ',"jingluos_biguan":\' + $jl2J + \'',             "client reads jingluos_biguan[idx]"),
    ("洗炼 分袋(newJingluo)",     "$rBag = 'jlb'; $rCfg = $jlBiguanCfg",            "special page must wash the special bag"),
    ("洗炼 按穴位 tid 定位",      "resolve it either way",                          "social view sends a tid instead of a slot"),
    ("穴位等级上限 洗炼后",       "$arr[$idx - 1].level = $script:jlLvCap",         "wash returns at the cap"),
    ("穴位等级上限 新建",         "level = $script:jlLvCap; exp = 0",               "new acupoints come in at the cap"),
    ("穴位等级上限 老档抬升",     "every acupoint sits at the level cap",           "old saves are lifted"),
    ("新档用模板不克隆",          "state.template.json",                            "new zones start from the template"),
    ("侠女 RPC 318",              "if ($type -eq 318",                           "setHeroine remap"),
    ("侠女 佩饰发放 NE",          r"elseif ($tid -match '^NE\d')",                                          "equip boxes can hand out heroine gear"),
    ("侠女 value 字段",           ',"value":\' + [int][Math]::Round($val)',        "deploy screen needs heroine value"),
    ("侠女 空槽 {} 而非 null",    "else { $out += '{}' }",                    "null slot crashes the client"),
    ("侠女经验表首项为0",         "heroineLevelup",                                 "level up math"),
    ("天赋武学 skillBonus",       "function H-MarriageSkillBonus",                  "marriage skillBonus feeds the innate skill level"),
    ("skillBonus 进战斗",          "$ilv = $ilv + (H-MarriageSkillBonus",            "combat must see the same level"),
    ("觉醒跳过 ID1469",            "if ([string]$p.Name -eq 'ID1469') { continue }", "ID1469 has no item row"),
]

# things that must NOT come back
FORBIDDEN = [
    ("声望清零钳制",      "shengwang -gt 1000000",           "reputation must not be clamped"),
    ("口诀补到3张",       "top up",                          "koujue must not be topped up on load"),
]


def run(*args):
    p = subprocess.run([GIT, "-C", ROOT] + list(args), capture_output=True)
    return p.stdout.decode("utf-8", "replace")


def read_worktree():
    return io.open(os.path.join(ROOT, TARGET), encoding="utf-8").read()


def read_commit(sha):
    return run("show", "%s:%s" % (sha, TARGET))


def main():
    work = read_worktree()
    head = read_commit("HEAD")

    commits = [c.split()[0] for c in run("log", "--format=%H %s", "-25").strip().split("\n") if c.strip()]
    subjects = {}
    for line in run("log", "--format=%H %s", "-25").strip().split("\n"):
        if line.strip():
            sha, _, subj = line.partition(" ")
            subjects[sha] = subj

    out = []
    lost = 0
    out.append("=" * 78)
    out.append("回归审计  server2.ps1     工作区 vs HEAD vs 最近 %d 个提交" % len(commits))
    out.append("=" * 78)
    out.append("")
    out.append("%-24s %-8s %-8s %s" % ("检查项", "工作区", "HEAD", "首次消失的提交"))
    out.append("-" * 78)

    for label, marker, why in CHECKS:
        in_work = marker in work
        in_head = marker in head
        # find the newest commit where it is present, and see if a later one dropped it
        gone_in = ""
        for sha in commits:                       # newest first
            if marker not in read_commit(sha):
                continue
            # this commit has it; check the one right after it in history
            idx = commits.index(sha)
            if idx > 0:
                newer = commits[idx - 1]
                if marker not in read_commit(newer):
                    gone_in = newer[:7] + " " + subjects.get(newer, "")[:34]
            break
        state_w = "有" if in_work else "**缺**"
        state_h = "有" if in_head else "**缺**"
        if not in_work:
            lost += 1
        out.append("%-24s %-8s %-8s %s" % (label, state_w, state_h, gone_in or "-"))
        if not in_work:
            out.append("      ^ 用途: %s" % why)

    out.append("")
    out.append("=" * 78)
    out.append("不应存在的旧逻辑")
    out.append("=" * 78)
    for label, marker, why in FORBIDDEN:
        bad = marker in work
        out.append("%-24s %s   （%s）" % (label, "**又出现了**" if bad else "已移除 OK", why))
        if bad:
            lost += 1

    out.append("")
    out.append("=" * 78)
    out.append("结论: %s" % ("全部在位，没有丢失" if lost == 0 else "发现 %d 处问题，见上" % lost))
    out.append("=" * 78)

    txt = "\n".join(out)
    io.open(os.path.join(ROOT, "notes", "audit.txt"), "w", encoding="utf-8").write(txt)
    print(txt)
    return 0 if lost == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
