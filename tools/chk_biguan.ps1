$l = [System.IO.File]::ReadAllLines((Join-Path (Split-Path -Parent $PSScriptRoot) 'decomp\cfg\biguan.txt'))
$j2 = (($l | Where-Object { $_ -match "^2\t" }) -split "`t", 2)[1] | ConvertFrom-Json
"rows2=" + @($j2).Count
"row20=" + ($j2[19] | ConvertTo-Json -Compress -Depth 5)
"row21=" + ($j2[20] | ConvertTo-Json -Compress -Depth 5)
$s = 0; foreach ($r in @($j2[0..19])) { $s += [int]$r.potential }
"sum20=" + $s
$j3 = (($l | Where-Object { $_ -match "^3\t" }) -split "`t", 2)[1] | ConvertFrom-Json
"row3=" + ($j3 | ConvertTo-Json -Compress -Depth 5)
