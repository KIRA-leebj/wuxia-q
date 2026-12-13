param(
  [switch]$NoLogin,
  [switch]$Fight,
  [switch]$Fresh,
  [switch]$UseAdbReverse,
  [string]$Hero = '640 380'
)
# Restart fake server + game, then drive login -> (intro -> hero pick on a fresh save) -> main town.
# -Fresh deletes server\state.json (new save: hero pick again, progress/drops reset).
$root = Split-Path -Parent $PSScriptRoot
$adb = "C:\Program Files\Netease\MuMu\nx_main\adb.exe"
# MuMu adb port: ask mumu-cli for the running instances, then pick the one that actually has our game
# installed (another MuMu VM may be running an unrelated game and would be chosen first), falling
# back to the classic 16416.
$dev = "127.0.0.1:16416"
$mumuCli = "C:\Program Files\Netease\MuMu\nx_main\mumu-cli.exe"
if (Test-Path $mumuCli) {
  try {
    $mi = (& $mumuCli info --vmindex all 2>$null | Out-String) | ConvertFrom-Json
    $running = @($mi.PSObject.Properties | Where-Object { $_.Value.is_android_started -and $_.Value.adb_port })
    $ports = @($running | ForEach-Object { [int]$_.Value.adb_port })
    if ($ports -contains 16416) { $dev = "127.0.0.1:16416" }
    elseif ($ports.Count -gt 0) {
      foreach ($pt in $ports) {
        $d2 = "127.0.0.1:$pt"
        $pk = (& $adb -s $d2 shell "pm list packages com.wxqzmhscb.mly" 2>$null) -join ''
        if ($pk -match 'com\.wxqzmhscb\.mly') { $dev = $d2; break }
        $dev = $d2
      }
    }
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

# The client asks for its version manifest on port 80 before it will draw the login screen, and that
# port is adb reverse tcp:80 -> tcp:8080. The stub is a SEPARATE script, so restarting the main server
# does not bring it back; without it the game sits on "version fetch failed, retrying" forever while
# the main server looks perfectly healthy on 8081.
$stubUp = $false
try { $stubUp = [bool](Get-NetTCPConnection -LocalPort 8080 -State Listen -ErrorAction Stop) } catch { $stubUp = $false }
if (-not $stubUp) {
  Start-Process powershell -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',"$root\server\httpstub.ps1" -WindowStyle Hidden
  Start-Sleep -Seconds 2
  $stubUp = [bool](Get-NetTCPConnection -LocalPort 8080 -State Listen -ErrorAction SilentlyContinue)
}
if ($stubUp) { "httpstub on 8080" } else { "WARNING: httpstub is not listening on 8080 - the game will not get past its version check" }

# The emulator forgets the hosts mapping when it reboots (bind mount of /data/local/tmp/hosts,
# needs adb root). By default the game domains point at this PC's LAN address, so the device
# reaches the fake server over a real ip:port; -UseAdbReverse falls back to the old tunnel.
$lanIp = ''
try {
  $rt = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction Stop | Sort-Object RouteMetric | Select-Object -First 1
  $lanIp = @(Get-NetIPAddress -AddressFamily IPv4 -InterfaceIndex $rt.InterfaceIndex -ErrorAction Stop | Where-Object { $_.IPAddress -notmatch '^(127\.|169\.254\.)' } | Select-Object -First 1)[0].IPAddress
} catch {}
if (-not $lanIp) { $lanIp = '127.0.0.1' }
if ($UseAdbReverse) { $lanIp = '127.0.0.1' }
"lan ip = $lanIp"
$hostsNow = (& $adb -s $dev shell cat /etc/hosts) -join "`n"
if ($hostsNow -notmatch 'btq14\.jianguogame\.com' -or $hostsNow -notmatch [regex]::Escape($lanIp)) {
  # mount --bind of /system/etc/hosts only works as root; "adb root" restarts adbd when it has to
  # switch, which also drops every reverse mapping, so the reverse block below MUST stay after this.
  & $adb -s $dev root | Out-Null
  Start-Sleep -Seconds 3
  & $adb -s $dev wait-for-device | Out-Null
  $hl = '127.0.0.1 localhost\n::1 ip6-localhost\n' + $lanIp + ' game.btq14.jianguogame.com\n' + $lanIp + ' game.btq16.jianguogame.com\n' + $lanIp + ' game.btq15.jianguogame.com\n'
  & $adb -s $dev shell ("printf '" + $hl + "' > /data/local/tmp/hosts; mount --bind /data/local/tmp/hosts /system/etc/hosts") | Out-Null
  $check = (& $adb -s $dev shell cat /etc/hosts) -join "`n"
  if ($check -notmatch 'btq14\.jianguogame\.com') { "WARNING: hosts mapping FAILED (adbd not root?) - the game cannot resolve its server" }
  else { "hosts mapping -> $lanIp" }
}
if ($UseAdbReverse) {
  $rev = (& $adb -s $dev reverse --list) -join "`n"
  if ($rev -notmatch 'tcp:8081') { & $adb -s $dev reverse tcp:8081 tcp:8081 | Out-Null; "reverse 8081 restored" }
  if ($rev -notmatch 'tcp:80 ') { & $adb -s $dev reverse tcp:80 tcp:8080 | Out-Null }
} else {
  # direct ip:port needs no tunnel; drop stale forwards so they cannot mask a broken LAN path
  & $adb -s $dev reverse --remove-all | Out-Null
}
# one device-side reachability probe so a broken tunnel is reported here, not inside the game
$probe = (& $adb -s $dev shell ("toybox nc -w 3 " + $lanIp + " 8081 < /dev/null && echo OK || echo FAIL")) -join ''
if ($probe -notmatch 'OK') { "WARNING: device cannot reach ${lanIp}:8081" } else { "device -> ${lanIp}:8081 OK" }

& $adb -s $dev shell am force-stop com.wxqzmhscb.mly
& $adb -s $dev logcat -c
& $adb -s $dev shell monkey -p com.wxqzmhscb.mly -c android.intent.category.LAUNCHER 1 | Out-Null
if ($NoLogin) { "launched"; exit 0 }

Start-Sleep -Seconds 24
# Taps/labels come from the CAPTURED FRAME pixels: on this MuMu the display space equals the
# 1920x1080 screenshot, so no scaling (the old 1280x720 x2 / 2560x1440 assumption missed every button).
$script:disp = 0
$cur = 0
foreach ($ln in (& $adb -s $dev shell "dumpsys activity activities")) {
  if ($ln -match 'Display #(\d+)') { $cur = [int]$Matches[1] }
  elseif ($ln -match 'topResumedActivity=.*com\.wxqzmhscb\.mly') { $script:disp = $cur; break }
}
function Tap-Game([int]$x, [int]$y) {
  if ($script:disp -ne 0) { & $adb -s $dev shell "input -d $($script:disp) swipe $x $y $x $y 120" }
  else { & $adb -s $dev shell "input swipe $x $y $x $y 120" }
}
"game display=$($script:disp)"

# 进入游戏 (login screen button)
Tap-Game 900 790
Start-Sleep -Seconds 8
if (-not $hasSave) {
  1..6 | ForEach-Object { Tap-Game 960 540; Start-Sleep -Milliseconds 1200 }
  Tap-Game ([int]$Hero.Split(' ')[0]) ([int]$Hero.Split(' ')[1])
  Start-Sleep -Milliseconds 800
  Tap-Game 900 800
}
Start-Sleep -Seconds 10
"in town (expected)"
# close the announcement panel (shown once per login)
Tap-Game 1730 40
Start-Sleep -Seconds 2
if ($Fight) {
  # town -> Dadu city -> fight button of the selected stage
  Tap-Game 160 487
  Start-Sleep -Seconds 4
  Tap-Game 845 675
  Start-Sleep -Seconds 6
  "fight tapped"
}
