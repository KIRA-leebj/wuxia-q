param(
  [string]$Root = "C:\Users\leebj\Documents\Claude\wuxia-q",
  [string]$State = "state.z8.json",
  [int]$Runs = 5
)
# Offline battle check: loads the server helper functions (everything before the receive loop)
# against a copy of a save, builds the deployed line-up and a rival line-up, then simulates
# battles and prints each unit's stats, the round count, the winner and any JSON problems.
$src = [System.IO.File]::ReadAllText((Join-Path $Root 'server\server2.ps1'))
$a = $src.IndexOf('$script:handler = {')
$b = $src.IndexOf('  try {' + "`r`n" + '    while ($true) {')
if ($b -lt 0) { $b = $src.IndexOf('  try {' + "`n" + '    while ($true) {') }
if ($a -lt 0 -or $b -lt 0) { throw "handler prefix not found" }
$prefix = $src.Substring($a + '$script:handler = {'.Length, $b - $a - '$script:handler = {'.Length)
$prefix = $prefix -replace 'param\(\$sock, \$logFile, \$variantFile, \$keyBytes, \$stateFile, \$equipTids, \$heroTids, \$heroCfg\)', ''

$tmp = Join-Path $env:TEMP 'wuxiaq_simtest'
New-Item -ItemType Directory -Force $tmp | Out-Null
$stateFile = Join-Path $tmp 'sim_state.json'
Copy-Item (Join-Path $Root ('server\' + $State)) $stateFile -Force
$logFile = Join-Path $tmp 'simtest.log'
'' | Set-Content $logFile
$variantFile = Join-Path $tmp 'none.txt'
$keyBytes = [System.Text.Encoding]::ASCII.GetBytes('d30c2c41b808ab97')
$equipTids = @(); $heroTids = @(); $heroCfg = @{}
# same hero cfg the server loads at startup (decomp\cfg\heroes.txt), otherwise every hero falls back
# to the generic per-grade numbers and the skills cannot be found
foreach ($line in [System.IO.File]::ReadAllLines((Join-Path $Root 'decomp\cfg\heroes.txt'))) {
  $p = $line.Split("`t", 2)
  if ($p[0] -match '^H[ABCD]\d{3}$') { $heroCfg[$p[0]] = ($p[1] | ConvertFrom-Json) }
}
$zongshi = @{
  'HA051' = @(600, 402, 528, 523, 166, 109, 17.6, 5.1, 15.2, 15.3, 0.8, 2)
  'HA053' = @(497, 482, 0, 446, 108, 109, 13.1, 18.3, 0, 17.2, 1.632, 2)
  'HA056' = @(546, 428, 624, 679, 156, 109, 8.3, 4.8, 17.1, 17.8, 0.6, 2)
  'HA062' = @(1152, 310, 576, 454, 166, 109, 21.1, 6.9, 11.4, 6.32, 1.36, 2)
}
foreach ($k in $zongshi.Keys) {
  $c = $heroCfg[$k]; if (-not $c) { continue }
  $v = $zongshi[$k]
  $c.hp = $v[0]; $c.ap = $v[1]; $c.mp = $v[2]; $c.dex = $v[3]; $c.dp = $v[4]; $c.zhenqi = $v[5]
  $c.growth.hp = $v[6]; $c.growth.ap = $v[7]; $c.growth.mp = $v[8]; $c.growth.dex = $v[9]; $c.growth.dp = $v[10]; $c.growth.zhenqi = $v[11]
}
$sock = New-Object PSObject
$sock | Add-Member -MemberType ScriptMethod -Name GetStream -Value { return $null }
. ([scriptblock]::Create($prefix))
# the prefix derives $rootDir from $stateFile (temp here), which would point the cfg loader at
# %TEMP%\decomp\cfg; point it back at the real checkout instead
$rootDir = $Root

$st = H-Load
$heroTid0 = [string]$st.hero
$hj0 = H-HeroJ $heroTid0 1 ([int]$st.heroLevel) 0 (H-Eids $st $heroTid0) @{}
$o0 = $null; try { $o0 = $hj0 | ConvertFrom-Json } catch { "hero json parse failed" }
if ($o0) {
  "player hero {0} lv={1} skill.tid=[{2}] cfgSkillId=[{3}] innate=[{4}] unitskills={5}" -f $heroTid0, $st.heroLevel, ([string]$o0.skill.tid), ([string]$heroCfg[$heroTid0].skillId), (H-InnateTid $heroTid0), (@(H-UnitSkills $o0 $heroTid0 $true).Count)
  $row0 = H-CfgRow 'skills' ([string]$o0.skill.tid)
  "skills cfg row found={0}" -f [bool]$row0
}
$bt = @()
foreach ($u in (H-DeployUnits $st)) { if ($u) { $bt += $u } }
"--- side 1"
foreach ($u in @($bt | Where-Object { $_.side -eq 1 })) {
  "slot {0} lv={1} hp={2} ap={3} mp={4} dex={5} dp={6} chr={7} cm={8} crr={9} skills={10}" -f $u.slot, $u.lv, $u.hp, $u.ap, $u.mp, $u.dex, $u.dp, $u.chr, $u.cm, $u.crr, (@($u.skl | ForEach-Object { $_.tid + '(' + $_.w + ')' }) -join ',')
}
$rival = [pscustomobject]@{ id = 'RT001'; name = 'test'; mainHero = 'HC321'; level = [int]$st.heroLevel; rank = 2 }
$bt2 = @($bt) + @(H-RivalUnits $rival 1.0)
"--- side 2"
foreach ($u in @($bt2 | Where-Object { $_.side -eq 2 })) {
  "slot {0} lv={1} hp={2} ap={3} dex={4} dp={5} skills={6}" -f $u.slot, $u.lv, $u.hp, $u.ap, $u.dex, $u.dp, (@($u.skl | ForEach-Object { $_.tid + '(' + $_.w + ')' }) -join ',')
}
for ($i = 1; $i -le $Runs; $i++) {
  $rounds = H-SimBattle $bt2
  $rj = $rounds | ConvertFrom-Json
  $acts = 0; $hits = 0; $crits = 0; $dodges = 0
  foreach ($rd in @($rj)) {
    foreach ($ac in @($rd)) {
      $acts++
      foreach ($tg in @($ac[3])) {
        if ([string]$tg[4][0] -eq '0') { $dodges++ }
        if ([string]$tg[4][1] -eq '1') { $crits++ }
        if ([int]$tg[1] -gt 0) { $hits++ }
      }
    }
  }
  "run {0}: rounds={1} win={2} actions={3} hits={4} crits={5} dodges={6}" -f $i, @($rj).Count, $script:simWin, $acts, $hits, $crits, $dodges
}
