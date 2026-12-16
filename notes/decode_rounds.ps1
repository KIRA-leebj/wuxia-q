param([string]$File = 'C:\Users\leebj\Documents\Claude\wuxia-q\notes\rounds_z8_vs_z2.json')
$r = (Get-Content $File -Raw | ConvertFrom-Json)
$ri = 0
foreach ($round in @($r)) {
  $ri++
  Write-Output ("-- round $ri --")
  foreach ($a in @($round)) {
    $side = $a[0]; $kind = $a[1]; $slot = $a[2]
    $who = $(if ($side -eq 1) { 'A' } else { 'B' })
    $hits = @()
    foreach ($t in @($a[3])) {
      $hs = [string]$t[4]
      if ($hs.Length -gt 10) { $hs = $hs.Substring(0, 10) }
      $hits += ("t" + $t[0] + " dmg=" + $t[1] + " hp=" + $t[2] + "/" + $t[3] + " f=" + $hs + " src=" + $t[5] + "/" + $t[6])
    }
    Write-Output ("  $who s$slot [$kind] : " + ($hits -join ' ; '))
  }
}
