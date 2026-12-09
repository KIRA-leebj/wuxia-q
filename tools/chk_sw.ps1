$s = Get-Content server/state.json -Raw | ConvertFrom-Json
'zone1 level=' + $s.level + ' hero=' + $s.hero + ' shengwang=' + $s.shengwang + ' nm=' + $s.nm + ' awn=' + $s.awn + ' als=' + $s.als + ' adw=' + $s.adw + ' adl=' + $s.adl
$a = Get-Content server/arena.json -Raw | ConvertFrom-Json
$a.npcs | Select-Object -First 3 | ForEach-Object { 'npc ' + $_.id + ' ' + $_.name + ' sc=' + $_.sc + ' rank=' + $_.rank }
Get-ChildItem server/state.z*.json | ForEach-Object { $z = Get-Content $_.FullName -Raw | ConvertFrom-Json; $_.Name + ' shengwang=' + $z.shengwang + ' level=' + $z.level }
