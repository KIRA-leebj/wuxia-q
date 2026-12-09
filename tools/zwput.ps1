param([string]$Root = "C:\Users\leebj\Documents\Claude\wuxia-q")
$src = [IO.File]::ReadAllText((Join-Path $Root 'server\server2.ps1'))
$a = $src.IndexOf('$script:handler = {')
$b = $src.IndexOf('  try {' + "`r`n" + '    while ($true) {')
$prefix = $src.Substring($a + '$script:handler = {'.Length, $b - $a - '$script:handler = {'.Length)
$prefix = $prefix -replace 'param\(\$sock, \$logFile, \$variantFile, \$keyBytes, \$stateFile, \$equipTids, \$heroTids, \$heroCfg\)', ''
$tmp = Join-Path $env:TEMP 'wuxiaq_zwput'
New-Item -ItemType Directory -Force $tmp | Out-Null
$stateFile = Join-Path $tmp 'st.json'
Copy-Item (Join-Path $Root 'server\state.z8.json') $stateFile -Force
$logFile = Join-Path $tmp 'x.log'; '' | Set-Content $logFile
$variantFile = Join-Path $tmp 'none.txt'
$keyBytes = [Text.Encoding]::ASCII.GetBytes('d30c2c41b808ab97')
$equipTids = @(); $heroTids = @(); $heroCfg = @{}
. ([scriptblock]::Create($prefix))
$rootDir = $Root
$st = Get-Content $stateFile -Raw | ConvertFrom-Json
"zwA type=" + $st.zwA.GetType().Name + " props=" + ((@($st.zwA.PSObject.Properties | ForEach-Object { $_.Name })) -join ',')
$name = 'zwA'; $idx = 0; $val = [pscustomobject]@{ tid='T'; attr='hp'; grade='A'; increase=0.1; addMax=1 }
$arr = $null
if (H-Has $st $name -and ($st.$name -is [array])) { $arr = $st.$name }
"step1 arr null=" + ($null -eq $arr)
if (-not $arr -or $arr.Count -lt 8) {
  $arr2 = New-Object object[] 8
  if (H-Has $st $name) {
    $old = $st.$name
    for ($j = 0; $j -lt 8; $j++) {
      if ($old -is [array]) { if ($j -lt $old.Count) { $arr2[$j] = $old[$j] } }
      elseif ($old -and ($old.PSObject.Properties.Name -contains ([string]$j))) { $arr2[$j] = $old.([string]$j) }
    }
  }
  $st | Add-Member -NotePropertyName $name -NotePropertyValue $arr2 -Force
  $arr = $st.$name
}
"step2 arr type=" + $arr.GetType().Name
try { $arr[$idx] = $val; "index ok" } catch { "index FAIL: " + $_.Exception.Message }
"st.zwA type now=" + $st.zwA.GetType().Name
