# 武侠Q传 单机复活（假服务器 + 修改版 APK）

把已停服的手游《武侠Q传》跑在 MuMu 模拟器上，用一个本机 PowerShell 假服务器代替官方服务器。
客户端基于"米粒游盲盒版"渠道包（`com.wxqzmhscb.mly`，6.0.0.43，2022-02 构建）修改。

最后更新：2026-12-07

## 一分钟上手

1. MuMu 模拟器里安装修改后的 APK：本机在 `build\signed5\mly-nolimit-aligned-debugSigned.apk`；
   GitHub 上在 [Releases](https://github.com/KIRA-leebj/wuxia-q/releases)
   （`wuxiaq-mly-6.0.0.43-modified.apk`，191 MB，超过仓库单文件上限所以不在代码里）。
2. 在 PowerShell 里运行：

   ```powershell
   C:\Users\leebj\Documents\Claude\wuxia-q\tools\restart.ps1
   ```

   它会：检查并重启假服务器 → 恢复模拟器的 hosts 映射和 adb 端口转发 → 启动游戏 → 自动点到主城。
3. 之后直接在模拟器里玩。存档在 `server\state.json`，服务器日志在 `notes\server.log`。

常用参数：`-Fresh` 删档开新号；`-Fight` 进主城后顺手打一场；`-NoLogin` 只启动不点。

## 目录

| 路径 | 内容 |
|---|---|
| `server\server2.ps1` | 假服务器（TCP 8081），全部游戏逻辑都在这一个文件里 |
| `server\state.json` | 存档；`state.before-*.json` 是各次测试前的备份 |
| `tools\restart.ps1` | 一键重启服务器 + 游戏 |
| `tools\gt.ps1` | 测试助手：点击 → 等待 → 截图 → 打印 Lua 报错和服务器新日志 |
| `tools\cfgdump.ps1` | 把游戏配置库解密导出到 `decomp\cfg\*.txt` |
| `tools\subfields.ps1` | 查客户端从某个字段读哪些子字段 |
| `tools\patchstr.ps1` | 改语言包（名字、说明文字） |
| `tools\remap_ops.ps1` | Lua 字节码 opcode 重映射（反编译前置步骤） |
| `decomp\cfg\` | 解密后的全部配置表（弟子、装备、关卡、敌人、修炼……） |
| `docs\` | 技术笔记、功能状态、版本对比、工作总结 |
| `tools\release.ps1` | 把大文件（APK）传到 GitHub Release |
| `build\mly\` | apktool 解包后的客户端工程（只在本机，不进仓库；可由 APK 重新解出） |

不在仓库里、需要自己准备的第三方工具：JDK 17、`apktool.jar`、`uber-apk-signer.jar`、`unluac.jar`
（本机在 `tools\` 下）。只玩游戏用不到它们，重新打包 APK 或反编译时才需要。

## 我定的规则（服务器已照做）

- 新号默认：掌门 71 级、弟子 220 级上限、元宝 100 万、VIP = GM6、声望 1000 万。
- 每场战斗随机掉落（元宝 / 装备 / 经验），关卡奖励按配置表 ×1~3。
- 寻访无倒计时，每次扣元宝 10 / 100 / 300。
- 礼包不限购（每次买完把已购记录清零）。
- 修炼场刷新永远免费、修炼必定成功。

## 功能状态（2026-12-07）

详见 [docs\功能状态.md](docs/功能状态.md)。概括：

- 已通并实测：登录、主城、闯关、**战斗动画**、战报、掉落、升级、寻访、商城/礼包/宝箱、魂魄招募、
  布阵、阵法使用与升级、弟子详情全部 6 个页签（缘分、经脉、内修、闭关都能操作）、弟子觉醒、魂石佩戴与洗练、
  巅峰属性、穿/脱装备、装备/卸下武功（长按卸下）、武功修炼、天赋修炼、弟子修炼场、装备强化 / 一键强化、
  论剑页面（无对手）。
- 代码写好但还没接入、没测：装备的重铸、强化清除、精气锁链、宝石、进阶，武功的进阶、洗练
  （草稿在 `notes\patch\`，接入方法见功能状态文档的"进行中"一节）。
- 能打开但服务器没做逻辑：奇遇、副本活动、巅峰争霸、重峦山、掠夺、恩怨、助手、聊天。
- 明确没做：GM 充值（按要求跳过）、论剑对战、扫荡、十连寻访。

## 文档

- [docs\技术笔记.md](docs/技术笔记.md) — 协议、战报格式、RPC 表、存档字段、调试方法、APK 改了什么
- [docs\功能状态.md](docs/功能状态.md) — 每个功能的状态和测试结果
- [docs\版本对比.md](docs/版本对比.md) — 手头 9 个安装包的对比，为什么不换到"7.0.0.1"
- [docs\工作总结-2026-12-07.md](docs/工作总结-2026-12-07.md) — 这一晚做了什么
