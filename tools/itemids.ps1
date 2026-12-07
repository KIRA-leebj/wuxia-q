$root='C:\Users\leebj\Documents\Claude\wuxia-q'
function U([string]$hex){ -join ($hex.Split(',') | ForEach-Object { [char][Convert]::ToInt32($_,16) }) }
$want = @()
$want += (U '795E,714B,94F8,9020,77F3')
$want += (U '5343,6DEC,6613,88C5,77F3')
$want += (U '7CBE,70BC,8FDB,9636,77F3')
$want += (U '9B42,77F3,6D17,70BC,4E39')
$want += (U '901A,5FC3,4E38')
$want += (U '9E21,8840')
$want += (U '4FEE,70BC,724C')
$want += (U '795E,70BC,724C')
$want += (U '7194,70BC,77F3')
$raw = [IO.File]::ReadAllText("$root\decomp\cfg\strings.json", [Text.Encoding]::UTF8)
$map = @{}
foreach ($m in [regex]::Matches($raw, '"str_([A-Za-z0-9]+)_name"\s*:\s*"([^"]*)"')) {
  $k = 'str_' + $m.Groups[1].Value + '_name'
  if (-not $map.ContainsKey($k)) { $map[$k] = $m.Groups[2].Value }
}
foreach ($ln in [System.IO.File]::ReadLines("$root\decomp\cfg\items.txt")) {
  $p=$ln -split "`t",2; if($p.Count -lt 2){continue}
  $j=$p[1]|ConvertFrom-Json
  $k = [string]$j.name
  if ($map.ContainsKey($k)) {
    $nm = $map[$k]
    if ($want -contains $nm) { $j.tid + ' = ' + [string]::Join(',', ($nm.ToCharArray() | ForEach-Object { [int]$_ })) }
  }
}
