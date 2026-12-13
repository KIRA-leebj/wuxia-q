$lines = Get-Content 'C:\Users\leebj\Documents\Claude\wuxia-q\decomp\cfg\equips.txt'
function RowJson($tid) {
  $row = $lines | Where-Object { $_ -like ($tid + "`t*") } | Select-Object -First 1
  return ($row.Substring($row.IndexOf("`t") + 1) | ConvertFrom-Json)
}
$a = RowJson 'EA843'
$b = RowJson 'EA575'
$sa = 0.0; $sb = 0.0
Write-Output ('EA843 upLimit: ' + (($a.tpConfig | ForEach-Object { $_.upLimit }) -join ', '))
Write-Output ('EA575 upLimit: ' + (($b.tpConfig | ForEach-Object { $_.upLimit }) -join ', '))
foreach ($t in $a.tpConfig) { $sa += [double]$t.upLimit }
foreach ($t in $b.tpConfig) { $sb += [double]$t.upLimit }
Write-Output ('sum EA843=' + [Math]::Round($sa, 4) + '  EA575=' + [Math]::Round($sb, 4))
Write-Output ('EA843 prob: ' + (($a.tpConfig | ForEach-Object { $_.probability }) -join ', '))
Write-Output ('EA575 prob: ' + (($b.tpConfig | ForEach-Object { $_.probability }) -join ', '))
