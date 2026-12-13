$srv = 'C:/Users/leebj/Documents/Claude/wuxia-q/server/server2.ps1'
Start-Process powershell -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $srv -WindowStyle Hidden
Start-Sleep -Seconds 3
$now = @()
try { $now = (Get-NetTCPConnection -LocalPort 8081 -State Listen -ErrorAction SilentlyContinue) } catch {}
if ($now) { Write-Output ('new listener pid: ' + (($now | ForEach-Object { $_.OwningProcess }) -join ',')) } else { Write-Output 'not listening yet' }
