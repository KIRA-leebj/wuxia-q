param([string]$HostName = "127.0.0.1", [int]$Port = 8081, [int]$Zone = 8, [string]$Dump = "", [string]$Tp = "", [string]$Lv = "", [string]$Syn = "", [string]$Friend = "", [string]$Wear = "", [string]$UpTest = "", [string]$TakeOff = "", [string]$SetXn = "", [string]$SummitTakeOff = "", [string]$SummitWear = "", [string]$Tour = "", [string]$Asset = "")
# Protocol probe: log in as one zone, ask for the whole game-data reply (51 rpcGetGameData) and
# check the heroine / miji fields the heroine pages and the bu-zhen (deploy) screen read.
# Pure ASCII on purpose (the server script must stay 0 non-ASCII bytes; this tool follows the rule).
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
  return @{ type = $t; json = [Text.Encoding]::UTF8.GetString($raw) }
}

Send 97 @{ platform='android'; zone=$Zone; id='10001'; isGuest=$false; deviceId='xnprobe'; token='fake_session_10001'; clientTime=0; location='cn'; channelId='1'; market=''; sdk='quick' } | Out-Null
$r1 = Recv
"login reply type=$($r1.type) len=$($r1.json.Length)"
Send 51 @{} | Out-Null
$r2 = Recv
"game data reply type=$($r2.type) len=$($r2.json.Length)"
if ($Dump) { Set-Content -Path $Dump -Value $r2.json -Encoding UTF8 }
$md = $null
try { $md = $r2.json | ConvertFrom-Json; "JSON parse: OK" } catch { "JSON parse: FAILED - $_"; if ($SetXn) {
  Send 318 @{ hid = $SetXn; clientTime = 0 } | Out-Null
  $rx = Recv
  "318 reply: " + $rx.json.Substring(0, [Math]::Min(90, $rx.json.Length))
  Send 51 @{} | Out-Null
  $r52 = Recv
  $m52 = $r52.json | ConvertFrom-Json
  $hh = $m52.heroes.HA002
  "HA002 with curXn=$SetXn : hp=" + $hh.hp + " ap=" + $hh.ap + " dex=" + $hh.dex + " chr=" + $hh.chr + " crr=" + $hh.crr + " podan=" + $hh.podan + " lianji=" + $hh.lianji + " zhansha=" + $hh.zhansha
}
$c.Close(); exit 1 }
"--- heroine top level ---"
"currentHeroine present = $($null -ne $md.currentHeroine) value=[$($md.currentHeroine)]"
$hn = @($md.heroines.PSObject.Properties)
"heroines count = $($hn.Count)  tids = $(($hn | ForEach-Object { $_.Name }) -join ',')"
if ($hn.Count -gt 0) {
  $first = $hn[0].Value
  "heroine[$($hn[0].Name)] keys = $((@($first.PSObject.Properties | ForEach-Object { $_.Name })) -join ',')"
  "  benefit keys = $((@($first.benefit.PSObject.Properties | ForEach-Object { $_.Name })) -join ',')"
  "  bonusType=[$($first.bonusType)] bonusType2=[$($first.bonusType2)] bonus=[$($first.bonus)] bonus2=[$($first.bonus2)]"
  "  bonusTp count = $(@($first.bonusTp).Count)  bonusTp2 count = $(@($first.bonusTp2).Count)"
  "  equips count = $(@($first.equips).Count)  equips[0] = $(($first.equips[0] | ConvertTo-Json -Compress -Depth 4))"
  "  friendship_benefit table = $($null -ne $first.friendship_benefit)  suit_benefit table = $($null -ne $first.suit_benefit)"
}
"--- heroine equips ---"
$xe = @($md.heroineEquips.PSObject.Properties)
"heroineEquips count = $($xe.Count)"
foreach ($e in $xe) {
  "  $($e.Name): tid=$($e.Value.tid) level=$($e.Value.level) benefit=$(($e.Value.benefit | ConvertTo-Json -Compress)) hid=[$($e.Value.hid)] slot=$($e.Value.slot)"
}
"heroineEquipShards present = $($null -ne $md.heroineEquipShards)"
"--- book store ---"
$bks = $md.bookStore.books
"books type = $($bks.GetType().Name)  count = $(@($bks).Count)"
"activeBook present = $($null -ne $md.bookStore.activeBook) value=[$($md.bookStore.activeBook)]"
$bi = 1
foreach ($b in @($bks)) { "  [$bi] tid=$($b.tid) name=[$($b.name)] level=$($b.level) locked=$($b.locked)"; $bi++ }
"--- summit ---"
"summit.heroines count = $(@($md.summit.heroines.PSObject.Properties).Count)"
$t1 = @($md.summit.teams)[0]
"teams count = $(@($md.summit.teams).Count)"
"teams[0] keys = $((@($t1.PSObject.Properties | ForEach-Object { $_.Name })) -join ',')"
"teams[0].currentFid=[$($t1.currentFid)] currentHeroine=[$($t1.currentHeroine)]"
"teams[0].bookStore.books count = $(@($t1.bookStore.books).Count)"
if ($Tp) {
  Send 322 @{ hid = $Tp } | Out-Null
  $r3 = Recv
  "tp(322) reply type=$($r3.type) len=$($r3.json.Length)"
  $r3.json.Substring(0, [Math]::Min(600, $r3.json.Length))
  Send 51 @{} | Out-Null
  $r4 = Recv
  $md2 = $r4.json | ConvertFrom-Json
  $h2 = $md2.heroines.$Tp
  "after tp: tpLevel=$($h2.tpLevel) bonus=[$($h2.bonus)] bonus2=[$($h2.bonus2)] bonusType=[$($h2.bonusType)] value=$($h2.value)"
}
if ($Lv) {
  Send 354 @{ id = $Lv } | Out-Null
  $r5 = Recv
  "354 reply type=$($r5.type): " + $r5.json.Substring(0, [Math]::Min(320, $r5.json.Length))
  Send 356 @{ id = $Lv } | Out-Null
  $r6 = Recv
  "356 reply type=$($r6.type): " + $r6.json.Substring(0, [Math]::Min(320, $r6.json.Length))
  Send 51 @{} | Out-Null
  $r7 = Recv
  $md3 = $r7.json | ConvertFrom-Json
  $e2 = $md3.heroineEquips.$Lv
  "after levelup: level=$($e2.level) exp=$($e2.exp) benefit=$(($e2.benefit | ConvertTo-Json -Compress)) value=$($e2.value)"
}
if ($Syn) {
  Send 355 @{ tid = $Syn } | Out-Null
  $r8 = Recv
  "355 reply type=$($r8.type): " + $r8.json.Substring(0, [Math]::Min(320, $r8.json.Length))
}
if ($Friend) {
  $parts = $Friend.Split(',')
  Send 357 @{ hid = $parts[0]; tid = $parts[1]; num = [int]$parts[2] } | Out-Null
  $r9 = Recv
  "357 reply type=$($r9.type): " + $r9.json.Substring(0, [Math]::Min(360, $r9.json.Length))
}
if ($Wear) {
  $w = $Wear.Split(',')
  Send 319 @{ hid = $w[0]; eid = $w[1]; index = [int]$w[2] } | Out-Null
  $rw = Recv
  "319 reply: " + $rw.json.Substring(0, [Math]::Min(420, $rw.json.Length))
}
if ($UpTest) {
  $upParts = $UpTest.Split(',')
  for ($k = 1; $k -le 3; $k++) {
    Send 321 @{ hid = $upParts[0]; way = $upParts[1]; times = [int]$upParts[2]; clientTime = 0 } | Out-Null
    $rl = Recv
    "321 try ${k}: " + $rl.json.Substring(0, [Math]::Min(150, $rl.json.Length))
  }
  Send 51 @{} | Out-Null
  $r51 = Recv
  $m51 = $r51.json | ConvertFrom-Json
  $hObj = $m51.heroines.PSObject.Properties[$upParts[0]].Value
  "levelUpCounter = " + ($hObj.levelUpCounter | ConvertTo-Json -Compress) + " level=" + $hObj.level + " exp=" + $hObj.exp
}
if ($SetXn) {
  Send 318 @{ hid = $SetXn; clientTime = 0 } | Out-Null
  $rx = Recv
  "318 reply: " + $rx.json.Substring(0, [Math]::Min(90, $rx.json.Length))
  Send 51 @{} | Out-Null
  $r52 = Recv
  $m52 = $r52.json | ConvertFrom-Json
  $hh = $m52.heroes.HA002
  "HA002 with curXn=$SetXn : hp=" + $hh.hp + " ap=" + $hh.ap + " dex=" + $hh.dex + " chr=" + $hh.chr + " crr=" + $hh.crr + " podan=" + $hh.podan + " lianji=" + $hh.lianji + " zhansha=" + $hh.zhansha
}
if ($TakeOff) {
  $w = $TakeOff.Split(',')
  Send 320 @{ hid = $w[0]; index = [int]$w[1] } | Out-Null
  $rt = Recv
  "320 reply: " + $rt.json.Substring(0, [Math]::Min(400, $rt.json.Length))
  Send 51 @{} | Out-Null
  $r53 = Recv
  $m53 = $r53.json | ConvertFrom-Json
  "AH022 equips after takeoff = " + ($m53.heroines.($w[0]).equips | ConvertTo-Json -Compress)
  "entry x951: " + ($m53.heroineEquips.x951 | ConvertTo-Json -Compress)
}
if ($SummitTakeOff) {
  $w = $SummitTakeOff.Split(',')
  Send 324 @{ hid = $w[0]; index = [int]$w[1] } | Out-Null
  $r324 = Recv
  "324 reply: " + $r324.json.Substring(0, [Math]::Min(360, $r324.json.Length))
  Send 51 @{} | Out-Null
  $r55 = Recv
  $m55 = $r55.json | ConvertFrom-Json
  "equips after 324 = " + ($m55.heroines.($w[0]).equips | ConvertTo-Json -Compress)
}
if ($SummitWear) {
  $w2 = $SummitWear.Split(',')
  Send 323 @{ hid = $w2[0]; eid = $w2[1]; index = [int]$w2[2] } | Out-Null
  $r323 = Recv
  "323 reply: " + $r323.json.Substring(0, [Math]::Min(300, $r323.json.Length))
  Send 51 @{} | Out-Null
  $r56 = Recv
  $m56 = $r56.json | ConvertFrom-Json
  "equips after 323 = " + ($m56.heroines.($w2[0]).equips | ConvertTo-Json -Compress)
}
if ($Tour) {
  $w = $Tour.Split(',')
  Send 348 @{ hid = $w[0]; tour_type = 0; site = $w[1] } | Out-Null
  $r348 = Recv
  "348 begin: " + $r348.json.Substring(0, [Math]::Min(320, $r348.json.Length))
  Send 349 @{ useItem = 1 } | Out-Null
  $r349 = Recv
  "349 accel: " + $r349.json.Substring(0, [Math]::Min(200, $r349.json.Length))
  Send 347 @{ hid = $w[0] } | Out-Null
  $r347 = Recv
  "347 sync : " + $r347.json.Substring(0, [Math]::Min(200, $r347.json.Length))
  Send 353 @{ hid = $w[0] } | Out-Null
  $r353 = Recv
  "353 coll : " + $r353.json.Substring(0, [Math]::Min(420, $r353.json.Length))
  Send 51 @{} | Out-Null
  $rT = Recv
  $mT = $rT.json | ConvertFrom-Json
  "after: heroineTour=" + ($mT.heroineTour | ConvertTo-Json -Compress)
  "after: tour_exp=" + $mT.heroines.($w[0]).tour_exp
}
if ($Asset) {
  Send 344 @{ hid = $Asset } | Out-Null
  $r344 = Recv
  "344 reply: " + $r344.json.Substring(0, [Math]::Min(220, $r344.json.Length))
  Send 51 @{} | Out-Null
  $r57 = Recv
  $m57 = $r57.json | ConvertFrom-Json
  "chief asset_id after = " + $m57.chief.asset_id + "  honourLog count = " + (@($m57.honourLog.PSObject.Properties).Count)
}
$c.Close()
