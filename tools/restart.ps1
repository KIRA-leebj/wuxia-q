param(
  [switch]$NoLogin,
  [switch]$Fight,
  [switch]$Fresh,
  [string]$Hero = '640 380'
)
# Restart fake server + game, then drive login -> (intro -> hero pick on a fresh save) -> main town.
# -Fresh deletes server\state.json (new save: hero pick again, progress/drops reset).
$root = Split-Path -Parent $PSScriptRoot
$adb = "C:\Program Files\Netease\MuMu\nx_main\adb.exe"
# MuMu adb port: ask mumu-cli for the running instance, fall back to the classic default (16480 was the old machine's).
$dev = "127.0.0.1:16416"
$mumuCli = "C:\Program Files\Netease\MuMu\nx_main\mumu-cli.exe"
if (Test-Path $mumuCli) {
  try {
    $mi = (& $mumuCli info --vmindex all 2>$null | Out-String) | ConvertFrom-Json
    $running = @($mi.PSObject.Properties | Where-Object { $_.Value.is_android_started -and $_.Value.adb_port })
    if ($running.Count -gt 0) { $dev = "127.0.0.1:$($running[0].Value.adb_port)" }
  } catch {}
}
"device=$dev"
$stateFile = "$root\server\state.json"
if ($Fresh -and (Test-Path $stateFile)) { Remove-Item $stateFile -Force -Confirm:$false }
$hasSave = $false
if (Test-Path $stateFile) { try { $hasSave = [bool]((Get-Content $stateFile -Raw | ConvertFrom-Json).hero) } catch {} }

$e = $null
[void][System.Management.Automation.Language.Parser]::ParseFile("$root\server\server2.ps1", [ref]$null, [ref]$e)
if ($e.Count) { $e | ForEach-Object { "PARSE ERROR: " + $_.Message }; exit 1 }

Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
  Where-Object { $_.CommandLine -match 'server2\.ps1' } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
Start-Sleep -Milliseconds 800
Start-Process powershell -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',"$root\server\server2.ps1" -WindowStyle Hidden
Start-Sleep -Seconds 2

# The emulator forgets both of these when it reboots: the hosts mapping of the game domains to
# 127.0.0.1 (bind mount of /data/local/tmp/hosts, needs adb root) and the adb reverse port forwards.
$hostsNow = (& $adb -s $dev shell cat /etc/hosts) -join "`n"
if ($hostsNow -notmatch 'btq14\.jianguogame\.com') {
  & $adb -s $dev root | Out-Null
  Start-Sleep -Seconds 2
  & $adb -s $dev shell "printf '127.0.0.1 localhost\n127.0.0.1 game.btq14.jianguogame.com\n127.0.0.1 game.btq16.jianguogame.com\n' > /data/local/tmp/hosts; mount --bind /data/local/tmp/hosts /system/etc/hosts"
  "hosts mapping restored"
}
$rev = (& $adb -s $dev reverse --list) -join "`n"
if ($rev -notmatch 'tcp:8081') { & $adb -s $dev reverse tcp:8081 tcp:8081 | Out-Null; "reverse 8081 restored" }
if ($rev -notmatch 'tcp:80 ') { & $adb -s $dev reverse tcp:80 tcp:8080 | Out-Null }

& $adb -s $dev shell am force-stop com.wxqzmhscb.mly
& $adb -s $dev logcat -c
& $adb -s $dev shell monkey -p com.wxqzmhscb.mly -c android.intent.category.LAUNCHER 1 | Out-Null
if ($NoLogin) { "launched"; exit 0 }

Start-Sleep -Seconds 24
# MuMu may run the game in a window of its own (a separate display). Taps must name that display,
# and such a display uses 2560x1440 coordinates instead of the main one's 1280x720.
$script:disp = 0
$cur = 0
foreach ($ln in (& $adb -s $dev shell "dumpsys activity activities")) {
  if ($ln -match 'Display #(\d+)') { $cur = [int]$Matches[1] }
  elseif ($ln -match 'topResumedActivity=.*com\.wxqzmhscb\.mly') { $script:disp = $cur; break }
}
$script:scale = 1; if ($script:disp -ne 0) { $script:scale = 2 }
# A plain "input tap" is too short for some buttons (stage list, fight button): press and hold 120 ms instead.
function Tap-Game([int]$x, [int]$y) { $px = $x * $script:scale; $py = $y * $script:scale; & $adb -s $dev shell "input -d $($script:disp) swipe $px $py $px $py 120" }
"game display=$($script:disp) scale=$($script:scale)"

Tap-Game 640 490
Start-Sleep -Seconds 7
if (-not $hasSave) {
  1..6 | ForEach-Object { Tap-Game 640 360; Start-Sleep -Milliseconds 1200 }
  Tap-Game ([int]$Hero.Split(' ')[0]) ([int]$Hero.Split(' ')[1])
  Start-Sleep -Milliseconds 800
  Tap-Game 640 668
}
Start-Sleep -Seconds 8
"in town (expected)"
# close the login notice (shown once ftueDone is set)
Tap-Game 1143 38
Start-Sleep -Seconds 2
if ($Fight) {
  # town -> Dadu city -> fight button of the selected stage
  Tap-Game 160 487
  Start-Sleep -Seconds 4
  Tap-Game 845 675
  Start-Sleep -Seconds 6
  "fight tapped"
}
