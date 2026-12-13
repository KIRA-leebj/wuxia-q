$p = 'C:/Users/leebj/Documents/Claude/wuxia-q/server/state.z8.json'
$o = Get-Content $p -Raw | ConvertFrom-Json
$tlv = $o.tlv
if (-not $tlv) { Write-Output 'no tlv'; exit }
$names = $tlv.PSObject.Properties.Name
Write-Output ('tlv entries: ' + $names.Count)
foreach ($tid in @('HA353','HA355','HA354','HA356')) {
  if ($names -contains $tid) { Write-Output ($tid + ' tlv=' + $tlv.$tid) } else { Write-Output ($tid + ' no tlv') }
}
Write-Output '--- skills records (HA353/HA355/HA354) ---'
foreach ($sk in @($o.skills)) {
  if ($sk -and ($sk.hid -eq 'HA353' -or $sk.hid -eq 'HA355' -or $sk.hid -eq 'HA354')) {
    Write-Output ($sk.hid + ' ' + $sk.tid + ' lv=' + $sk.level)
  }
}
