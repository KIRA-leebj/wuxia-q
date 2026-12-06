param(
  [string]$Log = "C:\Users\leebj\Documents\Claude\wuxia-q\notes\tcp8081.log",
  [int]$PacketIndex = 0
)

$hexLine = (Select-String -Path $Log -Pattern 'hex:' | Select-Object -Skip $PacketIndex -First 1).Line
$hexLine = ($hexLine -replace '.*hex:\s*', '').Trim()
$b = $hexLine.Split(' ') | ForEach-Object { [Convert]::ToByte($_, 16) }

$total = ($b[0] -shl 24) -bor ($b[1] -shl 16) -bor ($b[2] -shl 8) -bor $b[3]
$k     = ($b[4] -shl 24) -bor ($b[5] -shl 16) -bor ($b[6] -shl 8) -bor $b[7]
$e     = ($b[8] -shl 8) -bor $b[9]
$flag  = $b[10]
"total=$total msgId=$k encId=$e flag=$flag  payloadLen=$($b.Length-11)"

$payload = $b[11..($b.Length - 1)]

function Inflate([byte[]]$data, [int]$skip) {
  $sub = $data[$skip..($data.Length - 1)]
  $ms = New-Object System.IO.MemoryStream
  $ms.Write($sub, 0, $sub.Length)
  $ms.Position = 0
  $ds = New-Object System.IO.Compression.DeflateStream($ms, [System.IO.Compression.CompressionMode]::Decompress)
  $o = New-Object System.IO.MemoryStream
  $buf = New-Object byte[] 4096
  while ($true) {
    $n = $ds.Read($buf, 0, $buf.Length)
    if ($n -le 0) { break }
    $o.Write($buf, 0, $n)
  }
  $ds.Dispose(); $ms.Dispose()
  return ,$o.ToArray()
}

foreach ($skip in 0, 2) {
  try {
    $r = Inflate $payload $skip
    "skip=$skip -> $($r.Length) bytes"
    if ($r.Length -gt 0) {
      $h = ($r[0..([Math]::Min(63, $r.Length - 1))] | ForEach-Object { $_.ToString('x2') }) -join ' '
      "  head: $h"
      $asc = -join ($r[0..([Math]::Min(200, $r.Length - 1))] | ForEach-Object { if ($_ -ge 32 -and $_ -lt 127) { [char]$_ } else { '.' } })
      "  asc: $asc"
    }
  } catch {
    "skip=$skip FAILED: $($_.Exception.Message)"
  }
}
