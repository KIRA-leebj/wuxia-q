param([string]$HostName = "127.0.0.1", [int]$Port = 8081, [string]$Enemy = "RN001", [int]$Zone = 8, [string]$Dump = "")
# Replay what the client does for one arena challenge: login (97), refresh (136), fight (137) x2.
$key = [Text.Encoding]::ASCII.GetBytes('d30c2c41b808ab97')

function RC4([byte[]]$data) {
  $S = New-Object int[] 256
  for ($i = 0; $i -lt 256; $i++) { $S[$i] = $i }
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
  return , $out
}
function ReadN($st, [int]$n) {
  $buf = New-Object byte[] $n
  $got = 0
  while ($got -lt $n) {
    $r = $st.Read($buf, $got, $n - $got)
    if ($r -le 0) { throw "socket closed" }
    $got += $r
  }
  return , $buf
}

$c = New-Object System.Net.Sockets.TcpClient
$c.Connect($HostName, $Port)
$st = $c.GetStream()
$number = 0

function Send($type, $obj) {
  $script:number++
  $json = $obj | ConvertTo-Json -Compress
  $payload = RC4 ([Text.Encoding]::UTF8.GetBytes($json))
  $len = 11 + $payload.Length
  $hdr = New-Object byte[] 11
  $hdr[0] = ($len -shr 24) -band 0xFF; $hdr[1] = ($len -shr 16) -band 0xFF
  $hdr[2] = ($len -shr 8) -band 0xFF; $hdr[3] = $len -band 0xFF
  $hdr[4] = ($script:number -shr 24) -band 0xFF; $hdr[5] = ($script:number -shr 16) -band 0xFF
  $hdr[6] = ($script:number -shr 8) -band 0xFF; $hdr[7] = $script:number -band 0xFF
  $hdr[8] = ($type -shr 8) -band 0xFF; $hdr[9] = $type -band 0xFF
  $hdr[10] = 2
  $st.Write($hdr, 0, 11)
  $st.Write($payload, 0, $payload.Length)
  $st.Flush()
  Write-Host (">> #$script:number type=$type $json")
}
function Recv() {
  $lh = ReadN $st 4
  $len = [int]$lh[0]*16777216 + [int]$lh[1]*65536 + [int]$lh[2]*256 + [int]$lh[3]
  $rest = ReadN $st ($len - 4)
  $n = [int]$rest[0]*16777216 + [int]$rest[1]*65536 + [int]$rest[2]*256 + [int]$rest[3]
  $t = [int]$rest[4]*256 + [int]$rest[5]
  $e = $rest[6]
  $raw = $rest[7..($rest.Length - 1)]
  if ($e -eq 2) { $raw = RC4 $raw }
  $json = [Text.Encoding]::UTF8.GetString($raw)
  Write-Host ("<< #$n type=$t len=$len")
  return $json
}

Send 97 @{ platform='android'; zone=$Zone; id='10001'; isGuest=$false; deviceId='socktest'; token='fake_session_10001'; clientTime=0; location='cn'; channelId='1'; market=''; sdk='quick' } | Out-Null
$null = Recv
Send 136 @{ clientTime = 0; top10 = $true } | Out-Null
$j = Recv | ConvertFrom-Json
"arena before: score=$($j.arena.score) rank=$($j.arena.rank) remainFights=$($j.arena.remainFights) win=$($j.arena.win)"
$rival = @($j.rivals | Where-Object { $_.id -eq $Enemy })[0]
if (-not $rival) { $rival = $j.rivals[0] }
$data = $rival | ConvertTo-Json -Depth 5 -Compress

for ($k = 1; $k -le 2; $k++) {
  Send 137 @{ enemyId = $rival.id; data = ($data | ConvertFrom-Json) } | Out-Null
  $raw137 = Recv; if ($Dump) { Set-Content -Path $Dump -Value $raw137 -Encoding UTF8 }; $r = $raw137 | ConvertFrom-Json
  "fight ${k}: success=$($r.success) msg=$($r.msg) score=$($r.arena.score) rank=$($r.arena.rank) remainFights=$($r.arena.remainFights) win=$($r.arena.win)"
  if ($r.combat) { "  combat rounds=" + @($r.combat.rounds).Count }
}
$c.Close()
