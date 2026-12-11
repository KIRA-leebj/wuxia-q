param(
  [int]$Port = 8080,
  [string]$Log = "",
  [string]$RespFile = ""
)
# Tiny HTTP stub for the client's version check on port 8080 (adb reverse tcp:80 -> tcp:8080).
# One connection at a time, hard deadline per connection so a silent client cannot wedge it.
# The client asks for its version manifest before it will show the login screen; with nothing
# listening on 8080 it sits on "version fetch failed, retrying" forever.
if (-not $Log) { $Log = Join-Path (Split-Path $PSScriptRoot -Parent) 'notes\http.log' }
if (-not $RespFile) { $RespFile = Join-Path (Split-Path $PSScriptRoot -Parent) 'notes\http_resp.txt' }
$L1 = [System.Text.Encoding]::GetEncoding(28591)
function LogLine([string]$s) {
  $line = "[{0:HH:mm:ss.fff}] {1}" -f (Get-Date), $s
  Add-Content -Path $Log -Value $line -Encoding utf8
}
"" | Set-Content -Path $Log -Encoding utf8
$listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Any, $Port)
$listener.Start()
LogLine "http stub listening on $Port"
while ($true) {
  $client = $listener.AcceptTcpClient()
  try {
    $client.ReceiveTimeout = 2000
    $stream = $client.GetStream()
    $buf = New-Object byte[] 65536
    $sb = New-Object System.Text.StringBuilder
    $deadline = (Get-Date).AddSeconds(3)
    while ((Get-Date) -lt $deadline) {
      if ($stream.DataAvailable) {
        $n = $stream.Read($buf, 0, $buf.Length)
        if ($n -le 0) { break }
        [void]$sb.Append($L1.GetString($buf, 0, $n))
        if ($sb.ToString().Contains("`r`n`r`n")) { break }
      } else {
        Start-Sleep -Milliseconds 20
      }
    }
    $txt = $sb.ToString()
    if ($txt.Length -gt 0) {
      $first = ($txt -split "`r`n")[0]
      LogLine "REQ $first"
    }
    $respBody = '{"/" : 0}'
    if (Test-Path $RespFile) { $respBody = (Get-Content $RespFile -Raw) }
    if (-not $respBody) { $respBody = '{"/" : 0}' }
    $rb = [System.Text.Encoding]::UTF8.GetBytes($respBody)
    $rh = "HTTP/1.1 200 OK`r`nContent-Type: application/json; charset=utf-8`r`nContent-Length: $($rb.Length)`r`nConnection: close`r`n`r`n"
    $rhb = [System.Text.Encoding]::ASCII.GetBytes($rh)
    $stream.Write($rhb, 0, $rhb.Length)
    $stream.Write($rb, 0, $rb.Length)
    $stream.Flush()
    LogLine "RESP"
  } catch { LogLine "ERR $($_.Exception.Message)" }
  try { $client.Close() } catch {}
}
