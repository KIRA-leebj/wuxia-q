$p = 'C:\Users\leebj\Documents\Claude\wuxia-q\server\state.json'
$old = '"attr":85,"mt":"ap","grow":10.8,"ben":{"hp":0.39,"huti":300}'
$new = '"attr":85,"mt":"ap","grow":20.6,"ben":{"ap":2.0,"houjia":2000}'
$t = [System.IO.File]::ReadAllText($p)
$n = ([regex]::Matches($t, [regex]::Escape($old))).Count
if ($n -ne 1) { Write-Output ('pattern count = ' + $n); exit }
$t = $t.Replace($old, $new)
[System.IO.File]::WriteAllText($p, $t, (New-Object System.Text.UTF8Encoding($false)))
Write-Output ('replaced, verify=' + ([regex]::Matches([System.IO.File]::ReadAllText($p), [regex]::Escape($new))).Count)
