$log = 'C:/Users/leebj/Documents/Claude/wuxia-q/notes/server.log'
$line = $null
$n = 0
foreach ($l in [System.IO.File]::ReadLines($log)) {
  if ($l -match '"HA353"') {
    if (-not $line -or $l.Length -gt $line.Length) { $line = $l }
    $n++
  }
}
Write-Output ('lines with HA353: ' + $n + ' longest=' + $(if ($line) { $line.Length } else { 0 }))
if (-not $line) { Write-Output 'no gamedata line'; exit }
$i = $line.IndexOf('json=')
$o = $line.Substring($i + 5) | ConvertFrom-Json
$fields = @('level','tpLevel','hp','ap','dp','mp','dex','hr','dr','chr','crr','cm','sap','skill_add_rate','skill_add_ap','lianji','xixue','zhansha','podan','tuxi','hunhou','huti','poji','houjia','jianding','hard','random','absorb_add_rate','absorb_add_dp','absorb_del_rate','absorb_del_dp')
foreach ($tid in @('HA353','HA355','HA354','HA356')) {
  $h = $o.heroes.$tid
  if (-not $h) { Write-Output ($tid + ' missing'); continue }
  Write-Output ('=== ' + $tid + ' ===')
  foreach ($f in $fields) {
    $v = $h.$f
    if ($null -ne $v) { Write-Output ($f + '=' + $v) }
  }
  if ($h.skill) { Write-Output ('skill=' + $h.skill.tid) }
  if ($h.xiulian_status) {
    Write-Output ('xiulian: hp=' + $h.xiulian_status.hp + ' ap=' + $h.xiulian_status.ap + ' dp=' + $h.xiulian_status.dp + ' mp=' + $h.xiulian_status.mp + ' dex=' + $h.xiulian_status.dex + ' sap=' + $h.xiulian_status.skill_add_ap + ' sar=' + $h.xiulian_status.skill_add_rate)
  }
}
