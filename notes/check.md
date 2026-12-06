# 检查记录（2026-12-06）

## 第一批：官方客户端（已结束）
| 文件 | 大小 | SHA256 | 结论 |
|---|---|---|---|
| com.kunlun.onemobile.wxqzcncbt.apk | 191.9 MB | D643B9E9D97E1A78… | 关服前官方客户端 v7.0.0.1 |
| com.kunlun.onemobile.wxqzcncbt (1).apk | 191.9 MB | D643B9E9D97E1A78… | 与上者字节相同 |

- 崩溃：`UnsatisfiedLinkError: libcoclua.so has text relocations`
- 根因：老 Cocos2d-x 引擎库非 PIC 编译，Android 6.0+（targetSdk≥23）拒绝加载

## 第二批：四个"私服/福利服"改包
| 文件 | 大小 | 包名 | 特征 |
|---|---|---|---|
| 米粒游盲盒版加速版.apk | 185.3 MB | com.wxqzmhscb.mly | 万娱(wancms) SDK，权限最少 |
| 武侠Q传升级送万充.apk | 196.7 MB | com.wxqzsjswc.mly | 万娱 SDK，带 umeng/头条统计 |
| 武侠q传巅峰开局版本.apk | 190.5 MB | com.wxqzsdfkj.mly.pk | quicksdk，要 SEND/READ_SMS、CALL_PHONE |
| 武侠Q传送明教弟子.apk | 202.4 MB | com.wxqzsmjdz.hy | quicksdk，要 SEND/READ_SMS、CALL_PHONE |

- 四个包同一套引擎（libcoclua.so + libqkcheck.so），原生启动全部闪退，原因同第一批
- 共同权限：INTERNET、READ_PHONE_STATE、SYSTEM_ALERT_WINDOW、REQUEST_INSTALL_PACKAGES
- 两个包要求读发短信、打电话（计费/短信验证码套路），不建议在真机上运行

## 突破：改 targetSdk 后能跑
- 用便携 JDK17 + apktool 2.9.3 解包，`apktool.yml` 里 targetSdkVersion 26 → 22
- apktool 重建 + uber-apk-signer 重签（v1/v2/v3），装进 MuMu 成功启动
- 日志确认：`target_sdk_version=22 ... allowing for now because this app's target API level is still 22`
- 画面正常，进入开屏，问题只剩服务器

## 服务器全部死亡
- 客户端实际拨号：`game.btq14.jianguogame.com:8081`（抓到 SYN_SENT，对端无响应）
- 配置源 `assets/files/cl.lc` 内各渠道地址实测：
  - game.btq14.jianguogame.com —— 无 A 记录
  - game-wxqz8.648sy.com → 49.233.15.44，仅 443 开（网站），8081 关闭
  - nd1124.cocs.firevale.com / cmge.jd.cocs.firevale.com → 119.3.169.32，全端口无响应
  - st.klkk.firevale.com —— DNS 失败
- 用 hosts 劫持把域名指到 49.233.15.44 与 120.25.249.132，游戏从"连接失败"推进到"正在与服务器建立连接"，随后超时退回 —— 说明劫持生效，但目标机没有游戏服

## 结论
- 客户端本身可以救活（targetSdk 补丁有效）
- 但这批私服全部关停，没有任何可连的后端；要玩只能自己实现服务端，工程量远超合理范围
- 改好的包：`build\signed\mly-patched-aligned-debugSigned.apk`（可留档）
