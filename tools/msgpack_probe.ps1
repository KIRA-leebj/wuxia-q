param(
  [Parameter(Mandatory=$true)][string]$Log,
  [int]$PacketIndex = 0,
  [int]$Offset = 8
)

$ErrorActionPreference = 'Stop'

$hexLine = (Select-String -Path $Log -Pattern 'hex:' | Select-Object -Skip $PacketIndex -First 1).Line
$hexLine = ($hexLine -replace '.*hex:\s*', '').Trim()
$buf = $hexLine.Split(' ') | ForEach-Object { [Convert]::ToByte($_, 16) }
$buf = $buf[$Offset..($buf.Length - 1)]

$script:p = 0
$script:ok = $true

function U8 { $v = $buf[$script:p]; $script:p++; return $v }

function Read-Value {
  param([int]$depth = 0)
  if ($script:p -ge $buf.Length) { throw "EOF at $($script:p)" }
  $t = U8
  if ($t -le 0x7f) { return [int]$t }
  if ($t -ge 0xe0) { return [int]($t - 256) }
  if ($t -ge 0x80 -and $t -le 0x8f) { return Read-Map ($t - 0x80) $depth }
  if ($t -ge 0x90 -and $t -le 0x9f) { return Read-Array ($t - 0x90) $depth }
  if ($t -ge 0xa0 -and $t -le 0xbf) { return Read-Str ($t - 0xa0) }
  switch ($t) {
    0xc0 { return $null }
    0xc2 { return $false }
    0xc3 { return $true }
    0xc4 { $n = U8; return Read-Bin $n }
    0xc5 { $n = (U8 -shl 8) -bor (U8); return Read-Bin $n }
    0xcc { return [int](U8) }
    0xcd { return ((U8 -shl 8) -bor (U8)) }
    0xd0 { $v = U8; if ($v -ge 128) { $v -= 256 }; return [int]$v }
    0xd1 { $a = U8; $b = U8; $v = ($a -shl 8) -bor $b; if ($v -ge 32768) { $v -= 65536 }; return [int]$v }
    0xd2 { $v = 0; for ($i=0;$i -lt 4;$i++) { $v = ($v -shl 8) -bor (U8) }; if ($v -ge 2147483648) { $v -= 4294967296 }; return $v }
    0xd9 { $n = U8; return Read-Str $n }
    0xda { $n = (U8 -shl 8) -bor (U8); return Read-Str $n }
    0xd4 { return Read-Ext 1 }
    0xd5 { return Read-Ext 2 }
    0xd6 { return Read-Ext 4 }
    0xd7 { return Read-Ext 8 }
    0xd8 { return Read-Ext 16 }
    0xc7 { $n = U8; return Read-Ext $n }
    0xc8 { $n = (U8 -shl 8) -bor (U8); return Read-Ext $n }
    0xc9 { $n = 0; for ($i=0;$i -lt 4;$i++) { $n = ($n -shl 8) -bor (U8) }; return Read-Ext $n }
    0xdc { $n = (U8 -shl 8) -bor (U8); return Read-Array $n $depth }
    0xde { $n = (U8 -shl 8) -bor (U8); return Read-Map $n $depth }
    default { throw ("unknown marker 0x{0:x2} at {1}" -f $t, ($script:p - 1)) }
  }
}

function Read-Str {
  param([int]$n)
  if ($script:p + $n -gt $buf.Length) { throw "str overruns: need $n at $($script:p)" }
  $b = $buf[$script:p..($script:p + $n - 1)]
  $script:p += $n
  $printable = ($b | Where-Object { $_ -ge 32 -and $_ -lt 127 }).Count
  if ($printable -eq $b.Length) { return ('"' + (-join ($b | ForEach-Object { [char]$_ })) + '"') }
  return ('<bin ' + $n + ': ' + (($b | ForEach-Object { $_.ToString('x2') }) -join ' ') + '>')
}

function Read-Bin {
  param([int]$n)
  if ($script:p + $n -gt $buf.Length) { throw "bin overruns: need $n at $($script:p)" }
  $b = $buf[$script:p..($script:p + $n - 1)]
  $script:p += $n
  return ('<bin ' + $n + ': ' + (($b | ForEach-Object { $_.ToString('x2') }) -join ' ') + '>')
}

function Read-Ext {
  param([int]$n)
  $ty = U8
  if ($script:p + $n -gt $buf.Length) { throw "ext overruns: need $n at $($script:p)" }
  $b = $buf[$script:p..($script:p + $n - 1)]
  $script:p += $n
  return ('<ext type=' + $ty + ' ' + (($b | ForEach-Object { $_.ToString('x2') }) -join ' ') + '>')
}

function Read-Array {
  param([int]$n, [int]$depth)
  if ($depth -gt 12) { throw "depth" }
  $a = @()
  for ($i = 0; $i -lt $n; $i++) { $a += ,(Read-Value ($depth + 1)) }
  return ,$a
}

function Read-Map {
  param([int]$n, [int]$depth)
  if ($depth -gt 12) { throw "depth" }
  $h = [ordered]@{}
  for ($i = 0; $i -lt $n; $i++) {
    $k = Read-Value ($depth + 1)
    $v = Read-Value ($depth + 1)
    $ks = if ($k -is [string]) { $k } else { [string]$k }
    $h[$ks] = $v
  }
  return $h
}

$values = @()
try {
  while ($script:p -lt $buf.Length) {
    $s0 = $script:p
    $v = Read-Value 0
    $s = if ($v -is [string]) { $v } elseif ($v -is [System.Collections.IDictionary]) { '<map ' + $v.Count + '>' } elseif ($v -is [array]) { '<array ' + $v.Count + '>' } elseif ($null -eq $v) { '<nil>' } else { [string]$v }
    if ($s.Length -gt 200) { $s = $s.Substring(0,200) + '...' }
    Write-Output ("  @{0,3} -> {1}" -f $s0, $s)
    $values += ,$v
  }
  Write-Output ("PARSE OK: consumed $($script:p)/$($buf.Length) bytes, $($values.Count) top-level values")
} catch {
  Write-Output ("PARSE FAILED at byte $($script:p) of $($buf.Length): " + $_.Exception.Message)
}
