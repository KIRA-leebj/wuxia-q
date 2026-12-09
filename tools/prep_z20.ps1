$p = Join-Path (Split-Path -Parent $PSScriptRoot) 'server\state.z20.json'
$s = Get-Content $p -Raw | ConvertFrom-Json
$s.bg.HA344 | Add-Member -NotePropertyName stage -NotePropertyValue 2 -Force
$s.bg.HA344 | Add-Member -NotePropertyName level -NotePropertyValue 20 -Force
$s.bg.HA344 | Add-Member -NotePropertyName exp -NotePropertyValue 0 -Force
($s.items | Add-Member -NotePropertyName ID099 -NotePropertyValue 999 -Force)
($s.items | Add-Member -NotePropertyName ID100 -NotePropertyValue 999 -Force)
($s.items | Add-Member -NotePropertyName ID097 -NotePropertyValue 999 -Force)
(ConvertTo-Json -InputObject $s -Depth 6 -Compress) | Set-Content -Path $p -Encoding ascii
"prepared: " + ($s.bg.HA344 | ConvertTo-Json -Compress)
