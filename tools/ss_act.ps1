$ErrorActionPreference = 'Stop'
$f = 'C:\Users\leebj\Documents\Claude\wuxia-q\server\server2.ps1'
$t = [IO.File]::ReadAllText($f)
$t = $t -replace "`r`n", "`n"
function Rep($old, $new) {
  $n = ([regex]::Matches($script:t, [regex]::Escape($old))).Count
  if ($n -ne 1) { Write-Host "MISMATCH($n): $old"; return }
  $script:t = $script:t.Replace($old, $new)
  Write-Host "ok: $($old.Substring(0, [Math]::Min(50, $old.Length)))"
}
$o1 = @'
              if ($itemId -eq 'ID1315' -and $i -lt 4) { $at[$i] = H-StoneRoll $sub $null }
              elseif ($itemId -eq 'ID1316' -and $i -ge 4) { $at[$i] = H-StoneRoll $sub $null }
              elseif ($itemId -eq 'ID1317') { $at[$i] = H-StoneRoll $sub $at[$i].t }
'@
$n1 = @'
              # freshly re-rolled attributes come out inactive about one time in three; ID1319 activates them
              $oldA = 1; if ($at[$i] -and ($at[$i].PSObject.Properties.Name -contains 'a')) { $oldA = [int]$at[$i].a }
              if ($itemId -eq 'ID1315' -and $i -lt 4) { $at[$i] = H-StoneRoll $sub $null; if ($rng.Next(100) -lt 35) { $at[$i] | Add-Member -NotePropertyName a -NotePropertyValue 0 -Force } }
              elseif ($itemId -eq 'ID1316' -and $i -ge 4) { $at[$i] = H-StoneRoll $sub $null; if ($rng.Next(100) -lt 35) { $at[$i] | Add-Member -NotePropertyName a -NotePropertyValue 0 -Force } }
              elseif ($itemId -eq 'ID1317') { $at[$i] = H-StoneRoll $sub $at[$i].t; if ($oldA -eq 0) { $at[$i] | Add-Member -NotePropertyName a -NotePropertyValue 0 -Force } }
'@
Rep ($o1 -replace "`r`n", "`n").TrimEnd("`n") ($n1 -replace "`r`n", "`n").TrimEnd("`n")
$t = $t -replace "`n", "`r`n"
[IO.File]::WriteAllText($f, $t, (New-Object Text.UTF8Encoding($false)))
$errs = $null; $tok = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($f, [ref]$tok, [ref]$errs)
Write-Host "parse errors: $($errs.Count)"
