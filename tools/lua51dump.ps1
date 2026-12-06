param(
  [Parameter(Mandatory=$true)][string]$Path,
  [string]$Filter = '',
  [int]$From = 0,
  [int]$To = [int]::MaxValue,
  [switch]$Code,
  [switch]$ListSources
)

$ErrorActionPreference = 'Stop'
$L1 = [System.Text.Encoding]::GetEncoding(28591)

$OPS = @('MOVE','LOADK','LOADBOOL','LOADNIL','GETUPVAL','GETGLOBAL','GETTABLE','SETGLOBAL',
'SETUPVAL','SETTABLE','NEWTABLE','SELF','ADD','SUB','MUL','DIV','MOD','POW','UNM','NOT',
'LEN','CONCAT','JMP','EQ','LT','LE','TEST','TESTSET','CALL','TAILCALL','RETURN','FORLOOP',
'FORPREP','TFORLOOP','SETLIST','CLOSE','CLOSURE','VARARG')

$fs = [System.IO.File]::OpenRead($Path)
$br = New-Object System.IO.BinaryReader($fs)
$null = $br.ReadBytes(4)
$ver = $br.ReadByte(); $fmt = $br.ReadByte(); $end = $br.ReadByte()
$isz = $br.ReadByte(); $ssz = $br.ReadByte(); $insz = $br.ReadByte(); $nsz = $br.ReadByte(); $integ = $br.ReadByte()

Write-Output ("header ver=0x{0:x2} endian={1} int={2} size_t={3} instr={4} num={5} integ={6}" -f $ver,$end,$isz,$ssz,$insz,$nsz,$integ)

$script:protos = 0
$script:out = New-Object System.Text.StringBuilder

function RS {
  $n = $br.ReadInt32()
  if ($n -le 0) { return $null }
  $bytes = $br.ReadBytes($n)
  if ($n -eq 1) { return '' }
  return $L1.GetString($bytes, 0, $n - 1)
}

function RF {
  param([int]$depth)
  $script:protos++
  $idx = $script:protos
  $src  = RS
  $ld   = $br.ReadInt32()
  $lld  = $br.ReadInt32()
  $nups = $br.ReadByte()
  $np   = $br.ReadByte()
  $va   = $br.ReadByte()
  $ms   = $br.ReadByte()

  $ncode = $br.ReadInt32()
  $code  = $br.ReadBytes(4 * $ncode)

  $nkel = $br.ReadInt32()
  $kstr = New-Object System.Collections.Generic.List[string]
  $kval = New-Object System.Collections.Generic.List[string]
  for ($i = 0; $i -lt $nkel; $i++) {
    $t = $br.ReadByte()
    switch ($t) {
      0 { $kval.Add('<nil>'); }
      1 { $v = $br.ReadByte(); $kval.Add('bool:' + $v) }
      2 { $v = $br.ReadDouble(); $kval.Add('num:' + $v) }
      3 { $v = $br.ReadDouble(); $kval.Add('num:' + $v) }
      4 { $s = RS; $kval.Add('str:' + $s); if ($s -ne $null) { $kstr.Add($s) } }
      default { throw "bad constant tag $t at proto $script:protos" }
    }
  }

  $nproto = $br.ReadInt32()
  for ($i = 0; $i -lt $nproto; $i++) { RF ($depth + 1) }

  # debug info
  $nl = $br.ReadInt32(); $null = $br.ReadBytes(4 * $nl)
  $nlv = $br.ReadInt32()
  for ($i = 0; $i -lt $nlv; $i++) { $null = RS; $null = $br.ReadInt32(); $null = $br.ReadInt32() }
  $nuv = $br.ReadInt32()
  for ($i = 0; $i -lt $nuv; $i++) { $null = RS }

  if ($ListSources -and $src -ne $null) {
    [void]$script:out.AppendLine("proto#$idx line=$ld src=$src code=$ncode")
  }

  $matched = $true
  if ($Filter -ne '') { $matched = (($kstr -join "`n") -match $Filter) }
  $inRange = ($idx -ge $From) -and ($idx -le $To)
  if ($matched -and $inRange) {
      [void]$script:out.AppendLine("")
      [void]$script:out.AppendLine("===== proto#$idx line=$ld..$lld params=$np vararg=$va stack=$ms code=$ncode")
      [void]$script:out.AppendLine("  K: " + (($kval | ForEach-Object { if ($_.Length -gt 120) { $_.Substring(0,120)+'...' } else { $_ } }) -join ' | '))
      if ($Code) {
        for ($i = 0; $i -lt $ncode; $i++) {
          $ins = [BitConverter]::ToUInt32($code, $i * 4)
          $op  = $ins -band 0x3F
          $a   = ($ins -shr 6) -band 0xFF
          $c   = ($ins -shr 14) -band 0x1FF
          $bb  = ($ins -shr 23) -band 0x1FF
          $bx  = ($ins -shr 14) -band 0x3FFFF
          $sbx = $bx - 131071
          $nm  = if ($op -lt $OPS.Count) { $OPS[$op] } else { "OP$op" }
          $bs = if ($bb -ge 256) { $ki = $bb - 256; $kv = if ($ki -lt $kval.Count) { $kval[$ki] } else { '?' }; "K$ki=$kv" } else { "R$bb" }
          $cs = if ($c -ge 256) { $ki = $c - 256; $kv = if ($ki -lt $kval.Count) { $kval[$ki] } else { '?' }; "K$ki=$kv" } else { "R$c" }
          $det = ''
          switch ($nm) {
            'LOADK'   { $det = "K$bx=$($kval[$bx])" }
            'GETGLOBAL' { $det = "K$bx=$($kval[$bx])" }
            'SETGLOBAL' { $det = "K$bx=$($kval[$bx])" }
            'GETTABLE' { $det = "table=R$bb key=$cs" }
            'SETTABLE' { $det = "table=R$($a) key=$bs val=$cs" }
            'SELF'     { $det = "obj=R$bb method=$cs" }
            'CALL'    { $det = "fn=R$a argc=$($bb-1) ret=$($c-1)" }
            'JMP'     { $det = "to $($i + 1 + $sbx)" }
            'CLOSURE' { $det = "P$bx" }
            'EQ'      { $det = "cmp $bs $cs" }
            'LT'      { $det = "cmp $bs $cs" }
            'LE'      { $det = "cmp $bs $cs" }
            'MOVE'    { $det = "R$($a) = R$($bb)" }
            'GETUPVAL' { $det = "R$($a) = U$($bb)" }
            'SETUPVAL' { $det = "U$($bb) = R$($a)" }
          }
          [void]$script:out.AppendLine(("  {0,5} {1,-10} A={2,-4} B={3,4} C={4,-4} {5}" -f $i,$nm,$a,$bb,$c,$det))
        }
      }
    }
}

RF 0

$pos = $fs.Position
$len = $fs.Length
Write-Output ("protos=$($script:protos)  parsed=$pos  filelen=$len  " + $(if ($pos -eq $len) { 'FULLY CONSUMED' } else { "TRAILING " + ($len - $pos) + " bytes" }))
$br.Dispose(); $fs.Dispose()

if ($script:out.Length -gt 0) { $script:out.ToString() }
