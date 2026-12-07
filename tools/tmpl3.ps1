$p = 'C:\Users\leebj\Documents\Claude\wuxia-q\server\server2.ps1'
$s = [IO.File]::ReadAllText($p, [Text.Encoding]::ASCII)
$old = 'shengwang = 10000000; skills = @()'
$new = 'shengwang = 10000000000; skills = @()'
$n = ([regex]::Matches($s,[regex]::Escape($old))).Count
"found $n"
$s = $s.Replace($old,$new)
[IO.File]::WriteAllText($p, $s, [Text.Encoding]::ASCII)
$e=$null;[void][System.Management.Automation.Language.Parser]::ParseFile($p,[ref]$null,[ref]$e);"errors $($e.Count)"
