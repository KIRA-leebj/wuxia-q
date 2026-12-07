param(
  [int]$X = 1858,           # target menu item x
  [int]$Y = 645,            # target menu item y
  [string]$WaitFor = '',    # regex to look for in notes\server.log RX lines (e.g. 'type=136')
  [int]$Wait = 4,           # seconds to wait after opening
  [int]$Tries = 4
)
# Opens the "+" sub-menu in the main town and taps the given item, retrying until the expected
# RPC shows up in the server log. The sub-menu auto-closes after a few seconds, so the two taps
# must be close together; if the town UI was not ready the first tap is lost, hence the retries.
$root = Split-Path -Parent $PSScriptRoot
$adb = "C:\Program Files\Netease\MuMu\nx_main\adb.exe"
$dev = "127.0.0.1:16416"
$log = "$root\notes\server.log"
function Tap([int]$x, [int]$y) { & $adb -s $dev shell "input swipe $x $y $x $y 120" 2>&1 | Out-Null }
function LogSize { if (Test-Path $log) { return (Get-Item $log).Length } return 0 }

for ($t = 1; $t -le $Tries; $t++) {
  $before = LogSize
  Tap 1810 950
  Start-Sleep -Milliseconds 900
  Tap $X $Y
  Start-Sleep -Seconds $Wait
  if ($WaitFor) {
    $fs = [IO.File]::Open($log, 'Open', 'Read', 'ReadWrite')
    [void]$fs.Seek($before, 'Begin')
    $sr = New-Object IO.StreamReader($fs)
    $new = $sr.ReadToEnd(); $sr.Close()
    if ($new -match $WaitFor) { "opened on try $t"; exit 0 }
    "try ${t}: no match, retrying"
  } else {
    "tapped (try $t)"; exit 0
  }
}
"gave up after $Tries tries"
exit 1
