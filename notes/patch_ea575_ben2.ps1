$path = 'C:\Users\leebj\Documents\Claude\wuxia-q\decomp\cfg\equips.txt'
$text = [System.IO.File]::ReadAllText($path)
$old = '"benefit":{"ap":2.0,"houjia":2000}'
$new = '"benefit":{"ap":0.8,"houjia":499.63}'
$n = ([regex]::Matches($text, [regex]::Escape($old))).Count
if ($n -ne 1) { Write-Output ('pattern count = ' + $n); exit }
$text = $text.Replace($old, $new)
[System.IO.File]::WriteAllText($path, $text, (New-Object System.Text.UTF8Encoding($false)))
$row = Get-Content $path | Where-Object { $_ -like "EA575`t*" } | Select-Object -First 1
Write-Output ('EA575 benefit now: ' + $row.Substring($row.IndexOf('"benefit"'), 40))
