$o = Get-Content 'C:\Users\leebj\Documents\Claude\wuxia-q\server\state.z8.json' -Raw | ConvertFrom-Json
$o | Add-Member -NotePropertyName zwA -NotePropertyValue ([pscustomobject]@{}) -Force
$o | Add-Member -NotePropertyName zwG -NotePropertyValue ([pscustomobject]@{}) -Force
$i = 0
$k = [string][int]$i
$row = [pscustomobject]@{ tid = 'ZW001'; attr = 'hp'; grade = 'A'; increase = 0.1; addMax = 100 }
try { $o.zwA | Add-Member -NotePropertyName $k -NotePropertyValue $row -Force; 'zwA ok' } catch { 'zwA fail: ' + $_.Exception.Message }
try { $o.zwG | Add-Member -NotePropertyName $k -NotePropertyValue ([string]'HZS901') -Force; 'zwG ok' } catch { 'zwG fail: ' + $_.Exception.Message }
'props: ' + (($o.zwG.PSObject.Properties | ForEach-Object { $_.Name }) -join ',')
