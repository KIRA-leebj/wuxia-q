param([Parameter(Mandatory=$true, Position=0)][string[]]$Names, [switch]$Body)
# Print, for each client RPC: where it is defined in decomp\cl_src.lua, the reply fields its
# callback reads (A0_4.xxx) and the model methods it calls. -Body dumps the whole function instead.
$root = Split-Path -Parent $PSScriptRoot
$lines = [IO.File]::ReadAllLines((Join-Path $root 'decomp\cl_src.lua'))
# index: every rpc definition boundary (both styles)
$defs = New-Object System.Collections.Generic.List[object]
for ($i = 0; $i -lt $lines.Length; $i++) {
  $l = $lines[$i]
  if ($l -match '^\s{2}L3_2\.(rpc\w+) = L4_2\s*$') { $defs.Add(@{ name = $matches[1]; line = $i; style = 1 }) }
  elseif ($l -match '^\s{2}L4_2 = "(rpc\w+)"\s*$') { $defs.Add(@{ name = $matches[1]; line = $i; style = 2 }) }
}
foreach ($n in $Names) {
  for ($d = 0; $d -lt $defs.Count; $d++) {
    if ($defs[$d].name -ne $n) { continue }
    if ($defs[$d].style -eq 1) { $a = $(if ($d -gt 0) { $defs[$d - 1].line + 1 } else { 0 }); $b = $defs[$d].line }
    else { $a = $defs[$d].line; $b = $(if ($d + 1 -lt $defs.Count) { $defs[$d + 1].line } else { $a + 300 }) }
    if ($b - $a -gt 600) { $a = $b - 600 }
    if ($Body) { "== $n lines $($a+1)..$($b+1)"; $lines[$a..$b]; continue }
    $resp = New-Object System.Collections.Generic.List[string]; $calls = New-Object System.Collections.Generic.List[string]
    for ($i = $a; $i -le $b; $i++) {
      foreach ($m in [regex]::Matches($lines[$i], 'A0_[45]\.(\w+(?:\.\w+)?)')) { $v = $m.Groups[1].Value; if (-not $resp.Contains($v)) { $resp.Add($v) } }
      if ($lines[$i] -match '= L\d+_\d+\.((?:update|handle|set|add|remove|refresh|reset|del)\w*)\s*$') { $v = $matches[1]; if (-not $calls.Contains($v)) { $calls.Add($v) } }
    }
    "{0} @{1}..{2}`n   reply: {3}`n   calls: {4}" -f $n, ($a + 1), ($b + 1), ($resp -join ', '), ($calls -join ', ')
  }
}
