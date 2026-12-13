$files = @(
  'C:\Users\leebj\Documents\Claude\wuxia-q\server\state.json',
  'C:\Users\leebj\Documents\Claude\wuxia-q\server\state.z2.json',
  'C:\Users\leebj\Documents\Claude\wuxia-q\server\state.z8.json'
)
$pairs = @(
  @('"ben":{"ap":2.0,"houjia":2000}', '"ben":{"ap":0.8,"houjia":499.63}'),
  @('"ben":"{\"ap\":2.0,\"houjia\":2000}"', '"ben":"{\"ap\":0.8,\"houjia\":499.63}"')
)
foreach ($f in $files) {
  $t = [System.IO.File]::ReadAllText($f)
  $changed = 0
  foreach ($p in $pairs) {
    $c = ([regex]::Matches($t, [regex]::Escape($p[0]))).Count
    if ($c -gt 0) { $t = $t.Replace($p[0], $p[1]); $changed += $c }
  }
  if ($changed -gt 0) {
    [System.IO.File]::WriteAllText($f, $t, (New-Object System.Text.UTF8Encoding($false)))
  }
  Write-Output ((Split-Path $f -Leaf) + ': replaced=' + $changed)
}
