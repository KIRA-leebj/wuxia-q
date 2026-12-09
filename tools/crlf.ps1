$p = Join-Path (Split-Path $PSScriptRoot -Parent) 'server\server2.ps1'
$s = [IO.File]::ReadAllText($p)
$s = $s -replace "`r`n", "`n"
$s = $s -replace "`n", "`r`n"
[IO.File]::WriteAllText($p, $s, (New-Object System.Text.UTF8Encoding($false)))
"converted to CRLF"
