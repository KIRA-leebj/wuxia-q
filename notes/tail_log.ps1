param([int]$n = 60, [int]$max = 160)
$log = 'C:\Users\leebj\Documents\Claude\wuxia-q\notes\server.log'
$lines = Get-Content $log -Tail $n
foreach ($l in $lines) {
  $s = $l
  if ($s.Length -gt $max) { $s = $s.Substring(0, $max) + '...' }
  Write-Output $s
}
