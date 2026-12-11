# 同一台模拟器上开两个客户端（改包名重打包）

> 目的：**同一个 APK** 复制成两份，其中一份改包名 + 改显示名，两份装在同一台模拟器上同时运行。
> 产物：`downloads\wuxiaq-mly-6.0.0.43-accounts-mly2.apk`

---

## 1. 结果

| 包名 | 启动器显示名 | 说明 |
|---|---|---|
| `com.wxqzmhscb.mly` | 武侠Q传 | 原包（Release 那份，未改动） |
| `com.wxqzmhscb.mly2` | **武侠Q传2** | 同一个 APK 改包名后重新签名 |

两个包在**同一台模拟器**上共存，实测都能连上本机假服务器：

```
13:27:25 RX type=1121 {"zone":8,...}
13:27:25 zone -> 8 state=...\state.z8.json
13:27:40 gamedata reply hero=HA002 level=71 ...
```

> ⚠️ **两个客户端要选不同区**（例如一个 1 区、一个 8 区）。服务器用"区"决定存档文件
> （1 区 = `state.json`，N 区 = `state.zN.json`），**同一区两个客户端会共写同一份存档互相覆盖**。

---

## 2. 做法（可复现）

这台机器原本没有 Java / apktool，先在工作目录（`%TEMP%\wuxiaq-apkwork`，不要提交进仓库）装工具链：

| 工具 | 来源 | 大小 |
|---|---|---|
| Temurin JDK 17 | `api.adoptium.net/v3/binary/latest/17/ga/windows/x64/jdk/hotspot/normal/eclipse` | 182 MB |
| apktool 2.9.3 | `github.com/iBotPeaches/Apktool/releases/download/v2.9.3/apktool_2.9.3.jar` | 22 MB |
| uber-apk-signer 1.3.0 | `github.com/patrickfav/uber-apk-signer/releases/download/v1.3.0/uber-apk-signer-1.3.0.jar` | 3 MB |

> 签名不要再去下 Android build-tools（`dl.google.com` 那个 25MB 包下到一半会 EOF）：
> `uber-apk-signer` 自带 zipalign 调用 + 自动生成 debug keystore，一把出 v1+v2+v3 签名。

```powershell
$w = "$env:TEMP\wuxiaq-apkwork"
$src = 'downloads\wuxiaq-mly-6.0.0.43-accounts.apk'
$java = "$w\jdk\bin\java.exe"

# 1) 解包（-s 不解 smali，快很多，本任务不需要改代码）
& $java -Xmx3g -jar "$w\apktool.jar" d $src -o "$w\dec" -s -f

# 2) 改包名：AndroidManifest.xml 第一行的 package 属性
#    package="com.wxqzmhscb.mly"  ->  package="com.wxqzmhscb.mly2"
#    这个包里目录非常干净：没有 <provider>/authorities/sharedUserId/taskAffinity，
#    所以只改 package 就够，不会出现 INSTALL_FAILED_CONFLICTING_PROVIDER。

# 3) 改显示名：res\values\strings.xml 里的 app_name / dhjh_app_name
#    武侠Q传 -> 武侠Q传2

# 4) 重打包 + 签名
& $java -Xmx3g -jar "$w\apktool.jar" b "$w\dec" -o "$w\unsigned.apk"
& $java -jar "$w\uber-apk-signer.jar" -a "$w\unsigned.apk" -o "$w\signed" --skipZipAlign
#   -> $w\signed\unsigned-debugSigned.apk   (verified [v1, v2, v3])

# 5) 装机（和原包共存）
& "C:\Program Files\Netease\MuMu\nx_main\adb.exe" -s 127.0.0.1:16416 install -r `
  "$w\signed\unsigned-debugSigned.apk"
```

耗时参考：解包 5 秒、重打包 34 秒、签名 3 秒、安装 3 秒。

---

## 3. 新装包第一次启动要过的三道系统弹窗

1. **权限确认**（文件和媒体/电话/短信）→ 打开"文件和媒体"，点「继续」
   （也可以直接 `pm grant com.wxqzmhscb.mly2 android.permission.WRITE_EXTERNAL_STORAGE`）
2. **"此应用专为旧版 Android 打造"** → 点「确定」（targetSdk 22 在 Android 12 上的常规提示）
3. **用户协议与隐私政策** → 点「同意并继续」

之后就是正常的登录界面。新包没有本地账号记录，直接「进入游戏」用游客号即可（服务器一律当 10001）。

---

## 4. 以后再改一次（比如换个数字）

- 解包目录 `$w\dec` 还在，改完直接跑第 4 步重打包 + 签名就行。
- **要保证两个包能互相覆盖升级**，签名必须一致：uber-apk-signer 用的是
  `%USERPROFILE%\.android\debug.keystore`，别删它；换了签名就只能先卸载再装（存档在服务器，不丢）。
- 包名后缀随便改（`mly2`、`mly3`…），标签也一起改，避免启动器里认不出来。
