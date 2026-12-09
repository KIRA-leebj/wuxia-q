# RPC 全量核对结果

客户端一共有 **316** 个 rpc 函数；服务端有 **150** 个 type 处理器 + **29** 条归一化映射。
**未覆盖：161 个**（其中核心玩法相关 **43** 个）。

## 一、核心玩法相关（建议优先补）

| 客户端号 | 名称 | 说明 |
|---|---|---|
| 53 | `rpcCombat` |  |
| 75 | `rpcComposeParts` | 碎片合成 |
| 80 | `rpcBuyPveCombat` | 购买PVE次数 |
| 98 | `rpcGetSystemMails` | 系统邮件 |
| 103 | `rpcCollectQuestBonus` | 收集任务奖励 |
| 106 | `rpcUseItem` | 使用道具（核心！） |
| 107 | `rpcBuyTeachingItem` | 购买传功道具 |
| 108 | `rpcRedeemTeachingExp` | 兑换传功经验 |
| 109 | `rpcRedeemLevelupReward` | 领取升级奖励 |
| 111 | `rpcProtectTonglao` |  |
| 113 | `rpcRedeemTonglaoCombatBonus` |  |
| 119 | `rpcRedeemContinousRewards` | 连登奖励 |
| 121 | `rpcXueZhanCombat` | 血战 |
| 123 | `rpcRedeemXueZhanRankingBonus` |  |
| 131 | `rpcRedeemCdkey` | 礼包码 |
| 132 | `rpcRedeemSoul` | 兑换魂魄 |
| 142 | `rpcRedeemCreditActiveBonus` |  |
| 143 | `rpcRedeemJuxianSoul` |  |
| 145 | `rpcCantLossCombat` | 不败之战 |
| 147 | `rpcRedeemCantLossBonus` |  |
| 151 | `rpcRedeemCantLossHero` |  |
| 152 | `rpcRefreshCantLossHero` |  |
| 153 | `rpcRedeemInviteBonus` |  |
| 157 | `rpcRedeemCreditEventBonus` |  |
| 158 | `rpcBuyYueka` | 购买月卡 |
| 165 | `rpcRedeemCreditRankBonus` |  |
| 170 | `rpcBuySoulStoreItem` | 魂魄商店购买 |
| 180 | `rpcBuyGmarketItem` | GM商店购买 |
| 202 | `rpcRedeemFirevaleBonus` |  |
| 206 | `rpcRedeemWulinRewards` |  |
| 210 | `rpcGetWulinCombatReplayData` |  |
| 221 | `rpcWulinRedeemGuessBonus` |  |
| 225 | `rpcBuyDshopItem` | D商店购买 |
| 242 | `rpcAddBiguanExp` | 闭关加经验 |
| 257 | `rpcRedeemVipHero` |  |
| 258 | `rpcXueZhanRedeemFixedBonus` |  |
| 264 | `rpcBuyGroupBuyItem` |  |
| 265 | `rpcRedeemGroupbuyBonus` |  |
| 281 | `rpcSynchronizeBookStore` | 秘籍同步 |
| 283 | `rpcGetMineEvent` | 矿洞事件 |
| 284 | `rpcMine` | 矿洞挖矿 |
| 285 | `rpcMineReset` | 矿洞重置 |
| 323 | `rpcSummitHeroineWearEquip` | 巅峰赛侠女穿戴 |

## 二、不需要实现的（登录渠道/支付/活动）

登录渠道 40+ 个（rpcLoginXXX / rpcVerifyXXX）、订单号（rpcGenXXXOrderId）、
没做的活动系统（血战/封神/云镖/武林/探索/聚仙阁/镇龙/矿洞）、
以及客户端启动握手（rpcUpdate/rpcRegister/rpcInitGameData/rpcFtueStep）。

完整清单见 `notes/rpc_missing.txt`（161 条）。

## 三、重要说明（读这份报告前必看）

**本报告的「缺失」判定不完全可靠**，原因有两个：

1. **服务端还残留在用「低字节」的老写法**。例如 `rpcUseMultiItem`（客户端 316）在服务端是用
   `$type -eq 60` 处理的（316 & 0xFF = 60）——本扫描器只认 `$type -eq 316`，会误判成缺失。
2. **归一化表里的映射**已纳入计算，但少数处理器用的是复合条件（如 `$type -eq 35 -and ...`），
   可能漏判。

**正确的用法**：把这份清单当「**排查候选表**」，逐条用协议实测确认，不要直接当成 bug 列表。

## 四、已确认真正缺失的（实测 0 处处理器）

| 客户端号 | 名称 | 影响 |
|---|---|---|
| 106 | `rpcUseItem` | 使用道具（核心功能） |
| 107 | `rpcBuyTeachingItem` | 购买传功道具 |
| 242 | `rpcAddBiguanExp` | 闭关加经验 |
| 281 | `rpcSynchronizeBookStore` | 秘籍同步 |
| 283 | `rpcGetMineEvent` | 矿洞事件 |
| 323 | `rpcSummitHeroineWearEquip` | 巅峰赛侠女穿戴 |

## 五、修复模板（照这个改）

在 `server2.ps1` 的归一化 switch 里加一行即可把客户端编号接到已有处理器：

```powershell
291  { $type = 35 }   # rpcTpEquip  装备进阶（已修）
```

若服务端完全没有对应处理器，则需要新写一个 `if ($type -eq N) { ... }` 分支。

## 六、本轮已修

| 客户端号 | 名称 | 修法 |
|---|---|---|
| **291** | rpcTpEquip 装备进阶 | 加映射 `291 -> 35`，青冥剑 +4→+8 实测通过 |
