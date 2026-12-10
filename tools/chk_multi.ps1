param([int]$Z1 = 1, [int]$Z2 = 2)
# two clients open at the SAME time on different zones: each must keep its own save.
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

function NewConn([int]$zone) {
  $c = New-Object System.Net.Sockets.TcpClient
  $c.Connect('127.0.0.1', 8081)
  $o = [pscustomobject]@{ c = $c; st = $c.GetStream(); n = 0; zone = $zone }
  $script:conns = @($script:conns) + $o
  return $o
}
$script:conns = @()
function Send($cn, $type, $obj) {
  $cn.n++
  $json = $obj | ConvertTo-Json -Compress
  $payload = RC4 ([Text.Encoding]::UTF8.GetBytes($json))
  $len = 11 + $payload.Length
  $hdr = New-Object byte[] 11
  $hdr[0] = ($len -shr 24) -band 0xFF; $hdr[1] = ($len -shr 16) -band 0xFF; $hdr[2] = ($len -shr 8) -band 0xFF; $hdr[3] = $len -band 0xFF
  $hdr[4] = ($cn.n -shr 24) -band 0xFF; $hdr[5] = ($cn.n -shr 16) -band 0xFF; $hdr[6] = ($cn.n -shr 8) -band 0xFF; $hdr[7] = $cn.n -band 0xFF
  $hdr[8] = ($type -shr 8) -band 0xFF; $hdr[9] = $type -band 0xFF; $hdr[10] = 2
  $cn.st.Write($hdr, 0, 11); $cn.st.Write($payload, 0, $payload.Length); $cn.st.Flush()
}
function Recv($cn) {
  $lh = ReadN $cn.st 4
  $len = [int]$lh[0] * 16777216 + [int]$lh[1] * 65536 + [int]$lh[2] * 256 + [int]$lh[3]
  $rest = ReadN $cn.st ($len - 4)
  $raw = $rest[7..($rest.Length - 1)]
  return [Text.Encoding]::UTF8.GetString((RC4 $raw))
}

$a = NewConn $Z1
$b = NewConn $Z2
Send $a 1121 @{ id = '10001'; token = 'mt1'; zone = $Z1; deviceId = 'mt1'; platform = 'android'; isGuest = $false }
$null = Recv $a
Send $b 1121 @{ id = '10001'; token = 'mt2'; zone = $Z2; deviceId = 'mt2'; platform = 'android'; isGuest = $false }
$null = Recv $b

# interleave: A, B, A, B -- each reply must still belong to its own zone
foreach ($round in 1..3) {
  Send $a 138 @{ page = 0 }; $ra = (Recv $a) | ConvertFrom-Json
  Send $b 138 @{ page = 0 }; $rb = (Recv $b) | ConvertFrom-Json
  ('round {0}  A(zone{1}) rank={2}  B(zone{3}) rank={4}' -f $round, $Z1, $ra.arenaRank, $Z2, $rb.arenaRank)
}
# a full 51 load on each: chief name tells us which save answered
Send $a 51 @{ }
$oa = (Recv $a) | ConvertFrom-Json
Send $b 51 @{ }
$ob = (Recv $b) | ConvertFrom-Json
'A(zone' + $Z1 + ') chief=' + $oa.chief.name + ' lv=' + $oa.chief.level + ' coins=' + $oa.chief.coins
'B(zone' + $Z2 + ') chief=' + $ob.chief.name + ' lv=' + $ob.chief.level + ' coins=' + $ob.chief.coins
$a.c.Close(); $b.c.Close()
