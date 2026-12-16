param([int]$Zone = 2)
$f = 'C:\Users\leebj\Documents\Claude\wuxia-q\server\state' + $(if ($Zone -eq 1) { '.json' } else { ".z$Zone.json" })
$s = Get-Content $f -Raw | ConvertFrom-Json
foreach ($e in @($s.equips)) {
  if (-not $e) { continue }
  if (@('EA785','EA788') -contains [string]$e.tid) { Write-Output ("equip " + $e.tid + " " + $e.id + " hid=" + $e.hid) }
}
foreach ($k in @($s.skills)) {
  if (-not $k) { continue }
  if ([string]$k.tid -eq 'SA636') { Write-Output ("skill SA636 " + $k.id + " hid=" + $k.hid) }
}
Write-Output ("HA001 slots: " + (@($s.hero | Where-Object { $_ -and [string]$_.tid -eq 'HA001' } | ForEach-Object { $_.id }) -join ','))
