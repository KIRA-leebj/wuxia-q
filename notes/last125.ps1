$log = 'C:/Users/leebj/Documents/Claude/wuxia-q/notes/server.log'
$line = $null
foreach ($l in [System.IO.File]::ReadLines($log)) {
  if ($l -match 'TX number=3 type=125') { $line = $l }
}
if (-not $line) { Write-Output 'no 125 reply'; exit }
Write-Output ('len=' + $line.Length)
$i = $line.IndexOf('json=')
$o = $line.Substring($i + 5) | ConvertFrom-Json
foreach ($tid in @('HA354','HA356','HA355','HA353')) {
  $h = $o.heroes.$tid
  if (-not $h) { Write-Output ($tid + ' missing'); continue }
  Write-Output ($tid + ' lv=' + $h.level + ' hr=' + $h.hr + ' dr=' + $h.dr + ' chr=' + $h.chr + ' crr=' + $h.crr + ' cm=' + $h.cm + ' dex=' + $h.dex + ' ap=' + $h.ap)
}
