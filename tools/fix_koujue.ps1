# koujue: every kind is a 9-tier (max level) stack of 7 copies.
# koujues is the count bag (already 7 each); kjl is the per-kind level map read by
# H-KoujueVal / H-KoujueJ. The template had no kjl at all, so every copy showed as level 1.
$kinds = 1..17 | ForEach-Object { 'koujue{0:000}' -f $_ }
$map = '{' + (($kinds | ForEach-Object { '"' + $_ + '":9' }) -join ',') + '}'
$stamp = Get-Date -Format 'yyyy-MM-dd'
foreach ($f in @('state.template.json', 'state.z2.json', 'state.z8.json', 'state.json')) {
  $p = Join-Path 'server' $f
  $t = [IO.File]::ReadAllText($p)
  Copy-Item $p ("backup/{0}.before-kjl-{1}.bak" -f $f, $stamp) -Force
  # 1) all 7 copies of every kind
  foreach ($k in $kinds) {
    $t = [regex]::Replace($t, '"' + $k + '":\d+', '"' + $k + '":7', 1)
  }
  # 2) 9-tier level map
  if ($t -match '"kjl"\s*:') {
    $t = [regex]::Replace($t, '"kjl"\s*:\s*\{[^}]*\}', '"kjl":' + $map, 1)
  } else {
    $t = [regex]::Replace($t, '("koujue017":7\})', ('$1,"kjl":' + $map), 1)
  }
  [IO.File]::WriteAllText($p, $t)
  $j = [IO.File]::ReadAllText($p) | ConvertFrom-Json
  $cntOk = ($kinds | Where-Object { [int]$j.koujues.$_ -ne 7 }).Count -eq 0
  $lvOk = ($kinds | Where-Object { [int]$j.kjl.$_ -ne 9 }).Count -eq 0
  '{0}: copies7={1} level9={2} kindCount={3}' -f $f, $cntOk, $lvOk, ($j.koujues.PSObject.Properties | Measure-Object).Count
}
