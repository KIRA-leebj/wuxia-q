$s = Get-Content 'C:\Users\leebj\Documents\Claude\wuxia-q\server\state.json' -Raw | ConvertFrom-Json
'keys: ' + ($s.PSObject.Properties.Name -join ', ')
'items: ' + (($s.items.PSObject.Properties | ForEach-Object { $_.Name + '=' + $_.Value }) -join ' ')
'gems count: ' + @($s.gems.PSObject.Properties).Count
'souls: ' + (($s.souls.PSObject.Properties | ForEach-Object { $_.Name + '=' + $_.Value }) -join ' ')
