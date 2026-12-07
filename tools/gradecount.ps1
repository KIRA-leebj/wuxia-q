$cnt = @{}
foreach ($ln in (Get-Content 'C:\Users\leebj\Documents\Claude\wuxia-q\decomp\cfg\heroes.txt' -Encoding UTF8)) {
  $j = ($ln -split "`t", 2)[1] | ConvertFrom-Json
  $key = '{0}|asset={1}' -f [string]$j.grade, $j.hasAsset
  if ($cnt.ContainsKey($key)) { $cnt[$key]++ } else { $cnt[$key] = 1 }
}
$cnt.GetEnumerator() | Sort-Object Name | ForEach-Object { $_.Name + ' => ' + $_.Value }
