$root='C:\Users\leebj\Documents\Claude\wuxia-q'
$raw = [IO.File]::ReadAllText("$root\decomp\cfg\strings.json", [Text.Encoding]::UTF8)
$map = @{}
foreach ($m in [regex]::Matches($raw, '"str_([A-Za-z0-9]+)_name"\s*:\s*"([^"]*)"')) {
  $k = 'str_' + $m.Groups[1].Value + '_name'
  if (-not $map.ContainsKey($k)) { $map[$k] = $m.Groups[2].Value }
}
$tids = @('ID003','ID016','ID017','ID081','ID215','ID254','ID774','ID1315','ID036','ID255','ID1050','ID694')
foreach ($ln in [System.IO.File]::ReadLines("$root\decomp\cfg\items.txt")) {
  $p=$ln -split "`t",2; if($p.Count -lt 2){continue}
  $j=$p[1]|ConvertFrom-Json
  if ($tids -contains $j.tid) { $k=[string]$j.name; $nm=$map[$k]; "$($j.tid) = " + [string]::Join(',', ($nm.ToCharArray() | ForEach-Object { [int]$_ })) }
}
