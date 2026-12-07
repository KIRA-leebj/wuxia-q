param([switch]$NoShot)
# Drive the game from the login screen into the main town (login tap + close the announcement).
$ErrorActionPreference = 'Continue'
$root = Split-Path -Parent $PSScriptRoot
$adb = "C:\Program Files\Netease\MuMu\nx_main\adb.exe"
$dev = "127.0.0.1:16416"
function Tap([int]$x, [int]$y) { & $adb -s $dev shell "input swipe $x $y $x $y 120" 2>&1 | Out-Null }
Tap 960 740            # 进入游戏
Start-Sleep -Seconds 13
Tap 1716 57            # close 最新公告
Start-Sleep -Seconds 2
if (-not $NoShot) {
  & $adb -s $dev shell "screencap -p /sdcard/town.png" 2>&1 | Out-Null
  & $adb -s $dev pull /sdcard/town.png "$root\notes\town.png" 2>&1 | Out-Null
  "shot notes\town.png"
}
