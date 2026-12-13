param([int]$Seed = 1, [string]$Suit = "", [string]$Case = "normal")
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

# ---- counter test body (notes only) ----
function New-U([int]$side, [int]$slot, [double]$hp, [double]$ap, [double]$dp, [double]$dex) {
  return [pscustomobject]@{
    side = $side; slot = $slot; lv = 220; tid = ('HT' + $side + $slot); j = 'null'
    hp = $hp; ap = $ap; mp = 1000; dp = $dp; dex = $dex
    hr = 100000; dr = 0; chr = 0; crr = 0; cm = 0; sar = 0; tuxi = 0
    skl = @(); lianji = 0; xixue = 0; hunhou = 0; podan = 0; poji = 0
    zhansha = 0; huti = 0; hard = 0; houjia = 0; jianding = 0
    absorb_add_rate = 0; absorb_del_rate = 0; absorb_add_dp = 0; absorb_del_dp = 0; sap = 0
  }
}
# 1v1, both on the front cell (1-based slot 2). A = side 1 (dex 300), B = side 2 (dex 100).
$A = New-U 1 2 90000000 10000 0 300
$B = New-U 2 2 90000000 1000 0 100
if ($Case -eq 'skill') {
  $B.skl = @([pscustomobject]@{ tid = 'SA001'; w = 100; range = 'single'; power = 100; rap = 10.0; rmp = 0.0; rdex = 0.0 })
}
if ($Case -eq 'full') {
  $A.chr = 1000000; $A.cm = 882; $A.podan = 5000
}
if ($Case -eq 'huti') { $B.skl = @([pscustomobject]@{ tid = 'SA001'; w = 100; range = 'single'; power = 100; rap = 10.0; rmp = 0.0; rdex = 0.0 }); $B.huti = 5000 }
if ($Case -eq 'dodge') { $A.hr = 0; $B.dr = 100000 }
if ($Case -eq 'xixue') { $A.xixue = 10000 }
if ($Case -eq 'floor') { $A.dex = 80000; $B.dex = 800000 }
if ($Case -eq 'jianding') {
  $A.chr = 1000000; $A.cm = 882; $B.jianding = 8000
}
$roundsJ = H-SimBattle @($A, $B)
$bActs = ([regex]::Matches($roundsJ, '\[2,"(normal|SA001)",2,')).Count
$aActs = ([regex]::Matches($roundsJ, '\[1,"(normal|SA001)",2,')).Count
$bSkill = ([regex]::Matches($roundsJ, '\[2,"SA001",2,')).Count
$c1 = [regex]::Matches($roundsJ, '\[1,"counter",2,\[\[(\d+),(\d+),(-?\d+),(\d+),"(\d+)"')
$c2 = [regex]::Matches($roundsJ, '\[2,"counter",2,\[\[(\d+),(\d+),(-?\d+),(\d+),"(\d+)"')
$dm = @($c1 | ForEach-Object { [int]$_.Groups[2].Value })
$fl = @($c1 | ForEach-Object { $_.Groups[5].Value } | Select-Object -Unique)
$mn = 0; $mx = 0
if ($dm.Count -gt 0) { $mn = ($dm | Measure-Object -Minimum).Minimum; $mx = ($dm | Measure-Object -Maximum).Maximum }
$op = ([regex]::Matches($roundsJ, '\[')).Count; $cl = ([regex]::Matches($roundsJ, '\]')).Count
Write-Output ("$Case seed=$Seed Bacts=$bActs (skill $bSkill) Aacts=$aActs counterByA=$($c1.Count) counterByB=$($c2.Count) dmg=$mn..$mx hdcr=" + ($fl -join '/') + " balanced=" + ($op -eq $cl))
