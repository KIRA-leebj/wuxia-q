$ErrorActionPreference = 'Continue'
# stop the old listener (pid from netstat on 8081)
$pids = @()
try { $pids = (Get-NetTCPConnection -LocalPort 8081 -State Listen -ErrorAction Stop).OwningProcess } catch {}
foreach ($p in $pids) {
  Write-Output ('stopping pid ' + $p)
  try { Stop-Process -Id $p -Force -ErrorAction Stop } catch { Write-Output ('stop failed: ' + $_.Exception.Message) }
}
Start-Sleep -Seconds 2
$still = @()
try { $still = (Get-NetTCPConnection -LocalPort 8081 -State Listen -ErrorAction SilentlyContinue) } catch {}
if ($still) { Write-Output 'port 8081 still listening'; exit 1 }
Write-Output 'port 8081 free'
$srv = 'C:/Users/leebj/Documents/Claude/wuxia-q/server/server2.ps1'
Start-Process powershell -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $srv -WindowStyle Hidden
Start-Sleep -Seconds 3
$now = @()
try { $now = (Get-NetTCPConnection -LocalPort 8081 -State Listen -ErrorAction SilentlyContinue) } catch {}
if ($now) { Write-Output ('new listener pid: ' + (($now | ForEach-Object { $_.OwningProcess }) -join ',')) } else { Write-Output 'not listening yet' }
