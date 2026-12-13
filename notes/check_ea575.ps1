$l = Get-Content 'C:\Users\leebj\Documents\Claude\wuxia-q\notes\server.log' -Tail 400
$hit = $l | Select-String -Pattern 'EA575' | Select-Object -Last 2
if (-not $hit) { Write-Output 'no EA575 in last 400 lines' } else {
  foreach ($h in $hit) {
    $s = $h.Line
    $i = $s.IndexOf('EA575')
    $a = [Math]::Max(0, $i - 60)
    $b = [Math]::Min($s.Length, $i + 280)
    Write-Output ('...' + $s.Substring($a, $b - $a) + '...')
    Write-Output ''
  }
}
