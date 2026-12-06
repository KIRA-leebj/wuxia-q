param(
  [string]$Log = "C:\Users\leebj\Documents\Claude\wuxia-q\notes\tcp8081.log",
  [int]$PacketIndex = 0
)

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
  return $out
}

function MD5Hex([string]$s) {
  $md5 = [System.Security.Cryptography.MD5]::Create()
  $b = [System.Text.Encoding]::UTF8.GetBytes($s)
  $h = $md5.ComputeHash($b)
  return (($h | ForEach-Object { $_.ToString('x2') }) -join '')
}

$hexLine = (Select-String -Path $Log -Pattern 'hex:' | Select-Object -Skip $PacketIndex -First 1).Line
$hexLine = ($hexLine -replace '.*hex:\s*', '').Trim()
$buf = $hexLine.Split(' ') | ForEach-Object { [Convert]::ToByte($_, 16) }
$body = $buf[8..($buf.Length - 1)]
"body len=$($body.Length)"

foreach ($seed in @('M100F')) {
  foreach ($upper in @($false, $true)) {
    $h = MD5Hex $seed
    if ($upper) { $h = $h.ToUpper() }
    "md5($seed) = $h"
    # Lua string.sub(h, 6, 21) -> 1-based inclusive
    $k = $h.Substring(5, 16)
    "  key=$k"
    $keyBytes = [System.Text.Encoding]::ASCII.GetBytes($k)
    $pt = RC4 $keyBytes $body
    $asc = -join ($pt | ForEach-Object { if ($_ -ge 32 -and $_ -lt 127) { [char]$_ } else { '.' } })
    $printable = ($pt | Where-Object { $_ -ge 32 -and $_ -lt 127 }).Count
    "  first16hex=" + (($pt[0..15] | ForEach-Object { $_.ToString('x2') }) -join ' ')
    "  printable=$printable/$($pt.Length)"
    "  asc=" + $asc
    ""
  }
}

# also try other sub ranges and seeds
"=== brute over sub offsets (lower md5)"
$h = MD5Hex 'M100F'
for ($start = 0; $start + 16 -le 32; $start++) {
  $k = $h.Substring($start, 16)
  $pt = RC4 ([System.Text.Encoding]::ASCII.GetBytes($k)) $body
  $printable = ($pt | Where-Object { $_ -ge 32 -and $_ -lt 127 }).Count
  $zlib = ($pt[0] -eq 0x78 -and ($pt[1] -eq 0x9c -or $pt[1] -eq 0x01 -or $pt[1] -eq 0xda))
  "  start=$start key=$k printable=$printable zlibhdr=$zlib first=" + (($pt[0..7] | ForEach-Object { $_.ToString('x2') }) -join ' ')
}
