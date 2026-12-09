$p = (Resolve-Path 'docs/功能状态.md').Path
$s = [IO.File]::ReadAllText($p, [Text.Encoding]::UTF8)
$add = "# 2026-12-10 更新（九项需求）`r`n`r`n详细说明见 工作总结-2026-12-10-九项需求.md，这里只改状态：`r`n`r`n| 功能 | 状态 | 备注 |`r`n|---|---|---|`r`n| 闭关二重潜能值 / 巅峰等级 | 已通 | potentialLevel / potentialValue 进属性公式，协议验证通过 |`r`n| 二重圆满转生 | 已通（协议） | 二重 20 阶 + ID099x10 -> 三重，缘分切新表；界面没实机点 |`r`n| 秘籍 / 藏经阁 | 能打开（协议全通） | 翻页 / 升级 / 刷新 / 赠予按客户端真实格式重写，数值接进战斗；界面待实机 |`r`n| 侠女套装 / 好感 / 送礼 | 已通（协议） | 加成全队平铺；359/361/362 客户端不读，不做 |`r`n| 论剑实时排行 | 已通 | 前 10 是服务器真榜，自己的名字按声望插到对应格 |`r`n| 真实注册 / 登录 | 已通 | RPC 2 / 3 + server/accounts.json |`r`n| 头像选择 | 已通 | RPC 344 写 asset_id |`r`n`r`n"
[IO.File]::WriteAllText($p, $add + $s, (New-Object Text.UTF8Encoding($false)))
'done'
