$ErrorActionPreference = 'Stop'
$f = 'C:\Users\leebj\Documents\Claude\wuxia-q\server\server2.ps1'
$raw = [IO.File]::ReadAllText($f)
$lines = New-Object System.Collections.Generic.List[string]
foreach ($l in ($raw -replace "`r`n", "`n").Split("`n")) { $lines.Add($l) }

function IdxOf([string]$s, [int]$from) {
  for ($i = $from; $i -lt $lines.Count; $i++) { if ($lines[$i].TrimEnd() -eq $s) { return $i } }
  throw "anchor not found: $s"
}
function IdxPrefix([string]$s, [int]$from) {
  for ($i = $from; $i -lt $lines.Count; $i++) { if ($lines[$i].StartsWith($s)) { return $i } }
  throw "prefix anchor not found: $s"
}
function Splice([int]$a, [int]$b, [string]$text) {
  $new = @()
  foreach ($l in ($text -replace "`r`n", "`n").Split("`n")) { $new += $l }
  if ($new.Count -gt 0 -and $new[$new.Count - 1] -eq '') { $new = $new[0..($new.Count - 2)] }
  $lines.RemoveRange($a, $b - $a)
  $lines.InsertRange($a, [string[]]$new)
}

# 1) H-Chief: currencies pinned, whatever the save says (arena rewards must not move them)
$c0 = IdxOf '  function H-Chief($st) {' 0
$i = IdxPrefix '    return ''{"id":"10001"' $c0
$p1 = $lines[$i].IndexOf('"coins":')
$p2 = $lines[$i].IndexOf('"vipLevel":')
if ($p1 -lt 0 -or $p2 -lt $p1) { throw 'H-Chief anchors not found' }
$lines[$i] = $lines[$i].Substring(0, $p1) + '"coins":1000000000,"gold":10000000,"credits":10000000,' + $lines[$i].Substring($p2)

# 2) H-RivalJ: vipLevel + arenaLastRank so a rank row formats (arenaLastRank nil = Lua arithmetic error)
$a = IdxOf '  function H-RivalJ($r) {' 0
$b = IdxOf '  function H-RivalsEnsure($st) {' $a
Splice $a $b @'
  function H-RivalJ($r, $pos = 0) {
    # main_hero_awaked must be a BOOLEAN false: 0 is truthy in Lua and would send the client looking
    # for the "awakened" hero asset (awake_hero cfg), which has no entry for an ordinary hero.
    # The detail panel is FormationInfoView (playerData.slots / formation.tid at TOP level,
    # win/lose/draw/heimaNum/totalValue for the win rate); the rank row additionally reads
    # vipLevel, arenaExp, arenaLevel and arenaLastRank (nil arenaLastRank = "arithmetic on a nil value").
    # $pos = the 1-based board position (see H-ArenaBoard); without it the stored sort key is shown.
    $rkv = [int]$r.rank; if ([int]$pos -gt 0) { $rkv = [int]$pos }
    return '{"id":"' + $r.id + '","name":"' + $r.name + '","mainHero":"' + $r.mainHero + '","main_hero_awaked":false,"vipLevel":9,"arenaLevel":' + [int]$r.arenaLevel + ',"arenaExp":0,"rank":' + $rkv + ',"arenaRank":' + $rkv + ',"arenaLastRank":' + $rkv + ',"level":' + [int]$r.level + ',"score":' + [int]([Math]::Max(100, 3000 - 40 * $rkv)) + ',"win":300,"lose":0,"draw":0,"heimaNum":0,"totalValue":999999,"chief":{"id":"' + $r.id + '","name":"' + $r.name + '","zone":1,' + '"level":' + [int]$r.level + '},"slots":["' + $r.mainHero + '",null,null,null,null,null,null],"formation":{"tid":"FA000","level":1,"slots":["' + $r.mainHero + '",null,null,null,null,null,null]}}'
  }
'@

# 3) H-ArenaJ2: real collected/redeemable state, plus the board / replay helpers
$a = IdxOf '  # arena block: rank / score kept on the save (rk / sw)' 0
$b = IdxOf '  # ---- raid ("fuben huodong") subsystem ----' $a
Splice $a $b @'
  # arena board: the rivals keep their stored order (rank = sort key only) and we sit at our own
  # 0-based rank "rk"; every row gets a unique 1-based position. A save without "rk" starts at the
  # bottom so there is something to climb.
  function H-ArenaBoard($st) {
    $rv = H-RivalsEnsure $st
    $rvS = @($rv | Sort-Object { [int]$_.rank })
    $me = $rvS.Count + 1
    if (H-Has $st 'rk') { $me = [int]$st.rk + 1 }
    if ($me -lt 1) { $me = 1 }
    if ($me -gt ($rvS.Count + 1)) { $me = $rvS.Count + 1 }
    $rows = @(); $bi = 0
    foreach ($r in $rvS) { $bi++; $p = $bi; if ($bi -ge $me) { $p = $bi + 1 }; $rows += [pscustomobject]@{ r = $r; pos = $p } }
    return [pscustomobject]@{ me = $me; rows = $rows }
  }
  # arena block sent with every arena reply
  function H-ArenaJ2($st) {
    $bd = H-ArenaBoard $st
    $rk = [int]$bd.me - 1
    $hrk = $rk; if ((H-Has $st 'hrk') -and ([int]$st.hrk -lt $hrk)) { $hrk = [int]$st.hrk }
    # score is the reputation constant, never the save value (arena fights must not move it)
    $sw = [int64]10000000000
    $win = 0; $lose = 0; $tf = 0
    if (H-Has $st 'awn') { $win = [int]$st.awn }
    if (H-Has $st 'als') { $lose = [int]$st.als }
    if (H-Has $st 'atf') { $tf = [int]$st.atf }
    # collectedBonusTids is read as a MAP: collected[tid] ~= nil means already taken
    $cb = '{}'
    if (H-Has $st 'abon') {
      $cp = @(); foreach ($t in @($st.abon)) { $cp += ('"' + [string]$t + '":true') }
      if ($cp.Count -gt 0) { $cb = '{' + ($cp -join ',') + '}' }
    }
    # globalBonuses is a MAP tid -> how many are left (isBonusGone when <= 0)
    $gp = @()
    foreach ($tbl in @('rankBonus', 'levelBonus')) {
      $row2 = H-CfgRow 'arenaGlobalBonus' $tbl
      if ($row2) {
        foreach ($pp in $row2.PSObject.Properties) {
          $tot = 0; try { $tot = [int]$pp.Value.total_num } catch {}
          if ($tot -lt 1) { $tot = 1 }
          $gp += ('"' + [string]$pp.Name + '":' + $tot)
        }
      }
    }
    $gb = '{' + ($gp -join ',') + '}'
    $lctm = 0; if (H-Has $st 'lct') { $lctm = [int64]$st.lct }
    # highestLevel only gates the level rewards; keep it at the top condition so they are all claimable
    return '{"exp":0,"score":' + $sw + ',"level":1,"rank":' + $rk + ',"times":' + $tf + ',"timesLeft":0,"remainFights":5,"lastUpdateTime":0,"win":' + $win + ',"lose":' + $lose + ',"dailyRank":' + $rk + ',"highestLevel":60,"highestRank":' + $hrk + ',"arenaLevel":1,"collectedBonusTids":' + $cb + ',"globalBonuses":' + $gb + ',"lastCollectDaiyRankTime":' + $lctm + ',"lastCombatTime":0}'
  }
  # one battle report of us vs a rival, as the INNER fragment "heroes":..,"initLifeBar":..,"rounds":..
  # (the caller adds the braces and whatever else its reply needs)
  function H-ArenaReplay($st, $eid) {
    $rv = H-RivalsEnsure $st
    $rival = $null
    foreach ($r in $rv) { if ([string]$r.id -eq [string]$eid) { $rival = $r } }
    if (-not $rival) { $rival = $rv[0] }
    $bt = @()
    foreach ($u in (H-DeployUnits $st)) { if ($u) { $bt += $u } }
    $lvl = 0; if (H-Has $rival 'level') { $lvl = [int]$rival.level }
    foreach ($u in (H-PvpUnits @([string]$rival.mainHero) $lvl)) { if ($u) { $bt += $u } }
    if (@($bt | Where-Object { $_.side -eq 2 }).Count -eq 0) { foreach ($u in (H-PvpUnits @('HA002', 'HB113', 'HC208') $lvl)) { if ($u) { $bt += $u } } }
    $rounds = H-SimBattle $bt
    $hh = H-BattleHeroes $bt
    return ($hh + ',"rounds":' + $rounds)
  }
'@

# 4) 136 rpcGetArenaRivals: board positions; and a new 104 rpcInspecPlayer in front of it
$a = IdxOf '      if ($type -eq 136) {' 0
$b = IdxOf '      if ($type -eq 137) {' $a
Splice $a $b @'
      if ($type -eq 104) {
        # rpcInspecPlayer {zone, id}: PlayerHeroView needs reply.heroes[1] to be a full hero object
        # (same shape the battle replies use), otherwise it shows "no such player".
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $pid2 = ''; if ($rq -and (H-Has $rq 'id')) { $pid2 = [string]$rq.id }
        $hj2 = ''; $nm2 = ''; $lv2 = 1
        $rv2 = H-RivalsEnsure $st
        $rvv = $null
        foreach ($r in $rv2) { if ([string]$r.id -eq $pid2) { $rvv = $r } }
        if ($rvv) {
          $hj2 = H-HeroJ ([string]$rvv.mainHero) 1 ([int]$rvv.level) 0 '[]' @{}
          $nm2 = [string]$rvv.name; $lv2 = [int]$rvv.level
        } else {
          $hj2 = H-HeroAny $st ([string]$st.hero)
          $nm2 = '\u65e0\u540d\u4fa0\u5ba2'; $lv2 = [int]$st.level
        }
        $resp = '{"success":true,"heroes":[' + $hj2 + '],"name":"' + $nm2 + '","level":' + $lv2 + $tail
        H-Log "inspect player $pid2"
      }
      if ($type -eq 136) {
        # rpcGetArenaRivals {top10}: the 10 ranked + 9 normal opponents the arena platform shows
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $bd = H-ArenaBoard $st
        H-Save $st
        $t10j = @(); $norj = @()
        foreach ($x in $bd.rows) {
          if ([string]$x.r.id -like 'RT*') { $t10j += (H-RivalJ $x.r $x.pos) } else { $norj += (H-RivalJ $x.r $x.pos) }
        }
        $resp = '{"success":true,"arena":' + (H-ArenaJ2 $st) + ',"top10":[' + ($t10j -join ',') + '],"rivals":[' + ($norj -join ',') + ']' + $tail
        H-Log "arena rivals: top10=$($t10j.Count) normal=$($norj.Count) me=$($bd.me)"
      }
'@

# 5) 137 rpcArenaCombat: no currency gain, rank climb, a history row
$a = IdxOf '      if ($type -eq 137) {' 0
$b = IdxOf '      if ($type -eq 138) {' $a
Splice $a $b @'
      if ($type -eq 137) {
        # rpcArenaCombat: fight the chosen rival, always win. Currencies are not touched here
        # (the save pins them on load and the replies carry the constants) - only wins/clashes,
        # our rank and the fight log change.
        # The request shape varies: sometimes {enemyId, data}, sometimes only the rival object
        # as "data" (the client echoes back the row we handed it), so accept either.
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $eid = ''
        if ($rq) {
          if (H-Has $rq 'enemyId' -and $rq.enemyId) { $eid = [string]$rq.enemyId }
          elseif (H-Has $rq 'data' -and $rq.data -and (H-Has $rq.data 'id')) { $eid = [string]$rq.data.id }
          elseif (H-Has $rq 'id' -and $rq.id) { $eid = [string]$rq.id }
        }
        $rv = H-RivalsEnsure $st
        $rival = $null
        foreach ($r in $rv) { if ([string]$r.id -eq $eid) { $rival = $r } }
        if (-not $rival) { $rival = $rv[0] }
        $rep = H-ArenaReplay $st ([string]$rival.id)
        $gain = [int](20 + $rng.Next(30))
        $aw = 0; if (H-Has $st 'awn') { $aw = [int]$st.awn }
        H-Prop $st 'awn' ($aw + 1)
        $atf = 0; if (H-Has $st 'atf') { $atf = [int]$st.atf }
        H-Prop $st 'atf' ($atf + 1)
        # beating someone above us takes their place (they and everyone between slide down one)
        $bd = H-ArenaBoard $st
        $oldMe = [int]$bd.me; $newMe = $oldMe
        foreach ($x in $bd.rows) { if (([string]$x.r.id -eq [string]$rival.id) -and ([int]$x.pos -lt $oldMe)) { $newMe = [int]$x.pos } }
        H-Prop $st 'rk' ($newMe - 1)
        $hr = $newMe - 1; if ((H-Has $st 'hrk') -and ([int]$st.hrk -lt $hr)) { $hr = [int]$st.hrk }
        H-Prop $st 'hrk' $hr
        # fight log row: ArenaHistoryNode reads type / time / opponentId / playerInfo.{name,level} /
        # context.{lost,arenaExp,arenaScore,arenaLevel}
        $fr = '{"type":"arena","time":' + $now + ',"opponentId":"' + [string]$rival.id + '","playerInfo":{"id":"' + [string]$rival.id + '","name":"' + [string]$rival.name + '","level":' + [int]$rival.level + ',"mainHero":"' + [string]$rival.mainHero + '"},"context":{"lost":false,"arenaExp":0,"arenaScore":' + $gain + ',"arenaLevel":0}}'
        $af = @(); if (H-Has $st 'af') { $af = @($st.af) }
        $af = @($fr) + $af
        if ($af.Count -gt 20) { $af = $af[0..19] }
        H-Prop $st 'af' $af
        H-Save $st
        # The client rebuilds the arena platform from this reply (replaceRival reads top10 + rivals),
        # so hand both lists back or the view is left with nil slots on return.
        $bd2 = H-ArenaBoard $st
        $t10j2 = @(); $norj2 = @()
        foreach ($x in $bd2.rows) {
          if ([string]$x.r.id -like 'RT*') { $t10j2 += (H-RivalJ $x.r $x.pos) } else { $norj2 += (H-RivalJ $x.r $x.pos) }
        }
        $resp = '{"success":true,"win":1,"arenaScoreAward":' + $gain + ',"arena":' + (H-ArenaJ2 $st) + ',"top10":[' + ($t10j2 -join ',') + '],"rivals":[' + ($norj2 -join ',') + '],"enemyName":"",' + $rep + ',"chief":' + (H-Chief $st) + ',"chiefBonus":{"coins":0,"exp":0},"neiliHeroes":[[],[]],"bonus":[],"str_bonus":[],"teaching":[],"combatNum":1' + $tail
        H-Log "arena combat vs $eid ($($rival.mainHero)) win rank $oldMe -> $newMe score+$gain"
      }
'@

# 6) 138 rpcGetArenaList: one row per position, self inserted at its own place
$a = IdxOf '      if ($type -eq 138) {' 0
$b = IdxOf '      if ($type -eq 139) {' $a
Splice $a $b @'
      if ($type -eq 138) {
        # rpcGetArenaList {page}: one row per position with us inserted at our own place, so no two
        # rows share a number and the row views get every field they format (arenaRank / arenaExp /
        # arenaLevel / vipLevel / arenaLastRank).
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $bd = H-ArenaBoard $st
        $me = [int]$bd.me
        $selfRow = '{"arenaRank":' + $me + ',"rank":' + $me + ',"name":"\u65e0\u540d\u4fa0\u5ba2","mainHero":"' + [string]$st.hero + '","main_hero_awaked":false,"vipLevel":26,"arenaLevel":1,"arenaExp":0,"arenaLastRank":' + $me + ',"score":10000000000,"id":"ME","level":' + [int]$st.heroLevel + ',"isSelf":true}'
        $rows = @(); $done = $false
        foreach ($x in $bd.rows) {
          if (-not $done -and [int]$x.pos -gt $me) { $rows += $selfRow; $done = $true }
          $rows += (H-RivalJ $x.r $x.pos)
        }
        if (-not $done) { $rows += $selfRow }
        $resp = '{"success":true,"arenaRank":' + $me + ',"players":[' + ($rows -join ',') + '],"pageCount":1,"currentPage":0,"totalPage":1,"arena":' + (H-ArenaJ2 $st) + $tail
        H-Log "arena list: $($rows.Count) rows me=$me"
      }
'@

# 7) 141 rpcGetArenaHistory: the callback stores reply.fights / reply.rivals
$a = IdxOf '      if ($type -eq 141) {' 0
$b = IdxOf '      if ($type -eq 172) {' $a
Splice $a $b @'
      if ($type -eq 141) {
        # rpcGetArenaHistory: the callback writes reply.fights into md.arenaFights and reply.rivals
        # into md.arenaRivals - it never reads a "history" key. The newest row also carries a
        # replayData so its review button has something to play.
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $list = @(); if (H-Has $st 'af') { $list = @($st.af) }
        $outF = @(); $fi = 0
        foreach ($row7 in $list) {
          $s7 = [string]$row7
          if ($fi -eq 0 -and $s7 -match '"opponentId":"([^"]+)"' -and $s7.EndsWith('}')) {
            $rep7 = H-ArenaReplay $st $Matches[1]
            $s7 = $s7.Substring(0, $s7.Length - 1) + ',"replayData":{' + $rep7 + ',"win":1,"enemyName":"","chiefBonus":{"coins":0,"exp":0},"neiliHeroes":[[],[]],"bonus":[],"str_bonus":[],"teaching":[],"combatNum":1}}'
          }
          $outF += $s7; $fi++
        }
        $resp = '{"success":true,"fights":[' + ($outF -join ',') + '],"rivals":[],"arena":' + (H-ArenaJ2 $st) + $tail
        H-Log "arena history rows=$($list.Count)"
      }
'@

# 8) 173 rpcViewAranaCombat: hand back a real replayData
$a = IdxOf '      if ($type -eq 173) {' 0
$b = IdxOf '      if ($type -eq 174 -or $type -eq 175) {' $a
Splice $a $b @'
      if ($type -eq 173) {
        # rpcViewAranaCombat {playerId, zone}: the "view report" button on a rank row opens
        # CombatScene with reply.replayData, so return a real report instead of success:false.
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq3 = $null; try { $rq3 = $json | ConvertFrom-Json } catch {}
        $pid3 = ''; if ($rq3 -and (H-Has $rq3 'playerId')) { $pid3 = [string]$rq3.playerId }
        if (-not $pid3) { $pid3 = 'ME' }
        $rep3 = H-ArenaReplay $st $pid3
        $resp = '{"success":true,"replayData":{' + $rep3 + ',"win":1,"enemyName":"","chiefBonus":{"coins":0,"exp":0},"neiliHeroes":[[],[]],"bonus":[],"str_bonus":[],"teaching":[],"combatNum":1}' + $tail
        H-Log "arena replay $pid3"
      }
'@

# 9) 174 / 175: real rewards from the cfg, collected state persisted, no currency inflation
$a = IdxOf '      if ($type -eq 174 -or $type -eq 175) {' 0
$b = IdxOf '      if ($type -eq 76) {' $a
Splice $a $b @'
      if ($type -eq 174 -or $type -eq 175) {
        # rpcRedeemDailyRankBonus / rpcRedeemArenaGlobalBonus: grant what the cfg table says so the
        # popup matches the reward panel, then remember it (lct = last claim time, abon = claimed
        # global tids) so a claimed bonus shows as collected.
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $bon = @()
        if ($type -eq 174) {
          $rank = [int](H-ArenaBoard $st).me
          $row4 = $null
          for ($bi2 = 1; $bi2 -le 400; $bi2++) {
            $k4 = 'ARB' + $bi2.ToString('D5')
            $c4 = H-CfgRow 'arbonusDict' $k4
            if (-not $c4) { break }
            $rs = [int]$c4.rs; $re = [int]$c4.re
            if ($rank -ge $rs -and $rank -le $re) { $row4 = $c4; break }
          }
          if ($row4) {
            foreach ($it in @($row4.items)) {
              foreach ($g in @(H-Grant $st ([string]$it.tid) ([int64]$it.num))) { if ($g) { $bon += ('{' + $g + '}') } }
            }
          }
          H-Prop $st 'lct' ([int64]$now)
          H-Log "arena daily rank bonus rank=$rank granted=$($bon.Count)"
        } else {
          $tid4 = ''
          $rq4 = $null; try { $rq4 = $json | ConvertFrom-Json } catch {}
          if ($rq4 -and (H-Has $rq4 'bonusTid')) { $tid4 = [string]$rq4.bonusTid }
          if ($rq4 -and -not $tid4 -and (H-Has $rq4 'tid')) { $tid4 = [string]$rq4.tid }
          foreach ($tbl4 in @('rankBonus', 'levelBonus')) {
            $row5 = H-CfgRow 'arenaGlobalBonus' $tbl4
            if ($row5 -and $tid4 -and (H-Has $row5 $tid4)) {
              foreach ($it in @($row5.$tid4.items)) {
                foreach ($g in @(H-Grant $st ([string]$it.tid) ([int64]$it.num))) { if ($g) { $bon += ('{' + $g + '}') } }
              }
              $ab = @(); if (H-Has $st 'abon') { $ab = @($st.abon) }
              $has = $false; foreach ($t6 in $ab) { if ([string]$t6 -eq $tid4) { $has = $true } }
              if (-not $has) { $ab += $tid4 }
              H-Prop $st 'abon' $ab
              H-Log "arena global bonus $tid4 granted=$($bon.Count)"
            }
          }
        }
        # the two pinned currencies stay exactly where they are, whatever the reward table adds
        $st.coins = [int64]1000000000; $st.credits = [int64]10000000
        H-Save $st
        $resp = '{"success":true,"arena":' + (H-ArenaJ2 $st) + ',"chief":' + (H-Chief $st) + ',"bonus":[' + ($bon -join ',') + '],"allBonuses":[' + ($bon -join ',') + ']' + $tail
      }
'@

$out = ($lines -join "`r`n")
if ($out -match '[^\x00-\x7F]') { throw 'non-ASCII character in output' }
$e = $null
[System.Management.Automation.Language.Parser]::ParseInput($out, [ref]$null, [ref]$e) | Out-Null
if ($e.Count) { $e | Select-Object -First 6 | ForEach-Object { Write-Host ("ERR line " + $_.Extent.StartLineNumber + ": " + $_.Message) }; exit 1 }
[IO.File]::WriteAllText($f, $out, (New-Object Text.UTF8Encoding($false)))
"parse ok, wrote $($lines.Count) lines"
