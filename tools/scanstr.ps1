$root='C:\Users\leebj\Documents\Claude\wuxia-q'
$raw = [IO.File]::ReadAllText("$root\decomp\cfg\strings.json", [Text.Encoding]::UTF8)
foreach ($m in [regex]::Matches($raw, '"([A-Za-z0-9_]+)"\s*:\s*"([^"]*)"')) {
  $v = $m.Groups[2].Value
  if ($v -eq ([char]0x5185 + [char]0x606F) -or $v -eq ([char]0x7384 + [char]0x6C14)) { $m.Groups[1].Value + ' = ' + $v }
}
