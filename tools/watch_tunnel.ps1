# Keep the emulator <-> fake-server tunnel alive.
#
# The emulator drops two things whenever it restarts (or adbd restarts):
#   - /system/etc/hosts, where the game domains must point at 127.0.0.1
#   - adb reverse forwards, which carry device 8081/80 to this PC
# Without them the client just sits on "reconnecting to server".
#
#   tools\watch_tunnel.ps1            # every 15s, fixes silently, log to notes\tunnel.log
#   tools\watch_tunnel.ps1 -Once      # check + repair once, then exit
#   tools\watch_tunnel.ps1 -Every 30
#
# Leave it running in its own PowerShell window (or as a background job) while you play.
param(
  [string]$Dev = "127.0.0.1:16416",
  [int]$ServerPort = 8081,
  [int]$Every = 15,
  [switch]$Once
)
$root = Split-Path -Parent $PSScriptRoot
$adb = 'C:\Program Files\Netease\MuMu\nx_main\adb.exe'
if (-not (Test-Path $adb)) { $adb = 'adb' }
$log = Join-Path $root 'notes\tunnel.log'
$null = New-Item -ItemType Directory -Force -Path (Split-Path $log) -EA SilentlyContinue
function Say($m) {
  $line = ('[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'), $m)
  Write-Host $line
  try { Add-Content -Path $log -Value $line -EA SilentlyContinue } catch {}
}
function Repair {
  & $adb -s $Dev root | Out-Null
  Start-Sleep -Seconds 2
  & $adb -s $Dev wait-for-device | Out-Null
  $h = (& $adb -s $Dev shell cat /system/etc/hosts) -join "`n"
  if ($h -notmatch 'btq14\.jianguogame\.com') {
    & $adb -s $Dev shell "printf '127.0.0.1 localhost\n::1 ip6-localhost\n127.0.0.1 game.btq14.jianguogame.com\n127.0.0.1 game.btq16.jianguogame.com\n127.0.0.1 game.btq15.jianguogame.com\n' > /data/local/tmp/hosts; mount --bind /data/local/tmp/hosts /system/etc/hosts" | Out-Null
    $h = (& $adb -s $Dev shell cat /system/etc/hosts) -join "`n"
    if ($h -match 'btq14\.jianguogame\.com') { Say 'hosts     fixed' } else { Say 'hosts     FAILED (adbd not root?)' }
  }
  & $adb -s $Dev reverse "tcp:$ServerPort" "tcp:$ServerPort" | Out-Null
  & $adb -s $Dev reverse tcp:80 tcp:8080 | Out-Null
  Say 'reverse   fixed'
}
# the fake server itself is restarted a lot (other tooling kills it); a dead 8081 looks exactly like a
# broken tunnel from the client's side, so bring it back up instead of leaving the player offline
function EnsureServer {
  $l = Get-NetTCPConnection -LocalPort $ServerPort -State Listen -EA SilentlyContinue
  if ($l) { return $true }
  Say "server    not listening on $ServerPort - restarting"
  $srv = Join-Path $PSScriptRoot 'srv.ps1'
  if (Test-Path $srv) { & $srv *> $null }
  for ($i = 0; $i -lt 20; $i++) {
    Start-Sleep -Milliseconds 500
    if (Get-NetTCPConnection -LocalPort $ServerPort -State Listen -EA SilentlyContinue) { Say 'server    back up'; return $true }
  }
  Say 'server    STILL DOWN'
  return $false
}
Say "watch start: $Dev -> 127.0.0.1:$ServerPort every ${Every}s"
while ($true) {
  $null = EnsureServer
  $state = (& $adb -s $Dev get-state 2>&1) -join ''
  if ($state -notmatch 'device') { Say "device not ready ($state) - waiting"; Start-Sleep -Seconds $Every; continue }
  $rev = (& $adb -s $Dev reverse --list 2>&1) -join ' '
  $probe = (& $adb -s $Dev shell "toybox nc -w 3 127.0.0.1 $ServerPort < /dev/null; echo rc=`$?") -join ' '
  $ok = ($rev -match 'tcp:8081') -and ($probe -match 'rc=0')
  if (-not $ok) {
    Say "tunnel down (reverse=$(if($rev -match 'tcp:8081'){'ok'}else{'missing'}), probe=$probe) -> repairing"
    Repair
    Start-Sleep -Seconds 1
    $probe = (& $adb -s $Dev shell "toybox nc -w 3 127.0.0.1 $ServerPort < /dev/null; echo rc=`$?") -join ' '
    if ($probe -match 'rc=0') { Say 'tunnel    OK' } else { Say 'tunnel    STILL DOWN' }
  }
  if ($Once) { break }
  Start-Sleep -Seconds $Every
}
