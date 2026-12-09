param([string]$Target = 'both')
# one-shot grant for 2026-12-10: 2 copies of every xinfa skill + 10 wuhun / 10 yuhun soul stones.
# Same storage shapes the server itself writes (st.skills / st.ss), depth 6 like H-Save.
$root = Split-Path -Parent $PSScriptRoot
$rng = New-Object System.Random

function Read-Cfg($rel) {
  $out = @()
  $p = Join-Path $root $rel
  foreach ($line in [System.IO.File]::ReadLines($p)) {
    $ti = $line.IndexOf([char]9); if ($ti -le 0) { continue }
    $out += ($line.Substring($ti + 1) | ConvertFrom-Json)
  }
  return , $out
}

$skills = Read-Cfg 'decomp\cfg\skills.txt'
$xfs = @($skills | Where-Object { [string]$_.type -eq 'str_equip_type_0' })

$pool = @{ atkSoul = @(); defSoul = @() }
foreach ($r in (Read-Cfg 'decomp\cfg\soulstoneattrs.txt')) {
  if (($r.PSObject.Properties.Name -contains 'scope') -or (@('random', 'all', 'basis') -contains [string]$r.attrName)) { continue }
  if ($pool.ContainsKey([string]$r.soulType)) { $pool[[string]$r.soulType] += $r }
}

function Roll-One($sub) {
  $p = @($pool[$sub])
  $tot = 0; foreach ($x in $p) { $tot += [Math]::Max(1, [int]$x.weight) }
  $k = $script:rng.Next([Math]::Max(1, $tot)); $r = $p[0]
  foreach ($x in $p) { $k -= [Math]::Max(1, [int]$x.weight); if ($k -lt 0) { $r = $x; break } }
  $lo = [double]$r.attrMin; $hi = [double]$r.attrMax
  $v = $lo + ($hi - $lo) * (0.5 + 0.5 * $script:rng.NextDouble())
  if ([string]$r.attrType -eq 'value') { $v = [Math]::Max(1, [Math]::Round($v)) } else { $v = [Math]::Max(0.001, [Math]::Round($v, 3)) }
  return [pscustomobject]@{ t = [string]$r.tid; v = $v }
}

function Grant-File($path) {
  $st = Get-Content $path -Raw | ConvertFrom-Json
  # ---- xinfa skills: two copies each, level 6 (the server cap) ----
  $sn = 0
  foreach ($s in @($st.skills)) { if ($s -and ([string]$s.id -match '^s(\d+)$')) { $n2 = [int]$Matches[1]; if ($n2 -gt $sn) { $sn = $n2 } } }
  $add = @()
  foreach ($tid in @($xfs | ForEach-Object { [string]$_.tid })) {
    for ($c = 0; $c -lt 2; $c++) {
      $sn++
      $add += [pscustomobject]@{ id = ('s' + $sn); tid = $tid; level = 6 }
    }
  }
  $st.skills = @(@($st.skills | Where-Object { $_ }) + $add)
  # ---- soul stones: 10 wuhun (SS001) + 10 yuhun (SS002), 8 attributes each ----
  $on = 0
  foreach ($s in @($st.ss)) { if ($s -and ([string]$s.id -match '^OS(\d+)$')) { $n3 = [int]$Matches[1]; if ($n3 -gt $on) { $on = $n3 } } }
  $sadd = @()
  foreach ($spec in @(@('SS001', 'atkSoul'), @('SS002', 'defSoul'))) {
    for ($c = 0; $c -lt 10; $c++) {
      $on++
      $at = @()
      for ($i = 0; $i -lt 8; $i++) { $at += (Roll-One $spec[1]) }
      $sadd += [pscustomobject]@{ id = ('OS' + $on); tid = [string]$spec[0]; hid = ''; at = $at }
    }
  }
  $st.ss = @(@($st.ss | Where-Object { $_ }) + $sadd)
  (ConvertTo-Json -InputObject $st -Depth 6 -Compress) | Set-Content -Path $path -Encoding ascii
  "granted to $path : skills +$($add.Count) (total $(@($st.skills).Count)), stones +$($sadd.Count) (total $(@($st.ss).Count))"
}

$files = @()
if ($Target -eq 'both' -or $Target -eq '1') { $files += (Join-Path $root 'server\state.json') }
if ($Target -eq 'both' -or $Target -eq '8') { $files += (Join-Path $root 'server\state.z8.json') }
foreach ($f in $files) { Grant-File $f }
