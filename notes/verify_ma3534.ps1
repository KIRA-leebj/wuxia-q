param([int]$Zone = 8)
$root = 'C:\Users\leebj\Documents\Claude\wuxia-q'
$out = Join-Path $root ('notes\dump_ha052_z' + $Zone + '.json')
& (Join-Path $root 'tools\dump_hero.ps1') -Zone $Zone -Out $out -Tids HA052
if (-not (Test-Path $out)) { Write-Output 'no dump'; exit }
$o = Get-Content $out -Raw | ConvertFrom-Json
$h = $o.heroes.HA052
if (-not $h) { Write-Output ('zone ' + $Zone + ': no HA052 in hero list'); exit }
$names = @($h.PSObject.Properties | ForEach-Object { $_.Name })
foreach ($k in @('hp', 'crr', 'hunhou', 'houjia')) { if ($names -contains $k) { Write-Output ('  ' + $k + ' = ' + $h.$k) } }
foreach ($k in $names) { if ($k -match 'arri') { Write-Output ('  ' + $k + ' = ' + (($h.$k) -join ',')) } }
$worn = @()
foreach ($p in $o.equips.PSObject.Properties) { if ([string]$p.Value.hid -eq 'HA052') { $worn += ($p.Value.tid + '(' + $p.Name + ')') } }
Write-Output ('  worn: ' + ($worn -join ', '))
