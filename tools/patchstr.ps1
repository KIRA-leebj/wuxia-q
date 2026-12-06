param(
  [string]$PatchFile = "C:\Users\leebj\Documents\Claude\wuxia-q\tools\names_patch.json",
  [string]$Dat = "C:\Users\leebj\Documents\Claude\wuxia-q\build\mly\assets\files\strings.dat",
  [string]$Backup = "C:\Users\leebj\Documents\Claude\wuxia-q\backup\strings.dat.orig"
)
# Patch entries of the language pack (strings.dat = zlib-compressed JSON) from a JSON file of key -> text.
# The original is kept once at $Backup; values are written as \uXXXX escapes.
$bdir = Split-Path $Backup -Parent
if (-not (Test-Path $bdir)) { New-Item -ItemType Directory -Force $bdir | Out-Null }
if (-not (Test-Path $Backup)) { Copy-Item $Dat $Backup }

$raw = [System.IO.File]::ReadAllBytes($Dat)
$ms = New-Object System.IO.MemoryStream(, $raw)
[void]$ms.Seek(2, 'Begin')
$ds = New-Object System.IO.Compression.DeflateStream($ms, [System.IO.Compression.CompressionMode]::Decompress)
$out = New-Object System.IO.MemoryStream
$ds.CopyTo($out)
$text = [System.Text.Encoding]::UTF8.GetString($out.ToArray())

function Esc-Json([string]$s) {
  $sb = New-Object System.Text.StringBuilder
  foreach ($ch in $s.ToCharArray()) {
    $c = [int]$ch
    if ($ch -eq '"') { [void]$sb.Append('\"') }
    elseif ($ch -eq '\') { [void]$sb.Append('\\') }
    elseif ($c -lt 32 -or $c -gt 126) { [void]$sb.Append('\u' + $c.ToString('x4')) }
    else { [void]$sb.Append($ch) }
  }
  return $sb.ToString()
}

$entries = [System.IO.File]::ReadAllText($PatchFile, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
$done = 0
foreach ($p in $entries.PSObject.Properties) {
  $rx = New-Object System.Text.RegularExpressions.Regex ('("' + [regex]::Escape($p.Name) + '"\s*:\s*")((?:[^"\\]|\\.)*)(")')
  $m = $rx.Match($text)
  if (-not $m.Success) { "missing key: " + $p.Name; continue }
  $new = Esc-Json ([string]$p.Value)
  $text = $text.Substring(0, $m.Groups[2].Index) + $new + $text.Substring($m.Groups[2].Index + $m.Groups[2].Length)
  $done++
}

$plain = [System.Text.Encoding]::UTF8.GetBytes($text)
$cms = New-Object System.IO.MemoryStream
$cms.WriteByte(0x78); $cms.WriteByte(0x9C)
$cs = New-Object System.IO.Compression.DeflateStream($cms, [System.IO.Compression.CompressionMode]::Compress, $true)
$cs.Write($plain, 0, $plain.Length)
$cs.Close()
# adler32 trailer (big endian)
[uint32]$a = 1; [uint32]$b = 0
foreach ($x in $plain) { $a = ($a + $x) % 65521; $b = ($b + $a) % 65521 }
$cms.WriteByte([byte]($b -shr 8)); $cms.WriteByte([byte]($b -band 0xFF))
$cms.WriteByte([byte]($a -shr 8)); $cms.WriteByte([byte]($a -band 0xFF))
[System.IO.File]::WriteAllBytes($Dat, $cms.ToArray())
"patched $done entries, plain=$($plain.Length) bytes, dat=$($cms.Length) bytes"
