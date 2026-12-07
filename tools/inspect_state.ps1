$s = Get-Content 'C:\Users\leebj\Documents\Claude\wuxia-q\server\state.json' -Raw -Encoding UTF8 | ConvertFrom-Json
'keys: ' + ($s.PSObject.Properties.Name -join ', ')
'---hero=' + $s.hero
'---xheroes count=' + @($s.xheroes).Count
'---xheroes: ' + (@($s.xheroes) -join ',')
'---slots=' + ($s.slots -join ',')
'---hlv count=' + @($s.hlv.PSObject.Properties).Count
'---equips count=' + @($s.equips).Count
'---equip[0]: ' + ($s.equips[0] | ConvertTo-Json -Depth 5 -Compress)
