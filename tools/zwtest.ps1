param([string]$Root = "C:\Users\leebj\Documents\Claude\wuxia-q", [string]$State = "state.z8.json")
$src = [IO.File]::ReadAllText((Join-Path $Root 'server\server2.ps1'))
$a = $src.IndexOf('$script:handler = {')
$b = $src.IndexOf('  try {' + "`r`n" + '    while ($true) {')
$prefix = $src.Substring($a + '$script:handler = {'.Length, $b - $a - '$script:handler = {'.Length)
$prefix = $prefix -replace 'param\(\$sock, \$logFile, \$variantFile, \$keyBytes, \$stateFile, \$equipTids, \$heroTids, \$heroCfg\)', ''
$tmp = Join-Path $env:TEMP 'wuxiaq_zwtest'
New-Item -ItemType Directory -Force $tmp | Out-Null
$stateFile = Join-Path $tmp 'zw_state.json'
Copy-Item (Join-Path $Root ('server\' + $State)) $stateFile -Force
$logFile = Join-Path $tmp 'zwtest.log'; '' | Set-Content $logFile
$variantFile = Join-Path $tmp 'none.txt'
$keyBytes = [Text.Encoding]::ASCII.GetBytes('d30c2c41b808ab97')
$equipTids = @(); $heroTids = @(); $heroCfg = @{}
foreach ($line in [IO.File]::ReadAllLines((Join-Path $Root 'decomp\cfg\heroes.txt'))) {
  $p = $line.Split("`t", 2); if ($p[0] -match '^H[ABCD]\d{3}$') { $heroCfg[$p[0]] = ($p[1] | ConvertFrom-Json) }
}
$sock = New-Object PSObject; $sock | Add-Member -MemberType ScriptMethod -Name GetStream -Value { return $null }
. ([scriptblock]::Create($prefix))
$rootDir = $Root
$st = H-Load
$st | Add-Member -NotePropertyName zwH -NotePropertyValue ([pscustomobject]@{ '0' = 'HA002'; '1' = 'HA003'; '5' = 'HB104' }) -Force
$st | Add-Member -NotePropertyName shengwang -NotePropertyValue 5000 -Force
"owned count: " + (H-ZwOwned $st).Count
$zwj = H-ZwJ $st
$z = $zwj | ConvertFrom-Json
"slots: " + @($z.slots).Count
for ($i = 0; $i -lt @($z.slots).Count; $i++) {
  $s = $z.slots[$i]
  "slot {0}: actualHid={1} attr={2} grade={3} inc={4} good={5}" -f $i, $s.actualHid, $s.attribute.attr, $s.attribute.grade, $s.attribute.increase, @($s.goodHero.hids).Count
}
$zb = H-ZwBenefit $st
"benefit: " + (($zb.Keys | ForEach-Object { "$_=$($zb[$_])" }) -join ', ')
$bd = H-ArenaBoard $st
"arena me=" + $bd.me + " rows=" + $bd.rows.Count + " scores=" + (($bd.rows | ForEach-Object { $_.r.id + ':' + $_.r.sc + '@' + $_.pos }) -join ' ')
