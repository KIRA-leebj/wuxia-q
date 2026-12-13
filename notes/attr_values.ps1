$line = $null
$last = $null
foreach ($l in [System.IO.File]::ReadLines('C:/Users/leebj/Documents/Claude/wuxia-q/notes/server.log')) {
  if ($l -match 'TX number=3 type=125' -and $l -match '"id":"HA353"') { $last = $l }
}
if (-not $last) { Write-Output 'no gamedata line'; exit }
$i = $last.IndexOf('json=')
$o = $last.Substring($i + 5) | ConvertFrom-Json
$slots = @($o.slots | ForEach-Object { [string]$_ })
Write-Output ('slots: ' + ($slots -join ','))
$keys = @('lianji','xixue','zhansha','podan','tuxi','hunhou','huti','poji','houjia','jianding','hard','random','skill_add_rate','skill_add_ap')
foreach ($tid in $slots) {
  $h = $o.heroes.$tid
  if (-not $h) { continue }
  $vals = @()
  foreach ($k in $keys) { $vals += ($k + '=' + $h.$k) }
  Write-Output ($tid + ' lv=' + $h.level + ' ' + ($vals -join ' '))
}
