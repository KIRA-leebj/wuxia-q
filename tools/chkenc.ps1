$p = 'server/server2.ps1'
$b = [IO.File]::ReadAllBytes($p)
$bad = 0
foreach ($x in $b) { if ($x -gt 127) { $bad++ } }
'nonascii=' + $bad + ' bytes=' + $b.Length
$e = $null
[void][System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path $p), [ref]$null, [ref]$e)
'parseerrors=' + $e.Count
