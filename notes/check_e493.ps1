$l = Get-Content 'C:\Users\leebj\Documents\Claude\wuxia-q\notes\server.log' -Tail 600
$hit = $l | Select-String -Pattern '"E493"' | Select-Object -Last 1
if (-not $hit) { Write-Output 'no E493' } else {
  $s = $hit.Line; $i = $s.IndexOf('"E493"')
  Write-Output ('...' + $s.Substring([Math]::Max(0, $i - 10), [Math]::Min(300, $s.Length - [Math]::Max(0, $i - 10))) + '...')
}
$hit2 = $l | Select-String -Pattern '"E226"' | Select-Object -Last 1
if ($hit2) {
  $s = $hit2.Line; $i = $s.IndexOf('"E226"')
  Write-Output ('E226: ...' + $s.Substring([Math]::Max(0, $i - 10), [Math]::Min(300, $s.Length - [Math]::Max(0, $i - 10))) + '...')
}
