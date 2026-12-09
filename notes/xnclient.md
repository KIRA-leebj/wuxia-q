# 侠女（xianv / heroine*）客户端 ↔ 服务端字段契约核查

> 目标：定位「打开侠女页面时报 `bad argument #1 to 'pairs' (iterable expected, got nil)`，中断渲染，导致佩饰三格不显示」的肇事字段。
> 只读分析，未改动 `server/`、`docs/`。证据文件：`decomp/cl_src.lua`（下称 cl）、`server/server2.ps1`（下称 sv）。
> 报告里所有行号均为该文件的 1-based 行号。

---

## 0. 结论速览（最可能肇事字段排名）

| 排名 | 目标表达式 | 服务端 125 回包现状 | 崩溃点（cl 行号） |
|---|---|---|---|
| **1** | `pairs(md.heroineEquips[<装备实例id>].benefit)` | `benefit` **完全没下发**（`H-XeJ` 只发 id/tid/level/exp/value） | **242055**（侠女详情页 `updateEquips`，就是那三格）；另有 517922、359472、453052、453758、531210/531363/531596/531693、109198 |
| **2** | `pairs(md.heroines[<hid>].benefit)` / `.friendship_benefit` / `.suit_benefit` | 服务端发的是 `bonus:[]`/`bonusTp:[]`，**键名不同**；`benefit`/`friendship_benefit`/`suit_benefit` 都不存在 | **242384**（详情页 `updateBenefit`，紧跟 `updateEquips` 之后执行）；另有 108557、109138、109146、109172、363577、246646 |
| **3** | `pairs(md.heroineEquipShards)` | 服务端发的是 `heroineEquipsShards`（多一个 `s`），**拼写不匹配** | **108656**（`HeroineUtil.getEquipShardsList`，佩饰锻造/碎片列表页 361100 调用） |

**为什么第 1 名是它：** 打开侠女的「详情」页时，`HeroineDetailView.update()` 严格按 `updateEquips → updateBenefit → updateBonus` 顺序执行（cl 241830-241844）。
`updateEquips` 内部对第 1 个**已穿戴**的佩饰格子做 `pairs(md.heroineEquips[slot.id].benefit)`（cl 242050-242057）；服务端 `H-XeSlotsJ` 恰好会给穿戴格发 `{"id":"...","locked":false}`（sv 1248），所以这个分支必然进入，`benefit` 必然是 nil → 抛出错误信息与玩家看到的一字不差（`got nil`，而不是 got userdata，说明是"键不存在"而非 JSON null）。
异常发生在给该格画图标/名字**之前**（图标名在 242134-242169 才 set），循环中断 → 后续格子完全不处理 → **三格即使有数据也不显示**，与现象完全吻合。

**同一次崩溃还解释了「布阵里侠女那块变成了阵法名」**：布阵 → 「侠女」按钮 → `HeroineView.new(...)` → `HeroineDetailView.init`（构造期就调 `update()`）→ 同一个 `pairs(nil)` 抛错 → `pushFullScreen` 未执行 → 侠女页面根本没推上来，玩家看到的仍是布阵界面右侧的「当前阵法」面板。详见 **第 8 节**。

> **读本报告前必须知道的两个客户端特性**
> 1. `not_null(x)` 的实现只是 `x ~= nil`（cl 8133-8139），**挡不住 JSON 的 `cjson.null`（lightuserdata，truthy）**。所以 md 里凡是 `null` 的字段，客户端的 `not_null` 守卫全部"通过"。
> 2. 正因如此，玩家看到的 `bad argument #1 to 'pairs' (iterable expected, **got nil**)` 只能是**键根本不存在**（nil），绝不是 JSON null（那会报 `got lightuserdata`）。这是本报告把 `benefit` 类"缺字段"排在第一位、把 `currentHeroine:null` 类问题排在后面的依据。

---

## 1. 侠女/佩饰相关界面代码块清单

模块入口都是 `package.preload["scripts/game/heroine/<Name>"]`，`ccb` 为对应的界面文件。

| 模块 | 注册行 | ccb（cl 行号） | 作用 |
|---|---|---|---|
| `HeroineListView` | 246292 | `a_xianvpu_ui.ccbi` (246298) | 侠女图鉴/列表（含「是否已拥有」判断） |
| `HeroineTipView` | 241450 | `a_xianv_tip_ui.ccbi` (241456) | 侠女小面板（名字/等级/属性摘要） |
| **`HeroineDetailView`** | **241741** | **`a_xianv_xiangqing_ui.ccbi` (241747)** | **侠女详情页：ccb1/ccb2/ccb3 就是佩饰三格** |
| `HeroineUpgradeView` | 242659 | `a_xianv_shengji_ui.ccbi` (242665) | 侠女升级（消耗 ID237 等） |
| `HeroineTpView` | 243478 | `a_xianv_jinjie_ui.ccbi` (243484) | 进阶（tpLevel） |
| `HeroineTourView` | 244337 | `a_xianv_yunyou_ui.ccbi` (244343) | 云游（`md.heroineTour.*`） |
| `HeroineFriendView` | 245736 | `a_xianv_peiyang_ui.ccbi` (245742) | 培养/友情 |
| `HeroineBenefitView` | 246496 | `a_xianv_shushuxing_tip1.ccbi` (246502) | 属性汇总 tip（调 `getHeroineAllBonus`） |
| `HeroineEquipListView` | 358978 | `a_xianv_zhuangbei_liebiao_ui.ccbi` (358984) | 佩饰列表（按类型过滤） |
| `HeroineEquipTipView` | 359280 | `a_xianv_peishi_tip.ccbi` (359286) | 佩饰详情 tip（另一份副本在 136901） |
| `HeroineEquipForgeView` | 360725 | `a_xianv_zhuangbei_liebiao_ui 2.ccbi` (360731) | 佩饰/碎片 双 tab 页（**调 `getEquipShardsList`**） |
| `HeroineEquipEnhanceView` | 504044 | `a_xianv_dazao.ccbi` (504050) | 佩饰打造 |
| `HeroineEquipUpgradeView` | 531013 | `a_xianv_qianghua.ccbi` (531019) | 佩饰强化 |
| `HeroineEquipListSlotView` | 452947 | `..._node.ccbi` (452953/453661) | 列表格 |
| `HeroineEquipEnhanceSlotView` | 453655 | `..._node.ccbi` | 强化格 |
| `HeroineEquipShardSlotView` | 454093 | `..._node2.ccbi` (454099) | 碎片格 |
| `HeroineEquipFilterView` / `FilterSlotView` | 454324 / 504370 | — | 过滤器 |
| 侠女主页 tab 容器 | 131289（副本 475819） | `a_xianv_tab_ui.ccbi` | tabs = detail/upgrade/...，**131765 处 new 出 `HeroineDetailView`** |
| `SummitHeroineTipView` / `SummitHeroineEquipListView` | 517316 / 538141 | 同上 ccb（巅峰赛版） | 巅峰赛复用同一套 UI |

**入口证据（打开侠女页面即实例化详情页）：**
```lua
-- cl 131752-131773  (a_xianv_tab_ui : updateAsDetail)
if L1_3 then ... else
  L1_3 = require
  L2_3 = "scripts/game/heroine/HeroineDetailView"   -- 131765
  ...
  L2_3 = HeroineDetailView.new(L3_3 = A0_3.heroine) -- 131769-131772
  L1_3.view = L2_3
```
点击侠女头像 → `HeroineTipView.new(tid)`（cl 131478-131491）；点击详情 tab → `HeroineDetailView.new(heroine)`。

---

## 2. 侠女代码块内 `pairs(...)` / `ipairs(...)` 目标表达式全表

用脚本枚举了 heroine 相关行区间（107600-109600、131200-132950、241400-247400、358900-366200、451900-456200、475700-476950、503900-504600、517300-518700、530900-532100）内所有 `= pairs` / `= ipairs` 及紧随其后的目标行。

### 2.1 指向 md 顶层字段 / md 子对象（危险区）

| cl 行 | 目标表达式 | 服务端 125 是否下发 | 判定 |
|---|---|---|---|
| 108626-108628 | `pairs(md.heroineEquips)` | ✅ 有（sv 2879 调 `H-XeAllJ`） | OK |
| **108655-108657** | **`pairs(md.heroineEquipShards)`** | ❌ 服务端键名是 `heroineEquipsShards` | **崩溃** |
| 108861-108863 | `pairs(md.heroines)` | ✅ 有（sv 2879 调 `H-HeroinesJ`） | OK |
| 132951-132953 | `pairs(md.summit.storeItemRecord)` | ✅ summit 里有 `"storeItemRecord":{}`（sv 2418） | OK |
| **242038-242057** | **`pairs(md.heroineEquips[slot.id].benefit)`** | ❌ `benefit` 不存在 | **崩溃（三格）** |
| **242385-242387** | **`pairs(A0_3.heroine.benefit)`**（A0_3.heroine = `md.heroines[hid]`） | ❌ | **崩溃** |
| 242822-242826 | `pairs(HeroineUtil.getBenefitTable(...))` | 返回值是新表 `{}`，但被调函数内部先崩（108559） | 间接崩溃 |
| 108861-108863 | `pairs(md.heroines)`（`HeroineUtil` 内遍历所有已拥有侠女） | ✅ | OK（同表出现 2 次，非重复条目） |
| 178938-178950 | `heroines[hid].friendship_items_limit[num]`（不是 pairs，但把数字当表用） | 服务端发 `friendship_items_limit:0`（数字） | 类型不匹配（RPC 357 回包路径，服务端未实现） |
| 517906-517924 | 同 242038-242057（summit 副本） | ❌ | 崩溃 |

### 2.2 指向佩饰/侠女对象属性（同一批服务端缺字段的其它命中点）

| cl 行 | 目标表达式 | 触发界面 | 判定 |
|---|---|---|---|
| **359472-359475** | `pairs(A0_3.equip.benefit)`（equip = `md.heroineEquips[id]`，见 359331-359334） | 佩饰详情 tip（点任意一件佩饰） | **崩溃** |
| 453052-453055 | `pairs(A0_3.data.benefit)` | 佩饰列表格 node | **崩溃** |
| 453758-453761 | `pairs(A0_3.data.benefit)` | 佩饰列表格 node | **崩溃** |
| **531210-531213 / 531363-531366 / 531596-531599 / 531693-531696** | `pairs(A0_3.md.benefit)`（`A0_3.md = A1_3`，即 md.heroineEquips[id]，见 531025） | 佩饰强化页（4 处） | **崩溃** |
| 108557-108559 | `pairs(A0_3.benefit)`（`getBenefitTable(A0_3)`，入参是 md heroine） | 详情页 tab / 属性 tip | **崩溃** |
| 109138-109140 | `pairs(md.heroines[tid].benefit)` | `getHeroineAllBonus`（属性页 246534 调用） | **崩溃** |
| 109146-109148 | `pairs(md.heroines[tid].friendship_benefit)` | 同上 | **崩溃** |
| 109172-109174 | `pairs(md.heroines[tid].suit_benefit)` | 同上 | **崩溃** |
| 109198-109200 | `pairs(md.heroineEquips[equipId].benefit)` | 同上（遍历穿戴件） | **崩溃** |
| 363577-363579 | `pairs(A0_3.heroine.friendship_benefit)` | 提升 tip | **崩溃** |
| 246646-246648 | `pairs(L1_3.limited_item_benefit)` | 限时道具加成 | **崩溃** |

### 2.3 指向本地表 / cfg（安全）

`108753-108755` `pairs(cfg.heroineBonuses)`、`108919-108921` `pairs(cfg.heroineEquipsOpenLevel)`、`109117` `pairs(cfg.heroineAttrs)`、`109494-109498` `pairs(cfg.heroinesGift.items)`、`109514-109518` `pairs(cfg.heroinesTop.month)`、`132026/132047/132812/362930/363338/476403/476424/476793` `pairs(cfg.*)` 或 `pairs(A0_3.tabs)`、`244558/244817` `pairs(cfg.heroinesTour.sites)`、`246147/109365/109397/109466/242824/453636` `pairs(局部变量)`、`364908/365057/455390/455471/455905` `pairs(data.items/bonus)`（`data` 来自 RPC drop 结构）——都不受本次缺字段影响。

### 2.4 ipairs 类（当前没问题，但依赖服务端数组形态）
- 241852-241855 `ipairs(A0_3.heroine.equips)`、241941-241944 同 —— 服务端 `H-XeSlotsJ` 返回**长度恒为 3 的数组**（sv 1250），✅。
- 176134-176137 `ipairs(A0_4.equips)`（RPC 319/320 回包里 `heroine.equips`）✅。
- 109180-109182 `ipairs(heroine.equips)` ✅。
- 359609-359611 `ipairs(cfg.heroineEquipSuits[x].part_ids)`、359657-359659 `ipairs(...bonus)`、242250/242170 `ipairs(equipTypeTable())`（=`{"hat","earring","belt"}`，cl 108680-108690）✅。

---

## 3. 服务端 125 回包当前状态 vs 客户端期望结构

### 3.1 125 回包（唯一权威来源，sv 2879）
```powershell
# server2.ps1:2879（截取侠女相关段）
"heroines":' + (H-HeroinesJ $st) +
',"heroineEquips":' + (H-XeAllJ $st) +
',"heroineEquipsShards":{},"heroineBonuses":{},"heroineMonth":{},"heroineCharm":{},"heroineRank":{}' +
',"currentHeroine":' + $(if (-not $script:xnOff -and (H-Has $st 'curXn') -and $st.curXn) { '"'+[string]$st.curXn+'"' } else { 'null' }) +
',"heroineTour":{"site":1,"heroine_id":null,"finished":true},' + ...
```

### 3.2 逐字段对照

| 字段 | 服务端 125 | 客户端实际读取 | 客户端期望结构 | 结论 |
|---|---|---|---|---|
| `heroines` | `{tid: {...}}` 映射（H-HeroinesJ, sv 1315-1321） | cl 108862 `pairs(md.heroines)` | `map<tid, heroine>` | ✅ 键在；但对象内部缺 `benefit`/`friendship_benefit`/`suit_benefit`（见下） |
| 单个 heroine 对象 | sv 1312：`{"tid","level","tpLevel","exp","charm","friendLevel","friendExp","value","equips":[3],"equipShards":{},"shards":{},"bonus":[],"bonusTp":[],"friendship_items_limit":0,"states":[]}` | `heroine.equips`(241943/242275)、`heroine.benefit`(242386)、`heroine.friendship_benefit`(363579)、`heroine.suit_benefit`(109100/109173)、`heroine.bonusType/bonus/bonus2`(109154-109171)、`heroine.suit_active`(241928)、`heroine.tour_exp`(244506)、`heroine.friendship_stage`(109345)、`heroine.limited_item_benefit` | 期望 `benefit` 是 `map<att, number>`（`pairs` + `loc(att)`），`friendship_benefit`/`suit_benefit` 同构；`bonusType` 是字符串（`~= ""` 才累加） | ❌ **缺 benefit/friendship_benefit/suit_benefit**；`bonus`/`bonusTp` 客户端几乎不读（名字对不上） |
| `heroineEquips` | `map<实例id, {"id","tid","level","exp","value"}>`（H-XeJ, sv 1217-1223） | cl 359331、242038-242053、453053、531025 | 期望还含 `benefit`（map<att,number>）、`hid`（字符串，`~= ""` 表已穿）、`slot`、`locked`、`value`(359577) | ❌ **缺 benefit**（致命）、hid/slot（影响排序与归属显示，不致命） |
| 穿戴三格 | `H-XeSlotsJ`（sv 1234-1251）：`[{"id":"...","locked":false}, {}, {}]`，空格发 `{}` 而非 null（注释 sv 1246 明确说是为了避免 index userdata） | `ipairs(heroine.equips)`、`equips[i].locked`、`equips[i].id`、`unlockLevels[i]` | 长度 3 的数组 | ✅ 形态正确（空格 `{}` → `locked` nil → falsy，OK） |
| **`heroineEquipShards`** | ❌ **不存在**；服务端叫 `heroineEquipsShards`（另外 heroine 对象里还有 `equipShards`/`shards` 两个空表） | cl 108656 `pairs(md.heroineEquipShards)` | `map<shardTid, {tid,count}>`（cl 361035-361096 里用 `A0_4.tid`、`A0_4.count`） | ❌ **键名不匹配 → pairs(nil)** |
| `heroineEquipsShards` | `{}` | 客户端 **0 处引用** | — | 发的是空表且没人读 |
| `heroineBonuses` | `{}` | 客户端只读 `cfg.heroineBonuses`（cl 108462-108468、108505-108511、108754，以及 241572/286985/364597/413015/479990/517439/523463 均为 `cfg.`） | 配置表，非 md | ✅ 服务端发 `{}` 无害（但客户端要的是 cfg，cfg 里 15 行存在） |
| `heroineMonth` | `{}` | 客户端 **0 处引用** | — | ✅ 无害；月度排行走 RPC 358/359 + `md.chief.month_rank` |
| `heroineCharm` | `{}` | 客户端 **0 处引用** | — | ✅ 无害；走 RPC 361 + `chief.heroine_charm_bonus` |
| `heroineRank` | `{}` | 客户端 **0 处引用** | — | ✅ 无害；全服排行走 RPC 360 + `chief.all_rank` |
| `heroineEquipSuits` | 服务端不发（只在 cfg） | 仅 `cfg.heroineEquipSuits`（cl 359593、137211） | 配置表 | ✅ 无 md 依赖（`a_xianv_peishi_tip` 用 `equipType.suit_id` 去查 cfg，cl 359510） |
| `heroineEquipSuitAttrs` | 服务端不发 | 仅 cfg（cl 359640/359667） | 配置表 | ✅ |
| `currentHeroine` | 有 curXn 时发 `"XNxxx"`，否则 `null` | `md.currentHeroine`（cl 107222、108084-108099、108699、131691-131723、191208-191274、275859-275925、397734-397882） | 字符串 tid | ⚠️ `null` 解码成 `cjson.null`（userdata，**truthy**），而不是 nil。多数学用 `not_null()` 守卫（cl 108697、109084-109105），但凡是写成 `if md.currentHeroine then` 的会被骗过 → 后续 `md.heroines[cjson.null]` 为 nil → 可能 `attempt to index nil`。**不是本次 pairs 报错，但建议同时把 `currentHeroine` 缺失时发 `""` 或干脆不发该键** |
| `heroineTour` | `{"site":1,"heroine_id":null,"finished":true}`（sv 2879） | `tourFinished()`= `not md.heroineTour.touring`（108938-108941）；`md.heroineTour.site`（244453/244576）、`.heroine_id`（244467）、`.chance_left`（244513/244532） | 需要 `site`、`heroine_id`、`chance_left`、`touring` | ⚠️ `touring` 缺失 → `not nil` = true → 云游页永远进"已结束"分支；`chance_left` 缺失 → 显示 nil；`heroine_id:null` → cl 244470 `if hid == nil` 不成立（是 cjson.null）→ `md.heroines[cjson.null]=nil` → `A0_3.heroine=nil` → `heroine.level`(244500) 可能 index nil。**无 pairs 风险** |

### 3.3 关键代码摘录

**(a) 服务端佩饰对象构造（无 benefit）—— sv 1217-1223**
```powershell
function H-XeJ($e) {
  if (-not $e) { return 'null' }
  $tid = [string]$e.tid
  $lv = 1; if (H-Has $e 'level') { $lv = [int]$e.level }
  $c = H-CfgRow 'heroineEquips' $tid
  $v = [int][Math]::Round((H-XeValue $c $lv))
  return '{"id":"' + [string]$e.id + '","tid":"' + $tid + '","level":' + $lv +
         ',"exp":' + $(if (H-Has $e 'exp') { [int]$e.exp } else { 0 }) + ',"value":' + $v + '}'
}
```

**(b) 服务端侠女对象构造（发 bonus/bonusTp，客户端要 benefit）—— sv 1312**
```powershell
return '{"tid":"' + $tid + '","level":' + $lv + ',"tpLevel":' + $tp + ',"exp":' + $ex +
  ',"charm":' + $ch + ',"friendLevel":' + $fl + ',"friendExp":' + $fe + ',"value":' + [int][Math]::Round($val) +
  ',"equips":' + (H-XeSlotsJ $st $tid) + ',"equipShards":{},"shards":{},"bonus":[],"bonusTp":[]' +
  ',"friendship_items_limit":0,"states":[]}'
```

**(c) 三格渲染与崩溃点 —— cl 241741-242270（`HeroineDetailView`）**
```lua
-- cl 241830-241844  update() 的执行顺序：updateEquips 先跑
L2_3 = A0_3.updateEquips ; L2_3(L3_3)
L2_3 = A0_3.updateBenefit; L2_3(L3_3)
L2_3 = A0_3.updateBonus  ; L2_3(L3_3)

-- cl 241941-241945  对三格逐个处理（heroine.equips 恒为 3 元数组）
L2_3 = ipairs ; L3_3 = A0_3.heroine ; L3_3 = L3_3.equips ; ... for L5_3, L6_3 in ...

-- cl 242032-242057  格子有装备 → 取 md.heroineEquips[id] → pairs(其 benefit)  ← 崩溃
L7_3 = L6_3.id
if L7_3 ~= nil then
  if L7_3 ~= cjson.null then
    L7_3 = md.heroineEquips
    L8_3 = L6_3.id
    L7_3 = L7_3[L8_3]
    if L7_3 ~= nil then
      ...
      L8_3 = 1
      L9_3 = pairs
      L10_3 = L7_3.benefit          -- ← nil
      L9_3, L10_3, L11_3 = L9_3(L10_3)  -- ← bad argument #1 to 'pairs'
```
崩溃之后才执行 242134-242169 的 `_spIcon/_txtName/_txtLevel` 绘制，所以那一格连图标都不出现，后面两格循环也不再执行。

**(d) 详情页 updateBenefit 也崩 —— cl 242352-242388**
```lua
function L2_2(A0_3)                 -- L1_2.updateBenefit = L2_2 (cl 242439)
  ... 先隐藏 txtAttr1..3 / spAttr1..3 ...
  L2_3 = pairs
  L3_3 = A0_3.heroine
  L3_3 = L3_3.benefit               -- md.heroines[hid].benefit → nil
  L2_3, L3_3, L4_3 = L2_3(L3_3)     -- ← 第二个崩溃点
```

**(e) 碎片列表 —— cl 108651-108657**
```lua
function L1_2(A0_3, A1_3)           -- HeroineUtil.getEquipShardsList (cl 108678)
  L2_3 = {}
  L3_3 = pairs
  L4_3 = md
  L4_3 = L4_3.heroineEquipShards    -- ← 服务端字段名是 heroineEquipsShards
  L3_3, L4_3, L5_3 = L3_3(L4_3)     -- ← pairs(nil)
```
调用方：cl 361099-361103（`HeroineEquipForgeView.getEquipSlot`，碎片 tab）。

**(f) 属性汇总 —— cl 109129-109200（`getHeroineAllBonus`，cl 109326）**
```lua
L3_3 = md.heroines; L3_3 = L3_3[A0_3]           -- 109129-109131
L4_3 = pairs; L5_3 = L3_3.benefit               -- 109138-109139  ← nil
... L5_3 = L3_3.friendship_benefit              -- 109147        ← nil
... L5_3 = L3_3.suit_benefit                    -- 109173        ← nil
... L11_3 = L9_3.benefit  (L9_3=md.heroineEquips[id])  -- 109199  ← nil
```
调用方：cl 246533-246535（`HeroineBenefitView`，属性 tip）。

**(g) 强化页 —— cl 531013-531025 + 531693**
```lua
-- 531019  ccb = "UI_xianvzhuzhan/a_xianv_qianghua.ccbi"
A0_3.md = A1_3                      -- 531025：md = md.heroineEquips[id]
...
L2_3 = pairs ; L3_3 = A0_3.md ; L3_3 = L3_3.benefit    -- 531693-531695  ← 崩溃
```
同类 4 处：531210、531363、531596、531693。

---

## 4. 侠女相关 RPC：客户端调用点 / 请求 / 期望回包 / 服务端实现

> **重要前提修正**：本客户端 `mp.sendMsg(<cmd>, {...}, cb)` 里的 cmd 就是**完整 16 位号**（例如 cl 176221 `sendMsg(319, {hid,eid,index})`），
> 服务端 `$type = [int]$rest[4] * 256 + [int]$rest[5]`（sv 2750）也是完整号，两边直接对得上。
> 所以不存在"322 → 66"的换算；sv 3011/3028 里 `$type -eq 351 -or $type -eq 95` 的写法只是历史兼容，侠女这批 RPC 用原值即可。

| cmd | 客户端函数（定义行 / 发送行） | 请求字段 | 客户端期望回包字段（从回调体读出的） | 服务端 |
|---|---|---|---|---|
| **318** | `rpcSetHeroine`（176213 赋值；sendMsg 在其上方） | `{hid}` | `success`,`reason`,`heroes[]`（要重算阵容属性） | ✅ sv 4195-4223（`$script:xnOff` 时整段跳过 → 无回应） |
| **319** | `rpcHeroineWearEquip`（176296 赋值；sendMsg 319 在 176221） | `{hid, eid, index}`，`index = 界面序号-1`（176225） | `success`,`reason`,`equip`,`heroine`,`heroes` | ✅ sv 4107-4128（要求 json 含 `"eid"`） |
| **320** | `rpcHeroineTakeOffEquip`（176362 赋值；sendMsg 320 在 176304） | `{hid, index}`（0-based） | `success`,`reason`,`equip`,`heroine` | ✅ sv 4129-4148 |
| **321** | `rpcHeroineLevelUp`（176451 赋值；sendMsg 321 在 176370） | `{hid, way="talk"/"care"/"gift", times}` | `success`,`reason`,`heroine`,`usedItems[]` | ✅ sv 4149-4194 |
| **322** | `rpcHeroineTp`（176530 赋值；sendMsg 322 在 176459） | `{hid}` | `success`,`reason`,`items`(176482/485),`heroine`(176513) | ❌ **无 handler** |
| **328** | `rpcExchangeHeroine`（176976；sendMsg 328 在 176983） | `{tid}`（heroinesStore 行 id，如 XN002） | `success`,`reason`,`heroine`,`all`,`usedItems[]` | ✅ sv 4224-4261 |
| **354** | `rpcHeroineEquipLevelup`（178661；sendMsg 354 在 178668） | `{id}`（佩饰实例 id） | `success`,`reason`,`heroine`,`heroes`,`need_coins`,`equip` | ❌ **无 handler** |
| **355** | `rpcSynthesizeHeroineEquip`（178737；sendMsg 355 在 178744） | `{tid}` | `success`,`reason`,`equip` | ❌ **无 handler** |
| **356** | `rpcHeroineEquipLevelupOnceForAll`（178786；sendMsg 356 在 178793） | `{id}` | `success`,`reason`,`heroine`,`heroes`,`need_coins`,`equip` | ❌ **无 handler** |
| **357** | `rpcHeroineMakeFriend`（178862；sendMsg 357 在 178869） | `{hid, tid, num}` | `success`,`reason`,`heroine`,`heroes`,`bonus_list`,`yield_charm` | ❌ **无 handler** |
| **358** | `rpcGetHeroineMonthList`（178969；sendMsg 358 在 178976） | `{page}` | `success`,`month_rank` → 写入 `md.chief.month_rank` | ❌ |
| **359** | `rpcGetHeroineMonthBonus`（179000；sendMsg 359 在 179007） | `{}` | `success`,`drops[]` | ❌ |
| **360** | `rpcGetHeroineAllList`（179036；sendMsg 360 在 179043） | `{page}` | `success`,`all_rank` → `md.chief.all_rank` | ❌ |
| **361** | `rpcGetHeroineCharmBonus`（179067；sendMsg 361 在 179074） | `{tid}` | `success`,`drops[]`,`heroine_charm_bonus` | ❌ |
| **362** | `rpcHeroineUseLimitedItem`（179114；sendMsg 362 在 179121） | `{hid, tid}` | `success`,`reason`,`heroine`,`heroes` | ❌ |

**客户端调用点（UI → RPC）：**
| 界面 | 调用 |
|---|---|
| 侠女详情/列表 | cl 453396 `rpcHeroineWearEquip(heroineId, equip.id, equipIndex)`；453426 `rpcHeroineTakeOffEquip(heroineId, equipIndex)` |
| 侠女升级页 | cl 243414 `rpcHeroineLevelUp` |
| 进阶页 | cl 244303 `rpcHeroineTp` |
| 培养/友情页 | cl 245853 `rpcHeroineMakeFriend` |
| 设置助战 | cl 132255 `rpcSetHeroine`（a_xianv_tab_ui） |
| 兑换页 | cl 365097-365101 `rpcExchangeHeroine(data.tid)` |
| 佩饰强化页 | cl 531707 `rpcHeroineEquipLevelup(A0_3.id)`；531934 `rpcHeroineEquipLevelupOnceForAll` |
| 佩饰合成 | cl 454245-454247 `rpcSynthesizeHeroineEquip(data.tid)`（列表 node2） |
| 排行榜 | cl 362355 `rpcGetHeroineMonthList`；362627 `rpcGetHeroineAllList`；454828 `rpcGetHeroineMonthBonus`；455300 `rpcGetHeroineCharmBonus` |
| 限时道具 | cl 338087 `rpcHeroineUseLimitedItem` |

---

## 5. 佩饰强化 / 合成界面（客户端期望的请求-回包契约）

### 5.1 强化 `HeroineEquipUpgradeView`（cl 531013，`a_xianv_qianghua.ccbi`）
- 入参：`A0_3.md = A1_3`（531025），即 `md.heroineEquips[实例id]` 对象；界面读 `md.tid/level`（531119-531201）与 **`md.benefit`（4 处 pairs）**。
- 消耗：`HeroineUtil.getUpgradeCoins(A0_3.md)`（531103-531107），用 `md.chief.coins` 比较；上限 `HeroineUtil.maxEquipLevel()`（531090，来自 `#cfg.heroineEquipsLevelup.equipsLevelup + 1`，cl 108946-108956）。
- 请求：`rpcHeroineEquipLevelup{id}`（531707-531708）；一键多次：`rpcHeroineEquipLevelupOnceForAll{id}`（cl 531934 附近）。
- 期望回包（cl 178672-178730 / 178797-178860）：`success`, `reason`, `heroine`, `heroes`, `need_coins`（客户端用 `chief.coins -= need_coins` 自减）, `equip`（更新后的佩饰对象）。
- 服务端：**无 354/356 handler** → 客户端按钮永远等不到回调（表现为无反应/一直转）。
- 客户端还会从 `md.heroineEquips[id]` 读 `hid`/`slot` 做穿戴归属判断（359115-359163 排序器），`benefit` 做加成列表 → 都缺。

### 5.2 合成 `HeroineEquipForgeView`（cl 360725，`a_xianv_zhuangbei_liebiao_ui 2.ccbi`）
- 双 tab：`equip`（`updateAsEquip`，用 `HeroineUtil.getEquipList` → `pairs(md.heroineEquips)` ✅）与 `shard`（`updateAsShard`/`getEquipSlot` → `HeroineUtil.getEquipShardsList` → `pairs(md.heroineEquipShards)` ❌）。
- 碎片格子读 `shard.tid`、`shard.count`，映射配置 `cfg.heroineEquipShards[tid].compose_tid` → `cfg.heroineEquips[compose_tid]`（cl 361037-361044、361076-361096）。
- 请求：`rpcSynthesizeHeroineEquip{tid}`（cl 454245-454247，tid = 碎片 tid）。
- 期望回包（cl 178748-178782）：`success`, `reason`, `equip`（合成出的佩饰对象，走 `updateHeroineEquip`）。
- 服务端：**无 355 handler**；且 125 里碎片容器的键名也不对。

### 5.3 佩饰详情 tip `HeroineEquipTipView`（cl 359280 / 副本 136901）
- 读 `md.heroineEquips[id]`（359331-359334）、`equip.tid/level/value`（359356-359392、359577）、**`pairs(equip.benefit)`（359472-359475）**、`cfg.heroineEquipSuits[equipType.suit_id]`（359593）。
- 按钮：`btnSuit` 仅当 `suit_id ~= ""` 时可见（359508-359519）。

---

## 6. 修复建议（只给建议，未改动任何文件）

服务端侧（最小改动、风险最低，改 2 个 JS 构造器即可同时救 3 个排名）：
1. `H-XeJ` 增加 `benefit` 字段，按客户端期望输出 `map<att, number>`，例如用 `cfg.heroineEquips[tid].bonus`（`[{att,base,growth}]`）算成 `{"dp": 124, "hp": 110}`；同时补 `hid`、`slot`（取 `$e.hid`/`$e.slot`，空字符串表示未穿戴）。
2. `H-HeroineJ` 增加 `benefit`、`friendship_benefit`、`suit_benefit` 三个 map（可由 `cfg.heroines[tid].benefit` 现算，`friendship_items_limit` 改发 `{}` 或 map 而不是数字 0），另补 `bonusType`（字符串，取 `cfg.heroines[tid].bonusType`）并把 `bonus`/`bonusTp` 改成客户端要的类型 —— 客户端把 `heroine.bonus` 当**数字**做加法（cl 109154-109171），当前服务端发的是空数组 `[]`，修完 `benefit` 后这里会接着报 `attempt to perform arithmetic on a table value`。详见 8.7。
3. 125 回包里把 `"heroineEquipsShards":{}` 改名/复制为 **`"heroineEquipShards":{}`**（或两个键都发），匹配客户端拼写。
4. 顺手把 `heroineTour` 补成 `{"site":1,"heroine_id":"","chance_left":0,"touring":false,"finished":true}`，并把 `currentHeroine` 从 `null` 改成 `""`（避免 cjson.null 的 truthy 陷阱）。
5. 若要让强化/合成按钮可用，还需实现 354/355/356（以及可选的 322/357/358-362）：354/356 回 `{success,heroine,heroes,need_coins,equip}`，355 回 `{success,equip}`。

客户端侧备选（若不想改服务端，需改 APK 里的 Lua）：
- 把 `pairs(x)` 改成 `pairs(x or {})`：最小命中集合是 cl **242055**、**242384**、**108656**、**531693/531596/531363/531210**、**359472**、**453052/453758**、**109138/109146/109172/109198**、**108557**、**363577**、**517922**。
- 或把 `md.heroineEquipShards` 改成 `md.heroineEquipsShards`（cl 108656）—— 但注意服务端那份永远是 `{}`，碎片界面仍是空的。

---

## 8. 布阵界面侠女串味（「侠女显示成了阵法名」）专题

### 8.1 结论先说

**没有「客户端把侠女对象当阵法解析」的代码路径。** 布阵界面里侠女区块的数据源只有 `md.heroines` + `md.currentHeroine`，阵法区块只读 `md.formations` + `md.currentFid`，两者在客户端**零交叉**（见 8.3 的三项取证）。
「侠女显示成了当前阵法名」是**观感**，真实机理是：布阵里点「侠女」按钮 → 客户端 `pushFullScreen(HeroineView…)` → `HeroineView` 内部实例化 `HeroineDetailView` → 其 `init` 里就调用 `update()` → `updateEquips` 撞上 `pairs(nil)`（第 0 节排名 1）抛错 →
**构造函数就炸了，`pushFullScreen` 根本没执行 → 侠女页面没被推上来，屏幕上留在原地的仍是布阵界面**，而布阵界面右侧面板正显示「当前阵法：×××阵」。
即：**同一处 `pairs(md.heroineEquips[id].benefit)` 崩溃，同时解释了「佩饰三格不显示」和「侠女那块变成了阵法名」**。

附带确认的两件事：
- 布阵里侠女永远显示「当前未使用侠女」是因为服务端 `curXn` 是空串（见 8.5），不是渲染错误。
- 客户端里**没有任何**「按 tid 去 formations/summits 查名字」的侠女路径（见 8.3）。

### 8.2 布阵界面的结构与侠女渲染链

布阵主界面 = `DeployFighterView`（cl 190346-192150，ccb `UI_buzhen/a_buzhen_chuzhan_ui3.ccbi`），四个 tab（cl 190484-190503）：
`funcs = {updateAsBuZhen, updateAsZhenFa, updateAsZhuwei, updateAsKoujue}` / `btns = {btnBuzhen, btnZhenfa, btnZhuwei, btnKoujue}`。
四个 tab 共用**同一个** `mcChuzhan` 面板（cl 190431-190441 把 `mcChuzhan` 挂到 rootNode）。

`mcChuzhan` 上并存的标签（同一块面板）：
| 标签 | 内容 | 代码 |
|---|---|---|
| `mcChuzhan_txtZhenfaName` | **当前阵法名** | 190919-190944（`FormationUtil.setName(cfg.formation(md.formations[md.currentFid].tid), node)`） |
| `mcChuzhan_txtFront/txtMiddle/txtBack(+Val)` | 阵法属性 | 190924-190934 |
| `mcChuzhan_txtNoFormation` | 「无阵法」 | 190935-190939 / 191004-191013 |
| `mcChuzhan_txtHeroineName` | **侠女名** | 191244-191249（`HeroineUtil.setName(node, md.currentHeroine)`） |
| `mcChuzhan_ccbIcon` | 侠女头像 | 191250-191256 |
| `mcChuzhan_txtNoHeroine` | 「当前未使用侠女」 | 191307-191311 |
| `mcChuzhan_btnHeroine` / `btnHeroineExchange` / `txtBtnHeroineName` | 侠女按钮 | 191196、191320-191354、192107、192145 |
| `mcChuzhan_txtZhuwei` / `txtChenghao` | 助战(小伙伴)/称号 | 190550-190594 |

侠女区块的显示条件（`updateHeroineInfoAsEnabled`，cl 191194-191313）是**三层非空判断**：
```lua
-- cl 191201-191218
if not_null(md.heroines) then                      -- ①
  if not_null(md.currentHeroine) then               -- ②
    if not_null(md.heroines[md.currentHeroine]) then-- ③  ← 当前失败在这一层
      ... setName / setIcon ...
    end
  end
end
-- 任一不满足 → cl 191286-191311：隐藏 txtHeroineName / ccbIcon / spLeft / spRight，显示 txtNoHeroine
```

点「侠女」按钮的流程（cl 192045-192107 → `HeroineUtil.findDisplayHeroine`）：
```lua
L2_3 = HeroineUtil.findDisplayHeroine()      -- 192082-192084
if L2_3 ~= "" then                            -- 192085
  if not_null(L2_3) then                      -- 192086-192089
    require "scripts/game/heroine/HeroineView"
    ui.pushFullScreen(HeroineView.new(L2_3.tid, "detail"))   -- 192093-192101
```
`findDisplayHeroine`（cl 108835-108911）：`currentHeroine` 取不到时**回退**到把 `md.heroines` 的 tid 收集起来、按 tid 第 3-5 位数字排序后的第一个（cl 108858-108909）→ 本存档是 `AH002`（圣女）。

`HeroineView`（cl 131289 起，ccb `a_xianv_tab_ui.ccbi`）= 侠女全屏页，tabs `detail/upgrade/tp/tour/friend`（131308-131341）。
`updateAsDetail`（cl 131741-131788）：首次进入时 `require HeroineDetailView` → `HeroineDetailView.new(A0_3.heroine)`（131764-131773）。
`HeroineDetailView.init`（cl 241756-241770）**在构造期就调用** `initText → slotUnlockLevels → initEquips → update()`，
而 `update` = `updateEquips → updateBenefit → updateBonus`（cl 241830-241844），`updateEquips` 第一件已穿戴佩饰就会 `pairs(md.heroineEquips[slot.id].benefit)`（cl 242050-242057）→ **抛错**。

→ 因为 `HeroineView.new(...)` 是 `pushFullScreen(...)` 的**实参**（192096-192101），构造抛错 ⇒ `pushFullScreen` 不执行 ⇒ 侠女页没出现，玩家看到的还是布阵界面（右侧「当前阵法」仍在显示）⇒ 主观上就是「侠女那块显示成了阵法」。

### 8.3 为什么可以断定「不是数据源串味」（三项取证）

1. **`md.currentFid` 与 `md.currentHeroine` 在整份 cl 里零交叉**：脚本扫描所有 `currentFid` 出现处，其后 3 行内出现 `heroine` 的：**0 处**；所有 `currentHeroine` 出现处，其后 3 行内出现 `formations/currentFid` 的：**0 处**。
2. **客户端唯一的「阵法名 → 文本节点」渲染器是 `FormationUtil.setName`，共 12 个调用点，目标节点全部是阵法节点**，没有任何 heroine/xianv 节点：
   | cl 行 | 目标节点 | 所属界面 |
   |---|---|---|
   | 84286 | （登录界面） | a_denglu_ui_line2 |
   | 133873 | `txtName` | a_zhenfa_tip_ui（阵法 tip） |
   | **190919** | `mcChuzhan_txtZhenfaName` | 布阵（DeployFighterView） |
   | 270737 | `rightFormation_txtZhenfaName` | RaidHeroesSelectView |
   | 275613 | `mcChuzhan_txtZhenfaName` | TianxiaDeployView（段位赛布阵） |
   | 322972 | `txtName` | FormationView（阵法升级） |
   | 397603 | `txtFormationName` | SummitDeployView（巅峰布阵） |
   | 425237 | `txtName` | FormationSlotView（阵法列表格） |
   | 445449 / 493182 | `txtName` | 回收/参悟格 |
   | 496098 | `txtName` | FormationUpgradeSlotView |
   | 516727 | `txtName` | SummitFMFormationView |
   同理 `HeroineUtil.setName` 的入参只可能是侠女 tid（内部 `cfg.heroines[tid].name` → `loc()`，cl 107715-107739）。
3. **`md` 里没有任何跨表字段**：`md.heroines[tid]` 无 `name`/`formation` 字段（名字全靠客户端 cfg）；`md.formations[id]` 无 `heroine` 字段。所以即使想串，也没有可串的字段。

> 若真的看到「侠女位置出现阵法名文字」，只可能来自 **UI 节点复用/层叠**（侠女块被隐藏后露出下面的阵法块），或者 **服务端 `xn`/`curXn` 被写进了阵法 id**（此时不是显示名字的问题，而是 `cfg.heroines["F901"]` 为 nil → 直接 `attempt to index a nil value`）。当前存档已核：`xn` 的键是 `AH002/AH005/AH023…`（正常侠女 tid），`curXn:""`、`forms:[{"id":"F901","tid":"FA001","level":2}]`、`fid:"F901"`——**没有串**（`server/state.json`）。

### 8.4 关于「天罡北斗阵」这个名字

- 全仓库（`decomp/`、`server/`、`notes/`、`docs/` 等所有文本文件）搜索 `天罡北斗阵`：**0 命中**。
- 客户端配置里 `formations` 的 `FA001` 名字是「**五行八卦剑阵**」：`decomp/cfg/formations.txt` 第 2 行 `FA001 {"tid":"FA001","name":"str_FA001_name",...}` + `decomp/cfg/strings.json:8632` `"str_FA001_name": "五行八卦剑阵"`。
- 服务端读的 cfg 就是同一份：`server2.ps1:245-258` `$p = Join-Path $rootDir ('decomp\cfg\' + $name + '.txt')`，`H-CfgRow 'formations'` 也走这里 → 服务端与客户端不会出现两套阵法名。
- 因此「天罡北斗阵」大概是口述时的名称偏差（或来自别的游戏/记忆）；实际屏幕上能出现的当前阵法名是「五行八卦剑阵」（也见 `notes/r61_buzhen.png` 截图右侧「当前阵法 → 五行八卦剑阵」）。

### 8.5 连带问题：侠女永远「当前未使用」+ `not_null` 只判 nil

1. `server/state.json`：`"curXn":""`（空串，且**该键存在**）。服务端 125 回包条件 `-not $script:xnOff -and (H-Has $st 'curXn') -and $st.curXn`（sv 2879），PowerShell 里空串为假 → 发 `"currentHeroine":null`。
2. 客户端 `HeroineUtil.isEnabled()` 只看 `game.location ~= "overseas"`（cl 107686-107694），**日服/海外开关之外永远为真，与服务端 `xnOff` 不同步**；所以客户端侠女 UI 一直是开的，而服务端的侠女助战是 PARKED（sv 135-136）、`rpcSetHeroine` 在 `$script:xnOff` 时整段跳过（sv 4195）→ 玩家点了也设不上。
3. **`not_null` 的定义只是 `x ~= nil`**（cl 8133-8139）：
```lua
function L1_2(A0_3)
  L1_3 = A0_3 ~= nil
  return L1_3
end
not_null = L1_2
```
JSON 的 `null` 在 Lua 侧是 `cjson.null`（lightuserdata，**truthy**），所以 `not_null(cjson.null)` = **true**！
⇒ 布阵界面第 ② 层守卫（`not_null(md.currentHeroine)`）通过了，只有第 ③ 层 `md.heroines[cjson.null]` = nil 才拦住 → 最终走「无侠女」分支；凡是漏写 `not_null` 的地方（`if md.currentHeroine then`）会一路走到 `md.heroines[md.currentHeroine].xxx` → `attempt to index a nil value`。
⇒ 同理 `heroineTour.heroine_id` 收到 `null` 时，cl 244467-244479 的 `if hid == nil` 不会回退到 `parent_heroine`，`A0_3.heroine` 变 nil，后续 `heroine.level`（244500）有 index nil 风险。

### 8.6 「同一处崩溃解释两个现象」的自检清单（给修 bug 用）

| 现象 | 期望修复后 |
|---|---|
| 布阵 → 点「侠女」无反应 / 页面不出（看到的是布阵界面残留的「当前阵法」） | `HeroineDetailView.new` 不再抛错 → `HeroineView` 正常 push |
| 侠女详情页佩饰三格空 | `updateEquips` 能把 `md.heroineEquips[id].benefit` 画成 txtBonus1/2 |
| 侠女详情页属性区空 | `updateBenefit` 的 `heroine.benefit` 有值 |
| 侠女强化页/佩饰 tip 打不开 | 同理 `benefit` 补齐 |
| 布阵侠女栏「当前未使用侠女」 | 需要服务端 `curXn` 有值（`rpcSetHeroine` 生效或默认给一位侠女） |

### 8.7 服务端应补的最小数据（针对布阵/侠女串味）

1. `H-HeroineJ`（sv 1312）补 `benefit` / `friendship_benefit` / `suit_benefit`（`{att: number}`），并把 `bonus`/`bonusTp` 从**数组**改成客户端要的**数字**（客户端 `L2_3[bonusType] = L2_3[bonusType] + heroine.bonus`，cl 109154-109171，数组会报 arithmetic on table）；补 `bonusType`（取 `cfg.heroines[tid].bonusType`，客户端从 md 读，不回退 cfg）。
2. `H-XeJ`（sv 1217-1223）补 `benefit`、`hid`、`slot`。
3. 125 回包把 `heroineEquipsShards` 复制/改名为 `heroineEquipShards`（客户端拼写，cl 108656）。
4. `currentHeroine` / `heroineTour.heroine_id` 不要发 `null`，改发 `""`（因为 `not_null` 挡不住 `cjson.null`）；或干脆在 `curXn` 为空时默认取已拥有的第一位侠女（`xn` 的第一个键），这样布阵的侠女栏、`findDisplayHeroine`、`HeroineView` 都能正常工作。
5. 若要真正启用侠女助战：去掉 `$script:xnOff` 对 318 的屏蔽（sv 4195），并让 `H-XnFlat` 真正把加成算进阵容（sv 1178-1200 已备好）。

---

## 9. 取证方法备注
- `decomp/cl_src.lua` 共 556403 行；本报告用 `grep` 关键字定位 + `read` 分段读上下文，未整体加载。
- 同一批 UI 在 cl 里有两份副本（例：`a_xianv_tip_ui` 241456 与 517316；`a_xianv_peishi_tip` 136901 与 359286），修 bug 时**两份都要改**（242055 ↔ 517922）。
- `pairs` 目标表达式是通过脚本枚举 `= pairs` 后一行的三条指令还原的（指令顺序即 Lua 表达式求值顺序）。
