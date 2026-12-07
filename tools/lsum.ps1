param([Parameter(Mandatory=$true, Position=0)][int]$From, [Parameter(Mandatory=$true, Position=1)][int]$To, [switch]$All)
# Condensed view of a line range of decomp\cl_src.lua: keeps only the lines that carry meaning
# (string constants, field reads, comparisons, loops, numbers), joined compactly.
$root = Split-Path -Parent $PSScriptRoot
$lines = [IO.File]::ReadAllLines((Join-Path $root 'decomp\cl_src.lua'))
$out = New-Object System.Collections.Generic.List[string]
for ($i = $From - 1; $i -lt $To -and $i -lt $lines.Length; $i++) {
  $l = $lines[$i].Trim()
  if (-not $l) { continue }
  if ($All) { $out.Add($l); continue }
  if ($l -match '^local |^end$|^else$|^return$|^::|^goto ') { continue }
  if ($l -match '^L\d+_\d+ = L\d+_\d+$') { continue }
  if ($l -match '^L\d+_\d+(, L\d+_\d+)* = L\d+_\d+\((L\d+_\d+(, )?)*\)$') { continue }
  if ($l -match '^L\d+_\d+\((L\d+_\d+(, )?)*\)$') { continue }
  $l = $l -replace '^L\d+_\d+ = (L|A)\d+_\d+\.', '.' -replace '^L\d+_\d+ = ', '= '
  if ($l -match '^function ') { $l = "`n#$($i+1) $l" }
  $out.Add($l)
}
($out -join ' ; ') -replace ' ; \n', "`n"
