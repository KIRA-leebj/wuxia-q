$root = 'C:\Users\leebj\Documents\Claude\wuxia-q'
$log = Join-Path $root 'notes\server.log'
Write-Output '--- log: connects / logins / zone binds ---'
$hits = Select-String -Path $log -Pattern 'CONNECT|zone ->|login id=|login reply|listening on' | Select-Object -Last 14
foreach ($h in $hits) {
  $s = $h.Line
  if ($s.Length -gt 130) { $s = $s.Substring(0, 130) + '...' }
  Write-Output $s
}
Write-Output '--- state files ---'
Get-ChildItem (Join-Path $root 'server') -Filter 'state*.json' | Sort-Object Name | Select-Object Name, Length, LastWriteTime | Format-Table -AutoSize
foreach ($f in @('state.json', 'state.z2.json', 'state.z8.json')) {
  $p = Join-Path $root ('server\' + $f)
  if (Test-Path $p) {
    try {
      $o = Get-Content $p -Raw | ConvertFrom-Json
      $ch = $o.chief
      $hc = 0
      if ($o.heroes) { $hc = ($o.heroes.PSObject.Properties | Measure-Object).Count }
      Write-Output ("{0}: chief lv={1} name={2} heroes={3}" -f $f, $ch.level, $ch.name, $hc)
    } catch { Write-Output ("{0}: parse failed {1}" -f $f, $_.Exception.Message) }
  }
}
