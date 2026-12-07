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

# 1. hero json: real tpLevel
$o = @'
    # hero id must be the tid string: the client puts hero.id into the slots array (set-slots, combat result)
'@
$n = @'
    # hero id must be the tid string: the client puts hero.id into the slots array (set-slots, combat result)
    $tp0 = 0
    if ($script:cur) { try { $tpo = H-BagObj $script:cur 'htp' $tid; if ($tpo) { $tp0 = [int]$tpo } } catch {} }
'@
$s = Rep $s $o $n 1
$o = @'
"tpLevel":0,"star":1,
'@
$n = @'
"tpLevel":' + $tp0 + ',"star":1,
'@
$s = Rep $s $o $n 1

# 2. souls breakthrough
$o = @'
        if (-not $hc -or -not $hasArt -or ($owned -contains $htid) -or $have -lt [int]$hc.hireSouls) {
'@
$n = @'
        if ($hc -and ($owned -contains $htid)) {
          # breakthrough (tp): tpSouls + tpAddSouls * tpLevel souls bring the hero one tp level up
          $tpv = H-BagObj $st 'htp' $htid; $tp = 0; if ($tpv) { $tp = [int]$tpv }
          $cap = 10; if ($hc.PSObject.Properties.Name -contains 'tpCap' -and $hc.tpCap) { $cap = [int]$hc.tpCap }
          $costS = [int]$hc.tpSouls + [int]$hc.tpAddSouls * $tp
          if ($tp -ge $cap) {
            $resp = '{"success":true,"isMax":true' + $tail
            H-Log "tp $htid already max ($tp)"
          } elseif ($have -lt $costS) {
            $resp = '{"success":true,"soulNotEnough":true' + $tail
            H-Log "tp $htid refused souls=$have cost=$costS"
          } else {
            H-BagSet $st.souls $htid ($have - $costS)
            H-BagPut $st 'htp' $htid ($tp + 1)
            H-Save $st
            $soulJ = '{"tid":"' + $htid + '","count":' + (H-BagGet $st.souls $htid) + '}'
            $hj = H-HeroAny $st $htid
            $resp = '{"success":true,"hero":' + $hj + ',"heroes":[' + $hj + '],"soul":' + $soulJ + $tail
            H-Log "tp $htid level $tp -> $($tp + 1) soulsLeft=$(H-BagGet $st.souls $htid)"
          }
        } elseif (-not $hc -or -not $hasArt -or ($owned -contains $htid) -or $have -lt [int]$hc.hireSouls) {
'@
$s = Rep $s $o $n 1

# 3. soul stone list may be an array
$o = @'
        if ($rq.list) { $oid = [string]$rq.list.oid; $itemId = [string]$rq.list.itemId }
'@
$n = @'
        $i2 = 0
        if ($rq.list) {
          if ($rq.list -is [array]) {
            if ($rq.list.Count -ge 1) { $oid = [string]$rq.list[0] }
            if ($rq.list.Count -ge 2) { $i2 = [int]$rq.list[1] }
          } else {
            if (H-Has $rq.list 'oid') { $oid = [string]$rq.list.oid }
            if (H-Has $rq.list 'itemId') { $itemId = [string]$rq.list.itemId }
            if (H-Has $rq.list 'i') { $i2 = [int]$rq.list.i }
          }
        }
'@
$s = Rep $s $o $n 1

# 4. soul stone activate
$o = @'
        } elseif ($type -eq 94) {
          $resp = '{"success":true,"isActivated":true,"soulStone":' + (H-StoneJ $s) + $tail
          H-Log "soulstone activate oid=$oid (already active)"
'@
$n = @'
        } elseif ($type -eq 94) {
          $at9 = @($s.at); $pos = $i2 - 1; if ($pos -lt 0) { $pos = 0 }
          if ($pos -ge $at9.Count) {
            $resp = '{"success":false' + $tail
            H-Log "soulstone activate oid=$oid refused (bad index $i2)"
          } else {
            $a9 = $at9[$pos]
            $act9 = $true
            if ($a9.PSObject.Properties.Name -contains 'a') { $act9 = ([int]$a9.a -ne 0) }
            if ($act9) {
              $resp = '{"success":true,"isActivated":true,"soulStone":' + (H-StoneJ $s) + $tail
              H-Log "soulstone activate oid=$oid i=$i2 (already active)"
            } elseif ((H-BagGet $st.items 'ID1319') -le 0) {
              $resp = '{"success":false,"itemNotEnough":true' + $tail
              H-Log "soulstone activate oid=$oid i=$i2 refused (no ID1319)"
            } else {
              $a9 | Add-Member -NotePropertyName a -NotePropertyValue 1 -Force
              $s.at = $at9
              H-Save $st
              $extra9 = ''
              if ($s.hid) { $hj9 = H-HeroAny $st $s.hid; if ($hj9) { $extra9 = ',"hero":' + $hj9 + ',"heroes":[' + $hj9 + ']' } }
              $itJ9 = '{"tid":"ID1319","count":' + (H-BagGet $st.items 'ID1319') + '}'
              $resp = '{"success":true,"isActivated":false,"soulStone":' + (H-StoneJ $s) + $extra9 + ',"item":' + $itJ9 + ',"itemTid":"ID1319"' + $tail
              H-Log "soulstone activate oid=$oid i=$i2 ok"
            }
          }
'@
$s = Rep $s $o $n 1

# 5. soul stone json activation flag
$o = @'
      $ap += '{"attrTid":"' + $a.t + '","attrName":"' + $r.attrName + '","attrType":"' + $r.attrType + '","attrValue":' + ([double]$a.v).ToString([Globalization.CultureInfo]::InvariantCulture) + ',"activation":true}'
'@
$n = @'
      $act = 'true'; if ($a.PSObject.Properties.Name -contains 'a' -and [int]$a.a -eq 0) { $act = 'false' }
      $ap += '{"attrTid":"' + $a.t + '","attrName":"' + $r.attrName + '","attrType":"' + $r.attrType + '","attrValue":' + ([double]$a.v).ToString([Globalization.CultureInfo]::InvariantCulture) + ',"activation":' + $act + '}'
'@
$s = Rep $s $o $n 1

# 6. fixed stock extras
$o = @'
$fixed = @{ 'ID775' = 9999; 'ID774' = 9999; 'ID215' = 999; 'ID1315' = 999; 'ID081' = 999; 'ID016' = 999; 'ID017' = 999; 'ID254' = 999 }
'@
$n = @'
$fixed = @{ 'ID775' = 9999; 'ID774' = 9999; 'ID215' = 999; 'ID1315' = 999; 'ID081' = 999; 'ID016' = 999; 'ID017' = 999; 'ID254' = 999; 'ID005' = 999; 'ID006' = 999; 'ID009' = 999; 'ID098' = 999; 'ID099' = 999; 'ID100' = 999; 'ID1319' = 999 }
'@
$s = Rep $s $o $n 1

# 7. wire 112 -> rpcSetSlots2 (368)
$o = @'
        59 { if ($rawJson -match '"swap"') { $type = 315 } }       # else 59 = rpcTakeOffEquip
'@
$n = @'
        59 { if ($rawJson -match '"swap"') { $type = 315 } }       # else 59 = rpcTakeOffEquip
        112 { $type = 368 }                                    # rpcSetSlots2 (368 & 0xFF)
'@
$s = Rep $s $o $n 1

# 8. rpcSetSlots2 handler
$o = @'
      if ($type -eq 57 -and $json -match '"fid"') {
'@
$n = @'
      if ($type -eq 368 -and $json -match '"slots2"') {
        # rpcSetSlots2 {slots2:[hid|null,...]}: the second line-up
        $st = H-Load
        $arr = @()
        try { $rq = $json | ConvertFrom-Json; foreach ($x in @($rq.slots2)) { if ($x) { $arr += [string]$x } else { $arr += $null } } } catch {}
        $st | Add-Member -NotePropertyName slots2 -NotePropertyValue @($arr) -Force
        H-Save $st
        $p2 = @(); foreach ($x in $arr) { if ($x) { $p2 += ('"' + $x + '"') } else { $p2 += 'null' } }
        $hl2 = @(); foreach ($x in $arr) { if ($x) { $hj2 = H-HeroAny $st $x; if ($hj2) { $hl2 += $hj2 } } }
        $resp = '{"success":true,"slots2":[' + ($p2 -join ',') + '],"heroes":[' + ($hl2 -join ',') + '],"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        H-Log "set slots2 -> $($p2 -join ',')"
      }
      if ($type -eq 57 -and $json -match '"fid"') {
'@
$s = Rep $s $o $n 1

# 9. gamedata slots2
$s = Rep $s @'
$heroesJ = '[]'; $slotsJ = ''
'@ @'
$heroesJ = '[]'; $slotsJ = ''; $slots2J = ''
'@ 1
$o = @'
          $slotsJ = ',"slots":' + (H-SlotsJ (H-Slots $st))
'@
$n = @'
          $slotsJ = ',"slots":' + (H-SlotsJ (H-Slots $st))
          if ($st.PSObject.Properties.Name -contains 'slots2' -and $st.slots2) { $slots2J = ',"slots2":' + (H-SlotsJ @($st.slots2)) }
'@
$s = Rep $s $o $n 1
$s = Rep $s @'
+ $heroesJ + $slotsJ + ',"items":'
'@ @'
+ $heroesJ + $slotsJ + $slots2J + ',"items":'
'@ 1

# 10. koujue client sends index
$s = Rep $s @'
if (H-Has $rq 'slot') { $slot = [int]$rq.slot }
'@ @'
if (H-Has $rq 'slot') { $slot = [int]$rq.slot } elseif (H-Has $rq 'index') { $slot = [int]$rq.index }
'@ 2

$s = $s.Replace("`n", "`r`n")
[IO.File]::WriteAllText($p, $s, [Text.Encoding]::ASCII)
$e = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($p, [ref]$null, [ref]$e)
"parse errors: $($e.Count)"
