$p = 'C:/Users/leebj/Documents/Claude/wuxia-q/server/state.z8.json'
$o = Get-Content $p -Raw | ConvertFrom-Json
foreach ($e in @($o.equips)) {
  if ($e -and ($e.tid -eq 'EA575' -or $e.tid -eq 'EA843')) {
    Write-Output ($e | ConvertTo-Json -Compress -Depth 4)
  }
}
