param(
  [Parameter(Mandatory=$true, Position=0)][string]$Src,
  [Parameter(Position=1)][int]$Sample = 40
)

$ErrorActionPreference = 'Stop'
$L1 = [System.Text.Encoding]::GetEncoding(28591)
$fs = [System.IO.File]::OpenRead($Src)
$br = New-Object System.IO.BinaryReader($fs)
$null = $br.ReadBytes(12)

$script:samples = New-Object System.Collections.Generic.List[string]
$script:minusSamples = New-Object System.Collections.Generic.List[string]
$script:neitherSamples = New-Object System.Collections.Generic.List[string]
$stat = @{ gg=0; sg=0; cLt256=0; cGE256=0; okPlain=0; okMinus=0; okBoth=0; okNeither=0; bOK=0; bBad=0; bSamples=0 }
$script:protos = 0

function Read-Str {
  $n = $br.ReadInt32()
  if ($n -le 0) { return '' }
  $b = $br.ReadBytes($n)
  return $L1.GetString($b, 0, $n - 1)
}

function Read-Proto {
  $script:protos++
  [void](Read-Str)
  [void]$br.ReadInt32(); [void]$br.ReadInt32()
  [void]$br.ReadByte(); [void]$br.ReadByte(); [void]$br.ReadByte(); [void]$br.ReadByte()
  $ncode = $br.ReadInt32()
  $codeOff = $br.BaseStream.Position
  $code = $br.ReadBytes(4 * $ncode)
  $nk = $br.ReadInt32()
  $ktag = New-Object int[] $nk
  $kstr = New-Object string[] $nk
  for ($i = 0; $i -lt $nk; $i++) {
    $t = $br.ReadByte(); $ktag[$i] = $t
    if ($t -eq 1) { [void]$br.ReadByte() }
    elseif ($t -eq 2 -or $t -eq 3) { [void]$br.ReadDouble() }
    elseif ($t -eq 4) { $kstr[$i] = Read-Str }
    elseif ($t -eq 0) { }
    else { throw "bad const tag $t in proto $script:protos" }
  }
  for ($i = 0; $i -lt $ncode; $i++) {
    $ins = [BitConverter]::ToUInt32($code, $i * 4)
    $op = $ins -band 0x3F
    if ($op -eq 5 -or $op -eq 7) {
      $a  = ($ins -shr 6) -band 0xFF
      $bb = ($ins -shr 23) -band 0x1FF
      $c  = ($ins -shr 14) -band 0x1FF
      if ($op -eq 5) { $stat.gg++ } else { $stat.sg++ }
      $plain = $null
      if ($c -lt $nk -and $ktag[$c] -eq 4) { $plain = $kstr[$c] }
      $minus = $null
      if ($c -ge 256) {
        $stat.cGE256++
        $k = $c - 256
        if ($k -lt $nk -and $ktag[$k] -eq 4) { $minus = $kstr[$k] }
      } else { $stat.cLt256++ }
      if ($plain -ne $null -and $minus -ne $null) { $stat.okBoth++ }
      elseif ($plain -ne $null) { $stat.okPlain++ }
      elseif ($minus -ne $null) { $stat.okMinus++ }
      else { $stat.okNeither++ }
      $kb = if ($bb -ge 256) { $bb - 256 } else { $bb }
      if ($kb -lt $nk -and $ktag[$kb] -eq 4) { $stat.bOK++ } else {
        $stat.bBad++
        if ($script:badSamples -eq $null) { $script:badSamples = New-Object System.Collections.Generic.List[string] }
        if ($script:badSamples.Count -lt 40) {
          $script:badSamples.Add(("proto#{0} i={1} op={2} A={3} B={4} C={5} nk={6} kb={7} ktag={8} kval='{9}'" -f $script:protos,$i,$op,$a,$bb,$c,$nk,$kb,$(if ($kb -lt $nk) { $ktag[$kb] } else { 'oob' }),$(if ($kb -lt $nk) { $kstr[$kb] } else { '' })))
        }
      }
      if ($minus -ne $null -and $script:minusSamples.Count -lt 15) {
        $script:minusSamples.Add(("proto#{0} i={1} op={2} A={3} B={4} C={5} minus='{6}'" -f $script:protos,$i,$op,$a,$bb,$c,$minus))
      }
      if ($plain -eq $null -and $minus -eq $null -and $script:neitherSamples.Count -lt 15) {
        $script:neitherSamples.Add(("proto#{0} i={1} op={2} A={3} B={4} C={5} nk={6} ktag={7}" -f $script:protos,$i,$op,$a,$bb,$c,$nk,$(if ($c -lt $nk) { $ktag[$c] } else { 'oob' })))
      }
      if ($script:samples.Count -lt $Sample) {
        $script:samples.Add(("proto#{0} i={1} op={2} A={3} B={4} C={5} plain='{6}' minus='{7}'" -f $script:protos,$i,$op,$a,$bb,$c,$plain,$minus))
      }
    }
  }
  $np = $br.ReadInt32()
  for ($i = 0; $i -lt $np; $i++) { Read-Proto }
  $nl = $br.ReadInt32(); [void]$br.ReadBytes(4 * $nl)
  $nlv = $br.ReadInt32()
  for ($i = 0; $i -lt $nlv; $i++) { [void](Read-Str); [void]$br.ReadInt32(); [void]$br.ReadInt32() }
  $nuv = $br.ReadInt32()
  for ($i = 0; $i -lt $nuv; $i++) { [void](Read-Str) }
}

Read-Proto
$pos = $fs.Position; $len = $fs.Length
$br.Dispose(); $fs.Dispose()

Write-Output ("protos={0} parsed={1}/{2}" -f $script:protos, $pos, $len)
$stat.GetEnumerator() | Sort-Object Name | ForEach-Object { Write-Output ("{0}={1}" -f $_.Key, $_.Value) }
$script:samples | ForEach-Object { Write-Output $_ }
Write-Output '--- minus samples ---'
$script:minusSamples | ForEach-Object { Write-Output $_ }
Write-Output '--- neither samples ---'
$script:neitherSamples | ForEach-Object { Write-Output $_ }
Write-Output '--- bBad samples ---'
if ($script:badSamples) { $script:badSamples | ForEach-Object { Write-Output $_ } }
