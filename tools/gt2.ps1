param(
  [string]$Tap = '',        # "x,y" or "x,y;x,y" in REAL 1920x1080 screen coords
  [double]$Wait = 2.5,
  [string]$Shot = 'cur',
  [int]$LogLines = 12,
  [int]$Hold = 120,
  [int]$LogWidth = 200
)
# Game test helper for THIS machine: MuMu instance on adb 127.0.0.1:PORT, game landscape 1920x1080.
# Taps (press-hold), waits, pulls a screenshot, prints new server RX/TX lines and Lua errors.
$root = Split-Path -Parent $PSScriptRoot
$adb = "C:\Program Files\Netease\MuMu\nx_main\adb.exe"
$dev = "127.0.0.1:16416"
$mumuCli = "C:\Program Files\Netease\MuMu\nx_main\mumu-cli.exe"
if (Test-Path $mumuCli) {
  try {
    $mi = (& $mumuCli info --vmindex all 2>$null | Out-String) | ConvertFrom-Json
    $running = @($mi.PSObject.Properties | Where-Object { $_.Value.is_android_started -and $_.Value.adb_port })
    if ($running.Count -gt 0) { $dev = "127.0.0.1:$($running[0].Value.adb_port)" }
  } catch {}
}
$logFile = "$root\notes\server.log"
$before = 0; if (Test-Path $logFile) { $before = (Get-Item $logFile).Length }
& $adb -s $dev logcat -c 2>&1 | Out-Null
if ($Tap) {
  foreach ($p in $Tap.Split(';')) {
    $xy = $p.Split(',')
    & $adb -s $dev shell "input swipe $($xy[0]) $($xy[1]) $($xy[0]) $($xy[1]) $Hold" 2>&1 | Out-Null
    Start-Sleep -Milliseconds 700
  }
}
Start-Sleep -Milliseconds ([int]($Wait * 1000))
if ($Shot) {
  & $adb -s $dev shell "screencap -p /sdcard/gt2.png" 2>&1 | Out-Null
  & $adb -s $dev pull /sdcard/gt2.png "$root\notes\$Shot.png" 2>&1 | Out-Null
  "shot notes\$Shot.png"
}
$lc = & $adb -s $dev logcat -d 2>&1
$errs = @($lc | Select-String -Pattern 'LUA ERROR')
if ($errs.Count -gt 0) {
  "LUA ERRORS: $($errs.Count)"
  $errs | Select-Object -First 6 | ForEach-Object { $_.Line -replace '^.*LUA ERROR', 'LUA ERROR' }
} else { "no lua errors" }
if (Test-Path $logFile) {
  $fs = [IO.File]::Open($logFile, 'Open', 'Read', 'ReadWrite')
  [void]$fs.Seek($before, 'Begin')
  $sr = New-Object IO.StreamReader($fs)
  $new = $sr.ReadToEnd(); $sr.Close()
  $lines = @($new -split "`r?`n" | Where-Object { $_ })
  $lines | Select-Object -Last $LogLines | ForEach-Object { $_.Substring(0, [Math]::Min($LogWidth, $_.Length)) }
}
