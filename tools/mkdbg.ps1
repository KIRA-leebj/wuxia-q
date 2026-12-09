$src = [IO.File]::ReadAllText('C:\Users\leebj\Documents\Claude\wuxia-q\server\server2.ps1')
$old = '$st.zwG | Add-Member -NotePropertyName $k -NotePropertyValue ([string]$pick.tid) -Force'
$new = 'Write-Host ("DBG k=[" + $k + "] t=" + $(if ($null -eq $k) { "null" } else { $k.GetType().Name }) + " i=[" + $i + "] st=" + $st.GetType().Name); $st.zwG | Add-Member -NotePropertyName $k -NotePropertyValue ([string]$pick.tid) -Force'
if ($src.IndexOf($old) -lt 0) { throw 'anchor not found' }
$src = $src.Replace($old, $new)
[IO.File]::WriteAllText('C:\Users\leebj\Documents\Claude\wuxia-q\tools\srv_dbg.ps1', $src, (New-Object System.Text.UTF8Encoding($false)))
'ok'
