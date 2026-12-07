$root='C:\Users\leebj\Documents\Claude\wuxia-q'
$raw = [IO.File]::ReadAllText("$root\decomp\cfg\strings.json", [Text.Encoding]::UTF8)
$map = @{}
foreach ($m in [regex]::Matches($raw, '"str_([A-Za-z0-9]+)_name"\s*:\s*"([^"]*)"')) {
  $k = 'str_' + $m.Groups[1].Value + '_name'
  if (-not $map.ContainsKey($k)) { $map[$k] = $m.Groups[2].Value }
}
foreach ($ln in [System.IO.File]::ReadLines("$root\decomp\cfg\items.txt")) {
  $p=$ln -split "`t",2; if($p.Count -lt 2){continue}
  $j=$p[1]|ConvertFrom-Json
  $k=[string]$j.name; $nm=$map[$k]; if(-not $nm){continue}
  if ($nm.Contains([char]0x714B) -or $nm.Contains([char]0x9020) -or $nm.Contains([char]0x94F8)) {
    $codes = [string]::Join(',', ($nm.ToCharArray() | ForEach-Object { [int]$_ }))
    "$($j.tid) [$nm] $codes"
  }
}
