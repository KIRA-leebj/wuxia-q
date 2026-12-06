param(
  [int]$Port = 8081,
  [string]$Log = "C:\Users\leebj\Documents\Claude\wuxia-q\notes\tcp8081.log"
)

"" | Set-Content -Path $Log -Encoding utf8
$listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Any, $Port)
$listener.Start()
"listening on $Port at $(Get-Date -Format o)" | Add-Content -Path $Log -Encoding utf8

$id = 0
while ($true) {
  $c = $listener.AcceptTcpClient()
  $id++
  $ep = $c.Client.RemoteEndPoint.ToString()
  "[$id] CONNECT $ep at $(Get-Date -Format o)" | Add-Content -Path $Log -Encoding utf8
  $s = $c.GetStream()
  $buf = New-Object byte[] 65536
  try {
    while ($true) {
      $n = $s.Read($buf, 0, $buf.Length)
      if ($n -le 0) { "[$id] EOF at $(Get-Date -Format o)" | Add-Content -Path $Log -Encoding utf8; break }
      $slice = $buf[0..($n-1)]
      $hex = ($slice | ForEach-Object { $_.ToString('x2') }) -join ' '
      $asc = -join ($slice | ForEach-Object { if ($_ -ge 32 -and $_ -lt 127) { [char]$_ } else { '.' } })
      "[$id] RX $n bytes" | Add-Content -Path $Log -Encoding utf8
      "  hex: $hex" | Add-Content -Path $Log -Encoding utf8
      "  asc: $asc" | Add-Content -Path $Log -Encoding utf8
    }
  } catch {
    "[$id] ERR $($_.Exception.Message)" | Add-Content -Path $Log -Encoding utf8
  }
  $c.Close()
}
