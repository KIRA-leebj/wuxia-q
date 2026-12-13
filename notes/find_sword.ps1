$p = 'C:/Users/leebj/Documents/Claude/wuxia-q/decomp/cfg/strings.json'
$s = [System.IO.File]::ReadAllText($p)
foreach ($kw in @([char]0x52A8 + [char]0x8DF5, [string][char]0x82F1 + [char]0x96C4 + [char]0x5251)) {
  $i = 0; $n = 0
  while ($n -lt 6) {
    $i = $s.IndexOf($kw, $i)
    if ($i -lt 0) { break }
    $a = [Math]::Max(0, $i - 90); $len = [Math]::Min(180, $s.Length - $a)
    Write-Output ('--- ' + $kw + ' @ ' + $i)
    Write-Output $s.Substring($a, $len)
    $i = $i + $kw.Length; $n++
  }
}
