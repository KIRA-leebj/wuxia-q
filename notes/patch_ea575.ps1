$root = 'C:\Users\leebj\Documents\Claude\wuxia-q'
$files = @('server\state.json', 'server\state.z2.json', 'server\state.z8.json')
$old = '"ben":"{\"hp\":0.39,\"huti\":300}","attr":93,"grow":11.31'
$new = '"ben":"{\"ap\":2.0,\"houjia\":2000}","attr":93,"grow":20.6'
$bk = Join-Path $root ('backup\pre-ea575-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Force -Path $bk | Out-Null
foreach ($f in $files) {
  $p = Join-Path $root $f
  if (-not (Test-Path $p)) { Write-Output ($f + ': missing'); continue }
  Copy-Item $p $bk -Force
  $t = [System.IO.File]::ReadAllText($p)
  $n = ([regex]::Matches($t, [regex]::Escape($old))).Count
  if ($n -ne 1) { Write-Output ($f + ': pattern count = ' + $n + ' (skipped)'); continue }
  $t = $t.Replace($old, $new)
  [System.IO.File]::WriteAllText($p, $t, (New-Object System.Text.UTF8Encoding($false)))
  $ok = ([regex]::Matches([System.IO.File]::ReadAllText($p), [regex]::Escape($new))).Count
  Write-Output ($f + ': replaced, verify=' + $ok)
}
Write-Output ('backup: ' + $bk)
