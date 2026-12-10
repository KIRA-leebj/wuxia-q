param([int]$Seed = 12345, [int]$Rounds = 3, [string]$Suit = "", [switch]$Skill)
# Combat unit test: extract H-StatPct .. H-SimBattle out of server/server2.ps1, run it on a synthetic
# unit list and report which action kinds the rounds contain. Pure ASCII (same rule as the server).
# Usage: tools\simbattle_test.ps1 [-Seed 1] [-Rounds 3]
$root = Split-Path -Parent $PSScriptRoot
$srcPath = Join-Path $root 'server\server2.ps1'
$lines = [System.IO.File]::ReadAllLines($srcPath)

function Find-Line([string]$pattern, [int]$from) {
  for ($i = $from; $i -lt $lines.Count; $i++) { if ($lines[$i] -match $pattern) { return $i } }
  return -1
}
$start = Find-Line '^  function H-StatPct\(' 0
if ($start -lt 0) { throw 'H-StatPct not found' }
$sbStart = Find-Line '^  function H-SimBattle\(' $start
if ($sbStart -lt 0) { throw 'H-SimBattle not found' }
# brace counting from the function header to its closing line
$depth = 0; $end = -1; $seenBrace = $false
for ($i = $sbStart; $i -lt $lines.Count; $i++) {
  $code = ($lines[$i] -replace '#.*$', '')
  foreach ($ch in $code.ToCharArray()) {
    if ($ch -eq '{') { $depth++; $seenBrace = $true }
    elseif ($ch -eq '}') { $depth-- }
  }
  if ($seenBrace -and $depth -le 0) { $end = $i; break }
}
if ($end -lt 0) { throw 'could not find the end of H-SimBattle' }
$block = ($lines[$start..$end] -join "`r`n")
# also pull H-NeiliTail (the juezhan fragment helper that follows H-SimBattle)
$ntStart = Find-Line '^  function H-NeiliTail' $end
if ($ntStart -ge 0) {
  $d2 = 0; $seen2 = $false; $ntEnd = -1
  for ($i = $ntStart; $i -lt $lines.Count; $i++) {
    $code2 = ($lines[$i] -replace '#.*$', '')
    foreach ($ch in $code2.ToCharArray()) {
      if ($ch -eq '{') { $d2++; $seen2 = $true } elseif ($ch -eq '}') { $d2-- }
    }
    if ($seen2 -and $d2 -le 0) { $ntEnd = $i; break }
  }
  if ($ntEnd -gt 0) { $block = $block + "`r`n" + ($lines[$ntStart..$ntEnd] -join "`r`n") }
}
$tmp = Join-Path $env:TEMP ('simbattle_' + [guid]::NewGuid().ToString('N') + '.ps1')
[System.IO.File]::WriteAllText($tmp, $block)

# stubs the extracted code expects from the rest of the server
function H-Log($m) { }
$script:simWin = 1
$script:simNeili = ''
# the heroine-suit block asks the real server for the active heroine's suit bonuses; here the answer
# is fixed by -Suit so the same seed can be replayed with and without the suit.
$script:cur = [pscustomobject]@{ curXn = 'AH022' }
$SuitedJson = '{}'
if ($Suit) { $SuitedJson = '{' + $Suit + '}' }
function H-XnSuitBenefitJ($st, $hid) { return $SuitedJson }
function H-Has($o, $name) { return ($o -and ($o.PSObject.Properties.Name -contains $name) -and ($null -ne $o.$name)) }
$rng = New-Object System.Random $Seed
. $tmp
Remove-Item $tmp -Force

function New-Unit([int]$side, [int]$slot, [double]$hp, [double]$ap, [double]$dp, [double]$dex, [double]$lianji) {
  return [pscustomobject]@{
    side = $side; slot = $slot; lv = 220; tid = ('HT' + $side + $slot); j = 'null'
    hp = $hp; ap = $ap; mp = 1000; dp = $dp; dex = $dex
    hr = 0; dr = 0; chr = 0; crr = 0; cm = 0; sar = 0; tuxi = 0
    skl = @(); lianji = $lianji; xixue = 0; hunhou = 0; podan = 0; poji = 0
    zhansha = 0; huti = 0; hard = 0; houjia = 0; jianding = 0
    absorb_add_rate = 0; absorb_del_rate = 0; absorb_add_dp = 0; absorb_del_dp = 0; sap = 0
  }
}

# a durable pair of line-ups so several rounds happen and normal attacks are used
$bt = @()
$bt += (New-Unit 1 1 900000 3000 200 100 4000)   # ours: high lianji, front
$bt += (New-Unit 1 2 900000 2000 200 90 0)
$bt += (New-Unit 2 1 900000 3000 200 100 4000)   # theirs: front -> can counter
$bt += (New-Unit 2 4 900000 2000 200 80 0)

if ($Skill) {
  # force our units to always release a single-target skill so the juexue multiplier is exercised
  foreach ($u in @($bt | Where-Object { $_.side -eq 1 })) { $u.skl = @([pscustomobject]@{ tid = 'SA001'; w = 100; range = 'single'; power = 100; rap = 10.0; rmp = 0.0; rdex = 0.0 }) }
}
$roundsJ = H-SimBattle $bt
$kinds = @{}
$combo = 0; $counter = 0; $prevKey = ''
$prevRound = ''
foreach ($m in [regex]::Matches($roundsJ, '\[(\d+),"([^"]+)",(\d+),')) {
  $side = $m.Groups[1].Value; $kind = $m.Groups[2].Value; $slot = $m.Groups[3].Value
  $kinds[$kind] = 1 + [int]$kinds[$kind]
  if ($kind -eq 'counter') { $counter++ }
}
foreach ($rm in [regex]::Matches($roundsJ, '\[\[(.*?)\]\]')) { }
Write-Output ("action kinds: " + (($kinds.Keys | Sort-Object | ForEach-Object { $_ + 'x' + $kinds[$_] }) -join ','))
Write-Output ("counter actions: " + $counter)
Write-Output ("rounds length chars: " + $roundsJ.Length)
# bracket balance (the client parses this as a Lua table literal)
$open = ([regex]::Matches($roundsJ, '\[')).Count
$close = ([regex]::Matches($roundsJ, '\]')).Count
Write-Output ("brackets: open=$open close=$close balanced=" + ($open -eq $close))
$tot = 0; foreach ($m in [regex]::Matches($roundsJ, '\[\[(\d+),(\d+),')) { $tot += [int]$m.Groups[2].Value }
Write-Output ("damage total = " + $tot)
Write-Output ("win=" + $script:simWin)
Write-Output ("neili tail: " + (H-NeiliTail))
Write-Output ('rounds head: ' + $roundsJ.Substring(0, [Math]::Min(600, $roundsJ.Length)))
