param(
  [string]$Tap = '',        # "x,y" or "x,y;x,y" in SCREENSHOT space (2000x1125 as shown by the image viewer)
  [double]$Wait = 2.5,      # seconds to wait after the taps
  [string]$Shot = 'cur',    # screenshot name -> notes\<name>.png ('' = no screenshot)
  [int]$LogLines = 6,       # how many new server log lines to print
  [int]$Hold = 120,         # press duration in ms (long-press: 1200)
  [int]$LogWidth = 330
)
# Game test helper: tap (press-hold 120 ms), wait, screenshot the game display, print new Lua errors
# and the new server log lines. Finds the game's logical display (input) and physical display (screencap)
# on every call because MuMu renumbers them on each restart.
$root = Split-Path -Parent $PSScriptRoot
$adb = "C:\Program Files\Netease\MuMu\nx_main\adb.exe"
# MuMu adb port: ask mumu-cli for the running instances, then pick the one that is actually
# running our game (an Onmyoji instance may be the first one in the list), fall back to 16416.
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
        $act = (& $adb -s $d2 shell "dumpsys activity activities | grep -m1 topResumedActivity" 2>$null) -join ''
        if ($act -match 'com\.wxqzmhscb\.mly') { $dev = $d2; break }
        if (-not $dev -or $dev -eq "127.0.0.1:16416") { $dev = $d2 }
      }
    }
  } catch {}
}
$disp = 0; $cur = 0
foreach ($ln in (& $adb -s $dev shell "dumpsys activity activities")) {
  if ($ln -match 'Display #(\d+)') { $cur = [int]$Matches[1] }
  elseif ($ln -match 'topResumedActivity=.*com\.wxqzmhscb\.mly') { $disp = $cur; break }
}
# Taps and screenshots use SCREENSHOT PIXEL coordinates (1920x1080 on this MuMu instance): the device
# input space equals the captured frame, so no scaling. (The old 0.64 factor mapped a 2000x1125 image
# viewer onto a 1280x720 logical screen and silently missed every button on a 1920x1080 VM.)
$k = 1.0
$logFile = "$root\notes\server.log"
$before = 0; if (Test-Path $logFile) { $before = (Get-Item $logFile).Length }
& $adb -s $dev logcat -c
if ($Tap) {
  foreach ($p in $Tap.Split(';')) {
    $xy = $p.Split(',')
    $x = [int]([double]$xy[0] * $k); $y = [int]([double]$xy[1] * $k)
    if ($dev -match '16416' -and $disp -eq 0) { & $adb -s $dev shell "input swipe $x $y $x $y $Hold" }
    else { & $adb -s $dev shell "input -d $disp swipe $x $y $x $y $Hold" }
    Start-Sleep -Milliseconds 900
  }
}
Start-Sleep -Milliseconds ([int]($Wait * 1000))
if ($Shot) {
  # capture the DEFAULT display: the per-display SurfaceFlinger ids can belong to a stale surface
  # (that produced identical "frozen" frames while the real screen kept updating)
  & $adb -s $dev shell "screencap -p /sdcard/gt_cur.png" | Out-Null
  & $adb -s $dev pull "/sdcard/gt_cur.png" "$root\notes\$Shot.png" 2>$null | Out-Null
  $sz = 0; if (Test-Path "$root\notes\$Shot.png") { $sz = (Get-Item "$root\notes\$Shot.png").Length }
  "shot notes\$Shot.png ($sz bytes)"
}
$lc = & $adb -s $dev logcat -d
$errs = @($lc | Select-String -Pattern 'LUA ERROR' -Context 0, 9)
if ($errs.Count -gt 0) {
  "LUA ERRORS: $($errs.Count)"
  $seen = @{}
  foreach ($e in $errs) {
    $key = ($e.Line -replace '^.*debug info: ', '')
    if ($seen[$key]) { continue }
    $seen[$key] = 1
    $key
    $e.Context.PostContext | ForEach-Object { $_ -replace '^.*debug info: ', '' } | Where-Object { $_ -match 'in function|traceback' }
  }
} else { "no lua errors" }
if (Test-Path $logFile) {
  $fs = [IO.File]::Open($logFile, 'Open', 'Read', 'ReadWrite')
  [void]$fs.Seek($before, 'Begin')
  $sr = New-Object IO.StreamReader($fs)
  $new = $sr.ReadToEnd(); $sr.Close()
  $lines = @($new -split "`r?`n" | Where-Object { $_ })
  $lines | Select-Object -Last $LogLines | ForEach-Object { $_.Substring(0, [Math]::Min($LogWidth, $_.Length)) }
}
