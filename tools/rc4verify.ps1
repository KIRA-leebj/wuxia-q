param(
  [string]$Log = "C:\Users\leebj\Documents\Claude\wuxia-q\notes\tcp8081.log",
  [int]$PacketIndex = 0,
  [string[]]$Keys = @()
)

$L1 = [System.Text.Encoding]::GetEncoding(28591)
function RC4([byte[]]$key, [byte[]]$data) {
  $S = 0..255
  $j = 0
  for ($i = 0; $i -lt 256; $i++) {
    $j = ($j + $S[$i] + $key[$i % $key.Length]) -band 0xFF
    $t = $S[$i]; $S[$i] = $S[$j]; $S[$j] = $t
  }
  $out = New-Object byte[] $data.Length
  $i = 0; $j = 0
  for ($n = 0; $n -lt $data.Length; $n++) {
    $i = ($i + 1) -band 0xFF
    $j = ($j + $S[$i]) -band 0xFF
    $t = $S[$i]; $S[$i] = $S[$j]; $S[$j] = $t
    $out[$n] = $data[$n] -bxor $S[($S[$i] + $S[$j]) -band 0xFF]
  }
  return ,$out
}

function MD5Hex([string]$s) {
  $md5 = [System.Security.Cryptography.MD5]::Create()
  $h = $md5.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($s))
  $sb = New-Object System.Text.StringBuilder
  foreach ($b in $h) { [void]$sb.Append($b.ToString('x2')) }
  return $sb.ToString()
}

# --- msgpack full parser: returns $null on failure or the consumed-byte count
function ParseMsgpack([byte[]]$d) {
  $L1 = [System.Text.Encoding]::GetEncoding(28591)
  $script:mp = 0
  try {
    $script:mpCount = 0
    while ($script:mp -lt $d.Length) { Read-MpValue $d 0 1 | Out-Null }
    return $script:mp
  } catch { return -1 }
}

function Read-MpValue($d, $depth, $unused) {
  if ($depth -gt 16) { throw 'depth' }
  $t = $d[$script:mp]; $script:mp++
  if ($t -le 0x7f) { return $t }
  if ($t -ge 0xe0) { return ($t - 256) }
  if ($t -ge 0x80 -and $t -le 0x8f) { $n = $t - 0x80; for ($i = 0; $i -lt $n * 2; $i++) { Read-MpValue $d ($depth + 1) 0 | Out-Null }; return $null }
  if ($t -ge 0x90 -and $t -le 0x9f) { $n = $t - 0x90; for ($i = 0; $i -lt $n; $i++) { Read-MpValue $d ($depth + 1) 0 | Out-Null }; return $null }
  if ($t -ge 0xa0 -and $t -le 0xbf) { $n = $t - 0xa0; if ($script:mp + $n -gt $d.Length) { throw 'str overrun' }; $script:mp += $n; return $null }
  switch ($t) {
    0xc0 { return $null }
    0xc2 { return $false }
    0xc3 { return $true }
    0xc4 { $n = $d[$script:mp]; $script:mp++; if ($script:mp + $n -gt $d.Length) { throw 'o' }; $script:mp += $n; return $null }
    0xc5 { $n = ($d[$script:mp] -shl 8) -bor $d[$script:mp+1]; $script:mp += 2; if ($script:mp + $n -gt $d.Length) { throw 'o' }; $script:mp += $n; return $null }
    0xcc { $script:mp++; return 0 }
    0xcd { $script:mp += 2; return 0 }
    0xce { $script:mp += 4; return 0 }
    0xcf { $script:mp += 8; return 0 }
    0xd0 { $script:mp += 1; return 0 }
    0xd1 { $script:mp += 2; return 0 }
    0xd2 { $script:mp += 4; return 0 }
    0xd3 { $script:mp += 8; return 0 }
    0xd9 { $n = $d[$script:mp]; $script:mp++; if ($script:mp + $n -gt $d.Length) { throw 'o' }; $script:mp += $n; return $null }
    0xda { $n = ($d[$script:mp] -shl 8) -bor $d[$script:mp+1]; $script:mp += 2; if ($script:mp + $n -gt $d.Length) { throw 'o' }; $script:mp += $n; return $null }
    0xdc { $n = ($d[$script:mp] -shl 8) -bor $d[$script:mp+1]; $script:mp += 2; for ($i = 0; $i -lt $n; $i++) { Read-MpValue $d ($depth + 1) 0 | Out-Null }; return $null }
    0xdd { $n = ($d[$script:mp] -shl 24) -bor ($d[$script:mp+1] -shl 16) -bor ($d[$script:mp+2] -shl 8) -bor $d[$script:mp+3]; $script:mp += 4; for ($i = 0; $i -lt $n; $i++) { Read-MpValue $d ($depth + 1) 0 | Out-Null }; return $null }
    0xde { $n = ($d[$script:mp] -shl 8) -bor $d[$script:mp+1]; $script:mp += 2; for ($i = 0; $i -lt $n * 2; $i++) { Read-MpValue $d ($depth + 1) 0 | Out-Null }; return $null }
    0xdf { $n = ($d[$script:mp] -shl 24) -bor ($d[$script:mp+1] -shl 16) -bor ($d[$script:mp+2] -shl 8) -bor $d[$script:mp+3]; $script:mp += 4; for ($i = 0; $i -lt $n * 2; $i++) { Read-MpValue $d ($depth + 1) 0 | Out-Null }; return $null }
    default { throw ("bad marker 0x{0:x2}" -f $t) }
  }
}

$hexLine = (Select-String -Path $Log -Pattern 'hex:' | Select-Object -Skip $PacketIndex -First 1).Line
$hexLine = ($hexLine -replace '.*hex:\s*', '').Trim()
$b = $hexLine.Split(' ') | ForEach-Object { [Convert]::ToByte($_, 16) }

$len = ($b[0] -shl 24) -bor ($b[1] -shl 16) -bor ($b[2] -shl 8) -bor $b[3]
$k   = ($b[4] -shl 24) -bor ($b[5] -shl 16) -bor ($b[6] -shl 8) -bor $b[7]
$t   = ($b[8] -shl 8) -bor $b[9]
$e   = $b[10]
"len=$len msgId=$k t=$t e=$e"

$payload = $b[11..($b.Length - 1)]

$md5hex = MD5Hex 'M100F'
$cand = @()
if ($Keys.Count -gt 0) { $cand = $Keys } else {
  $cand += ($md5hex.Substring(5, 16))                      # sub(hex,6,21)
  $cand += $md5hex
  $cand += 'M100F'
  $md5 = [System.Security.Cryptography.MD5]::Create()
  $raw = $md5.ComputeHash([System.Text.Encoding]::UTF8.GetBytes('M100F'))
  $cand += ($L1.GetString($raw))  # binary key as latin1
}

foreach ($ks in $cand) {
  $kb = $L1.GetBytes($ks)
  $pt = RC4 $kb $payload
  $n = ParseMsgpack $pt
  $asc = -join ($pt[0..([Math]::Min(80, $pt.Length - 1))] | ForEach-Object { if ($_ -ge 32 -and $_ -lt 127) { [char]$_ } else { '.' } })
  if ($n -eq $pt.Length) {
    "MATCH key='$ks' full msgpack parse, $n bytes"
    "  $asc"
  } else {
    "key='$ks' parse=$n/$($pt.Length) first=$($pt[0].ToString('x2')) $asc"
  }
}


