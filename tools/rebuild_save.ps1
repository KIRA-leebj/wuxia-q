$root = 'C:\Users\leebj\Documents\Claude\wuxia-q'
$stateFile = Join-Path $root 'server\state.json'
$heroDir = Join-Path $root 'build\mly\assets\files\heroes'

# ---- 1. A-grade heroes that actually have art ----
$keep = @()
foreach ($ln in (Get-Content (Join-Path $root 'decomp\cfg\heroes.txt') -Encoding UTF8)) {
  $parts = $ln -split "`t", 2
  if ($parts.Count -lt 2) { continue }
  $j = $parts[1] | ConvertFrom-Json
  if ([string]$j.grade -ne 'A') { continue }
  if (-not (Test-Path (Join-Path $heroDir ([string]$j.assetId + '_image.plist')))) { continue }
  $keep += [string]$j.tid
}
$keep = @($keep | Select-Object -Unique)
"A-grade with art: $($keep.Count)"

$st = Get-Content $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json
$main = [string]$st.hero
if (-not ($keep -contains $main)) { $keep += $main }
$keep = @($keep | Select-Object -Unique)

# ---- 2. disciples: keep only A grade, max level ----
$st.xheroes = @($keep | Where-Object { $_ -ne $main })
$hlv = [pscustomobject]@{}
$hexp = [pscustomobject]@{}
foreach ($t in $keep) {
  $hlv | Add-Member -NotePropertyName $t -NotePropertyValue ([int]$st.heroLevel)
  $hexp | Add-Member -NotePropertyName $t -NotePropertyValue 0
}
$st.hlv = $hlv
$st.hexp = $hexp
# line-up: drop slots that point at removed heroes
$newSlots = @()
foreach ($s in @($st.slots)) { if ($s -and ($keep -contains [string]$s)) { $newSlots += [string]$s } else { $newSlots += $null } }
$st.slots = $newSlots
# talent / training tables: keep entries for kept heroes only
$tlv = [pscustomobject]@{}
$st.tlv.PSObject.Properties | Where-Object { $keep -contains $_.Name } | ForEach-Object { $tlv | Add-Member -NotePropertyName $_.Name -NotePropertyValue $_.Value }
$st.tlv = $tlv
$xst = [pscustomobject]@{}
$st.xst.PSObject.Properties | Where-Object { $keep -contains $_.Name } | ForEach-Object { $xst | Add-Member -NotePropertyName $_.Name -NotePropertyValue $_.Value }
$st.xst = $xst

# ---- 3. one copy of every equipment ----
$have = @{}
foreach ($e in @($st.equips)) { $have[[string]$e.tid] = 1 }
$rng = New-Object System.Random
$added = 0
foreach ($ln in (Get-Content (Join-Path $root 'decomp\cfg\equips.txt') -Encoding UTF8)) {
  $parts = $ln -split "`t", 2
  if ($parts.Count -lt 2) { continue }
  $c = $parts[1] | ConvertFrom-Json
  $tid = [string]$c.tid
  if (-not $tid) { continue }
  if ($have.ContainsKey($tid)) { continue }
  $id = 'E' + [int]$st.nextEquipId
  $st.nextEquipId = [int]$st.nextEquipId + 1
  if ($c.mainAttr -and $c.mainAttr.type) {
    $ma = $c.mainAttr
    $attr = [int][Math]::Round([double]$ma.initMin + ([double]$ma.initMax - [double]$ma.initMin) * $rng.NextDouble())
    $grow = [Math]::Round([double]$ma.upgradeMin + ([double]$ma.upgradeMax - [double]$ma.upgradeMin) * $rng.NextDouble(), 2)
    $eq = [pscustomobject]@{ id = $id; tid = $tid; value = [int]$c.value; attr = $attr; mt = [string]$ma.type; grow = $grow; ben = $c.benefit }
  } else {
    $eq = [pscustomobject]@{ id = $id; tid = $tid; value = 500; attr = 50 }
  }
  $st.equips = @($st.equips) + $eq
  $have[$tid] = 1
  $added++
}
"equips added: $added, total: $(@($st.equips).Count)"

(ConvertTo-Json -InputObject $st -Depth 6 -Compress) | Set-Content -Path $stateFile -Encoding ascii
"saved. disciples: $(@($st.xheroes).Count + 1)"
