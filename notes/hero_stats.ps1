$line = $null
foreach ($l in [System.IO.File]::ReadLines('C:/Users/leebj/Documents/Claude/wuxia-q/notes/server.log')) {
  if ($l -match '"id":"HA353"' -and $l -match 'TX ') { $line = $l; break }
}
$i = $line.IndexOf('json=')
$o = $line.Substring($i + 5) | ConvertFrom-Json
Write-Output ('heroes type: ' + $o.heroes.GetType().FullName)
Write-Output ('heroes keys (first 8): ' + (($o.heroes.PSObject.Properties.Name | Select-Object -First 8) -join ','))
Write-Output ('slots: ' + (($o.slots | ForEach-Object { [string]$_ }) -join ','))
foreach ($tid in @('HA353', 'HA355', 'HA356')) {
  $h = $o.heroes.$tid
  if (-not $h) { Write-Output ($tid + ' missing'); continue }
  $xs = $h.xiulian_status
  $bg = $h.biguan.attrs
  Write-Output ('=== ' + $tid + ' ===')
  Write-Output ('mp=' + $h.mp + ' tpLevel=' + $h.tpLevel + ' level=' + $h.level)
  Write-Output ('hero absorb: add_rate=' + $h.absorb_add_rate + ' add_dp=' + $h.absorb_add_dp + ' del_rate=' + $h.absorb_del_rate + ' del_dp=' + $h.absorb_del_dp)
  Write-Output ('xiulian absorb: add_rate=' + $xs.absorb_add_rate + ' add_dp=' + $xs.absorb_add_dp + ' del_rate=' + $xs.absorb_del_rate + ' del_dp=' + $xs.absorb_del_dp + ' mp=' + $xs.mp)
  Write-Output ('biguan mp=' + $bg.mp)
}
