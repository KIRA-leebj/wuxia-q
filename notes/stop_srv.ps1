$pids = @()
try { $pids = (Get-NetTCPConnection -LocalPort 8081 -State Listen -ErrorAction Stop).OwningProcess } catch {}
foreach ($p in $pids) {
  Write-Output ('stopping pid ' + $p)
  try { Stop-Process -Id $p -Force -ErrorAction Stop } catch { Write-Output ('stop failed: ' + $_.Exception.Message) }
}
Start-Sleep -Seconds 2
$still = @()
try { $still = (Get-NetTCPConnection -LocalPort 8081 -State Listen -ErrorAction SilentlyContinue) } catch {}
if ($still) { Write-Output 'port 8081 still listening' } else { Write-Output 'port 8081 free' }
