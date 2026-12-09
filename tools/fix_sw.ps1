$p = 'server\state.json'
Copy-Item $p 'backup\state.before-sw-fix.json' -Force
$s = Get-Content $p -Raw | ConvertFrom-Json
$s | Add-Member -NotePropertyName shengwang -NotePropertyValue ([int64]10000000000) -Force
(ConvertTo-Json -InputObject $s -Depth 8 -Compress) | Set-Content -Path $p -Encoding ascii
$a = Get-Content $p -Raw | ConvertFrom-Json
'shengwang now = ' + $a.shengwang + ' coins=' + $a.coins + ' credits=' + $a.credits
