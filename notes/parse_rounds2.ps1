param([int]$Line = 125, [string]$Out = 'C:\Users\leebj\Documents\Claude\wuxia-q\notes\rounds_z8_vs_z2.json')
$ln = (Get-Content 'C:\Users\leebj\Documents\Claude\wuxia-q\notes\server.log' -TotalCount $Line)[$Line - 1]
$i = $ln.IndexOf('"rounds":')
if ($i -lt 0) { Write-Output 'no rounds'; exit }
$start = $ln.IndexOf('[', $i)
$depth = 0; $inStr = $false; $esc = $false; $end = -1
for ($k = $start; $k -lt $ln.Length; $k++) {
  $ch = $ln[$k]
  if ($inStr) {
    if ($esc) { $esc = $false }
    elseif ($ch -eq '\') { $esc = $true }
    elseif ($ch -eq '"') { $inStr = $false }
    continue
  }
  if ($ch -eq '"') { $inStr = $true; continue }
  if ($ch -eq '[') { $depth++ }
  elseif ($ch -eq ']') { $depth--; if ($depth -eq 0) { $end = $k; break } }
}
$seg = $ln.Substring($start, $end - $start + 1)
[IO.File]::WriteAllText($Out, $seg, (New-Object System.Text.UTF8Encoding($false)))
$r = $seg | ConvertFrom-Json
Write-Output ('rounds=' + @($r).Count + ' chars=' + $seg.Length)
