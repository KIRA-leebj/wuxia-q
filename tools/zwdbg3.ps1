param([string]$Src = "C:\Users\leebj\Documents\Claude\wuxia-q\server\server2.ps1", [string]$Root = "C:\Users\leebj\Documents\Claude\wuxia-q")
$src = [IO.File]::ReadAllText($Src)
$a = $src.IndexOf('$script:handler = {')
$b = $src.IndexOf('  try {' + "`r`n" + '    while ($true) {')
$prefix = $src.Substring($a + '$script:handler = {'.Length, $b - $a - '$script:handler = {'.Length)
$prefix = $prefix -replace 'param\(\$sock, \$logFile, \$variantFile, \$keyBytes, \$stateFile, \$equipTids, \$heroTids, \$heroCfg\)', ''
$tmp = Join-Path $env:TEMP 'wuxiaq_zwdbg3'
New-Item -ItemType Directory -Force $tmp | Out-Null
$stateFile = Join-Path $tmp 'zw_state.json'
Copy-Item (Join-Path $Root 'server\state.z8.json') $stateFile -Force
$logFile = Join-Path $tmp 'zwtest.log'; '' | Set-Content $logFile
$variantFile = Join-Path $tmp 'none.txt'
$keyBytes = [Text.Encoding]::ASCII.GetBytes('d30c2c41b808ab97')
$equipTids = @(); $heroTids = @(); $heroCfg = @{}
. ([scriptblock]::Create($prefix))
$rootDir = $Root
$o = Get-Content (Join-Path $Root 'server\state.z8.json') -Raw | ConvertFrom-Json
try {
  $r = H-ZwEnsure $o
  "ensure=$r zwA-null=" + ($null -eq $o.zwA) + " zwG-null=" + ($null -eq $o.zwG)
} catch {
  "CAUGHT: " + $_.Exception.GetType().Name + " :: " + $_.Exception.Message
  "LINE: " + $_.InvocationInfo.Line.Trim()
  "STACK: " + $_.ScriptStackTrace
}
