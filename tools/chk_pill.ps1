param([int]$Zone = 20, [string]$Item = 'ID1315')
$key = [Text.Encoding]::ASCII.GetBytes('d30c2c41b808ab97')
function RC4([byte[]]$data) {
  $S = New-Object int[] 256
  for ($i = 0; $i -lt 256; $i++) { $S[$i] = $i }
  $j = 0
  for ($i = 0; $i -lt 256; $i++) { $j = ($j + $S[$i] + $key[$i % $key.Length]) -band 0xFF; $t = $S[$i]; $S[$i] = $S[$j]; $S[$j] = $t }
  $out = New-Object byte[] $data.Length
  $i = 0; $j = 0
  for ($n = 0; $n -lt $data.Length; $n++) {
    $i = ($i + 1) -band 0xFF; $j = ($j + $S[$i]) -band 0xFF
    $t = $S[$i]; $S[$i] = $S[$j]; $S[$j] = $t
    $out[$n] = $data[$n] -bxor $S[($S[$i] + $S[$j]) -band 0xFF]
  }
  return , $out
}
function ReadN($st, [int]$n) { $buf = New-Object byte[] $n; $got = 0; while ($got -lt $n) { $r = $st.Read($buf, $got, $n - $got); if ($r -le 0) { throw "closed" }; $got += $r }; return , $buf }
$c = New-Object System.Net.Sockets.TcpClient
$c.Connect('127.0.0.1', 8081)
$st = $c.GetStream()
$number = 0
function Send($type, $obj) {
  $script:number++
  $json = $obj | ConvertTo-Json -Compress
  $payload = RC4 ([Text.Encoding]::UTF8.GetBytes($json))
  $len = 11 + $payload.Length
  $hdr = New-Object byte[] 11
  $hdr[0] = ($len -shr 24) -band 0xFF; $hdr[1] = ($len -shr 16) -band 0xFF; $hdr[2] = ($len -shr 8) -band 0xFF; $hdr[3] = $len -band 0xFF
  $hdr[4] = ($script:number -shr 24) -band 0xFF; $hdr[5] = ($script:number -shr 16) -band 0xFF; $hdr[6] = ($script:number -shr 8) -band 0xFF; $hdr[7] = $script:number -band 0xFF
  $hdr[8] = ($type -shr 8) -band 0xFF; $hdr[9] = $type -band 0xFF; $hdr[10] = 2
  $st.Write($hdr, 0, 11); $st.Write($payload, 0, $payload.Length); $st.Flush()
}
function Recv() {
  $lh = ReadN $st 4
  $len = [int]$lh[0] * 16777216 + [int]$lh[1] * 65536 + [int]$lh[2] * 256 + [int]$lh[3]
  $rest = ReadN $st ($len - 4)
  $raw = $rest[7..($rest.Length - 1)]
  return [Text.Encoding]::UTF8.GetString((RC4 $raw))
}
Send 1121 @{ id = '10001'; token = 'pillchk'; zone = $Zone; deviceId = 'pillchk'; platform = 'android'; isGuest = $false }
$null = Recv
Send 51 @{ }
$o = (Recv) | ConvertFrom-Json
$oid = ''
foreach ($p in $o.soulStones.PSObject.Properties) { $oid = [string]$p.Value.id; break }
"zone $Zone stone=$oid  $Item before=" + $o.items.$Item.count
Send 1115 @{ clientTime = 1; list = @{ itemId = $Item; oid = $oid } }
$r = Recv
$ro = $r | ConvertFrom-Json
"1115 success=$($ro.success) itemTid=$($ro.itemTid) item=" + ($ro.item | ConvertTo-Json -Compress)
Send 51 @{ }
$o2 = (Recv) | ConvertFrom-Json
"after 51: $Item count=" + $o2.items.$Item.count
$st.Close()
