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
$script:patched = 0

function RU8 { $v = $bytes[$script:pos]; $script:pos += 1; return $v }
function RI32 { $v = [BitConverter]::ToInt32($bytes, $script:pos); $script:pos += 4; return $v }
function RRAW([int]$n) { $script:pos += $n }
function RStr { $n = RI32; if ($n -le 0) { return }; $script:pos += $n }

# 文件 op -> 标准 op；不在表里的原样保留
$script:map = @{ 5=7; 6=8; 7=9; 8=5; 9=6 }

function Read-Proto {
  RStr
  [void](RI32); [void](RI32)
  [void](RU8); [void](RU8); [void](RU8); [void](RU8)
  $ncode = RI32
  $codeOff = $script:pos
  for ($i = 0; $i -lt $ncode; $i++) {
    $off = $codeOff + 4 * $i
    $ins = [BitConverter]::ToUInt32($bytes, $off)
    $op = $ins -band 0x3F
    if ($script:map.ContainsKey([int]$op)) {
      $new = [uint32]((($ins -band (-bnot 0x3F)) -bor [uint32]$script:map[[int]$op]))
      $nb = [BitConverter]::GetBytes([uint32]$new)
      [Array]::Copy($nb, 0, $bytes, $off, 4)
      $script:patched++
    }
  }
  $script:pos += 4 * $ncode
  $nk = RI32
  for ($i = 0; $i -lt $nk; $i++) {
    $t = RU8
    if ($t -eq 0) { }
    elseif ($t -eq 1) { [void](RU8) }
    elseif ($t -eq 2 -or $t -eq 3) { RRAW 8 }
    elseif ($t -eq 4) { RStr }
    else { throw "bad const tag $t at $script:pos" }
  }
  $np = RI32
  for ($i = 0; $i -lt $np; $i++) { Read-Proto }
  $nl = RI32; RRAW (4 * $nl)
  $nlv = RI32
  for ($i = 0; $i -lt $nlv; $i++) { RStr; [void](RI32); [void](RI32) }
  $nuv = RI32
  for ($i = 0; $i -lt $nuv; $i++) { RStr }
}

$script:pos = 12   # magic + version/format/endian/int/size_t/instr/num/integral
Read-Proto

Write-Output ("patched={0} parsed={1}/{2}" -f $script:patched, $script:pos, $bytes.Length)
if ($script:pos -ne $bytes.Length) { throw "parse ended at $script:pos but file is $($bytes.Length)" }
[System.IO.File]::WriteAllBytes($Dst, $bytes)
Write-Output "wrote $Dst"
