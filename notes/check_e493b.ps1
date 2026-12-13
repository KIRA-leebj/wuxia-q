$l = Get-Content 'C:\Users\leebj\Documents\Claude\wuxia-q\notes\server.log' -Tail 400
$hit = $l | Select-String -Pattern '"E493":\{"id"' | Select-Object -Last 1
if (-not $hit) { Write-Output 'no E493 object' } else {
  $s = $hit.Line; $i = $s.IndexOf('"E493":')
  Write-Output ('...' + $s.Substring($i, [Math]::Min(260, $s.Length - $i)) + '...')
}
