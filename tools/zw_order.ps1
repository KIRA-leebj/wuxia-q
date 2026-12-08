$p = 'C:\Users\leebj\Documents\Claude\wuxia-q\server\server2.ps1'
$s = [IO.File]::ReadAllText($p)
$a = $s.IndexOf('      if ($type -eq 176 -and $json -match')
$b = $s.IndexOf('      if ($type -eq 368 -and $json -match')
if ($a -lt 0 -or $b -le $a) { throw "markers $a $b" }
$mid = $s.Substring($a, $b - $a)
$mid = $mid -replace '(\r\n)(\s*)H-Save \$st', '$1$2$zj = H-ZwJ $st$1$2H-Save $st'
$mid = $mid.Replace('(H-ZwJ $st)', '$zj')
$s = $s.Substring(0, $a) + $mid + $s.Substring($b)
[IO.File]::WriteAllText($p, $s, (New-Object System.Text.UTF8Encoding($false)))
"patched"
