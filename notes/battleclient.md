# 战斗回包 `rounds` / `hdcr` 客户端消费规则（只读分析）

分析对象：
- 客户端反编译源码 `decomp/cl_src.lua`（556403 行，变量名混淆为 `L1_3`，字符串/`loc` 键为真实值）
- 服务端 `server/server2.ps1`（5822 行，`H-SimBattle` 生成 `rounds`）
- 配置 `decomp/cfg/heroineBonuses.txt`、`decomp/cfg/strings.json`、`decomp/cfg/skills.txt`

本文只做只读分析，未改动 `server/` 与 `docs/`。

---

## 0. 结论速览（先给答案）

| 项目 | 客户端支持程度 | 服务端需要补什么 |
|---|---|---|
| **连击 lianji** | **部分支持**：只有 `hdcr` 第 5 位 = `1` 时在**出手方**头顶飘一个白字「连击」。客户端**不会**因为这一位就再打一次。 | 要真正表现出「一次出手、多段伤害」，必须在该 round 里**插入第二条 action**（同 `side`、同 `出手位`，`kind` 用同值），第二条自带自己的 `hits` 与 `hdcr`；第 5 位只是「连击」标签，不是触发器。 |
| **反击 counter** | **完全支持**：客户端把 `kind == "counter"` 当普通攻击播放，额外在出手方头顶飘白字「反击」。没有任何额外字段要求。 | 服务端只要在 `rounds` 里多发一条 `side, "counter", 出手位, [[...]]` 的 action 即可；当前服务端**从不输出** `"counter"`。顺带：`hdcr` 第 12 位是**反震** `fanzhen`（不是反击），服务端也没用。 |
| **侠女特技 bonusType** | **战斗表现层部分支持，但入口不在 `rounds` 里**：战斗开始时会读顶层 `heroineBuff` / `heroineSuitEx` / `skillBuff` 播 `effects/<effectId>.ccbi` 特效 + 飘字；出手流程里**唯一**由 `hdcr` 驱动的侠女特效是第 12 位 = **反震** → `playHeroineEffect(side,"fanzhen")`。其余特技（碎裂/斩杀/虚弱/破击/沉默/迷魂/禁锢/破虚/激励/金甲/嗜血/虚弱…）在战斗里**没有任何**逐回合播放点。 | 服务端必须**新增顶层字段** `heroineBuff`（`[[左侧], [右侧]]`，每侧 `[bonusType, bonus值, 第二个bonusType, 第二个bonus值, jinwu专用bool]`）才能让 15 种特技特效/飘字出现。这跟 `rounds` 无关，`rounds` 里没有「额外特效名」字段可用。 |
| **决战阶段比拼内力** | **有专门的收尾段落，但不是 `rounds` 的段**：`rounds` 播完后，若 `neiliHeroes[1]` 与 `neiliHeroes[2]` 都有非 null 元素，就进 `NewNeiliScene`（内力对决场景），数据来自顶层 `neiliHeroes` + `neili`。 | 服务端现在固定发 `"neiliHeroes":[[],[]]` → 客户端直接跳过决战，进结算。要开决战，需补 `neiliHeroes`（两侧 unitTID 字符串数组）+ `neili`（`[[内力,气血],[内力,气血]]`，4 个数字，**必填否则 nil 算术报错**）。 |

**`rounds`/`hdcr` 与服务端注释的出入（重要）**：
1. `hdcr` 客户端读的是 **16 位**，不是 15 位。第 **12/13/14/15** 位不空：
   - 12 = `fanzhen` 反震（红色飘字「反震」+ 播 `xianv_fanzhentexiao` 特效）
   - 13 = `fixed` 固定伤害（伤害数字变成**紫色**）
   - 14 = `kaixuan_huixue` 凯旋回血（绿色「凯旋+N」）— **⚠ 危险位**，见 §2.3
   - 15 = `spring` 弹射，且 **第 16 位起是字符串**（`springTargetTid`，命中该 unitTID 的目标飘「弹射」）
2. 客户端把第 1 位解析成「**dodge**」而不是「hit」：只有第 1 位 `== "0"` 才判为闪避，其它任何字符都当命中。所以闪避行必须是 `"0..."`。
3. 服务端当前 `hdcr` 的第 7 位（斩杀）和第 10 位（破击）**硬编码 `'0'`**，但伤害计算里其实算了 `zhansha`/`poji` —— 客户端因此永远看不到「斩杀」「破击」飘字。

---

## 1. 客户端播放战斗的入口与 `rounds` 消费

### 1.1 相关模块（`scripts/game/combat/*`，注册行见下表）

| 模块 | 注册行 | 作用 |
|---|---|---|
| `CombatFightScene` | `cl_src.lua:258694`（模块结束 `289237`） | **主播放器**：读 `combatInfo`，逐 round / 逐 action 播放 |
| `CombatFighter` | `408144` | 单兵：解析 `hdcr`、播飘字/特效/血条 |
| `CombatResultView` | `414042` | 通用结算面板（胜负/星级/经验/掉落） |
| `XuezhanResultView` | `413410` | 血战结算面板（额外读 `rank`/`factor`） |
| `NewNeiliScene` | `331197` | 决战阶段内力比拼 |
| `TianxiaCombatFightScene` / `TianxiaCombatFighter` | `476861` / `518690` | 天下（跨服）版战斗，逻辑与主播放器逐行相同 |
| `CampaignUtil` | `86647` 之后 | `getCombatFightRoundNum` 等 |

### 1.2 `rounds` 被挂到场景上

```lua
-- cl_src.lua:286235-286239  (CombatFightScene.doInit)
    A0_3.curRound = 1
    A0_3.displayRound = 5
    L3_3 = A0_3.combatInfo
    L3_3 = L3_3.rounds
    A0_3.allRounds = L3_3
```

### 1.3 一层：`rounds[i]` 是「本轮 action 数组」

```lua
-- cl_src.lua:288910-288928  (doNextRound)
    L1_3 = A0_3.allRounds            -- #rounds
    L2_3 = A0_3.allRounds[L3_3]      -- rounds[curRound]
    if L1_3 >= L3_3 then             -- curRound <= #rounds
      L3_3 = #L2_3
      if 0 < L3_3 then               -- 本轮 action 数 > 0
        A0_3.allActions = L2_3       -- 本轮 action 列表
        A0_3.curAction = 0
        L4_3(L5_3)                   -- doNextAction()
      end
    else
      ... -- 所有 round 播完 → 延时 1s 后 onCombatDone（cl_src.lua:288930-288967）
```

> **推论**：`rounds` 里**不能出现空数组**。若某一 round 是 `[]`，`doNextAction` 不会被调用，播放会**卡死**在这一轮（既不推进也不结束）。服务端 `server2.ps1:1679` 用 `if ($acts.Count -gt 0)` 跳过空轮，这点是对的。

### 1.4 二层：action 的 4 个下标

```lua
-- cl_src.lua:288541-288555  (doNextAction 开头)
      L3_3 = A0_3.allActions[A0_3.curAction]
      L4_3 = L3_3[1]     -- 出手方阵营 side（1/2）
      L5_3 = L3_3[2]     -- kind: "normal" / "counter" / 技能 tid
      L6_3 = L3_3[3]     -- 出手位 slot（1..7）
      L7_3 = L3_3[4]     -- hits 数组
      L7_3 = L7_3[1]
      L7_3 = L7_3[1]     -- hits[1][1] = 主目标 slot
      L8_3 = L3_3[4][1][2]  -- hits[1][2] = 伤害
      L9_3 = L3_3[4][1][4]  -- hits[1][4] = 最大血
```

| 下标 | 含义 | 客户端用途 |
|---|---|---|
| `action[1]` | 阵营 1/2 | `A0_3.heroes[action[1]]`，`3 - action[1]` 取对方 |
| `action[2]` | `"normal"` / `"counter"` / 技能 tid（字符串） | 分支：`"normal"`/`"counter"` 走单体普通攻击；其它值 = 技能 tid，`cfg.skills[kind]` 查表（`cl_src.lua:288729-288732`） |
| `action[3]` | 出手位 | 出手者 = `heroes[action[1]][action[3]]` |
| `action[4]` | hits 数组 | 见 §1.5 |
| `action[5..]` | — | **未使用** |

### 1.5 三层：hits 的 7 个下标（与服务端注释完全一致）

普通攻击分支（只取 `hits[1]`）：

```lua
-- cl_src.lua:288556-288580
      L10_3 = math.max(hits[1][3] / hits[1][4], 0)          -- lifebarRatio  = 剩余血/最大血
      L11_3 = math.max((hits[1][3] + hits[1][2]) / hits[1][4], 0) -- preLifebarRatio = (剩余血+伤害)/最大血
```

技能分支（遍历所有 hits）：

```lua
-- cl_src.lua:288686-288737
        for L22_3, L23_3 in ipairs(L3_3[4]) do
          L24_3 = L23_3[1]    -- 目标 slot
          L25_3 = L23_3[2]    -- 伤害
          L26_3 = math.max(L23_3[3] / L23_3[4], 0)           -- 剩余血/最大血
          L27_3 = math.max((L23_3[3] + L25_3) / L23_3[4], 0) -- (剩余血+伤害)/最大血
          L28_3 = L23_3[5]    -- hdcr
          ...
          L29_3.hdcr = L28_3
          L29_3.attackKind = L5_3
          L29_3.mHp = L9_3              -- = hits[1][4]（最大血）
          L29_3.attackerHp = L23_3[6]   -- 出手方血
          L29_3.attackerMaxHp = L23_3[7]-- 出手方最大血
```

| hits 下标 | 服务端语义 | 客户端用途 | 是否必填 |
|---|---|---|---|
| `hits[n][1]` | 目标位 | `heroes[3-side][slot]` 取受击者 | ✅ |
| `hits[n][2]` | 伤害 | ① `preLifebarRatio` 反推受击前血量 ② 伤害飘字 `"-"..dmg` ③ 归元量 = `dmg*0.5` | ✅ |
| `hits[n][3]` | 剩余血 | `lifebarRatio` | ✅ |
| `hits[n][4]` | 最大血 | 同上做分母 | ✅（**不能为 0**，会除零） |
| `hits[n][5]` | `hdcr` 字符串 | 见 §2 | ✅（缺席会在 `hdcr:sub` 上崩） |
| `hits[n][6]` | 出手方当前血 | 归元/回春/凯旋的血条动画起点 | ✅ |
| `hits[n][7]` | 出手方最大血 | 同上分母 | ✅（不能为 0） |
| `hits[n][8..]` | — | 未使用 | ❌ |

> 伤害符号：`preLifebar = (after + dmg)/max`，所以 **`dmg` 为正 = 扣血**；治疗不要靠负 `dmg` 表达（飘字会变成 `"--30"`），治疗统一走 `hdcr` 的 6/8/14 位。

### 1.6 `rounds` 的其它消费点（不在播放循环里）

1. **资源预加载**（`cl_src.lua:290544-290611`）：遍历 `rounds`，**只看每个 action 的 `hits[1][5]`（第一个目标的 hdcr）**，据此决定是否加载 `ex_huti` / `ex_xixue` / `ex_huixue` / `Heal6` 特效。
   ```lua
   -- cl_src.lua:290556-290608
         L13_3 = L12_3[4]      -- hits
         L13_3 = L13_3[1]      -- hits[1]
         L13_3 = L13_3[5]      -- hdcr
         ... 第 3 位 huajie / 第 6 位 xixue / 第 8 位 hunhou / 第 9 位 targetHuti / 第 11 位 attackerHuti
   ```
   > 注意：多目标技能里如果只有第 2 个目标带 `huti/xixue` 位，特效资源可能没预载（概率性缺特效，不崩）。
2. **结算面板的回合数显示**（`cl_src.lua:413447-413467`、`414104-414214`）：`#rounds` 与 `CampaignUtil.getCombatFightRoundNum(combatInfo)` 相减。`getCombatFightRoundNum` 在 `cl_src.lua:86552-86644`，逻辑是「本轮 action 数 ≥ 双方剩余人数之和」的轮次不计入战斗回合数。
3. **重播**（`XuezhanResultView.onBtnReplay`，`cl_src.lua:413582-413601`）：用同一个 `combatInfo` 再进一次 `CombatScene`，`roundsToSkip = 0`。

---

## 2. `hdcr` 逐位精确消费表

### 2.1 解析函数：`CombatFighter`（`cl_src.lua:408193-408383`）

`TianxiaCombatFighter` 有一份逐行相同的副本（`cl_src.lua:518740-518930`）。

```lua
-- cl_src.lua:408195-408206
    L1_3 = A0_3.hdcr
    L2_3 = {}
    L3_3 = A0_3.attackKind
    L3_3 = L3_3 == "counter"
    L2_3.counter = L3_3                       -- counter 来自 attackKind，不来自 hdcr
    L3_3 = L1_3.sub(L1_3, 1, 1); L2_3.dodge = L3_3 == "0"   -- ★ 第1位：是 == "0" 判闪避
    L3_3 = L1_3.sub(L1_3, 2, 2); L2_3.crit = L3_3 == "1"
    L3_3 = L1_3.sub(L1_3, 3, 3); L2_3.huajie = L3_3 == "1"
    L3_3 = L1_3.sub(L1_3, 4, 4); L2_3.random = L3_3 == "1"
    L3_3 = L1_3.sub(L1_3, 5, 5); L2_3.lianji = L3_3 == "1"
```

```lua
-- cl_src.lua:408298-408310
    L3_3 = L1_3.sub(L1_3, 15, 15); L2_3.spring = L3_3 == "1"
    L4_3 = L1_3
    L3_3 = L1_3.sub
    L5_3 = 16
    L6_3 = -1
    L3_3 = L3_3(L4_3, L5_3, L6_3)   -- sub(16, -1) → 直接取「第16位到结尾」的字符串
    L2_3.springTargetTid = L3_3     -- ★ 第16位起 = 弹射目标 unitTID（字符串）
```

### 2.2 完整位表（★ = 服务端注释里没有的）

| 位 | 客户端字段 | 判定 | 表现（飘字 / 特效） | 挂在谁身上 | 证据行 |
|---|---|---|---|---|---|
| 1 | `dodge` | `== "0"` 为真 | 闪避：`playDodge()` + 飘字「闪避」；音效 `wxDodge` | 受击者 | 408200-408206；412037-412042；411732-411738；410665-410668 |
| 2 | `crit` | `== "1"` | 伤害数字字体换 `xingkai64miaobian`、颜色 **黄**(255,255,0)、文案前缀「暴击!」；音效 `criticalattack`/`criSound` | 受击者 | 408207-408213；411897-411903；411740-411747；410646-410652 |
| 3 | `huajie` | `== "1"` | 伤害数字 **青**(0,234,255)、前缀「化解!」+ 播 `playAbsorbAction` / `Heal6.plist`；音效 `huajie` | 受击者 | 408214-408220；411905-411911；411749-411756；412079-412090 |
| 4 | `random` | `== "1"` | 白字「**无序**」 | **出手方** | 408221-408227；410201-410217；411179-411189 |
| 5 | `lianji` | `== "1"` | 白字「**连击**」 | **出手方** | 408228-408234；410218-410239 |
| 6 | `xixue` | `== "1"` | 绿字「归元+`floor(dmg*0.5)`」+ 血条动画 + `ex_xixue.plist` 特效 | **出手方** | 408235-408241；408319-408340；410435-410490 |
| 7 | `zhansha` | `== "1"` | 红字「**斩杀**」 | **受击者**（技能：每个目标各飘一次） | 408242-408248；410240-410261；411216-411229 |
| 8 | `hunhou` | `== "1"` | 绿字「回春+`floor(attackerMaxHp*0.35)`」+ `ex_huixue.plist` | **出手方** | 408249-408255；408341-408362；411441-411500 |
| 9 | `targetHuti` | `== "1"` | 隐藏受击者 `hutiSprite`（护体特效被打掉） | 受击者 | 408256-408262；412073-412077 |
| 10 | `poji` | `== "1"` | 青字「**破击**」 | **出手方** | 408263-408269；411190-411207 |
| 11 | `attackerHuti` | `== "1"` | 出手方 `hutiSprite.setVisible(true)`（获得护体） | **出手方** | 408270-408276；411573；410547-410568 |
| **12** ★ | `fanzhen` | `== "1"` | 受击者红字「**反震**」+ `playHeroineEffect(side2,"fanzhen")` → `effects/xianv_fanzhentexiao.ccbi` | **受击者**（打人者） | 408277-408283；410329-410375 |
| **13** ★ | `fixed` | `== "1"` | 伤害数字 **紫**(128,0,128)（固定伤害，无「暴击/化解」前缀） | 受击者 | 408284-408290；411913-411919 |
| **14** ★ | `kaixuan_huixue` | `== "1"` | 绿字「**凯旋**+`floor(kaixuanAmount)`」+ 血条动画 | 出手方 | 408291-408297；**⚠ 见 §2.3** |
| **15** ★ | `spring` | `== "1"` | 若受击者 `unitTID == springTargetTid` → 白字「**弹射**」 | 被弹射的目标 | 408298-408304；411230-411247 |
| **16+** ★ | `springTargetTid` | 字符串 | 弹射目标 `unitTID` | — | 408305-408310 |

```lua
-- cl_src.lua:410329-410375  （第12位 fanzhen 的表现）
    L12_3 = L9_3.fanzhen
    if L12_3 and 0 < L7_3 then
      ... CCDelayTime(0.1)
      L0_4(L1_4, loc("fanzhen"), ccc3(255,0,0))     -- 红字「反震」
      ...
      L1_4 = A0_3.playHeroineEffect
      L1_4(L2_4, L3_4, "fanzhen")                   -- 播侠女反震特效
    end
```

```lua
-- cl_src.lua:411230-411247  （第15/16位 spring / springTargetTid）
        L8_4 = L7_4.spring
        if L8_4 then
          L8_4 = L7_4.springTargetTid
          L9_4 = L6_4.unitTID
          if L8_4 == L9_4 then
            L8_4(L9_4, loc("\229\188\185\229\176\132"), ccc3(255,255,255))  -- 弹射
```

### 2.3 ⚠ 第 14 位（`kaixuan_huixue`）是雷区

解析函数会立刻用 `kaixuanAmount` 做算术：

```lua
-- cl_src.lua:408311-408312
    L3_3 = A0_3.kaixuanAmount
    L2_3.kaixuanAmount = L3_3
-- cl_src.lua:408363-408380
    L3_3 = L2_3.kaixuan_huixue
    if L3_3 then
        L4_3 = L2_3.attackerHp - L2_3.kaixuanAmount      -- ★ kaixuanAmount 为 nil → 运行时报错
        L4_3 = L4_3 / L2_3.attackerMaxHp
        L2_3.kaixuanRatio = L3_3
```

而**场景层从来不给 `kaixuanAmount` 赋值**（`doNextAction` 里只塞了 `heroSide / targetFighter / attackFighter / targetPosOffset / dmg / lifebarRatio / preLifebarRatio / hdcr / attackKind / attackerHp / attackerMaxHp / skill / mHp`，见 `cl_src.lua:288617-288639` 与 `288708-288737`；全文件对 `kaixuanAmount` 的写入只有解析器自身）。

**结论：第 14 位 = `1` 会让客户端在 `math`/算术上抛错（战斗卡死）。服务端目前把它填 `0` 是对的，务必保持。**
（同理，第 15 位若 = `1` 但没跟 tid，只是不飘字，不会崩；安全。）

### 2.4 派生量（客户端硬编码，服务端必须对齐）

| 派生量 | 公式 | 证据 |
|---|---|---|
| `xixueAmount` | `dmg * 0.5` | 408319-408340 |
| `hunhouAmount` | `attackerMaxHp * 0.35` | 408341-408362 |
| `xixueRatio` / `hunhouRatio` | `max(attackerHp - amount, 0) / attackerMaxHp`（`attackerHp` = `hits[6]`，即**治疗之后**的血） | 408324-408339、408346-408361 |
| `kaixuanRatio` | `max(attackerHp - kaixuanAmount, 0) / attackerMaxHp` | 408363-408380 |

> 服务端 `server2.ps1:1659-1660`（归元 `+dmg*0.5`）、`1672-1674`（回春 `+hp*0.35`）与客户端硬编码完全一致 ✅。

### 2.5 服务端当前实际输出（`server2.ps1:1662-1668`）

```powershell
          # hdcr flag string, 15 chars:
          # 1 hit | 2 crit | 3 huajie | 4 random | 5 lianji | 6 xixue | 7 zhansha | 8 hunhou
          # 9 target huti | 10 poji | 11 attacker huti | 12..15 spare
          $aHuti = '0'
          if ($hchg.ContainsKey($aKey) -and $hchg[$aKey] -gt 0) { $aHuti = '1' }
          $hd = '1' + $crit + $(if ($huajie) { '1' } else { '0' }) + '00' + $(if ($xixueOn) { '1' } else { '0' }) + '0' + $(if ($hunhouOn) { '1' } else { '0' }) + $tHuti + '0' + $aHuti + '0000'
```

拆位：`1` | `crit` | `huajie` | `0` | `0` | `xixue` | `0` | `hunhou` | `tHuti` | `0` | `aHuti` | `0000` → 共 15 位。

**与客户端对齐的偏差：**

| 位 | 服务端 | 问题 |
|---|---|---|
| 1 | 恒 `'1'` | ✅ 命中；闪避行走 `"000000000000000"`（`server2.ps1:1578`）✅ |
| 4 `random` | 恒 `'0'` | 服务端其实用了 `random` 属性（`server2.ps1:1471-1472` 改选目标），但客户端看不到「无序」 |
| 5 `lianji` | 恒 `'0'` | `lianji` 属性已采集（`server2.ps1:1381/1409/4509`）但完全没用 |
| 7 `zhansha` | 恒 `'0'` | 伤害公式已用 `zhansha`（`server2.ps1:1642-1644`），但客户端看不到「斩杀」飘字 |
| 10 `poji` | 恒 `'0'` | 已算 `$pojiOK`（`server2.ps1:1615-1618`），但客户端看不到「破击」飘字 |
| 12 `fanzhen` | 恒 `'0'` | 服务端**没有** `fanzhen` 属性/逻辑；侠女反震未实现 |
| 13 `fixed` | 恒 `'0'` | 未实现（影响很小：仅伤害字颜色） |
| 14 `kaixuan_huixue` | 恒 `'0'` | ✅ 必须保持 `0`（见 §2.3） |
| 15/16 `spring` | 恒 `'0'` | 未实现 |

> 低成本收益：把第 7 位填成 `zhansha` 命中标记、第 10 位填 `$pojiOK`、第 4 位填这次是否走了「无序」选目标、第 5 位填本次是否判定连击 —— 客户端立刻有飘字，无需改协议。

---

## 3. 连击（lianji）—— 部分支持

### 3.1 客户端唯一的连击代码 = 一句飘字

```lua
-- cl_src.lua:410218-410239  (CombatFighter.playNormalAttackAction，动作序列中间)
    L12_3 = L9_3.lianji
    if L12_3 then
      ... L11_3.addObject(CCDelayTime(0.1))
      L13_3 = A0_3
      L12_3 = A0_3.showFloatingText
      L14_3 = loc("lianji")            -- strings.json: "lianji": "连击"
      L15_3 = ccc3(255,255,255)
      L12_3(L13_3, L14_3, L15_3, L16_3)  -- 出手方头顶白字「连击」
    end
```

全文件对 `lianji` 的所有引用（`grep lianji`）只有：
- `408234`/`518781`/`518781`：解析 hdcr 第 5 位
- `410218`/`520622`：上面这段飘字
- 其余（`71572/77275/380150/382473/462918/108769` 等）都是**属性面板/战力计算**里的属性名，与战斗表现无关。

**没有任何代码把 `lianji` 当作「再打一次」的开关**，也没有 `repeat`/`loop` 动作链。

### 3.2 结论

- 客户端**支持**「一次出手多个动作」的表现 —— 因为它本来就是逐 action 顺序播放（`doNextAction` 对同一 `side`/`slot` 连播多条 action 毫无限制，见 `cl_src.lua:288510-288877`）。
- 但客户端**不会**因为 `hdcr` 第 5 位 = 1 就自动补一次攻击。
- **服务端要做的事**：在同一个 `rounds` 子数组里追加一条 action：
  ```
  [side, kind, 出手位, [[目标位, 伤害2, 剩余血2, 最大血, "hdcr2", 出手方血, 出手方最大血]]]
  ```
  第二条可以（建议）仍带 `hdcr` 第 5 位 = `1` 让「连击」飘字出现在这一段；`kind` 用 `"normal"` 或同一技能 tid 都可以。**不需要任何额外字段**。

---

## 4. 反击（counter）—— 完全支持，但服务端没发

### 4.1 客户端把 `"counter"` 当普通攻击处理

```lua
-- cl_src.lua:288616
      if L5_3 == "normal" or L5_3 == "counter" then
        -- 单体普通攻击分支（只取 hits[1]）
```

### 4.2 「反击」飘字

```lua
-- cl_src.lua:408197-408199  （解析器）
    L3_3 = A0_3.attackKind
    L3_3 = L3_3 == "counter"
    L2_3.counter = L3_3
```

```lua
-- cl_src.lua:410184-410200  （playNormalAttackAction）
    L12_3 = L9_3.counter
    if L12_3 then
      ... L11_3.addObject(CCDelayTime(0.1))
      L12_3 = A0_3.showFloatingText
      L14_3 = loc("str_lua_24")     -- strings.json: "str_lua_24": "反击"
      L12_3(L13_3, L14_3, L15_3)    -- 出手方头顶白字「反击」
    end
```

`str_lua_24` 在整个客户端只被这一处引用（`410197`，以及天下版副本 `520601`）。

### 4.3 结论

- 反击 = **一条独立的 action**，`kind = "counter"`，走单体普通攻击表现（冲向主目标、播 `Attack`/`Move`、跳回原位），额外飘「反击」。
- **没有任何 `hdcr` 位表示反击**；第 12 位是**反震**（`fanzhen`，反弹伤害的侠女特技），语义完全不同。
- 服务端：`server2.ps1:1556-1557` 的 `$kindJ` 只可能是 `"normal"` 或技能 tid，
  ```powershell
          $kindJ = '"normal"'
          if ($kind -ne 'normal') { $kindJ = '"' + $kind + '"' }
  ```
  **从不输出 `"counter"`** → 反击在客户端根本没被触发过。要加反击，只需在轮次里插入 `"counter"` action；不需要新字段。

---

## 5. 侠女特技（bonusType）—— 战斗表现层部分支持，入口是顶层 `heroineBuff`

### 5.1 特技配置：15 种，每种都有战斗特效资源

`decomp/cfg/heroineBonuses.txt`（全文 15 行）：

```
ap       {"target":"ours",  ... "effectId":"xianv_jilitexiao",  "effectSpeed":0.3, "effectScale":1.0}
chenmo   {"target":"both",  ... "effectId":"xianv_chenmotexiao","effectSpeed":0.45,"effectScale":1.5}
dex      {"target":"ours",  ... "effectId":"xianv_jilitexiao",  ...}
dp       {"target":"ours",  ... "effectId":"xianv_jilitexiao",  ...}
fanzhen  {"target":"ours",  ... "effectId":"xianv_fanzhentexiao","effectSpeed":0.3,"effectScale":0.8}
hp       {"target":"ours",  ... "effectId":"xianv_jilitexiao",  ...}
jili     {"target":"ours",  ... "effectId":"xianv_jilitexiao",  ...}
jinjia   {"target":"ours",  ... "effectId":"xianv_jinjiatexiao","effectSpeed":0.3, "effectScale":2.0}
jinwu    {"target":"theirs",... "effectId":"xianv_jinwu",       "effectSpeed":0.45,"effectScale":1.5}
mihun    {"target":"theirs",... "effectId":"xianv_mihun",       "effectSpeed":0.3, "effectScale":1.5}
mp       {"target":"ours",  ... "effectId":"xianv_jilitexiao",  ...}
poxu     {"target":"ours",  ... "effectId":"xianv_poxutexiao",  "effectSpeed":0.3, "effectScale":1.0}
shixue   {"target":"ours",  ... "effectId":"xianv_shixuetexiao","effectSpeed":0.3, "effectScale":1.5}
suilie   {"target":"theirs",... "effectId":"xianv_suilietexiao","effectSpeed":0.8, "effectScale":1.5}
xuruo    {"target":"theirs",... "effectId":"xianv_xuruotexiao","effectSpeed":0.3, "effectScale":2.0}
```

中文名（`decomp/cfg/strings.json`）：`jili`=激励、`poxu`=破虚、`jinjia`=金甲、`chenmo`=沉默、`fanzhen`=反震、`mihun`=迷魂、`jinwu`=禁武、`suilie`=碎裂、`xuruo`=虚弱、`shixue`=嗜血。

> 注：`碎裂/斩杀/虚弱/破击/沉默/反震/破虚/激励/迷魂/禁锢` 这些中文字面量在 `cl_src.lua` 里**一次都不出现**（`grep` 无命中）——它们只以 `bonusType` 键（`suilie`/`zhansha`/`xuruo`/`poji`/`chenmo`/`fanzhen`/`poxu`/`jili`/`mihun`/`jinwu`）出现，或作为 `loc` 键存在于 `strings.json`。

### 5.2 战斗层的特效播放入口：`CombatFighter.playHeroineEffect`

```lua
-- cl_src.lua:413004-413082
  function L13_2(A0_3, A1_3, A2_3, A3_3)      -- (self, side, bonusType, extraOpts)
    L5_3 = cfg.heroineBonuses[A2_3]           -- ★ 按 bonusType 查配置
    if is_null(L5_3) then return end
    L6_3 = "effects/" .. L5_3.effectId .. ".ccbi"
    ... { side = A1_3, node = A0_3.node, path = L6_3,
          scale = L5_3.effectScale, speed = L5_3.effectSpeed, flip = ..., zorder = 100 }
  end
  L12_2.playHeroineEffect = L13_2
```

调用点只有 4 处：

| 调用点 | 触发条件 |
|---|---|
| `cl_src.lua:410367-410370` | **`hdcr` 第 12 位 = 1（反震）** → `playHeroineEffect(side2, "fanzhen")` —— **这是唯一由 `rounds` 驱动的侠女特效** |
| `cl_src.lua:286827` （`playLeftEffect`） | 战斗开始，左侧每个存活单位播 `bonusType` 特效 |
| `cl_src.lua:286852` （`playRightEffect`） | 战斗开始，右侧每个存活单位播 `bonusType` 特效 |
| `cl_src.lua:479836` / `479860` | 天下版同逻辑 |

### 5.3 战斗开始的侠女播报：读顶层 `combatInfo.heroineBuff`

```lua
-- cl_src.lua:286417-286513  (CombatFightScene.heroineShow，左半段)
    L3_3 = A0_3.combatInfo.heroineBuff        -- [[左],[右]]
    if not_null(L3_3) and not_null(L3_3[1]) then
      L2_3 = L3_3[1]                          -- 左侧那一份
      if L2_3[1] == "jinwu" then              -- ★ [1] = bonusType
        if L2_3[5] ~= true then goto lbl_39 end  -- ★ [5] = jinwu 专用开关（必须是 boolean true）
      end
      ... playLeftBuff()
    end
    -- 第二个特技：L3_3[1][3] ~= "" 时播
      if L2_3[3] ~= "" then ... playLeftBuff2() end
```

右侧同构：`cl_src.lua:286601-286691`。

四段播报函数与它们读的下标（`heroineBuff[k]`，k = 1 左 / 2 右）：

| 函数 | 证据行 | 读 | 文本 | 播特效 |
|---|---|---|---|---|
| `playLeftBuff` | 286974-287075（绑定 287077） | `heroineBuff[1][1]`、`[1][2]` | `loc("str_heroine_"..target) .. loc(bonusType)`，**仅当 `not HeroineUtil.specialBonus(bonusType)` 时**再补 `"+"..[2]` | ✅ 按 `cfg.heroineBonuses[bt].target`（ours→左、theirs→右、both→两边）；**`bonusType == "fanzhen"` 时跳过** |
| `playLeftBuff2` | 287080-287121（绑定 287123） | `heroineBuff[1][3]`、`[1][4]` | 固定 `"我方" .. loc(bonusType2) .. "+" .. [4]` | ❌ 不播 |
| `playRightBuff` | 287226-287327（绑定 287329） | `heroineBuff[2][1]`、`[2][2]` | 同左，target 映射左右**互换** | ✅ 同上，`fanzhen` 同样跳过（287298） |
| `playRightBuff2` | 287332-287373（绑定 287375） | `heroineBuff[2][3]`、`[2][4]` | 同左 | ❌ 不播 |

```lua
-- cl_src.lua:286976-287029   (playLeftBuff)
    L1_3 = A0_3.combatInfo.heroineBuff[1][1]   -- ★ [1] = bonusType
    L2_3 = A0_3.combatInfo.heroineBuff[1][2]   -- ★ [2] = 数值（原样拼接，没有 /100）
    L3_3 = cfg.heroineBonuses[L1_3]
    if not_null(L3_3) then
      L5_3 = loc("str_heroine_" .. L3_3.target) .. loc(L1_3)   -- 例「我方激励」/「敌方禁武」
    else
      L5_3 = loc("str_heroine_ours") .. loc(L1_3)              -- 兜底「我方XX」
    end
    if not HeroineUtil.specialBonus(L1_3) then                 -- ★ 特殊型（连击/归元/斩杀…）不拼数字
      L5_3 = L5_3 .. "+" .. L2_3
    end
    ...
    if not_null(L3_3) and L1_3 ~= "fanzhen" then               -- ★ 反震不在这里播（留到 hdcr 位12）
      if L3_3.target == "ours"   then A0_3.playLeftEffect(L1_3)
      elseif L3_3.target=="theirs" then A0_3.playRightEffect(L1_3)
      elseif L3_3.target=="both" then A0_3.playLeftEffect(L1_3); A0_3.playRightEffect(L1_3) end
    end
```

```lua
-- cl_src.lua:287082-287107   (playLeftBuff2：读 [3] 和 [4])
    L1_3 = A0_3.combatInfo.heroineBuff[1][3]   -- ★ 第二个 bonusType
    L2_3 = A0_3.combatInfo.heroineBuff[1][4]   -- ★ 第二个数值
    L4_3 = loc("str_heroine_ours") .. loc(L1_3) .. "+" .. L2_3
```

> 只有 `skillBuff` 的文本才带百分号：`playLeftSkillBuff`（287126-287221，绑定 287223）读的是 `skillBuff[1][i].bonusType` / `.bonus`，文本 = `loc("str_heroine_"..target) .. loc(bt) .. "+" .. (bonus/100) .. "%"`（287171-287175）。

`HeroineUtil.specialBonus` = 「在 `cfg.heroineBonuses` 里有条目」；`HeroineUtil.percentBonus` = 「是 `lianji/xixue/zhansha/tuxi/hunhou/huti/poji/houjia/jianding/hard/random` 之一（纯百分比项）」：

```lua
-- cl_src.lua:108751-108801
  function L1_2(A0_3)                     -- specialBonus
    for L4_3, L5_3 in pairs(cfg.heroineBonuses) do
      if L4_3 == A0_3 then return true end
    end
    return false
  end
  specialBonus = L1_2
  L1_2 = { "lianji","xixue","zhansha","tuxi","hunhou","huti","poji","houjia","jianding","hard","random" }
```

### 5.4 另外两个战斗开始播报字段

- `combatInfo.heroineSuitEx`（`cl_src.lua:286516-286554` / `286692-286732`）→ 形式 `[左侧套装属性id, 右侧套装属性id]`，分别传给 `playLeftHeroineSuitExBuff` / `playRightHeroineSuitExBuff`，再查 `cfg.heroineEquipSuitAttrs[id].name` 组字（`cl_src.lua:286882-286909`）。
- `combatInfo.skillBuff`（`cl_src.lua:286557-286600` / `286733-286778`）→ 形式 `[[{bonusType,bonus}, ...], [{bonusType,bonus}, ...]]`（左右各一个数组，逐项播报），`playLeftSkillBuff` 读 `A1_3.bonusType` 与 `A1_3.bonus`（`287130/287133`、`287380-287381`）。

### 5.5 结论

- **战斗表现层确实会读字段来播这些特技特效，但读的是顶层 `heroineBuff`（战斗开始时一次性播报），不是 `rounds`。**
- `rounds` 里**没有**「额外特效名」字段，`hdcr` 里**唯一**跟侠女特技相关的是第 12 位反震。
- 服务端当前**完全没有** `heroineBuff` / `heroineSuitEx` / `skillBuff`（`grep` 在 `server2.ps1` 中对这三个键 0 命中）→ 客户端所有 `not_null(...)` 守卫都走 false，**这 15 种特技在战斗里 100% 不显示**。侠女只在侠女界面里有展示。
- 要开的话，服务端需在回包里补：
  ```json
  "heroineBuff": [[ "<bonusType1>", <数值1>, "<bonusType2 或 \"\">", <数值2>, <jinwu专用 true/false> ],
                   [ "<bonusType1'>", <数值1'>, "<bonusType2'>", <数值2'>, false ]]
  ```
  第 3 项不是空字符串时客户端会再播第二个特技（`playLeftBuff2`），第 5 项只在 `bonusType == "jinwu"` 时被要求为 `true`（否则**整条左侧播报被跳过**，见 `cl_src.lua:286614-286621`）。

---

## 6. 决战阶段「比拼内力」

### 6.1 客户端：`rounds` 播完后有一个独立场景

```lua
-- cl_src.lua:289034-289059  (CombatFightScene.onCombatDone)
    L2_3 = table.nonnulls(A0_3.combatInfo.neiliHeroes[1])
    if 0 < L2_3 then
      L2_3 = table.nonnulls(A0_3.combatInfo.neiliHeroes[2])
      if 0 < L2_3 then
        A0_3.showNeiliScene()          -- → 进 NewNeiliScene
        ...
    else
      A0_3.unloadAssets(); A0_3.showCombatResult()   -- 直接结算
```

```lua
-- cl_src.lua:289065-289088  (showNeiliScene)
    ui.goto(NewNeiliScene.new, A0_3.combatInfo, callback, A0_3.loader, A0_3.options)
```

### 6.2 决战数据：`neiliHeroes` + `neili`

```lua
-- cl_src.lua:333515-333525  (NewNeiliScene.startLoadResources)
    A0_3.calcTimeStamps()
    A0_3.initAllHeroes(A0_3.neiliCombatData.neiliHeroes)
```

```lua
-- cl_src.lua:332309-332365  (calcTimeStamps)
    L2_3 = L2_3.neili[1][1] + L2_3.neili[1][2]     -- 左侧 内力 + 气血
    L3_3 = L3_3.neili[2][1] + L3_3.neili[2][2]     -- 右侧 内力 + 气血
    ...
    A0_3.timeStamps.leftNeiliTime  = neili[1][1] / L2_3 * L5_3
    A0_3.timeStamps.leftQixueTime  = L5_3 - leftNeiliTime
    A0_3.timeStamps.rightNeiliTime = neili[2][1] / L3_3 * L6_3
    A0_3.timeStamps.rightQixueTime = L6_3 - rightNeiliTime
```

```lua
-- cl_src.lua:333768-333892  (initAllHeroes)
    for L9_3 = 1, 2 do                              -- 两侧
      L10_3 = A1_3[L9_3]                            -- neiliHeroes[side]
      for L15_3 = getn(L10_3), 1, -1 do
        if type(L10_3[L15_3]) == "string" then      -- ★ 元素是 unitTID 字符串，null 显式跳过
          CombatFighter.new(L10_3[L15_3], sprite)
```

- `neiliHeroes` 形式：`[[ tag1, tag2, ... ], [ tag1, tag2, ... ]]`，每侧 1..7 个 **unitTID 字符串**（非字符串/`null` 会被跳过）。
- `neili` 形式：`[[左内力, 左气血], [右内力, 右气血]]`，4 个数字。**缺 `neili` 会在 `calcTimeStamps` 里 nil 算术报错。**
- 资源预加载也会看 `neiliHeroes`：`cl_src.lua:290475-290501`（`CombatLoadingScene.addNeiliAssets`）。

### 6.3 结论

- 客户端有**专门的收尾段落**：不是 `rounds` 里的一段，而是 `rounds` 播完后的独立场景，由顶层 `neiliHeroes` / `neili` 驱动。
- 服务端**当前固定发 `"neiliHeroes":[[],[]]`**（`server2.ps1:1997 / 4564 / 4869 / 4906 / 5004 / 5103`）→ `nonnulls` 为 0 → 直接 `showCombatResult`，**决战阶段从未出现**。
- 游戏提示里确实有这个概念：`strings.json` → `"str_gametip_16": "五回合内未决出胜负将进入决战阶段"`；`str_notice_HELPH002_10` 也解释了内力在决战的用途。当前服务端 `H-SimBattle` 打满 12 轮后直接按剩余血量比例判胜负（`server2.ps1:1681-1693`），没有决战环节。

---

## 7. `rounds` 之后，客户端还读哪些顶层字段

`combatInfo` = 整个战斗回包（`CombatScene.new(combatInfo, ...)`，`cl_src.lua:285781` / `476871` / `413415` / `414051`）。下表是**战斗播放器与结算面板实际读取**的字段。`类型` 以客户端比较方式推断（`== 1` / `~= 1` / `not_null` / `ipairs` …）。

### 7.1 战斗播放必需 / 半必需

| 字段 | 类型 | 谁读 | 行号 | 缺失后果 |
|---|---|---|---|---|
| `rounds` | array[array[action]] | CombatFightScene | 286238 | `#nil` 崩 |
| `heroes` | `[[7×obj], [7×obj]]`，空位 `null` | initAllHeroes | 286220-286231 | 崩 |
| `initLifeBar` | `[[7×num], [7×num]]` | initHeroPlaceholder | 286223、479383-479390 | 可选（有 `if`） |
| `chief.name` | string | 左名牌 | 286244-286248 | 崩（`chief` 必给） |
| `enemyName` | string（`str_xxx_name` 键） | 右名牌 `HeroUtils.getEnemyName` | 286251-286253 | 崩 |
| `hero_awake_effects` | `[[7×str], [7×str]]` | 觉醒特效 | 286227、479358-479367 | 可选 |
| `hero_awake_perfect` | `[[7×bool], [7×bool]]` | 完美觉醒 | 286229、479370-479379 | 可选 |
| `heroineBuff` | `[[bt1,val1,bt2,val2,jinwu], [bt1,val1,bt2,val2,jinwu]]` | 侠女播报 | 286425 / 477146 | 可选（`not_null` 守卫） |
| `heroineSuitEx` | `[idLeft, idRight]`（套装属性 id） | 侠女套装播报 | 286516 / 477237 | 可选 |
| `skillBuff` | `[[{bonusType,bonus}...], [{bonusType,bonus}...]]` | 技能加成播报 | 286557 / 477278 | 可选 |
| `neiliHeroes` | `[[tid...], [tid...]]` | 决战入口判定 | 289036-289046 | 可选（缺 = 不进决战） |
| `neili` | `[[n,n],[n,n]]` | NewNeiliScene 计时 | 332312-332329 | 仅进决战时**必需** |
| `isKakaoCombat` | bool | 结算面板 | 285783、414293、476873 | 可选 |
| `win` | **number** `1`/`0` | 结算 + 各种显示 | 289155、413507-413553、414263-414316 | 崩（`combatInfo.win` 直接比较） |

```lua
-- cl_src.lua:414282-414288
    L9_3 = A0_3.updateCombatStar
    L11_3 = A0_3.combatInfo.win
    L11_3 = L11_3 == 1            -- ★ win 必须是数字 1，不能是 true
    L12_3 = A0_3.combatInfo.star
```

### 7.2 结算面板（`CombatResultView`，`cl_src.lua:414059-414523`）

| 字段 | 类型 | 行号 | 缺失后果 |
|---|---|---|---|
| `star` | number 0..3 | 414287、413544 | 可选（0 = 失败样式） |
| `chiefBonus.coins` | number | 414114-414132 | 可选（内部兜底 `{}`） |
| `chiefBonus.exp` | number | 414168-414206 | 可选（`cjson.null` 有特判） |
| `arenaExpAward` | number（可负） | 414134-414157 | 可选 |
| `totalDamages` | `[?, number]`（读 `[2]`） | 414424-414427 | 仅 `cantloss` 存在时读 |
| `cantloss` | 任意非 nil | 414289-414314 | 可选 |
| `firstPerfect` | bool `true` | 414567-414570 | 可选 |
| `heroExps` | `[9×number]`（按槽位索引） | 414466-414482 | 可选 |
| `levelUpHeroes` | `[9×obj/null]` | 414483-414498 | 可选 |
| `rank` | number | 413796-413819（血战） | 血战面板可选 |
| `factor` | number | 413871-413873（血战） | 血战面板读，缺失会在 `A2_3 * factor` 上崩 |

### 7.3 数据层 / 其它面板（不在战斗播放里）

| 字段 | 类型 | 读取处 | 说明 |
|---|---|---|---|
| `campaign` | `{tid, levels:{...}, tiliEaten}` | `cl_src.lua:159514-159519`（`Model.pveCombatResult`） | 战役进度 |
| `campaignRaidsNum` | number | 159521-159526 | 扫荡次数 |
| `bonus` | `[ {coins:{tid,count}, equip:{...}, ...} ]` | 159528-159538（遍历 `handleDrop`） | **掉落列表在这里，不叫 `dropItems`** |
| `str_bonus` | `[[bonusKey, count], ...]` | `cl_src.lua:538700`（`A0_3.data.str_bonus`） | 文本型奖励 |
| `teaching` | array | 538666（`#A0_3.data.teaching`） | 传授 |
| `chief` | obj | 159457-159467（`Model.updateChief`） | |
| `chiefBonus` | `{coins, exp}` | 159429-159455（`Model.applyCombatResult`） | |
| `updatedHeroes` | `{slot: obj}` | 159469-159484 | |
| `levelUpHeroes` | `[9×obj/null]` | 159486-159505 | |
| `eventBonus` | 任意非 nil | 289253（`RaidBonusView`） | 活动加成，非 nil 时换弹窗 |
| `multiple` | number 2/3 | 289325-289341 | 2 倍 / 3 倍掉落 |
| `lottery.drop` / `lottery.show` | array / array | 289762-289772 | 组队副本翻牌 |
| `raidBonuses` / `recordedBonuses` | — | 289489-289511、289546-289547 | 组队副本 |
| `substitute_heroes` | array | 479557 | 天下（跨服）替补 |
| `result` / `serverTime` / `resetTime` / `combatNum` / `success` | — | 战斗播放器**不读**（`success` 由网络层判） | |

> **`dropItems` / `report` / `stars` 三个键在战斗回包里客户端根本不读**：
> - `dropItems` 在 `cl_src.lua` 中 **0 命中**；掉落走 `bonus`（`Model.pveCombatResult`）。
> - `report` 只出现在统计上报（`reportData`/`reportInstall`/`reportBug`），与战斗无关。
> - `stars` 读的是 `md.xuezhan.stars`（本地 `playerData`，`cl_src.lua:86700/86862/87232`），不是战斗回包字段；战斗回包里是单数 `star`。

---

## 8. 给服务端的行动清单（按收益/风险排序）

1. **不要动第 14 位**（`kaixuan_huixue`）：填 `1` 会让客户端在 `attackerHp - kaixuanAmount` 上因 `nil` 算术抛错。保持 `'0'`。
2. **免费的真伤飘字**（零协议成本）：`hdcr` 第 7 位填 `zhansha` 实际命中、第 10 位填 `$pojiOK`、第 4 位填本次是否走「无序」选目标、第 5 位填本次是否判定连击 —— 客户端会立刻飘「斩杀 / 破击 / 无序 / 连击」。
3. **连击**：在 `H-SimBattle` 里对判定连击的动作**追加一条同 side、同 slot 的 action**（新的 `hits`），而不是只改标志位。
4. **反击**：在轮次里插入 `$kindJ = '"counter"'` 的 action（单体 hits）。当前服务端没有，客户端已完全就绪。
5. **侠女特技**：补顶层 `heroineBuff`（2×5 结构）+ 可选 `heroineSuitEx` / `skillBuff`。这是唯一能让 15 种特技在战斗里出现的方式；`rounds` 没有办法承载。
6. **决战比拼内力**：要开就补 `neiliHeroes` + `neili`（4 个数字），否则保持 `[[],[]]`（现状，安全）。
7. **不要发空 round 数组**（`[]`），否则播放卡死；服务端现有 `if ($acts.Count -gt 0)` 已规避。
8. `win` 必须是**数字 1/0**；`hdcr` 必须每行 15 位字符串（第 1 位闪避用 `'0'`）。
