param([int]$Zone = 8, [int]$TargetRank = 0)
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
function Show-Board($tag) {
  Send 138 @{ page = 0 }
  $o = (Recv) | ConvertFrom-Json
  $line = @()
  foreach ($p in @($o.players)) { $line += ('{0}:{1}' -f $p.arenaRank, $p.id) }
  Write-Host ($tag + ' me=' + $o.arenaRank + ' arena.rank=' + $o.arena.rank + ' score=' + $o.arena.score + ' rows=' + @($o.players).Count)
  Write-Host ("  " + ($line -join ' '))
  return $o
}
Send 1121 @{ id = '10001'; token = 'arenachk'; zone = $Zone; deviceId = 'arenachk'; platform = 'android'; isGuest = $false }
$null = Recv
$b = Show-Board 'before'
$o = $b | Where-Object { $_ -isnot [string] } | Select-Object -Last 1
$me = [int]$o.arenaRank
if ($TargetRank -le 0) { $TargetRank = $me - 1 }
$tgt = @($o.players | Where-Object { [int]$_.arenaRank -eq $TargetRank -and $_.id -ne 'ME' }) | Select-Object -First 1
if (-not $tgt) { Write-Output ('no row at rank ' + $TargetRank); $st.Close(); exit }
Write-Output ('challenge rank ' + $TargetRank + ' id=' + $tgt.id)
Send 137 @{ enemyId = [string]$tgt.id }
$raw = Recv
$m1 = [regex]::Match($raw, '"win":(\d+)'); $m2 = [regex]::Match($raw, '"arena":\{[^{}]*?"rank":(\d+)'); $m3 = [regex]::Match($raw, '"arenaScoreAward":(\d+)')
Write-Output ('result win=' + $m1.Groups[1].Value + ' arena.rank=' + $m2.Groups[1].Value + ' scoreAward=' + $m3.Groups[1].Value + ' replyLen=' + $raw.Length)
$null = Show-Board 'after'
$st.Close()
