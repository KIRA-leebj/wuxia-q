$cfgSkills = @()
Get-Content decomp/cfg/skills.txt | ForEach-Object { if ($_ -match '^([^\t]+)\t') { $cfgSkills += $Matches[1] } }
$playerRefs = @{}
foreach ($f in (Get-ChildItem decomp/cfg/*.txt | Where-Object { $_.Name -notin @('skills.txt','enemies.txt') })) {
  $txt = Get-Content $f.FullName -Raw
  foreach ($m in [regex]::Matches($txt, 'S[A-Z][0-9]{3}')) { $playerRefs[$m.Value] = 1 }
}
$enemyOnly = @()
foreach ($t in $cfgSkills) {
  if (-not $playerRefs.ContainsKey($t)) { $enemyOnly += $t }
}
"cfg skills: " + $cfgSkills.Count
"not referenced outside skills/enemies: " + $enemyOnly.Count
$enemyOnly -join " "
