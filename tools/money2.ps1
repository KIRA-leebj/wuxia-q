$p = 'C:\Users\leebj\Documents\Claude\wuxia-q\server\server2.ps1'
$s = [IO.File]::ReadAllText($p, [Text.Encoding]::ASCII)
$old = 'level = 71; exp = 0; coins = 100000; credits = 1000000;'
$new = 'level = 71; exp = 0; coins = 1000000000; credits = 10000000;'
$n = ([regex]::Matches($s, [regex]::Escape($old))).Count
"found $n"
$s = $s.Replace($old, $new)
[IO.File]::WriteAllText($p, $s, [Text.Encoding]::ASCII)
$e = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($p, [ref]$null, [ref]$e)
"parse errors: $($e.Count)"
