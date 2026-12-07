$p = 'C:\Users\leebj\Documents\Claude\wuxia-q\server\server2.ps1'
$s = [IO.File]::ReadAllText($p, [Text.Encoding]::ASCII)
$old = '$zw = ''{"slots":[null,null,null],"positions":[],"saved_slots":[]}'''
$new = '$zw = ''{"slots":[{},{},{}],"positions":[],"saved_slots":[]}'''
$n = ([regex]::Matches($s, [regex]::Escape($old))).Count
"found $n"
$s = $s.Replace($old, $new)
[IO.File]::WriteAllText($p, $s, [Text.Encoding]::ASCII)
$e = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($p, [ref]$null, [ref]$e)
"parse errors: $($e.Count)"
