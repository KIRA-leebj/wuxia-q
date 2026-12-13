$p = 'C:/Users/leebj/Documents/Claude/wuxia-q/server/state.z8.json'
$o = Get-Content $p -Raw | ConvertFrom-Json
Write-Output ('top keys: ' + (($o.PSObject.Properties.Name) -join ','))
$h = $o.heroes
if ($h) {
  Write-Output ('heroes type: ' + $h.GetType().Name)
  Write-Output ('hero keys: ' + (($h.PSObject.Properties.Name | Select-Object -First 12) -join ','))
  $ha = $h.HA354
  if ($ha) { Write-Output ('HA354 fields: ' + (($ha.PSObject.Properties.Name) -join ',')) }
}
