param([int]$Zone = 8)
$f = 'C:\Users\leebj\Documents\Claude\wuxia-q\server\state' + $(if ($Zone -eq 1) { '.json' } else { ".z$Zone.json" })
$s = Get-Content $f -Raw | ConvertFrom-Json
Write-Output ("af count: " + @($s.af).Count)
$i = 0
foreach ($a in @($s.af)) { Write-Output ("[$i] " + (($a | ConvertTo-Json -Compress -Depth 6).Substring(0, [Math]::Min(400, ($a | ConvertTo-Json -Compress -Depth 6).Length)))); $i++ }
