$t = 0
while ($t -lt 45) {
  $m = Select-String -Path 'C:\Users\leebj\Documents\Claude\wuxia-q\notes\server.log' -Pattern 'gamedata reply|ERROR|Exception' | Select-Object -Last 3
  if ($m) {
    $last = $m[-1].Line
    if ($last -match 'gamedata reply') {
      foreach ($x in $m) { $s = $x.Line; if ($s.Length -gt 110) { $s = $s.Substring(0,110) }; Write-Output $s }
      exit
    }
  }
  Start-Sleep -Seconds 3
  $t += 3
}
Write-Output 'timeout waiting for gamedata reply'
