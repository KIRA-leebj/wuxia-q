$p = 'C:\Users\leebj\Documents\Claude\wuxia-q\server\server2.ps1'
$s = [IO.File]::ReadAllText($p, [Text.Encoding]::ASCII)
$pat = 'function H-BagSet\(\$bag, \$tid, \$n\) \{\r?\n\s*if \(\$bag\.PSObject\.Properties\.Name -contains \$tid\) \{\r?\n'
$ev = {
  param($m)
  $m.Value + '      if ([int]$n -lt [int]$bag.$tid) { return }' + "`r`n"
}
$s2 = [regex]::Replace($s, $pat, $ev)
"changed: $($s2.Length -ne $s.Length)"
[IO.File]::WriteAllText($p, $s2, [Text.Encoding]::ASCII)
$e = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($p, [ref]$null, [ref]$e)
"parse errors: $($e.Count)"
