param(
  [Parameter(Mandatory=$true, Position=0)][string]$Src,
  [Parameter(Mandatory=$true, Position=1)][string]$Dst
)

trap {
  Write-Output ("TRAP: " + $_.Exception.Message)
  Write-Output ($_.InvocationInfo.PositionMessage)
  exit 1
}
$ErrorActionPreference = 'Stop'
$bytes = [System.IO.File]::ReadAllBytes($Src)
$script:pos = 0
$script:patches = New-Object System.Collections.Generic.List[object]

function RU8 { $v = $bytes[$script:pos]; $script:pos += 1; return $v }
function RI32 {
  $v = [BitConverter]::ToInt32($bytes, $script:pos)
  $script:pos += 4
  return $v
}
function RRAW([int]$n) {
  $script:pos += $n
}
function RS {
  $n = RI32
  if ($n -le 0) { return }
  $script:pos += $n
}

function RP {
  RS
  [void](RI32); [void](RI32)
  [void](RU8); [void](RU8); [void](RU8); [void](RU8)
  $ncode = RI32
  $codeOff = $script:pos
  $script:pos += 4 * $ncode
  for ($i = 0; $i -lt $ncode; $i++) {
    $ins = [BitConverter]::ToUInt32($bytes, $codeOff + 4 * $i)
    $op = $ins -band 0x3F
    if ($op -eq 5 -or $op -eq 7) {
      $a = ($ins -shr 6) -band 0xFF
      $c = ($ins -shr 14) -band 0x1FF
      $new = [uint32]([int]$op -bor ($a -shl 6) -bor ($c -shl 14))
      $script:patches.Add(@($codeOff + 4 * $i, $new))
    }
  }
  $nk = RI32
  for ($i = 0; $i -lt $nk; $i++) {
    $t = RU8
    if ($t -eq 1) { [void](RU8) }
    elseif ($t -eq 2 -or $t -eq 3) { RRAW 8 }
    elseif ($t -eq 4) { RS }
    else { throw "bad const tag $t at $script:pos" }
  }
  $np = RI32
  for ($i = 0; $i -lt $np; $i++) { RP }
  $nl = RI32; RRAW (4 * $nl)
  $nlv = RI32
  for ($i = 0; $i -lt $nlv; $i++) { RS; [void](RI32); [void](RI32) }
  $nuv = RI32
  for ($i = 0; $i -lt $nuv; $i++) { RS }
}

# header
$script:pos = 4 + 5   # skip \x1bLua + version/format/endian/int/size_t/instr/num/integral
RP

Write-Output ("patches=" + $script:patches.Count + " parsed=" + $script:pos + "/" + $bytes.Length)
foreach ($p in $script:patches) {
  $off = $p[0]; $ins = $p[1]
  $b = [BitConverter]::GetBytes([uint32]$ins)
  [Array]::Copy($b, 0, $bytes, $off, 4)
}
[System.IO.File]::WriteAllBytes($Out, $bytes)
Write-Output "wrote $Out"
