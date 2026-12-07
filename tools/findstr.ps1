param([string]$hex)
$root='C:\Users\leebj\Documents\Claude\wuxia-q'
$pat = -join ($hex.Split(',') | ForEach-Object { [char][Convert]::ToInt32($_,16) })
$raw = [IO.File]::ReadAllText("$root\decomp\cfg\strings.json", [Text.Encoding]::UTF8)
foreach ($m in [regex]::Matches($raw, '"([A-Za-z0-9_]+)"\s*:\s*"([^"]*)"')) {
  if ($m.Groups[2].Value -eq $pat) { $m.Groups[1].Value }
}
