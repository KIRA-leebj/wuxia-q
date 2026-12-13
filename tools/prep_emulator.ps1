# Prepare ANY MuMu instance to talk to the local fake server.
#
#   tools\prep_emulator.ps1                # auto-pick the instance that has the game
#   tools\prep_emulator.ps1 -Dev 127.0.0.1:16448
#
# The emulator forgets two things on every reboot and the game then just sits on
# "reconnecting to server" with no hint:
#   - /system/etc/hosts: the game domains must resolve to 127.0.0.1
#   - adb reverse:       device port 8081/80 must be forwarded to this PC
# Both are PER DEVICE, so a second emulator instance needs this script run against its own port.
param(
  [string]$Dev = "",
  [int]$ServerPort = 8081,
  [switch]$UseAdbReverse,
  [string]$GamePkg = "com.wxqzmhscb.mly"
)
$ErrorActionPreference = 'Continue'
$adbCandidates = @(
  'C:\Program Files\Netease\MuMu\nx_main\adb.exe',
  "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
)
$adb = $adbCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $adb) { "ERROR: adb not found"; exit 1 }

if (-not $Dev) {
  # prefer the instance that actually has the game installed
  $mumuCli = 'C:\Program Files\Netease\MuMu\nx_main\mumu-cli.exe'
  $ports = @()
  if (Test-Path $mumuCli) {
    try {
      $mi = (& $mumuCli info --vmindex all 2>$null | Out-String) | ConvertFrom-Json
      $ports = @($mi.PSObject.Properties | Where-Object { $_.Value.is_android_started -and $_.Value.adb_port } | ForEach-Object { [int]$_.Value.adb_port })
    } catch {}
  }
  if ($ports -contains 16416) { $Dev = '127.0.0.1:16416' }
  else {
    foreach ($p in $ports) {
      $d = "127.0.0.1:$p"
      $pk = (& $adb -s $d shell "pm list packages $GamePkg" 2>$null) -join ''
      if ($pk -match [regex]::Escape($GamePkg)) { $Dev = $d; break }
    }
    if (-not $Dev -and $ports.Count -gt 0) { $Dev = "127.0.0.1:$($ports[0])" }
  }
}
if (-not $Dev) { "ERROR: no running MuMu instance found (start one first)"; exit 1 }
"device = $Dev"

$state = (& $adb -s $Dev get-state 2>&1) -join ''
if ($state -notmatch 'device') { "ERROR: $Dev is not ready ($state)"; exit 1 }

# 1) root (needed for the hosts bind mount; adbd restarts when it switches, which also clears the
#    reverse forwards, so the forwards are (re)created afterwards)
& $adb -s $Dev root | Out-Null
Start-Sleep -Seconds 3
& $adb -s $Dev wait-for-device | Out-Null

# 2) hosts mapping: the fake server answers on this PC, the game insists on its own domains.
#    Default target is this PC's LAN address (real ip:port); -UseAdbReverse keeps the old tunnel.
$lanIp = ''
try {
  $rt = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction Stop | Sort-Object RouteMetric | Select-Object -First 1
  $lanIp = @(Get-NetIPAddress -AddressFamily IPv4 -InterfaceIndex $rt.InterfaceIndex -ErrorAction Stop | Where-Object { $_.IPAddress -notmatch '^(127\.|169\.254\.)' } | Select-Object -First 1)[0].IPAddress
} catch {}
if (-not $lanIp) { $lanIp = '127.0.0.1' }
if ($UseAdbReverse) { $lanIp = '127.0.0.1' }
"host target: $lanIp"
$hostsNow = (& $adb -s $Dev shell cat /system/etc/hosts) -join "`n"
if ($hostsNow -notmatch 'btq14\.jianguogame\.com' -or $hostsNow -notmatch [regex]::Escape($lanIp)) {
  $hl = '127.0.0.1 localhost\n::1 ip6-localhost\n' + $lanIp + ' game.btq14.jianguogame.com\n' + $lanIp + ' game.btq16.jianguogame.com\n' + $lanIp + ' game.btq15.jianguogame.com\n'
  & $adb -s $Dev shell ("printf '" + $hl + "' > /data/local/tmp/hosts; mount --bind /data/local/tmp/hosts /system/etc/hosts") | Out-Null
}
$hostsNow = (& $adb -s $Dev shell cat /system/etc/hosts) -join "`n"
if ($hostsNow -match 'btq14\.jianguogame\.com') { "hosts     : OK (game domains -> $lanIp)" }
else { "hosts     : FAILED - adbd is not root, the game cannot resolve its server" }

# 3) transport: direct ip:port by default; adb reverse only on request
if ($UseAdbReverse) {
  & $adb -s $Dev reverse tcp:8081 "tcp:$ServerPort" | Out-Null
  & $adb -s $Dev reverse tcp:80 tcp:8080 | Out-Null
  $rev = (& $adb -s $Dev reverse --list) -join "`n"
  if ($rev -match 'tcp:8081') { "reverse   : OK" } else { "reverse   : FAILED" }
} else {
  & $adb -s $Dev reverse --remove-all | Out-Null
  "reverse   : none (direct ip:port)"
}

# 4) prove it end to end from inside the emulator
$probe = (& $adb -s $Dev shell ("toybox nc -w 3 " + $lanIp + " $ServerPort < /dev/null; echo rc=`$?")) -join ' '
if ($probe -match 'rc=0') { "reachable : OK (device -> ${lanIp}:$ServerPort)" }
else { "reachable : FAILED ($probe)" }

$pk = (& $adb -s $Dev shell "pm list packages $GamePkg" 2>$null) -join ''
if ($pk -match [regex]::Escape($GamePkg)) { "game      : installed ($GamePkg)" }
else { "game      : NOT installed - adb -s $Dev install -r <apk>" }
