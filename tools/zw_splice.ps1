$p = 'C:\Users\leebj\Documents\Claude\wuxia-q\server\server2.ps1'
$s = [IO.File]::ReadAllText($p)
$block = [IO.File]::ReadAllText('C:\Users\leebj\Documents\Claude\wuxia-q\tools\zwblock.txt')
$block = $block -replace "`r`n", "`n" -replace "`n", "`r`n"
$a = $s.IndexOf('  # ---- zhuwei (')
$b = $s.IndexOf('  function H-SummitJ($st) {')
if ($a -lt 0 -or $b -lt 0 -or $b -le $a) { throw "markers not found a=$a b=$b" }
$s = $s.Substring(0, $a) + $block + $s.Substring($b)
[IO.File]::WriteAllText($p, $s, (New-Object System.Text.UTF8Encoding($false)))
"spliced old={0} new={1}" -f ($b - $a), $block.Length
