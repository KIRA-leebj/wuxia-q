$p = 'C:\Users\leebj\Documents\Claude\wuxia-q\server\server2.ps1'
$s = [IO.File]::ReadAllText($p, [Text.Encoding]::ASCII)
$s = $s.Replace("`r`n", "`n")
function Rep([string]$txt, [string]$old, [string]$new, [int]$expect) {
  $old = $old.Replace("`r`n", "`n")
  $new = $new.Replace("`r`n", "`n")
  $n = ([regex]::Matches($txt, [regex]::Escape($old))).Count
  if ($n -ne $expect) { Write-Host ("MISMATCH($n/$expect): " + $old.Substring(0, [Math]::Min(70, $old.Length))) }
  if ($n -gt 0) { return $txt.Replace($old, $new) }
  return $txt
}

# 1. helper H-ZwJ before H-SummitJ
$o = @'
  function H-SummitJ($st) {
'@
$n = @'
  function H-ZwJ($st) {
    # zhuwei (seven-star helper) positions: the client treats slots[] length as "opened count",
    # everything past it is locked. All 8 are open on this server.
    $cnt = 8
    if ($st.PSObject.Properties.Name -contains 'zw' -and $st.zw) { $cnt = [int]$st.zw }
    if ($cnt -lt 1) { $cnt = 1 }
    $parts = @()
    for ($i = 0; $i -lt $cnt; $i++) {
      $h = ''
      if ($st.PSObject.Properties.Name -contains 'zwH' -and $st.zwH) {
        $k = [string]$i
        if ($st.zwH.PSObject.Properties.Name -contains $k) { $h = [string]$st.zwH.$k }
      }
      if ($h) { $parts += ('{"hid":"' + $h + '"}') } else { $parts += '{}' }
    }
    return '{"slots":[' + ($parts -join ',') + '],"positions":[],"saved_slots":[]}'
  }

  function H-SummitJ($st) {
'@
$s = Rep $s $o $n 1

# 2. gamedata zhuwei
$s = Rep $s @'
,"zhuwei":{"slots":[],"positions":[],"saved_slots":[]}
'@ @'
,"zhuwei":' + (H-ZwJ $st) + '
'@ 1

# 3. zhuwei rpc handlers before rpcSetSlots2
$o = @'
      if ($type -eq 368 -and $json -match '"slots2"') {
'@
$n = @'
      if ($type -eq 178 -and $json -match '"index"') {
        # rpcBuyZhuweiSlot {index}: extend the opened slot list
        $st = H-Load
        $idx = 0
        try { $rq = $json | ConvertFrom-Json; if (H-Has $rq 'index') { $idx = [int]$rq.index + 1 } } catch {}
        $cur = 8
        if ($st.PSObject.Properties.Name -contains 'zw' -and $st.zw) { $cur = [int]$st.zw }
        if ($idx -gt $cur) { $cur = $idx }
        $st | Add-Member -NotePropertyName zw -NotePropertyValue $cur -Force
        H-Save $st
        $resp = '{"success":true,"chief":' + (H-Chief $st) + ',"zhuwei":' + (H-ZwJ $st) + ',"heroes":[],"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        H-Log "buy zhuwei slot -> $idx open=$cur"
      }
      if ($type -eq 177) {
        # rpcResetZhuweiHeroSlot: nothing to reset (all open), just acknowledge with the model
        $st = H-Load
        $resp = '{"success":true,"chief":' + (H-Chief $st) + ',"zhuwei":' + (H-ZwJ $st) + ',"heroes":[],"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
      }
      if ($type -eq 179 -and $json -match '"index"') {
        # remove zhuwei hero at index
        $st = H-Load
        try {
          $rq = $json | ConvertFrom-Json; $i9 = [string]([int]$rq.index)
          if ($st.PSObject.Properties.Name -contains 'zwH' -and $st.zwH) { $st.zwH.PSObject.Properties.Remove($i9) }
        } catch {}
        H-Save $st
        $resp = '{"success":true,"zhuwei":' + (H-ZwJ $st) + ',"heroes":[],"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        H-Log "remove zhuwei hero index=$i9"
      }
      if ($type -eq 180 -and $json -match '"index"') {
        # set zhuwei hero at index
        $st = H-Load
        $hj9 = ''
        try {
          $rq = $json | ConvertFrom-Json; $i9 = [string]([int]$rq.index)
          $h9 = ''
          if (H-Has $rq 'hid') { $h9 = [string]$rq.hid }
          if (-not ($st.PSObject.Properties.Name -contains 'zwH') -or -not $st.zwH) { $st | Add-Member -NotePropertyName zwH -NotePropertyValue ([pscustomobject]@{}) -Force }
          $st.zwH | Add-Member -NotePropertyName $i9 -NotePropertyValue $h9 -Force
          if ($h9) { $hj9 = H-HeroAny $st $h9 }
        } catch {}
        H-Save $st
        $hv = '[]'; if ($hj9) { $hv = '[' + $hj9 + ']' }
        $resp = '{"success":true,"zhuwei":' + (H-ZwJ $st) + ',"heroes":' + $hv + ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        H-Log "set zhuwei hero index=$i9 hid=$h9"
      }
      if ($type -eq 368 -and $json -match '"slots2"') {
'@
$s = Rep $s $o $n 1

$s = $s.Replace("`n", "`r`n")
[IO.File]::WriteAllText($p, $s, [Text.Encoding]::ASCII)
$e = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($p, [ref]$null, [ref]$e)
"parse errors: $($e.Count)"
