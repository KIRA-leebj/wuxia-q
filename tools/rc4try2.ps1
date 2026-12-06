param(
  [string]$Log = "C:\Users\leebj\Documents\Claude\wuxia-q\notes\tcp8081.log",
  [int]$PacketIndex = 0,
  [switch]$Dump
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
  return ,$out
}

function MD5Hex([string]$s) {
  $md5 = [System.Security.Cryptography.MD5]::Create()
  $h = $md5.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($s))
  $sb = New-Object System.Text.StringBuilder
  foreach ($b in $h) { [void]$sb.Append($b.ToString('x2')) }
  return $sb.ToString()
}

function MD5Bin([string]$s) {
  $md5 = [System.Security.Cryptography.MD5]::Create()
  return ,$md5.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($s))
}

function TryInflate([byte[]]$data) {
  foreach ($skip in @(0, 2)) {
    if ($data.Length -le $skip + 4) { continue }
    try {
      $sub = $data[$skip..($data.Length - 1)]
      $ms = New-Object System.IO.MemoryStream
      $ms.Write($sub, 0, $sub.Length)
      $ms.Position = 0
      $ds = New-Object System.IO.Compression.DeflateStream($ms, [System.IO.Compression.CompressionMode]::Decompress)
      $o = New-Object System.IO.MemoryStream
      $ds.CopyTo($o)
      $ds.Dispose(); $ms.Dispose()
      $r = $o.ToArray()
      if ($r.Length -gt 4) { return ,$r }
    } catch { }
  }
  return $null
}

function LooksLikeMsgpack([byte[]]$d) {
  if ($null -eq $d -or $d.Length -lt 2) { return $false }
  $t = $d[0]
  return (($t -ge 0x80 -and $t -le 0xbf) -or $t -eq 0xde -or $t -eq 0xdc -or $t -eq 0x81)
}

$hexLine = (Select-String -Path $Log -Pattern 'hex:' | Select-Object -Skip $PacketIndex -First 1).Line
$hexLine = ($hexLine -replace '.*hex:\s*', '').Trim()
$buf = $hexLine.Split(' ') | ForEach-Object { [Convert]::ToByte($_, 16) }
$body = $buf[8..($buf.Length - 1)]
"body len=$($body.Length)"

if ($Dump) {
  for ($i = 0; $i -lt $body.Length; $i += 16) {
    $end = [Math]::Min($i + 15, $body.Length - 1)
    $hexs = ($body[$i..$end] | ForEach-Object { $_.ToString('x2') }) -join ' '
    $asc = -join ($body[$i..$end] | ForEach-Object { if ($_ -ge 32 -and $_ -lt 127) { [char]$_ } else { '.' } })
    "{0,4}  {1,-48} {2}" -f $i, $hexs, $asc
  }
  return
}

$md5hex = MD5Hex 'M100F'
"md5(M100F) = $md5hex"

$cands = @()
$cands += @{ n = 'ascii:M100F'; k = [System.Text.Encoding]::ASCII.GetBytes('M100F') }
$cands += @{ n = 'md5bin'; k = (MD5Bin 'M100F') }
$cands += @{ n = 'md5hex-lower'; k = [System.Text.Encoding]::ASCII.GetBytes($md5hex) }
$cands += @{ n = 'md5hex-upper'; k = [System.Text.Encoding]::ASCII.GetBytes($md5hex.ToUpper()) }
for ($s = 0; $s -le 16; $s++) {
  $cands += @{ n = "md5hex[$s,+16]"; k = [System.Text.Encoding]::ASCII.GetBytes($md5hex.Substring($s, 16)) }
}
for ($s = 0; $s -le 24; $s++) {
  $cands += @{ n = "md5hex[$s,+8]"; k = [System.Text.Encoding]::ASCII.GetBytes($md5hex.Substring($s, 8)) }
}

$hits = 0
foreach ($c in $cands) {
  $pt = RC4 $c.k $body
  $tag = ''
  if (LooksLikeMsgpack $pt) { $tag += ' MSGPACK' }
  $inf = TryInflate $pt
  if ($null -ne $inf) {
    $tag += " INFLATE->$($inf.Length)b"
    if (LooksLikeMsgpack $inf) { $tag += ' MSGPACK' }
  }
  if ($tag -ne '') {
    $hits++
    "HIT  $($c.n): $tag  first=" + (($pt[0..7] | ForEach-Object { $_.ToString('x2') }) -join ' ')
  }
}
"done, hits=$hits"
