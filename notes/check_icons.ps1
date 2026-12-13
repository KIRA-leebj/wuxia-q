$have = @{}
Get-Content notes/icon_have.txt | ForEach-Object { $have[$_.Trim()] = 1 }
$cfg = @{}
Get-Content decomp/cfg/skills.txt | ForEach-Object {
  if ($_ -match '^([^\t]+)\t(.*)$') { $cfg[$Matches[1]] = $Matches[2] }
}
$j = Get-Content server/state.z8.json -Raw | ConvertFrom-Json
$miss = @()
foreach ($t in ($j.skills.tid | Sort-Object -Unique)) {
  $row = $cfg[$t]
  $aid = $t
  if ($row -and $row -match '"assetId":"([^"]*)"') { $aid = $Matches[1] }
  if (-not $have.ContainsKey($aid)) { $miss += "$t->$aid" }
}
"missing by assetId: " + $miss.Count
$miss -join " "
