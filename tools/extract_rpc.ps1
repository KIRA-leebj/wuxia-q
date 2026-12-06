param(
  [Parameter(Mandatory=$true, Position=0)][string]$Src
)

$ErrorActionPreference = 'Stop'
$lines = [System.IO.File]::ReadAllLines($Src)
$out = New-Object System.Collections.Generic.List[string]

for ($i = 0; $i -lt $lines.Length; $i++) {
  $m = [regex]::Match($lines[$i], '^\s*(L\d+_\d+)\.(rpc\w+) = (L\d+_\d+)\s*$')
  if (-not $m.Success) { continue }
  $rpc = $m.Groups[2].Value
  $fnVar = $m.Groups[3].Value

  # 往回找 function <fnVar>(
  $j = $i - 1
  $start = -1
  while ($j -ge 0 -and $j -gt $i - 200) {
    if ($lines[$j] -match ('^\s*function ' + [regex]::Escape($fnVar) + '\(')) { $start = $j; break }
    if ($lines[$j] -match '^\s*L\d+_\d+\.rpc\w+ = ') { break }
    $j--
  }
  if ($start -lt 0) { continue }

  # 在函数体内找 sendMsg 与其后的数字
  $msgNum = ''
  $fields = New-Object System.Collections.Generic.List[string]
  $sawSend = $false
  $sawTable = $false
  for ($k = $start; $k -lt $i; $k++) {
    $l = $lines[$k]
    if ($l -match '\.sendMsg\s*$') { $sawSend = $true; continue }
    if ($sawSend -and -not $sawTable) {
      if ($l -match '^\s*L\d+_\d+ = (\d+)\s*$') { $msgNum = $matches[1]; continue }
      if ($l -match '^\s*L\d+_\d+ = \{\}\s*$') { $sawTable = $true; continue }
      if ($l -match '^\s*function ') { $sawTable = $true }
    }
    if ($sawTable) {
      $fm = [regex]::Match($l, '^\s{4}L\d+_\d+\.(\w+) = (.+)$')
      if ($fm.Success -and $l -notmatch 'function') {
        $fields.Add($fm.Groups[1].Value)
      }
      if ($l -match '^\s*function ') { break }
    }
  }
  if ($msgNum -ne '') {
    $uniq = ($fields | Select-Object -Unique) -join ','
    $out.Add(("{0}`t{1}`t{2}" -f $msgNum, $rpc, $uniq))
  }
}

$out | Sort-Object { [int]($_ -split "`t")[0] } | ForEach-Object { $_ }
