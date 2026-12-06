param(
  [int]$Port = 8081,
  [string]$Log = "C:\Users\leebj\Documents\Claude\wuxia-q\notes\server.log"
)

$ErrorActionPreference = 'Continue'
$KEY = [System.Text.Encoding]::ASCII.GetBytes('d30c2c41b808ab97')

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

function LogLine([string]$s) {
  $line = "[{0:HH:mm:ss.fff}] {1}" -f (Get-Date), $s
  Add-Content -Path $Log -Value $line -Encoding utf8
  Write-Host $line
}

function Read-Exact($stream, [int]$n) {
  $buf = New-Object byte[] $n
  $got = 0
  while ($got -lt $n) {
    $r = $stream.Read($buf, $got, $n - $got)
    if ($r -le 0) { throw "EOF after $got/$n bytes" }
    $got += $r
  }
  return ,$buf
}

function Send-Frame($stream, [int]$msgId, [int]$type, [string]$json) {
  $raw = [System.Text.Encoding]::UTF8.GetBytes($json)
  $enc = RC4 $KEY $raw
  $len = 11 + $enc.Length
  $hdr = New-Object byte[] 11
  $hdr[0] = ($len -shr 24) -band 0xFF
  $hdr[1] = ($len -shr 16) -band 0xFF
  $hdr[2] = ($len -shr 8) -band 0xFF
  $hdr[3] = $len -band 0xFF
  $hdr[4] = ($msgId -shr 24) -band 0xFF
  $hdr[5] = ($msgId -shr 16) -band 0xFF
  $hdr[6] = ($msgId -shr 8) -band 0xFF
  $hdr[7] = $msgId -band 0xFF
  $hdr[8] = ($type -shr 8) -band 0xFF
  $hdr[9] = $type -band 0xFF
  $hdr[10] = 2
  $stream.Write($hdr, 0, 11)
  $stream.Write($enc, 0, $enc.Length)
  $stream.Flush()
  LogLine "TX msgId=$msgId type=$type len=$len json=$json"
}

"" | Set-Content -Path $Log -Encoding utf8
$listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Any, $Port)
$listener.Start()
LogLine "listening on $Port"

while ($true) {
  $client = $listener.AcceptTcpClient()
  LogLine "CONNECT $($client.Client.RemoteEndPoint)"
  $stream = $client.GetStream()
  try {
    while ($true) {
      $lh = Read-Exact $stream 4
      $len = ($lh[0] -shl 24) -bor ($lh[1] -shl 16) -bor ($lh[2] -shl 8) -bor $lh[3]
      if ($len -lt 11 -or $len -gt 1048576) { LogLine "bad length $len"; break }
      $rest = Read-Exact $stream ($len - 4)
      $msgId = ($rest[0] -shl 24) -bor ($rest[1] -shl 16) -bor ($rest[2] -shl 8) -bor $rest[3]
      $type  = ($rest[4] -shl 8) -bor $rest[5]
      $enc   = $rest[6]
      $raw   = $rest[7..($rest.Length - 1)]

      $json = ''
      if ($enc -eq 2) {
        $pt = RC4 $KEY $raw
        $json = [System.Text.Encoding]::UTF8.GetString($pt)
      } elseif ($enc -eq 0) {
        $json = [System.Text.Encoding]::UTF8.GetString($raw)
      } else {
        $json = "<enc=$enc " + $raw.Length + " bytes>"
      }
      LogLine "RX msgId=$msgId type=$type enc=$enc : $json"

      # --- handshake reply (variant controllable via notes\variant.txt) ---
      $variant = ''
      $vf = "C:\Users\leebj\Documents\Claude\wuxia-q\notes\variant.txt"
      if (Test-Path $vf) { $variant = (Get-Content $vf -Raw).Trim() }
      $now = [int][double]::Parse((Get-Date -UFormat %s))
      $ct = $null
      try { $j = $json | ConvertFrom-Json; $ct = $j.clientTime } catch {}
      if ($variant -eq 'noreply') {
        LogLine "variant=noreply, skipping"
      } elseif ($variant -eq 'zero') {
        $stream.Write((New-Object byte[] 0),0,0)
        $resp = '{"serverTime":' + $now + ',"resetTime":' + $now + '}'
        $raw2 = [System.Text.Encoding]::UTF8.GetBytes($resp)
        $enc2 = RC4 $KEY $raw2
        $len2 = 11 + $enc2.Length
        $hdr = New-Object byte[] 11
        $hdr[0]=0;$hdr[1]=($len2 -shr 16)-band 0xFF;$hdr[2]=($len2 -shr 8)-band 0xFF;$hdr[3]=$len2 -band 0xFF
        $hdr[4]=0;$hdr[5]=0;$hdr[6]=0;$hdr[7]=0
        $hdr[8]=0;$hdr[9]=$type -band 0xFF
        $hdr[10]=2
        $stream.Write($hdr,0,11); $stream.Write($enc2,0,$enc2.Length); $stream.Flush()
        LogLine "TX number=0 type=$type json=$resp"
      } elseif ($variant -eq 'ct') {
        $resp = '{"clientTime":' + $now + ',"serverTime":' + $now + ',"resetTime":' + $now + '}'
        Send-Frame $stream $msgId $type $resp
      } else {
        $resp = '{"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0,"r":0}'
        Send-Frame $stream $msgId $type $resp
      }
    }
  } catch {
    LogLine "CLOSE $($_.Exception.Message)"
  }
  $client.Close()
}
