param(
  [string]$Tag = ('v' + (Get-Date -Format 'yyyy.MM.dd')),
  [string]$Title = '',
  [string]$Notes = '',
  [string[]]$Files = @(),
  [string[]]$Names = @()      # optional asset names (ASCII), same order as -Files
)
# Create (or reuse) a GitHub release on KIRA-leebj/wuxia-q and upload files to it.
# Files over 100 MB (the modified APK) cannot live in the repository itself, so they go here.
# The token comes from git's credential helper (Windows Credential Manager); it is never printed or saved.
$repo = 'KIRA-leebj/wuxia-q'
$git = 'C:\Program Files\Git\cmd\git.exe'
$env:GIT_TERMINAL_PROMPT = '0'; $env:GCM_INTERACTIVE = 'never'
$tmp = Join-Path $env:TEMP ('gcin' + $PID + '.txt')
[IO.File]::WriteAllBytes($tmp, [Text.Encoding]::ASCII.GetBytes('protocol=https' + [char]10 + 'host=github.com' + [char]10 + [char]10))
$o = cmd /c "`"$git`" credential fill < `"$tmp`" 2>nul"
Remove-Item $tmp -Force -Confirm:$false
$tok = (($o | Where-Object { $_ -like 'password=*' }) -replace '^password=', '')
if (-not $tok) { 'no stored GitHub credential'; exit 1 }
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$h = @{ Authorization = "token $tok"; 'User-Agent' = 'git-client'; Accept = 'application/vnd.github+json' }
if (-not $Title) { $Title = $Tag }

$rel = $null
try { $rel = (Invoke-WebRequest -Uri "https://api.github.com/repos/$repo/releases/tags/$Tag" -Headers $h -UseBasicParsing -TimeoutSec 60).Content | ConvertFrom-Json } catch {}
if (-not $rel) {
  $body = @{ tag_name = $Tag; name = $Title; body = $Notes; target_commitish = 'main' } | ConvertTo-Json -Compress
  $rel = (Invoke-WebRequest -Uri "https://api.github.com/repos/$repo/releases" -Method Post -Headers $h -Body ([Text.Encoding]::UTF8.GetBytes($body)) -ContentType 'application/json' -UseBasicParsing -TimeoutSec 60).Content | ConvertFrom-Json
  "release created: $($rel.html_url)"
} else { "release exists: $($rel.html_url)" }

for ($i = 0; $i -lt $Files.Count; $i++) {
  $f = Get-Item -LiteralPath $Files[$i]
  $name = $f.Name; if ($i -lt $Names.Count -and $Names[$i]) { $name = $Names[$i] }
  foreach ($a in @($rel.assets)) { if ($a.name -eq $name) { "asset $name already there ($($a.size) bytes), skipped"; $name = $null } }
  if (-not $name) { continue }
  $url = "https://uploads.github.com/repos/$repo/releases/$($rel.id)/assets?name=" + [Uri]::EscapeDataString($name)
  $rq = [Net.HttpWebRequest]::Create($url)
  $rq.Method = 'POST'; $rq.ContentType = 'application/octet-stream'; $rq.ContentLength = $f.Length
  $rq.AllowWriteStreamBuffering = $false; $rq.Timeout = 7200000; $rq.ReadWriteTimeout = 600000
  $rq.UserAgent = 'git-client'; $rq.Accept = 'application/vnd.github+json'
  $rq.Headers.Add('Authorization', "token $tok")
  $t0 = Get-Date
  try {
    $out = $rq.GetRequestStream(); $in = [IO.File]::OpenRead($f.FullName)
    $buf = New-Object byte[] 1048576; $sent = 0; $next = 0
    while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) {
      $out.Write($buf, 0, $n); $sent += $n
      if ($sent -ge $next) { "  $name $([Math]::Round($sent / 1MB)) / $([Math]::Round($f.Length / 1MB)) MB"; $next += 20MB }
    }
    $in.Close(); $out.Close()
    $rs = $rq.GetResponse(); $sr = New-Object IO.StreamReader($rs.GetResponseStream()); $j = $sr.ReadToEnd() | ConvertFrom-Json; $rs.Close()
    "uploaded $name size=$($j.size) state=$($j.state) in $([int]((Get-Date) - $t0).TotalSeconds)s -> $($j.browser_download_url)"
  } catch {
    "UPLOAD FAILED $name after $([int]((Get-Date) - $t0).TotalSeconds)s: " + $_.Exception.Message
    if ($in) { $in.Close() }
  }
}
