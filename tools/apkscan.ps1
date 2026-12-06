Add-Type -AssemblyName System.IO.Compression.FileSystem
$L1 = [System.Text.Encoding]::GetEncoding(28591)

$files = Get-ChildItem "C:\Users\leebj\Documents\Claude\wuxia-q\downloads" -Filter *.apk
foreach ($f in $files) {
  "=== $($f.Name)"
  try {
    $z = [System.IO.Compression.ZipFile]::OpenRead($f.FullName)
    # manifest package name
    $m = $z.Entries | Where-Object { $_.FullName -eq 'AndroidManifest.xml' }
    if ($m) {
      $ms = $m.Open(); $mb = New-Object byte[] $m.Length; $ms.Read($mb, 0, $mb.Length) | Out-Null; $ms.Close()
      $txt = $L1.GetString($mb)
      $pk = [regex]::Matches($txt, '[a-z][a-z0-9_]*(\.[a-z0-9_]+){2,}') | ForEach-Object { $_.Value } | Group-Object | Sort-Object Count -Descending | Select-Object -First 3
      "  pkg candidates: " + (($pk | ForEach-Object { "$($_.Name)($($_.Count))" }) -join ', ')
    }
    foreach ($entryName in @('assets/files/cl.lc','assets/files/cn.lc','assets/files/config.dat')) {
      $e = $z.Entries | Where-Object { $_.FullName -eq $entryName }
      if (-not $e) { continue }
      $s = $e.Open()
      $b = New-Object byte[] $e.Length
      $got = 0
      while ($got -lt $b.Length) { $n = $s.Read($b, $got, $b.Length - $got); if ($n -le 0) { break }; $got += $n }
      $s.Close()
      $t = $L1.GetString($b)
      $doms = [regex]::Matches($t, '[a-z0-9][a-z0-9\-]{2,}(\.[a-z0-9\-]{2,}){1,4}\.(com|cn|net|org|cc|io)') | ForEach-Object { $_.Value } | Sort-Object -Unique
      $hosts = [regex]::Matches($t, 'https?://[A-Za-z0-9\.\-:/]+') | ForEach-Object { $_.Value } | Sort-Object -Unique
      if ($doms.Count -gt 0) { "  $entryName domains: " + (($doms | Select-Object -First 20) -join ', ') }
      if ($hosts.Count -gt 0) { "  $entryName urls: " + (($hosts | Select-Object -First 10) -join ', ') }
    }
    $z.Dispose()
  } catch { "  ERROR $($_.Exception.Message)" }
}
