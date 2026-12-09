param([string]$Root = "C:\Users\leebj\Documents\Claude\wuxia-q")
$src = [IO.File]::ReadAllText((Join-Path $Root 'server\server2.ps1'))
$a = $src.IndexOf('$script:handler = {')
$b = $src.IndexOf('  try {' + "`r`n" + '    while ($true) {')
$prefix = $src.Substring($a + '$script:handler = {'.Length, $b - $a - '$script:handler = {'.Length)
$prefix = $prefix -replace 'param\(\$sock, \$logFile, \$variantFile, \$keyBytes, \$stateFile, \$equipTids, \$heroTids, \$heroCfg\)', ''
$tmp = Join-Path $env:TEMP 'wuxiaq_zwdbg'
New-Item -ItemType Directory -Force $tmp | Out-Null
$stateFile = Join-Path $tmp 'zw_state.json'
Copy-Item (Join-Path $Root 'server\state.z8.json') $stateFile -Force
$logFile = Join-Path $tmp 'zwtest.log'; '' | Set-Content $logFile
$variantFile = Join-Path $tmp 'none.txt'
$keyBytes = [Text.Encoding]::ASCII.GetBytes('d30c2c41b808ab97')
$equipTids = @(); $heroTids = @(); $heroCfg = @{}
. ([scriptblock]::Create($prefix))
$rootDir = $Root
$st = H-Load
"zwA type: " + $st.zwA.GetType().FullName
"zwA props: " + (@($st.zwA.PSObject.Properties | ForEach-Object { $_.Name }) -join ',')
"zwG props: " + (@($st.zwG.PSObject.Properties | ForEach-Object { $_.Name }) -join ',')
$i = 5
$k = [string][int]$i
"k=[$k]"
$r = H-ZwAttr $st $i
"attr: " + ($r | ConvertTo-Json -Compress)
