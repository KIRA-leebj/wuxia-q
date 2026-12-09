param([int]$Zone = 8)
# smoke test 2026-12-10: login, game data, avatar (344), book store (281), arena board (136),
# heroine list, biguan potential on the hero object.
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
  $json = [Text.Encoding]::UTF8.GetString((RC4 $raw))
  return $json
}
Send 1121 @{ id = '10001'; token = 'smoke3'; zone = $Zone; deviceId = 'smoke3'; platform = 'android'; isGuest = $false }
$r = Recv
"login: " + $r.Substring(0, [Math]::Min(160, $r.Length))
Send 51 @{}
$r = Recv
$o = $null; try { $o = $r | ConvertFrom-Json } catch {}
"51: success=$($o.success) heroes=$(@($o.heroes).Count) chiefId=$($o.chief.id) asset=$($o.chief.asset_id)"
if ($o.chief) { "title asset key present: " + ($o.chief.PSObject.Properties.Name -contains 'asset_id') }
$h0 = $null; if (@($o.heroes).Count -gt 0) { $h0 = @($o.heroes)[0] }
if ($h0) { "hero $($h0.tid): potentialLevel=$($h0.potentialLevel) potentialValue=$($h0.potentialValue) biguan=$($h0.biguan | ConvertTo-Json -Compress)" }
# avatar: pick the first owned hero
if ($h0) {
  Send 344 @{ hid = [string]$h0.tid }
  $r = Recv
  "344: " + $r.Substring(0, [Math]::Min(200, $r.Length))
}
Send 281 @{}
$r = Recv
$bs = $null; try { $bs = $r | ConvertFrom-Json } catch {}
if ($bs -and $bs.bookStore) {
  "281: books=$(@($bs.bookStore.books).Count) wuhun=$($bs.bookStore.wuhun) active=$($bs.bookStore.activeBook)"
  foreach ($b in @($bs.bookStore.books)) { "  book $($b.tid) lv=$($b.level) locked=$($b.locked) sp=$($b.specificPoints) pages=$(@($b.pages.PSObject.Properties.Name) -join '/')" }
}
Send 136 @{ top10 = $true }
$r = Recv
$ar = $null; try { $ar = $r | ConvertFrom-Json } catch {}
if ($ar) {
  "136: top10=$(@($ar.top10).Count) rivals=$(@($ar.rivals).Count)"
  $i = 0
  foreach ($x in @($ar.top10)) { $i++; "  #$i $($x.name) rank=$($x.rank) score=$($x.score)" }
}
Send 290 @{}
$r = Recv
$hn = $null; try { $hn = $r | ConvertFrom-Json } catch {}
if ($hn) { "290 raw: " + $r.Substring(0, [Math]::Min(160, $r.Length)) }
$st.Close()
