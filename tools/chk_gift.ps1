$root = Split-Path -Parent $PSScriptRoot
$lines = [System.IO.File]::ReadAllLines((Join-Path $root 'decomp\cfg\heroinesGift.txt'))
foreach ($l in $lines) {
  $ti = $l.IndexOf([char]9); if ($ti -le 0) { continue }
  $k = $l.Substring(0, $ti); $v = $l.Substring($ti + 1)
  if ($k -eq 'ratios') { "ratios: " + $v.Substring(0, [Math]::Min(320, $v.Length)) }
  elseif ($k -eq 'heroines') { $o = $v | ConvertFrom-Json; $n = @($o.PSObject.Properties)[0]; "heroines first key " + $n.Name + " => " + ($n.Value | ConvertTo-Json -Compress -Depth 5) }
  else { "$k = " + $v.Substring(0, [Math]::Min(200, $v.Length)) }
}
