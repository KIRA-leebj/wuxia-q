param(
  [Parameter(Mandatory=$true, Position=0)][string]$Field,
  [string]$Src = "C:\Users\leebj\Documents\Claude\wuxia-q\decomp\cl_src.lua"
)
# List sub-fields the client reads from <something>.<Field>.<sub> in the decompiled Lua
# (decompiler emits one index per line: "Lx = Lx.Field" then "Lx = Lx.sub").
$lines = [System.IO.File]::ReadAllLines($Src)
$set = @{}
for ($i = 0; $i -lt $lines.Length - 1; $i++) {
  if ($lines[$i] -match ('= L\d+_\d+\.' + [regex]::Escape($Field) + '\s*$')) {
    if ($lines[$i + 1] -match '= L\d+_\d+\.(\w+)\s*$') {
      $k = $matches[1]
      if (-not $set.ContainsKey($k)) { $set[$k] = @(0, ($i + 1)) }
      $set[$k][0]++
    }
  }
}
$set.GetEnumerator() | Sort-Object Name | ForEach-Object { "{0} x{1} (first at line {2})" -f $_.Name, $_.Value[0], $_.Value[1] }
