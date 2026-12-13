$line = $null
foreach ($l in [System.IO.File]::ReadLines('C:/Users/leebj/Documents/Claude/wuxia-q/notes/server.log')) {
  if ($l -match 'TX number=3 type=125' -and $l -match '"id":"HA356"') { $line = $l; break }
}
if (-not $line) { Write-Output 'no gamedata line'; exit }
$i = $line.IndexOf('json=')
$o = $line.Substring($i + 5) | ConvertFrom-Json
$weights = @{}
foreach ($l in [System.IO.File]::ReadLines('C:/Users/leebj/Documents/Claude/wuxia-q/decomp/cfg/skills.txt')) {
  if ($l -match '^(S[A-Z][0-9]{3})\s') {
    $tid = $Matches[1]
    if ($l -match '"weight":([0-9.]+)') { $weights[$tid] = [double]$Matches[1] }
  }
}
foreach ($ht in @('HA356', 'HA353', 'HA355')) {
  $h = $o.heroes.$ht
  $sar = [double]$h.skill_add_rate + [double]$h.xiulian_status.skill_add_rate
  Write-Output ('=== ' + $ht + ' sar=' + $sar + ' ===')
  $inn = $null
  if ($h.skill -and $h.skill.tid) { $inn = [string]$h.skill.tid }
  if ($inn) { Write-Output ('innate ' + $inn + ' weight=' + $weights[$inn]) }
  foreach ($s in $o.skills) {
    if ($s -and $s.hid -and ([string]$s.hid -eq $ht)) {
      Write-Output ('worn ' + $s.tid + ' lv=' + $s.level + ' weight=' + $weights[[string]$s.tid])
    }
  }
  if ($h.heroCfgSkillWeight) { Write-Output ('skillWeight=' + $h.heroCfgSkillWeight) }
}
