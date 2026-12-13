$lines = Get-Content 'C:\Users\leebj\Documents\Claude\wuxia-q\decomp\cfg\equips.txt'
foreach ($tid in @('EA843', 'EA575')) {
  $row = $lines | Where-Object { $_ -like ($tid + "`t*") } | Select-Object -First 1
  if (-not $row) { Write-Output ($tid + ': not found'); continue }
  $i = $row.IndexOf('"tpConfig"')
  $s = $row.Substring($i, [Math]::Min(420, $row.Length - $i))
  Write-Output ($tid + ': ' + $s)
  # sum addValue1 / addValue2 over all levels
  $json = $row.Substring($row.IndexOf("`t") + 1) | ConvertFrom-Json
  $s1 = 0.0; $s2 = 0.0
  foreach ($t in $json.tpConfig) { $s1 += [double]$t.addValue1; $s2 += [double]$t.addValue2 }
  Write-Output ('  sum addValue1=' + [Math]::Round($s1, 4) + ' addValue2=' + [Math]::Round($s2, 4))
}
