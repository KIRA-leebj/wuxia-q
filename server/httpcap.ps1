param(
  [int]$Port = 8080,
  [string]$Log = "C:\Users\leebj\Documents\Claude\wuxia-q\notes\http.log",
  [string]$RespFile = "C:\Users\leebj\Documents\Claude\wuxia-q\notes\http_resp.txt"
)
$L1 = [System.Text.Encoding]::GetEncoding(28591)
function LogLine([string]$s) {
  $line = "[{0:HH:mm:ss.fff}] {1}" -f (Get-Date), $s
  Add-Content -Path $Log -Value $line -Encoding utf8
  Write-Host $line
}
"" | Set-Content -Path $Log -Encoding utf8
$listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Any, $Port)
$listener.Start()
LogLine "http listening on $Port"
while ($true) {
  $client = $listener.AcceptTcpClient()
  $stream = $client.GetStream()
  try {
    $stream.ReadTimeout = 8000
    $buf = New-Object byte[] 65536
    $sb = New-Object System.Text.StringBuilder
    $hdrEnd = -1
    $need = -1
    $sentContinue = $false
    while ($true) {
      if ($stream.DataAvailable) {
        $n = $stream.Read($buf, 0, $buf.Length)
        if ($n -le 0) { break }
        [void]$sb.Append($L1.GetString($buf, 0, $n))
        $txt = $sb.ToString()
        if ($hdrEnd -lt 0 -and ($hdrEnd = $txt.IndexOf("`r`n`r`n")) -ge 0) {
          $hdrEnd += 4
          $m = [regex]::Match($txt.Substring(0, $hdrEnd), '(?im)^content-length:\s*(\d+)')
          $need = if ($m.Success) { $hdrEnd + [int]$m.Groups[1].Value } else { $hdrEnd }
          if (-not $sentContinue -and $txt.Substring(0, $hdrEnd) -match '(?im)^expect:\s*100-continue') {
            $cb = [System.Text.Encoding]::ASCII.GetBytes("HTTP/1.1 100 Continue`r`n`r`n")
            $stream.Write($cb, 0, $cb.Length); $stream.Flush()
            $sentContinue = $true
            LogLine "SENT 100 Continue"
          }
        }
        if ($hdrEnd -ge 0 -and $txt.Length -ge $need) { break }
      } else {
        Start-Sleep -Milliseconds 30
      }
    }
    $txt = $sb.ToString()
    $head = if ($hdrEnd -gt 0) { $txt.Substring(0, $hdrEnd) } else { $txt }
    LogLine "REQ`n$head"
    if ($hdrEnd -gt 0 -and $txt.Length -gt $hdrEnd) {
      $body = $txt.Substring($hdrEnd)
      $bb = $L1.GetBytes($body)
      LogLine "BODY ($($bb.Length) bytes)`n" + (($bb | ForEach-Object { $_.ToString('x2') }) -join ' ')
    }
    $respBody = '{"/" : 0}'
    if (Test-Path $RespFile) { $respBody = (Get-Content $RespFile -Raw) }
    $rb = [System.Text.Encoding]::UTF8.GetBytes($respBody)
    $rh = "HTTP/1.1 200 OK`r`nContent-Type: application/json; charset=utf-8`r`nContent-Length: $($rb.Length)`r`nConnection: close`r`n`r`n"
    $rhb = [System.Text.Encoding]::ASCII.GetBytes($rh)
    $stream.Write($rhb, 0, $rhb.Length)
    $stream.Write($rb, 0, $rb.Length)
    $stream.Flush()
    LogLine "RESP $respBody"
  } catch { LogLine "ERR $($_.Exception.Message)" }
  Start-Sleep -Milliseconds 100
  $client.Close()
}
