param(
  [string]$Root = "C:\Users\leebj\Documents\Claude\wuxia-q",
  [int]$Limit = 0
)
# Offline check of the package / box code in server\server2.ps1: loads the handler's helper functions
# (everything before the receive loop) against a scratch save, then opens every package and box that
# can be reached from the stores and checks that each drop the server would send is valid JSON.
$src = [System.IO.File]::ReadAllText((Join-Path $Root 'server\server2.ps1'))
$a = $src.IndexOf('$script:handler = {')
$b = $src.IndexOf('  try {' + "`r`n" + '    while ($true) {')
if ($b -lt 0) { $b = $src.IndexOf('  try {' + "`n" + '    while ($true) {') }
if ($a -lt 0 -or $b -lt 0) { throw "handler prefix not found" }
$prefix = $src.Substring($a + '$script:handler = {'.Length, $b - $a - '$script:handler = {'.Length)
$prefix = $prefix -replace 'param\(\$sock, \$logFile, \$variantFile, \$keyBytes, \$stateFile, \$equipTids, \$heroTids, \$heroCfg\)', ''

$tmp = Join-Path $env:TEMP 'wuxiaq_pkgtest'
New-Item -ItemType Directory -Force $tmp | Out-Null
# the handler derives the project root from the save path (<root>\server\state.json)
$stateFile = Join-Path $Root 'server\pkgtest_state.json'
$logFile = Join-Path $tmp 'pkgtest.log'
'' | Set-Content $logFile
if (Test-Path $stateFile) { Remove-Item $stateFile -Confirm:$false }
$variantFile = Join-Path $tmp 'none.txt'
$keyBytes = [System.Text.Encoding]::ASCII.GetBytes('d30c2c41b808ab97')
$equipTids = @(); $heroTids = @(); $heroCfg = @{}
$sock = New-Object PSObject
$sock | Add-Member -MemberType ScriptMethod -Name GetStream -Value { return $null }
. ([scriptblock]::Create($prefix))

$st = H-Load
$st.hero = 'HA002'
$bad = 0; $opened = 0; $kinds = @{}
function Test-Frags($tid, $frags) {
  foreach ($f in @($frags)) {
    try { $null = ('{' + $f + '}') | ConvertFrom-Json } catch { $script:bad++; "BAD JSON from $tid : " + $f.Substring(0, [Math]::Min(200, $f.Length)) }
    $k = $f.Substring(1, $f.IndexOf('"', 1) - 1)
    $script:kinds[$k] = 1 + [int]$script:kinds[$k]
  }
}
# roots: everything sold in the stores
$roots = @()
foreach ($f in 'paymentItemPackage', 'paymentitem', 'paymentitemGM', 'gmarket') {
  $p = Join-Path $Root ('decomp\cfg\' + $f + '.txt')
  if (Test-Path $p) { foreach ($m in [regex]::Matches([System.IO.File]::ReadAllText($p), '"itemId":"([^"]+)"')) { $roots += $m.Groups[1].Value } }
}
$roots = @($roots | Select-Object -Unique)
$queue = New-Object System.Collections.Queue
foreach ($r in $roots) { $queue.Enqueue($r) }
$seen = @{}
$sw = [System.Diagnostics.Stopwatch]::StartNew()
while ($queue.Count -gt 0) {
  $t = [string]$queue.Dequeue()
  if ($seen.ContainsKey($t)) { continue }
  $seen[$t] = 1
  if ($t -notmatch '^I[BP]') { continue }
  $ic = H-CfgRow 'items' $t
  if (-not $ic) { "no cfg for $t"; $bad++; continue }
  foreach ($d in @($ic.drops)) { if ($d -and [string]$d.tid -match '^I[BPK]') { $queue.Enqueue([string]$d.tid) } }
  $opened++
  if ([int]$ic.openBoxNums -gt 0) {
    # choose-one box: every choice must be grantable
    foreach ($d in @($ic.drops)) { if ($d) { Test-Frags $t (H-Grant $st $d.tid $d.num) } }
  } else {
    Test-Frags $t (H-OpenOne $st $ic)
  }
  if ($Limit -gt 0 -and $opened -ge $Limit) { break }
}
$sw.Stop()
H-Save $st
"containers opened: $opened of $($seen.Count) reachable tids, bad: $bad, seconds: $([int]$sw.Elapsed.TotalSeconds)"
"drop kinds: " + (($kinds.GetEnumerator() | Sort-Object Name | ForEach-Object { $_.Name + '=' + $_.Value }) -join ' ')
"save now: equips=$(@($st.equips).Count) skills=$(@($st.skills).Count) forms=$(@($st.forms).Count) items=$(@($st.items.PSObject.Properties).Count) souls=$(@($st.souls.PSObject.Properties).Count) parts=$(@($st.parts.PSObject.Properties).Count) koujues=$(@($st.koujues.PSObject.Properties).Count) coins=$($st.coins) credits=$($st.credits)"
"skipped (from log):"
Get-Content $logFile | Where-Object { $_ -match 'skipped' } | ForEach-Object { ($_ -replace '^\[[^\]]+\] ', '') -replace ' x\d+ ', ' ' } | Group-Object | Sort-Object Count -Descending | Select-Object -First 30 | ForEach-Object { "  {0} x{1}" -f $_.Name, $_.Count }
# the save must survive a reload and the login reply parts must be valid JSON
$st2 = H-Load
foreach ($pair in @(@('skills', (H-ListJ $st2.skills 'H-SkillJ')), @('formations', (H-ListJ $st2.forms 'H-FormJ')), @('parts', (H-BagJ $st2.parts)), @('items', (H-BagJ $st2.items)))) {
  try { $null = $pair[1] | ConvertFrom-Json; "login part $($pair[0]): ok ($($pair[1].Length) chars)" } catch { "login part $($pair[0]): BAD JSON" }
}
$eqBad = 0
foreach ($e in @($st2.equips)) { try { $null = (H-Equip $e) | ConvertFrom-Json } catch { $eqBad++ } }
"equips reloaded: $(@($st2.equips).Count), bad json: $eqBad"
if (@($st2.equips).Count -gt 0) { "sample equip: " + (H-Equip @($st2.equips)[0]) }
if (@($st2.skills).Count -gt 0) { "sample skill: " + (H-SkillJ @($st2.skills)[0]) }
if (@($st2.forms).Count -gt 0) { "sample formation: " + (H-FormJ @($st2.forms)[0]) }
Remove-Item $stateFile -Confirm:$false
