$path = 'C:\Users\leebj\Documents\Claude\wuxia-q\decomp\cfg\equips.txt'
$bytes = [System.IO.File]::ReadAllBytes($path)
$text = [System.Text.Encoding]::UTF8.GetString($bytes)
$lines = $text -split "`r`n|`n"
# locate rows
$ia = -1; $ib = -1
for ($i = 0; $i -lt $lines.Count; $i++) {
  if ($lines[$i].StartsWith("EA843`t")) { $ia = $i }
  if ($lines[$i].StartsWith("EA575`t")) { $ib = $i }
}
if ($ia -lt 0 -or $ib -lt 0) { Write-Output 'row not found'; exit 1 }
$entry = [regex]'"upLimit":([0-9.]+),"addValue1":([0-9.]+),"addValue2":([0-9.]+),"valueBonus":([0-9.]+),"probability":([0-9.]+)'
$ma = $entry.Matches($lines[$ia])
$mb = $entry.Matches($lines[$ib])
if ($ma.Count -ne 20 -or $mb.Count -ne 20) { Write-Output ('unexpected entry count ' + $ma.Count + '/' + $mb.Count); exit 1 }
$sb = New-Object System.Text.StringBuilder
$k = 0
$new = $entry.Replace($lines[$ib], {
  param($m)
  $script:k = $script:k + 1
  $up = $ma[$script:k - 1].Groups[1].Value
  return ('"upLimit":' + $up + ',"addValue1":' + $m.Groups[2].Value + ',"addValue2":' + $m.Groups[3].Value + ',"valueBonus":' + $m.Groups[4].Value + ',"probability":' + $m.Groups[5].Value)
})
$lines[$ib] = $new
[System.IO.File]::WriteAllText($path, ($lines -join "`r`n"), (New-Object System.Text.UTF8Encoding($false)))
# verify sums
$row = ($lines[$ib].Substring($lines[$ib].IndexOf("`t") + 1) | ConvertFrom-Json)
$s = 0.0; foreach ($t in $row.tpConfig) { $s += [double]$t.upLimit }
Write-Output ('EA575 new upLimit: ' + (($row.tpConfig | ForEach-Object { $_.upLimit }) -join ', '))
Write-Output ('sum=' + [Math]::Round($s, 4) + '  (expect 52.55)')
