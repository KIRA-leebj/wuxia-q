# Restart only the fake server (the game stays open; it reconnects on its next request).
$root = Split-Path -Parent $PSScriptRoot
$e = $null
[void][System.Management.Automation.Language.Parser]::ParseFile("$root\server\server2.ps1", [ref]$null, [ref]$e)
if ($e.Count) { $e | ForEach-Object { "PARSE ERROR line $($_.Extent.StartLineNumber): " + $_.Message }; exit 1 }
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
  Where-Object { $_.CommandLine -match 'server2\.ps1' } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
Start-Sleep -Milliseconds 800
Start-Process powershell -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',"$root\server\server2.ps1" -WindowStyle Hidden
Start-Sleep -Seconds 2
"server restarted"
