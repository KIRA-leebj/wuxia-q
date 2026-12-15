param(
  [int]$Port = 8081,
  [string]$Log = "",
  [string]$VariantFile = ""
)
if (-not $Log) { $Log = Join-Path (Split-Path $PSScriptRoot -Parent) 'notes\server.log' }
if (-not $VariantFile) { $VariantFile = Join-Path (Split-Path $PSScriptRoot -Parent) 'notes\variant.txt' }

$ErrorActionPreference = 'Continue'
$KEY = [System.Text.Encoding]::ASCII.GetBytes('d30c2c41b808ab97')

function LogLine([string]$s) {
  $line = "[{0:HH:mm:ss.fff}] {1}" -f (Get-Date), $s
  [System.Threading.Monitor]::Enter($global:logLock)
  try { Add-Content -Path $Log -Value $line -Encoding utf8 } finally { [System.Threading.Monitor]::Exit($global:logLock) }
}

$global:logLock = New-Object object

function RC4([byte[]]$key, [byte[]]$data) {
  $S = 0..255
  $j = 0
  for ($i = 0; $i -lt 256; $i++) {
    $j = ($j + $S[$i] + $key[$i % $key.Length]) -band 0xFF
    $t = $S[$i]; $S[$i] = $S[$j]; $S[$j] = $t
  }
  $out = New-Object byte[] $data.Length
  $i = 0; $j = 0
  for ($n = 0; $n -lt $data.Length; $n++) {
    $i = ($i + 1) -band 0xFF
    $j = ($j + $S[$i]) -band 0xFF
    $t = $S[$i]; $S[$i] = $S[$j]; $S[$j] = $t
    $out[$n] = $data[$n] -bxor $S[($S[$i] + $S[$j]) -band 0xFF]
  }
  return ,$out
}

function Read-Exact($stream, [int]$n) {
  $buf = New-Object byte[] $n
  $got = 0
  while ($got -lt $n) {
    $r = $stream.Read($buf, $got, $n - $got)
    if ($r -le 0) { throw "EOF after $got/$n bytes" }
    $got += $r
  }
  return ,$buf
}

function Write-Frame($stream, [int]$number, [int]$type, [string]$json, [int]$encId) {
  $raw = [System.Text.Encoding]::UTF8.GetBytes($json)
  if ($encId -eq 2) { $payload = RC4 $KEY $raw } else { $payload = $raw }
  $len = 11 + $payload.Length
  $hdr = New-Object byte[] 11
  $hdr[0] = ($len -shr 24) -band 0xFF
  $hdr[1] = ($len -shr 16) -band 0xFF
  $hdr[2] = ($len -shr 8) -band 0xFF
  $hdr[3] = $len -band 0xFF
  $hdr[4] = ($number -shr 24) -band 0xFF
  $hdr[5] = ($number -shr 16) -band 0xFF
  $hdr[6] = ($number -shr 8) -band 0xFF
  $hdr[7] = $number -band 0xFF
  $hdr[8] = ($type -shr 8) -band 0xFF
  $hdr[9] = $type -band 0xFF
  $hdr[10] = $encId
  $stream.Write($hdr, 0, 11)
  $stream.Write($payload, 0, $payload.Length)
  $stream.Flush()
  LogLine "TX number=$number type=$type enc=$encId json=$json"
}

$script:handler = {
  param($sock, $logFile, $variantFile, $keyBytes, $stateFile, $equipTids, $heroTids, $heroCfg)
  $ErrorActionPreference = 'Continue'
  function H-Log($s) {
    $line = "[{0:HH:mm:ss.fff}] {1}" -f (Get-Date), $s
    Add-Content -Path $logFile -Value $line -Encoding utf8
  }
  $stream = $sock.GetStream()
  # skill (wuxue) upgrade cap: every upgrade step adds exactly one level, and never past this
  $script:skillLvCap = 6
  # acupoint (jingluo) level cap
  $script:jlLvCap = 30
  # biguan materials are pinned: they read 999 and never move, whatever the game tries to spend or add
  # (cfg biguan.needItem tids + the exp items the seclusion screen feeds)
  $script:pinItems = @{}
  foreach ($pt in @('ID005', 'ID006', 'ID009', 'ID016', 'ID098', 'ID099', 'ID100')) { $script:pinItems[$pt] = 999 }
  for ($pi = 86; $pi -le 97; $pi++) { $script:pinItems[('ID0' + $pi)] = 999 }
  # soul-stone wash pills (ordinary / advanced / value-only / lock) stay fixed too
  foreach ($pt in @('ID1315', 'ID1316', 'ID1317', 'ID1319')) { $script:pinItems[$pt] = 999 }
  # zhulian (forge-link) stones and the pass/rebirth tokens that go with them
  foreach ($pt in @('ID075', 'ID076', 'ID077', 'ID775', 'ID795', 'ID181')) { $script:pinItems[$pt] = 999 }
  # link-name stone and the quench (equip transfer / reshape) stones
  foreach ($pt in @('ID038', 'ID068', 'ID078', 'ID773', 'ID774')) { $script:pinItems[$pt] = 999 }
  # the rest of the equip-wash chain stones: five grades (qian-duan / bai-duan / jing-cui) x
  # ten stats (ming / wu / zhen / su / fang / zhun / yin / kang / bao / sha)
  for ($pi = 39; $pi -le 67; $pi++) { $script:pinItems[('ID0' + $pi)] = 999 }
  # gem quench tokens (ordinary / advanced) and the two wuji immortal pills
  foreach ($pt in @('ID793', 'ID794', 'ID972', 'ID973')) { $script:pinItems[$pt] = 999 }
  # smelting stone (used by the equip smelt tab)
  $script:pinItems['ID003'] = 999
  # every equip sits at max advance (jinjie) level
  $script:eqTpCap = 20
  # innate skill advance cap (grade A / innate are both 50)
  $script:skillTpCap = 50
  # pinned neixi / xuanqi balances (one million each)
  $script:renMoneyPin = 1000000
  $script:duMoneyPin = 1000000
  # refine / advance stones (jing lian / bai lian / qian lian / shen lian)
  foreach ($pt in @('ID215', 'ID216', 'ID217', 'ID218')) { $script:pinItems[$pt] = 999 }
  # heroine gifts (rouge box / flowers / perfume / incense / rose / tulip), zhuwei drums and
  # banners, and the cold-jade awl
  foreach ($pt in @('ID239', 'ID237', 'ID238', 'ID240', 'ID640', 'ID641', 'ID768', 'ID770', 'ID197', 'ID772')) { $script:pinItems[$pt] = 999 }
  # zhuwei drums and banner orders: plain / advanced, the premium ones are in the group above
  foreach ($pt in @('ID020', 'ID767', 'ID083', 'ID769')) { $script:pinItems[$pt] = 999 }
  # skill wash items: ling-shi xian-quan (type + value) and wan-zai han-quan (value only)
  foreach ($pt in @('ID979', 'ID980')) { $script:pinItems[$pt] = 999 }
  # daily hero consumables: xisui dan (hero reroll) and tongxin wan (hero exp)
  foreach ($pt in @('ID004', 'ID081')) { $script:pinItems[$pt] = 999 }
  # training ground: 3 random exercises (cfg xiulian.items, weighted by refresh_weight) + done flags
  function H-XiulianRoll($st) {
    $items = H-CfgRow 'xiulian' 'items'
    $pool = @(); if ($items) { $pool = @($items.PSObject.Properties | ForEach-Object { $_.Value }) }
    $arr = @()
    for ($k = 0; $k -lt 3 -and $pool.Count -gt 0; $k++) {
      $tot = 0; foreach ($p in $pool) { $tot += [int]$p.refresh_weight }
      $r = $rng.Next([Math]::Max(1, $tot)); $pick = $pool[0]
      foreach ($p in $pool) { $r -= [int]$p.refresh_weight; if ($r -lt 0) { $pick = $p; break } }
      $arr += [string]$pick.tid
      $pool = @($pool | Where-Object { $_.tid -ne $pick.tid })
    }
    $st | Add-Member -NotePropertyName xl -NotePropertyValue ([pscustomobject]@{ arr = @($arr); status = @(0, 0, 0) }) -Force
  }
  function H-XiulianJ($st) {
    if (-not ($st.PSObject.Properties.Name -contains 'xl') -or -not $st.xl -or @($st.xl.arr).Count -lt 3) { H-XiulianRoll $st }
    $aj = (@($st.xl.arr) | ForEach-Object { '"' + $_ + '"' }) -join ','
    $sj = (@($st.xl.status) | ForEach-Object { [int]$_ }) -join ','
    # lastRefreshXiulianTime 0 = the free refresh is always available (no countdown)
    return '{"xiulianArray":[' + $aj + '],"xiulianStatus":[' + $sj + '],"lastXiulianTime":0,"lastRefreshXiulianTime":0,"qunxiu_schemes":{}}'
  }
  function H-XiulianHasA($st) {
    # same test as the client XiuLianUtil.hasBetterXiulian: a grade-4 exercise not yet done
    if (-not $st.xl -or -not $st.xl.arr) { return $false }
    $items = H-CfgRow 'xiulian' 'items'
    $a1 = @($st.xl.arr); $a2 = @($st.xl.status)
    for ($k = 0; $k -lt $a1.Count; $k++) {
      if (-not $items) { continue }
      $pp = $items.PSObject.Properties[[string]$a1[$k]]
      if (-not $pp -or -not $pp.Value) { continue }
      if ([int]$pp.Value.grade -eq 4) {
        $sv = 0
        if ($k -lt $a2.Count -and $null -ne $a2[$k]) { $sv = [int]$a2[$k] }
        if ($sv -ne 1) { return $true }
      }
    }
    return $false
  }
  function H-ArenaJ($st) {
    $sw = 0; if ($st.PSObject.Properties.Name -contains 'shengwang') { $sw = [int64]$st.shengwang }
    return '{"exp":0,"score":' + $sw + ',"level":1,"rank":0,"times":0,"timesLeft":0,"remainFights":5,"lastUpdateTime":0,"win":0,"lose":0,"dailyRank":0,"highestLevel":1,"highestRank":0,"arenaLevel":1,"collectedBonusTids":[],"globalBonuses":[],"lastCollectDaiyRankTime":0,"lastCombatTime":0}'
  }
  # worn skills: a skill in the save carries hid (hero tid) + slot (0..3); H-HeroJ reads this map for hero.sids
  function H-SidsRefresh($o) {
    $m = @{}
    foreach ($x in @($o.skills)) {
      if ($x -and ($x.PSObject.Properties.Name -contains 'hid') -and $x.hid) {
        $h = [string]$x.hid
        if (-not $m.ContainsKey($h)) { $m[$h] = @($null, $null, $null, $null) }
        $sl = 0; if ($x.PSObject.Properties.Name -contains 'slot') { $sl = [int]$x.slot }
        if ($sl -ge 0 -and $sl -lt 4) { $m[$h][$sl] = [string]$x.id }
      }
    }
    $script:hsids = $m
  }
  $script:cz = 1
  # Heroine assist ("zhuzhan") ATTRIBUTE LENDING is parked by user decision: the active heroine is
  # still selectable and shown everywhere (so the bu-zhen heroine card and the heroine pages work),
  # but H-XnFlat/H-XeFlat bonuses are not added to the line-up while this is $true.
  # Set $script:xnOff = $false to bring the whole-team attribute bonus back.
  # whole-team heroine attribute bonus (benefit + suit + friendship + stats). It is ON now: the
  # heroine screen advertises these numbers, so the battles have to carry them.
  $script:xnOff = $false
  # test-only switch (see H-SimBattle): WXQ_NOSKILL=1 forces normal attacks so the combo and counter
  # rolls can be exercised against the maxed test line-up
  $script:noSkill = $false
  if ($env:WXQ_NOSKILL -eq '1') { $script:noSkill = $true }
  # test-only switch: WXQ_HPX=<n> multiplies every battle unit's hp, which lets a stalemate (and the
  # juezhan / neili scene) actually happen with the maxed test save that would otherwise one-shot
  $script:hpX = 1.0
# WXQ_EQBASE folds the worn equips' MAIN attribute into the hero base instead of the flat
# bucket, so the percentage systems (marriage / formation / title / ...) scale it too.
# ON by default (user decision 2026-12-12); set WXQ_EQBASE=0 to fall back to the flat bucket.
$script:eqBase = ($env:WXQ_EQBASE -ne '0')
# WXQ_FSBASE folds the fixed values of rendu / biguan stage 1 / awake into the hero base as well
# (user decision 2026-12-12). ON by default; WXQ_FSBASE=0 keeps them in the flat bucket.
$script:fsBase = ($env:WXQ_FSBASE -ne '0')
  if ($env:WXQ_HPX) { $v = 0.0; [void][double]::TryParse([string]$env:WXQ_HPX, [ref]$v); if ($v -gt 0) { $script:hpX = $v } }

  function H-StatePath {
    # multi-account: every game zone ("zone" 2..N) gets its own save file; zone 1 keeps state.json
    if ($script:cz -gt 1) { return (Join-Path (Split-Path $stateFile -Parent) ('state.z' + $script:cz + '.json')) }
    return $stateFile
  }
  # ---- accounts ---------------------------------------------------------------------------
  # accounts.json holds one record per account: {pass, zones:[...]}. A zone is one character and
  # belongs to exactly one account; the save file itself stays keyed by zone (state.zN.json).
  function H-AcctPath { return (Join-Path (Split-Path $stateFile -Parent) 'accounts.json') }
  function H-AcctLoad {
    $p = H-AcctPath
    if (Test-Path $p) { try { $o = Get-Content $p -Raw | ConvertFrom-Json; if ($o) { return $o } } catch {} }
    return (New-Object psobject)
  }
  function H-AcctSave($ac) { (ConvertTo-Json -InputObject $ac -Depth 5 -Compress) | Set-Content -Path (H-AcctPath) -Encoding ascii }
  # free up a zone for this account: its own if it has one, else the requested one when nobody owns
  # it, else the smallest unowned zone (1 is kept for the primary character)
  function H-AcctZone($ac, $id, $wish) {
    $mine = @(); if (H-Has $ac.$id 'zones') { $mine = @($ac.$id.zones | ForEach-Object { [int]$_ }) }
    if ($mine.Count -gt 0) { return [int]$mine[0] }
    $taken = @()
    foreach ($pp in @($ac.PSObject.Properties)) { if ($pp.Name -ne $id -and (H-Has $pp.Value 'zones')) { foreach ($z in @($pp.Value.zones)) { $taken += [int]$z } } }
    $z = [int]$wish
    if ($z -lt 1) { $z = 1 }
    if ($taken -contains $z -and $z -eq 1) { $z = 0 }
    if ($z -eq 0 -or $taken -contains $z) {
      $z = 1
      while ($taken -contains $z) { $z++ }
    }
    $rec = $ac.$id
    $rec | Add-Member -NotePropertyName zones -NotePropertyValue @($z) -Force
    H-AcctSave $ac
    return $z
  }

  function H-Load {
    $sf = H-StatePath
    $newz = $false
    # A new game zone starts from the maxed template, NOT from a copy of state.json: cloning the
    # first character's save is what made every "new game" identical to the old one. The template is
    # produced by tools/make-max-save.py; state.json is only a fallback when it is missing.
    if ($script:cz -gt 1 -and -not (Test-Path $sf)) {
      $tpl = Join-Path (Split-Path $stateFile -Parent) 'state.template.json'
      if (Test-Path $tpl) { Copy-Item $tpl $sf -Force; $newz = $true }
      elseif (Test-Path $stateFile) { Copy-Item $stateFile $sf -Force; $newz = $true }
    }
    if (Test-Path $sf) {
      try {
        $o = (Get-Content $sf -Raw | ConvertFrom-Json)
        # money stays fixed (user rule); reputation and item counts are normal currencies now:
        # they change as the game spends and earns them (no load-time pinning)
        $o.coins = [int64]1000000000; $o.credits = [int64]10000000
        # neixi (ren_money) and xuanqi (du_money) are pinned like the coins: the neixiu tabs cannot drain them
        $o | Add-Member -NotePropertyName renMoney -NotePropertyValue ([int64]$script:renMoneyPin) -Force
        $o | Add-Member -NotePropertyName duMoney -NotePropertyValue ([int64]$script:duMoneyPin) -Force
        if (-not ($o.PSObject.Properties.Name -contains 'shengwang')) { $o | Add-Member -NotePropertyName shengwang -NotePropertyValue ([int64]1000) }
        # reputation is a normal earned currency: it is never clamped on load any more
        if (-not ($o.PSObject.Properties.Name -contains 'items') -or -not $o.items) { $o | Add-Member -NotePropertyName items -NotePropertyValue ([pscustomobject]@{}) -Force }
        if (-not ($o.PSObject.Properties.Name -contains 'gems') -or -not $o.gems) { $o | Add-Member -NotePropertyName gems -NotePropertyValue ([pscustomobject]@{}) -Force }
        if ($o -and $o.level) {
          if (-not ($o.PSObject.Properties.Name -contains 'xheroes')) { $o | Add-Member -NotePropertyName xheroes -NotePropertyValue @() }
          if (-not ($o.PSObject.Properties.Name -contains 'items') -or -not $o.items) { $o | Add-Member -NotePropertyName items -NotePropertyValue ([pscustomobject]@{}) -Force }
          if (-not ($o.PSObject.Properties.Name -contains 'souls') -or -not $o.souls) { $o | Add-Member -NotePropertyName souls -NotePropertyValue ([pscustomobject]@{}) -Force }
          if (-not ($o.PSObject.Properties.Name -contains 'hlv') -or -not $o.hlv) { $o | Add-Member -NotePropertyName hlv -NotePropertyValue ([pscustomobject]@{}) -Force }
          if (-not ($o.PSObject.Properties.Name -contains 'hexp') -or -not $o.hexp) { $o | Add-Member -NotePropertyName hexp -NotePropertyValue ([pscustomobject]@{}) -Force }
          if (-not ($o.PSObject.Properties.Name -contains 'slots')) { $o | Add-Member -NotePropertyName slots -NotePropertyValue @() }
          foreach ($bagName in @('parts', 'koujues', 'gems', 'tlv', 'xst')) {
            if (-not ($o.PSObject.Properties.Name -contains $bagName) -or -not $o.$bagName) { $o | Add-Member -NotePropertyName $bagName -NotePropertyValue ([pscustomobject]@{}) -Force }
          }
          # koujue counts are NOT topped up any more: upgrading them consumes duplicates for real
          foreach ($listName in @('skills', 'forms', 'ss')) {
            if (-not ($o.PSObject.Properties.Name -contains $listName)) { $o | Add-Member -NotePropertyName $listName -NotePropertyValue @() }
          }
          if (-not ($o.PSObject.Properties.Name -contains 'vipLevel')) { $o | Add-Member -NotePropertyName vipLevel -NotePropertyValue 26 }
          # innate (talent) skill levels by hero tid, read by H-HeroJ
          $script:tlv = $o.tlv
          # training-ground gains by hero tid (hero.xiulian_status) and the prestige (arena.score) they cost
          # skill levels above the cap (old saves, or the pre-fix +1-per-material maths) come back down
          if ($o.skills) {
            $sfix = $false
            foreach ($sk1 in @($o.skills)) {
              if ($sk1 -and ($sk1.PSObject.Properties.Name -contains 'level') -and [int]$sk1.level -gt $script:skillLvCap) {
                $sk1.level = $script:skillLvCap; $sfix = $true
              }
            }
            if ($sfix) { $chg0 = $true }
          }
          # acupoint levels above the cap come back down
          if ($o.PSObject.Properties.Name -contains 'jl' -and $o.jl) {
            $jfix = $false
            foreach ($hpn in @($o.jl.PSObject.Properties.Name)) {
              $jarr = @($o.jl.$hpn)
              foreach ($jj in $jarr) {
                # every acupoint sits at the cap: raise short ones as well as lowering over-cap ones
                if ($jj -and [int]$jj.level -ne $script:jlLvCap) { $jj.level = $script:jlLvCap; $jj.exp = 0; $jfix = $true }
              }
            }
            if ($jfix) { $chg0 = $true }
          }
          # a koujue copy may only occupy one deploy slot: drop later duplicates on load
          if ((H-Has $o 'kjs') -and $o.kjs) {
            $kseen = @{}; $kdup = $false
            $ka = @($o.kjs)
            for ($ki2 = 0; $ki2 -lt $ka.Count; $ki2++) {
              if (-not $ka[$ki2]) { continue }
              $kk2 = [string]$ka[$ki2]
              if ($kseen.ContainsKey($kk2)) { $ka[$ki2] = $null; $kdup = $true } else { $kseen[$kk2] = 1 }
            }
            if ($kdup) { H-Prop $o 'kjs' ($ka + (@($null) * (7 - $ka.Count))) ; $chg0 = $true }
          }
          # the innate (talent) skill is fully advanced and carries a top-grade washed free attribute
          if ($o.PSObject.Properties.Name -contains 'ttp' -or $true) {
            $sfx = $false
            if (-not ($o.PSObject.Properties.Name -contains 'ttp')) { $o | Add-Member -NotePropertyName ttp -NotePropertyValue ([pscustomobject]@{}) -Force }
            if (-not ($o.PSObject.Properties.Name -contains 'tfa')) { $o | Add-Member -NotePropertyName tfa -NotePropertyValue ([pscustomobject]@{}) -Force }
            foreach ($hn in (@($o.hero) + @($o.xheroes))) {
              if (-not $hn) { continue }
              $curTp = 0; try { if (H-Has $o.ttp $hn) { $curTp = [int]$o.ttp.$hn } } catch {}
              if ($curTp -ne $script:skillTpCap) { H-Prop $o.ttp $hn $script:skillTpCap; $sfx = $true }
              # same rule as the books: never overwrite a free attribute the player already washed
              $curFa = $null; try { if (H-Has $o.tfa $hn) { $curFa = $o.tfa.$hn } } catch {}
              $cty2 = ''; if ($curFa -and $curFa.type) { $cty2 = [string]$curFa.type }
              if (-not $cty2 -or -not (H-FreeOpen $cty2)) {
                H-Prop $o.tfa $hn (H-FreeAttrFor (H-InnateTid ([string]$hn))); $sfx = $true
              }
            }
            if ($sfx) { $chg0 = $true }
          }
          # skill books in the bag: advance (tp) up to their grade cap and carry a top-grade free
          # attribute, so the skill detail screen shows both the advance and the wash entry
          if ($o.PSObject.Properties.Name -contains 'skills' -and $o.skills) {
            $kfix = $false
            foreach ($s0 in @($o.skills)) {
              if (-not $s0) { continue }
              $capTp = $script:skillTpCap
              $gt = ([string]$s0.tid)
              if ($gt.Length -ge 2) { $capTp = @{ D = 0; C = 10; B = 30; A = $script:skillTpCap }[$gt.Substring(1, 1)]; if ($null -eq $capTp) { $capTp = $script:skillTpCap } }
              $ctp = 0; if (H-Has $s0 'tp') { $ctp = [int]$s0.tp }
              if ($ctp -ne $capTp) { H-Prop $s0 'tp' $capTp; $kfix = $true }
              # Only seed a free attribute that is MISSING or of a type the wash screen cannot roll.
              # Overwriting a present one would undo every wash the player just paid an item for.
              $cfa = $null; if (H-Has $s0 'fa') { $cfa = $s0.fa }
              $cty = ''; if ($cfa -and $cfa.type) { $cty = [string]$cfa.type }
              if (-not $cty -or -not (H-FreeOpen $cty)) { H-Prop $s0 'fa' (H-FreeAttrFor ([string]$s0.tid)); $kfix = $true }
            }
            if ($kfix) { $chg0 = $true }
          }
          # every equip is at max advance level
          if ($o.PSObject.Properties.Name -contains 'equips') {
            $tfix = $false
            foreach ($eq0 in @($o.equips)) {
              if (-not $eq0) { continue }
              $tpv = 0; if ($eq0.PSObject.Properties.Name -contains 'tp') { $tpv = [int]$eq0.tp }
              if ($tpv -ne $script:eqTpCap) { H-Prop $eq0 'tp' $script:eqTpCap; $tfix = $true }
            }
            if ($tfix) { $chg0 = $true }
          }
          # pin the biguan materials to their fixed count
          if ($script:pinItems) {
            foreach ($pk in $script:pinItems.Keys) {
              $pv = 0; if ($o.items.PSObject.Properties.Name -contains [string]$pk) { $pv = [int]$o.items.([string]$pk) }
              if ($pv -ne [int]$script:pinItems[$pk]) { $o.items | Add-Member -NotePropertyName ([string]$pk) -NotePropertyValue ([int]$script:pinItems[$pk]) -Force; $chg0 = $true }
            }
          }
          $script:xst = $o.xst
          # special training is maxed out for every hero (user rule): hp/ap/mp/dex/dp and the five
          # proc stats up to xiulian.limits, and the special-training numbers up to 170
          $xlLim = @{ hp = 100000; ap = 42000; mp = 60000; dex = 42000; dp = 40000
                      hr = 2000; dr = 2000; chr = 2000; crr = 2000; cm = 2000
                      skill_add_rate = 170; skill_add_ap = 170
                      absorb_add_rate = 170; absorb_add_dp = 170; absorb_del_rate = 170; absorb_del_dp = 170 }
          $xchg = $false
          foreach ($x in (@($o.hero) + @($o.xheroes))) {
            if (-not $x) { continue }
            $cur = $null
            if ($o.xst.PSObject.Properties.Name -contains [string]$x) { $cur = $o.xst.([string]$x) }
            $need = $false
            foreach ($k in $xlLim.Keys) { $v = 0; if ($cur -and $null -ne $cur.$k) { $v = [int]$cur.$k }; if ($v -lt $xlLim[$k]) { $need = $true } }
            if ($need) {
              $nk = [pscustomobject]@{ hp = $xlLim.hp; ap = $xlLim.ap; mp = $xlLim.mp; dex = $xlLim.dex; dp = $xlLim.dp
                                       hr = $xlLim.hr; dr = $xlLim.dr; chr = $xlLim.chr; crr = $xlLim.crr; cm = $xlLim.cm
                                       skill_add_rate = $xlLim.skill_add_rate; skill_add_ap = $xlLim.skill_add_ap
                                       absorb_add_rate = $xlLim.absorb_add_rate; absorb_add_dp = $xlLim.absorb_add_dp
                                       absorb_del_rate = $xlLim.absorb_del_rate; absorb_del_dp = $xlLim.absorb_del_dp
                                       used_shengwang = 0; success_chance = 1 }
              $o.xst | Add-Member -NotePropertyName ([string]$x) -NotePropertyValue $nk -Force
              $xchg = $true
            }
          }
          if ($xchg) { $chg0 = $true }
          if (-not ($o.PSObject.Properties.Name -contains 'shengwang')) { $o | Add-Member -NotePropertyName shengwang -NotePropertyValue 1000 }
          H-SidsRefresh $o
          $chg0 = $false
          if (H-BiguanFix $o) { $chg0 = $true }
          # a new character is a copy of the zone-1 template: its name and arena record start clean
          if ($newz) {
            foreach ($nk in @('nm', 'af', 'awn', 'als', 'atf', 'adw', 'adl', 'rk', 'hrk')) { if ($o.PSObject.Properties.Name -contains $nk) { $o.PSObject.Properties.Remove($nk) } }
            $chg0 = $true
          }
          # every hero starts at the level cap (user rule: default everything to the maximum)
          $cap0 = 220
          foreach ($x in @($o.xheroes)) { if ($x -and (H-BagGet $o.hlv $x) -lt $cap0) { H-BagSet $o.hlv $x $cap0; H-BagSet $o.hexp $x 0; $chg0 = $true } }
          if ($o.hero -and [int]$o.heroLevel -lt $cap0) { $o.heroLevel = $cap0; $o.heroExp = 0; $chg0 = $true }
          foreach ($x in (@($o.hero) + @($o.xheroes))) { if ($x) { if (H-HeroEnsure $o $x $cap0) { $chg0 = $true } } }
          # one-time stock of the upgrade materials and the two "neixiu" currencies
          $matV = 0; if ($o.PSObject.Properties.Name -contains 'mat') { $matV = [int]$o.mat }
          if ($matV -lt $matPacks.Count) {
            for ($mi = $matV; $mi -lt $matPacks.Count; $mi++) {
              foreach ($mk in $matPacks[$mi].Keys) { H-BagSet $o.items $mk ((H-BagGet $o.items $mk) + [int]$matPacks[$mi][$mk]) }
              if ($mi -eq 1) { foreach ($sk in @('SS001', 'SS002', 'SS001', 'SS002')) { [void](H-StoneNew $o $sk) } }
              if ($mi -eq 2) {
                $o.coins = [int64]$o.coins + 100000000
                $gc = H-CfgRow 'gems' 'gems'
                if ($gc) { foreach ($gp in $gc.PSObject.Properties) { if ([int]$gp.Value.level -eq 7) { H-BagSet $o.gems $gp.Name ((H-BagGet $o.gems $gp.Name) + 3) } elseif ([int]$gp.Value.level -eq 6) { H-BagSet $o.gems $gp.Name ((H-BagGet $o.gems $gp.Name) + 4) } } }
              }
            }
            $o | Add-Member -NotePropertyName mat -NotePropertyValue $matPacks.Count -Force
            if (-not ($o.PSObject.Properties.Name -contains 'renMoney')) { $o | Add-Member -NotePropertyName renMoney -NotePropertyValue 10000000 }
            if (-not ($o.PSObject.Properties.Name -contains 'duMoney')) { $o | Add-Member -NotePropertyName duMoney -NotePropertyValue 10000000 }
            $chg0 = $true
          }
          # one-time helper items for the zhuwei reroll buttons (drum / sky-drum / banner); after this
          # they are normal items: the rerolls below take one each time
          if (-not ($o.PSObject.Properties.Name -contains 'zwgift')) {
            foreach ($zg in @('ID020', 'ID085', 'ID083', 'ID767', 'ID768', 'ID769', 'ID770', 'ID771', 'ID772')) { H-BagSet $o.items $zg ((H-BagGet $o.items $zg) + 50) }
            $o | Add-Member -NotePropertyName zwgift -NotePropertyValue 1 -Force
            $chg0 = $true
          }
          # zhuwei: every helper slot needs a rolled attribute and good-hero group from the first login
          if (H-ZwEnsure $o) { $chg0 = $true }
          $script:cur = $o
          if ($chg0) { H-Save $o }
          return $o
        }
      } catch { try { H-Log ("H-Load failed: " + $_.Exception.Message + " @ " + $_.InvocationInfo.ScriptLineNumber) } catch {} }
    }
    # new save: 1,000,000 credits and the top VIP level (26 = GM6; the client shows GM level = vipLevel - 20)
    $script:cur = $null
    return [pscustomobject]@{ hero = ''; level = 71; exp = 0; coins = 1000000000; credits = 10000000; vipLevel = 26; heroLevel = 220; heroExp = 0; nextEquipId = 1; fights = 0; levels = @(); equips = @(); xheroes = @(); items = [pscustomobject]@{}; souls = [pscustomobject]@{}; hlv = [pscustomobject]@{}; hexp = [pscustomobject]@{}; slots = @(); parts = [pscustomobject]@{}; koujues = [pscustomobject]@{}; gems = [pscustomobject]@{}; tlv = [pscustomobject]@{}; xst = [pscustomobject]@{}; shengwang = 1000; skills = @(); forms = @() }
  }
  # bags (state.items / state.souls) are objects: tid -> count
  function H-BagGet($bag, $tid) {
    if ($tid -and $script:pinItems -and $script:pinItems.ContainsKey([string]$tid)) { return [int]$script:pinItems[[string]$tid] }
    if ($bag -and ($bag.PSObject.Properties.Name -contains $tid)) { return [int]$bag.$tid }
    return 0
  }
  function H-BagSet($bag, $tid, $n) {
    # pinned biguan materials never change, no matter what is written
    if ($tid -and $script:pinItems -and $script:pinItems.ContainsKey([string]$tid)) {
      if (-not ($bag.PSObject.Properties.Name -contains [string]$tid)) { $bag | Add-Member -NotePropertyName ([string]$tid) -NotePropertyValue ([int]$script:pinItems[[string]$tid]) -Force }
      return
    }
    # normal set: spending lowers the count (the old "only ever goes up" guard is gone)
    if ($bag.PSObject.Properties.Name -contains $tid) {
      if ($n -le 0) { $bag.PSObject.Properties.Remove($tid) } else { $bag.$tid = [int]$n }
    } elseif ($n -gt 0) { $bag | Add-Member -NotePropertyName $tid -NotePropertyValue ([int]$n) }
  }
  # spend n of one item and return the count the client should DISPLAY (a pinned item stays at
  # its pin: reporting the raw 999-1 is what made a washed pill show 998 in the bag)
  function H-BagSpend($bag, $tid, $n) {
    $left = (H-BagGet $bag $tid) - [int]$n
    if ($left -lt 0) { $left = 0 }
    H-BagSet $bag $tid $left
    return (H-BagGet $bag $tid)
  }
  function H-BagJ($bag) {
    $parts = @()
    if ($bag) {
      foreach ($p in $bag.PSObject.Properties) {
        # a pinned item always reports its fixed count, so a mid-session spend never shows 998
        $pv = [int]$p.Value
        if ($script:pinItems -and $script:pinItems.ContainsKey([string]$p.Name)) { $pv = [int]$script:pinItems[[string]$p.Name] }
        if ($pv -gt 0) { $parts += ('"' + $p.Name + '":{"tid":"' + $p.Name + '","count":' + $pv + '}') }
      }
    }
    return '{' + ($parts -join ',') + '}'
  }
  # one row of a decoded config dump (decomp\cfg\<name>.txt, lines "key<TAB>json")
  $rootDir = Split-Path (Split-Path $stateFile -Parent) -Parent
  # each dump is read once per connection into a key -> raw json dictionary
  $cfgCache = @{}
  $rng = New-Object System.Random
  # zhuwei decoded rows (attributes / sky_attributes / heroes) and its own random source
  $zwCfg = @{}
  $zwRnd = New-Object System.Random
  $gains = @{}
  $gainOrder = New-Object System.Collections.ArrayList
  function H-CfgRaw($name, $key) {
    if (-not $cfgCache.ContainsKey($name)) {
      $d = New-Object 'System.Collections.Generic.Dictionary[string,string]'
      $p = Join-Path $rootDir ('decomp\cfg\' + $name + '.txt')
      if (Test-Path $p) {
        foreach ($line in [System.IO.File]::ReadLines($p)) {
          $ti = $line.IndexOf("`t")
          if ($ti -gt 0) { $d[$line.Substring(0, $ti)] = $line.Substring($ti + 1) }
        }
      }
      $cfgCache[$name] = $d
    }
    $v = $null
    if ($cfgCache[$name].TryGetValue([string]$key, [ref]$v)) { return $v }
    return $null
  }
  function H-CfgRow($name, $key) {
    $r = H-CfgRaw $name $key
    if ($r) {
      try { return ($r | ConvertFrom-Json) } catch {
        # PS 5.1 ConvertFrom-Json rejects empty-string property names; a few cfg rows ship a "" placeholder.
        $s = $r -replace '""\s*:\s*\{[^{}]*\}', ''
        $s = $s -replace '""\s*:\s*(null|true|false|-?[0-9]+(\.[0-9]+)?|"[^"]*")', ''
        $s = $s -replace ',\s*,', ',' -replace '\{\s*,', '{' -replace ',\s*\}', '}'
        try { return ($s | ConvertFrom-Json) } catch { return $null }
      }
    }
    return $null
  }
  # some heroes have an awake cfg row with no yuanfen (no marriageId anywhere): they are unfinished
  # placeholders, so they are hidden from the hero list (they stay in the save untouched)
  $awakeMarCache = @{}
  function H-HasAwakeMarriage($tid) {
    $k = [string]$tid
    if ($awakeMarCache.ContainsKey($k)) { return [bool]$awakeMarCache[$k] }
    $r = $false
    $ac = H-CfgRow 'heroAwake' $k
    if ($ac) { foreach ($nb in @($ac.normalBonus)) { if ($nb -and $nb.marriageId) { $r = $true; break } } }
    $awakeMarCache[$k] = $r
    return $r
  }
  function H-J($o) {
    if ($null -eq $o) { return '{}' }return (ConvertTo-Json -InputObject $o -Compress -Depth 5)
  }
  # ---- hero growth systems; save bags keyed by hero tid: jl (jingluo), bg (biguan), rd (rendu), aw (awake) ----
  function H-Bag($st, $name) {
    if (-not ($st.PSObject.Properties.Name -contains $name) -or -not $st.$name) { $st | Add-Member -NotePropertyName $name -NotePropertyValue ([pscustomobject]@{}) -Force }
    return $st.$name
  }
  function H-BagObj($st, $name, $tid) {
    $b = H-Bag $st $name
    if ($b.PSObject.Properties.Name -contains [string]$tid) { return $b.([string]$tid) }
    return $null
  }
  function H-BagPut($st, $name, $tid, $val) {
    $b = H-Bag $st $name
    $b | Add-Member -NotePropertyName ([string]$tid) -NotePropertyValue $val -Force
  }
  # material packs granted once per save (save field "mat" = number of packs already given)
  $matPacks = @(
    # jingluo reset pills, biguan stage-3 item, rendu breakthrough item, awake items, biguan exp items
    @{ ID004 = 99; ID081 = 99; ID100 = 999; ID265 = 9999; ID556 = 999; ID557 = 999; ID558 = 999; ID086 = 99; ID087 = 99; ID088 = 99; ID089 = 99; ID090 = 99; ID091 = 99; ID092 = 99; ID093 = 99; ID094 = 99; ID095 = 99; ID096 = 99; ID097 = 99 },
    # soul stone re-roll items (attributes 1-4 / 5-8 / all values) and the activation item; this pack also
    # adds four soul stones (see H-Load)
    @{ ID1315 = 999; ID1316 = 999; ID1317 = 999; ID1319 = 999 },
    # equip forge and skill tp / wash materials; this pack also adds coins and gems (see H-Load)
    @{ ID242 = 9; ID243 = 9; ID244 = 9; ID069 = 999; ID522 = 999; ID003 = 999; ID181 = 99; ID197 = 99; ID215 = 999; ID216 = 999; ID217 = 999; ID218 = 999; ID235 = 99; ID775 = 99; ID068 = 99; ID078 = 99; ID773 = 99; ID774 = 99; ID038 = 99; ID793 = 99; ID794 = 99; ID795 = 99; ID951 = 999; ID952 = 999; ID953 = 999; ID954 = 999; ID955 = 999; ID956 = 999; ID957 = 999; ID958 = 999; ID971 = 99; ID972 = 99; ID973 = 99; ID979 = 99; ID980 = 99 }
  )
  # soul stones (hero "hunshi" button): two kinds, SS001 attack / SS002 defence, 8 rolled attributes each.
  # Save field "ss": [{id, tid, hid, at:[{t: cfg attr tid, v: value}]}]. Only the plain attributes are
  # rolled (rows with a scope depend on other heroes / stones and are left out).
  $ssAttr = @{ atkSoul = @(); defSoul = @() }
  try {
    foreach ($line in [System.IO.File]::ReadLines((Join-Path $rootDir 'decomp\cfg\soulstoneattrs.txt'))) {
      $ti = $line.IndexOf("`t"); if ($ti -le 0) { continue }
      $r = $line.Substring($ti + 1) | ConvertFrom-Json
      if (($r.PSObject.Properties.Name -contains 'scope') -or (@('random', 'all', 'basis') -contains [string]$r.attrName)) { continue }
      if ($ssAttr.ContainsKey([string]$r.soulType)) { $ssAttr[[string]$r.soulType] += $r }
    }
  } catch {}
  function H-StoneSub($tid) { if ([string]$tid -eq 'SS002') { return 'defSoul' } return 'atkSoul' }
  # one attribute {t, v}; with $keep the attribute stays and only its value is rolled again (upper half of the range)
  function H-StoneRoll($sub, $keep) {
    $pool = @($ssAttr[$sub]); if ($pool.Count -eq 0) { return [pscustomobject]@{ t = ''; v = 0 } }
    $r = $null
    if ($keep) { foreach ($p in $pool) { if ([string]$p.tid -eq [string]$keep) { $r = $p } } }
    if (-not $r) {
      $tot = 0; foreach ($p in $pool) { $tot += [Math]::Max(1, [int]$p.weight) }
      $k = $rng.Next([Math]::Max(1, $tot)); $r = $pool[0]
      foreach ($p in $pool) { $k -= [Math]::Max(1, [int]$p.weight); if ($k -lt 0) { $r = $p; break } }
    }
    $lo = [double]$r.attrMin; $hi = [double]$r.attrMax
    $v = $lo + ($hi - $lo) * (0.5 + 0.5 * $rng.NextDouble())
    if ([string]$r.attrType -eq 'value') { $v = [Math]::Max(1, [Math]::Round($v)) } else { $v = [Math]::Max(0.001, [Math]::Round($v, 3)) }
    # an attribute that carries a "condition" (ID1319 = the soul-stone fairy) is an EXCLUSIVE
    # attribute and has to be activated before it counts; ordinary stats never need that
    $need = 0; if ($r.PSObject.Properties.Name -contains 'condition' -and $r.condition) { $need = 1 }
    return [pscustomobject]@{ t = [string]$r.tid; v = $v; c = $need }
  }
  function H-StoneNew($st, $tid) {
    $n = 1; foreach ($x in @($st.ss)) { if ($x -and [int](([string]$x.id).Substring(2)) -ge $n) { $n = [int](([string]$x.id).Substring(2)) + 1 } }
    $at = @(); for ($i = 0; $i -lt 8; $i++) { $at += (H-StoneRoll (H-StoneSub $tid) $null) }
    $o = [pscustomobject]@{ id = ('OS' + $n); tid = [string]$tid; hid = ''; at = $at }
    $st.ss = @(@($st.ss | Where-Object { $_ }) + $o)
    return $o
  }
  function H-StoneFind($st, $id) { foreach ($x in @($st.ss)) { if ($x -and [string]$x.id -eq [string]$id) { return $x } } return $null }
  function H-StoneRow($sub, $t) { foreach ($p in @($ssAttr[$sub])) { if ([string]$p.tid -eq [string]$t) { return $p } } return $null }
  function H-StoneJ($s) {
    $sub = H-StoneSub $s.tid
    $ap = @()
    foreach ($a in @($s.at)) {
      $r = H-StoneRow $sub $a.t; if (-not $r) { continue }
      # Only an EXCLUSIVE attribute (cfg row with a condition such as ID1319) can be inactive and
      # need the soul-stone fairy. Ordinary stats are always usable, whatever an old save stored.
      $act = 'true'
      $excl = ($r.PSObject.Properties.Name -contains 'condition' -and $r.condition)
      if ($excl -and $a.PSObject.Properties.Name -contains 'a' -and [int]$a.a -eq 0) { $act = 'false' }
      $ap += '{"attrTid":"' + $a.t + '","attrName":"' + $r.attrName + '","attrType":"' + $r.attrType + '","attrValue":' + ([double]$a.v).ToString([Globalization.CultureInfo]::InvariantCulture) + ',"activation":' + $act + '}'
    }
    return '{"id":"' + $s.id + '","tid":"' + $s.tid + '","subtype":"' + $sub + '","grade":' + [Math]::Max(1, [Math]::Min(4, $ap.Count - 4)) + ',"hid":"' + $s.hid + '","value":' + (1000 * $ap.Count) + ',"attrSize":' + $ap.Count + ',"mainAttr":[' + ($ap -join ',') + ']}'
  }
  function H-StonesJ($st) {
    $p = @(); foreach ($s in @($st.ss)) { if ($s) { $p += ('"' + $s.id + '":' + (H-StoneJ $s)) } }
    return '{' + ($p -join ',') + '}'
  }
  $jlCfg = @{}
  try {
    foreach ($line in [System.IO.File]::ReadLines((Join-Path $rootDir 'decomp\cfg\jingluos.txt'))) {
      $ti = $line.IndexOf("`t")
      if ($ti -gt 0 -and $line.Substring(0, $ti) -match '^J[A-D]\d+$') { $jlCfg[$line.Substring(0, $ti)] = ($line.Substring($ti + 1) | ConvertFrom-Json) }
    }
  } catch {}
  # Acupoints come in two families. The eight ordinary ones are rolled from jingluos by hero level;
  # jingluosBiguan holds the four SPECIAL ones, which jingluosBiguanLock ties to a potential level
  # (the "fengdian dengji" the seclusion panel shows). The client reads them from a separate hero
  # field, jingluos_biguan, so both tables are needed here.
  $jlBiguanCfg = @{}
  try {
    foreach ($line in [System.IO.File]::ReadLines((Join-Path $rootDir 'decomp\cfg\jingluosBiguan.txt'))) {
      $ti = $line.IndexOf("`t")
      if ($ti -gt 0) { $jlBiguanCfg[$line.Substring(0, $ti)] = ($line.Substring($ti + 1) | ConvertFrom-Json) }
    }
  } catch {}
  $jlBiguanLock = @{}
  try {
    foreach ($line in [System.IO.File]::ReadLines((Join-Path $rootDir 'decomp\cfg\jingluosBiguanLock.txt'))) {
      $ti = $line.IndexOf("`t")
      if ($ti -gt 0) { $jlBiguanLock[$line.Substring(0, $ti)] = ($line.Substring($ti + 1) | ConvertFrom-Json) }
    }
  } catch {}
  # how many special acupoints a potential level opens: the lock rows are cumulative, so the answer
  # is simply how many of them the level has already reached
  function H-JlBiguanCount($peak) {
    $n = 0
    foreach ($k in @('1', '2', '3', '4')) {
      $r = $jlBiguanLock[$k]
      if ($r -and [int]$peak -ge [int]$r.potentialLevel) { $n++ }
    }
    return $n
  }
  # random acupoint (cfg weight), avoiding the ones the hero already has
  function H-JlRoll($exclude, $grades, $tbl) {
    $src = $jlCfg; if ($tbl) { $src = $tbl }
    $pool = @($src.Values | Where-Object { $exclude -notcontains [string]$_.tid -and [int]$_.weight -gt 0 -and (-not $grades -or $grades.IndexOf(([string]$_.tid).Substring(1, 1)) -ge 0) })
    if ($pool.Count -eq 0) { $pool = @($src.Values | Where-Object { $exclude -notcontains [string]$_.tid }) }
    if ($pool.Count -eq 0) { $pool = @($src.Values) }
    if ($pool.Count -eq 0) { return 'JD000' }
    $tot = 0; foreach ($p in $pool) { $tot += [Math]::Max(1, [int]$p.weight) }
    $r = $rng.Next([Math]::Max(1, $tot))
    foreach ($p in $pool) { $r -= [Math]::Max(1, [int]$p.weight); if ($r -lt 0) { return [string]$p.tid } }
    return [string]$pool[0].tid
  }
  # make sure a hero has what its level unlocks: one acupoint per cfg jingluoInterval levels (max 8),
  # the biguan (seclusion) track from level 105. Returns $true when the save changed.
  function H-HeroEnsure($st, $tid, $level) {
    $chg = $false
    $c = $null; if ($heroCfg) { $c = $heroCfg[[string]$tid] }
    $iv = 15; if ($c -and $c.jingluoInterval) { $iv = [int]$c.jingluoInterval }
    $want = [Math]::Min(8, [int][Math]::Floor([int]$level / $iv))
    $cur = @(); $o = H-BagObj $st 'jl' $tid; if ($o) { $cur = @($o) }
    if ($cur.Count -lt $want -and $jlCfg.Count -gt 0) {
      while ($cur.Count -lt $want) { $cur += [pscustomobject]@{ tid = (H-JlRoll @($cur | ForEach-Object { [string]$_.tid })); level = $script:jlLvCap; exp = 0 } }
      H-BagPut $st 'jl' $tid @($cur); $chg = $true
    }
    if ([int]$level -ge 105 -and -not (H-BagObj $st 'bg' $tid)) { H-BagPut $st 'bg' $tid ([pscustomobject]@{ stage = 1; level = 0; exp = 0 }); $chg = $true }
    # SPECIAL acupoints: the potential level (biguan.level, the "fengdian dengji" on the seclusion
    # panel) opens them one by one. They live in their own bag so the ordinary eight stay untouched.
    $bgo = H-BagObj $st 'bg' $tid
    $peak = 0; if ($bgo -and ($bgo.PSObject.Properties.Name -contains 'level')) { $peak = [int]$bgo.level }
    $want2 = H-JlBiguanCount $peak
    $cur2 = @(); $o2 = H-BagObj $st 'jlb' $tid; if ($o2) { $cur2 = @($o2 | Where-Object { $_ }) }
    if ($cur2.Count -lt $want2 -and $jlBiguanCfg.Count -gt 0) {
      while ($cur2.Count -lt $want2) {
        $cur2 += [pscustomobject]@{ tid = (H-JlRoll @($cur2 | ForEach-Object { [string]$_.tid }) $null $jlBiguanCfg); level = $script:jlLvCap; exp = 0 }
      }
      H-BagPut $st 'jlb' $tid @($cur2); $chg = $true
    }
    # every acupoint sits at the level cap: entries written before that rule (or by an old save)
    # are lifted here, so ordinary and special ones behave the same on old and new saves
    $bmp = $false
    foreach ($c1 in @($cur)) { if ($c1 -and [int]$c1.level -lt $script:jlLvCap) { $c1.level = $script:jlLvCap; $c1.exp = 0; $bmp = $true } }
    if ($bmp) { H-BagPut $st 'jl' $tid @($cur); $chg = $true }
    $bmp2 = $false
    foreach ($c2 in @($cur2)) { if ($c2 -and [int]$c2.level -lt $script:jlLvCap) { $c2.level = $script:jlLvCap; $c2.exp = 0; $bmp2 = $true } }
    if ($bmp2) { H-BagPut $st 'jlb' $tid @($cur2); $chg = $true }
    return $chg
  }
  # a hero leaves the save (consumed for jingluo exp / passed its exp on): free its gear, slots and bags
  function H-RemoveHero($st, $tid) {
    $t = [string]$tid
    $st.xheroes = @(@($st.xheroes) | Where-Object { $_ -and [string]$_ -ne $t })
    $freed = @{ equips = @(); skills = @() }
    foreach ($e in @($st.equips)) { if ($e -and $e.hid -and [string]$e.hid -eq $t) { $e.hid = ''; $freed.equips += $e } }
    foreach ($x in @($st.skills)) { if ($x -and ($x.PSObject.Properties.Name -contains 'hid') -and [string]$x.hid -eq $t) { $x.hid = ''; $freed.skills += $x } }
    $ns = @(); foreach ($s in @($st.slots)) { if ($s -and [string]$s -eq $t) { $ns += , $null } else { $ns += , $s } }
    $st.slots = $ns
    foreach ($b in @('hlv', 'hexp', 'jl', 'bg', 'rd', 'aw', 'tlv', 'xst')) {
      if (($st.PSObject.Properties.Name -contains $b) -and $st.$b -and ($st.$b.PSObject.Properties.Name -contains $t)) { $st.$b.PSObject.Properties.Remove($t) }
    }
    return $freed
  }
  $bgRows = @{}
  function H-BiguanRows($stage) {
    $k = [string]$stage
    if (-not $bgRows.ContainsKey($k)) { $bgRows[$k] = H-CfgRow 'biguan' $k }
    return $bgRows[$k]
  }
  # potential points: every stage-2 row cleared pays its cfg "potential" (30 over the 20 rows), every
  # stage-3 level spends "addPotential" of them and raises the peak level by one. potentialLevel is the
  # number of stage-3 levels done (only possible after reincarnation); potentialValue is what is left.
  function H-BiguanPotential($bg) {
    if (-not $bg) { return @{ level = 0; value = 0 } }
    $stg = 1; if (H-Has $bg 'stage') { $stg = [int]$bg.stage }
    $lv = 0; if (H-Has $bg 'level') { $lv = [int]$bg.level }
    if ($stg -lt 2) { return @{ level = 0; value = 0 } }
    $earn = 0
    $rows = @(H-BiguanRows 2)
    $done = 30
    if ($stg -eq 2) { $done = [Math]::Min(20, $lv) }
    for ($k = 0; $k -lt $done -and $k -lt $rows.Count; $k++) { $earn += [int]$rows[$k].potential }
    $pl = 0; $spent = 0
    if ($stg -ge 3) {
      $pl = $lv
      $r3 = H-BiguanRows 3
      $per = 1; if ($r3 -and $r3.addPotential) { $per = [Math]::Max(1, [int]$r3.addPotential) }
      $spent = $pl * $per
    }
    return @{ level = $pl; value = [Math]::Max(0, $earn - $spent) }
  }
  function H-BiguanFix($st) {
    # levels are 0-based. stage 1 and 2 hold 21 cfg rows (20 normal + the rounding row); stage 3 is the
    # endless chong opened by reincarnation. Only impossible values are clamped.
    if (-not (H-Has $st 'bg') -or -not $st.bg) { return $false }
    $chg = $false
    foreach ($pp in @($st.bg.PSObject.Properties)) {
      $bg = $pp.Value
      if (-not $bg) { continue }
      $stg = 1; if (H-Has $bg 'stage') { $stg = [int]$bg.stage }
      $lv = 0; if (H-Has $bg 'level') { $lv = [int]$bg.level }
      if ($stg -gt 3) { $bg.stage = 3; $chg = $true }
      elseif ($stg -lt 3 -and $lv -gt 20) { $bg.level = 20; $bg.exp = 0; $chg = $true }
      elseif ($stg -ge 3 -and $lv -lt 0) { $bg.level = 0; $chg = $true }
    }
    return $chg
  }
  function H-BiguanUp($st, $bg, $hid, $add) {
    # advance the seclusion track. Stage 1: 20 rows, then the rounding row -> stage 2. Stage 2: 20 rows,
    # then the rounding row (level 20); clearing it pays its item and turns the hero over into stage 3
    # (reincarnation: the marriage set switches to cfg newMarriageIds, see H-HeroGrow). Stage 3 is endless:
    # each level spends potential points, pays +1 peak level and rolls one random peak attribute.
    $usedT = @(); $note = ""
    $stage = [int]$bg.stage; $lvl = [int]$bg.level
    if ($stage -gt 3) { $stage = 3 }
    $rows = @(H-BiguanRows $stage)
    $row = $null
    if ($stage -eq 3) { $row = H-BiguanRows 3 } elseif ($lvl -lt $rows.Count) { $row = $rows[$lvl] }
    if (-not $row) { $row = $rows[$rows.Count - 1] }
    $ex = [int]$bg.exp + [int]$add
    $maxEx = [int]$row.maxExp
    if ($ex -ge $maxEx) {
      $need = @()
      if ($row.needItem -and $row.needItem.tid) { $need += $row.needItem }
      $ok = $true
      foreach ($ni in $need) {
        $nt = [string]$ni.tid; $nn = [int]$ni.num
        if ((H-BagGet $st.items $nt) -lt $nn) { $ok = $false }
      }
      if ($ok -and $stage -eq 3) {
        $pp = H-BiguanPotential $bg
        $per = 1; if ($row.addPotential) { $per = [Math]::Max(1, [int]$row.addPotential) }
        if ([int]$pp.value -lt $per) { $ok = $false; $note = "no potential" }
      }
      if (-not $ok) {
        $ex = $maxEx
        if (-not $note) { $note = "needItem missing" }
      } else {
        foreach ($ni in $need) {
          $nt = [string]$ni.tid; $nn = [int]$ni.num
          H-BagSet $st.items $nt ((H-BagGet $st.items $nt) - $nn); $usedT += $nt
        }
        $ex -= $maxEx
        if ($stage -eq 1) {
          if ($lvl -ge 19) { $bg.stage = 2; $bg.level = 0; $note = "promote to stage 2" }
          else { $bg.level = $lvl + 1 }
        } elseif ($stage -eq 2) {
          if ($lvl -ge 20) {
            # the rounding row is done: reincarnation
            $bg.stage = 3; $bg.level = 0; $note = "reincarnate"
          } else { $bg.level = $lvl + 1 }
        } else {
          # endless stage 3: one random peak attribute + one peak level per exp bar
          $ht = 'att'
          $hc = $null; if ($heroCfg) { $hc = $heroCfg[[string]$hid] }
          if ($hc -and $hc.heroType) { $ht = [string]$hc.heroType }
          $pool = @($row.$ht)
          if ($pool.Count -eq 0) { $pool = @($row.att) }
          $pick = $null; $tot = 0
          foreach ($q in $pool) { if ($q) { $tot += [Math]::Max(1, [int]$q.weight) } }
          if ($tot -gt 0) {
            $k = (Get-Random -Minimum 0 -Maximum $tot)
            foreach ($q in $pool) { $k -= [Math]::Max(1, [int]$q.weight); if ($k -lt 0) { $pick = $q; break } }
          }
          if (-not $pick -and $pool.Count -gt 0) { $pick = $pool[0] }
          if ($pick) {
            $lst = @(); if ((H-Has $bg 'add') -and $bg.add) { $lst = @($bg.add) }
            $lst += [pscustomobject]@{ name = [string]$pick.name; value = [double]$pick.value; sid = [string]$pick.sid }
            $bg | Add-Member -NotePropertyName add -NotePropertyValue @($lst) -Force
            $bg | Add-Member -NotePropertyName last -NotePropertyValue ([pscustomobject]@{ name = [string]$pick.name; value = [double]$pick.value; sid = [string]$pick.sid }) -Force
          }
          $bg.level = $lvl + 1; $note = "stage3 level"
        }
        $nr2 = $null
        if ([int]$bg.stage -eq 3) { $nr2 = H-BiguanRows 3 }
        elseif ([int]$bg.level -lt @(H-BiguanRows ([int]$bg.stage)).Count) { $nr2 = @(H-BiguanRows ([int]$bg.stage))[[int]$bg.level] }
        if ($nr2 -and [int]$nr2.maxExp -gt 0 -and $ex -ge [int]$nr2.maxExp) { $ex = [int]$nr2.maxExp - 1 }
      }
    }
    $bg.exp = $ex
    return [pscustomobject]@{ used = @($usedT); note = $note }
  }
  function H-AddAttr($flat, $ratio, $att, $value, $isRatio) {
    $a = [string]$att
    if ($isRatio) { $ratio[$a] = [double]$ratio[$a] + [double]$value } else { $flat[$a] = [double]$flat[$a] + [double]$value }
  }
  # is one marriage (yuanfen) active for this hero? hero: every group member deployed; equip / skill:
  # the hero wears it; formation: it is the active one; own_hero: every group member owned
  function H-MarriageOn($st, $tid, $mc) {
    $grp = @($mc.group | ForEach-Object { [string]$_ })
    if ($grp.Count -eq 0) { return $false }
    $ty = [string]$mc.type
    if ($ty -eq 'hero') {
      $sl = H-Slots $st
      $dep = @($sl | Where-Object { $_ })
      # the hero itself must be on the line-up; after that the zhuwei helpers count as members too
      if ($dep -notcontains [string]$tid) { return $false }
      for ($zi = 0; $zi -lt 8; $zi++) {
        $zv = [string](H-ZwGet $st 'zwH' $zi)
        if ($zv -and ($dep -notcontains $zv)) { $dep += $zv }
      }
      foreach ($g in $grp) { if ($dep -notcontains $g) { return $false } }
      return $true
    }
    if ($ty -eq 'own_hero') {
      $own = @($st.hero) + @($st.xheroes)
      foreach ($g in $grp) { if ($own -notcontains $g) { return $false } }
      return $true
    }
    if ($ty -eq 'equip') {
      $mine = @($st.equips | Where-Object { $_ -and $_.hid -and [string]$_.hid -eq [string]$tid } | ForEach-Object { [string]$_.tid })
      foreach ($g in $grp) { if ($mine -notcontains $g) { return $false } }
      return $true
    }
    if ($ty -eq 'skill') {
      $mine = @($st.skills | Where-Object { $_ -and ($_.PSObject.Properties.Name -contains 'hid') -and [string]$_.hid -eq [string]$tid } | ForEach-Object { [string]$_.tid })
      $hc = $null; if ($heroCfg) { $hc = $heroCfg[[string]$tid] }
      if ($hc -and $hc.skillId) { $mine += [string]$hc.skillId }
      foreach ($g in $grp) { if ($mine -notcontains $g) { return $false } }
      return $true
    }
    if ($ty -eq 'formation') {
      $ft = ''
      foreach ($f in @($st.forms)) { if ($f -and ($st.PSObject.Properties.Name -contains 'fid') -and [string]$f.id -eq [string]$st.fid) { $ft = [string]$f.tid } }
      return ($grp -contains $ft)
    }
    return $false
  }
  # everything the growth systems give one hero: flat adds, ratio adds (x the hero's own stat), value,
  # and the JSON blocks the client reads (jingluos / biguan / rendu / awake / fmids)
  # "talent martial +N" from a marriage / awakening: cfg.marriages[].skillBonus gives extra levels
  # to the hero's innate skill. The attribute side of a marriage was applied but this field was
  # never read, so every awakening that advertises the talent-martial bonus did nothing. Summed
  # over the ACTIVE marriages (same selection and H-MarriageOn gate the benefits use).
  function H-MarriageSkillBonus($st, $tid) {
    if (-not $st) { return 0 }
    $c = $null; if ($heroCfg) { $c = $heroCfg[[string]$tid] }
    if (-not $c) { return 0 }
    $mids = @()
    $bg = H-BagObj $st 'bg' $tid
    if ($bg -and [int]$bg.stage -ge 3 -and $c.newMarriageIds) { $mids = @($c.newMarriageIds) }
    elseif ($c.marriageIds) { $mids = @($c.marriageIds) }
    $aw = H-BagObj $st 'aw' $tid
    if ($aw) {
      $ac = H-CfgRow 'heroAwake' $tid
      if ($ac) {
        $nb = @($ac.normalBonus); $an = 0
        if (H-Has $aw 'n') { $an = [int]$aw.n }
        for ($k = 0; $k -lt $an -and $k -lt $nb.Count; $k++) { if ($nb[$k] -and $nb[$k].marriageId) { $mids += [string]$nb[$k].marriageId } }
      }
    }
    $sum = 0
    foreach ($mid in $mids) {
      if (-not $mid) { continue }
      $mc = H-CfgRow 'marriages' ([string]$mid)
      if (-not $mc) { continue }
      if (-not (H-MarriageOn $st $tid $mc)) { continue }
      if (H-Has $mc 'skillBonus') { $sum += [int]$mc.skillBonus }
    }
    return $sum
  }
  function H-HeroGrow($st, $tid) {
    $flat = @{}; $ratio = @{}; $val = 0; $gr = @{}; $fb = @{}
    $main5 = @('hp', 'ap', 'mp', 'dex', 'dp')
    # rendu / biguan stage 1 / awake fixed values are also collected into $fb so H-HeroJ can fold
    # them into the hero's own stat (they then take the percentage systems) when fsBase is on
    function AddFlatBase($att, $value, $isRatio) {
      H-AddAttr $flat $ratio $att $value $isRatio
      if ($script:fsBase -and -not $isRatio) {
        $an = [string]$att
        if ($main5 -contains $an) { $fb[$an] = [double]$fb[$an] + [double]$value }
      }
    }
    $c = $null; if ($heroCfg) { $c = $heroCfg[[string]$tid] }
    $jp = @()
    $script:srcLbl = 'jingluo'
    foreach ($j in @(H-BagObj $st 'jl' $tid)) {
      if (-not $j) { continue }
      $jc = $jlCfg[[string]$j.tid]; if (-not $jc) { continue }
      $ty = [string]$jc.type; $bv = [int][Math]::Round([double]$jc.benefit.$ty * [int]$j.level)
      H-AddAttr $flat $ratio $ty $bv $false
      $val += [int]$jc.value * [int]$j.level
      $jp += '{"tid":"' + $j.tid + '","level":' + [int]$j.level + ',"exp":' + [Math]::Round([double]$j.exp, 2) + ',"benefit":{"' + $ty + '":' + $bv + '}}'
    }
    # the special acupoints are a SECOND array: the client cross-fades between hero.jingluos and
    # hero.jingluos_biguan with the arrows on the jingmai page, and a slot only renders unlocked
    # when its entry is present. Emitted as a JSON array so index 1..n lines up in Lua.
    $jp2 = @()
    foreach ($j in @(H-BagObj $st 'jlb' $tid)) {
      if (-not $j) { continue }
      $jc = $jlBiguanCfg[[string]$j.tid]; if (-not $jc) { continue }
      $ty = [string]$jc.type; $bv = [int][Math]::Round([double]$jc.benefit.$ty * [int]$j.level)
      H-AddAttr $flat $ratio $ty $bv $false
      $val += [int]$jc.value * [int]$j.level
      $jp2 += '{"tid":"' + $j.tid + '","level":' + [int]$j.level + ',"exp":' + [Math]::Round([double]$j.exp, 2) + ',"benefit":{"' + $ty + '":' + $bv + '}}'
    }
    $script:srcLbl = 'biguan'
    $bg = H-BagObj $st 'bg' $tid
    # biguan.attrs is what the seclusion panel prints for the stage-2/3 total bonus (cl_src.lua 386335,
    # 546346 read md.heroes[tid].biguan.attrs[attrName] and pass the value to getBiguanAttStr).
    # Without it updateBiguan throws "attempt to index field 'attrs'" and every bonus row stays blank.
    $bgA = @{}
    # HeroDetailBiguanHelpView builds its stage-3 total bonus list from a FIXED list of ten attribute
    # names (cl_src.lua 379207-379237) and reads md.heroes[tid].biguan.attrs[name] for each one.
    # A name the server omits arrives as nil, getBiguanAttStr then does arithmetic on nil and the
    # whole slot loop dies, leaving the panel completely blank. Seed every name with 0 so the
    # client always gets a number, whichever ones this hero actually rolled.
    foreach ($bn in @('lianji', 'xixue', 'zhansha', 'podan', 'tuxi', 'hunhou', 'huti', 'poji', 'houjia', 'jianding')) { $bgA[$bn] = 0.0 }
    $bgJ = '{"stage":0,"level":0,"exp":0,"last3rdAdd":[],"attrs":{}}'
    if ($bg) {
      $ht = 'att'; if ($c -and $c.heroType) { $ht = [string]$c.heroType }
      for ($s = 1; $s -le 2; $s++) {
        $rows = @(H-BiguanRows $s)
        $stg0 = [int]$bg.stage; $lvl0 = [int]$bg.level; $done = 0
        if ($stg0 -gt $s) { $done = $rows.Count }
        elseif ($stg0 -eq $s) { $done = [int]$lvl0 }
        if ($s -eq 2 -and $stg0 -ge 3) { $done = $rows.Count }
        if ($done -gt $rows.Count) { $done = $rows.Count }
        for ($k = 0; $k -lt $done -and $k -lt $rows.Count; $k++) {
          foreach ($pr in @($rows[$k].$ht)) {
            if ($pr -and @($pr).Count -ge 2) {
              # stage 1 pays flat points ("attribute up"); stage 2 pays GROWTH ("growth +0.15"): the
              # per-level increment, so it is multiplied by the hero's (level + tp + peak - 1) later
              if ($s -eq 2) { $gr[[string]$pr[0]] = [double]$gr[[string]$pr[0]] + [double]$pr[1] }
              else { AddFlatBase $pr[0] $pr[1] $false }
              $bgA[[string]$pr[0]] = [double]$bgA[[string]$pr[0]] + [double]$pr[1]
            }
          }
        }
      }
      if ($bg.PSObject.Properties.Name -contains 'add') {
        foreach ($sa in @($bg.add)) {
          if ($sa -and $sa.name) {
            H-AddAttr $flat $ratio $sa.name $sa.value $false
            $bgA[[string]$sa.name] = [double]$bgA[[string]$sa.name] + [double]$sa.value
          }
        }
      }
      # last3rdAdd: [1] = the random peak attribute just gained, [2] = the peak levels just gained
      $l3 = '[]'; if (($bg.PSObject.Properties.Name -contains 'last') -and $bg.last) { $l3 = '[{"name":"' + $bg.last.name + '","value":' + [double]$bg.last.value + ',"sid":"' + $bg.last.sid + '"},1]' }
      $bgP = @()
      foreach ($bk in @($bgA.Keys)) { $bgP += ('"' + [string]$bk + '":' + [double]$bgA[$bk]) }
      $bgJ = '{"stage":' + [int]$bg.stage + ',"level":' + [int]$bg.level + ',"exp":' + [int]$bg.exp + ',"last3rdAdd":' + $l3 + ',"attrs":{' + ($bgP -join ',') + '}}'
    }
    $script:srcLbl = 'rendu'
    $rd = H-BagObj $st 'rd' $tid
    $rv = @{ ren_tp = 1; ren_level = 0; du_tp = 1; du_level = 0 }
    if ($rd) {
      foreach ($k in @('ren_tp', 'ren_level', 'du_tp', 'du_level')) { if ($null -ne $rd.$k) { $rv[$k] = [int]$rd.$k } }
      $rc = H-CfgRow 'heroRendu' $tid
      if ($rc) {
        foreach ($u in @('ren', 'du')) {
          $pages = @($rc.$u)
          for ($p = 1; $p -le $rv[$u + '_tp'] -and $p -le $pages.Count; $p++) {
            $n = 6; if ($p -eq $rv[$u + '_tp']) { $n = $rv[$u + '_level'] }
            $ent = @($pages[$p - 1])
            for ($k = 0; $k -lt $n -and $k -lt $ent.Count; $k++) { AddFlatBase $ent[$k].att $ent[$k].value ([string]$ent[$k].type -ne 'v') }
          }
        }
      }
    }
    $rdJ = '{"ren_tp":' + $rv.ren_tp + ',"ren_level":' + $rv.ren_level + ',"du_tp":' + $rv.du_tp + ',"du_level":' + $rv.du_level + ',"ex_benefit":{}}'
    $script:srcLbl = 'awake'
    $aw = H-BagObj $st 'aw' $tid
    $an = 0; $ap2 = 0; $awM = @()
    if ($aw) {
      $an = [int]$aw.n; $ap2 = [int]$aw.p
      $ac = H-CfgRow 'heroAwake' $tid
      if ($ac) {
        $nb = @($ac.normalBonus)
        for ($k = 0; $k -lt $an -and $k -lt $nb.Count; $k++) {
          foreach ($b in @($nb[$k].bonus)) { if ($b) { AddFlatBase $b.att $b.value ([string]$b.type -ne 'v') } }
          if ($nb[$k].marriageId) { $awM += [string]$nb[$k].marriageId }
        }
        $pb = @($ac.perfectBonus)
        for ($k = 0; $k -lt $ap2 -and $k -lt $pb.Count; $k++) { foreach ($b in @($pb[$k])) { if ($b) { AddFlatBase $b.att $b.value ([string]$b.type -ne 'v') } } }
      }
    }
    $awJ = '{"normal_level":' + $an + ',"perfect_level":' + $ap2 + ',"marriages":[' + (($awM | ForEach-Object { '"' + $_ + '"' }) -join ',') + ']}'
    $mids = @()
    if ($c) {
      if ($bg -and [int]$bg.stage -ge 3 -and $c.newMarriageIds) { $mids = @($c.newMarriageIds) } elseif ($c.marriageIds) { $mids = @($c.marriageIds) }
    }
    $script:srcLbl = 'marriage'
    $act = @()
    foreach ($mid in (@($mids) + @($awM))) {
      if (-not $mid) { continue }
      $mc = H-CfgRow 'marriages' ([string]$mid)
      if (-not $mc -or -not (H-MarriageOn $st $tid $mc)) { continue }
      $act += [string]$mid
      if ($mc.benefit) { foreach ($bp in $mc.benefit.PSObject.Properties) { H-AddAttr $flat $ratio $bp.Name $bp.Value ($main5 -contains $bp.Name) } }
    }
    $fmJ = '[' + (($act | ForEach-Object { '"' + $_ + '"' }) -join ',') + ']'
    # worn soul stones (attack one first): plain values add up, percentages scale the hero's own stat
    $oids = @()
    $script:srcLbl = 'soulstone'
    if ($st.PSObject.Properties.Name -contains 'ss') {
      foreach ($s in @($st.ss | Where-Object { $_ -and [string]$_.hid -eq [string]$tid } | Sort-Object tid)) {
        $oids += '"' + $s.id + '"'
        $sub = H-StoneSub $s.tid
        foreach ($a in @($s.at)) { $r = H-StoneRow $sub $a.t; if ($r) { H-AddAttr $flat $ratio $r.attrName $a.v ([string]$r.attrType -ne 'value') } }
      }
    }
    # skill "jinjie": the tp benefit and the free attribute of the innate skill and of the worn skills
    # equipped koujue (mi jue): the three slots of this hero, each one giving its cfg attr at the
    # level stored in the save's kjl map. "percent" rows scale the hero stat, "value" rows add flat;
    # hard / random are decimal probabilities, so they are always flat.
    $script:srcLbl = 'koujue'
    $kjsArr = @()
    if ($st -and (H-Has $st 'kjs')) {
      # the koujue worn by THIS hero: find its deploy slot, then the koujue assigned to that slot
      $dsl = @(H-Slots $st)
      for ($di = 0; $di -lt 7 -and $di -lt $dsl.Count; $di++) {
        if ($dsl[$di] -and ([string]$dsl[$di] -eq [string]$tid)) { $kjsArr = @($st.kjs); break }
      }
      if ($kjsArr.Count -gt 0) {
        $dj = @($dsl); $kjsArr = @($kjsArr[$dj.IndexOf([string]$tid)])
      }
    }
    if ($kjsArr.Count -gt 0) {
      foreach ($kid in $kjsArr) {
        if (-not $kid) { continue }
        $ktid = ([string]$kid -split '#')[0]
        if ($ktid -notmatch '^koujue\d') { continue }
        $kc = H-CfgRow 'koujue' $ktid
        if (-not $kc -or -not $kc.attr -or -not $kc.levels) { continue }
        $kv = 1
        if ((H-Has $st 'kjl') -and (H-Has $st.kjl $ktid)) { $kv = [Math]::Max(1, [int]$st.kjl.$ktid) }
        $kval = H-KoujueVal $ktid $kid
        if ($kval -le 0) { continue }
        $kattr = [string]$kc.attr
        $kratio = ([string]$kc.type -eq 'percent') -and ($kattr -ne 'hard') -and ($kattr -ne 'random')
        H-AddAttr $flat $ratio $kattr $kval $kratio
      }
    }
    $script:srcLbl = 'skilltp'
    $skl = @()
    $itid = H-InnateTid $tid
    if ($itid) { $skl += [pscustomobject]@{ tid = $itid; tp = (H-BagObj $st 'ttp' $tid); fa = (H-BagObj $st 'tfa' $tid) } }
    foreach ($s in @($st.skills)) { if ($s -and (H-Has $s 'hid') -and [string]$s.hid -eq [string]$tid) { $skl += $s } }
    foreach ($s in $skl) {
      $stp = 0; if (H-Has $s 'tp') { $stp = [int]$s.tp }
      if ($stp -gt 0) { $tb = H-SkillTpBen $s.tid $stp; if ($tb.type -and $tb.sum) { H-AddAttr $flat $ratio $tb.type $tb.sum $false } }
      if ((H-Has $s 'fa') -and $s.fa.type) { H-AddAttr $flat $ratio $s.fa.type $s.fa.num $false }
    }
    return @{ flat = $flat; ratio = $ratio; val = $val; gr = $gr; fb = $fb; jlJ = ('[' + ($jp -join ',') + ']'); jl2J = ('[' + ($jp2 -join ',') + ']'); bgJ = $bgJ; rdJ = $rdJ; awJ = $awJ; fmJ = $fmJ; oidJ = ('[' + ($oids -join ',') + ']') }
  }
  # hero object; stats come from the decoded cfg (decomp\cfg\heroes.txt): base + growth * (level - 1).
  # Without the cfg dump, fall back to generic per-grade numbers.
  function H-HeroJ($tid, $id, $level, $exp, $eids, $bonus, $xnOn = $false) {
    if (-not $eids) { $eids = '[]' }
    # breakthrough level has to be known before the stats: the client's HeroUtils.getBaseAttributeValue
    # grows a stat by (level + tpLevel - 1), not (level - 1)
    $tp0 = 0
    if ($script:cur) { try { $tpo = H-BagObj $script:cur 'htp' $tid; if ($tpo) { $tp0 = [int]$tpo } } catch {} }
    # peak level (from stage-3 seclusion) counts as extra hero levels: "each peak level adds one level"
    $pl0 = 0; $pv0 = 0
    if ($script:cur) { try { $bgp = H-BagObj $script:cur 'bg' $tid; if ($bgp) { $ppq = H-BiguanPotential $bgp; $pl0 = [int]$ppq.level; $pv0 = [int]$ppq.value } } catch {} }
    $n = [int]$level + [int]$tp0 + [int]$pl0 - 1
    $c = $null
    if ($heroCfg) { $c = $heroCfg[[string]$tid] }
    if ($c) {
      $hp = [int][Math]::Round($c.hp + $c.growth.hp * $n); $ap = [int][Math]::Round($c.ap + $c.growth.ap * $n)
      $mp = [int][Math]::Round($c.mp + $c.growth.mp * $n); $dex = [int][Math]::Round($c.dex + $c.growth.dex * $n)
      $dp = [int][Math]::Round($c.dp + $c.growth.dp * $n); $val = [int][Math]::Round($c.value + $c.growth.value * $n)
      $zq = [int][Math]::Round($c.zhenqi + $c.growth.zhenqi * $n); $wx = [int][Math]::Round($c.wuxing)
      $hr = [int][Math]::Round($c.hr); $dr = [int][Math]::Round($c.dr); $crr = [int][Math]::Round($c.crr); $chr = [int][Math]::Round($c.chr); $cm = [int][Math]::Round($c.cm)
    } else {
      $m = 1.0
      $g = ([string]$tid).Substring(1, 1)
      if ($g -eq 'C') { $m = 1.2 }
      if ($g -eq 'B') { $m = 1.5 }
      if ($g -eq 'A') { $m = 2.0 }
      $m = $m * (1 + 0.1 * $n)
      $hp = [int](210 * $m); $ap = [int](90 * $m); $mp = [int](72 * $m); $dex = [int](50 * $m); $dp = [int](20 * $m)
      $val = $hp + $ap + $mp + $dex + $dp; $zq = 100; $wx = 1
      $hr = 36; $dr = 1; $crr = 3; $chr = 3; $cm = 115
    }
    # growth systems (jingluo / biguan / rendu / awake / marriages): ratio adds scale the hero's own stat
    $grow = $null
    if ($script:cur) { try { $grow = H-HeroGrow $script:cur $tid } catch { H-Log "hero grow $tid failed: $($_.Exception.Message)" } }
    if (-not $bonus) { $bonus = @{} }
    # special-training gains (xiulian_status) count as flat bonuses on every attribute they cover
    $xsr = $null
    if ($script:xst -and ($script:xst.PSObject.Properties.Name -contains [string]$tid)) { $xsr = $script:xst.([string]$tid) }
    $own = @{ hp = $hp; ap = $ap; mp = $mp; dex = $dex; dp = $dp }
    # equip MAIN attribute folded into the base (opt-in): then the ratio bucket multiplies it as well
    if ($script:eqBase) {
      foreach ($a in @('hp', 'ap', 'mp', 'dex', 'dp')) {
        if ($bonus.ContainsKey('base_' + $a)) { $own[$a] = [double]$own[$a] + [double]$bonus['base_' + $a] }
      }
    }
    # stage-2 seclusion pays growth points: they grow the base before the percentage bucket applies
    if ($grow -and $grow.gr) {
      foreach ($a in @('hp', 'ap', 'mp', 'dex', 'dp')) { if ($null -ne $grow.gr[$a]) { $own[$a] = [double]$own[$a] + [double]$grow.gr[$a] * [int]$n } }
    }
    # rendu / biguan stage 1 / awake fixed values: folded into the base too (opt-out WXQ_FSBASE=0)
    if ($grow -and $grow.fb) {
      foreach ($a in @('hp', 'ap', 'mp', 'dex', 'dp')) { if ($null -ne $grow.fb[$a]) { $own[$a] = [double]$own[$a] + [double]$grow.fb[$a] } }
    }
    $tot = @{}
    foreach ($a in @('hp', 'ap', 'mp', 'dex', 'dp')) {
      $r = [double]$bonus['r_' + $a]; $f = [double]$bonus[$a]
      if ($grow) { $r += [double]$grow.ratio[$a]; $f += [double]$grow.flat[$a] }
      if ($grow -and $grow.fb -and $null -ne $grow.fb[$a]) { $f -= [double]$grow.fb[$a] }
      if ($xsr -and $null -ne $xsr.$a) { $f += [double]$xsr.$a }
      $tot[$a] = [int][Math]::Round($own[$a] * (1 + $r) + $f)
      $val = $val + [int][Math]::Round($own[$a] * $r + $f)
    }
    $hp = $tot.hp; $ap = $tot.ap; $mp = $tot.mp; $dex = $tot.dex; $dp = $tot.dp
    # heroine + worn heroine-equip bonuses, one flat map reused for the main five, the secondary
    # (hr/dr/chr/crr/cm) and the special attributes (podan/lianji/zhansha/...) further below.
    # The suit-only keys (yuanwu/juexue/juling) are not hero attributes and are dropped here.
    $xb = @{}
    if ($xnOn -and -not $script:xnOff -and $script:cur) {
      $xb = H-XnFlat $script:cur
      $xeq = @{}; if ((H-Has $script:cur 'curXn') -and $script:cur.curXn) { $xeq = H-XeFlat $script:cur ([string]$script:cur.curXn) }
      foreach ($k in @($xeq.Keys)) { $xb[$k] = [double]$xb[$k] + [double]$xeq[$k] }
      foreach ($k in @('yuanwu', 'juexue', 'juling')) { if ($xb.ContainsKey($k)) { $xb.Remove($k) } }
      if ($xb.Count -gt 0) {
        foreach ($k in @($xb.Keys)) {
          if ($k -eq 'hp') { $hp = [int][Math]::Round($hp + [double]$xb[$k]) }
          elseif ($k -eq 'ap') { $ap = [int][Math]::Round($ap + [double]$xb[$k]) }
          elseif ($k -eq 'mp') { $mp = [int][Math]::Round($mp + [double]$xb[$k]) }
          elseif ($k -eq 'dex') { $dex = [int][Math]::Round($dex + [double]$xb[$k]) }
          elseif ($k -eq 'dp') { $dp = [int][Math]::Round($dp + [double]$xb[$k]) }
        }
        $val = $val + [int][Math]::Round([double]$xb['hp'] + [double]$xb['ap'] + [double]$xb['mp'] + [double]$xb['dex'] + [double]$xb['dp'])
      }
    }
    $sec = @{ hr = $hr; dr = $dr; crr = $crr; chr = $chr; cm = $cm }
    foreach ($a in @('hr', 'dr', 'crr', 'chr', 'cm')) {
      $f = [double]$bonus[$a]; if ($grow) { $f += [double]$grow.flat[$a] }
      if ($xsr -and $null -ne $xsr.$a) { $f += [double]$xsr.$a }
      if ($xb.Count -gt 0 -and $null -ne $xb[$a]) { $f += [double]$xb[$a] }
      $sec[$a] = [int][Math]::Round($sec[$a] + $f)
    }
    $hr = $sec.hr; $dr = $sec.dr; $crr = $sec.crr; $chr = $sec.chr; $cm = $sec.cm
    if ($grow) { $val = $val + [int]$grow.val }
    $jlJ = '[]'; $jl2J = '[]'; $bgJ = '{"stage":0,"level":0,"exp":0,"last3rdAdd":[]}'; $rdJ = '{"ren_tp":1,"ren_level":0,"du_tp":1,"du_level":0,"ex_benefit":{}}'; $awJ = '{"normal_level":0,"perfect_level":0,"marriages":[]}'; $fmJ = '[]'
    $oidJ = '[]'
    if ($grow) { $jlJ = $grow.jlJ; $jl2J = $grow.jl2J; $bgJ = $grow.bgJ; $rdJ = $grow.rdJ; $awJ = $grow.awJ; $fmJ = $grow.fmJ; $oidJ = $grow.oidJ }
    # special attributes (the "dianfeng shuxing" popup adds numbers to every one of them, so none may be missing)
    $sp = @()
    foreach ($a in @('lianji', 'xixue', 'zhansha', 'podan', 'tuxi', 'hunhou', 'huti', 'poji', 'houjia', 'jianding', 'hard', 'random', 'skill_add_rate', 'skill_add_ap', 'absorb_add_rate', 'absorb_add_dp', 'absorb_del_rate', 'absorb_del_dp')) {
      $f = [double]$bonus[$a]; if ($grow) { $f += [double]$grow.flat[$a] }
      # xiulian (special training) is deliberately NOT folded in here: the client's own attribute
      # popup adds xiulian_status on top of the value it receives, so adding it here made the panel
      # show skill_add_ap 340 and skill_add_rate 390 instead of the real 170 / 220 (user report
      # 2026-12-12). The battle units add it back themselves in H-XiuSp, so combat is unchanged.
      # the heroine and her worn pieces give special attributes too (the yuehua set is +podan on
      # every part), and the popup shows them on the hero, so they must be added here as well
      if ($xb.Count -gt 0 -and $null -ne $xb[$a]) { $f += [double]$xb[$a] }
      # hard (jingang) and random (wuxu) are probabilities stored as 0..1 decimals, not point values:
      # rounding them to an integer destroys every source (gems 0.02..0.52, marriage 0.08..0.4).
      if ($a -eq 'hard' -or $a -eq 'random') { $sp += '"' + $a + '":' + [Math]::Round($f, 4) }
      else { $sp += '"' + $a + '":' + [int][Math]::Round($f) }
    }
    $spJ = ($sp -join ',') + ',"potentialLevel":' + [int]$pl0 + ',"potentialValue":' + [int]$pv0
    # innate skill from cfg (skillId); the detail view needs tid/level/tpLevel on it
    $skillJ = '{}'
    # the four "wuxue zongshi" heroes: final art does not match the placeholder cfg, so their innate
    # skills follow the art (HA051 Huang Chang, HA053 Qingqing, HA056 Sanbao eunuch)
    $skTid = H-InnateTid $tid
    if ($skTid) {
      # the innate skill is a full skill object (benefit/growth/weight/power/value): the skill detail popup
      # calls setPower on it. Its level lives in the save's tlv bag (hero tid -> level).
      $tl = 1
      if ($script:tlv -and ($script:tlv.PSObject.Properties.Name -contains [string]$tid)) { $tl = [int]$script:tlv.([string]$tid) }
      # marriage / awakening grants extra levels on top of the fed-in talent level
      $tl = $tl + (H-MarriageSkillBonus $script:cur $tid)
      $itp = 0; $ifa = $null
      if ($script:cur) { $v = H-BagObj $script:cur 'ttp' $tid; if ($v) { $itp = [int]$v }; $ifa = H-BagObj $script:cur 'tfa' $tid }
      $skillJ = (H-SkillJ ([pscustomobject]@{ id = ('SK' + $tid); tid = $skTid; level = $tl; tp = $itp; fa = $ifa })).Replace('"hid":""', ('"hid":"' + $tid + '"'))
    }
    # training-ground gains (shown by the client on top of the base stats) and the "neixiu" (ren/du) block
    $xs = $null
    if ($script:xst -and ($script:xst.PSObject.Properties.Name -contains [string]$tid)) { $xs = $script:xst.([string]$tid) }
    $xp = @()
    foreach ($xa in @('hp', 'ap', 'mp', 'dex', 'dp', 'hr', 'dr', 'chr', 'crr', 'cm', 'skill_add_rate', 'skill_add_ap', 'absorb_add_rate', 'absorb_add_dp', 'absorb_del_rate', 'absorb_del_dp')) {
      $xv = 0; if ($xs -and $null -ne $xs.$xa) { $xv = [int]$xs.$xa }
      $xp += ('"' + $xa + '":' + $xv)
    }
    $xsJ = '{' + ($xp -join ',') + ',"used_shengwang":0,"success_chance":1}'
    $sidsJ = '{}'
    if ($script:hsids -and $script:hsids.ContainsKey([string]$tid)) {
      $sidsJ = '[' + ((@($script:hsids[[string]$tid]) | ForEach-Object { if ($_) { '"' + $_ + '"' } else { 'null' } }) -join ',') + ']'
    }
    # hero id must be the tid string: the client puts hero.id into the slots array (set-slots, combat result)
    return '{"id":"' + $tid + '","tid":"' + $tid + '","level":' + $level + ',"exp":' + $exp + ',"tpLevel":' + $tp0 + ',"star":1,"hp":' + $hp + ',"ap":' + $ap + ',"mp":' + $mp + ',"dex":' + $dex + ',"dp":' + $dp + ',"zhenqi":' + $zq + ',"wuxing":' + $wx + ',"hr":' + $hr + ',"dr":' + $dr + ',"crr":' + $crr + ',"chr":' + $chr + ',"cm":' + $cm + ',"value":' + $val + ',"eids":' + $eids + ',"biguan":' + $bgJ + ',"awake":' + $awJ + ',"equip_suits":{},"xiulian_status":' + $xsJ + ',"rendu":' + $rdJ + ',"fmids":' + $fmJ + ',"sids":' + $sidsJ + ',"skill":' + $skillJ + ',"jingluos":' + $jlJ + ',"jingluos_biguan":' + $jl2J + ',"oids":' + $oidJ + ',' + $spJ + '}'
  }
  # ids of the equips worn by one hero: the client's equip list checks hero.eids
  function H-Eids($st, $tid) {
    $p = @()
    foreach ($e in @($st.equips)) { if ($e -and $e.hid -and ([string]$e.hid -eq [string]$tid)) { $p += ('"' + $e.id + '"') } }
    return '[' + ($p -join ',') + ']'
  }
  # sum of the worn equips' main attribute, added on top of the hero's own stats
  # sum of what the worn equips give: main attribute, extra attributes, gems, zhulian
  function H-EquipBonus($st, $tid) {
    $b = @{}
    $main5 = @('hp', 'ap', 'mp', 'dex', 'dp')
    $worn = @($st.equips | Where-Object { $_ -and $_.hid -and ([string]$_.hid -eq [string]$tid) })
    $wornT = @($worn | ForEach-Object { [string]$_.tid })
    foreach ($e in $worn) {
      if ($e.mt -and $e.attr) {
        $k = [string]$e.mt
        if ($main5 -contains $k) {
          if ($script:eqBase) { $b['base_' + $k] = ([double]$b['base_' + $k] + (H-EquipMain $e)) }
          else { $b[$k] = ([double]$b[$k] + (H-EquipMain $e)) }
        }
        $script:srcLbl = 'equip'
        # the equip's extra attributes (cfg benefit): ratios on the five main stats, flat numbers on the rest
        $bh = H-EquipBen $e
        foreach ($a in @($bh.Keys)) { if ($main5 -contains $a) { $b['r_' + $a] = [double]$b['r_' + $a] + [double]$bh[$a] } else { $b[$a] = [double]$b[$a] + [double]$bh[$a] } }
      }
      # mounted gems: flat numbers
      if (H-Has $e 'gm') {
        foreach ($g in @($e.gm)) {
          if (-not $g -or -not $g.t) { continue }
          $gb = H-GemBonus $g.t
          foreach ($a in @($gb.Keys)) { $b[$a] = [double]$b[$a] + [double]$gb[$a] }
        }
      }
      # zhulian seats: the connect ratio always counts, the active number only while the linked equip is worn too
      if (H-Has $e 'sw') {
        $props = H-Big 'zhulian' 'props'
        foreach ($s in @($e.sw)) {
          if (-not $s -or -not $s.zid -or -not $props) { continue }
          $pc = $props.([string]$s.zid); if (-not $pc) { continue }
          $b['r_' + $pc.connectType] = [double]$b['r_' + $pc.connectType] + [double]$s.cb
          if ($wornT -contains [string]$s.eid) {
            $m = 1.0; if ((H-EquipLv $e) -ge 90) { $m = (H-EquipLv $e) / 90.0 }
            $b[[string]$pc.activeType] = [double]$b[[string]$pc.activeType] + [double]$s.ab * $m
          }
        }
      }
    }
    return $b
  }
  # extra heroes (hero picks / hires) are stored as plain tids; their level/exp live in the hlv / hexp bags
  function H-HeroX($tid, $idx) {
    $lv = 1; $ex = 0
    $s2 = $script:cur
    try { if (-not $s2) { $s2 = H-Load }; $lv = [Math]::Max(1, (H-BagGet $s2.hlv $tid)); $ex = H-BagGet $s2.hexp $tid } catch {}
    return (H-HeroJ $tid ($idx + 2) $lv $ex (H-Eids $s2 $tid) (H-EquipBonus $s2 $tid) $true)
  }
  # level tables from the decoded cfg: heroLevels (exp needed per grade) and chiefLevels
  $heroLv = @{}; $chiefLv = @{}
  try {
    foreach ($line in [System.IO.File]::ReadLines((Join-Path $rootDir 'decomp\cfg\heroLevels.txt'))) {
      $m = [regex]::Match($line, '"level":(\d+),"A":(\d+),"B":(\d+),"C":(\d+),"D":(\d+)')
      if ($m.Success) { $heroLv[[int]$m.Groups[1].Value] = @{ A = [int64]$m.Groups[2].Value; B = [int64]$m.Groups[3].Value; C = [int64]$m.Groups[4].Value; D = [int64]$m.Groups[5].Value } }
    }
    foreach ($line in [System.IO.File]::ReadLines((Join-Path $rootDir 'decomp\cfg\chiefLevels.txt'))) {
      $i = $line.IndexOf('{'); if ($i -lt 0) { continue }
      $o = $line.Substring($i) | ConvertFrom-Json
      if ($o.level) { $chiefLv[[int]$o.level] = $o }
    }
  } catch {}
  function H-HeroNeed($tid, $level) {
    $r = $heroLv[[int]$level]
    if ($r) { $g = ([string]$tid).Substring(1, 1); if ($r.ContainsKey($g)) { return [int64]$r[$g] } }
    return [int64](100 * [int]$level)
  }
  function H-ChiefNeed($level) {
    $r = $chiefLv[[int]$level]
    if ($r -and $r.expRequired) { return [int64]$r.expRequired }
    return [int64](100 * [int]$level)
  }
  # add exp to one hero (main hero or an extra one); returns how many levels were gained
  function H-AddHeroExp($st, $tid, $add) {
    $isMain = ([string]$tid -eq [string]$st.hero)
    if ($isMain) { $lv = [int]$st.heroLevel; $ex = [int64]$st.heroExp }
    else { $lv = [Math]::Max(1, (H-BagGet $st.hlv $tid)); $ex = [int64](H-BagGet $st.hexp $tid) }
    $cap = 220
    $cr = $chiefLv[[int]$st.level]
    if ($cr -and $cr.maxHeroLevel) { $cap = [Math]::Min(220, [int]$cr.maxHeroLevel) }
    $ex += [int64]$add
    $ups = 0
    while ($lv -lt $cap -and $ex -ge (H-HeroNeed $tid $lv)) { $ex -= (H-HeroNeed $tid $lv); $lv++; $ups++ }
    if ($lv -ge $cap) { $need = H-HeroNeed $tid $lv; if ($ex -ge $need) { $ex = $need - 1 } }
    if ($isMain) { $st.heroLevel = $lv; $st.heroExp = [int]$ex }
    else { H-BagSet $st.hlv $tid $lv; H-BagSet $st.hexp $tid ([int]$ex) }
    return $ups
  }
  # hero JSON for any owned hero (main hero has id 1, extras id = index + 2)
  function H-HeroAny($st, $tid) {
    if ([string]$tid -eq [string]$st.hero) { return (H-HeroJ $st.hero 1 $st.heroLevel $st.heroExp (H-Eids $st $st.hero) (H-EquipBonus $st $st.hero) $true) }
    $i = [array]::IndexOf(@($st.xheroes), [string]$tid)
    if ($i -lt 0) { return $null }
    return (H-HeroJ $tid ($i + 2) ([Math]::Max(1, (H-BagGet $st.hlv $tid))) (H-BagGet $st.hexp $tid) (H-Eids $st $tid) (H-EquipBonus $st $tid) $true)
  }
  # deployed slots: 7 entries, owned tid or null; slot 1 defaults to the main hero
  function H-Slots($st) {
    $owned = @($st.hero) + @($st.xheroes)
    $src = @($st.slots)
    $list = New-Object System.Collections.ArrayList
    $seen = @{}
    for ($i = 0; $i -lt 7; $i++) {
      $v = $null
      if ($i -lt $src.Count -and $src[$i]) {
        $t = ([string]$src[$i]).Trim()
        if ($t -ne '' -and ($owned -contains $t) -and -not $seen.ContainsKey($t)) { $v = $t; $seen[$t] = 1 }
      }
      [void]$list.Add($v)
    }
    if (-not ($list | Where-Object { $_ }) -and $st.hero) { $list[0] = [string]$st.hero }
    return , $list.ToArray()
  }
  function H-SlotsJ($slots) {
    $p = @()
    foreach ($s in $slots) { if ($s) { $p += ('"' + $s + '"') } else { $p += 'null' } }
    return '[' + ($p -join ',') + ']'
  }
  function H-Save($st) {
    (ConvertTo-Json -InputObject $st -Depth 6 -Compress) | Set-Content -Path (H-StatePath) -Encoding ascii
  }
  function H-Chief($st) {
    $vip = 0; if ($st.vipLevel) { $vip = [int]$st.vipLevel }
    $rm = 0; $dm = 0
    if ($st.PSObject.Properties.Name -contains 'renMoney') { $rm = [int64]$st.renMoney }
    if ($st.PSObject.Properties.Name -contains 'duMoney') { $dm = [int64]$st.duMoney }
    $as = ''; if (H-Has $st 'assetId') { $as = [string]$st.assetId }
    $asJ = 'null'; if ($as) { $asJ = '"' + $as + '"' }
    $cid = '10001'; if ($script:acct) { $cid = [string]$script:acct }
    return '{"id":"' + $cid + '","name":"' + (H-PlayerName $st $script:cz) + '","level":' + $st.level + ',"exp":' + $st.exp + ',"coins":1000000000,"gold":10000000,"credits":10000000,"vipLevel":' + $vip + ',"quanyizhi":0,"quanyizhi_total":0,"quanyizhi_can_use":0,"quanyizhi_consume":0,"lastChangeTime":0,"ren_money":' + $rm + ',"du_money":' + $dm + ',"zone":' + $script:cz + ',"asset_id":' + $asJ + ',"asset_hero_awaked":false,"tili":100,"yuanqi":100,"qiyuLvups":[],"qiyuLvupsMax":0,"collectedQiyuLvups":[],"chickenEatStatus":{"1":"AlreadyEaten","2":"AlreadyEaten"},"lastEatChickenTime":0}'
  }
  function H-Hero($st) {
    return (H-HeroJ $st.hero 1 $st.heroLevel $st.heroExp (H-Eids $st $st.hero) (H-EquipBonus $st $st.hero) $true)
  }
  function H-EquipLv($e) {
    if ($e.PSObject.Properties.Name -contains 'lv' -and [int]$e.lv -gt 1) { return [int]$e.lv }
    return 1
  }
  function H-Prop($o, $name, $val) { $o | Add-Member -NotePropertyName $name -NotePropertyValue $val -Force }
  function H-Has($o, $name) { return ($o -and ($o.PSObject.Properties.Name -contains $name) -and ($null -ne $o.$name)) }
  function H-Num($v) { return ([double]$v).ToString([Globalization.CultureInfo]::InvariantCulture) }
  # big single-row cfg maps (gems / doublegems / zhulian props ...), parsed once
  $bigCfg = @{}
  function H-Big($name, $key) {
    $k = $name + '/' + $key
    if (-not $bigCfg.ContainsKey($k)) { $bigCfg[$k] = H-CfgRow $name $key }
    return $bigCfg[$k]
  }
  function H-EquipFind($st, $id) { foreach ($e in @($st.equips)) { if ($e -and [string]$e.id -eq [string]$id) { return $e } } return $null }
  # equip "jinjie" (tp) level: save field tp. Every level adds the cfg tpConfig upLimit to the growth and
  # scales the extra attributes by 1 + sum of addValue<rank>.
  function H-EquipTp($e) { if (H-Has $e 'tp') { return [int]$e.tp } return 0 }
  function H-EquipTpSum($e, $field) {
    $n = H-EquipTp $e; if ($n -le 0) { return 0.0 }
    $c = H-CfgRow 'equips' $e.tid; $s = 0.0
    if ($c -and $c.tpConfig) { $tc = @($c.tpConfig); for ($i = 0; $i -lt $n -and $i -lt $tc.Count; $i++) { if ($null -ne $tc[$i].$field) { $s += [double]$tc[$i].$field } } }
    return $s
  }
  function H-EquipGrow($e) { return [Math]::Round([double]$e.grow + (H-EquipTpSum $e 'upLimit'), 2) }
  function H-EquipMain($e) {
    return [int][Math]::Round([double]$e.attr + (H-EquipGrow $e) * ((H-EquipLv $e) - 1))
  }
  function H-EquipVal($e) {
    $val = [int]$e.value; $lv = H-EquipLv $e
    if ($lv -gt 1 -and $e.mt) { $ec = H-CfgRow 'equips' $e.tid; if ($ec -and $ec.valueAdded) { $val = $val + [int]$ec.valueAdded * ($lv - 1) } }
    return $val
  }
        # the equip's extra attributes (cfg benefit) after tp, as an ordered name -> number table
  function H-EquipBen($e) {
    $out = [ordered]@{}
    if (-not $e.ben) { return $out }
    # "ben" is the base-value snapshot of the additional attributes. Older saves keep it as a JSON
    # STRING ("{\"ap\":0.8,...}") while others (zone 1's state.json) keep a real object; [string]
    # coercion of an object yields "@{ap=0.8; ...}", which is not JSON, so the whole benefit map
    # silently came back empty (713 equips in state.json lost every additional attribute).
    $src = $null
    if ($e.ben -is [string]) { try { $src = $e.ben | ConvertFrom-Json } catch {} }
    else { $src = $e.ben }
    if (-not $src) { return $out }
    $names = @($src.PSObject.Properties | ForEach-Object { $_.Name })
    $rank = @(); foreach ($a in @('hp', 'ap', 'mp', 'dex', 'dp', 'hr', 'dr', 'chr', 'crr', 'cm')) { if ($names -contains $a) { $rank += $a } }
    foreach ($a in $names) { if ($rank -notcontains $a) { $rank += $a } }
    $tp = H-EquipTp $e
    foreach ($a in $names) {
      $v = [double]$src.$a
      if ($tp -gt 0) { $v = $v * (1 + (H-EquipTpSum $e ('addValue' + ([array]::IndexOf($rank, $a) + 1)))) }
      if (@('hp', 'ap', 'mp', 'dex', 'dp') -contains $a) { $v = [Math]::Round($v, 2) } else { $v = [Math]::Round($v) }
      $out[$a] = $v
    }
    return $out
  }
  # zhulian seats (save field sw: 3 x {lock, eid: linked equip TID, zid: cfg prop, cb: connect ratio, ab: active
  # number}) and gem slots (save field gm: 3 x {u: unlocked, t: gem tid or ''})
  function H-EquipSw($e) {
    $sw = @(); if (H-Has $e 'sw') { $sw = @($e.sw) }
    $out = @()
    for ($i = 0; $i -lt 3; $i++) {
      if ($i -lt $sw.Count -and $sw[$i]) { $out += $sw[$i] }
      else { $out += [pscustomobject]@{ lock = ($i -gt 0); eid = ''; zid = ''; cb = 0; ab = 0 } }
    }
    return , $out
  }
  function H-EquipGm($e) {
    $gm = @(); if (H-Has $e 'gm') { $gm = @($e.gm) }
    $out = @()
    for ($i = 0; $i -lt 3; $i++) {
      if ($i -lt $gm.Count -and $gm[$i]) { $out += $gm[$i] } else { $out += [pscustomobject]@{ u = ($i -eq 0); t = '' } }
    }
    return , $out
  }
  function H-EquipExtraJ($e) {
    $sp = @()
    foreach ($s in (H-EquipSw $e)) { $sp += '{"lock":' + $(if ($s.lock) { 'true' } else { 'false' }) + ',"eid":"' + $s.eid + '","zid":"' + $s.zid + '","connectBenefit":' + (H-Num $s.cb) + ',"activeBenefit":' + (H-Num $s.ab) + '}' }
    $gp = @()
    foreach ($g in (H-EquipGm $e)) { $gp += '{"unlocked":' + $(if ($g.u) { 'true' } else { 'false' }) + $(if ($g.t) { ',"tid":"' + $g.t + '"' } else { '' }) + '}' }
    return '"suitWith":[' + ($sp -join ',') + '],"gems":[' + ($gp -join ',') + ']'
  }
  # what one mounted gem gives: name -> number (double gems: main gem in full + 70% of the second one)
  function H-GemBonus($tid) {
    $h = @{}; $t = [string]$tid
    if ($t -like 'gms*') {
      $dg = H-Big 'doublegems' 'doublegems'; $r = $null; if ($dg) { $r = $dg.$t }
      if ($r) {
        $a = H-GemBonus $r.mainGem; foreach ($k in @($a.Keys)) { $h[$k] = [double]$h[$k] + [double]$a[$k] }
        if ($r.secondGem) {
          $s = H-GemBonus $r.secondGem
          foreach ($k in @($s.Keys)) {
            # decimal attrs must keep the fraction, the point attrs are floored as before
            if ($k -eq 'hard' -or $k -eq 'random') { $h[$k] = [double]$h[$k] + ([double]$s[$k] * 0.7) }
            else { $h[$k] = [double]$h[$k] + [Math]::Floor([double]$s[$k] * 0.7) }
          }
        }
      }
    } else {
      $gc = H-Big 'gems' 'gems'; $r = $null; if ($gc) { $r = $gc.$t }
      if ($r -and $r.bonusType) { $h[[string]$r.bonusType] = [double]$r.bonus }
    }
    return $h
  }
  function H-Equip($e) {
    $hid = ''; if ($e.hid) { $hid = [string]$e.hid }
    $ex = H-EquipExtraJ $e
    $tp = H-EquipTp $e
    if ($e.mt) {
      # real equip (cfg numbers): one main attribute (base + growth x (level - 1)), the cfg benefit list
      $bh = H-EquipBen $e; $bp = @(); foreach ($k in @($bh.Keys)) { $bp += '"' + $k + '":' + (H-Num $bh[$k]) }
      $b = '{"' + $e.mt + '":' + $e.attr + '}'
      $mb = '{"' + $e.mt + '":' + (H-EquipMain $e) + '}'
      return '{"id":"' + $e.id + '","tid":"' + $e.tid + '","level":' + (H-EquipLv $e) + ',"value":' + (H-EquipVal $e) + ',"tpLevel":' + $tp + ',"hid":"' + $hid + '","base":' + $b + ',"growth":{"' + $e.mt + '":' + (H-Num (H-EquipGrow $e)) + '},"mainBenefit":' + $mb + ',"benefit":{' + ($bp -join ',') + '},' + $ex + '}'
    }
    $a = '{"hp":' + $e.attr + ',"ap":' + $e.attr + ',"mp":' + $e.attr + ',"dex":' + $e.attr + ',"dp":' + $e.attr + ',"hr":' + $e.attr + ',"dr":' + $e.attr + ',"chr":' + $e.attr + ',"crr":' + $e.attr + ',"cm":' + $e.attr + '}'
    $g = '{"hp":1,"ap":1,"mp":1,"dex":1,"dp":1,"hr":1,"dr":1,"chr":1,"crr":1,"cm":1}'
    return '{"id":"' + $e.id + '","tid":"' + $e.tid + '","level":1,"value":' + $e.value + ',"tpLevel":' + $tp + ',"hid":"' + $hid + '","base":' + $a + ',"growth":' + $g + ',"mainBenefit":' + $a + ',"benefit":{},' + $ex + '}'
  }
  # new equip with the cfg's own numbers (same layout as the client's EquipUtils.getTempModel):
  # main attribute rolled between initMin..initMax, growth between upgradeMin..upgradeMax
  function H-NewEquip($st, $tid) {
    $id = 'E' + [int]$st.nextEquipId
    $st.nextEquipId = [int]$st.nextEquipId + 1
    $c = H-CfgRow 'equips' $tid
    if ($c -and $c.mainAttr -and $c.mainAttr.type) {
      $ma = $c.mainAttr
      $b = [int][Math]::Round([double]$ma.initMin + ([double]$ma.initMax - [double]$ma.initMin) * $rng.NextDouble())
      $g = [Math]::Round([double]$ma.upgradeMin + ([double]$ma.upgradeMax - [double]$ma.upgradeMin) * $rng.NextDouble(), 2)
      $eq = [pscustomobject]@{ id = $id; tid = [string]$tid; value = [int]$c.value; attr = $b; mt = [string]$ma.type; grow = $g; ben = (H-J $c.benefit); tp = $script:eqTpCap }
    } else {
      $eq = [pscustomobject]@{ id = $id; tid = [string]$tid; value = 500; attr = 50; tp = $script:eqTpCap }
    }
    $st.equips = @($st.equips) + $eq
    return $eq
  }
  # skill / formation / koujue objects follow the client's own temp models (cfg numbers at level 1)
  # a hero's innate skill tid: cfg skillId, except the four "wuxue zongshi" heroes whose final art does not
  # match the placeholder cfg (HA051 Huang Chang, HA053 Qingqing, HA056 Sanbao eunuch)
  function H-InnateTid($tid) {
    $fix = @{ 'HA051' = 'SA007'; 'HA053' = 'SC700'; 'HA056' = 'SA013' }
    if ($fix.ContainsKey([string]$tid)) { return $fix[[string]$tid] }
    $c = $null; if ($heroCfg) { $c = $heroCfg[[string]$tid] }
    if ($c -and $c.skillId) { return [string]$c.skillId }
    return ''
  }
  # skill "jinjie" (tp): cfg skillAddValue gives the attribute and what every level adds to it
  function H-SkillTpBen($stid, $tp) {
    $out = @{ type = ''; sum = 0.0 }
    $av = H-CfgRow 'skillAddValue' $stid
    if (-not $av -or -not $av.type) { return $out }
    $out.type = [string]$av.type
    $list = @($av.addValue)
    for ($i = 0; $i -lt [int]$tp -and $i -lt $list.Count; $i++) { $out.sum += [double]$list[$i] }
    return $out
  }
  # the free attribute a skill gets at tp 10: cfg skillFreeAttr by grade (tp / 10, 1..5); upper half of the range
  function H-FreeGrade($tp) { return [Math]::Max(1, [Math]::Min(5, [int][Math]::Floor([int]$tp / 10))) }
  function H-FreeAttr($grade, $keep) {
    $row = H-CfgRow 'skillFreeAttr' ([string]$grade); if (-not $row) { return $null }
    $ty = [string]$keep
    if (-not $ty -or -not $row.$ty) {
      $open = @($row.PSObject.Properties | Where-Object { $_.Value -and $_.Value.open } | ForEach-Object { $_.Name })
      if ($open.Count -eq 0) { return $null }
      $ty = [string]$open[$rng.Next($open.Count)]
    }
    $r = $row.$ty
    $n = [int][Math]::Round(([double]$r.minNum + [double]$r.maxNum) / 2 + ([double]$r.maxNum - [double]$r.minNum) / 2 * $rng.NextDouble())
    return [pscustomobject]@{ type = $ty; num = $n }
  }
  # Two heart methods (SA920 and SA924) ship with an EMPTY cfg benefit, unlike the other 98 of
  # of their type. The client's power label reads the first benefit key into a GLOBAL and then does
  # benefit[att] + growth[att]; for those rows both lookups are nil and the whole skill list dies with
  # "arithmetic on a nil value". Neither is obtainable in the real game - SA920 has no source at all and
  # SA924 is a cantloss boss skill - so they are no longer handed out. This guard stays as a backstop in
  # case a save ever carries one again: the value cannot be patched from here because it comes from the
  # client's own cfg dump.
  function H-SkillUnrenderable($tid) {
    $c = H-CfgRow 'skills' ([string]$tid)
    if (-not $c) { return $true }
    # only the heart methods (str_equip_type_0) take the benefit path; every other type shows its
    # power and only needs growth.power, which these rows have
    if ([string]$c.type -ne 'str_equip_type_0') { return $false }
    if ($null -eq $c.benefit) { return $true }
    $bn = @($c.benefit.PSObject.Properties)
    if ($bn.Count -eq 0) { return $true }
    return $false
  }
  function H-SkillJ($s) {
    $c = H-CfgRow 'skills' $s.tid
    $lv = $script:skillLvCap; if ($s.level) { $lv = [int]$s.level }
    $extra = ''
    if ($c) {
      # numbers grow with the level: base + growth * (level - 1)
      $n = $lv - 1
      $bp = @()
      if ($c.benefit) {
        foreach ($p in $c.benefit.PSObject.Properties) {
          $g = 0.0; if ($c.growth -and $null -ne $c.growth.($p.Name)) { $g = [double]$c.growth.($p.Name) }
          $bp += ('"' + $p.Name + '":' + [Math]::Round([double]$p.Value + $g * $n, 4))
        }
      }
      $gp = 0.0; $gv = 0.0
      if ($c.growth) { if ($null -ne $c.growth.power) { $gp = [double]$c.growth.power }; if ($null -ne $c.growth.value) { $gv = [double]$c.growth.value } }
      # A handful of skills ship with an EMPTY cfg benefit (SA920/SA924 are heart methods, SA514 a
      # sword art). The client's power label picks the first benefit key into a GLOBAL `att` and
      # then does benefit[att] + growth[att]; with an empty benefit that is nil arithmetic and the
      # whole skill list fails to open. Give such a skill one explicit zero entry so both lookups
      # resolve.
      if ($bp.Count -eq 0) { $bp += '"hp":0' }
      $gJ = (H-J $c.growth)
      if ($gJ -eq '{}' -or $gJ -eq 'null') { $gJ = '{"power":0,"value":0}' }
      if ($gJ -notmatch '"hp"') { $gJ = $gJ.TrimEnd('}') + ',"hp":0}' }
      $extra = ',"benefit":{' + ($bp -join ',') + '},"growth":' + $gJ + ',"weight":' + [double]$c.weight + ',"power":' + [Math]::Round([double]$c.power + $gp * $n, 2) + ',"value":' + [int]([double]$c.value + $gv * $n)
    }
    # tp: level, what it adds so far (the "jinjie" view reads tpBenefit[type]) and, from tp 10 on, the free attribute
    $tp = 0; if (H-Has $s 'tp') { $tp = [int]$s.tp }
    $tb = H-SkillTpBen $s.tid $tp
    $tbJ = '{}'; if ($tb.type) { $tbJ = '{"' + $tb.type + '":' + (H-Num $tb.sum) + '}' }
    $faJ = ''; if ((H-Has $s 'fa') -and $s.fa.type -and $tp -ge 10) { $faJ = ',"freeAttr":{"type":"' + $s.fa.type + '","num":' + [int]$s.fa.num + '}' }
    # tpLevel must always be a NUMBER for every non-heart-method skill. SkillUpgradeView.updateSkills
    # filters the consume list with `if 0 < A0_4.tpLevel` and has no nil guard, so a bag skill that
    # omits tpLevel aborts update() with "attempt to compare number with nil" and the screen keeps
    # the ccbi design placeholders (999/9999/99%/99999/999/999).
    # For heart methods (str_equip_type_0) 0 must still be OMITTED: the tooltip takes the tp branch
    # on any truthy tpLevel (0 is truthy in Lua) and tpConfig(0) is meaningless, plus the tp train
    # button stacks on the normal buttons. No heart method ever has tp cap 0 (grade D is not used by
    # str_equip_type_0 skills), so this stays consistent in practice.
    $isHeart = $false
    if ($c -and [string]$c.type -eq 'str_equip_type_0') { $isHeart = $true }
    $tpJ = ''; if (($tp -gt 0) -or (-not $isHeart)) { $tpJ = ',"tpLevel":' + $tp }
    return '{"id":"' + $s.id + '","tid":"' + $s.tid + '","level":' + $lv + $tpJ + ',"tpBenefit":' + $tbJ + $faJ + ',"exp":0,"bonusLevel":0,"juejiAddLevel":0,"juejiCompleted":false,"hid":"' + $(if ($s.PSObject.Properties.Name -contains 'hid' -and $s.hid) { [string]$s.hid } else { '' }) + '"' + $extra + '}'
  }
  function H-FormJ($f) {
    $c = H-CfgRow 'formations' $f.tid
    $lv = 1; if ($f.level) { $lv = [int]$f.level }
    $extra = ''
    if ($c) {
      # each position bonus and the value grow with the level: base + growth * (level - 1)
      $n = $lv - 1
      $parts = @()
      foreach ($pos in @('front', 'middle', 'back')) {
        $add = [Math]::Round([double]$c.$pos.add + [double]$c.growth.$pos * $n, 4)
        $parts += ('"' + $pos + '":{"type":"' + [string]$c.$pos.type + '","add":' + $add + '}')
      }
      $extra = ',' + ($parts -join ',') + ',"value":' + [int]([double]$c.value + [double]$c.growth.value * $n)
    }
    return '{"id":"' + $f.id + '","tid":"' + $f.tid + '","level":' + $lv + $extra + '}'
  }
  # koujueSlots for one hero: the client keeps md.koujueSlots as slot -> kid and paints the three
  # cells straight from it, so the login payload has to carry what the save holds (it used to
  # send [] and every equipped koujue looked lost after a restart).
  # koujueSlots is indexed by DEPLOY SLOT (1..7 in the client's view, 0..6 in the save): every hero on
  # the field wears one koujue, not three. The client's equip request sends index = cell - 1.
  function H-KoujueSlotsJ($st, $hid) {
    $arr = @($null, $null, $null, $null, $null, $null, $null)
    if ($st -and (H-Has $st 'kjs')) {
      $v = @($st.kjs)
      for ($i = 0; $i -lt 7 -and $i -lt $v.Count; $i++) { if ($v[$i]) { $arr[$i] = [string]$v[$i] } }
      $j = @()
      foreach ($x in $arr) { if ($x) { $j += ('"' + $x + '"') } else { $j += 'null' } }
      return '[' + ($j -join ',') + ']'
    }
    if ($st -and $hid -and (H-Has $st 'ksj')) {
      $k = [string]$hid
      if ($st.ksj.PSObject.Properties.Name -contains $k) {
        $v = @($st.ksj.$k)
        for ($i = 0; $i -lt 3 -and $i -lt $v.Count; $i++) { if ($v[$i]) { $arr[$i] = [string]$v[$i] } }
      }
    }
    $j = @()
    foreach ($x in $arr) { if ($x) { $j += ('"' + $x + '"') } else { $j += 'null' } }
    return '[' + ($j -join ',') + ']'
  }
  # The client rates a koujue copy from where its value sits inside the level's [min..max] band:
  #   ratio = (max - value) / (max - min);  <=0.2 is quality 1 (the best), >=0.8 quality 5 (the worst).
  # Handing out minValue therefore made every copy "worst grade". Roll each copy inside the band
  # instead, deterministically from its instance id so it stays stable across logins.
  function H-KoujueVal($tid, $instId) {
    $c = H-CfgRow 'koujue' $tid
    if (-not $c -or -not $c.attr -or -not $c.levels) { return 0.0 }
    $lv = 1
    if ($script:cur -and (H-Has $script:cur 'kjl') -and (H-Has $script:cur.kjl $tid)) { $lv = [Math]::Max(1, [int]$script:cur.kjl.$tid) }
    $lvls = @($c.levels)
    $idx = [Math]::Min($lv - 1, $lvls.Count - 1)
    if ($idx -lt 0) { return 0.0 }
    $mn = [double]$lvls[$idx].minValue; $mx = [double]$lvls[$idx].maxValue
    if ($mx -le $mn) { return $mn }
    $h = 0
    foreach ($ch in ([string]$instId).ToCharArray()) { $h = ($h * 31 + [int][char]$ch) % 100003 }
    # top of the band -> ratio <= 0.15 -> quality 1 (best grade) for every copy
    $r = 0.85 + (($h % 16) / 100.0)
    $v = $mn + ($mx - $mn) * $r
    if ([string]$c.type -eq 'percent') { return [Math]::Round($v, 4) }
    return [Math]::Round($v)
  }
  function H-KoujueJ($tid, $instId) {
    $tid = ([string]$tid -split '#')[0]
    # level comes from the save's kjl map (written by 199 rpcUpgradeKoujue). It used to be hardcoded
    # to 1, so the upgrade screen treated every koujue as a level-1 entry and could not compose.
    #
    # instId lets one cfg row appear as several inventory copies: the koujue upgrade screen only lists
    # candidates where `entry.tid == data.tid` while skipping `entry.id == data.id`, and the save keeps
    # koujues as tid -> count. Emitting id = tid for every copy made the only same-tid entry "self",
    # so the consume list was always empty. Copies 2..N now get id "<tid>#2", "<tid>#3", ...
    if (-not $instId) { $instId = $tid }
    $c = H-CfgRow 'koujue' $tid
    $lv = 1
    $s3 = $script:cur
    if ($s3 -and (H-Has $s3 'kjl') -and (H-Has $s3.kjl $tid)) { $lv = [Math]::Max(1, [int]$s3.kjl.$tid) }
    $ben = '{}'
    if ($c -and $c.attr -and $c.levels) {
      $ben = '{"' + [string]$c.attr + '":' + (H-KoujueVal $tid $instId) + '}'
    }
    return '{"id":"' + $instId + '","tid":"' + $tid + '","level":' + $lv + ',"benefit":' + $ben + '}'
  }
  # ---- reusable battle machinery (PvE campaign, arena, rob, rival fights) ----
  # Metadata of one usable skill: what the weighted draw and the damage pass need.
  # $lv is the skill's own level (1..6): its power grows by cfg growth.power per level, exactly like
  # the value the client shows in the skill detail. Without this the battle used the unaugmented
  # cfg power (e.g. 55 instead of 180 for a level-6 SA616).
  function H-SkillMeta($c, $tid, $w, $lv = 1) {
    $rg = 'single'
    if ($c.range -and $c.range.type) { $rg = [string]$c.range.type }
    $rap = 0.0; $rmp = 0.0; $rdex = 0.0
    if ($c.ratios) {
      if (H-Has $c.ratios 'ap') { $rap = [double]$c.ratios.ap }
      if (H-Has $c.ratios 'mp') { $rmp = [double]$c.ratios.mp }
      if (H-Has $c.ratios 'dex') { $rdex = [double]$c.ratios.dex }
    }
    $pw = [double]$c.power
    if ($c.growth -and $null -ne $c.growth.power -and [int]$lv -gt 1) { $pw += [double]$c.growth.power * ([int]$lv - 1) }
    return @{ tid = $tid; w = $w; power = $pw; lv = [int]$lv; range = $rg; rap = $rap; rmp = $rmp; rdex = $rdex }
  }
  # The washed free attribute a skill gets: cfg skillFreeAttr grade 5 opens ten attribute types
  # (hp ap mp dex dp hr dr chr crr cm). Give each skill the type it actually boosts, at the top of
  # that type's range, so a dex skill washes dex and an ap skill washes ap instead of everything
  # defaulting to health.
  # is this attribute one the wash screen can roll (cfg skillFreeAttr grade 5 open)?
  function H-FreeOpen($ty) {
    $row = H-CfgRow 'skillFreeAttr' '5'
    if (-not $row -or -not $ty) { return $false }
    if (-not $row.($ty)) { return $false }
    return [bool]$row.($ty).open
  }
  function H-FreeAttrFor($stid) {
    $row = H-CfgRow 'skillFreeAttr' '5'
    $at = ''
    $av = H-CfgRow 'skillAddValue' ([string]$stid)
    if ($av -and $av.type) { $at = [string]$av.type }
    if (-not $at) {
      $sc = H-CfgRow 'skills' ([string]$stid)
      if ($sc -and $sc.benefit) { $ks = @($sc.benefit.PSObject.Properties.Name); if ($ks.Count -gt 0) { $at = [string]$ks[0] } }
    }
    $num = 12000
    if ($row) {
      if ($at -and $row.($at) -and $row.($at).open) { $num = [int][double]$row.($at).maxNum }
      elseif ($row.hp -and $null -ne $row.hp.maxNum) { $num = [int][double]$row.hp.maxNum; $at = 'hp' }
    }
    if (-not $at) { $at = 'hp' }
    return [pscustomobject]@{ type = $at; num = $num }
  }
  # The active skills a unit may release.
  #   innate skill : skills.weight plus the per-hero heroes.skillWeight bonus (top-up value;
  #                  the one 1000000 sentinel means "always", capped to 100), otherwise skills.weight.
  #   worn skills  : skills.weight (a hero equips at most four beside the innate one).
  # A weight of 0 marks a passive heart-method skill, which never fires.
  # $withWorn is false for opponents: they must not inherit the player's equipped skills.
  # One special attribute of a hero record plus the special training (xiulian) share for that hero.
  # The hero record no longer carries the training part (the client adds it by itself for the
  # attribute popup), so every battle unit reads these six fields through here instead of off $o.
  function H-XiuSp($o, $name) {
    $v = 0.0
    if ($o -and ($o.PSObject.Properties.Name -contains $name)) { $v = [double]$o.$name }
    if ($script:xst -and $o -and ($o.PSObject.Properties.Name -contains 'tid')) {
      $tid = [string]$o.tid
      if ($script:xst.PSObject.Properties.Name -contains $tid) {
        $t = $script:xst.$tid
        if ($t -and ($t.PSObject.Properties.Name -contains $name)) { $v += [double]$t.$name }
      }
    }
    return $v
  }
  function H-UnitSkills($o, $tid, $withWorn) {
    $out = @()
    $hc = $null; if ($heroCfg) { $hc = $heroCfg[[string]$tid] }
    $intid = ''
    if ($o -and $o.skill -and $o.skill.tid) { $intid = [string]$o.skill.tid }
    if (-not $intid) { $intid = H-InnateTid $tid }
    if ($intid) {
      $c = H-CfgRow 'skills' $intid
      if ($c) {
        # heroes.skillWeight is an ADDITION to the skill's own weight, not a replacement. Reading the
        # data: skills whose text says "easy to cast" (weight 50) carry a median skillWeight of only 6,
        # while "hard to cast" ones (weight 15) carry 20. Taking skillWeight as the value would make the
        # easy skills fire least often, contradicting their own description; adding keeps 50+6=56 above
        # 15+20=35, which matches what the descriptions promise.
        $w = [double]$c.weight
        if ($hc -and (H-Has $hc 'skillWeight')) {
          $sw = [int]$hc.skillWeight
          if ($sw -gt 0) { $w = $w + [double]$sw }
        }
        if ($w -gt 100.0) { $w = 100.0 }
        $ilv = 1
        if ($script:tlv -and (H-Has $script:tlv ([string]$tid))) { $ilv = [Math]::Max(1, [int]$script:tlv.([string]$tid)) }
        $ilv = $ilv + (H-MarriageSkillBonus $script:cur $tid)
        if ($w -gt 0) { $out += (H-SkillMeta $c $intid $w $ilv) }
      }
    }
    if ($withWorn -and $script:cur) {
      foreach ($sk in @($script:cur.skills)) {
        if (-not $sk) { continue }
        if (-not (H-Has $sk 'hid')) { continue }
        if ([string]$sk.hid -ne [string]$tid) { continue }
        $c = H-CfgRow 'skills' ([string]$sk.tid)
        if (-not $c) { continue }
        $w = [double]$c.weight
        $wlv = 1; if (H-Has $sk 'level') { $wlv = [Math]::Max(1, [int]$sk.level) }
        if ($w -gt 0) { $out += (H-SkillMeta $c ([string]$sk.tid) $w $wlv) }
      }
    }
    return , $out
  }
  # Which formation row a deploy cell belongs to. The formation screen draws a left column of
  # back cells, a middle column of middle cells and one front cell at the right of the second row.
  function H-SlotRow($cell) {
    # 0-based deploy cell -> formation row, taken from the client's DeployingSlotView.getSlotLocation
    # (cl_src.lua 325016-325043, repeated verbatim in SummitDeploySlotView 514965-514992). It is also
    # what the 2231 campaign levels' slot arrays encode via enemies.position (97.65% agreement):
    #   1-based slot 2        -> front   (so 0-based 1)
    #   1-based slot 1,4,6    -> middle  (so 0-based 0,3,5)
    #   1-based slot 3,5,7    -> back    (so 0-based 2,4,6)
    if ([int]$cell -eq 1) { return 'front' }
    if ([int]$cell -eq 0 -or [int]$cell -eq 3 -or [int]$cell -eq 5) { return 'middle' }
    return 'back'
  }
  # Bonus the active formation gives to one deploy cell: {type, add} grown by the formation level.
  # The five main stats are ratios (hp 0.42 = +42%), every other stat is a flat number (dr 32 = +32).
  # ---- active heroine (xia nv "zhuzhan") -----------------------------------------------
  # heroes.txt heroines.benefit gives flat bonuses for the whole line-up:
  #   {"ap":{"att":"ap","base":40,"growth":14.8}, "hp":{"att":"hp","base":262,"growth":33.42}}
  # value = base + growth * (heroine level - 1). The in-game text says these numbers are NOT
  # run through the percentage step, so they are added after the ratio/flat merge.
  function H-XnFlat($st) {
    $out = @{}
    if (-not $st) { return $out }
    if (-not (H-Has $st 'curXn') -or -not $st.curXn) { return $out }
    $tid = [string]$st.curXn
    $own = H-BagObj $st 'xn' $tid
    if (-not $own) { return $out }
    $c = H-CfgRow 'heroines' $tid
    if (-not $c -or -not $c.benefit) { return $out }
    $lv = 1; if (H-Has $own 'level') { $lv = [int]$own.level }
    foreach ($pr in $c.benefit.PSObject.Properties) {
      $b = $pr.Value
      if (-not $b -or -not $b.att) { continue }
      $v = [double]$b.base + ([double]$b.growth * ($lv - 1))
      $out[[string]$b.att] = [double]$out[[string]$b.att] + $v
    }
    # the heroine's own two stat tracks (bonusType -> bonus, bonusType2 -> bonus2 at the unlocked
    # tier) and the friendship track: the client's getHeroineAllBonus adds all three
    $tp = 0; if (H-Has $own 'tpLevel') { $tp = [int]$own.tpLevel }
    foreach ($pair in @(@('bonusType', 'bonusTp', 'bonus'), @('bonusType2', 'bonusTp2', 'bonus2'))) {
      $ty = ''; if (H-Has $c $pair[0]) { $ty = [string]$c.($pair[0]) }
      if (-not $ty) { continue }
      $val = 0.0
      # tpLevel 0 means the heroine has not advanced yet, so no tier is unlocked: the panel shows
      # bonus 0 for it and the stat side must agree (it used to leak tier 1 of the table).
      if ($tp -ge 1 -and (H-Has $c $pair[1])) {
        $arr = @($c.($pair[1]))
        $ix = [Math]::Min([Math]::Max(0, $tp - 1), [Math]::Max(0, $arr.Count - 1))
        if ($arr.Count -gt 0) {
          $el = $arr[$ix]
          if ($el -is [pscustomobject]) { if (H-Has $el 'bonus') { $val = [double]$el.bonus } } else { $val = [double]$el }
        }
      }
      if ($val -eq 0 -and $tp -ge 1 -and (H-Has $c $pair[2])) { $val = [double]$c.($pair[2]) }
      if ($val -ne 0) { $out[$ty] = [double]$out[$ty] + $val }
    }
    $fl = 0; if (H-Has $own 'friendLevel') { $fl = [int]$own.friendLevel }
    if ($fl -gt 0) {
      $fj = H-XnFriendBenefitJ $tid $fl
      try {
        $fo = $fj | ConvertFrom-Json
        foreach ($pr in $fo.PSObject.Properties) { $out[[string]$pr.Name] = [double]$out[[string]$pr.Name] + [double]$pr.Value }
      } catch {}
    }
    return $out
  }
  # ---- heroine equip (xia nv pei shi, the NE* items) ------------------------------------
  # Save shape: $st.xneq = [{id, tid, level, exp, hid, slot}]  (hid+slot say which heroine wears it)
  # Worth of one piece: sum of its cfg bonus scaled by heroineValues (same rule as the heroine).
  # heroine equip strengthening coefficient: cfg.heroineEquipsLevelup.ratio has one factor per grade
  # (D 0.2 / C 0.5 / B 0.8 / A 1.0) and one per part type (hat 0.7 / earring 0.85 / belt 1.0).
  # It scales the GROWTH of a piece, so a level-1 piece keeps the configured base value.
  function H-XeRatio($c) {
    if (-not $c) { return 1.0 }
    $tab = $null; try { $tab = H-CfgRow 'heroineEquipsLevelup' 'ratio' } catch {}
    if (-not $tab) { return 1.0 }
    $r = 1.0
    $g = ''; if (H-Has $c 'grade') { $g = [string]$c.grade }
    $t = ''; if (H-Has $c 'type') { $t = [string]$c.type }
    if ($g -and (H-Has $tab $g)) { $r = $r * [double]$tab.$g }
    if ($t -and (H-Has $tab $t)) { $r = $r * [double]$tab.$t }
    return $r
  }
  function H-XeValue($c, $lv) {
    $val = 0.0
    if (-not $c -or -not $c.bonus) { return $val }
    foreach ($b in @($c.bonus)) {
      if (-not $b -or -not $b.att) { continue }
      $amt = [double]$b.base + ([double]$b.growth * ($lv - 1) * (H-XeRatio $c))
      $mul = 1.0
      $raw = H-CfgRaw 'heroineValues' ([string]$b.att)
      if ($raw) { $t2 = ([string]$raw).Trim(); if ($t2 -like '<raw>*') { $t2 = $t2.Substring(5).Trim() }; if ($t2) { $mul = [double]$t2 } }
      $val = $val + ($amt * $mul)
    }
    return $val
  }
  # md.heroineEquips[id].benefit is a map att -> number: the heroine detail page does
  # pairs(md.heroineEquips[slot.id].benefit) and prints "+value" per entry, so it MUST be a table
  # (this is the "bad argument #1 to 'pairs'" crash that also aborted the whole heroine page).
  function H-XeBenefitJ($c, $lv) {
    $p = @()
    if ($c -and $c.bonus) {
      foreach ($b in @($c.bonus)) {
        if (-not $b -or -not $b.att) { continue }
        $amt = [double]$b.base + ([double]$b.growth * ($lv - 1) * (H-XeRatio $c))
        $p += ('"' + [string]$b.att + '":' + [int][Math]::Round($amt))
      }
    }
    return '{' + ($p -join ',') + '}'
  }
  function H-XeJ($e) {
    if (-not $e) { return 'null' }
    $tid = [string]$e.tid
    $lv = 1; if (H-Has $e 'level') { $lv = [int]$e.level }
    $c = H-CfgRow 'heroineEquips' $tid
    $v = [int][Math]::Round((H-XeValue $c $lv))
    return '{"id":"' + [string]$e.id + '","tid":"' + $tid + '","level":' + $lv + ',"exp":' + $(if (H-Has $e 'exp') { [int]$e.exp } else { 0 }) + ',"value":' + $v + ',"locked":false,"hid":"' + $(if ((H-Has $e 'hid') -and $e.hid) { [string]$e.hid } else { '' }) + '","slot":' + $(if (H-Has $e 'slot') { [int]$e.slot } else { -1 }) + ',"benefit":' + (H-XeBenefitJ $c $lv) + '}'
  }
  # every owned heroine equip, keyed by its instance id (this is md.heroineEquips)
  function H-XeAllJ($st) {
    $p = @()
    if ($st -and (H-Has $st 'xneq')) {
      foreach ($e in @($st.xneq)) { if ($e) { $p += ('"' + [string]$e.id + '":' + (H-XeJ $e)) } }
    }
    return '{' + ($p -join ',') + '}'
  }
  # the three worn slots of one heroine, as the client lists them
  function H-XeSlotsJ($st, $hid) {
    $slots = @($null, $null, $null)
    if ($st -and (H-Has $st 'xneq')) {
      foreach ($e in @($st.xneq)) {
        if (-not $e) { continue }
        if ([string]$e.hid -ne [string]$hid) { continue }
        $i = 0; if (H-Has $e 'slot') { $i = [int]$e.slot }
        if ($i -ge 0 -and $i -lt 3) { $slots[$i] = $e }
      }
    }
    $out = @()
    foreach ($sl in $slots) {
      # an empty slot must be {} and not null: JSON null arrives in the client as a userdata
      # value and "if not e.locked" on it throws "attempt to index a userdata value"
      if ($sl) { $out += ('{"id":"' + [string]$sl.id + '","locked":false}') } else { $out += '{}' }
    }
    return '[' + ($out -join ',') + ']'
  }
  # attribute bonus the worn pieces lend to the whole line-up
  function H-XeFlat($st, $hid) {
    $out = @{}
    if (-not $st -or -not (H-Has $st 'xneq')) { return $out }
    foreach ($e in @($st.xneq)) {
      if (-not $e) { continue }
      if ([string]$e.hid -ne [string]$hid) { continue }
      $c = H-CfgRow 'heroineEquips' ([string]$e.tid)
      if (-not $c -or -not $c.bonus) { continue }
      $lv = 1; if (H-Has $e 'level') { $lv = [int]$e.level }
      foreach ($b in @($c.bonus)) {
        if (-not $b -or -not $b.att) { continue }
        $amt = [double]$b.base + ([double]$b.growth * ($lv - 1) * (H-XeRatio $c))
        $out[[string]$b.att] = [double]$out[[string]$b.att] + $amt
      }
    }
    return $out
  }
  # heroine level from total exp: cfg.heroineLevelup.exp holds the exp needed to go from level N
  # to N+1, so walk the table while the pool covers the next step.
  function H-XnLevel($exp) {
    $tbl = $null; try { $tbl = H-CfgRow 'heroineLevelup' 'exp' } catch {}
    if (-not $tbl) { return 1 }
    $arr = @($tbl)
    $lv = 1; $ex = [int64]$exp
    while ($lv -lt $arr.Count -and $ex -ge [int64]$arr[$lv - 1]) { $ex = $ex - [int64]$arr[$lv - 1]; $lv++ }
    return $lv
  }
  # title tokens (chenghao "pai" items): item tid -> the title it feeds plus the exp it gives.
  # The pairing comes from an explicit table: cfg strings live in strings.json, which contains
  # duplicate keys differing only in case (str_lb001_desc / str_LB001_desc) and therefore cannot be
  # read with ConvertFrom-Json. The table was derived once by matching "<title name> + pai char" against the
  # chenghao rows; exp is the item's own cfg effect (2 / 4 depending on the title).
  function H-ChenghaoTokenMap() {
    if ($script:chTokMap) { return $script:chTokMap }
    $m = @{}
    # explicit pairs read off the cfg: token item -> title, exp from items.txt effect
    $pairs = @{
      'ID026' = 'TB001'; 'ID027' = 'TB001'; 'ID028' = 'TB002'; 'ID029' = 'TB003'
      'ID030' = 'TB004'; 'ID031' = 'TB005'; 'ID032' = 'TB006'; 'ID036' = 'TB009'
      'ID037' = 'TB010'; 'ID079' = 'TB011'; 'ID084' = 'TB012'; 'ID112' = 'TB013'
      'ID611' = 'TB007'; 'ID622' = 'TB021'; 'ID1274' = 'TB040'; 'ID1311' = 'TB041'
      'ID1312' = 'TB042'; 'ID1346' = 'TB045'
    }
    foreach ($k in $pairs.Keys) {
      $ic = $null; try { $ic = H-CfgRow 'items' $k } catch {}
      $ex = 2.0
      if ($ic -and (H-Has $ic 'effect')) { try { $ex = [double]$ic.effect } catch {} }
      $m[$k] = @{ tid = $pairs[$k]; exp = $ex }
    }
    $script:chTokMap = $m
    return $m
  }
  # ---- titles (chenghao) -------------------------------------------------------------------
  # md.chenghao.entries[tid] = { level, props } where each prop is
  # { attrName, attrType, attrPosition, attrVal }. The client sums every entry whose level > 0 and
  # buckets the result by attrPosition (front / middle / back), so the server has to hand over the
  # per-title level and the already-scaled attrVal.
  #   attrVal = basePropVal + incPropVal * (level - 1)
  function H-ChenghaoJ($st) {
    $parts = @()
    $lvl = 0
    if ($st -and (H-Has $st 'ch')) {
      foreach ($pr in $st.ch.PSObject.Properties) {
        $tid = [string]$pr.Name
        $c = H-CfgRow 'chenghao' $tid
        if (-not $c) { continue }
        $lv = 0
        try { $lv = [int]$pr.Value.level } catch {}
        if ($lv -lt 0) { $lv = 0 }
        $exp0 = 0
        try { if (H-Has $pr.Value 'exp') { $exp0 = [int64]$pr.Value.exp } } catch {}
        if ($lv -gt 0) { $lvl++ }
        # the client reads data.props[1..3] by NUMERIC index (ChenghaoSlotView.update loops
        # for i=1,3), so props must be an ARRAY, not a keyed object
        $pp = @()
        foreach ($q in @($c.props)) {
          if (-not $q -or -not $q.attrName) { continue }
          $av = 0.0
          if ($lv -gt 0) { $av = [double]$q.basePropVal + ([double]$q.incPropVal * ($lv - 1)) }
          $pp += ('{"attrName":"' + [string]$q.attrName + '","attrType":"' + [string]$q.attrType + '","attrPosition":"' + [string]$q.attrPosition + '","attrVal":' + $av + '}')
        }
        # "order" drives the client sort (getEntrySortWeight reads entry.order and subtracts 10000
        # when the title is active), so it has to travel with every entry
        $ord = 0; if (H-Has $c 'order') { $ord = [int]$c.order }
        # NOT a double closing brace here: the entry object needs exactly one }, the entries object is
        # closed by the caller. An extra } broke the whole gamedata reply once any title existed.
        $parts += ('"' + $tid + '":{"tid":"' + $tid + '","level":' + $lv + ',"exp":' + $exp0 + ',"order":' + $ord + ',"props":[' + ($pp -join ',') + ']}')
      }
    }
    return '{"entries":{' + ($parts -join ',') + '},"activeNum":' + $lvl + '}'
  }
  # fight-time bonus of the active titles: position -> { attr -> value }, ratio flagged by the
  # attrType so the caller can send it to the right bucket
  function H-ChenghaoBonus($st) {
    $out = @{}
    if (-not $st -or -not (H-Has $st 'ch')) { return $out }
    foreach ($pr in $st.ch.PSObject.Properties) {
      $tid = [string]$pr.Name
      $c = H-CfgRow 'chenghao' $tid
      if (-not $c) { continue }
      $lv = 0
      try { $lv = [int]$pr.Value.level } catch {}
      if ($lv -le 0) { continue }
      foreach ($q in @($c.props)) {
        if (-not $q -or -not $q.attrName) { continue }
        $pos = [string]$q.attrPosition
        if (-not $out.ContainsKey($pos)) { $out[$pos] = @{} }
        $av = [double]$q.basePropVal + ([double]$q.incPropVal * ($lv - 1))
        $k = [string]$q.attrName
        # "percentage" is a MULTIPLIER only for the main five; hr/dr/chr/crr/cm and the special
        # attrs are already percentages, so their percentage props are plain adds (jin gang
        # +0.25% arrives as attrType=percentage attrVal=0.0025 and must land on "hard", not "r_hard").
        $kk = $k
        if (([string]$q.attrType -ne 'value') -and ($k -eq 'hp' -or $k -eq 'ap' -or $k -eq 'mp' -or $k -eq 'dex' -or $k -eq 'dp')) { $kk = 'r_' + $k }
        $out[$pos][$kk] = [double]$out[$pos][$kk] + $av
      }
    }
    return $out
  }
  # ---- heroines (xia nv) -------------------------------------------------------------------
  # One owned heroine as the client stores it in md.heroines[tid]. Only the fields the screens
  # actually read are filled in; the rest are inert defaults.
  # md.heroines[tid] fields the heroine screens actually read:
  #   benefit / friendship_benefit / suit_benefit : maps att -> number, iterated with pairs() by
  #     HeroineUtil.juexueBonus, so they must be tables ({} is fine). Att keys must come from
  #     cfg.heroineAttrs or the client adds onto nil.
  #   bonusType / bonusType2 : strings ("" = none); bonus / bonus2 : the numbers currently active
  #     for those two special skills. A missing key makes the client do nil arithmetic.
  #   bonusTp / bonusTp2 : the tp ("jin jie") table, rendered one row per entry by the tp screen.
  function H-HeroineJ($st, $tid) {
    $o = H-BagObj $st 'xn' $tid
    $lv = 1; $tp = 0; $ex = 0; $ch = 0; $fl = 0; $fe = 0
    if ($o) {
      if (H-Has $o 'level') { $lv = [int]$o.level }
      if (H-Has $o 'tpLevel') { $tp = [int]$o.tpLevel }
      if (H-Has $o 'exp') { $ex = [int]$o.exp }
      if (H-Has $o 'charm') { $ch = [int]$o.charm }
      if (H-Has $o 'friendLevel') { $fl = [int]$o.friendLevel }
      if (H-Has $o 'friendExp') { $fe = [int]$o.friendExp }
    }
    # "value" is the heroine's worth (shenjia). The team-value screen adds it straight onto the
    # hero values, and it must exist or that screen dies with "arithmetic on field 'value'".
    # Scale each benefit by cfg heroineValues (hp 2.5, ap 1.0, dex 1.5, ...).
    $val = 0.0
    $hc = H-CfgRow 'heroines' $tid
    if ($hc -and $hc.benefit) {
      $vmap = $null; try { $vmap = H-CfgRow 'heroineValues' 'hp' } catch {}
      foreach ($pr in $hc.benefit.PSObject.Properties) {
        $b = $pr.Value
        if (-not $b -or -not $b.att) { continue }
        $amt = [double]$b.base + ([double]$b.growth * ($lv - 1))
        $mul = 1.0
        # heroineValues is a "<raw> N" table: read the text and strip the marker
        $raw = H-CfgRaw 'heroineValues' ([string]$b.att)
        if ($raw) { $t2 = ([string]$raw).Trim(); if ($t2 -like '<raw>*') { $t2 = $t2.Substring(5).Trim() }; if ($t2) { $mul = [double]$t2 } }
        $val = $val + ($amt * $mul)
      }
    }
    # benefit map (att -> number) for the attribute screen, same base + growth * (level - 1) rule
    $bj = '{}'
    if ($hc -and $hc.benefit) {
      $bp = @()
      foreach ($pr in $hc.benefit.PSObject.Properties) {
        $b = $pr.Value
        if (-not $b -or -not $b.att) { continue }
        $amt = [double]$b.base + ([double]$b.growth * ($lv - 1))
        $bp += ('"' + [string]$b.att + '":' + [int][Math]::Round($amt))
      }
      $bj = '{' + ($bp -join ',') + '}'
    }
    # special skill of the config row, and the value currently active for the stored tp level
    $bt = ''; $bt2 = ''
    if ($hc) {
      if (H-Has $hc 'bonusType') { $bt = [string]$hc.bonusType }
      if (H-Has $hc 'bonusType2') { $bt2 = [string]$hc.bonusType2 }
    }
    if ($bt -eq 'null') { $bt = '' }
    if ($bt2 -eq 'null') { $bt2 = '' }
    $bn = 0.0; $bn2 = 0.0
    if ($hc -and $tp -gt 0) {
      $arr1 = @(); if (H-Has $hc 'bonusTp') { $arr1 = @($hc.bonusTp) }
      $arr2 = @(); if (H-Has $hc 'bonusTp2') { $arr2 = @($hc.bonusTp2) }
      if ($arr1.Count -ge $tp) { $bn = [double]$arr1[$tp - 1].bonus }
      if ($arr2.Count -ge $tp) { $bn2 = [double]$arr2[$tp - 1] }
    }
    # tp rows: [{bonus, level, grade, value, items:[{id, num}]}]
    $btpP = @()
    if ($hc -and (H-Has $hc 'bonusTp')) {
      foreach ($e in @($hc.bonusTp)) {
        if (-not $e) { continue }
        $its = @()
        if (H-Has $e 'items') { foreach ($it in @($e.items)) { if ($it) { $its += ('{"id":"' + [string]$it.id + '","num":' + $(if (H-Has $it 'num') { [int]$it.num } else { 1 }) + '}') } } }
        $btpP += ('{"bonus":' + ([double]$e.bonus) + ',"level":' + $(if (H-Has $e 'level') { [int]$e.level } else { 1 }) + ',"grade":' + $(if (H-Has $e 'grade') { [int]$e.grade } else { 1 }) + ',"value":' + $(if (H-Has $e 'value') { [double]$e.value } else { 0 }) + ',"items":[' + ($its -join ',') + ']}')
      }
    }
    $btp2P = @()
    if ($hc -and (H-Has $hc 'bonusTp2')) { foreach ($x in @($hc.bonusTp2)) { $btp2P += ([string]([double]$x)) } }
    $luc = $null; if ($o) { $luc = H-XnLuc $st $tid }
    $lct = 0; $lcc = 0; $lcg = 0
    if ($luc) { $lct = [int]$luc.talk; $lcc = [int]$luc.care; $lcg = [int]$luc.gift }
    # friendship points (the client prints these and derives the level itself), the daily counter
    # and whether the three worn pieces form a suit (it only plays the suit effect when true)
    $fsp = 0; if ($o -and (H-Has $o 'fship')) { $fsp = [int]$o.fship }
    $fsd = 0; if ($o -and (H-Has $o 'fsd')) { $fsd = [int]$o.fsd }
    $fstg = ''
    try {
      $stgs = H-CfgRow 'heroinesGift' 'stages'
      if ($stgs) { foreach ($pr in $stgs.PSObject.Properties) { $s = $pr.Value; if ($s -and (H-Has $s 'min') -and $fl -ge [int]$s.min -and $fl -le [int]$s.max) { $fstg = [string]$pr.Name } } }
    } catch {}
    $sact = $false
    # AH025 (Xiang'er) has no row in cfg.heroinesGift.heroines (that table only covers AH002..AH023),
    # so HeroineUtil.getNextLevelBonus does cfg.heroinesGift.heroines[tid].bonus and throws, which
    # kills the whole "xia nv pei yang" (flower sending) screen. HeroineFriendView only asks for the
    # next-level bonus while friendship_level < cfg.heroinesGift.levelLimit, so reporting the limit
    # for heroines the gift table does not know keeps that page renderable.
    $giftKnows = $true
    $giftLimit = 30
    try {
      $ghAll = H-CfgRow 'heroinesGift' 'heroines'
      if ($ghAll -and -not (H-Has $ghAll $tid)) { $giftKnows = $false }
      $glRaw = H-CfgRaw 'heroinesGift' 'levelLimit'
      if ($glRaw) {
        $glT = ([string]$glRaw).Trim()
        if ($glT -like '<raw>*') { $glT = $glT.Substring(5).Trim() }
        $glN = 0
        if ([int]::TryParse($glT, [ref]$glN)) { $giftLimit = $glN }
      }
    } catch {}
    if (-not $giftKnows) {
      if ($fl -lt $giftLimit) { $fl = $giftLimit }
      if (-not $fstg) { $fstg = 'FD010' }
    }
    if (H-Has $st 'xneq') { $wn = 0; foreach ($e in @($st.xneq)) { if ($e -and (H-Has $e 'hid') -and [string]$e.hid -eq [string]$tid) { $wn++ } }; if ($wn -ge 3) { $sact = $true } }
    # tour_exp: what the tour (yunyou) page prints under the heroine level; the view calls
    # setString on it, so a missing key throws and the panel stays empty
    $texp = 0
    if (H-Has $st 'xtourxp') { if (H-Has $st.xtourxp $tid) { $texp = [int]$st.xtourxp.$tid } }
    return '{"tid":"' + $tid + '","level":' + $lv + ',"tpLevel":' + $tp + ',"exp":' + $ex + ',"tour_exp":' + $texp + ',"charm":' + $ch + ',"friendLevel":' + $fl + ',"friendExp":' + $fe + ',"friendship":' + $fsp + ',"friendship_level":' + $fl + ',"friendship_stage":"' + $fstg + '","daily_friendship":' + $fsd + ',"suit_active":' + $(if ($sact) { 'true' } else { 'false' }) + ',"value":' + [int][Math]::Round($val) + ',"benefit":' + $bj + ',"friendship_benefit":' + (H-XnFriendBenefitJ $tid $fl) + ',"suit_benefit":' + (H-XnSuitBenefitJ $st $tid) + ',"bonusType":"' + $bt + '","bonusType2":"' + $bt2 + '","bonus":' + $bn + ',"bonus2":' + $bn2 + ',"bonusTp":[' + ($btpP -join ',') + '],"bonusTp2":[' + ($btp2P -join ',') + '],"levelUpCounter":{"talk":' + $lct + ',"care":' + $lcc + ',"gift":' + $lcg + '},"equips":' + (H-XeSlotsJ $st $tid) + ',"equipShards":{},"shards":{},"friendship_items_limit":{},"states":[]}'
  }
  # ---- heroine equip suits ---------------------------------------------------------------
  # cfg.heroineEquipSuits: 11 rows {part_ids:[3 equip tids], bonus:[{type, value}]}. Wearing all
  # three parts of a suit on the SAME heroine activates the bonus. `type` is one of
  # yuanwu/juexue/juling; only yuanwu and juexue are in cfg.heroineAttrs, and the client adds the
  # numbers into an attr table that starts from that whitelist, so juling must NOT be emitted
  # (nil + number would throw).
  function H-XnSuitWhitelist {
    if ($script:xnAttrSet) { return $script:xnAttrSet }
    $set = @{}
    foreach ($k in @('hp','ap','mp','dex','dp','hr','dr','chr','crr','cm','podan','shixue','xuruo','suilie','jinjia','chenmo','fanzhen','poxu','jili','mihun','jinwu','yuanwu','juexue','lianji','xixue','zhansha','tuxi','hunhou','huti','poji','houjia','jianding')) { $set[$k] = 1 }
    $script:xnAttrSet = $set
    return $set
  }
  function H-XnSuitBenefitJ($st, $tid) {
    $p = @()
    if (-not $st -or -not (H-Has $st 'xneq')) { return '{}' }
    # tids the heroine currently wears
    $worn = @{}
    foreach ($e in @($st.xneq)) {
      if (-not $e) { continue }
      if (-not (H-Has $e 'hid') -or [string]$e.hid -ne [string]$tid) { continue }
      $worn[[string]$e.tid] = 1
    }
    if ($worn.Count -lt 3) { return '{}' }
    $null = H-CfgRaw 'heroineEquipSuits' 'TZ001'
    $dict = $null; try { $dict = $script:cfgCache['heroineEquipSuits'] } catch {}
    if (-not $dict) { return '{}' }
    $wl = H-XnSuitWhitelist
    $acc = @{}
    foreach ($kv in $dict.GetEnumerator()) {
      $row = $null; try { $row = ($kv.Value | ConvertFrom-Json) } catch {}
      if (-not $row -or -not $row.part_ids -or -not $row.bonus) { continue }
      $all = $true
      foreach ($partTid in @($row.part_ids)) { if (-not $worn.ContainsKey([string]$partTid)) { $all = $false; break } }
      if (-not $all) { continue }
      foreach ($b in @($row.bonus)) {
        if (-not $b -or -not $b.type) { continue }
        $ty = [string]$b.type
        if (-not $wl.ContainsKey($ty)) { continue }
        $acc[$ty] = [double]$acc[$ty] + [double]$b.value
      }
    }
    foreach ($k in @($acc.Keys)) { $p += ('"' + $k + '":' + ([double]$acc[$k])) }
    return '{' + ($p -join ',') + '}'
  }
  # ---- heroine friendship ("jiao you") ----------------------------------------------------
  # cfg.heroinesGift.heroines[tid].bonus holds FD001..FD010 attribute maps, one row per friendship
  # level; the client shows the sum of the levels reached as `friendship_benefit`.
  # friendship_benefit, exactly like the client's getPreviewList: the stage row (FD001..FD003) of
  # the heroine's cfg "bonus" times ratios[level].bonus, rounded to 2 decimals
  function H-XnFriendBenefitJ($tid, $lvl) {
    $lvl = [int]$lvl
    if ($lvl -le 0) { return '{}' }
    $row = $null
    try { $row = (H-CfgRow 'heroinesGift' 'heroines').$tid } catch {}
    if (-not $row -or -not $row.bonus) { return '{}' }
    $ratios = $null; try { $ratios = @(H-CfgRow 'heroinesGift' 'ratios') } catch {}
    $stages = $null; try { $stages = H-CfgRow 'heroinesGift' 'stages' } catch {}
    $stg = ''
    if ($stages) { foreach ($pr in $stages.PSObject.Properties) { $s = $pr.Value; if ($s -and (H-Has $s 'min') -and (H-Has $s 'max') -and $lvl -ge [int]$s.min -and $lvl -le [int]$s.max) { $stg = [string]$pr.Name } } }
    if (-not $stg) { return '{}' }
    $base = $null; if (H-Has $row.bonus $stg) { $base = $row.bonus.$stg }
    if (-not $base) { return '{}' }
    $rat = $null
    if ($ratios -and $lvl -ge 1 -and $lvl -le $ratios.Count) { $rat = $ratios[$lvl - 1] }
    if (-not $rat -or -not $rat.bonus) { return '{}' }
    $wl = H-XnSuitWhitelist
    $p = @()
    foreach ($pr in $base.PSObject.Properties) {
      $ty = [string]$pr.Name
      if (-not $wl.ContainsKey($ty)) { continue }
      $rf = 0.0; if (H-Has $rat.bonus $ty) { $rf = [double]$rat.bonus.$ty }
      $p += ('"' + $ty + '":' + [Math]::Round([double]$pr.Value * $rf, 2))
    }
    return '{' + ($p -join ',') + '}'
  }
  # Heroine daily action counters. The client's level-up panel reads
  # heroine.levelUpCounter[way] and shows cfg.heroineLevelup.ways[way].times - that counter
  # (cl_src.lua 243131-243142); without the field updateWays throws "attempt to index field
  # 'levelUpCounter'", which is what froze the panel after every level-up. Stored per heroine in the
  # save as xn[tid].luc = { d = yyyyMMdd, talk = n, care = n, gift = n } and reset on a new day.
  function H-XnLuc($st, $tid) {
    $today = (Get-Date).ToString('yyyyMMdd')
    # kept in a top-level map (save: xluc[tid] = {d, talk, care, gift}): H-Load rebuilds the xn
    # entries with only the known fields, so anything stored inside them is dropped on load
    if (-not (H-Has $st 'xluc')) { $st | Add-Member -NotePropertyName xluc -NotePropertyValue ([pscustomobject]@{}) -Force }
    if (-not (H-Has $st.xluc $tid)) { $st.xluc | Add-Member -NotePropertyName $tid -NotePropertyValue ([pscustomobject]@{ d = $today; talk = 0; care = 0; gift = 0 }) -Force }
    $luc = $st.xluc.([string]$tid)
    if (-not (H-Has $luc 'd') -or [string]$luc.d -ne $today) {
      $luc | Add-Member -NotePropertyName d -NotePropertyValue $today -Force
      foreach ($k in @('talk', 'care', 'gift')) { $luc | Add-Member -NotePropertyName $k -NotePropertyValue 0 -Force }
    }
    foreach ($k in @('talk', 'care', 'gift')) { if (-not (H-Has $luc $k)) { $luc | Add-Member -NotePropertyName $k -NotePropertyValue 0 -Force } }
    return $luc
  }
  # md.heroines is a map keyed by heroine tid; an empty object is valid and keeps the pages happy
  function H-HeroinesJ($st) {
    $p = @()
    if ($st -and (H-Has $st 'xn')) {
      foreach ($k in @($st.xn.PSObject.Properties.Name)) { $p += ('"' + $k + '":' + (H-HeroineJ $st $k)) }
    }
    return '{' + ($p -join ',') + '}'
  }
  # one formation row bonus by formation tid + level. Split out so the NPC rivals (which have no
  # save of their own) get exactly the same rows the arena panel advertises for them.
  function H-FormBonusCfg($ftid, $flv, $cell) {
    $out = @{}
    if (-not $ftid) { return $out }
    $c = H-CfgRow 'formations' ([string]$ftid)
    if (-not $c) { return $out }
    $row = H-SlotRow $cell
    $rowCfg = $c.$row
    if (-not $rowCfg -or -not $rowCfg.type) { return $out }
    $lv = 1; if ([int]$flv -gt 0) { $lv = [int]$flv }
    $add = [double]$rowCfg.add
    if ($c.growth -and (H-Has $c.growth $row)) { $add += [double]$c.growth.$row * ($lv - 1) }
    $ty = [string]$rowCfg.type
    if (@('hp', 'ap', 'mp', 'dex', 'dp') -contains $ty) { $out['r_' + $ty] = $add } else { $out[$ty] = $add }
    return $out
  }
  function H-FormBonus($st, $cell) {
    $out = @{}
    if (-not (H-Has $st 'fid')) { return $out }
    $f = $null
    foreach ($x in @($st.forms)) { if ($x -and [string]$x.id -eq [string]$st.fid) { $f = $x } }
    if (-not $f) { return $out }
    $lv = 1; if (H-Has $f 'level') { $lv = [int]$f.level }
    return (H-FormBonusCfg ([string]$f.tid) $lv $cell)
  }
  # the formation an arena rival actually fields. An NPC row carries the same FA000 / level 1 the
  # rank row reports, so its detail panel and its battle agree; a player row reads its own save.
  function H-RivalForm($rival) {
    $tid = 'FA000'; $lv = 1
    if ($rival -and (H-Has $rival 'ftid') -and $rival.ftid) { $tid = [string]$rival.ftid }
    if ($rival -and (H-Has $rival 'flv') -and [int]$rival.flv -gt 0) { $lv = [int]$rival.flv }
    return [pscustomobject]@{ tid = $tid; lv = $lv }
  }
  # side-1 units from the deployed slots. Each unit folds the formation row bonus of its own cell
  # into the bonus handed to H-HeroJ, which already stacks equips, jingluo, biguan, rendu, awake,
  # marriages, soul stones and skills.
  # what the active menpai miji page set does: aoyi -> all our heroes' special attributes, kexing /
  # jueyao -> the enemy's skill damage / release rate by range+difficulty, plus the book level's hp
  # bonus. The multiplicanda copy the client's BookUtil.getPageBonus (x1 for aoyi, x0.2 otherwise,
  # all of it scaled by the current heroine's juexue suit bonus).
  function H-BookEffect($st) {
    $r = @{ aoyi = @{}; hp = 0.0; juexue = 0.0; kexing = @{}; jueyao = @{} }
    if (-not $st -or -not (H-Has $st 'ab1') -or -not $st.ab1) { return $r }
    $tid = [string]$st.ab1
    if (-not (H-Has $st 'books') -or -not $st.books -or -not (H-Has $st.books $tid)) { return $r }
    $b = $st.books.$tid
    if ((H-Has $st 'curXn') -and $st.curXn) {
      $sj = H-XnSuitBenefitJ $st ([string]$st.curXn)
      try { $so = $sj | ConvertFrom-Json; if ($so.PSObject.Properties.Name -contains 'juexue') { $r.juexue = [double]$so.juexue } } catch {}
    }
    foreach ($pt in @('aoyi', 'kexing', 'jueyao')) {
      $pv = H-MijiPageVal $b $pt
      if (-not $pv.benefitId) { continue }
      $tab = $null; try { $tab = H-CfgRow 'menpaimiji' $pt } catch {}
      if (-not $tab -or -not (H-Has $tab $pv.benefitId)) { continue }
      $e = $tab.($pv.benefitId)
      if (-not $e) { continue }
      $b0 = 0.0; if (H-Has $e 'bonus') { $b0 = [double]$e.bonus }
      $lb = 0.0; if (H-Has $e 'levelBonus') { $lb = [double]$e.levelBonus }
      $raw = ($b0 + $lb * [int]$pv.level) * (1.0 + $r.juexue)
      if ($pt -eq 'aoyi') {
        $att = [string]$e.attribute
        if ($att) { $r.aoyi[$att] = [double]$r.aoyi[$att] + [Math]::Round($raw, 0) }
      } else {
        $key = [string]$e.range + '|' + [string]$e.difficulty
        $v = [Math]::Round($raw * 0.2, 1)
        $r.$pt[$key] = [double]$r.$pt[$key] + $v
      }
    }
    $lv = 1; if (H-Has $b 'level') { $lv = [int]$b.level }
    $lr = H-MijiBookLevelRow $lv
    if ($lr -and (H-Has $lr 'hpBonus')) { $r.hp = [double]$lr.hpBonus }
    return $r
  }
  function H-DeployUnits($st) {
    $out = @()
    # zhuwei helpers boost the whole line-up (same numbers the helper screen shows)
    $zb = H-ZwBenefit $st
    $bk = H-BookEffect $st
    $slots = H-Slots $st
    for ($bi = 0; $bi -lt 7; $bi++) {
      $t = $null; if ($bi -lt $slots.Count) { $t = $slots[$bi] }
      if (-not $t) { continue }
      $tid = [string]$t
      $eb = H-EquipBonus $st $tid
      $fb = H-FormBonus $st $bi
      foreach ($k in @($fb.Keys)) { $eb[$k] = [double]$eb[$k] + [double]$fb[$k] }
      # titles (chenghao) are bucketed by formation row: a front cell takes the "front" column of
      # every active title, a middle cell the "middle" column, a back cell the "back" one
      $cbAll = H-ChenghaoBonus $st
      if ($cbAll.Count -gt 0) {
        $rowKey = H-SlotRow $bi
        if ($cbAll.ContainsKey($rowKey)) {
          $cb = $cbAll[$rowKey]
          foreach ($k in @($cb.Keys)) { $eb[$k] = [double]$eb[$k] + [double]$cb[$k] }
        }
      }
      $lv = 1; $ex = 0; $hid = 1
      if ($tid -eq [string]$st.hero) {
        $lv = [int]$st.heroLevel; $ex = $st.heroExp
      } else {
        $lv = [Math]::Max(1, (H-BagGet $st.hlv $tid)); $ex = (H-BagGet $st.hexp $tid)
        $hid = [array]::IndexOf(@($st.xheroes), $tid) + 2
      }
      $hj = H-HeroJ $tid $hid $lv $ex (H-Eids $st $tid) $eb $true
      $o = $null; try { $o = $hj | ConvertFrom-Json } catch {}
      if (-not $o) { continue }
      if ($zb.Count -gt 0) {
        foreach ($zk in @($zb.Keys)) {
          if ($o.PSObject.Properties.Name -contains $zk) { $o.$zk = [double]$o.$zk + [double]$zb[$zk] }
        }
      }
      # menpai miji: the aoyi page lifts every deployed hero's special stat, the book level scales hp
      if ($bk.hp -gt 0) { $o.hp = [int][Math]::Round([double]$o.hp * (1.0 + $bk.hp)) }
      if ($bk.aoyi.Count -gt 0) {
        foreach ($ak in @($bk.aoyi.Keys)) {
          if ($o.PSObject.Properties.Name -contains $ak) { $o.$ak = [double]$o.$ak + [double]$bk.aoyi[$ak] }
        }
      }
      # hero JSON handed to the arena detail panel: rebuild it AFTER the helper / book merges, so
      # the panel shows exactly what the battle will use (the pre-merge H-HeroJ string would drop
      # the helpers' contributions).
      $hj = (ConvertTo-Json -InputObject $o -Depth 8 -Compress)
      $sk = ''; if ($o.skill -and $o.skill.tid) { $sk = [string]$o.skill.tid }
      $out += [pscustomobject]@{
        side = 1; slot = ($bi + 1); lv = [int]$lv
        hp = [int]([int]$o.hp * $script:hpX); dex = [int]$o.dex; ap = [int]$o.ap; dp = [int]$o.dp
        hr = [int]$o.hr; dr = [int]$o.dr; chr = [int]$o.chr; crr = [int]$o.crr; cm = [int]$o.cm; mp = [int]$o.mp
        sap = (H-XiuSp $o 'skill_add_ap'); tuxi = [double]$o.tuxi; random = [double]$o.random
        zhansha = [double]$o.zhansha; podan = [double]$o.podan; houjia = [double]$o.houjia
        hard = [double]$o.hard; jianding = [double]$o.jianding; lianji = [double]$o.lianji
        absorb_add_rate = (H-XiuSp $o 'absorb_add_rate'); absorb_add_dp = (H-XiuSp $o 'absorb_add_dp')
        absorb_del_rate = (H-XiuSp $o 'absorb_del_rate'); absorb_del_dp = (H-XiuSp $o 'absorb_del_dp')
        poji = [double]$o.poji; xixue = [double]$o.xixue; hunhou = [double]$o.hunhou; huti = [double]$o.huti
        tid = $tid; sk = $sk; j = ('"' + $tid + '"'); hj = $hj
        skl = (H-UnitSkills $o $tid $true); sar = (H-XiuSp $o 'skill_add_rate')
        kx = $bk.kexing; jy = $bk.jueyao
      }
    }
    return , $out
  }
  # side-2 units from hero tids at a given level (arena / rob / grudge / summit opponents).
  # $mul lets a rival field a tougher team than the bare cfg numbers, because a player hero also
  # carries equipment, jingluo, biguan, rendu, awake, soul stones and the formation row bonus.
  function H-PvpUnits($tids, $level, $mul = 1.0, $ftid = '', $flv = 1) {
    $out = @(); $i = 0
    foreach ($t in @($tids)) {
      if (-not $t) { continue }
      # the rival's formation row bonus for THIS slot (same rows the arena panel advertises)
      $eb = @{}
      $fb = H-FormBonusCfg $ftid $flv $i
      foreach ($k in @($fb.Keys)) { $eb[$k] = [double]$eb[$k] + [double]$fb[$k] }
      $hj = H-HeroJ ([string]$t) ($i + 2) ([int]$level) 0 '[]' $eb
      $o = $null; try { $o = $hj | ConvertFrom-Json } catch {}
      if (-not $o) { continue }
      $sk = ''; if ($o.skill -and $o.skill.tid) { $sk = [string]$o.skill.tid }
      $out += [pscustomobject]@{
        side = 2; slot = ($i + 1); lv = [int]$level
        hp = [int](([int]$o.hp * $mul) * $script:hpX); dex = [int]([int]$o.dex * $mul)
        ap = [int]([int]$o.ap * $mul); dp = [int]([int]$o.dp * $mul)
        hr = [int]$o.hr; dr = [int]$o.dr; chr = [int]$o.chr; crr = [int]$o.crr; cm = [int]$o.cm; mp = [int]$o.mp
        sap = (H-XiuSp $o 'skill_add_ap'); tuxi = [double]$o.tuxi; random = [double]$o.random
        zhansha = [double]$o.zhansha; podan = [double]$o.podan; houjia = [double]$o.houjia
        hard = [double]$o.hard; jianding = [double]$o.jianding; lianji = [double]$o.lianji
        absorb_add_rate = (H-XiuSp $o 'absorb_add_rate'); absorb_add_dp = (H-XiuSp $o 'absorb_add_dp')
        absorb_del_rate = (H-XiuSp $o 'absorb_del_rate'); absorb_del_dp = (H-XiuSp $o 'absorb_del_dp')
        poji = [double]$o.poji; xixue = [double]$o.xixue; hunhou = [double]$o.hunhou; huti = [double]$o.huti
        tid = [string]$t; sk = $sk; j = ('"' + [string]$t + '"'); hj = $hj; ftid = [string]$ftid; flv = [int]$flv
        skl = (H-UnitSkills $o ([string]$t) $false); sar = (H-XiuSp $o 'skill_add_rate')
      }
      $i++
    }
    return , $out
  }
  # A rival line-up: the better the rank the fuller the team, and the same rival always fields the
  # same heroes (picked deterministically from the hero pool).
  # the hero tids an NPC rival fields: main hero first, then a deterministic draw from the pool.
  # Split out of H-RivalUnits so the arena detail view (104) can show the exact same line-up
  # that the battle will use.
  function H-RivalTids($rival) {
    $rank = 1; if ($rival -and (H-Has $rival 'rank')) { $rank = [int]$rival.rank }
    $n = 5
    if ($rank -le 3) { $n = 7 } elseif ($rank -le 10) { $n = 6 }
    $pool = @($HeroTids)
    if ($pool.Count -eq 0) { $pool = @('HA002', 'HB113', 'HC208') }
    $seed = 0
    if ($rival -and $rival.id) { foreach ($ch in ([string]$rival.id).ToCharArray()) { $seed = ($seed * 31 + [int][char]$ch) % 100000 } }
    $tids = @()
    if ($rival -and (H-Has $rival 'mainHero') -and $rival.mainHero) { $tids += [string]$rival.mainHero }
    $k = $seed
    while ($tids.Count -lt $n) {
      $cand = [string]$pool[$k % $pool.Count]
      if ($tids -notcontains $cand) { $tids += $cand }
      $k = $k + 7
      if ($k -gt ($seed + 5000)) { break }
    }
    return , $tids
  }
  function H-RivalUnits($rival, $mul) {
    $lvl = 0; if ($rival -and (H-Has $rival 'level')) { $lvl = [int]$rival.level }
    if ($lvl -lt 1) { $lvl = 80 }
    $tids = H-RivalTids $rival
    $fr = H-RivalForm $rival
    return (H-PvpUnits $tids $lvl $mul $fr.tid $fr.lv)
  }
  # A stored stat turns into a proc chance exactly the way the client displays it
  # (HeroUtils.setFixAttribute): pct = value * 100 / (2 * (level + 25)); cm is divided by 1.8 again.
  function H-StatPct($v, $lv) {
    $d = 2.0 * ([int]$lv + 25)
    if ($d -le 0) { return 0.0 }
    return [double]$v * 100.0 / $d
  }
  # Position column of a deploy cell: 1 = front (head), 2 = middle, 3 = back. Same cells as
  # H-SlotRow, which follows the client's DeployingSlotView.getSlotLocation.
  function H-SlotCol($cell) {
    $i = [int]$cell
    if ($i -eq 1) { return 1 }
    if ($i -eq 0 -or $i -eq 3 -or $i -eq 5) { return 2 }
    return 3
  }
  # Horizontal row (1..3) of a deploy cell inside its own column: the three middle cells 0/3/5 and the
  # three back cells 2/4/6 fill the three rows, and the single front cell sits in the middle row.
  function H-SlotRowIdx($cell) {
    $i = [int]$cell
    if ($i -eq 1) { return 2 }
    if ($i -eq 0 -or $i -eq 2) { return 1 }
    if ($i -eq 3 -or $i -eq 4) { return 2 }
    return 3
  }
  # Target choice: hit the front column first, then the middle, then the back. Inside one column take
  # the enemy standing in the attacker's own row, falling back to the nearest row. This is the rule
  # the user described: once the front dies, the three middle heroes are attacked by row.
  function H-PickTarget($bt, $hpNow, $a) {
    # random ("wuxu"): a chance to ignore the position order and hit any living enemy
    $rv = [double]$a.random
    if ($rv -gt 0 -and (($rng.NextDouble() * 100.0) -lt [Math]::Min(100.0, $rv * 100.0))) {
      $any = @($bt | Where-Object { $_.side -ne $a.side -and $hpNow["$($_.side):$($_.slot)"] -gt 0 })
      if ($any.Count -gt 0) { return $any[$rng.Next($any.Count)] }
    }
    $ar = H-SlotRowIdx ([int]$a.slot - 1)
    $best = $null; $bestCol = 99; $bestDr = 99
    foreach ($u in $bt) {
      if ($u.side -eq $a.side) { continue }
      if ($hpNow["$($u.side):$($u.slot)"] -le 0) { continue }
      $c = H-SlotCol ([int]$u.slot - 1)
      $dr = [Math]::Abs((H-SlotRowIdx ([int]$u.slot - 1)) - $ar)
      if ($c -lt $bestCol -or ($c -eq $bestCol -and $dr -lt $bestDr)) {
        $best = $u; $bestCol = $c; $bestDr = $dr
      }
    }
    return $best
  }
  $script:simWin = 1
  # Simulate the fight for real: units act in dex order, a hit can be dodged, crit follows the
  # attacker crit against the target crit-resist, and crit-power scales crit damage. The outcome is
  # whatever the numbers say; $script:simWin carries 1/0 to whoever builds the reply.
  function H-SimBattle($bt) {
    $hpNow = @{}
    $hchg = @{}   # huti charges left per unit ("side:slot")
    # the player's menpai miji pages: kexing cuts the enemy's skill (and normal) damage, jueyao its
    # release rate. Attached to our units by H-DeployUnits.
    $script:kxM = @{}; $script:jyM = @{}
    $u1 = @($bt | Where-Object { $_.side -eq 1 -and ($_.PSObject.Properties.Name -contains 'kx') }) | Select-Object -First 1
    if ($u1) { if ($u1.kx) { $script:kxM = $u1.kx }; if ($u1.jy) { $script:jyM = $u1.jy } }
    # Heroine suit damage bonuses (cfg.heroineAttrs group "suit"): juexue boosts our SKILL damage
    # and yuanwu boosts our NORMAL attack damage, both as a percentage. They come from the three
    # worn pieces matching heroineEquipSuits.part_ids of the active heroine (TZ009 = 0.18 for AH022).
    $ywMul = 1.0; $jxMul = 1.0
    if ($script:cur -and (H-Has $script:cur 'curXn') -and $script:cur.curXn) {
      try {
        $so = (H-XnSuitBenefitJ $script:cur ([string]$script:cur.curXn)) | ConvertFrom-Json
        if ($so -and ($so.PSObject.Properties.Name -contains 'yuanwu')) { $ywMul = 1.0 + [double]$so.yuanwu }
        if ($so -and ($so.PSObject.Properties.Name -contains 'juexue')) { $jxMul = 1.0 + [double]$so.juexue }
      } catch {}
    }
    if ($ywMul -ne 1.0 -or $jxMul -ne 1.0) { H-Log ("heroine suit: yuanwu x" + $ywMul + " juexue x" + $jxMul) }
    foreach ($u in $bt) { $hpNow["$($u.side):$($u.slot)"] = $u.hp }
    $roundsJ = @()
    for ($r = 1; $r -le 12; $r++) {
      $alive1 = @($bt | Where-Object { $_.side -eq 1 -and $hpNow["$($_.side):$($_.slot)"] -gt 0 })
      $alive2 = @($bt | Where-Object { $_.side -eq 2 -and $hpNow["$($_.side):$($_.slot)"] -gt 0 })
      if ($alive1.Count -eq 0 -or $alive2.Count -eq 0) { break }
      $order = @($bt | Where-Object { $hpNow["$($_.side):$($_.slot)"] -gt 0 } | Sort-Object -Property dex -Descending)
      $acts = @()
      foreach ($a in $order) {
        $ahp = $hpNow["$($a.side):$($a.slot)"]
        if ($ahp -le 0) { continue }
        $tg = H-PickTarget $bt $hpNow $a
        if (-not $tg) { break }
        # Which skill to attempt: first a weighted draw over the unit's active skills, then one roll
        # against that skill's own release rate (skills.weight plus the per-hero skillWeight bonus)
        # plus the skill-release probability earned by special training (skill_add_rate, points).
        # Restored verbatim from the GitHub version (9cceffc) at the user's request.
        $kind = 'normal'; $skUse = $null
        # test switch: WXQ_NOSKILL=1 makes every unit use plain normal attacks, which is the only way
        # to exercise the lianji (combo) / counter paths against the maxed test line-up
        $skl = @(); if (-not $script:noSkill) { $skl = @($a.skl | Where-Object { $_ }) }
        if ($skl.Count -gt 0) {
          $tot = 0; foreach ($sk in $skl) { $tot += [int][Math]::Max(1, [double]$sk.w) }
          # draw variable renamed ($dr): it used to overwrite the round counter $r, so the tuxi
          # (round 1 only) check below never saw round 1 and never fired
          $dr = $rng.Next([Math]::Max(1, $tot))
          foreach ($sk in $skl) { $dr -= [int][Math]::Max(1, [double]$sk.w); if ($dr -lt 0) { $skUse = $sk; break } }
          if (-not $skUse) { $skUse = $skl[0] }
          # release rate is a MULTIPLIER on the skill's own weight (user decision 2026-12-12):
          # rel = w * (1 + skill_add_rate/100). Adding the two as points made every maxed hero cast
          # 100% of the time, erasing the "hard to cast" skills (weight 15) entirely.
          $rel = [double]$skUse.w * (1.0 + ([double]$a.sar / 100.0))
          # our menpai miji jueyao page lowers the enemy's release rate for its range/difficulty tier
          if ([int]$a.side -eq 2 -and $script:jyM -and $script:jyM.Count -gt 0) {
            $dw = [double]$skUse.w
            $dfc = '15'; if ($dw -ge 50) { $dfc = '50' } elseif ($dw -ge 30) { $dfc = '30' }
            $jk = [string]$skUse.range + '|' + $dfc
            if ($script:jyM.ContainsKey($jk)) { $rel = $rel * (1.0 - ([double]$script:jyM[$jk] / 100.0)) }
          }
          if ($r -eq 1 -and [double]$a.tuxi -gt 0) { $rel = $rel + ([double]$a.tuxi / 100.0) }
          if ($rel -gt 100.0) { $rel = 100.0 }
          if ($rel -lt 5.0) { $rel = 5.0 }
          if (($rng.NextDouble() * 100.0) -lt $rel) { $kind = [string]$skUse.tid }
        }
        # Targets. A normal attack hits the enemy picked above; a skill covers every enemy its
        # configured range reaches: single = one, all = everyone, sweep = its own row,
        # through = its own column, sputter = the row neighbours next to it.
        $tlist = @()
        if (($kind -ne 'normal') -and $skUse) {
          $tlist += $tg
          $pc = H-SlotCol ([int]$tg.slot - 1)
          $pr = H-SlotRowIdx ([int]$tg.slot - 1)
          $rg = [string]$skUse.range
          foreach ($u in $bt) {
            if ($u.side -eq $a.side) { continue }
            if ([int]$u.slot -eq [int]$tg.slot) { continue }
            if ($hpNow["$($u.side):$($u.slot)"] -le 0) { continue }
            $uc = H-SlotCol ([int]$u.slot - 1); $ur = H-SlotRowIdx ([int]$u.slot - 1)
            $hit = $false
            if ($rg -eq 'all') { $hit = $true }
            elseif ($rg -eq 'sweep' -and $ur -eq $pr) { $hit = $true }
            elseif ($rg -eq 'through' -and $uc -eq $pc) { $hit = $true }
            elseif ($rg -eq 'sputter' -and $ur -eq $pr -and [Math]::Abs($uc - $pc) -eq 1) { $hit = $true }
            if ($hit) { $tlist += $u }
          }
        } else {
          $tlist += $tg
        }
        # Crit is rolled PER TARGET, not per action: in an area skill every victim has its own crit
        # resist, so one victim can take a crit while another does not. The roll and the hdcr flag are
        # therefore produced inside the target loop below.
        $kindJ = '"normal"'
        if ($kind -ne 'normal') { $kindJ = '"' + $kind + '"' }
        $tgtJ = @(); $lastNormal = $null
        $first = $true
        $aKey = "$($a.side):$($a.slot)"
        # xixue ("guiyuan") and hunhou ("huichun") are rolled once per action
        $xixueOn = $false; $hunhouOn = $false
        if ($kind -eq 'normal' -and [double]$a.xixue -gt 0) {
          if (($rng.NextDouble() * 100.0) -lt [Math]::Min(100.0, [double]$a.xixue / 100.0)) { $xixueOn = $true }
        }
        if ($kind -ne 'normal' -and [double]$a.hunhou -gt 0) {
          if (($rng.NextDouble() * 100.0) -lt [Math]::Min(100.0, [double]$a.hunhou / 100.0)) { $hunhouOn = $true }
        }
        foreach ($t2 in $tlist) {
          $t2hp = $hpNow["$($t2.side):$($t2.slot)"]
          if ($t2hp -le 0) { continue }
          if ($first -and $kind -eq 'normal') {
            # Dodge: hit rate = 80% + hit% - dodge%, 10..100, applied the same way for both sides.
            $hitRate = 80.0 + (H-StatPct $a.hr $a.lv) - (H-StatPct $t2.dr $t2.lv)
            if ($hitRate -gt 100.0) { $hitRate = 100.0 }
            if ($hitRate -lt 10.0) { $hitRate = 10.0 }
            if (($rng.NextDouble() * 100.0) -ge $hitRate) {
              $tgtJ += [string]$t2.slot + ',0,' + $t2hp + ',' + $t2.hp + ',"000000000000000",' + $hpNow[$aKey] + ',' + $a.hp
              $first = $false
              continue
            }
          }
          $first = $false
          $isPrim = ([int]$t2.slot -eq [int]$tg.slot)
          # Crit, per target (option C): crit rate = 10% + attacker crit% - THIS target's crit resist%,
          # kept inside 0%..100%. Crit damage = 1.0 + crit power / 1.8, uncapped.
          $critRate = 10.0 + (H-StatPct $a.chr $a.lv) - (H-StatPct $t2.crr $t2.lv)
          if ($critRate -gt 100.0) { $critRate = 100.0 }
          if ($critRate -lt 0.0) { $critRate = 0.0 }
          $crit = '0'; $mult = 1.0
          if (($rng.NextDouble() * 100.0) -lt $critRate) {
            $crit = '1'; $mult = 1.0 + ((H-StatPct $a.cm $a.lv) / 1.8 / 100.0)
          }
          $huajie = $false
          # our menpai miji kexing page: the enemy's damage of this range/difficulty tier drops
          $kxPct = 0.0
          if ([int]$a.side -eq 2 -and $script:kxM -and $script:kxM.Count -gt 0) {
            $kk = 'normal|'
            if ($kind -ne 'normal' -and $skUse) {
              $dw2 = [double]$skUse.w
              $dfc2 = '15'; if ($dw2 -ge 50) { $dfc2 = '50' } elseif ($dw2 -ge 30) { $dfc2 = '30' }
              $kk = [string]$skUse.range + '|' + $dfc2
            }
            if ($script:kxM.ContainsKey($kk)) { $kxPct = [double]$script:kxM[$kk] }
          }
          if ($kind -eq 'normal') {
            # normal attack: attack power minus the target defence
            $dmg = $a.ap * (0.9 + 0.2 * $rng.NextDouble()) - $t2.dp * 0.5
            if ($dmg -lt ($a.ap * 0.15)) { $dmg = $a.ap * 0.15 }
            # heroine suit yuanwu: our normal attacks hit harder
            if ([int]$a.side -eq 1 -and $ywMul -ne 1.0) { $dmg = $dmg * $ywMul }
          } else {
            # skill: weighted ap/mp/dex mix taken from the skill ratios (sum = 10), scaled by power
            # and by the all-skill damage bonus. Internal energy (mp) itself is NOT a mitigation
            # term here: mp only drives the absorb chance and the mitigation it applies.
            $wAtk = ($a.ap * [double]$skUse.rap + $a.mp * [double]$skUse.rmp + $a.dex * [double]$skUse.rdex) / 10.0
            $dmg = $wAtk * ([double]$skUse.power / 100.0) * (1.0 + ([double]$a.sap / 100.0)) * (0.9 + 0.2 * $rng.NextDouble())
            if ($dmg -lt ($wAtk * 0.1)) { $dmg = $wAtk * 0.1 }
            # heroine suit juexue: our skills hit harder
            if ([int]$a.side -eq 1 -and $jxMul -ne 1.0) { $dmg = $dmg * $jxMul }
            $hjv = [double]$t2.houjia
            if ($hjv -gt 0) { $dmg = $dmg * (1.0 - [Math]::Min(1.0, $hjv / 10000.0)) }
            if (-not $isPrim) {
              $hdv = [double]$t2.hard
              if ($hdv -gt 0) { $dmg = $dmg * (1.0 - [Math]::Min(1.0, $hdv)) }
            }
            # huajie (absorb). The internal-energy term is the share difference
            # d = (target.mp - attacker.mp) / (target.mp + attacker.mp), plus a floor that
            # depends only on the target's ABSOLUTE mp (every 50k mp = 1 point, max 10):
            #   chance    = max(10 + 150*d, floor), capped at 100. A wide gap can never strip a
            #               high-mp defender of every absorb chance, and a total mp advantage
            #               still makes it near-certain
            #   mitigation = max(10 + 200*d*|d|, floor/2), capped at 99: a squared curve, so the
            #               reduction only becomes heavy once the gap is wide (3x+ mp); 99 keeps
            #               at least 1% of the damage so an absorb never fully zeroes a hit
            # The mitigation is applied only when the absorb fires: a missed roll is full damage.
            # poji ("poji") makes the absorb fail outright.
            $pojiOK = $false
            if ([double]$a.poji -gt 0) {
              if (($rng.NextDouble() * 100.0) -lt [Math]::Min(100.0, [double]$a.poji / 100.0)) { $pojiOK = $true }
            }
            if (-not $pojiOK) {
              $mpSum = [double]$t2.mp + [double]$a.mp
              $dmp = 0.0
              if ($mpSum -gt 0) { $dmp = ([double]$t2.mp - [double]$a.mp) / $mpSum }
              # absolute-mp floor: every 50k mp = 1 point, no cap (in this game mp stays under
              # 500k, so the floor tops out around 10 points on its own)
              $ffloor = [double]$t2.mp / 50000.0
              $ep = 10.0 + 150.0 * $dmp
              if ($ep -lt $ffloor) { $ep = $ffloor }
              if ($ep -gt 100.0) { $ep = 100.0 }
              $em = 10.0 + 200.0 * $dmp * [Math]::Abs($dmp)
              $emf = $ffloor / 2.0
              if ($em -lt $emf) { $em = $emf }
              if ($em -gt 90.0) { $em = 90.0 }
              $ar = ([double]$t2.absorb_add_rate - [double]$a.absorb_del_rate) + $ep
              if ($ar -gt 100.0) { $ar = 100.0 }
              if ($ar -gt 0 -and (($rng.NextDouble() * 100.0) -lt $ar)) {
                $ad = ([double]$t2.absorb_add_dp - [double]$a.absorb_del_dp) + $em
                if ($ad -gt 99.0) { $ad = 99.0 }
                if ($ad -lt 0) { $ad = 0 }
                $dmg = $dmg * (1.0 - $ad / 100.0)
                $huajie = $true
              }
            }
          }
          # huti ("huti"): two charges of damage reduction earned by releasing a skill
          $tHuti = '0'
          $tKey = "$($t2.side):$($t2.slot)"
          if ($hchg.ContainsKey($tKey) -and $hchg[$tKey] -gt 0 -and [double]$t2.huti -gt 0) {
            $dmg = $dmg * (1.0 - [Math]::Min(0.99, ([double]$t2.huti / 10000.0)))
            $hchg[$tKey] = $hchg[$tKey] - 1
            $tHuti = '1'
          }
          # zhansha: every hit hits harder while the target is under 40% health
          $zh = [double]$a.zhansha
          $zhOn = '0'
          if ($zh -gt 0 -and $t2hp -lt ($t2.hp * 0.4)) { $dmg = $dmg * (1.0 + [Math]::Min(2.0, $zh / 10000.0)); $zhOn = '1' }
          # keep the pre-crit damage so a lianji (combo) hit can roll its own crit from it
          $dmg0 = $dmg
          # crit damage is not capped; jianding shaves the crit part only
          if ($crit -eq '1') {
            $critPart = $dmg * ($mult - 1.0)
            $jd = [double]$t2.jianding
            if ($jd -gt 0) { $critPart = $critPart * (1.0 - [Math]::Min(1.0, $jd / 8000.0)) }
            $dmg = $dmg + $critPart
          }
          # podan: flat bonus on the final damage
          $pd = [double]$a.podan
          if ($pd -gt 0) { $dmg = $dmg + $pd }
          if ($kxPct -gt 0) { $dmg = $dmg * (1.0 - [Math]::Min(0.9, $kxPct / 100.0)) }
          $dmg = [Math]::Max(1, [int]$dmg)
          $after = $t2hp - $dmg
          $hpNow[$tKey] = $after
          # remember the primary normal hit so the lianji (combo) roll below can rebuild it
          if ($kind -eq 'normal' -and $isPrim) { $lastNormal = @{ tgt = $t2; dmg = $dmg; base = $dmg0; kx = $kxPct; after = $after } }
          # xixue heals the attacker for half the damage dealt
          if ($xixueOn -and $a.hp -gt 0) {
            $hpNow[$aKey] = [Math]::Min($a.hp, $hpNow[$aKey] + [int]($dmg * 0.5))
          }
          # hdcr flag string: the client parses 16 chars
          # 1 dodge("0"=dodged!) | 2 crit | 3 huajie | 4 random | 5 lianji | 6 xixue | 7 zhansha
          # 8 hunhou | 9 target huti | 10 poji | 11 attacker huti | 12 fanzhen | 13 fixed
          # 14 kaixuan_huixue (MUST stay "0": the client does attackerHp - amount with a nil
          #    amount and the fight hangs) | 15 spring | 16+ springTargetTid
          $aHuti = '0'
          if ($hchg.ContainsKey($aKey) -and $hchg[$aKey] -gt 0) { $aHuti = '1' }
          $pojiOn = '0'; if ($pojiOK) { $pojiOn = '1' }
          $hd = '1' + $crit + $(if ($huajie) { '1' } else { '0' }) + '00' + $(if ($xixueOn) { '1' } else { '0' }) + $zhOn + $(if ($hunhouOn) { '1' } else { '0' }) + $tHuti + $pojiOn + $aHuti + '0000'
          $tgtJ += [string]$t2.slot + ',' + $dmg + ',' + $after + ',' + $t2.hp + ',"' + $hd + '",' + $hpNow[$aKey] + ',' + $a.hp
        }
        # releasing a skill grants huti charges; hunhou heals the attacker for 30% of its max hp
        # (client text says 30%; user decision 2026-12-13)
        if ($kind -ne 'normal' -and [double]$a.huti -gt 0) { $hchg[$aKey] = 2 }
        if ($hunhouOn -and $a.hp -gt 0) {
          $hpNow[$aKey] = [Math]::Min($a.hp, $hpNow[$aKey] + [int]($a.hp * 0.30))
        }
        if ($tgtJ.Count -gt 0) {
          $acts += '[' + $a.side + ',' + $kindJ + ',' + $a.slot + ',[[' + ($tgtJ -join '],[') + ']]]'
        }
        # ---- lianji (combo) -------------------------------------------------------------
        # The client only shows a "lianji" floating text for hdcr bit 5; it does NOT replay the
        # attack by itself, but it plays every action of a round in order, so a combo is a SECOND
        # action with the same side/position (cl_src.lua 288510 doNextAction, no de-dup).
        # The combo is a full normal attack (user decision 2026-12-13): it rolls its OWN crit and
        # can trigger guiyuan (lifesteal) on its own, and the victim may still dodge it.
        if ($kind -eq 'normal' -and $lastNormal -and [double]$a.lianji -gt 0) {
          # lianji is a 1/10000 rate (user decision 2026-12-13): 8578 = 85.78%, not level-scaled
          $ljRate = [Math]::Min(100.0, [double]$a.lianji / 100.0)
          $lt = $lastNormal.tgt
          $ltKey = "$($lt.side):$($lt.slot)"
          if ($ljRate -gt 0 -and $hpNow[$ltKey] -gt 0 -and (($rng.NextDouble() * 100.0) -lt $ljRate)) {
            $ltHp = $hpNow[$ltKey]
            $hitRate2 = 80.0 + (H-StatPct $a.hr $a.lv) - (H-StatPct $lt.dr $lt.lv)
            if ($hitRate2 -gt 100.0) { $hitRate2 = 100.0 }
            if ($hitRate2 -lt 10.0) { $hitRate2 = 10.0 }
            if (($rng.NextDouble() * 100.0) -ge $hitRate2) {
              $hd2 = '000000000000000'
              $acts += '[' + $a.side + ',"normal",' + $a.slot + ',[[' + [string]$lt.slot + ',0,' + $ltHp + ',' + $lt.hp + ',"' + $hd2 + '",' + $hpNow[$aKey] + ',' + $a.hp + ']]]'
            } else {
              # its own crit, same rule as any normal hit: 10% + chr% - target crr%
              $crRate2 = 10.0 + (H-StatPct $a.chr $a.lv) - (H-StatPct $lt.crr $lt.lv)
              if ($crRate2 -gt 100.0) { $crRate2 = 100.0 }
              if ($crRate2 -lt 0.0) { $crRate2 = 0.0 }
              $crit2 = '0'; $mult2 = 1.0
              if (($rng.NextDouble() * 100.0) -lt $crRate2) {
                $crit2 = '1'; $mult2 = 1.0 + ((H-StatPct $a.cm $a.lv) / 1.8 / 100.0)
              }
              # keep the primary attack's damage roll, then apply this hit's own crit
              $dmg2 = [double]$lastNormal.base
              if ($crit2 -eq '1') {
                $cp2 = $dmg2 * ($mult2 - 1.0)
                $jd2 = [double]$lt.jianding
                if ($jd2 -gt 0) { $cp2 = $cp2 * (1.0 - [Math]::Min(0.9, $jd2 / 8000.0)) }
                $dmg2 = $dmg2 + $cp2
              }
              $zh2 = [double]$a.zhansha
              $zhOn2 = '0'
              if ($zh2 -gt 0 -and $ltHp -lt ($lt.hp * 0.4)) { $dmg2 = $dmg2 * (1.0 + [Math]::Min(2.0, $zh2 / 10000.0)); $zhOn2 = '1' }
              $pd2 = [double]$a.podan
              if ($pd2 -gt 0) { $dmg2 = $dmg2 + $pd2 }
              $kx2 = [double]$lastNormal.kx
              if ($kx2 -gt 0) { $dmg2 = $dmg2 * (1.0 - [Math]::Min(0.9, $kx2 / 100.0)) }
              $dmg2 = [Math]::Max(1, [int]$dmg2)
              $after2 = [Math]::Max(0, $ltHp - $dmg2)
              $hpNow[$ltKey] = $after2
              # guiyuan can fire on the combo hit too, with its own roll
              $x2 = '0'
              if ([double]$a.xixue -gt 0) {
                if (($rng.NextDouble() * 100.0) -lt [Math]::Min(100.0, [double]$a.xixue / 100.0)) {
                  $x2 = '1'
                  if ($a.hp -gt 0) { $hpNow[$aKey] = [Math]::Min($a.hp, $hpNow[$aKey] + [int]($dmg2 * 0.5)) }
                }
              }
              $hd2 = '1' + $crit2 + '0' + '0' + '1' + $x2 + $zhOn2 + '00000000'
              $acts += '[' + $a.side + ',"normal",' + $a.slot + ',[[' + [string]$lt.slot + ',' + $dmg2 + ',' + $after2 + ',' + $lt.hp + ',"' + $hd2 + '",' + $hpNow[$aKey] + ',' + $a.hp + ']]]'
              H-Log ("combo: side " + $a.side + " slot " + $a.slot + " hits " + $lt.slot + " for " + $dmg2)
            }
          }
        }
        # ---- counter (fan ji) ----------------------------------------------------------
        # kind "counter" is a client-supported single-target normal attack (cl_src.lua 288616,
        # 408197) that floats "str_lua_24". Only a front-column defender counters, the chance grows
        # with its dex, and a counter never triggers another counter.
        # User decision 2026-12-13:
        #  - a normal attack AND a skill both draw a counter: the front-cell defender counters when
        #    it was one of the action's targets (the front column holds one cell, so at most one
        #    counter per action);
        #  - chance = dex difference combined with the defender's own dex, same shape as huajie:
        #      d = (def.dex - atk.dex) / (def.dex + atk.dex), floor = def.dex / 8000 (every 8000
        #      dex = 1 point), rate = max(10 + 150*d, floor), kept inside 0..100;
        #  - the counter hit is a full normal attack: it can be dodged (80% + hit% - dodge%,
        #    10..100), huti, zhansha, crit (+ jianding), podan and the kexing page all apply
        #    exactly as in the target loop above, and it can trigger guiyuan (xixue) with its own
        #    roll, healing the counter-er for half the damage.
        $ct = $null
        foreach ($cu in $tlist) { if ($cu -and (H-SlotCol ([int]$cu.slot - 1)) -eq 1) { $ct = $cu; break } }
        if ($ct) {
          $ctKey = "$($ct.side):$($ct.slot)"
          if ($hpNow[$ctKey] -gt 0 -and $hpNow[$aKey] -gt 0) {
            $dxSum = [double]$ct.dex + [double]$a.dex
            $ddx = 0.0
            if ($dxSum -gt 0) { $ddx = ([double]$ct.dex - [double]$a.dex) / $dxSum }
            $ctRate = 10.0 + 150.0 * $ddx
            $ctFloor = [double]$ct.dex / 8000.0
            if ($ctRate -lt $ctFloor) { $ctRate = $ctFloor }
            if ($ctRate -gt 100.0) { $ctRate = 100.0 }
            if ($ctRate -lt 0.0) { $ctRate = 0.0 }
            if ($ctRate -gt 0 -and (($rng.NextDouble() * 100.0) -lt $ctRate)) {
              $aHpBefore = $hpNow[$aKey]
              # dodge: the original attacker may evade the counter, same rule as any normal hit
              $cHit = 80.0 + (H-StatPct $ct.hr $ct.lv) - (H-StatPct $a.dr $a.lv)
              if ($cHit -gt 100.0) { $cHit = 100.0 }
              if ($cHit -lt 10.0) { $cHit = 10.0 }
              if (($rng.NextDouble() * 100.0) -ge $cHit) {
                $acts += '[' + $ct.side + ',"counter",' + $ct.slot + ',[[' + [string]$a.slot + ',0,' + $aHpBefore + ',' + $a.hp + ',"000000000000000",' + $hpNow[$ctKey] + ',' + $ct.hp + ']]]'
                H-Log ("counter: side " + $ct.side + " slot " + $ct.slot + " hits back " + $a.slot + " but is dodged (rate " + [Math]::Round($ctRate, 2) + ", hit " + [Math]::Round($cHit, 2) + ")")
              } else {
              $cdm = $ct.ap * (0.9 + 0.2 * $rng.NextDouble()) - $a.dp * 0.5
              if ($cdm -lt ($ct.ap * 0.15)) { $cdm = $ct.ap * 0.15 }
              if ([int]$ct.side -eq 1 -and $ywMul -ne 1.0) { $cdm = $cdm * $ywMul }
              # huti: the original attacker spends one of its own charges on the counter hit
              $cHuti = '0'
              if ($hchg.ContainsKey($aKey) -and $hchg[$aKey] -gt 0 -and [double]$a.huti -gt 0) {
                $cdm = $cdm * (1.0 - [Math]::Min(0.99, ([double]$a.huti / 10000.0)))
                $hchg[$aKey] = $hchg[$aKey] - 1
                $cHuti = '1'
              }
              # zhansha: the counter hits harder while the original attacker is under 40% health
              $cZh = '0'
              $czv = [double]$ct.zhansha
              if ($czv -gt 0 -and $aHpBefore -lt ($a.hp * 0.4)) { $cdm = $cdm * (1.0 + [Math]::Min(2.0, $czv / 10000.0)); $cZh = '1' }
              # crit: 10% + counter-er crit% - original attacker crit resist%; jianding shaves the crit part
              $ccRate = 10.0 + (H-StatPct $ct.chr $ct.lv) - (H-StatPct $a.crr $a.lv)
              if ($ccRate -gt 100.0) { $ccRate = 100.0 }
              if ($ccRate -lt 0.0) { $ccRate = 0.0 }
              $cCrit = '0'
              if (($rng.NextDouble() * 100.0) -lt $ccRate) {
                $cCrit = '1'
                $ccPart = $cdm * ((H-StatPct $ct.cm $ct.lv) / 1.8 / 100.0)
                $cjd = [double]$a.jianding
                if ($cjd -gt 0) { $ccPart = $ccPart * (1.0 - [Math]::Min(1.0, $cjd / 8000.0)) }
                $cdm = $cdm + $ccPart
              }
              # podan: flat bonus on the final damage
              if ([double]$ct.podan -gt 0) { $cdm = $cdm + [double]$ct.podan }
              # our kexing page lowers the enemy's normal-attack damage
              if ([int]$ct.side -eq 2 -and $script:kxM -and $script:kxM.Count -gt 0 -and $script:kxM.ContainsKey('normal|')) {
                $ckx = [double]$script:kxM['normal|']
                if ($ckx -gt 0) { $cdm = $cdm * (1.0 - [Math]::Min(0.9, $ckx / 100.0)) }
              }
              $cdm = [Math]::Max(1, [int]$cdm)
              $aAfter = [Math]::Max(0, $aHpBefore - $cdm)
              $hpNow[$aKey] = $aAfter
              # guiyuan (xixue): its own roll on the counter hit, heals the counter-er for half the damage
              $cXx = '0'
              if ([double]$ct.xixue -gt 0) {
                if (($rng.NextDouble() * 100.0) -lt [Math]::Min(100.0, [double]$ct.xixue / 100.0)) {
                  $cXx = '1'
                  if ($ct.hp -gt 0) { $hpNow[$ctKey] = [Math]::Min($ct.hp, $hpNow[$ctKey] + [int]($cdm * 0.5)) }
                }
              }
              # hdcr, same layout as above: 1 hit | 2 crit | 6 xixue | 7 zhansha | 9 target huti | 11 attacker huti
              $ctHuti = '0'
              if ($hchg.ContainsKey($ctKey) -and $hchg[$ctKey] -gt 0) { $ctHuti = '1' }
              $hd3 = '1' + $cCrit + '0' + '00' + $cXx + $cZh + '0' + $cHuti + '0' + $ctHuti + '0000'
              $acts += '[' + $ct.side + ',"counter",' + $ct.slot + ',[[' + [string]$a.slot + ',' + $cdm + ',' + $aAfter + ',' + $a.hp + ',"' + $hd3 + '",' + $hpNow[$ctKey] + ',' + $ct.hp + ']]]'
              H-Log ("counter: side " + $ct.side + " slot " + $ct.slot + " hits back " + $a.slot + " for " + $cdm + " (rate " + [Math]::Round($ctRate, 2) + ", after " + $kind + ", crit " + $cCrit + ", xixue " + $cXx + ")")
              }
            }
          }
        }
      }
      if ($acts.Count -gt 0) { $roundsJ += '[' + ($acts -join ',') + ']' }
    }
    # winner: whoever still stands; on a 12 round stalemate compare the surviving hp ratio
    $left1 = @($bt | Where-Object { $_.side -eq 1 -and $hpNow["$($_.side):$($_.slot)"] -gt 0 })
    $left2 = @($bt | Where-Object { $_.side -eq 2 -and $hpNow["$($_.side):$($_.slot)"] -gt 0 })
    $win = 0
    if ($left2.Count -eq 0 -and $left1.Count -gt 0) {
      $win = 1
    } elseif ($left1.Count -gt 0 -and $left2.Count -gt 0) {
      $n1 = [Math]::Max(1, @($bt | Where-Object { $_.side -eq 1 }).Count)
      $n2 = [Math]::Max(1, @($bt | Where-Object { $_.side -eq 2 }).Count)
      $r1 = 0.0; foreach ($u in $left1) { $r1 += (1.0 * $hpNow["$($u.side):$($u.slot)"]) / [Math]::Max(1, $u.hp) }
      $r2 = 0.0; foreach ($u in $left2) { $r2 += (1.0 * $hpNow["$($u.side):$($u.slot)"]) / [Math]::Max(1, $u.hp) }
      if (($r1 / $n1) -gt ($r2 / $n2)) { $win = 1 }
    }
    # ---- juezhan (neili duel, "jue zhan jie duan") ---------------------------------------
    # Neither line-up is wiped out => the tiebreaker is the inner-energy duel, which the client
    # plays from combatInfo.neiliHeroes / neili (cl_src.lua 289034-289059, 332309-332350).
    # Only a stalemate populates those arrays; a normal fight keeps [[],[]] so nothing changes.
    # The side with the higher total surviving mp wins, hp ratio only breaks an mp tie.
    $script:simNeili = ',"neiliHeroes":[[],[]]'
    if ($left1.Count -gt 0 -and $left2.Count -gt 0) {
      $mp1 = 0.0; $hp1 = 0.0; $ids1 = @()
      foreach ($u in $left1) { $mp1 += [double]$u.mp; $hp1 += [double]$hpNow["$($u.side):$($u.slot)"]; if ($u.tid) { $ids1 += ('"' + [string]$u.tid + '"') } }
      $mp2 = 0.0; $hp2 = 0.0; $ids2 = @()
      foreach ($u in $left2) { $mp2 += [double]$u.mp; $hp2 += [double]$hpNow["$($u.side):$($u.slot)"]; if ($u.tid) { $ids2 += ('"' + [string]$u.tid + '"') } }
      $script:simNeili = ',"neiliHeroes":[[' + ($ids1 -join ',') + '],[' + ($ids2 -join ',') + ']],"neili":[[' + $mp1 + ',' + $hp1 + '],[' + $mp2 + ',' + $hp2 + ']]'
      if ($ids1.Count -eq 0 -or $ids2.Count -eq 0) { $script:simNeili = ',"neiliHeroes":[[],[]]' }
      if ($mp1 -gt $mp2) { $win = 1 }
      elseif ($mp1 -lt $mp2) { $win = 0 }
      H-Log ("juezhan neili: ours mp=" + $mp1 + " hp=" + $hp1 + " | theirs mp=" + $mp2 + " hp=" + $hp2 + " -> win=" + $win)
    }
    $script:simWin = $win
    return '[' + ($roundsJ -join ',') + ']'
  }
  # the neili fragment of the current fight (set by H-SimBattle)
  function H-NeiliTail {
    if ($script:simNeili) { return $script:simNeili }
    return ',"neiliHeroes":[[],[]]'
  }
  # heroes / initLifeBar fragments of a combat reply, from the same unit list
  function H-BattleHeroes($bt) {
    $h1 = @(); for ($bi = 0; $bi -lt 7; $bi++) { $u = $bt | Where-Object { $_.side -eq 1 -and $_.slot -eq ($bi + 1) }; if ($u) { $h1 += $u.j } else { $h1 += 'null' } }
    $h2 = @(); for ($bi = 0; $bi -lt 7; $bi++) { $u = $bt | Where-Object { $_.side -eq 2 -and $_.slot -eq ($bi + 1) }; if ($u) { $h2 += $u.j } else { $h2 += 'null' } }
    $b1 = @(); foreach ($x in $h1) { if ($x -eq 'null') { $b1 += 'null' } else { $b1 += '1' } }
    $b2 = @(); foreach ($x in $h2) { if ($x -eq 'null') { $b2 += 'null' } else { $b2 += '1' } }
    return '"heroes":[[' + ($h1 -join ',') + '],[' + ($h2 -join ',') + ']],"initLifeBar":[[' + ($b1 -join ',') + '],[' + ($b2 -join ',') + ']]'
  }
  # rival names shown in arena / rob / grudge lists (JSON \u escapes keep this file pure ASCII)
  $rivalNames = @("\u5251\u65e0\u5fc3", "\u4e1c\u65b9\u672a\u660e", "\u72ec\u5b64\u6c42\u8d25", "\u98ce\u6e05\u626c", "\u4ee4\u72d0\u51b2", "\u897f\u95e8\u5439\u96ea", "\u53f6\u5b64\u57ce", "\u71d5\u5341\u4e09", "\u8c22\u6653\u5cf0", "\u5085\u7ea2\u96ea", "\u674e\u5bfb\u6b22", "\u695a\u7559\u9999", "\u9646\u5c0f\u51e4", "\u82b1\u6ee1\u697c", "\u6c88\u6d6a", "\u738b\u601c\u82b1", "\u94c1\u4e2d\u68e0", "\u4e91\u94ee", "\u65b9\u632f\u7709", "\u8427\u79cb\u6c34")
  # a fresh rival list: id / name / main hero / implied level, drawn from the hero cfg
  function H-NewRival($st, $idx, $rank, $kind) {
    $pool = @($HeroTids)
    if ($pool.Count -eq 0) { $pool = @($HeroCfg.Keys) }
    if ($pool.Count -eq 0) { $pool = @('HA002') }
    $mt = [string]$pool[$rng.Next($pool.Count)]
    $nm = $rivalNames[$rng.Next($rivalNames.Count)]
    $lv = [int]$st.level
    $sw0 = 0; if (H-Has $st 'shengwang') { $sw0 = [int64]$st.shengwang }
    $sc = $sw0 + [int64](12 - [int]$rank) * 200
    if ($sc -lt 1) { $sc = 1 }
    return [pscustomobject]@{ id = ('R' + $kind + ('{0:d3}' -f $idx)); name = $nm; mainHero = $mt; level = $lv; rank = $rank; arenaLevel = [Math]::Max(1, $rank); sc = $sc }
  }
  function H-RivalJ($r, $pos = 0) {
    # main_hero_awaked must be a BOOLEAN false: 0 is truthy in Lua and would send the client looking
    # for the "awakened" hero asset (awake_hero cfg), which has no entry for an ordinary hero.
    # The detail panel is FormationInfoView (playerData.slots / formation.tid at TOP level,
    # win/lose/draw/heimaNum/totalValue for the win rate); the rank row additionally reads
    # vipLevel, arenaExp, arenaLevel and arenaLastRank (nil arenaLastRank = "arithmetic on a nil value").
    # $pos = the 1-based board position (see H-ArenaBoard); without it the stored sort key is shown.
    # win / lose / draw are the row's REAL record: an NPC row keeps it in arena.json, a player row
    # reads it from that character's save.
    $rkv = [int]$r.rank; if ([int]$pos -gt 0) { $rkv = [int]$pos }
    $scv = 0; if (H-Has $r 'sc') { $scv = [int64]$r.sc } else { $scv = [int64]([Math]::Max(100, 3000 - 40 * $rkv)) }
    $wn = 0; $ls = 0; $dw = 0; $vp = 9; $zn = 1
    if (H-Has $r 'win') { $wn = [int]$r.win }
    if (H-Has $r 'lose') { $ls = [int]$r.lose }
    if (H-Has $r 'draw') { $dw = [int]$r.draw }
    if (H-Has $r 'vipLevel') { $vp = [int]$r.vipLevel }
    if (H-Has $r 'zone') { $zn = [int]$r.zone }
    $sj = '["' + $r.mainHero + '",null,null,null,null,null,null]'
    if (H-Has $r 'slotJ') { $sj = [string]$r.slotJ }
    # An NPC row has no stored line-up: derive the same one H-RivalTids fields in a fight, plus the
    # sum of those heroes' value for the panel's line-up worth. Cached on the row (the NPC list is kept
    # in memory between requests).
    $tv = [int64]0
    if (-not (H-Has $r 'slotJ')) {
      # H-RivalTids returns its array through a unary comma: do NOT wrap it in @() again
      $nt = H-RivalTids $r
      if ($null -eq $nt) { $nt = @() }
      $tv0 = [int64]0
      foreach ($tn in $nt) {
        $cn = $null; if ($heroCfg) { $cn = $heroCfg[[string]$tn] }
        if ($cn) {
          $gv = 0.0; if ($cn.growth -and $null -ne $cn.growth.value) { $gv = [double]$cn.growth.value }
          $tv0 += [int64][Math]::Round([double]$cn.value + $gv * ([int]$r.level - 1))
        }
      }
      H-Prop $r 'slotJ' (H-SlotsJ $nt)
      H-Prop $r 'tval' $tv0
      $sj = [string]$r.slotJ
    }
    if (H-Has $r 'tval') { $tv = [int64]$r.tval }
    $ftid = 'FA000'; if (H-Has $r 'ftid') { if ([string]$r.ftid) { $ftid = [string]$r.ftid } }
    $flv = 1; if (H-Has $r 'flv') { if ([int]$r.flv -gt 0) { $flv = [int]$r.flv } }
    $formJ = '{"tid":"' + $ftid + '","level":' + $flv + ',"slots":' + $sj + '}'
    return '{"id":"' + $r.id + '","name":"' + $r.name + '","mainHero":"' + $r.mainHero + '","main_hero_awaked":false,"vipLevel":' + $vp + ',"arenaLevel":' + [int]$r.arenaLevel + ',"arenaExp":0,"rank":' + $rkv + ',"arenaRank":' + $rkv + ',"arenaLastRank":' + $rkv + ',"level":' + [int]$r.level + ',"score":' + $scv + ',"win":' + $wn + ',"lose":' + $ls + ',"draw":' + $dw + ',"heimaNum":0,"totalValue":' + $tv + ',"totalHeroValue":' + $tv + ',"chief":{"id":"' + $r.id + '","name":"' + $r.name + '","zone":' + $zn + ',"level":' + [int]$r.level + '},"slots":' + $sj + ',"formation":' + $formJ + '}'
  }
  # ---- shared arena roster ----
  # The server is one world: the 19 NPC rivals live in server\arena.json (shared by every character,
  # with their own win / lose record), and every other character's save file is a player rival.
  # A character = a game zone picked on the server list (zone 1 = state.json, zone N = state.zN.json).
  function H-ArenaPath { return (Join-Path (Split-Path $stateFile -Parent) 'arena.json') }
  function H-ZonePath($zn) {
    if ([int]$zn -gt 1) { return (Join-Path (Split-Path $stateFile -Parent) ('state.z' + [int]$zn + '.json')) }
    return $stateFile
  }
  function H-ArenaSave {
    if (-not $script:npc) { return }
    # order = the rank ladder (row ids from rank 1 down, see H-ArenaOrder)
    $ao = [pscustomobject]@{ v = 2; npcs = @($script:npc); order = @($script:aord | Where-Object { $_ } | ForEach-Object { [string]$_ }) }
    (ConvertTo-Json -InputObject $ao -Depth 5 -Compress) | Set-Content -Path (H-ArenaPath) -Encoding ascii
    try { $script:npcFt = (Get-Item (H-ArenaPath)).LastWriteTimeUtc.Ticks } catch {}
  }
  # the NPC rows; re-read whenever another connection has written arena.json
  function H-ArenaNpcs($st) {
    $ap = H-ArenaPath
    $ft = [int64]0
    if (Test-Path $ap) { try { $ft = [int64](Get-Item $ap).LastWriteTimeUtc.Ticks } catch {} }
    if (-not $script:npc -or $ft -ne $script:npcFt) {
      $arr = @(); $dirty = $false; $ordL = @()
      if ($ft -ne 0) {
        try {
          $ao = (Get-Content $ap -Raw | ConvertFrom-Json); $arr = @($ao.npcs)
          if ($ao -and ($ao.PSObject.Properties.Name -contains 'order') -and $ao.order) { $ordL = @($ao.order | Where-Object { $_ } | ForEach-Object { [string]$_ }) }
        } catch { $arr = @() }
      }
      $script:aord = $ordL
      if ($arr.Count -lt 9) {
        # first run: take over the rivals of the current save (ids and names stay), else roll new ones
        $arr = @()
        if ((H-Has $st 'ar') -and @($st.ar).Count -ge 9) {
          foreach ($r in @($st.ar)) { $arr += $r }
        } else {
          # the top character holds rank 1, so the rivals start at 2
          for ($i = 1; $i -le 10; $i++) { $arr += (H-NewRival $st $i ($i + 1) 'T') }
          for ($i = 1; $i -le 9; $i++) { $arr += (H-NewRival $st $i (11 + $i) 'N') }
        }
        $dirty = $true
      }
      $ri = 1
      foreach ($r in $arr) {
        # stored ranks collided in older saves (several rank 3s); renumber by list order (2, 3, ...)
        if ([int]$r.rank -ne ($ri + 1)) { H-Prop $r 'rank' ($ri + 1); $dirty = $true }
        $ri++
        # every NPC starts with a believable record; from then on it moves with each challenge
        if (-not (H-Has $r 'win') -or -not (H-Has $r 'lose')) {
          if (([string]$r.id).StartsWith('RT')) {
            H-Prop $r 'win' (150 + $rng.Next(100)); H-Prop $r 'lose' (20 + $rng.Next(50))
          } else {
            H-Prop $r 'win' (40 + $rng.Next(80)); H-Prop $r 'lose' (30 + $rng.Next(60))
          }
          H-Prop $r 'draw' 0
          $dirty = $true
        }
      }
      $script:npc = $arr
      $script:npcFt = $ft
      if ($dirty) { H-ArenaSave }
    }
    # arena scores are seeded ONCE and written down: the board must read the same for every viewer, so the
    # base is a fixed ladder, never the viewer's own reputation
    $sd = $false
    foreach ($r in $script:npc) {
      if ([int]$r.level -ne [int]$st.level) { H-Prop $r 'level' ([int]$st.level) }
      if (-not (H-Has $r 'sc') -or [int64]$r.sc -le 0) {
        $sc0 = [int64](21 - [int]$r.rank) * 500000
        if ($sc0 -lt 1) { $sc0 = 1 }
        H-Prop $r 'sc' $sc0; $sd = $true
      }
    }
    if ($sd) { H-ArenaSave }
    return , @($script:npc)
  }
  # NPC rivals only (rob / grudge / summit lists keep using these)
  function H-RivalsEnsure($st) {
    $a = H-ArenaNpcs $st
    return , $a
  }
  # a character's display name: the one it picked (rename card), else the default name + zone number
  function H-PlayerName($st, $zn) {
    # the character's own name: what it renamed itself to (stored as \u escape text), otherwise
    # the default name, plus a zone number so characters on one server do not look identical
    if ($st -and (H-Has $st 'nm') -and ([string]$st.nm -ne '')) { return [string]$st.nm }
    $base = '\u65e0\u540d\u4fa0\u5ba2'
    $cn = @('\u4e00', '\u4e8c', '\u4e09', '\u56db', '\u4e94', '\u516d', '\u4e03', '\u516b', '\u4e5d', '\u5341')
    $z = [int]$zn
    if ($z -ge 2 -and $z -le 10) { return ($base + $cn[$z - 1]) }
    return $base
  }
  # the deployed disciple with the highest value: exactly the figure the owner's own client
  # animates in the arena (HeroUtils.getSpeakingHero picks the max `value` among the deployed
  # slots). H-HeroJ's value already includes equipment / jingluo / the other growth systems, so
  # other players now see the same hero the owner sees. Needs $script:cur to be that save.
  function H-BestSlotHero($zs) {
    $sl = H-Slots $zs
    $best = ''; $bv = [int64]-1
    foreach ($t in $sl) {
      if (-not $t) { continue }
      $v = [int64]0
      $j = H-HeroAny $zs $t
      if ($j) { $m = [regex]::Match([string]$j, '"value":(-?[0-9]+)'); if ($m.Success) { $v = [int64]$m.Groups[1].Value } }
      if ($v -gt $bv) { $bv = $v; $best = [string]$t }
    }
    if (-not $best) { $best = [string]$zs.hero }
    return $best
  }
  # the slot list with the avatar hero moved to slot 1 (the one the row animates)
  function H-SlotsTop($sl, $top) {
    $a = @($sl)
    if (-not $top) { return , $a }
    $i = [array]::IndexOf($a, [string]$top)
    if ($i -lt 0) { $a[0] = [string]$top }
    elseif ($i -gt 0) { $a[$i] = $a[0]; $a[0] = [string]$top }
    return , $a
  }
  # The deployed line-up of a save in its REAL slot order. The order must never be shuffled: the
  # client maps the slot index to the front / middle / back rows (DeployingSlotView.getSlotLocation),
  # so moving a hero changes which cell is the front slot and who stands in the second row.
  # Also returns the active formation and the "shangzhen shenjia" = sum of the deployed heroes' value.
  function H-DeployInfo($zs) {
    # H-Slots returns the array wrapped by the unary comma, so do NOT wrap it in @() again
    $sl = H-Slots $zs
    if ($null -eq $sl) { $sl = @() }
    $tv = [int64]0
    foreach ($t in $sl) {
      if (-not $t) { continue }
      $j = H-HeroAny $zs ([string]$t)
      if ($j) { $m = [regex]::Match([string]$j, '"value":(-?[0-9]+)'); if ($m.Success) { $tv += [int64]$m.Groups[1].Value } }
    }
    $fid = ''; if (H-Has $zs 'fid') { $fid = [string]$zs.fid }
    $ftid = ''; $flv = 0
    foreach ($f in @($zs.forms)) {
      if ($f -and [string]$f.id -eq $fid) { $ftid = [string]$f.tid; if (H-Has $f 'level') { $flv = [int]$f.level } }
    }
    return [pscustomobject]@{ slots = $sl; ftid = $ftid; flv = $flv; total = $tv }
  }
  # another character as an arena row (same shape as an NPC row, plus isP / zone / slotJ)
  function H-PlayerRow($zs, $zn) {
    $sw = [int64]1000; if (H-Has $zs 'shengwang') { $sw = [int64]$zs.shengwang }
    $wn = 0; $ls = 0
    foreach ($k in @('awn', 'adw')) { if (H-Has $zs $k) { $wn += [int]$zs.$k } }
    foreach ($k in @('als', 'adl')) { if (H-Has $zs $k) { $ls += [int]$zs.$k } }
    $mh = H-BestSlotHero $zs
    $di = H-DeployInfo $zs
    return [pscustomobject]@{
      id = ('PZ' + [int]$zn); isP = $true; zone = [int]$zn
      name = (H-PlayerName $zs $zn); mainHero = $mh; level = [int]$zs.level
      rank = (100 + [int]$zn); arenaLevel = 1; sc = $sw
      win = $wn; lose = $ls; draw = 0; vipLevel = 26
      slotJ = (H-SlotsJ $di.slots); ftid = $di.ftid; flv = $di.flv; tval = [int64]$di.total
    }
  }
  # every OTHER character on this server, straight from the save files (cached by file time)
  function H-ArenaPlayers($st) {
    if (-not $script:prc) { $script:prc = @{} }
    $dir = Split-Path $stateFile -Parent
    $zl = @()
    if ([int]$script:cz -ne 1 -and (Test-Path $stateFile)) { $zl += 1 }
    foreach ($f in @(Get-ChildItem -Path $dir -Filter 'state.z*.json' -ErrorAction SilentlyContinue)) {
      $m = [regex]::Match([string]$f.Name, '^state\.z([0-9]+)\.json$')
      if ($m.Success) {
        $z = [int]$m.Groups[1].Value
        if ($z -gt 1 -and $z -ne [int]$script:cz) { $zl += $z }
      }
    }
    $out = @()
    foreach ($z in @($zl | Sort-Object)) {
      $p = H-ZonePath $z
      $ft = [int64]0; try { $ft = [int64](Get-Item $p).LastWriteTimeUtc.Ticks } catch {}
      $key = 'z' + $z
      $c = $script:prc[$key]
      if (-not $c -or $c.ft -ne $ft) {
        $row = $null
        try {
          $zo = (Get-Content $p -Raw | ConvertFrom-Json)
          if ($zo -and $zo.level -and $zo.hero) {
            # the hero values are computed from that zone's own growth data: make it current
            $null = H-ZonePeek $z
            try { $row = H-PlayerRow $zo $z } finally { H-ZoneBack }
          }
        } catch { H-Log ("arena player z$z unreadable: " + $_.Exception.Message) }
        $c = [pscustomobject]@{ ft = $ft; row = $row }
        $script:prc[$key] = $c
      }
      if ($c.row) { $out += $c.row }
    }
    return , $out
  }
  # the whole arena roster: NPC rows first, then the other characters
  function H-ArenaRows($st) {
    $out = @()
    foreach ($r in (H-ArenaNpcs $st)) { if ($r) { $out += $r } }
    foreach ($r in (H-ArenaPlayers $st)) { if ($r) { $out += $r } }
    return , $out
  }
  # our own row as a leaderboard entry: needed when we place inside the top 10
  function H-SelfRowJ($st, $pos) {
    $sw = 0; if (H-Has $st 'shengwang') { $sw = [int64]$st.shengwang }
    $win = 0; $lose = 0
    foreach ($k in @('awn', 'adw')) { if (H-Has $st $k) { $win += [int]$st.$k } }
    foreach ($k in @('als', 'adl')) { if (H-Has $st $k) { $lose += [int]$st.$k } }
    $mh = H-BestSlotHero $st
    $di = H-DeployInfo $st
    $sj = (H-SlotsJ $di.slots)
    $formJ = '{"tid":"' + $di.ftid + '","level":' + $di.flv + ',"slots":' + $sj + '}'
    $nm = (H-PlayerName $st $script:cz)
    return '{"id":"ME","name":"' + $nm + '","mainHero":"' + $mh + '","main_hero_awaked":false,"vipLevel":26,"arenaLevel":1,"arenaExp":0,"rank":' + [int]$pos + ',"arenaRank":' + [int]$pos + ',"arenaLastRank":' + [int]$pos + ',"level":' + [int]$st.level + ',"score":' + $sw + ',"win":' + $win + ',"lose":' + $lose + ',"draw":0,"heimaNum":0,"totalValue":' + [int64]$di.total + ',"totalHeroValue":' + [int64]$di.total + ',"chief":{"id":"ME","name":"' + $nm + '","zone":' + [int]$script:cz + ',"level":' + [int]$st.level + '},"slots":' + $sj + ',"formation":' + $formJ + '}'
  }
  # the two lists of the arena platform: the real-time board's top 10 (our own row included at
  # its place) + the next 9 challengers
  function H-ArenaLists($bd, $st) {
    $me = [int]$bd.me
    $all = @(); $done = $false
    foreach ($x in $bd.rows) {
      if (-not $done -and [int]$x.pos -gt $me) { $all += [pscustomobject]@{ pos = $me; j = (H-SelfRowJ $st $me) }; $done = $true }
      $all += [pscustomobject]@{ pos = [int]$x.pos; j = (H-RivalJ $x.r $x.pos) }
    }
    if (-not $done) { $all += [pscustomobject]@{ pos = $me; j = (H-SelfRowJ $st $me) } }
    $top = @(); $nor = @()
    foreach ($a in $all) { if ([int]$a.pos -le 10) { $top += [string]$a.j } else { $nor += [string]$a.j } }
    # the hill view shows the three slots right above the top ten (client fills 16..18 from
    # rivals[1..3], reversed), so send exactly the three ranks that come after 10
    if ($nor.Count -gt 3) { $nor = $nor[0..2] }
    return [pscustomobject]@{ top = $top; nor = $nor }
  }
  # look into another character's save: the per-save script state (hero growth, skills, talents)
  # is switched over and put back by H-ZoneBack
  function H-ZonePeek($zn) {
    $script:zbk = @{ cz = $script:cz; cur = $script:cur; tlv = $script:tlv; xst = $script:xst; hsids = $script:hsids }
    $script:cz = [int]$zn
    return (H-Load)
  }
  function H-ZoneBack {
    if (-not $script:zbk) { return }
    $script:cz = $script:zbk.cz; $script:cur = $script:zbk.cur; $script:tlv = $script:zbk.tlv
    $script:xst = $script:zbk.xst; $script:hsids = $script:zbk.hsids
    $script:zbk = $null
  }
  # we challenged another character: book the defence result in ITS save and leave a fight-log row
  # there, so that character sees "who challenged me" the next time it opens the arena history
  function H-DefenderLog($zn, $st, $won, $fid = '', $body = '') {
    try {
      $p = H-ZonePath $zn
      if (-not (Test-Path $p)) { return }
      $d = (Get-Content $p -Raw | ConvertFrom-Json)
      if (-not $d) { return }
      $key = 'adw'; $lj = 'false'
      if ($won) { $key = 'adl'; $lj = 'true' }
      $cv = 0; if (H-Has $d $key) { $cv = [int]$d.$key }
      H-Prop $d $key ($cv + 1)
      $mid = 'PZ' + [int]$script:cz
      $ts7 = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
      $fidJ = ''
      if ($fid) { $fidJ = '"fightId":"' + [string]$fid + '",' }
      $fr = '{"type":"arena","time":' + $ts7 + ',' + $fidJ + '"opponentId":"' + $mid + '","playerInfo":{"id":"' + $mid + '","name":"' + (H-PlayerName $st $script:cz) + '","level":' + [int]$st.level + ',"mainHero":"' + [string]$st.hero + '"},"context":{"lost":' + $lj + ',"arenaExp":0,"arenaScore":0,"arenaLevel":0}}'
      $af = @(); if (H-Has $d 'af') { $af = @($d.af) }
      $af = @($fr) + $af
      if ($af.Count -gt 20) { $af = $af[0..19] }
      H-Prop $d 'af' $af
      # carry the replay body over so the defender can review the same fight
      if ($fid -and $body) {
        $darp = @{}
        if (H-Has $d 'arp' -and $d.arp) { foreach ($dp in $d.arp.PSObject.Properties) { $darp[$dp.Name] = [string]$dp.Value } }
        $darp[[string]$fid] = [string]$body
        $keepD = @{}
        for ($ki = 0; $ki -lt $af.Count -and $ki -lt 8; $ki++) {
          $mkd = [regex]::Match([string]$af[$ki], '"fightId":"([^"]+)"')
          if ($mkd.Success) { $keepD[$mkd.Groups[1].Value] = 1 }
        }
        $darp2 = @{}
        foreach ($dk in @($darp.Keys)) { if ($keepD.ContainsKey([string]$dk)) { $darp2[[string]$dk] = $darp[$dk] } }
        H-Prop $d 'arp' $darp2
      }
      (ConvertTo-Json -InputObject $d -Depth 6 -Compress) | Set-Content -Path $p -Encoding ascii
      H-Log ("arena defence booked in zone $zn : " + $key + " -> " + ($cv + 1))
    } catch { H-Log ("arena defence log failed: " + $_.Exception.Message) }
  }
  # The rank ladder (user decision 2026-12-13): the arena rank is its OWN list, no longer the
  # reputation order. Reputation (shengwang) is a currency - it is spent in the training ground and
  # a win only returns a few dozen points - so a board sorted by it never moved after a win.
  # arena.json keeps "order": the row ids from rank 1 downwards (NPC ids + "PZ<zone>" for every
  # character, our own included). It is seeded ONCE from the old reputation order so nobody jumps
  # on the day of the change; a character that shows up later joins at the bottom.
  # A won challenge against a row placed above us swaps the two places (see handler 137).
  function H-ArenaOrder($st, $rv) {
    $myId = 'PZ' + [int]$script:cz
    $ord = @(); if ($script:aord) { $ord = @($script:aord | Where-Object { $_ } | ForEach-Object { [string]$_ }) }
    $dirty = $false
    if ($ord.Count -eq 0) {
      $all = @()
      foreach ($r in $rv) { $all += [pscustomobject]@{ id = [string]$r.id; sc = [int64]$r.sc; tb = [int]$r.rank } }
      $my = [int64]0; if (H-Has $st 'shengwang') { $my = [int64]$st.shengwang }
      # tb -1: on an equal score we stay above that row, as the old board did
      $all += [pscustomobject]@{ id = $myId; sc = $my; tb = -1 }
      $ord = @($all | Sort-Object @{Expression = { [int64]$_.sc }; Descending = $true }, @{Expression = { [int]$_.tb }; Descending = $false } | ForEach-Object { [string]$_.id })
      $dirty = $true
      H-Log ("arena ladder seeded from the reputation order: " + ($ord -join ','))
    }
    foreach ($r in $rv) { if ($ord -notcontains [string]$r.id) { $ord += [string]$r.id; $dirty = $true } }
    if ($ord -notcontains $myId) { $ord += $myId; $dirty = $true }
    if ($dirty) { $script:aord = $ord; H-ArenaSave }
    return , $ord
  }
  # arena board: the rank ladder. Every row gets a unique 1-based position; an id whose row is
  # gone (a deleted save) is skipped, so the positions stay gap-free.
  function H-ArenaBoard($st) {
    $rv = H-ArenaRows $st
    $ord = H-ArenaOrder $st $rv
    $myId = 'PZ' + [int]$script:cz
    $byId = @{}
    foreach ($r in $rv) { $byId[[string]$r.id] = $r }
    $rows = @(); $me = 0; $p = 0
    foreach ($id in $ord) {
      if ([string]$id -eq $myId) { $p++; $me = $p; continue }
      $r = $byId[[string]$id]
      if (-not $r) { continue }
      $p++
      $rows += [pscustomobject]@{ r = $r; pos = $p }
    }
    if ($me -lt 1) { $me = $p + 1 }
    return [pscustomobject]@{ me = $me; rows = $rows }
  }
  # arena block sent with every arena reply
  function H-ArenaJ2($st) {
    $bd = H-ArenaBoard $st
    $rk = [int]$bd.me
    $hrk = $rk; if ((H-Has $st 'hrk') -and ([int]$st.hrk -lt $hrk)) { $hrk = [int]$st.hrk }
    # arena score IS the reputation: it moves with every arena win and orders the leaderboard
    $sw = [int64]0; if (H-Has $st 'shengwang') { $sw = [int64]$st.shengwang }
    $win = 0; $lose = 0; $tf = 0
    if (H-Has $st 'awn') { $win = [int]$st.awn }
    if (H-Has $st 'als') { $lose = [int]$st.als }
    if (H-Has $st 'atf') { $tf = [int]$st.atf }
    # fights other characters started against us count too (booked by H-DefenderLog)
    if (H-Has $st 'adw') { $win += [int]$st.adw }
    if (H-Has $st 'adl') { $lose += [int]$st.adl }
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
    # the client lets you claim again whenever lastCollectDaiyRankTime < resetTime, and every reply
    # carries resetTime = now, so a claim made today is reported as "tomorrow" to keep it greyed out
    if ($lctm -gt 0) {
      $d1 = [DateTimeOffset]::FromUnixTimeSeconds($lctm).LocalDateTime.Date
      if ($d1 -eq [DateTime]::Now.Date) { $lctm = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() + 86400 }
    }
    # highestLevel only gates the level rewards; keep it at the top condition so they are all claimable
    return '{"exp":0,"score":' + $sw + ',"level":1,"rank":' + $rk + ',"times":' + $tf + ',"timesLeft":0,"remainFights":5,"lastUpdateTime":0,"win":' + $win + ',"lose":' + $lose + ',"dailyRank":' + $rk + ',"highestLevel":60,"highestRank":' + $hrk + ',"arenaLevel":1,"collectedBonusTids":' + $cb + ',"globalBonuses":' + $gb + ',"lastCollectDaiyRankTime":' + $lctm + ',"lastCombatTime":0}'
  }
  # one battle report of us vs a rival, as the INNER fragment "heroes":..,"initLifeBar":..,"rounds":..
  # (the caller adds the braces and whatever else its reply needs)
  # the rest of a replayData object after the H-ArenaReplay fragment: CombatFightScene indexes
  # combatInfo.chief.name for the left name plate and combatInfo.enemyName for the right one
  function H-ArenaReplayTail($st, $eid) {
    $rv = H-ArenaRows $st
    $nm = ''
    foreach ($r in $rv) { if ([string]$r.id -eq [string]$eid) { $nm = [string]$r.name } }
    if (-not $nm) { $nm = [string]$rv[0].name }
    # names are stored as \uXXXX escape text, so they go into the JSON as they are
    $nm = $nm.Replace('"', '')
    return ',"win":' + [int]$script:simWin + ',"enemyName":"' + $nm + '","chief":' + (H-Chief $st) + ',"chiefBonus":{"coins":0,"exp":0}' + (H-NeiliTail) + ',"bonus":[],"str_bonus":[],"teaching":[],"combatNum":1'
  }
  # the viewer-side tail of a replayData object (the battle body - heroes / rounds / heroineBuff /
  # win / enemyName - is stored with the fight, see H-ArenaReplayBody)
  function H-ArenaReplayTail3($st) {
    return ',"chief":' + (H-Chief $st) + ',"chiefBonus":{"coins":0,"exp":0}' + (H-NeiliTail) + ',"bonus":[],"str_bonus":[],"teaching":[],"combatNum":1'
  }
  # ---- heroine special-skill announcement for a fight -------------------------------------
  # The client plays the "xianv" effects at battle start from combatInfo.heroineBuff, which is
  # [[bt1, val1, bt2, val2, jinwu], [same for the other side]] (cl_src.lua 286976-287089; index 1
  # is our side, index 2 theirs). bonusType "fanzhen" is deliberately NOT announced: the client
  # plays the fanzhen effect per hit from hdcr bit 12 instead.
  function H-HeroineBuffJ($st) {
    # Every side must have FOUR elements: playLeftBuff/playRightBuff read [1]/[2] and
    # playLeftBuff2/playRightBuff2 read [3]/[4], each looking the entry up in cfg.heroineBonuses.
    # An empty or 2-element array makes those lookups run with a nil key and the following
    # "str_heroine_" .. nil concatenation throws (which aborted the juezhan scene). "" is a
    # harmless key: no cfg row, not_null() is false, nothing is drawn.
    $ours = '["",0,"",0]'
    $theirs = '["",0,"",0]'
    if ($st -and (H-Has $st 'curXn') -and $st.curXn) {
      $tid = [string]$st.curXn
      $hc = $null; try { $hc = H-CfgRow 'heroines' $tid } catch {}
      $own = $null; if ($tid) { $own = H-BagObj $st 'xn' $tid }
      if ($hc) {
        $b1 = ''; if (H-Has $hc 'bonusType') { $b1 = [string]$hc.bonusType }
        $b2 = ''; if (H-Has $hc 'bonusType2') { $b2 = [string]$hc.bonusType2 }
        $tp = 0; if ($own -and (H-Has $own 'tpLevel')) { $tp = [int]$own.tpLevel }
        $v1 = 0.0; $v2 = 0.0
        $rows = @(); if (H-Has $hc 'bonusTp') { $rows = @($hc.bonusTp) }
        $arr2 = @(); if (H-Has $hc 'bonusTp2') { $arr2 = @($hc.bonusTp2) }
        if ($tp -gt 0 -and $rows.Count -ge $tp) { $v1 = [double]$rows[$tp - 1].bonus }
        if ($tp -gt 0 -and $arr2.Count -ge $tp) { $v2 = [double]$arr2[$tp - 1] }
        # fanzhen is played per hit from hdcr bit 12, never in the opening announcement
        if ($b1 -eq 'fanzhen') { $b1 = ''; $v1 = 0 }
        $ours = '["' + $b1 + '",' + $v1 + ',"' + $b2 + '",' + $v2 + ']'
      }
    }
    return ',"heroineBuff":[' + $ours + ',' + $theirs + ']'
  }
  function H-ArenaReplay($st, $eid) {
    $rv = H-ArenaRows $st
    $rival = $null
    foreach ($r in $rv) { if ([string]$r.id -eq [string]$eid) { $rival = $r } }
    if (-not $rival) { $rival = $rv[0] }
    $bt = @()
    foreach ($u in (H-DeployUnits $st)) { if ($u) { $bt += $u } }
    $them = @()
    if (H-Has $rival 'isP') {
      # another character defends with its REAL deployed line-up (equipment, skills, helpers)
      try {
        $zs = H-ZonePeek ([int]$rival.zone)
        if ($zs) { foreach ($u in (H-DeployUnits $zs)) { if ($u) { $u.side = 2; $them += $u } } }
      } catch { H-Log ("arena peek zone " + $rival.zone + " failed: " + $_.Exception.Message) }
      H-ZoneBack
    }
    if ($them.Count -eq 0) {
      # arena is a straight fight at the chief level (st.level), no stat multiplier
      $rival2 = [pscustomobject]@{ id = $rival.id; name = $rival.name; mainHero = $rival.mainHero; level = [int]$st.level; rank = $rival.rank; arenaLevel = $rival.arenaLevel }
      foreach ($u in (H-RivalUnits $rival2 1.0)) { if ($u) { $them += $u } }
    }
    foreach ($u in $them) { $bt += $u }
    $d1 = @($bt | Where-Object { $_.side -eq 1 })
    $d2 = @($bt | Where-Object { $_.side -eq 2 })
    H-Log ("units us=" + $d1.Count + " them=" + $d2.Count + " | us hp=" + (($d1 | ForEach-Object { $_.hp }) -join '/') + " ap=" + (($d1 | ForEach-Object { $_.ap }) -join '/') + " | them hp=" + (($d2 | ForEach-Object { $_.hp }) -join '/') + " ap=" + (($d2 | ForEach-Object { $_.ap }) -join '/'))
    foreach ($u in $d1) { H-Log ("  US slot=" + $u.slot + " lv=" + $u.lv + " hp=" + $u.hp + " ap=" + $u.ap + " mp=" + $u.mp + " dex=" + $u.dex + " dp=" + $u.dp + " hr=" + $u.hr + " dr=" + $u.dr + " chr=" + $u.chr + " crr=" + $u.crr + " cm=" + $u.cm + " sap=" + $u.sap) }
    foreach ($u in $d2) { H-Log ("  THEM slot=" + $u.slot + " lv=" + $u.lv + " hp=" + $u.hp + " ap=" + $u.ap + " mp=" + $u.mp + " dex=" + $u.dex + " dp=" + $u.dp + " hr=" + $u.hr + " dr=" + $u.dr + " chr=" + $u.chr + " crr=" + $u.crr + " cm=" + $u.cm + " sap=" + $u.sap) }
    $rounds = H-SimBattle $bt
    $hh = H-BattleHeroes $bt
    return ($hh + ',"rounds":' + $rounds + (H-HeroineBuffJ $st))
  }
  # ---- raid ("fuben huodong") subsystem ----
  # md.raid is a flat map that the client shallow-merges; RaidUtil reads curIndex / difficulty and the
  # views read mine / theirs / assisted / fighting / benefit / doping / exchange / heroes / slots.
  $raidLevels = $null
  function H-RaidLevels {
    if (-not $script:raidLevels) {
      $r = H-CfgRow 'raid' 'levels'
      if ($r) { $script:raidLevels = @($r.PSObject.Properties.Name) } else { $script:raidLevels = @('NF001') }
    }
    return , $script:raidLevels
  }
  function H-RaidJ($st) {
    $diff = 0; if (H-Has $st 'rdiff') { $diff = [int]$st.rdiff }
    $idx = 0; if (H-Has $st 'ridx') { $idx = [int]$st.ridx }
    $nl = 3; if (H-Has $st 'rleft') { $nl = [int]$st.rleft }
    $pop = 0; if (H-Has $st 'rpop') { $pop = [int]$st.rpop }
    $hs = '[]'
    if (H-Has $st 'rheroes') { $p = @(); foreach ($h in @($st.rheroes)) { if ($h) { $p += ('"' + [string]$h + '"') } else { $p += 'null' } }; $hs = '[' + ($p -join ',') + ']' }
    $sl = '[]'
    if ((H-Has $st 'rslots') -and @($st.rslots).Count -gt 0) {
      $p = @(); foreach ($h in @($st.rslots)) { if ($h) { $p += ('"' + [string]$h + '"') } else { $p += 'null' } }; $sl = '[' + ($p -join ',') + ']'
    } else { $sl = $hs }
    $dop = '{}'
    if (H-Has $st 'rdope') { if ([int]$st.rdope -gt 0) { $dop = '{"ID522":true}' } }
    return '{"difficulty":' + $diff + ',"curIndex":' + $idx + ',"numLeft":' + $nl + ',"popularity":' + $pop + ',"yiqi":0,"moviePlayed":true,"heroes":' + $hs + ',"slots":' + $sl + ',"actualSlots":' + $sl + ',"fmids":[],"mine":{},"theirs":{},"assisted":{},"fighting":{},"benefit":{},"doping":' + $dop + ',"exchange":{}}'
  }
  function H-RaidLevelTid($st) {
    $lv = H-RaidLevels
    $i = 0; if (H-Has $st 'ridx') { $i = [int]$st.ridx }
    if ($i -lt 0 -or $i -ge $lv.Count) { $i = 0 }
    return [string]$lv[$i]
  }
  # the raid line-up: chosen raid heroes, else the deployed slots
  function H-RaidUnits($st) {
    $out = @()
    $pool = @()
    if ((H-Has $st 'rheroes') -and @($st.rheroes).Count -gt 0) { $pool = @($st.rheroes | Where-Object { $_ }) }
    else { $pool = @(H-Slots $st | Where-Object { $_ }) }
    $i = 0
    foreach ($t in $pool) {
      if ($i -ge 7) { break }
      $hj = H-HeroAny $st ([string]$t)
      $o = $null; try { $o = $hj | ConvertFrom-Json } catch {}
      if ($o) {
        $sk = ''; if ($o.skill -and $o.skill.tid) { $sk = [string]$o.skill.tid }
        # xiulian_status already folded into the stats by H-HeroJ
        $out += [pscustomobject]@{ side = 1; slot = ($i + 1); hp = [int]$o.hp; dex = [int]$o.dex; ap = [int]$o.ap; dp = [int]$o.dp; sk = $sk; j = ('"' + [string]$t + '"') }
      }
      $i++
    }
    return , $out
  }
  # enemy units of a raid level (enemies are V* tids in the enemies cfg)
  function H-RaidEnemies($tid, $level) {
    $out = @()
    $c = H-CfgRow 'raid' 'levels'
    $row = $null; if ($c) { $row = $c.($tid) }
    if (-not $row -or -not $row.slots) { return , $out }
    $i = 0
    foreach ($et in @($row.slots)) {
      if (-not $et) { $i++; continue }
      $ec = H-CfgRow 'enemies' ([string]$et)
      if ($ec) {
        $esk = ''
        if ($ec.skillInfos -and @($ec.skillInfos).Count -gt 0 -and @($ec.skillInfos)[0].tid) { $esk = [string]@($ec.skillInfos)[0].tid }
        $out += [pscustomobject]@{ side = 2; slot = ($i + 1); hp = [int]$ec.hp; dex = [int]$ec.dex; ap = [int]$ec.ap; dp = [int]$ec.dp; sk = $esk; j = ('"' + [string]$et + '"') }
      }
      $i++
    }
    if ($out.Count -eq 0) { $out = H-PvpUnits @('HA002','HB113','HC208') $level }
    return , $out
  }
  # ---- summit ("dianfeng zhengba") subsystem ----
  # md.summit is replaced wholesale by rpcSummitUpload, so every key the views read must be present.
  function H-SummitTeams($st) {
    # one team = our deployed line-up snapshot; stored on the save as stm (array of {heroes, zhuwei})
    if (H-Has $st 'stm' -and @($st.mt) -eq 0 -and @($st.stm).Count -gt 0) { return , @($st.stm) }
    return , @()
  }
  # ---- zhuwei ("xiaohuoban"): support heroes that never deploy ----
  # Each of the 8 slots carries its own rolled attribute (cfg zhuwei.attributes for slots 1-4,
  # zhuwei.sky_attributes[slot] for 5-8) and a "good hero" group (cfg zhuwei.heroes); both are
  # rolled once and kept in the save as 8-element arrays (zwA / zwG, zwH = placed helper tid).
  # The reset items reroll them (RPC 176 / 237). Helpers count as line-up members for yuanfen
  # (H-MarriageOn) and lend the whole line-up a stat bonus (H-ZwBenefit).
  function H-ZwArr($v) {
    # unwrap: a JSON array, a .NET array, or the {"value":[...],"Count":n} shape an old save wrote
    if ($v -is [array]) { return , $v }
    if ($v -and ($v.PSObject.Properties.Name -contains 'value') -and ($v.value -is [array])) { return , $v.value }
    return $null
  }
  function H-ZwGet($st, $name, $i) {
    # slot field read: current saves use an 8-element array; an old object map still reads fine
    if (-not (H-Has $st $name)) { return $null }
    $v = $st.$name
    $idx = [int]$i
    $arr = H-ZwArr $v
    if ($null -ne $arr) { if ($idx -ge 0 -and $idx -lt $arr.Count) { return $arr[$idx] }; return $null }
    $k = [string]$idx
    if ($v -and ($v.PSObject.Properties.Name -contains $k)) { return $v.$k }
    return $null
  }
  function H-ZwPut($st, $name, $i, $val) {
    # slot field write into an 8-element array (created on demand)
    $idx = [int]$i
    $arr = $null
    if (H-Has $st $name) { $arr = H-ZwArr $st.$name }
    if (-not $arr -or $arr.Count -lt 8) {
      $arr2 = @($null) * 8
      if (H-Has $st $name) {
        $old = H-ZwArr $st.$name
        $mp = $null; if ($null -eq $old) { $mp = $st.$name }
        for ($j = 0; $j -lt 8; $j++) {
          if ($old) { if ($j -lt $old.Count) { $arr2[$j] = $old[$j] } }
          elseif ($mp -and ($mp.PSObject.Properties.Name -contains ([string]$j))) { $arr2[$j] = $mp.([string]$j) }
        }
      }
      $st | Add-Member -NotePropertyName $name -NotePropertyValue $arr2 -Force
      $arr = $st.$name
      if ($null -eq (H-ZwArr $arr)) { $st.$name = $arr2; $arr = $arr2 }
    }
    if ($idx -ge $arr.Count) {
      $arr3 = @($null) * ($idx + 1)
      for ($j = 0; $j -lt $arr.Count; $j++) { $arr3[$j] = $arr[$j] }
      $st.$name = $arr3
      $arr = $st.$name
      if ($null -eq (H-ZwArr $arr)) { $arr = $arr3; $st | Add-Member -NotePropertyName $name -NotePropertyValue $arr3 -Force }
    }
    $arr[$idx] = $val
  }
  function H-ZwOwned($st) {
    $o = @()
    if ($st.PSObject.Properties.Name -contains 'hero' -and $st.hero) { $o += [string]$st.hero }
    if ($st.PSObject.Properties.Name -contains 'xheroes') { foreach ($x in @($st.xheroes)) { if ($x) { $o += [string]$x } } }
    return , $o
  }
  function H-ZwPick($rows) {
    # weighted pick (cfg "weight", default 100)
    $rs = @($rows | Where-Object { $_ })
    if ($rs.Count -eq 0) { return $null }
    $tot = 0.0
    foreach ($r in $rs) { $w = 100.0; if (H-Has $r 'weight') { $w = [double]$r.weight }; if ($w -lt 0.001) { $w = 100.0 }; $tot += $w }
    $x = $zwRnd.NextDouble() * $tot
    foreach ($r in $rs) { $w = 100.0; if (H-Has $r 'weight') { $w = [double]$r.weight }; if ($w -lt 0.001) { $w = 100.0 }; $x -= $w; if ($x -le 0) { return $r } }
    return $rs[$rs.Count - 1]
  }
  function H-ZwSlotRows($i) {
    # slots 1..4 roll from zhuwei.attributes; slots 5..8 from zhuwei.sky_attributes[slot index]
    if ([int]$i -lt 4) {
      if (-not $zwCfg.ContainsKey('attrs')) { $zwCfg['attrs'] = @(H-CfgRow 'zhuwei' 'attributes') }
      return @($zwCfg['attrs'])
    }
    if (-not $zwCfg.ContainsKey('sky')) { $zwCfg['sky'] = H-CfgRow 'zhuwei' 'sky_attributes' }
    $sky = $zwCfg['sky']
    $k = [string][int]$i
    if ($sky -and ($sky.PSObject.Properties.Name -contains $k)) { return @($sky.$k) }
    return @()
  }
  function H-ZwHeroRows() {
    if (-not $zwCfg.ContainsKey('heroes')) { $zwCfg['heroes'] = @(H-CfgRow 'zhuwei' 'heroes') }
    return @($zwCfg['heroes'])
  }
  function H-ZwGroupRow($tid) {
    foreach ($g in (H-ZwHeroRows)) { if ($g -and [string]$g.tid -eq [string]$tid) { return $g } }
    return $null
  }
  function H-ZwAttr($st, $i) {
    # one stable rolled attribute per slot, kept in st.zwA[i]
    $row0 = H-ZwGet $st 'zwA' $i
    if ($row0 -and (H-Has $row0 'attr') -and [string]$row0.attr) { return $row0 }
    $pick = H-ZwPick (H-ZwSlotRows $i)
    if (-not $pick) { return $null }
    $am = $null; if (H-Has $pick 'addMax') { $am = $pick.addMax }
    $row = [pscustomobject]@{ tid = [string]$pick.tid; attr = [string]$pick.attr; grade = [string]$pick.grade; increase = [double]$pick.increase; addMax = $am }
    H-ZwPut $st 'zwA' $i $row
    $script:zwRolled = $true
    return $row
  }
  function H-ZwGroup($st, $i, $grade) {
    # the slot's "good hero" group (cfg zhuwei.heroes), kept in st.zwG[i]
    $g1 = H-ZwGroupRow ([string](H-ZwGet $st 'zwG' $i))
    if ($g1) { return $g1 }
    $pick = $null
    if ([int]$i -lt 4) {
      # drum slots: the whole grade counts, so the "good" list is the grade group
      $gt = 'HZS901'; if ([string]$grade -eq 'B') { $gt = 'HZS902' } elseif ([string]$grade -eq 'C') { $gt = 'HZS903' } elseif ([string]$grade -eq 'D') { $gt = 'HZS904' }
      $pick = H-ZwGroupRow $gt
    }
    if (-not $pick) {
      # sky slots: one designated helper hero (the per-hero HZS groups)
      $one = @(); foreach ($g2 in (H-ZwHeroRows)) { if ($g2 -and @($g2.hids).Count -eq 1) { $one += $g2 } }
      $pick = H-ZwPick $one
    }
    if (-not $pick) { return $null }
    H-ZwPut $st 'zwG' $i ([string]$pick.tid)
    $script:zwRolled = $true
    return $pick
  }
  function H-ZwFloor($tid) {
    # item grade floor: A = special item (A only), B = advanced (A or better), "" = none
    if ($tid -eq "ID768" -or $tid -eq "ID772" -or $tid -eq "ID770") { return "A" }
    if ($tid -eq "ID767" -or $tid -eq "ID771" -or $tid -eq "ID769") { return "B" }
    return ""
  }
  function H-ZwOkGrade($grade, $floor) {
    if (-not $floor) { return $true }
    if ($floor -eq "A") { return ([string]$grade -eq "A") }
    return ([string]$grade -eq "A" -or [string]$grade -eq "B")
  }
  function H-ZwRollAttr($st, $i, $floor) {
    # force a fresh attribute roll for one slot, honouring the item grade floor
    $rows = @()
    foreach ($r in @(H-ZwSlotRows $i)) { if ($r -and (H-ZwOkGrade $r.grade $floor)) { $rows += $r } }
    $pick = H-ZwPick $rows
    if (-not $pick) { return $null }
    $am = $null; if (H-Has $pick "addMax") { $am = $pick.addMax }
    $row = [pscustomobject]@{ tid = [string]$pick.tid; attr = [string]$pick.attr; grade = [string]$pick.grade; increase = [double]$pick.increase; addMax = $am }
    H-ZwPut $st "zwA" $i $row
    return $row
  }
  function H-ZwRollGroup($st, $i, $floor) {
    # top-tier items (floor "A") always roll the all-A-grade group (HZS901, "all A disciples")
    # on every slot, sky slots included: that is the yuanfen list the top banner must produce
    if ($floor -eq "A") {
      $ga = H-ZwGroupRow "HZS901"
      if ($ga) { H-ZwPut $st "zwG" $i "HZS901"; return $ga }
    }
    # force a fresh designated-helper roll; ??? items keep only A (?? groups
    $pick = $null
    if ([int]$i -lt 4) {
      $gs = @()
      foreach ($gt in @("HZS901", "HZS902", "HZS903", "HZS904")) {
        $g0 = H-ZwGroupRow $gt
        if (-not $g0) { continue }
        $gr = "D"
        if ($gt -eq "HZS901") { $gr = "A" } elseif ($gt -eq "HZS902") { $gr = "B" } elseif ($gt -eq "HZS903") { $gr = "C" }
        if (H-ZwOkGrade $gr $floor) { $gs += $g0 }
      }
      $pick = H-ZwPick $gs
    } else {
      $one = @()
      foreach ($g2 in (H-ZwHeroRows)) {
        if (-not $g2) { continue }
        $hs = @($g2.hids)
        if ($hs.Count -ne 1) { continue }
        $h0 = [string]$hs[0]
        if (-not $h0) { continue }
        if (H-ZwOkGrade $h0.Substring(1, 1) $floor) { $one += $g2 }
      }
      $pick = H-ZwPick $one
    }
    if (-not $pick) { return $null }
    H-ZwPut $st "zwG" $i ([string]$pick.tid)
    return $pick
  }
  function H-ZwEnsure($st) {
    # one helper may hold only one slot; older saves could end up with the same tid in several
    $zwSeen = @{}
    for ($zq = 0; $zq -lt 8; $zq++) {
      $zqv = [string](H-ZwGet $st 'zwH' $zq)
      if (-not $zqv) { continue }
      if ($zwSeen.ContainsKey($zqv)) { H-ZwPut $st 'zwH' $zq $null; $script:zwRolled = $true }
      else { $zwSeen[$zqv] = 1 }
    }
    # roll every slot once so the helper screens have something to show from the first login
    $script:zwRolled = $false
    # rewrite the {"value":[...],"Count":n} shape an old save wrote back into a plain array
    foreach ($fn in @('zwA', 'zwG', 'zwH', 'zwS')) {
      if (-not (H-Has $st $fn)) { continue }
      if ($st.$fn -is [array]) { continue }
      $vals = H-ZwArr $st.$fn
      if ($null -eq $vals) { continue }
      $na = @($null) * 8
      $lim = $vals.Count; if ($lim -gt 8) { $lim = 8 }
      for ($j = 0; $j -lt $lim; $j++) { $na[$j] = $vals[$j] }
      $st | Add-Member -NotePropertyName $fn -NotePropertyValue $na -Force
      $script:zwRolled = $true
    }
    for ($i = 0; $i -lt 8; $i++) {
      $r0 = H-ZwAttr $st $i
      $gr = 'A'; if ($r0) { $gr = [string]$r0.grade }
      [void](H-ZwGroup $st $i $gr)
    }
    return [bool]$script:zwRolled
  }
  # total stat bonus the zhuwei helpers give the line-up (attr -> value)
  function H-ZwBenefit($st) {
    $out = @{}
    $owned = H-ZwOwned $st
    for ($idx = 0; $idx -lt 8; $idx++) {
      $h = [string](H-ZwGet $st 'zwH' $idx)
      if (-not $h -or ($owned -notcontains $h)) { continue }
      $r = H-ZwAttr $st $idx
      if (-not $r) { continue }
      # slots 5..8 only count when the helper is one of the slot's good heroes (client rule)
      if ($idx -gt 4) {
        $g = H-ZwGroup $st $idx ([string]$r.grade)
        $okg = $false
        if ($g) { foreach ($gh in @($g.hids)) { if ([string]$gh -eq $h) { $okg = $true; break } } }
        if (-not $okg) { continue }
      }
      $val = 0
      try {
        $lv = 1
        if ([string]$h -eq [string]$st.hero) { $lv = [int]$st.heroLevel } else { $lv = [Math]::Max(1, (H-BagGet $st.hlv $h)) }
        $oj = (H-HeroJ $h 1 $lv 0 (H-Eids $st $h) (H-EquipBonus $st $h) $true) | ConvertFrom-Json
        if ($oj) { $val = [double]$oj.value }
      } catch {}
      $inc = [double]$r.increase
      $a = [string]$r.attr
      if ($a -eq 'random' -or $a -eq 'hard') { $add = $val * $inc } else { $add = [Math]::Ceiling($val * $inc) }
      if ((H-Has $r 'addMax') -and $null -ne $r.addMax -and [double]$r.addMax -gt 0 -and $add -gt [double]$r.addMax) { $add = [double]$r.addMax }
      if (-not $out.ContainsKey($a)) { $out[$a] = 0 }
      $out[$a] = [double]$out[$a] + $add
    }
    return $out
  }
  function H-ZwSavedJ($st) {
    # saved_slots: client indexes it 1-based, so emit [null, slot1, ..., slot8]; empty array if none
    $parts = @()
    for ($i = 1; $i -le 8; $i++) {
      $sn = H-ZwGet $st 'zwS' $i
      if ($sn) { $parts += (ConvertTo-Json -InputObject $sn -Compress -Depth 5) } else { $parts += 'null' }
    }
    while ($parts.Count -gt 1 -and $parts[$parts.Count - 1] -eq 'null') { $parts = @($parts[0..($parts.Count - 2)]) }
    if ($parts.Count -eq 1 -and $parts[0] -eq 'null') { $parts = @() }
    if ($parts.Count -gt 0) { $parts = @('null') + $parts }
    return '[' + ($parts -join ',') + ']'
  }
  function H-ZwSlotJ($st, $i) {
    # one slot object; the client reads slots[i] 1-based and always needs attribute + goodHero
    $h = [string](H-ZwGet $st 'zwH' $i)
    $owned = H-ZwOwned $st
    if ($h -and ($owned -notcontains $h)) { $h = '' }
    $r = H-ZwAttr $st $i
    $attrJ = '{"tid":"ZW001","attr":"hp","grade":"C","increase":0}'
    if ($r) {
      $attrJ = '{"tid":"' + [string]$r.tid + '","attr":"' + [string]$r.attr + '","grade":"' + [string]$r.grade + '","increase":' + [double]$r.increase
      if ((H-Has $r 'addMax') -and $null -ne $r.addMax) { $attrJ += ',"addMax":' + [double]$r.addMax }
      $attrJ += '}'
    }
    $gtid = ''; $gdesc = 'str_zhuwei_desc_alla'; $ghJ = ''
    $gr = 'A'; if ($r) { $gr = [string]$r.grade }
    $g = H-ZwGroup $st $i $gr
    if ($g) {
      $gtid = [string]$g.tid; $gdesc = [string]$g.desc
      $ghJ = (@($g.hids) | ForEach-Object { '"' + [string]$_ + '"' }) -join ','
    }
    return '{"hid":"' + $h + '","actualHid":"' + $h + '","attribute":' + $attrJ + ',"goodHero":{"tid":"' + $gtid + '","desc":"' + $gdesc + '","hids":[' + $ghJ + ']}}'
  }
  function H-ZwJ($st) {
    # the client treats slots[] length as "opened count"; all 8 are open on this server.
    $cnt = 8
    if (H-Has $st 'zw') { $cnt = [int]$st.zw }
    if ($cnt -lt 1) { $cnt = 1 }
    if ($cnt -gt 8) { $cnt = 8 }
    $parts = @()
    for ($i = 0; $i -lt $cnt; $i++) { $parts += (H-ZwSlotJ $st $i) }
    return '{"slots":[' + ($parts -join ',') + '],"positions":[],"saved_slots":' + (H-ZwSavedJ $st) + '}'
  }
  function H-SummitJ($st) {
    $rp = 0; if (H-Has $st 'srp') { $rp = [int]$st.srp }
    $ap = 0; if (H-Has $st 'sap') { $ap = [int]$st.sap }
    $cn = 0; if (H-Has $st 'scn') { $cn = [int]$st.scn }
    $jn = 0; if (H-Has $st 'sjn') { $jn = [int]$st.sjn }
    $wn = 0; if (H-Has $st 'swn') { $wn = [int]$st.swn }
    # Build the team slots straight from the save: `@(H-Slots $st)` collapses to one joined string
    # when the function returns an array through the pipeline, so read $st.slots directly.
    $owned = @($st.hero) + @($st.xheroes)
    $src = @($st.slots)
    $seen = @{}
    $slotJ = @(); $hp = @()
    for ($si = 0; $si -lt 7; $si++) {
      $t = $null
      if ($si -lt $src.Count -and $src[$si]) {
        $c = ([string]$src[$si]).Trim()
        if ($c -ne '' -and ($owned -contains $c) -and -not $seen.ContainsKey($c)) { $t = $c; $seen[$c] = 1 }
      }
      if (-not $t -and $si -eq 0 -and $st.hero) { $t = [string]$st.hero }
      if ($t) {
        $slotJ += ('"' + $t + '"')
        $hj = H-HeroAny $st $t
        if ($hj) { $hp += ('"' + $t + '":' + $hj) }
      } else { $slotJ += 'null' }
    }
    $heroes = '{' + ($hp -join ',') + '}'
    # md.summit.heroines is the per-line-up heroine map the summit (lun-jian / dian-feng) screens
    # read as md.summit.heroines[team.currentHeroine]; it must exist or those screens fall into
    # their "no heroine" branch (or index nil).
    $xnhJ = H-HeroinesJ $st
    $curX = ''
    if ((H-Has $st 'curXn') -and $st.curXn) { $curX = [string]$st.curXn }
    # per-team formation id (the summit line-up screen reads teams[tab].currentFid, NOT md.currentFid)
    $fidJ = 'null'
    if ((H-Has $st 'fid') -and $st.fid) { $fidJ = '"' + [string]$st.fid + '"' }
    $curXJ = 'null'
    if ($curX) { $curXJ = '"' + $curX + '"' }
    # the summit runs three line-ups ("dianfeng san tao"); the prep screen indexes teams[1..3]
    $teamJ = '{"slots":[' + ($slotJ -join ',') + '],"heroes":' + $heroes + ',"currentFid":' + $fidJ + ',"currentHeroine":' + $curXJ + ',"bookStore":' + (H-BookStoreJ $st) + ',"zhuwei":{"slots":[],"positions":[],"saved_slots":[]},"koujueSlots":[]}'
    $teamEmpty = '{"slots":[null,null,null,null,null,null,null],"heroes":{},"currentFid":null,"currentHeroine":null,"zhuwei":{"slots":[],"positions":[],"saved_slots":[]},"koujueSlots":[]}'
    $teamsJ = '[' + $teamJ + ',' + $teamEmpty + ',' + $teamEmpty + ']'
    # zhuwei slots must be an ARRAY OF OBJECTS or empty: a bare null element becomes a Lua userdata
    # and ZhuweiUtil.isHeroInZhuwei() does slot.actualHid -> "attempt to index a userdata value".
    # md.summit.zhuwei is the copy the helper screens read, so it carries the real slots too.
    $zw = H-ZwJ $st
    return '{"lastRankPoints":' + $rp + ',"rank":0,"rankPoints":' + $rp + ',"attPoints":' + $ap + ',"combatNum":' + $cn + ',"joinNum":' + $jn + ',"recordWinNumAnother":' + $wn + ',"heroes":' + $heroes + ',"heroines":' + $xnhJ + ',"teams":' + $teamsJ + ',"zhuwei":' + $zw + ',"storeItemRecord":{},"lastDbRank":0,"lastUpdateSummitId":0,"lastBonusSummitId":0,"lastNewbieBonusSummitId":0,"dingjiWinNum":0,"dingjiNum":0}'
  }
  # ---- heroine tour ("xia nv yun you") ------------------------------------------------------
  # HeroineTourView (cl_src.lua 244337, UI a_xianv_yunyou_ui) reads md.heroineTour.site,
  # .heroine_id, .touring, .chance_left, .time_left and md.heroines[hid].tour_exp. The payload used
  # to carry only {site:1, heroine_id:"", finished:true}; .chance_left was nil, so the page's
  # "0 < chance_left" threw and the screen never came up.
  # Save shape: st.xtour = {site, hid, type, end, day, used}; tour exp per heroine in st.xtourxp.
  function H-TourNum($name, $key, $def) {
    $raw = $null; try { $raw = H-CfgRaw $name $key } catch {}
    if (-not $raw) { return $def }
    $t = ([string]$raw).Trim()
    if ($t -like '<raw>*') { $t = $t.Substring(5).Trim() }
    $n = 0
    if ([int]::TryParse($t, [ref]$n)) { return $n }
    return $def
  }
  function H-TourDay {
    return [int64][Math]::Floor(([double]([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()) + 28800.0) / 86400.0)
  }
  function H-TourState($st) {
    $r = @{ site = ''; hid = ''; type = 0; end = 0; day = 0; used = 0 }
    if (-not (H-Has $st 'xtour')) { return $r }
    $o = $st.xtour
    if (H-Has $o 'site') { $r.site = [string]$o.site }
    if (H-Has $o 'hid') { $r.hid = [string]$o.hid }
    if (H-Has $o 'type') { $r.type = [int]$o.type }
    if (H-Has $o 'end') { $r.end = [int64]$o.end }
    if (H-Has $o 'day') { $r.day = [int64]$o.day }
    if (H-Has $o 'used') { $r.used = [int]$o.used }
    return $r
  }
  function H-TourJ($st) {
    $t = H-TourState $st
    $sites = $null; try { $sites = H-CfgRow 'heroinesTour' 'sites' } catch {}
    $site = $t.site
    if (-not $site -and $sites) { foreach ($pp in @($sites.PSObject.Properties)) { $site = [string]$pp.Name; break } }
    $now2 = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $used = $t.used
    if ($t.day -ne (H-TourDay)) { $used = 0 }
    $lim = H-TourNum 'heroinesTour' 'daily_limit' 10
    $left = $lim - $used; if ($left -lt 0) { $left = 0 }
    $tl = [int64]0
    if ($t.hid) { $tl = $t.end - $now2; if ($tl -lt 0) { $tl = 0 } }
    $touring = ($t.hid -ne '' -and $tl -gt 0)
    # drops: HeroineTourBonusView reads md.heroineTour.drops (it takes #drops and passes drops[1]),
    # so the preview of what the chosen site can pay has to be there or the reward panel throws
    # "attempt to get length of field 'drops'" (logcat stack: tourFinished).
    $dropsJ = '[]'
    $sc2 = $null
    if ($sites -and $site -and (H-Has $sites $site)) { $sc2 = $sites.($site) }
    if ($sc2 -and (H-Has $sc2 'drops')) {
      $dp = @()
      foreach ($dr in @($sc2.drops)) {
        if (-not $dr -or -not $dr.tid) { continue }
        $dn = 1; if (H-Has $dr 'num') { $dn = [int]$dr.num }
        $dp += ('{"tid":"' + [string]$dr.tid + '","num":' + $dn + '}')
      }
      $dropsJ = '[' + ($dp -join ',') + ']'
    }
    $hidJ = ''
    if ($t.hid) { $hidJ = '"' + $t.hid + '","touring":' + $(if ($touring) { 'true' } else { 'false' }) } else { $hidJ = '"","touring":false' }
    return '{"site":"' + $site + '","heroine_id":' + $hidJ + ',"time_left":' + $tl + ',"chance_left":' + $left + ',"tour_type":' + [int]$t.type + ',"start_time":0,"end_time":' + [int64]$t.end + ',"drop_count":0,"drops":' + $dropsJ + ',"finished":' + $(if ($t.hid -ne '' -and $tl -le 0) { 'true' } else { 'false' }) + '}'
  }
  function H-TourExp($st, $hid) {
    if (-not (H-Has $st 'xtourxp')) { return 0 }
    if (-not (H-Has $st.xtourxp $hid)) { return 0 }
    return [int]$st.xtourxp.$hid
  }
  # ---- book store ("menpai miji": the summit / formation screens need it) ----
  # ---- menpai miji (secret manual) ------------------------------------------------------
  # Save shape (all optional until a book exists):
  #   books : tid -> { tid, name, level, pages:[{ idx, level, type, tid, val }], wuhun }
  #   ab1   : the bound book tid (the client reads bookStore.activeBook as a 1-based position)
  # Levels grow by eating wuhun; a page holds one "aoyi / kexing / jueyao" entry rolled from cfg.
  function H-MijiRoll($kind) {
    $tab = $null; try { $tab = H-CfgRow 'menpaimiji' $kind } catch {}
    if (-not $tab) { return $null }
    $pool = @(); $tot = 0
    foreach ($pr in $tab.PSObject.Properties) {
      $e = $pr.Value
      if (-not $e -or -not $e.tid) { continue }
      $w = [int]$e.weight; if ($w -le 0) { $w = 1 }
      $pool += $e; $tot += $w
    }
    if ($pool.Count -eq 0) { return $null }
    $r = $rng.Next([Math]::Max(1, $tot))
    foreach ($e in $pool) { $r -= [int][Math]::Max(1, [int]$e.weight); if ($r -lt 0) { return $e } }
    return $pool[0]
  }
  # written page roll; "advanced" writing (ID188 x80) does not hand out the C grade
  function H-MijiRollEx($kind, $advanced) {
    $tab = $null; try { $tab = H-CfgRow 'menpaimiji' $kind } catch {}
    if (-not $tab) { return $null }
    $pool = @(); $tot = 0
    foreach ($pr in $tab.PSObject.Properties) {
      $e = $pr.Value
      if (-not $e -or -not $e.tid) { continue }
      if ($advanced -and [string]$e.grade -eq 'C') { continue }
      $w = [int]$e.weight; if ($w -le 0) { $w = 1 }
      $pool += $e; $tot += $w
    }
    if ($pool.Count -eq 0) { return $null }
    $r = $rng.Next([Math]::Max(1, $tot))
    foreach ($e in $pool) { $r -= [int][Math]::Max(1, [int]$e.weight); if ($r -lt 0) { return $e } }
    return $pool[0]
  }
  # a freshly opened book: level 1, the three display pages at level 1 with their base benefit id
  function H-MijiBookDefault($tid) {
    $nm = $tid
    $uc = $null; try { $uc = (H-CfgRow 'menpaimiji' 'bookUnlock').$tid } catch {}
    if ($uc -and $uc.name) { $nm = [string]$uc.name }
    $pages = [pscustomobject]@{
      kexing = [pscustomobject]@{ level = 1; benefitId = 'kx001'; savedBenefitId = '' }
      jueyao = [pscustomobject]@{ level = 1; benefitId = 'jy001'; savedBenefitId = '' }
      aoyi   = [pscustomobject]@{ level = 1; benefitId = 'ay001'; savedBenefitId = '' }
    }
    return [pscustomobject]@{ tid = $tid; name = $nm; level = 1; wuhun = 0; specificPoints = 0; pages = $pages }
  }
  $mijiTypes = @('kexing', 'jueyao', 'aoyi')
  function H-MijiDefId($pt) {
    if ($pt -eq 'kexing') { return 'kx001' }
    if ($pt -eq 'jueyao') { return 'jy001' }
    return 'ay001'
  }
  # one page as the client reads it: pages is an OBJECT keyed by pageType (not an array)
  function H-MijiPageVal($b, $pt) {
    $lv = 1; $bid = (H-MijiDefId $pt); $sv = ''
    if (-not $b -or -not (H-Has $b 'pages') -or -not $b.pages) { return [pscustomobject]@{ level = $lv; benefitId = $bid; savedBenefitId = $sv } }
    $p = $null
    if ($b.pages -is [System.Array]) {
      # older saves stored pages as an array of {idx,level,kind,tid,bonus}
      foreach ($x in @($b.pages)) { if ($x -and [string]$x.kind -eq $pt) { $p = $x; break } }
      if ($p) { $lv = [int]$p.level; if ($p.tid) { $bid = [string]$p.tid } }
    } elseif (H-Has $b.pages $pt) {
      $p = $b.pages.$pt
      if ($p) {
        if (H-Has $p 'level') { $lv = [int]$p.level }
        if ((H-Has $p 'benefitId') -and $p.benefitId) { $bid = [string]$p.benefitId }
        if ((H-Has $p 'savedBenefitId') -and $p.savedBenefitId) { $sv = [string]$p.savedBenefitId }
      }
    }
    return [pscustomobject]@{ level = $lv; benefitId = $bid; savedBenefitId = $sv }
  }
  # turn any stored page shape into the object shape the client needs
  function H-MijiPagesFix($b) {
    if (-not $b) { return }
    $o = [pscustomobject]@{
      kexing = (H-MijiPageVal $b 'kexing')
      jueyao = (H-MijiPageVal $b 'jueyao')
      aoyi = (H-MijiPageVal $b 'aoyi')
    }
    $b | Add-Member -NotePropertyName pages -NotePropertyValue $o -Force
  }
  function H-MijiPageJ($b, $pt) {
    $v = H-MijiPageVal $b $pt
    $svJ = 'null'; if ($v.savedBenefitId) { $svJ = '"' + $v.savedBenefitId + '"' }
    return '"' + $pt + '":{"level":' + [int]$v.level + ',"benefitId":"' + [string]$v.benefitId + '","savedBenefitId":' + $svJ + '}'
  }
  function H-MijiBookJ($b) {
    if (-not $b) { return '{}' }
    # the stored name can be lost (an older round saved it as "????"); fall back to the client
    # config name (menpaimiji.bookUnlock[tid].name) so the bu-zhen screen shows a real book name
    $nm = ''
    if (H-Has $b 'name') { $nm = ([string]$b.name) -replace '"', '' }
    if (-not $nm -or $nm -match '^\?+$') {
      try { $uc = (H-CfgRow 'menpaimiji' 'bookUnlock').([string]$b.tid); if ($uc -and $uc.name) { $nm = [string]$uc.name } } catch {}
    }
    $sp = 0; if (H-Has $b 'specificPoints') { $sp = [int]$b.specificPoints }
    $pg = (H-MijiPageJ $b 'kexing') + ',' + (H-MijiPageJ $b 'jueyao') + ',' + (H-MijiPageJ $b 'aoyi')
    return '{"tid":"' + [string]$b.tid + '","name":"' + $nm + '","level":' + $(if (H-Has $b 'level') { [int]$b.level } else { 1 }) + ',"specificPoints":' + $sp + ',"locked":false,"wuhun":' + $(if (H-Has $b 'wuhun') { [int64]$b.wuhun } else { 0 }) + ',"pages":{' + $pg + '}}'
  }
  # request -> book tid: the client sends a 1-based position "index" (1..5), not a tid
  function H-MijiTid($rq) {
    $tid = ''
    if ($rq -and (H-Has $rq 'tid')) { $tid = [string]$rq.tid }
    if (-not $tid -and $rq) {
      $ix = 0
      foreach ($k in @('index', 'bookIndex')) { if (H-Has $rq $k) { $ix = [int]$rq.$k } }
      if ($ix -ge 1 -and $ix -le 5) { $tid = 'mj00' + $ix }
    }
    return $tid
  }
  function H-MijiPageType($rq) {
    $pt = ''
    foreach ($k in @('pageType', 'pType')) { if ($rq -and (H-Has $rq $k)) { $pt = [string]$rq.$k } }
    if (@('kexing', 'jueyao', 'aoyi') -notcontains $pt) { $pt = 'kexing' }
    return $pt
  }
  function H-MijiBookLevelRow($lv) {
    $tbl = $null; try { $tbl = H-CfgRow 'menpaimiji' 'bookLevelUp' } catch {}
    if (-not $tbl) { return $null }
    $e = @($tbl)
    if ([int]$lv -lt $e.Count) { return $e[[int]$lv] }
    return $e[$e.Count - 1]
  }
  # book store: five fixed slots mj001..mj005, in cfg order; the client builds five views and would
  # crash on a shorter array
  function H-BookStoreJ($st) {
    $uc = $null; try { $uc = H-CfgRow 'menpaimiji' 'bookUnlock' } catch {}
    $arr = @(); $prevLv = 0
    for ($i = 1; $i -le 5; $i++) {
      $t = 'mj00' + $i
      $u = $null; if ($uc -and (H-Has $uc $t)) { $u = $uc.$t }
      $b = $null; if ((H-Has $st 'books') -and $st.books -and (H-Has $st.books $t)) { $b = $st.books.$t }
      $locked = $false
      if ($u) {
        $chLim = 0; if (H-Has $u 'chiefLevelLimit') { $chLim = [int]$u.chiefLevelLimit }
        $lvLim = 0; if (H-Has $u 'bookLevelLimit') { $lvLim = [int]$u.bookLevelLimit }
        if ($chLim -gt 0 -and [int]$st.level -lt $chLim) { $locked = $true }
        if ($lvLim -gt 0 -and $prevLv -lt $lvLim) { $locked = $true }
      }
      if ($b) {
        $j = H-MijiBookJ $b
        $j = $j -replace ',"locked":false', (',"locked":' + $(if ($locked) { 'true' } else { 'false' }))
        $arr += $j
        $prevLv = 0; if (H-Has $b 'level') { $prevLv = [int]$b.level }
      } else {
        $arr += '{"tid":"' + $t + '","name":"","level":0,"specificPoints":0,"locked":' + $(if ($locked) { 'true' } else { 'false' }) + ',"wuhun":0,"pages":{},"create":true}'
        $prevLv = 0
      }
    }
    # activeBook is a 0-BASED position (the client reads books[activeBook + 1]); ab1 holds a tid,
    # so translate it. While no book is equipped the key must be ABSENT.
    $abTail = ''
    if ((H-Has $st 'ab1') -and $st.ab1) {
      $want = [string]$st.ab1
      for ($i = 1; $i -le 5; $i++) { if (('mj00' + $i) -eq $want) { $abTail = ',"activeBook":' + ($i - 1) } }
    }
    $wh = 0; if (H-Has $st 'wuhun') { $wh = [int64]$st.wuhun }
    return '{"books":[' + ($arr -join ',') + '],"wuhun":' + $wh + ',"showBook":' + (H-ShowBookJ $st) + $abTail + '}'
  }
  # cangjingge: idle shape is still a full object (every field present)
  function H-ShowBookJ($st) {
    $ty = ''; $bk = -1; $t0 = 0; $acc = 0; $nm = 0
    if ((H-Has $st 'showBook') -and $st.showBook) {
      $s = $st.showBook
      if (H-Has $s 'showType') { $ty = [string]$s.showType }
      if (H-Has $s 'showingBook') { $bk = [int]$s.showingBook }
      if (H-Has $s 'startTime') { $t0 = [int64]$s.startTime }
      if (H-Has $s 'accelerateCounter') { $acc = [int]$s.accelerateCounter }
      if (H-Has $s 'normalShowCounter') { $nm = [int]$s.normalShowCounter }
    }
    return '{"showType":"' + $ty + '","showingBook":' + $bk + ',"startTime":' + $t0 + ',"accelerateCounter":' + $acc + ',"accelerateInterval":0,"exp_multiplier":1,"normalShowCounter":' + $nm + '}'
  }
  # ---- qiyu ("jianghu huodong") ----
  # QiyuView iterates md.eventInfo with pairs(); each entry needs reward_config / startTime / endTime.
  # Activity ids come from the cfg table "qiyu" (QY0xx).
  $qiyuIds = $null
  function H-QiyuIds {
    if (-not $script:qiyuIds) {
      $r = H-CfgRaw 'qiyu' ''
      $list = @()
      try {
        foreach ($line in [System.IO.File]::ReadLines((Join-Path $rootDir 'decomp\cfg\qiyu.txt'))) {
          $ti = $line.IndexOf("`t"); if ($ti -le 0) { continue }
          $k = $line.Substring(0, $ti)
          if ($k -match '^QY\d+$') { $list += $k }
        }
      } catch {}
      if ($list.Count -eq 0) { $list = @('QY004') }
      $script:qiyuIds = $list
    }
    return , $script:qiyuIds
  }
  function H-EventInfoJ($st) {
    # md.eventInfo gates the "credit event" strip of QiyuView. That strip needs a whole reward_config
    # schema we do not model, and feeding it partial rows crashes the scroll list (setVisible gets a
    # number). An empty table is expected by the client (it tests for nil first), so ship empty.
    return '{}'
  }
  # ---- assistant: quests / daily quests (DailyQuestView reads md.quests and md.dailyQuests) ----
  # quest row: {id, name, desc, icon, trackType, param, bonus{type,value}}; status 0 = in progress,
  # 1 = finishable, 2 = claimed (2 are hidden by the view).
  function H-QuestsJ($st, $claimable) {
    $parts = @()
    $ids = @()
    try {
      foreach ($line in [System.IO.File]::ReadLines((Join-Path $rootDir 'decomp\cfg\quests.txt'))) {
        $ti = $line.IndexOf("`t"); if ($ti -le 0) { continue }
        $k = $line.Substring(0, $ti)
        if ($k -match '^Q\d{4}$') { $ids += $k }
        if ($ids.Count -ge 12) { break }
      }
    } catch {}
    foreach ($qid in $ids) {
      $c = H-CfgRow 'quests' $qid
      $nm = 'str_' + $qid + '_name'; $ds = 'str_' + $qid + '_desc'; $ic = 'Q0000'
      if ($c) {
        if (H-Has $c 'name') { $nm = [string]$c.name }
        if (H-Has $c 'desc') { $ds = [string]$c.desc }
        if (H-Has $c 'icon') { $ic = [string]$c.icon }
      }
      $st2 = 0; if ($claimable) { $st2 = 1 }
      $parts += ('"' + $qid + '":{"id":"' + $qid + '","tid":"' + $qid + '","name":"' + $nm + '","desc":"' + $ds + '","icon":"' + $ic + '","status":' + $st2 + ',"progress":1,"total":1}')
    }
    return '{' + ($parts -join ',') + '}'
  }
  function H-DailyQuestsJ($st, $claimable) {
    $parts = @()
    $ids = @()
    try {
      foreach ($line in [System.IO.File]::ReadLines((Join-Path $rootDir 'decomp\cfg\dailyquest.txt'))) {
        $ti = $line.IndexOf("`t"); if ($ti -le 0) { continue }
        $k = $line.Substring(0, $ti)
        if ($k -match '^DQ\d{3}$') { $ids += $k }
        if ($ids.Count -ge 10) { break }
      }
    } catch {}
    foreach ($did in $ids) {
      $c = H-CfgRow 'dailyquest' $did
      $nm = 'str_' + $did + '_name'; $ds = 'str_' + $did + '_desc'; $ic = 'Q0000'
      if ($c) {
        if (H-Has $c 'name') { $nm = [string]$c.name }
        if (H-Has $c 'desc') { $ds = [string]$c.desc }
        if (H-Has $c 'icon') { $ic = [string]$c.icon }
      }
      $st2 = 0; if ($claimable) { $st2 = 1 }
      $parts += ('"' + $did + '":{"id":"' + $did + '","tid":"' + $did + '","name":"' + $nm + '","desc":"' + $ds + '","icon":"' + $ic + '","status":' + $st2 + ',"progress":1,"total":1}')
    }
    return '{' + ($parts -join ',') + '}'
  }
  function H-ListJ($list, $fn) {
    $p = @()
    foreach ($x in @($list)) { if ($x -and $x.id) { $p += ('"' + $x.id + '":' + (& $fn $x)) } }
    return '{' + ($p -join ',') + '}'
  }
  # '"tid":null' or '"tid":{"tid":..,"count":..}' for the usedBox / usedKey / usePackage / useItem maps
  function H-ItemRef($st, $tid) {
    $n = H-BagGet $st.items $tid
    if ($n -gt 0) { return '"' + $tid + '":{"tid":"' + $tid + '","count":' + $n + '}' }
    return '"' + $tid + '":null'
  }
  # give one cfg drop entry (tid x num) to the save. Returns the client drop fragments ('"item":{...}', ...)
  # in the shape Model.handleDrop expects: bag counts are the new totals.
  function H-Grant($st, $tid, $num) {
    $tid = [string]$tid
    $n = 1; try { $n = [int64]$num } catch {}
    if ($n -lt 1) { $n = 1 }
    $out = @()
    if ($tid -eq 'IM001') { $st.coins = [int64]$st.coins + $n; $out += ('"coins":{"tid":"IM001","count":' + $n + '}') }
    elseif ($tid -eq 'IM002') { $st.credits = [int64]$st.credits + $n; $out += ('"credits":{"tid":"IM002","count":' + $n + '}') }
    elseif ($tid -match '^IM') { H-Log "grant $tid x$n skipped (currency not tracked)" }
    elseif ($tid -match '^H[A-D]\d') {
      $t = (H-BagGet $st.souls $tid) + $n; H-BagSet $st.souls $tid $t
      $out += ('"soul":{"tid":"' + $tid + '","count":' + $t + '}')
    }
    elseif ($tid -match '^I[EFGJS]\d') {
      $t = (H-BagGet $st.parts $tid) + $n; H-BagSet $st.parts $tid $t
      $out += ('"part":{"tid":"' + $tid + '","count":' + $t + '}')
    }
    elseif ($tid -match '^I[A-Z]\d') {
      $t = (H-BagGet $st.items $tid) + $n; H-BagSet $st.items $tid $t
      # a pinned item keeps its fixed count: report that, not pin+n (the client would show 1000+)
      $t = H-BagGet $st.items $tid
      $out += ('"item":{"tid":"' + $tid + '","count":' + $t + '}')
    }
    elseif ($tid -match '^E[A-D]\d') {
      for ($i = 0; $i -lt [Math]::Min($n, 50); $i++) { $out += ('"equip":' + (H-Equip (H-NewEquip $st $tid))) }
    }
    elseif ($tid -match '^S[A-D]\d') {
      for ($i = 0; $i -lt [Math]::Min($n, 50); $i++) {
        # a new skill arrives already at the level cap (user rule)
        $s = [pscustomobject]@{ id = ('s' + [int]$st.nextEquipId); tid = $tid; level = $script:skillLvCap }
        $st.nextEquipId = [int]$st.nextEquipId + 1
        $st.skills = @($st.skills) + $s
        $out += ('"skill":' + (H-SkillJ $s))
      }
    }
    elseif ($tid -match '^F[A-C]\d') {
      for ($i = 0; $i -lt [Math]::Min($n, 50); $i++) {
        $f = [pscustomobject]@{ id = ('F' + [int]$st.nextEquipId); tid = $tid }
        $st.nextEquipId = [int]$st.nextEquipId + 1
        $st.forms = @($st.forms) + $f
        $out += ('"formation":' + (H-FormJ $f))
      }
    }
    elseif ($tid -match '^koujue\d') {
      # a duplicate koujue has to STACK: the old code only ever set the count to 1, so the upgrade
      # screen could never collect enough copies to level anything up
      $kc = (H-BagGet $st.koujues $tid) + $n
      H-BagSet $st.koujues $tid $kc
      $out += ('"koujue":' + (H-KoujueJ $tid))
    }
    elseif ($tid -match '^NE\d') {
      for ($i = 0; $i -lt [Math]::Min($n, 50); $i++) {
        $xe = [pscustomobject]@{ id = ('x' + [int]$st.nextEquipId); tid = $tid; level = 1; exp = 0; hid = ''; slot = -1 }
        $st.nextEquipId = [int]$st.nextEquipId + 1
        $cur = @(); if (H-Has $st 'xneq') { $cur = @($st.xneq) }
        $st | Add-Member -NotePropertyName xneq -NotePropertyValue (@($cur) + $xe) -Force
        $out += ('"heroineEquip":' + (H-XeJ $xe))
      }
    }
    elseif ($tid -match '^gm\d') {
      $t = (H-BagGet $st.gems $tid) + $n; H-BagSet $st.gems $tid $t
      $out += ('"gems":{"tid":"' + $tid + '","count":' + $t + '}')
    }
    else { H-Log "grant $tid x$n skipped (type not supported)" }
    if ($out.Count -gt 0) {
      # running totals of what was handed out (for the summary of a multi open)
      if (-not $gains.ContainsKey($tid)) { $gains[$tid] = [int64]0; [void]$gainOrder.Add($tid) }
      $gains[$tid] = [int64]$gains[$tid] + $n
    }
    return , $out
  }
  # open one package / random box (not the "choose one" kind): with weights it is one weighted pick,
  # without weights everything in the list; fixedBonuses always
  function H-OpenOne($st, $ic) {
    $out = @()
    $drops = @($ic.drops | Where-Object { $_ })
    $tot = [int64]0
    foreach ($d in $drops) { $tot += [int64]$d.weight }
    if ($drops.Count -gt 0 -and $tot -gt 0) {
      $r = [int64]($rng.NextDouble() * $tot)
      $pick = $drops[$drops.Count - 1]
      foreach ($d in $drops) { $r -= [int64]$d.weight; if ($r -lt 0) { $pick = $d; break } }
      $out += (H-Grant $st $pick.tid $pick.num)
    } else {
      foreach ($d in $drops) { $out += (H-Grant $st $d.tid $d.num) }
    }
    foreach ($fb in @($ic.fixedBonuses)) { if ($fb) { $out += (H-Grant $st $fb.tid $fb.num) } }
    return , $out
  }
  # drop fragments merged into one object body: the first fragment of each kind wins
  function H-Merge($frags) {
    $seen = @{}; $o = @()
    foreach ($f in @($frags)) {
      if (-not $f) { continue }
      $k = $f.Substring(0, $f.IndexOf(':'))
      if (-not $seen.ContainsKey($k)) { $seen[$k] = 1; $o += $f }
    }
    return ($o -join ',')
  }
  # tid of a drop fragment (for the "list" summary of a multi open)
  function H-FragTid($f) {
    $m = [regex]::Match([string]$f, '"tid":"([^"]+)"')
    if ($m.Success) { return $m.Groups[1].Value }
    return ''
  }
  function H-Camps($st, $now) {
    $zones = @{}
    foreach ($x in @($st.levels)) {
      if (-not $x) { continue }
      $p = ([string]$x).Split('|')
      if (-not $zones.ContainsKey($p[0])) { $zones[$p[0]] = @() }
      $zones[$p[0]] += ('"' + $p[1] + '":{"tid":"' + $p[1] + '","rating":' + $p[2] + ',"lastTime":' + $now + ',"numLeft":99}')
    }
    $parts = @()
    foreach ($z in $zones.Keys) { $parts += ('"' + $z + '":{"tid":"' + $z + '","levels":{' + ($zones[$z] -join ',') + '},"tiliEaten":{}}') }
    return '{' + ($parts -join ',') + '}'
  }
  function H-Read($n) {
    $buf = New-Object byte[] $n
    $got = 0
    while ($got -lt $n) {
      $r = $stream.Read($buf, $got, $n - $got)
      if ($r -le 0) { throw "EOF after $got/$n bytes" }
      $got += $r
    }
    return ,$buf
  }
  function H-RC4([byte[]]$data) {
    $S = 0..255; $j = 0
    for ($i = 0; $i -lt 256; $i++) {
      $j = ($j + $S[$i] + $keyBytes[$i % $keyBytes.Length]) -band 0xFF
      $t = $S[$i]; $S[$i] = $S[$j]; $S[$j] = $t
    }
    $out = New-Object byte[] $data.Length
    $i = 0; $j = 0
    for ($n = 0; $n -lt $data.Length; $n++) {
      $i = ($i + 1) -band 0xFF
      $j = ($j + $S[$i]) -band 0xFF
      $t = $S[$i]; $S[$i] = $S[$j]; $S[$j] = $t
      $out[$n] = $data[$n] -bxor $S[($S[$i] + $S[$j]) -band 0xFF]
    }
    return ,$out
  }
  try {
    while ($true) {
      $lh = H-Read 4
      # NOTE: the header bytes are [byte], and PowerShell's -shl on a byte truncates the
      # result back to one byte (0x24 -shl 8 = 0), so frame lengths/numbers must be built
      # with integer multiplication - otherwise every frame over 255 bytes is misparsed.
      $len = [int]$lh[0] * 16777216 + [int]$lh[1] * 65536 + [int]$lh[2] * 256 + [int]$lh[3]
      if ($len -eq 0) { continue }   # zero-length frame: the client's keep-alive ping
      if ($len -lt 11 -or $len -gt 1048576) { throw "bad length $len" }
      $rest = H-Read ($len - 4)
      $number = [int]$rest[0] * 16777216 + [int]$rest[1] * 65536 + [int]$rest[2] * 256 + [int]$rest[3]
      $type = [int]$rest[4] * 256 + [int]$rest[5]
      $enc = $rest[6]
      $raw = $rest[7..($rest.Length - 1)]
      $json = ''
      if ($enc -eq 2) { $json = [System.Text.Encoding]::UTF8.GetString((H-RC4 $raw)) }
      elseif ($enc -eq 0) { $json = [System.Text.Encoding]::UTF8.GetString($raw) }
      else { $json = "<enc=$enc $($raw.Length) bytes>" }
      H-Log "RX number=$number type=$type enc=$enc : $json"

      $variant = ''
      if (Test-Path $variantFile) { $variant = (Get-Content $variantFile -Raw).Trim() }
      $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()

      # ---- wire type normalisation ----------------------------------------------------------
      # The client puts only ONE byte on the wire, so an RPC numbered >= 256 arrives as (n & 0xFF):
      #   351->95, 352->96, 1121->97, 282->26, 316->60, 261->5 ... (see docs, "wire type" note)
      # Some of those low bytes collide with a smaller RPC, so a few need a field check to tell
      # the two apart. Normalise back to the RPC number before dispatching.
      $rawJson = $json
      switch ($type) {
        45 { $type = 301 }                                     # rpcBuySummitItem
        46 { $type = 302 }                                     # rpcSummitSetZhuweiHero
        47 { $type = 303 }                                     # rpcSummitUpload
        48 { $type = 304 }                                     # rpcSummitCombat
        49 { $type = 305 }                                     # rpcSummitResetZhuweiSlot
        50 { $type = 306 }                                     # rpcSummitResetZhuweiHeroSlot
        81 { $type = 337 }                                     # rpcRaidUseDope (raid "saodang")
        51 { if ($rawJson -match '"index"') { $type = 307 } }  # else keep 51 = rpcGetGameData
        52 { if ($rawJson -match '"index"' -and $rawJson -notmatch '"type"') { $type = 308 } } # else 52 = rpcPickHero
        # The client really does put the full 2-byte RPC number on the wire (confirmed from
        # cl_src.lua: rpcHeroAwake calls mp.sendMsg(343,...) and the log shows type=343). Several
        # handlers below were nevertheless written against the low byte, so they never fired and
        # those screens silently changed nothing that survived a reload. Map the real numbers back.
        261  { $type = 5 }    # rpcStrengthenEquip  one-key strengthen
        263  { $type = 7 }    # rpcPassZhulian     move the three zhulian seats
        286  { $type = 30 }   # rpcSynthesizeGems
        287  { $type = 31 }   # rpcUnlockEquipGemsSlot
        288  { $type = 32 }   # rpcMountGems
        289  { $type = 33 }   # rpcUnmountGems
        291  { $type = 35 }   # rpcTpEquip        equip tp (jinjie) - handler below tests 35
        317  { $type = 61 }   # rpcPassEquipTp
        327  { $type = 71 }   # rpcPassExpDrug
        329  { $type = 73 }   # rpcRenduLevelup (the pve handler also tests 73 but only without "utype")
        330  { $type = 74 }   # rpcRenduTp
        343  { $type = 87 }   # rpcHeroAwake
        384  { $type = 128 }  # rpcSynthesizeDoubleGems
        385  { $type = 129 }  # rpcSplitDoubleGem
        402  { $type = 146 }  # rpcOneKeyClearEquip
        410  { $type = 154 }  # rpcTpSkill
        411  { $type = 155 }  # rpcWashSkill
        1115 { $type = 91 }   # rpcRollSoulStoneAttr
        1116 { $type = 92 }   # rpcWearSoulStone
        1117 { $type = 93 }   # rpcTakeOffSoulStone
        1118 { $type = 94 }   # rpcActivateSoulStoneAttr
        53 { if ($rawJson -notmatch '"zid"' -and $rawJson -notmatch '"lid"') { $type = 309 } } # else 53 = rpcCombat
        55 { if ($rawJson -notmatch '"slots"') { $type = 311 } }   # else 55 = rpcSetSlots
        56 { if ($rawJson -notmatch '"tid"') { $type = 312 } }     # else 56 = rpcUseSouls
        57 { if ($rawJson -notmatch '"fid"') { $type = 313 } }     # else 57 = rpcSetFormation
        58 { if ($rawJson -notmatch '"eid"' -and $rawJson -notmatch '"hid"') { $type = 314 } } # else 58 = rpcWearEquip
        59 { if ($rawJson -match '"swap"') { $type = 315 } }       # else 59 = rpcTakeOffEquip
        112 { $type = 368 }                                    # rpcSetSlots2 (368 & 0xFF)
        0 { if ($rawJson -match '"index"') { $type = 256 } }   # rpcRestoreZhuweiSlot (256 & 0xFF)
      }
      # --------------------------------------------------------------------------------------

      if ($variant -eq 'noreply') {
        H-Log "variant=noreply, skipping"
        continue
      }

      $sendNumber = $number
      $sendEnc = 2
      if ($variant -eq 'zero') { $sendNumber = 0 }
      if ($variant -eq 'plain') { $sendEnc = 0 }
      $resp = '{"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0,"r":0}'
      if ($variant -eq 'ct') { $resp = '{"clientTime":' + $now + ',"serverTime":' + $now + ',"resetTime":' + $now + '}' }
      if ($variant -eq 'zones' -or $variant -eq '') { $resp = '{"serverTime":' + $now + ',"resetTime":' + $now + ',"numOpenZones":8,"result":0}' }
      if ($type -eq 51 -or $type -eq 125) {
        # 51 rpcGetGameData / 125 rpcResumeGameData (reconnect without a fresh login): both need the whole
        # client model (md.*), so they share one builder.
        $st = H-Load
        # settle exp that is already past a threshold (old saves used 100 x level)
        $chg = $false
        if ($st.hero -and (H-AddHeroExp $st $st.hero 0) -gt 0) { $chg = $true }
        while ($chiefLv.ContainsKey([int]$st.level + 1) -and [int64]$st.exp -ge (H-ChiefNeed $st.level)) {
          $st.exp = [int]($st.exp - (H-ChiefNeed $st.level)); $st.level = [int]$st.level + 1; $chg = $true
          $nr = $chiefLv[[int]$st.level]
          if ($nr) { $st.coins = [int64]$st.coins + [int64]$nr.levelUpCoinBonus; $st.credits = [int64]$st.credits + [int64]$nr.levelUpCreditBonus }
        }
        if ($chg) { H-Save $st; H-Log "settled old exp: chiefLv=$($st.level) exp=$($st.exp) heroLv=$($st.heroLevel) heroExp=$($st.heroExp)" }
        $chief = H-Chief $st
        $camps = H-Camps $st $now
        $heroesJ = '[]'; $slotsJ = ''; $slots2J = ''; $honourJ = '{}'
        if ($st.hero) {
          # heroes with no awake yuanfen are unfinished placeholders: hide them from the list, but
          # keep anyone actually in use (line-up / second line-up / zhuwei) so nothing breaks
          $useH = @()
          foreach ($x in @($st.slots)) { if ($x) { $useH += [string]$x } }
          if ($st.PSObject.Properties.Name -contains 'slots2' -and $st.slots2) { foreach ($x in @($st.slots2)) { if ($x) { $useH += [string]$x } } }
          for ($zi = 0; $zi -lt 8; $zi++) { $zv = [string](H-ZwGet $st 'zwH' $zi); if ($zv) { $useH += $zv } }
          $hParts = @('"' + $st.hero + '":' + (H-Hero $st))
          # md.honourLog is what the chief-icon picker iterates (ChiefIconView keeps a hero only
          # when honourLog[tid] == true), so the same set that makes it into the hero list is
          # marked as owned - that is what lets the player pick any owned disciple's portrait.
          $honT = @('"' + $st.hero + '":true')
          $xi = 0
          foreach ($x in @($st.xheroes)) {
            if ($x) {
              if ((-not (H-HasAwakeMarriage $x)) -and ($useH -notcontains [string]$x)) { $xi++; continue }
              $hParts += ('"' + $x + '":' + (H-HeroX $x $xi)); $xi++
              $honT += ('"' + [string]$x + '":true')
            }
          }
          $heroesJ = '{' + ($hParts -join ',') + '}'
          $honourJ = '{' + ($honT -join ',') + '}'
          $slotsJ = ',"slots":' + (H-SlotsJ (H-Slots $st))
          if ($st.PSObject.Properties.Name -contains 'slots2' -and $st.slots2) { $slots2J = ',"slots2":' + (H-SlotsJ @($st.slots2)) }
        }
        $eqParts = @()
        foreach ($e in @($st.equips)) { if ($e -and $e.id) { $eqParts += ('"' + $e.id + '":' + (H-Equip $e)) } }
        $equipsJ = '{' + ($eqParts -join ',') + '}'
        $kjParts = @()
        foreach ($kp in $st.koujues.PSObject.Properties) {
          $kn = [string]$kp.Name
          # only real cfg rows may be emitted: a phantom instance key would crash the client
          if ($kn -notmatch '^koujue\d') { continue }
          if (-not (H-CfgRow 'koujue' $kn)) { continue }
          $kc = 0; try { $kc = [int]$kp.Value } catch {}
          # a consumed koujue must NOT come back: skip empty rows instead of flooring to 1
          if ($kc -le 0) { continue }
          for ($ki = 0; $ki -lt $kc; $ki++) {
            $inst = $kn; if ($ki -gt 0) { $inst = $kn + '#' + ($ki + 1) }
            $kjParts += ('"' + $inst + '":' + (H-KoujueJ $kn $inst))
          }
        }
        $koujuesJ = '{' + ($kjParts -join ',') + '}'
        $storyJ = 'false'; if ($st.hero) { $storyJ = 'true' }
        $record = '{"version":1,"storyPlayed":' + $storyJ + ',"campaignRaidsNum":10,"dailySignUp":{"lastTime":0},"jianzhong":{"leftNum":0},"nextPickTimes":[0,0,0],"remainPicks":[5,1,1],"firstPaidPick":{"A":true,"B":true,"firstFree":true},"tenPicksValue":0,"continuousRewards":{"rewards":{}},"ftueDone":true,"login":{"creditBonus":0,"totalLoginDays":1}}'
        $mtree = '{"in_time":0,"normal_times":0,"prayer_times":0,"left_boxes":0,"last_prayer_bonus":0,"redeemed_pkg":[],"activity":1,"end_time":' + ($now + 86400 * 7) + ',"boxes":[],"conf":{"max_times":3,"max_cond":3,"special":false,"free_times":0,"vip_free_times":0,"prayer_credits":0,"normal_credits":0,"effects":[],"items":{"1":{"limit":1,"name":"str_yuanbao","icon":"icn_yuanbb3"}},"week_day":0,"day_time":0}}'
        $resp = '{"success":true,"chief":' + $chief + ',"openStores":{},"notification":{"pvp":0,"arena":0,"system":0,"personal":0},"record":' + $record + ',"honourLog":' + $honourJ + ',"campaigns":' + $camps + ',"moneyTree":' + $mtree + ',"jianghu":{"code":"WXQ001","invited":[],"redeemed_bonus":[],"can_redeem":[]},"summit":' + (H-SummitJ $st) + ',"juxian":{"soulPoint":0,"duration":0,"lastUpdateTime":0},"chenghao":' + (H-ChenghaoJ $st) + ',"heroines":' + (H-HeroinesJ $st) + ',"heroineEquips":' + (H-XeAllJ $st) + ',"heroineEquipShards":{},"heroineEquipsShards":{},"heroineBonuses":{},"heroineMonth":{},"heroineCharm":{},"heroineRank":{}' + $(if ((H-Has $st 'curXn') -and $st.curXn) { ',"currentHeroine":"' + [string]$st.curXn + '"' } else { '' }) + ',"heroineTour":' + (H-TourJ $st) + ',"zhuwei":' + (H-ZwJ $st) + ',"vip":{"packageItem":{},"normalItem":{},"vipItem":{},"freeHeroes":[]},"tianxia":{"no_season_config":true,"season_begin_time":0,"season_end_time":0},"xuezhan":{"totalFights":0,"stars":{},"numScrolls":{},"lastFightTime":0,"dailyLimit":0,"attGiven":{},"attributes":[],"tripleBonus":{}},"yudong":{"lastUpdateTime":0,"leftNum":0,"opened":true,"ticket":0,"freeRefreshNum":0,"useRefreshNum":0,"storeItemRecord":{},"tools":{},"attributes":{}},"newyueka":{"cards":["newyk004"],"totalCredits":18000,"surplusTime":0},"arena":' + (H-ArenaJ $st) + ',"xiulian":' + (H-XiulianJ $st) + ',"cantloss":{"yuanshen":0,"nextBossTid":"","curBossTid":"","bossStatus":"","nextBossSpawnTime":0,"bossExpireTime":0},"heroes":' + $heroesJ + $slotsJ + $slots2J + ',"items":' + (H-BagJ $st.items) + ',"limitedItems":{},"newyuekaItems":{},"equips":' + $equipsJ + ',"timedEquips":{},"skills":' + (H-ListJ @($st.skills | Where-Object { $_ -and -not (H-SkillUnrenderable $_.tid) }) 'H-SkillJ') + ',"formations":' + (H-ListJ $st.forms 'H-FormJ') + $(if ($st.fid) { ',"currentFid":"' + [string]$st.fid + '"' } else { '' }) + ',"parts":' + (H-BagJ $st.parts) + ',"doubleGems":{},"soulStones":' + (H-StonesJ $st) + ',"gems":' + (H-BagJ $st.gems) + ',"koujues":' + $koujuesJ + ',"koujueSlots":' + (H-KoujueSlotsJ $st $st.hero) + ',"souls":' + (H-BagJ $st.souls) + ',"bookStore":' + (H-BookStoreJ $st) + ',"eventInfo":' + (H-EventInfoJ $st) + ',"dailyChargeReward":{"enabled":false},"trade":{},"dailySignUp":{"level":1},"activity":{},"quests":' + (H-QuestsJ $st $false) + ',"questCounters":{},"dailyQuests":' + (H-DailyQuestsJ $st $false) + ',"dailyQuestCounters":{},"oldPlayerQuests":{},"oldPlayerCounters":{},"friends":[],"rivals":[],"mails":[],"fights":[],"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        H-Log "gamedata reply hero=$($st.hero) level=$($st.level) credits=$($st.credits) equips=$($eqParts.Count) campaigns=$camps"
      }
      if ($type -eq 62) {
        $st = H-Load
        if (-not $st.hero) { $st.hero = 'HA002' }
        H-Save $st
        $resp = '{"success":true,"hero":' + (H-Hero $st) + ',"slots":["' + $st.hero + '",null,null,null,null,null,null],"items":{},"skills":{},"chief":' + (H-Chief $st) + ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        H-Log "choose-hero reply (saved)"
      }
      if ($type -eq 52) {
        # hero pick: no cooldown, every pick costs credits (10 / 100 / 300) and gives a hero not owned yet
        $ptype = 1
        try { $rq = $json | ConvertFrom-Json; if ($rq.type) { $ptype = [int]$rq.type } } catch {}
        if ($ptype -ge 1 -and $ptype -le 3) {
          $st = H-Load
          $cost = @(10, 100, 300)[$ptype - 1]
          $coinBonus = @(2000, 20000, 80000)[$ptype - 1]
          if ([int64]$st.credits -lt $cost) {
            $resp = '{"success":false,"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
            H-Log "pick type=$ptype refused: credits $($st.credits) < $cost"
          } else {
            $rnd = New-Object System.Random
            $roll = $rnd.Next(100)
            $g = 'D'
            if ($ptype -eq 1) { if ($roll -ge 60) { $g = 'C' }; if ($roll -ge 90) { $g = 'B' } }
            if ($ptype -eq 2) { $g = 'C'; if ($roll -ge 60) { $g = 'B' }; if ($roll -ge 92) { $g = 'A' } }
            if ($ptype -eq 3) { $g = 'B'; if ($roll -ge 70) { $g = 'A' } }
            $owned = @($st.hero) + @($st.xheroes)
            $free = @($heroTids | Where-Object { $owned -notcontains $_ })
            $pool = @($free | Where-Object { $_.Substring(1, 1) -eq $g })
            if ($pool.Count -eq 0) { $pool = $free }
            $st.credits = [int64]10000000
            $st.coins = [int64]$st.coins + $coinBonus
            $heroPart = ''
            $newTid = ''
            if ($pool.Count -gt 0) {
              $newTid = $pool[$rnd.Next($pool.Count)]
              if ($heroCfg -and $heroCfg.Count -gt 0) {
                # weight by the game's own pickChance inside the rolled grade
                $tot = 0
                foreach ($t in $pool) { $tot += [int]$heroCfg[$t].pickChance }
                if ($tot -gt 0) {
                  $r = $rnd.Next($tot)
                  foreach ($t in $pool) { $r -= [int]$heroCfg[$t].pickChance; if ($r -lt 0) { $newTid = $t; break } }
                }
              }
              $idx = @($st.xheroes).Count
              $st.xheroes = @($st.xheroes) + $newTid
              $heroPart = '"hero":' + (H-HeroX $newTid $idx) + ','
            }
            H-Save $st
            $resp = '{"success":true,' + $heroPart + '"allBonuses":[{"coins":{"tid":"IM001","count":' + $coinBonus + '}}],"chief":' + (H-Chief $st) + ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
            H-Log "pick type=$ptype cost=$cost grade=$g hero=$newTid coins+$coinBonus credits=$($st.credits) heroes=$(@($st.xheroes).Count + 1)"
          }
        }
        if ($ptype -eq 4 -or $ptype -eq 5 -or $ptype -eq 6) {
          # multi-pick hero draw ("lianxu xunfang"): 4 = 100-li x10, 5 = same at a 9% discount, 6 = 1000-li x10.
          # Costs 90 / 90 / 270 xunxialing (ID069); every draw gives a hero, replies carry "heroes" (array)
          # and pickItem.count for the token the client decrements itself.
          $st = H-Load
          $n = 10
          $tok = @(90, 90, 270)[[Math]::Max(0, [Math]::Min(2, $ptype - 4))]
          $have = H-BagGet $st.items 'ID069'
          if ($have -lt $tok) {
            $resp = '{"success":false,"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
            H-Log "multi pick type=$ptype refused: tokens $have < $tok"
          } else {
            H-BagSet $st.items 'ID069' ($have - $tok)
            $heroesJ = @()
            $hlistJ = @()
            $owned = @($st.hero) + @($st.xheroes)
            $gain = @()
            for ($pi = 0; $pi -lt $n; $pi++) {
              $free = @($HeroTids | Where-Object { $owned -notcontains $_ })
              if ($free.Count -eq 0) { $free = @($HeroTids) }
              if ($free.Count -eq 0) { break }
              $g = 'D'
              if ($ptype -eq 6) { $g = 'B'; if ($rng.Next(100) -ge 70) { $g = 'A' } }
              else { $g = 'C'; if ($rng.Next(100) -ge 60) { $g = 'B' } }
              $pool = @($free | Where-Object { ([string]$_).Substring(1, 1) -eq $g })
              if ($pool.Count -eq 0) { $pool = $free }
              $tid = [string]$pool[$rng.Next($pool.Count)]
              $idx = @($st.xheroes).Count
              $st.xheroes = @($st.xheroes) + $tid
              $owned += $tid
              $gain += $tid
              $hj = H-HeroX $tid $idx
              $heroesJ += $hj
              # hlist entries: {type:'hero', ...hero fields} - the multi-pick scene reads hlist[i].type
              $hlistJ += ('{"type":"hero",' + $hj.TrimStart('{'))
            }
            $coinBonus = 0
            if ($ptype -eq 6) { $coinBonus = 800000 } else { $coinBonus = 200000 }
            $st.coins = [int64]$st.coins + $coinBonus
            H-Save $st
            $left = H-BagGet $st.items 'ID069'
            $pickJ = 'null'; if ($left -gt 0) { $pickJ = '{"tid":"ID069","count":' + $left + '}' }
            $resp = '{"success":true,"heroes":[' + ($heroesJ -join ',') + '],"hlist":[' + ($hlistJ -join ',') + '],"pickItem":' + $pickJ + ',"allBonuses":[{"coins":{"tid":"IM001","count":' + $coinBonus + '}}],"items":' + (H-BagJ $st.items) + ',"chief":' + (H-Chief $st) + ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
            H-Log "multi pick type=$ptype n=$($gain.Count) tokens-$tok left=$left coins+$coinBonus heroes=$($gain -join ',')"
          }
        }
      }
      if ($type -eq 114) {
        # store purchase: {sid, num}; price and item come from the paymentitem config
        $sid = ''; $bn = 1
        try { $rq = $json | ConvertFrom-Json; if ($rq.sid) { $sid = [string]$rq.sid }; if ($rq.num) { $bn = [int]$rq.num } } catch {}
        if ($bn -lt 1) { $bn = 1 }
        $tail = ',"vip":{"packageItem":{},"normalItem":{},"vipItem":{},"freeHeroes":[]},"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $pc = H-CfgRow 'paymentitem' $sid
        $st = H-Load
        if (-not $pc -or -not $pc.itemId) {
          $resp = '{"success":true,"errorSid":true' + $tail
          H-Log "store buy sid=$sid refused, unknown sid"
        } else {
          $cost = [int64]$pc.price * $bn
          if ([int64]$st.credits -lt $cost) {
            $resp = '{"success":true,"noCredits":true' + $tail
            H-Log "store buy sid=$sid refused: credits $($st.credits) < $cost"
          } else {
            $per = 1; if ($pc.num) { $per = [int]$pc.num }
            $tid = [string]$pc.itemId
            $total = (H-BagGet $st.items $tid) + $per * $bn
            H-BagSet $st.items $tid $total
            $st.credits = [int64]10000000
            H-Save $st
            $resp = '{"success":true,"items":[{"item":{"tid":"' + $tid + '","count":' + $total + '}}],"chief":' + (H-Chief $st) + $tail
            H-Log "store buy sid=$sid item=$tid x$($per * $bn) cost=$cost credits=$($st.credits) have=$total"
          }
        }
      }
      # note: the wire type is one byte, so client message 351 arrives as 95 and 352 as 96 (like 1121 -> 97)
      if ($type -eq 351 -or ($type -eq 95 -and $json -match '"redeemed"')) {
        # open a "choose one" box: reply the list of choices (items config: drops)
        $btid = ''
        try { $rq = $json | ConvertFrom-Json; if ($rq.tid) { $btid = [string]$rq.tid } } catch {}
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $ic = H-CfgRow 'items' $btid
        if (-not $ic -or -not $ic.drops -or (H-BagGet $st.items $btid) -le 0) {
          $resp = '{"success":false' + $tail
          H-Log "dynamic box $btid refused (no cfg or none owned)"
        } else {
          $lp = @()
          foreach ($d in @($ic.drops)) { $lp += ('{"tid":"' + $d.tid + '","num":' + [int]$d.num + '}') }
          $resp = '{"success":true,"list":[' + ($lp -join ',') + ']' + $tail
          H-Log "dynamic box $btid choices=$($lp.Count)"
        }
      }
      if ($type -eq 352 -or ($type -eq 96 -and $json -match '"boxId"')) {
        # redeem the chosen entry of a "choose one" box: {tid, num, boxId}; tid/num name one entry of the box's drops
        $ctid = ''; $box = ''; $cnum = 0
        try { $rq = $json | ConvertFrom-Json; if ($rq.tid) { $ctid = [string]$rq.tid }; if ($rq.boxId) { $box = [string]$rq.boxId }; if ($rq.num) { $cnum = [int64]$rq.num } } catch {}
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $ic = H-CfgRow 'items' $box
        $pick = $null
        if ($ic -and $ic.drops) {
          foreach ($d in @($ic.drops)) { if ([string]$d.tid -eq $ctid -and [int64]$d.num -eq $cnum) { $pick = $d; break } }
          if (-not $pick) { foreach ($d in @($ic.drops)) { if ([string]$d.tid -eq $ctid) { $pick = $d; break } } }
        }
        if (-not $pick -or (H-BagGet $st.items $box) -le 0) {
          $resp = '{"success":false' + $tail
          H-Log "redeem box=$box choice=$ctid refused"
        } else {
          $fr = H-Grant $st $pick.tid $pick.num
          if (@($fr).Count -eq 0) {
            # a kind the server cannot hand out yet: keep the box
            $resp = '{"success":false' + $tail
            H-Log "redeem box=$box choice=$ctid not supported, box kept"
          } else {
          H-BagSet $st.items $box ((H-BagGet $st.items $box) - 1)
          foreach ($fb in @($ic.fixedBonuses)) { if ($fb) { $fr += (H-Grant $st $fb.tid $fb.num) } }
          H-Save $st
          $body = H-Merge $fr
          if ($body) { $body = $body + ',' }
          $resp = '{"success":true,"usedBox":{' + (H-ItemRef $st $box) + '},' + $body + '"chief":' + (H-Chief $st) + $tail
          H-Log "redeem box=$box choice=$ctid x$($pick.num) drops=$(@($fr).Count) boxLeft=$(H-BagGet $st.items $box)"
          }
        }
      }
      if ($type -eq 126) {
        # package tab purchase: {sid, num, gmId}; the bought package / box goes into the bag.
        # price = specialPrice when set, else price. Purchase limits are not enforced.
        $sid = ''; $bn = 1; $gm = ''
        try { $rq = $json | ConvertFrom-Json; if ($rq.sid) { $sid = [string]$rq.sid }; if ($rq.num) { $bn = [int]$rq.num }; if ($rq.gmId) { $gm = [string]$rq.gmId } } catch {}
        if ($bn -lt 1) { $bn = 1 }
        $tail = ',"vip":{"packageItem":{},"normalItem":{},"vipItem":{},"freeHeroes":[]},"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $pc = H-CfgRow 'paymentItemPackage' $sid
        if (-not $pc -and $gm) { $gr = H-CfgRow 'paymentitemGM' ('GM' + $gm); if ($gr) { $pc = $gr.$sid } }
        $st = H-Load
        if (-not $pc -or -not $pc.itemId) {
          $resp = '{"success":true,"errorSid":true' + $tail
          H-Log "package buy sid=$sid refused, unknown sid"
        } else {
          $unit = [int64]$pc.price
          if ([int64]$pc.specialPrice -gt 0) { $unit = [int64]$pc.specialPrice }
          $cost = $unit * $bn
          if ([int64]$st.credits -lt $cost) {
            $resp = '{"success":true,"noCredits":true' + $tail
            H-Log "package buy sid=$sid refused: credits $($st.credits) < $cost"
          } else {
            $per = 1; if ($pc.num) { $per = [int]$pc.num }
            $tid = [string]$pc.itemId
            $st.credits = [int64]10000000
            if ($tid -match '^I[A-DH-IK-LN-RT-Z]\d') {
              $total = (H-BagGet $st.items $tid) + $per * $bn
              H-BagSet $st.items $tid $total
              $resp = '{"success":true,"items":{"tid":"' + $tid + '","count":' + $total + '},"chief":' + (H-Chief $st) + $tail
            } else {
              # not a bag item: send it as a drop list
              $fr = H-Grant $st $tid ($per * $bn)
              $lst = @(); foreach ($f in $fr) { $lst += ('{' + $f + '}') }
              $resp = '{"success":true,"remoteItem":true,"items":[' + ($lst -join ',') + '],"chief":' + (H-Chief $st) + $tail
            }
            H-Save $st
            H-Log "package buy sid=$sid item=$tid x$($per * $bn) cost=$cost credits=$($st.credits)"
          }
        }
      }
      if ($type -eq 105) {
        # VIP privilege package purchase (VIP view): {tid, num}; price = itemPrice of the vipsystem level
        # that sells this package. No "already bought" record is kept (vip.vipItem stays empty).
        $vtid = ''; $vn = 1
        try { $rq = $json | ConvertFrom-Json; if ($rq.tid) { $vtid = [string]$rq.tid }; if ($rq.num) { $vn = [int]$rq.num } } catch {}
        if ($vn -lt 1) { $vn = 1 }
        $tail = ',"vip":{"packageItem":{},"normalItem":{},"vipItem":{},"freeHeroes":[]},"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $vrow = $null
        for ($vl = 1; $vl -le 40; $vl++) { $r = H-CfgRow 'vipsystem' ([string]$vl); if ($r -and [string]$r.packageItem -eq $vtid) { $vrow = $r; break } }
        $st = H-Load
        if (-not $vrow -or -not (H-CfgRow 'items' $vtid)) {
          $resp = '{"success":true,"errorItem":true' + $tail
          H-Log "vip package buy tid=$vtid refused, not a vip package"
        } else {
          $cost = [int64]$vrow.itemPrice * $vn
          if ([int64]$st.credits -lt $cost) {
            $resp = '{"success":true,"noMoney":true' + $tail
            H-Log "vip package buy tid=$vtid refused: credits $($st.credits) < $cost"
          } else {
            $st.credits = [int64]10000000
            $total = (H-BagGet $st.items $vtid) + $vn
            H-BagSet $st.items $vtid $total
            H-Save $st
            $resp = '{"success":true,"items":{"tid":"' + $vtid + '","count":' + $total + '},"chief":' + (H-Chief $st) + $tail
            H-Log "vip package buy tid=$vtid x$vn cost=$cost credits=$($st.credits) have=$total"
          }
        }
      }
      if ($type -eq 83) {
        # open a package (IP...) from the bag: {tid}; everything in the cfg list is granted
        $ptid = ''
        try { $rq = $json | ConvertFrom-Json; if ($rq.tid) { $ptid = [string]$rq.tid } } catch {}
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $ic = H-CfgRow 'items' $ptid
        if (-not $ic -or (H-BagGet $st.items $ptid) -le 0) {
          $resp = '{"success":false' + $tail
          H-Log "open package $ptid refused (no cfg or none owned)"
        } else {
          H-BagSet $st.items $ptid ((H-BagGet $st.items $ptid) - 1)
          $fr = H-OpenOne $st $ic
          H-Save $st
          $lst = @(); foreach ($f in $fr) { $lst += ('{' + $f + '}') }
          $resp = '{"success":true,"usePackage":{' + (H-ItemRef $st $ptid) + '},"chief":' + (H-Chief $st) + ',"package":[' + ($lst -join ',') + ']' + $tail
          H-Log "open package $ptid drops=$($lst.Count) left=$(H-BagGet $st.items $ptid)"
        }
      }
      if ($type -eq 81 -or ($type -eq 26 -and $json -match '"tid"' -and $json -match '"num"')) {
        # open random boxes: 81 {tid} opens one, 282 (arrives as 26) {tid, num} opens several.
        # tid may be the box (IB...) or its key (IK...); boxes with needKey=1 use up one key each
        $btid = ''; $bn = 1
        try { $rq = $json | ConvertFrom-Json; if ($rq.tid) { $btid = [string]$rq.tid }; if ($rq.num) { $bn = [int]$rq.num } } catch {}
        if ($bn -lt 1) { $bn = 1 }
        if ($bn -gt 100) { $bn = 100 }
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $box = $btid; $key = $btid
        if ($btid.Length -gt 2) { $box = 'IB' + $btid.Substring(2); $key = 'IK' + $btid.Substring(2) }
        $st = H-Load
        $ic = H-CfgRow 'items' $box
        $needKey = ($ic -and [int]$ic.needKey -eq 1)
        $can = [int](H-BagGet $st.items $box)
        if ($needKey) { $can = [Math]::Min($can, [int](H-BagGet $st.items $key)) }
        if (-not $ic -or $can -le 0) {
          $resp = '{"success":false' + $tail
          H-Log "open box $box refused (cfg=$([bool]$ic) box=$(H-BagGet $st.items $box) key=$(H-BagGet $st.items $key) needKey=$needKey)"
        } else {
          $bn = [Math]::Min($bn, $can)
          $rounds = @()
          $gains.Clear(); $gainOrder.Clear()
          for ($bi = 0; $bi -lt $bn; $bi++) {
            H-BagSet $st.items $box ((H-BagGet $st.items $box) - 1)
            $used = '"usedBox":{' + (H-ItemRef $st $box) + '}'
            if ($needKey) {
              H-BagSet $st.items $key ((H-BagGet $st.items $key) - 1)
              $used = $used + ',"usedKey":{' + (H-ItemRef $st $key) + '}'
            }
            $fr = H-OpenOne $st $ic
            $body = H-Merge $fr
            if ($body) { $body = ',' + $body }
            $rounds += ($used + $body + ',"chief":' + (H-Chief $st))
          }
          H-Save $st
          $ll = @(); foreach ($k in $gainOrder) { $ll += ('"' + $k + '":' + $gains[$k]) }
          if ($type -eq 81) {
            $resp = '{"success":true,' + $rounds[0] + $tail
          } else {
            $dl = @(); foreach ($r in $rounds) { $dl += ('{' + $r + '}') }
            $resp = '{"success":true,"data":[' + ($dl -join ',') + '],"list":{' + ($ll -join ',') + '}' + $tail
          }
          H-Log "open box $box x$bn needKey=$needKey got=$($ll -join ',') left=$(H-BagGet $st.items $box)"
        }
      }
      if ($type -eq 107 -and $json -match '"id"') {
        # rpcUseItem {id}: use one item from the bag. Only the title tokens (chenghao "pai") are
        # wired here: each adds exp to its title and levels the title up when the bar fills.
        $uid = ''
        try { $rq = $json | ConvertFrom-Json; if ($rq.id) { $uid = [string]$rq.id } } catch {}
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $tok = H-ChenghaoTokenMap
        if (-not $uid -or -not $tok.ContainsKey($uid) -or (H-BagGet $st.items $uid) -le 0) {
          $resp = '{"success":false,"reason":"str_item_not_enough"' + $tail
          H-Log "useItem $uid refused (not a title token or none owned)"
        } else {
          $tk = $tok[$uid]
          $chId = [string]$tk.tid
          $addExp = [int64]$tk.exp
          if (-not $st.PSObject.Properties.Name.Contains('ch')) { $st | Add-Member -NotePropertyName ch -NotePropertyValue ([pscustomobject]@{}) -Force }
          $cur = $null
          if ($st.ch.PSObject.Properties.Name -contains $chId) { $cur = $st.ch.$chId }
          $lv = 0; $ex = [int64]0
          if ($cur) { try { $lv = [int]$cur.level } catch {}; try { $ex = [int64]$cur.exp } catch {} }
          $ex = $ex + $addExp
          # level up while the exp covers the next threshold (cfg levelExp is cumulative from level 1)
          $cc = H-CfgRow 'chenghao' $chId
          $levExp = @(); if ($cc -and $cc.levelExp) { $levExp = @($cc.levelExp) }
          $up = $false
          while ($lv -lt $levExp.Count) {
            $need = [int64]$levExp[$lv]
            if ($ex -lt $need) { break }
            $ex = $ex - $need
            $lv = $lv + 1
            $up = $true
            if ($lv -ge $levExp.Count) { break }
          }
          if ($lv -ge $levExp.Count) { $ex = 0 }
          $st.ch | Add-Member -NotePropertyName $chId -NotePropertyValue ([pscustomobject]@{ level = $lv; exp = $ex }) -Force
          H-BagSet $st.items $uid ((H-BagGet $st.items $uid) - 1)
          H-Save $st
          $chJ = H-ChenghaoJ $st
          $resp = '{"success":true,"useItem":{' + (H-ItemRef $st $uid) + '},"chief":' + (H-Chief $st) + ',"chenghao":' + $chJ + ',"chLevelup":' + $(if ($up) { 'true' } else { 'false' }) + $tail
          H-Log "useItem title token $uid -> $chId lv=$lv exp=$ex up=$up"
        }
      }
      if ($type -eq 60 -and $json -match '"tid":"IP' -and $json -match '"num"') {
        # open several packages at once: 316 (arrives as 60) {tid, num}
        $ptid = ''; $bn = 1
        try { $rq = $json | ConvertFrom-Json; if ($rq.tid) { $ptid = [string]$rq.tid }; if ($rq.num) { $bn = [int]$rq.num } } catch {}
        if ($bn -lt 1) { $bn = 1 }
        if ($bn -gt 100) { $bn = 100 }
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $ic = H-CfgRow 'items' $ptid
        $can = [int](H-BagGet $st.items $ptid)
        if (-not $ic -or $can -le 0) {
          $resp = '{"success":false,"reason":"no package"' + $tail
          H-Log "multi package $ptid refused (no cfg or none owned)"
        } else {
          $bn = [Math]::Min($bn, $can)
          $lst = @()
          for ($bi = 0; $bi -lt $bn; $bi++) {
            H-BagSet $st.items $ptid ((H-BagGet $st.items $ptid) - 1)
            $fr = H-OpenOne $st $ic
            foreach ($f in $fr) { $lst += ('{' + $f + '}') }
          }
          H-Save $st
          $resp = '{"success":true,"useItem":{' + (H-ItemRef $st $ptid) + '},"chief":' + (H-Chief $st) + ',"bonuses":[' + ($lst -join ',') + ']' + $tail
          H-Log "multi package $ptid x$bn drops=$($lst.Count) left=$(H-BagGet $st.items $ptid)"
        }
      }
      if ($type -eq 58 -and $json -match '"eid"') {
        # wear an equip on a hero: {eid, hid?}; reply carries the updated equip + hero so the bag/hud refresh
        $eid = ''; $hid = ''
        try { $rq = $json | ConvertFrom-Json; if ($rq.eid) { $eid = [string]$rq.eid }; if ($rq.hid) { $hid = [string]$rq.hid } elseif ($rq.heroId) { $hid = [string]$rq.heroId } } catch {}
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $eqJ = 'null'; $heroJ = 'null'
        # Find the piece being worn and its body slot (equips.subtype: weapon / headdress / dress /
        # shoes / accessory). ONE hero may wear only one piece per slot, so the piece that occupied
        # the slot before has to be taken off first -- the old code just stamped hid on the new one
        # and left the previous one worn, which is what let a hero end up with two headdress pieces.
        $newSub = ''
        foreach ($e in @($st.equips)) {
          if ($e -and [string]$e.id -eq $eid) {
            $ec0 = H-CfgRow 'equips' ([string]$e.tid)
            if ($ec0 -and (H-Has $ec0 'subtype')) { $newSub = [string]$ec0.subtype }
            break
          }
        }
        if (-not $hid) {
          foreach ($e in @($st.equips)) { if ($e -and [string]$e.id -eq $eid -and $e.hid) { $hid = [string]$e.hid } }
        }
        if (-not $hid) { $hid = [string]$st.hero }
        if ($newSub) {
          foreach ($e in @($st.equips)) {
            if (-not $e -or [string]$e.id -eq $eid) { continue }
            if (-not (H-Has $e 'hid') -or [string]$e.hid -ne [string]$hid) { continue }
            $ec1 = H-CfgRow 'equips' ([string]$e.tid)
            if (-not $ec1 -or -not (H-Has $ec1 'subtype')) { continue }
            if ([string]$ec1.subtype -eq $newSub) { $e | Add-Member -NotePropertyName hid -NotePropertyValue '' -Force }
          }
        }
        foreach ($e in @($st.equips)) {
          if ($e -and [string]$e.id -eq $eid) {
            $e | Add-Member -NotePropertyName hid -NotePropertyValue $hid -Force
            $eqJ = H-Equip $e
          }
        }
        if ($eqJ -ne 'null' -and $hid) { $heroJ = H-HeroAny $st $hid }
        H-Save $st
        $heroesJ = 'null'
        if ($eqJ -ne 'null' -and $hid) { $heroesJ = '{"' + $hid + '":' + $heroJ + '}' }
        $resp = '{"success":true,"equip":' + $eqJ + ',"equips":[' + $eqJ + '],"hero":' + $heroJ + ',"heroes":' + $heroesJ + $tail
        H-Log "wear equip eid=$eid hid=$hid ok=$($eqJ -ne 'null')"
      }
      if (($type -eq 59 -or $type -eq 60) -and $json -match '"eid"' -and $json -notmatch '"tid"') {
        # 59 rpcTakeOffEquip {eid} (long-press an equip slot in the hero detail view); same reply shape as wearing
        $eid = ''
        try { $rq = $json | ConvertFrom-Json; if ($rq.eid) { $eid = [string]$rq.eid } } catch {}
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $eqJ = 'null'; $heroJ = 'null'
        foreach ($e in @($st.equips)) {
          if ($e -and [string]$e.id -eq $eid) {
            $hid = ''
            if ($e.hid) { $hid = [string]$e.hid }
            $e | Add-Member -NotePropertyName hid -NotePropertyValue '' -Force
            $eqJ = H-Equip $e
            if ($hid) { $heroJ = H-HeroAny $st $hid }
          }
        }
        H-Save $st
        $hsJ = '[]'; if ($heroJ -ne 'null') { $hsJ = '[' + $heroJ + ']' }
        $resp = '{"success":true,"equip":' + $eqJ + ',"equips":[' + $eqJ + '],"hero":' + $heroJ + ',"heroes":' + $hsJ + ',"chief":' + (H-Chief $st) + $tail
        H-Log "take off equip eid=$eid ok=$($eqJ -ne 'null')"
      }
      if ($type -eq 66 -and $json -match '"sid"') {
        # skill cultivation/upgrade: {sid, consumes:[skill ids]}; each consumed skill gives one level
        $sid = ''; $consumes = @()
        try { $rq = $json | ConvertFrom-Json; if ($rq.sid) { $sid = [string]$rq.sid }; foreach ($c in @($rq.consumes)) { if ($c) { $consumes += [string]$c } } } catch {}
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $sk = $null
        foreach ($x in @($st.skills)) { if ($x -and [string]$x.id -eq $sid) { $sk = $x } }
        if ($sid -match '^SK(H[A-D]\d+)$') {
          # innate skill of a hero: the level is kept per hero in the tlv bag
          $hid = $Matches[1]
          $lv = [Math]::Max(1, (H-BagGet $st.tlv $hid))
          $keep = @(); $anyC = $false
          foreach ($x in @($st.skills)) {
            if (-not $x) { continue }
            if ($consumes -contains [string]$x.id) { $anyC = $true } else { $keep += $x }
          }
          # one upgrade step = one level, no matter how many materials the client bundles
          if ($anyC) { $lv = $lv + 1 }
          if ($lv -gt $script:skillLvCap) { $lv = $script:skillLvCap }
          H-BagSet $st.tlv $hid $lv
          $script:tlv = $st.tlv
          $st.skills = @($keep)
          H-Save $st
          $hj = H-HeroAny $st $hid
          $skJ = 'null'
          try { $skJ = (($hj | ConvertFrom-Json).skill | ConvertTo-Json -Compress -Depth 6) } catch {}
          $conJ = '[' + (($consumes | ForEach-Object { '"' + $_ + '"' }) -join ',') + ']'
          $resp = '{"success":true,"upgraded":true,"skill":' + $skJ + ',"hero":' + $hj + ',"heroes":[' + $hj + '],"consumed":' + $conJ + ',"chief":' + (H-Chief $st) + $tail
          H-Log "innate skill upgrade sid=$sid consumed=$($consumes.Count) -> level=$lv"
        } elseif (-not $sk) {
          $resp = '{"success":false,"reason":"no skill","upgraded":false' + $tail
          H-Log "skill upgrade sid=$sid refused (not owned)"
        } else {
          if (-not ($sk.PSObject.Properties.Name -contains 'level')) { $sk | Add-Member -NotePropertyName level -NotePropertyValue 1 -Force }
          $lv = [int]$sk.level
          $keep = @(); $anyC = $false
          foreach ($x in @($st.skills)) {
            if (-not $x) { continue }
            $isC = ($consumes -contains [string]$x.id)
            if ($isC -and [string]$x.id -ne $sid) { $anyC = $true }
            $keep += $x
          }
          if ($anyC) { $lv = $lv + 1 }
          if ($lv -gt $script:skillLvCap) { $lv = $script:skillLvCap }
          $sk.level = $lv
          $st.skills = @($keep)
          H-Save $st
          $conJ = '[' + (($consumes | ForEach-Object { '"' + $_ + '"' }) -join ',') + ']'
          $resp = '{"success":true,"upgraded":true,"skill":' + (H-SkillJ $sk) + ',"consumed":' + $conJ + ',"chief":' + (H-Chief $st) + $tail
          H-Log "skill upgrade sid=$sid consumed=$($consumes.Count) -> level=$lv"
        }
      }
      if (($type -eq 67 -or $type -eq 68) -and $json -match '"sid"') {
        # 67 wear a skill {sid, hid, slotId(0..3)} / 68 take it off {sid}
        $sid = ''; $hid = ''; $slotId = 0
        try { $rq = $json | ConvertFrom-Json; if ($rq.sid) { $sid = [string]$rq.sid }; if ($rq.hid) { $hid = [string]$rq.hid }; if ($null -ne $rq.slotId) { $slotId = [int]$rq.slotId } } catch {}
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $sk = $null
        foreach ($x in @($st.skills)) { if ($x -and [string]$x.id -eq $sid) { $sk = $x } }
        if (-not $sk) {
          $resp = '{"success":false,"reason":"no skill"' + $tail
          H-Log "wear/takeoff skill sid=$sid refused (not owned)"
        } else {
          $touched = @(); $heroIds = @()
          if ($sk.PSObject.Properties.Name -contains 'hid' -and $sk.hid) { $heroIds += [string]$sk.hid }
          if ($type -eq 67) {
            if ($slotId -lt 0 -or $slotId -gt 3) { $slotId = 0 }
            # whatever sits in the target slot goes back to the bag
            foreach ($x in @($st.skills)) {
              if ($x -and [string]$x.id -ne $sid -and ($x.PSObject.Properties.Name -contains 'hid') -and [string]$x.hid -eq $hid -and [int]$x.slot -eq $slotId) {
                $x | Add-Member -NotePropertyName hid -NotePropertyValue '' -Force
                $touched += $x
              }
            }
            $sk | Add-Member -NotePropertyName hid -NotePropertyValue $hid -Force
            $sk | Add-Member -NotePropertyName slot -NotePropertyValue $slotId -Force
            if ($heroIds -notcontains $hid) { $heroIds += $hid }
          } else {
            $sk | Add-Member -NotePropertyName hid -NotePropertyValue '' -Force
          }
          H-Save $st
          H-SidsRefresh $st
          $hl = @()
          foreach ($h in $heroIds) { $hj = H-HeroAny $st $h; if ($hj) { $hl += $hj } }
          $mainJ = 'null'
          if ($hl.Count -gt 0) { $mainJ = $hl[$hl.Count - 1] }
          $resp = '{"success":true,"hero":' + $mainJ + ',"skill":' + (H-SkillJ $sk) + ',"hero_skills":[' + ((@($touched) | ForEach-Object { H-SkillJ $_ }) -join ',') + '],"heroes":[' + ($hl -join ',') + '],"chief":' + (H-Chief $st) + $tail
          H-Log "skill type=$type sid=$sid hid=$hid slot=$slotId heroes=$($heroIds -join ',')"
        }
      }
      if ($type -eq 134 -and $json -match '"xiulianIndex"') {
        # training ground: {heroTid, xiulianIndex(1..3), jixue}; always succeeds with every hit, gain = attempts
        # (the client shows that as the maximum gain), cost = shengwang_cost taken from the prestige (arena.score)
        $htid = ''; $xi = 1; $jx = $false
        try { $rq = $json | ConvertFrom-Json; if ($rq.heroTid) { $htid = [string]$rq.heroTid }; if ($rq.xiulianIndex) { $xi = [int]$rq.xiulianIndex }; if ($rq.jixue -eq $true) { $jx = $true } } catch {}
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        [void](H-XiulianJ $st)
        $items = H-CfgRow 'xiulian' 'items'
        $it = $null
        if ($xi -ge 1 -and $xi -le 3 -and $items) { $it = $items.([string]@($st.xl.arr)[$xi - 1]) }
        $hj0 = H-HeroAny $st $htid
        if (-not $it -or -not $hj0) {
          $resp = '{"success":false,"reason":"str_no_available_xiulian"' + $tail
          H-Log "xiulian hero=$htid index=$xi refused"
        } else {
          $att = [int]$it.attempts; $en = [string]$it.effect_name
          $gain = $att
          # a bowl of chicken blood (ID016) doubles the gain
          $jxJ = ',"jixue":false,"item":null'
          if ($jx -and (H-BagGet $st.items 'ID016') -gt 0) {
            $gain = $att * 2
            $left = H-BagSpend $st.items 'ID016' 1
            $jxJ = ',"jixue":true'
            if ($left -gt 0) { $jxJ += ',"item":{"tid":"ID016","count":' + $left + '}' }
          }
          $lim = H-CfgRow 'xiulian' 'limits'
          $max = 0; if ($lim -and $lim.($en + '_limit')) { $max = [int]$lim.($en + '_limit').value }
          if (-not ($st.xst.PSObject.Properties.Name -contains $htid)) { $st.xst | Add-Member -NotePropertyName $htid -NotePropertyValue ([pscustomobject]@{}) }
          $hx = $st.xst.$htid
          $cur = 0; if ($null -ne $hx.$en) { $cur = [int]$hx.$en }
          if ($max -gt 0 -and $cur + $gain -gt $max) { $gain = [Math]::Max(0, $max - $cur) }
          $hx | Add-Member -NotePropertyName $en -NotePropertyValue ($cur + $gain) -Force
          $st.shengwang = [Math]::Max(0, [int64]$st.shengwang - [int]$it.shengwang_cost)
          $stat = @($st.xl.status | ForEach-Object { [int]$_ }); $stat[$xi - 1] = 1
          $st.xl.status = $stat
          $script:xst = $st.xst
          H-Save $st
          $hj = H-HeroAny $st $htid
          $resp = '{"success":true,"hitTimes":' + $att + ',"xiulianEffect":' + $gain + ',"hero":' + $hj + ',"heroes":[' + $hj + '],"xiulian":' + (H-XiulianJ $st) + ',"arena":' + (H-ArenaJ $st) + $jxJ + ',"chief":' + (H-Chief $st) + $tail
          H-Log "xiulian hero=$htid index=$xi $($it.tid) $en +$gain (total $($cur + $gain)) shengwang=$($st.shengwang)"
        }
      }
      if ($type -eq 136 -and $json -match '"top10"') {
        # rpcGetArenaRivals: the arena (lunjian) has no opponents on this server yet - empty list
        $st = H-Load
        $resp = '{"success":true,"arena":' + (H-ArenaJ $st) + ',"rivals":[],"top10":[],"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
      }
      if ($type -eq 139 -and $json -notmatch '"(tid|sid|hid|eid|type)"') {
        # rpcRefreshArenaScore: sent when the training ground opens
        $st = H-Load
        $resp = '{"success":true,"arena":' + (H-ArenaJ $st) + ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
      }
      if ($type -eq 135 -and $json -match '"refreshEnum"') {
        # rpcBeginXiulian {refreshEnum}: 0 free / 1 shengwang 2000 / 2 credits 17 /
        # 3 item ID017 / 4 special ID254 / 5 one-key ID017.
        # One-key and special keep rerolling until a grade-4 (jia) exercise shows;
        # the item cost is the number of rerolls actually made.
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $en = 3
        try { $rq = $json | ConvertFrom-Json; $en = [int]$rq.refreshEnum } catch {}
        $ok = $true
        $used = 0
        $tid = ""
        if ($en -eq 0) {
          H-XiulianRoll $st
        } elseif ($en -eq 1) {
          $sw0 = 0; if (H-Has $st 'shengwang') { $sw0 = [int64]$st.shengwang }
          if ($sw0 -ge 2000) { H-Prop $st 'shengwang' ($sw0 - 2000); H-XiulianRoll $st } else { $ok = $false }
        } elseif ($en -eq 2) {
          $cr0 = [int64]$st.credits
          if ($cr0 -ge 17) { $st.credits = $cr0 - 17; H-XiulianRoll $st } else { $ok = $false }
        } else {
          $tid = "ID017"; if ($en -eq 4) { $tid = "ID254" }
          $own0 = H-BagGet $st.items $tid
          if ($own0 -le 0) { $ok = $false }
          if ($ok) {
            $wantA = ($en -eq 4 -or $en -eq 5)
            do {
              H-XiulianRoll $st
              $used++
            } while ($wantA -and -not (H-XiulianHasA $st) -and $used -lt $own0 -and $used -lt 500)
            H-BagSet $st.items $tid ($own0 - $used)
          }
        }
        if (-not $ok) {
          $resp = '{"success":false,"msg":"no item"' + $tail
        } else {
          H-Save $st
          $itJ = "null"
          if ($tid) { $c0 = H-BagGet $st.items $tid; if ($c0 -gt 0) { $itJ = "{""tid"":""" + $tid + """,""count"":" + $c0 + "}" } }
          $resp = '{"success":true,"xiulian":' + (H-XiulianJ $st) + ',"arena":' + (H-ArenaJ $st) + ',"credits":' + [int64]$st.credits + ',"item":' + $itJ + ',"oneKeyNum":' + $used + $tail
        }
        H-Log "xiulian refresh enum=$en item=$tid used=$used -> $(@($st.xl.arr) -join ',')"
      }
      if (($type -eq 70 -or $type -eq 5) -and $json -match '"eid"' -and $json -notmatch '"(hid|tid|sid)"') {
        # 70 strengthen an equip one level / 261 (wire 5) one-key: as many levels as the coins allow.
        # cost per level = cfg initUpgradeCoins x level^2 (client EquipUtils.getUpgradeCoins), cap = chief level x 3
        $eid = ''
        try { $rq = $json | ConvertFrom-Json; if ($rq.eid) { $eid = [string]$rq.eid } } catch {}
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $eq = $null
        foreach ($e in @($st.equips)) { if ($e -and [string]$e.id -eq $eid) { $eq = $e } }
        if (-not $eq -or -not $eq.mt) {
          $resp = '{"success":false,"reason":"no equip"' + $tail
        } else {
          $ec = H-CfgRow 'equips' $eq.tid
          $init = 100; if ($ec -and $ec.initUpgradeCoins) { $init = [double]$ec.initUpgradeCoins }
          $lv = H-EquipLv $eq; $cap = [int]$st.level * 3; $spent = 0; $steps = 0
          $want = 1; if ($type -eq 5) { $want = 1000 }; $lcl = @()
          while ($steps -lt $want -and $lv -lt $cap) {
            $cost = [int][Math]::Round($init * $lv * $lv)
            if ([int]$st.coins - $spent -lt $cost) { break }
            $spent += $cost; $lv++; $steps++; $lcl += ('[' + $lv + ',' + $cost + ']')
          }
          if ($steps -eq 0) {
            $resp = '{"success":false,"reason":"str_not_enough_coins"' + $tail
            H-Log "equip upgrade eid=$eid refused (coins=$($st.coins) level=$lv cap=$cap)"
          } else {
            $eq | Add-Member -NotePropertyName lv -NotePropertyValue $lv -Force
            $st.coins = [int64]1000000000
            H-Save $st
            $extra = ''
            if ($eq.hid) { $hj = H-HeroAny $st ([string]$eq.hid); if ($hj) { $extra = ',"hero":' + $hj + ',"heroes":[' + $hj + ']' } }
            # the client does chief.coins = chief.coins - <coins> for this RPC, so 0 means "nothing was spent"
        $resp = '{"success":true,"coins":0,"levelCoinList":[' + ($lcl -join ',') + '],"equip":' + (H-Equip $eq) + $extra + ',"chief":' + (H-Chief $st) + $tail
            H-Log "equip upgrade eid=$eid +$steps -> level=$lv cost=$spent coins=$($st.coins)"
          }
        }
      }
      if ($type -eq 69 -and $json -match '"eid"') {
        # sell an equip: {eid}; the reply's coins are added by the client (price = equip value x 10)
        $eid = ''
        try { $rq = $json | ConvertFrom-Json; if ($rq.eid) { $eid = [string]$rq.eid } } catch {}
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $eq = $null; $keep = @()
        foreach ($e in @($st.equips)) { if ($e -and [string]$e.id -eq $eid) { $eq = $e } elseif ($e) { $keep += $e } }
        if (-not $eq) {
          $resp = '{"success":false,"coins":0' + $tail
        } else {
          $gain = [int]$eq.value * 10
          $hid = ''; if ($eq.hid) { $hid = [string]$eq.hid }
          $st.equips = @($keep)
          $st.coins = [int]$st.coins + $gain
          H-Save $st
          $extra = ''
          if ($hid) { $hj = H-HeroAny $st $hid; if ($hj) { $extra = ',"hero":' + $hj } }
          $resp = '{"success":true,"coins":' + $gain + $extra + ',"chief":' + (H-Chief $st) + $tail
          H-Log "sell equip eid=$eid +$gain coins"
        }
      }
      if ($type -eq 78 -and $json -match '"jid"') {
        # rpcUpgradeJingluo {souls:{tid:n}, heroes:[tid], hid, jid, newJingmai}: feed souls / spare heroes to one
        # acupoint. Same numbers as the client preview: per unit round(value [/ hireSouls] x (69 - grade byte)^1.7), exp += round(sum x 0.2) / 10, next level at cfg exp x level.
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $hid = [string]$rq.hid; $jid = [string]$rq.jid
        $arr = @(H-BagObj $st 'jl' $hid | Where-Object { $_ })
        $j = $null; foreach ($x in $arr) { if ([string]$x.tid -eq $jid) { $j = $x } }
        $jc = $jlCfg[$jid]; $jBag = 'jl'
        if (-not $j) {
          # a SPECIAL acupoint lives in its own bag and uses its own cfg table
          $arr = @(H-BagObj $st 'jlb' $hid | Where-Object { $_ })
          foreach ($x in $arr) { if ([string]$x.tid -eq $jid) { $j = $x } }
          $jc = $jlBiguanCfg[$jid]; $jBag = 'jlb'
        }
        if (-not $j -or -not $jc) {
          $resp = '{"success":false' + $tail
          H-Log "jingluo upgrade hid=$hid jid=$jid refused"
        } else {
          $add = 0.0; $soulP = @(); $removed = @(); $fe = @(); $fs = @()
          if ($rq.souls -is [pscustomobject]) {
            foreach ($p in $rq.souls.PSObject.Properties) {
              $n = [Math]::Min([int]$p.Value, (H-BagGet $st.souls $p.Name)); if ($n -le 0) { continue }
              $hc = $heroCfg[[string]$p.Name]; if (-not $hc) { continue }
              $add += $n * [Math]::Round(([double]$hc.value / [Math]::Max(1, [double]$hc.hireSouls)) * [Math]::Pow([Math]::Max(0, 69 - [int][char]([string]$hc.grade)[0]), 1.7), [MidpointRounding]::AwayFromZero)
              $left = (H-BagGet $st.souls $p.Name) - $n
              H-BagSet $st.souls $p.Name $left
              if ($left -gt 0) { $soulP += ('"' + $p.Name + '":{"tid":"' + $p.Name + '","count":' + $left + '}') } else { $soulP += ('"' + $p.Name + '":null') }
            }
          }
          foreach ($h in @($rq.heroes)) {
            $ht = [string]$h
            if (-not $ht -or $ht -eq $hid -or $ht -eq [string]$st.hero -or (@($st.xheroes) -notcontains $ht)) { continue }
            $hc = $heroCfg[$ht]; if (-not $hc) { continue }
            $add += [Math]::Round([double]$hc.value * [Math]::Pow([Math]::Max(0, 69 - [int][char]([string]$hc.grade)[0]), 1.7), [MidpointRounding]::AwayFromZero)
            $fr = H-RemoveHero $st $ht
            $fe += $fr.equips; $fs += $fr.skills; $removed += $ht
          }
          $ex = [double]$j.exp + [Math]::Round($add * 0.2, [MidpointRounding]::AwayFromZero) / 10; $lv = [int]$j.level
          while ($lv -lt $script:jlLvCap -and $ex -ge ([double]$jc.exp * $lv)) { $ex -= [double]$jc.exp * $lv; $lv++ }
          if ($lv -ge $script:jlLvCap) { $ex = 0 }
          $j.level = $lv; $j.exp = [Math]::Round($ex, 2)
          H-BagPut $st $jBag $hid @($arr)
          H-Save $st
          H-SidsRefresh $st
          $hj = H-HeroAny $st $hid
          $resp = '{"success":true,"removedHeroes":[' + (($removed | ForEach-Object { '"' + $_ + '"' }) -join ',') + '],"souls":{' + ($soulP -join ',') + '},"equips":[' + (($fe | ForEach-Object { H-Equip $_ }) -join ',') + '],"skills":[' + (($fs | ForEach-Object { H-SkillJ $_ }) -join ',') + '],"hero":' + $hj + ',"heroes":[' + $hj + ']' + $tail
          H-Log "jingluo upgrade hid=$hid jid=$jid +$([Math]::Round($add * 0.02, 2)) exp -> level=$lv exp=$($j.exp) removedHeroes=$($removed -join ',')"
        }
      }
      if ($type -eq 79 -and $json -match '"newJingluo"') {
        # rpcResetJingluo {hid, index(1..8), newJingluo, itemId}: re-roll one acupoint (level kept), uses one pill
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $hid = [string]$rq.hid
        # Real payload (captured from the live client):
        #   {"hid":"HA344","newJingluo":true,"clientTime":..,"index":1,"itemId":"ID004"}
        # newJingluo is the "special acupoints" page flag, index is the 1-based slot and itemId is
        # the pill (ID004 xisuidan / ID081 tongxinwan). The bag and cfg table follow newJingluo;
        # before this the flag was ignored, so washing on the special page silently re-rolled an
        # ORDINARY acupoint and the special one never changed.
        $item = [string]$rq.itemId
        if ($item -notmatch '^ID\d+$') { $item = 'ID004' }
        $idx = 0
        $rawIdx = [string]$rq.index
        $isB = $false
        if ($rq -and (H-Has $rq 'newJingluo')) {
          $nv = $rq.newJingluo
          if ($nv -is [bool]) { $isB = $nv }
          elseif ([string]$nv -eq 'true' -or [string]$nv -eq 'True') { $isB = $true }
          elseif ([string]$nv -match '^ID\d+$') { $item = [string]$nv }
        }
        $jid = ''
        if ($rawIdx -match '^[Jj][A-Za-z]\d+$') { $jid = $rawIdx.ToUpper() }
        else { [void][int]::TryParse($rawIdx, [ref]$idx) }
        $rBag = 'jl'; $rCfg = $jlCfg
        if ($isB) { $rBag = 'jlb'; $rCfg = $jlBiguanCfg }
        $arr = @(H-BagObj $st $rBag $hid | Where-Object { $_ })
        # the social view sends the acupoint tid instead of a slot number; resolve it either way
        if ($jid) {
          $idx = 0
          for ($q = 0; $q -lt $arr.Count; $q++) { if ([string]$arr[$q].tid -eq $jid) { $idx = $q + 1; break } }
          if ($idx -eq 0) {
            $rBag = 'jlb'; $rCfg = $jlBiguanCfg
            $arr = @(H-BagObj $st $rBag $hid | Where-Object { $_ })
            for ($q = 0; $q -lt $arr.Count; $q++) { if ([string]$arr[$q].tid -eq $jid) { $idx = $q + 1; break } }
          }
        }
        if ($idx -lt 1 -or $idx -gt $arr.Count) {
          $resp = '{"success":false' + $tail
          H-Log "jingluo reset hid=$hid index=$idx refused (have $($arr.Count))"
        } else {
          $old = [string]$arr[$idx - 1].tid
          # pill decides the grade pool (ID004: A/B/C, ID081: A/B, anything else: A); the point restarts at level 1
          $gr = 'A'; if ($item -eq 'ID004') { $gr = 'ABC' } elseif ($item -eq 'ID081') { $gr = 'AB' }
          $arr[$idx - 1].tid = H-JlRoll @($arr | ForEach-Object { [string]$_.tid }) $gr $rCfg
          # a washed acupoint comes back at the level cap (30), for the ordinary and the special
          # pages alike, so re-rolling never costs the player the levels they had already fed in
          $arr[$idx - 1].level = $script:jlLvCap; $arr[$idx - 1].exp = 0
          $itemJ = ''
          if ($item) {
            H-BagSet $st.items $item ([Math]::Max(0, (H-BagGet $st.items $item) - 1))
            $itemJ = ',"item":{' + (H-ItemRef $st $item) + '}'
          }
          H-BagPut $st $rBag $hid @($arr)
          H-Save $st
          $hj = H-HeroAny $st $hid
          $resp = '{"success":true,"hero":' + $hj + ',"heroes":[' + $hj + ']' + $itemJ + $tail
          H-Log "jingluo reset hid=$hid index=$idx $old -> $($arr[$idx - 1].tid) item=$item"
        }
      }
      if (($type -eq 73 -or $type -eq 74) -and $json -match '"utype"') {
        # 329 (wire 73) rpcRenduLevelup / 330 (wire 74) rpcRenduTp {hid, utype: ren|du}: the "neixiu" tab.
        # Each page (tp 1..5) has 6 nodes; paid with chief.ren_money / du_money (the client deducts the cost itself).
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $hid = [string]$rq.hid; $u = [string]$rq.utype; if ($u -ne 'du') { $u = 'ren' }
        $rd = H-BagObj $st 'rd' $hid
        if (-not $rd) { $rd = [pscustomobject]@{ ren_tp = 1; ren_level = 0; du_tp = 1; du_level = 0 }; H-BagPut $st 'rd' $hid $rd }
        $rc = H-CfgRow 'heroRendu' $hid
        $cc = $null; if ($rc) { $cc = H-CfgRow 'heroRenduConsumes' ([string]$rc.($u + '_consume_id')) }
        $tp = [int]$rd.($u + '_tp'); $lv = [int]$rd.($u + '_level'); $mk = $u + 'Money'
        $maxTp = 0; if ($rc) { $maxTp = @($rc.$u).Count }
        $money = 0; if ($st.PSObject.Properties.Name -contains $mk) { $money = [int64]$st.$mk }
        $cons = $null; $consNext = $null
        if ($cc) { $cl = @($cc.consumes); if ($tp -le $cl.Count) { $cons = $cl[$tp - 1] }; if ($tp + 1 -le $cl.Count) { $consNext = $cl[$tp] } }
        $fail = ''; $extra = ''; $cost = 0
        if (-not (H-HeroAny $st $hid) -or -not $cons) { $fail = 'str_max_level' }
        elseif ($type -eq 73) {
          if ($lv -lt 6) { $cost = [int]$cons.level_consume; if ($money -lt $cost) { $fail = 'str_rendu_money_not_enough' } else { $lv++ } }
          elseif ($tp -lt $maxTp -and $consNext) { $cost = [int]$consNext.level_consume; if ($money -lt $cost) { $fail = 'str_rendu_money_not_enough' } else { $tp++; $lv = 1 } }
          else { $fail = 'str_max_level' }
          $extra = ',"level_consume":' + $cost
        } else {
          if ($lv -lt 5) { $fail = 'str_rendu_can_not_tp' }
          else {
            $cost = [int]$cons.tp_consume
            if ($money -lt $cost) { $fail = 'str_rendu_money_not_enough' }
            else {
              $ip = @()
              if ($cons.tp_items) { foreach ($p in $cons.tp_items.PSObject.Properties) { H-BagSet $st.items $p.Name ([Math]::Max(0, (H-BagGet $st.items $p.Name) - [int]$p.Value)); $ip += ('"' + $p.Name + '":' + [int]$p.Value) } }
              if ($tp -lt $maxTp) { $tp++; $lv = 0 } else { $lv = 6 }
              $extra = ',"tp_consume":' + $cost + ',"items":{' + ($ip -join ',') + '}'
            }
          }
        }
        if ($fail) {
          $resp = '{"success":false,"reason":"' + $fail + '"' + $tail
          H-Log "rendu type=$type hid=$hid $u refused: $fail (tp=$tp level=$lv money=$money)"
        } else {
          $rd.($u + '_tp') = $tp; $rd.($u + '_level') = $lv
          $st | Add-Member -NotePropertyName $mk -NotePropertyValue ($money - $cost) -Force
          H-Save $st
          $hj = H-HeroAny $st $hid
          $resp = '{"success":true,"hero":' + $hj + ',"heroes":[' + $hj + ']' + $extra + $tail
          H-Log "rendu type=$type hid=$hid $u -> tp=$tp level=$lv cost=$cost left=$($money - $cost)"
        }
      }
      if ($type -ge 91 -and $type -le 94 -and $json -match '"oid"') {
        # soul stones. 1115 (wire 91) rpcRollSoulStoneAttr {list:{oid,itemId}}: ID1315 re-rolls attributes 1-4,
        # ID1316 attributes 5-8, ID1317 only the values. 1116 (92) rpcWearSoulStone {hid,oid}, 1117 (93)
        # rpcTakeOffSoulStone {oid}, 1118 (94) rpcActivateSoulStoneAttr {list:{oid,i}} (everything is active already).
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $oid = [string]$rq.oid; $itemId = ''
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
        $s = H-StoneFind $st $oid
        if (-not $s) {
          $resp = '{"success":false' + $tail
          H-Log "soulstone type=$type oid=$oid refused (unknown stone)"
        } elseif ($type -eq 94) {
          $at9 = @($s.at); $pos = $i2 - 1; if ($pos -lt 0) { $pos = 0 }
          if ($pos -ge $at9.Count) {
            $resp = '{"success":false' + $tail
            H-Log "soulstone activate oid=$oid refused (bad index $i2)"
          } else {
            $a9 = $at9[$pos]
            # only an EXCLUSIVE attribute (cfg row carries a condition such as ID1319) is ever
            # inactive; plain stats are usable right away and must not offer the fairy option
            $rr9 = H-StoneRow (H-StoneSub $s.tid) ([string]$a9.t)
            $need9 = 0
            if ($rr9 -and $rr9.PSObject.Properties.Name -contains 'condition' -and $rr9.condition) { $need9 = 1 }
            $act9 = $true
            if ($a9.PSObject.Properties.Name -contains 'a') { $act9 = ([int]$a9.a -ne 0) }
            if (-not $need9) {
              $act9 = $true
              $resp = '{"success":true,"isActivated":true,"needFairy":false,"soulStone":' + (H-StoneJ $s) + $tail
              H-Log "soulstone activate oid=$oid i=$i2 skipped (not an exclusive attribute)"
            } elseif ($act9) {
              $resp = '{"success":true,"isActivated":true,"needFairy":false,"soulStone":' + (H-StoneJ $s) + $tail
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
              # the fairy is really consumed (it used to be reported but never taken)
              $left9 = (H-BagGet $st.items 'ID1319') - 1
              H-BagSet $st.items 'ID1319' $left9
              $left9 = H-BagGet $st.items 'ID1319'
              H-Save $st
              $itJ9 = '{"tid":"ID1319","count":' + $left9 + '}'
              $resp = '{"success":true,"isActivated":false,"soulStone":' + (H-StoneJ $s) + $extra9 + ',"item":' + $itJ9 + ',"itemTid":"ID1319"' + $tail
              H-Log "soulstone activate oid=$oid i=$i2 ok"
            }
          }
        } elseif ($type -eq 91) {
          if (-not $itemId) { $itemId = 'ID1317' }
          if ((H-BagGet $st.items $itemId) -le 0) {
            $resp = '{"success":false,"itemNotEnough":true' + $tail
            H-Log "soulstone roll oid=$oid item=$itemId refused (no item)"
          } else {
            $sub = H-StoneSub $s.tid; $at = @($s.at)
            for ($i = 0; $i -lt $at.Count; $i++) {
              # freshly re-rolled attributes come out inactive about one time in three; ID1319 activates them
              $oldA = 1; if ($at[$i] -and ($at[$i].PSObject.Properties.Name -contains 'a')) { $oldA = [int]$at[$i].a }
              if ($itemId -eq 'ID1315' -and $i -lt 4) { $at[$i] = H-StoneRoll $sub $null }
              elseif ($itemId -eq 'ID1316' -and $i -ge 4) { $at[$i] = H-StoneRoll $sub $null }
              elseif ($itemId -eq 'ID1317') { $at[$i] = H-StoneRoll $sub $at[$i].t }
              # Only exclusive attributes (the ones with a condition such as ID1319) come out
              # inactive and wait for the soul-stone fairy. Normal stats are usable immediately.
              if ($at[$i] -and ($at[$i].PSObject.Properties.Name -contains 'c') -and [int]$at[$i].c -eq 1) {
                $at[$i] | Add-Member -NotePropertyName a -NotePropertyValue 0 -Force
              } else {
                $at[$i] | Add-Member -NotePropertyName a -NotePropertyValue 1 -Force
              }
            }
            $s.at = $at
            $left = (H-BagGet $st.items $itemId) - 1
            H-BagSet $st.items $itemId $left
            # a pinned pill reports its fixed count, so the bag never shows 998 mid-session
            $left = H-BagGet $st.items $itemId
            H-Save $st
            $itJ = 'null'; if ($left -gt 0) { $itJ = '{"tid":"' + $itemId + '","count":' + $left + '}' }
            $extra = ''
            if ($s.hid) { $hj = H-HeroAny $st $s.hid; if ($hj) { $extra = ',"hero":' + $hj + ',"heroes":[' + $hj + ']' } }
            $resp = '{"success":true,"soulStone":' + (H-StoneJ $s) + $extra + ',"item":' + $itJ + ',"itemTid":"' + $itemId + '"' + $tail
            H-Log "soulstone roll oid=$oid item=$itemId left=$left"
          }
        } else {
          $touched = @(); $changed = @($s)
          if ($s.hid) { $touched += [string]$s.hid }
          if ($type -eq 92) {
            $hid = [string]$rq.hid
            # one stone of each kind per hero: the stone the hero already wears of this kind comes off
            foreach ($x in @($st.ss)) { if ($x -and [string]$x.hid -eq $hid -and [string]$x.tid -eq [string]$s.tid -and [string]$x.id -ne $oid) { $x.hid = ''; $changed += $x } }
            $s.hid = $hid; $touched += $hid
          } else { $s.hid = '' }
          H-Save $st
          $hp = @(); foreach ($h in @($touched | Select-Object -Unique)) { $hj = H-HeroAny $st $h; if ($hj) { $hp += $hj } }
          $extra = ''; if ($hp.Count -gt 0) { $extra = ',"hero":' + $hp[$hp.Count - 1] }
          $resp = '{"success":true,"soulStone":' + (H-StoneJ $s) + ',"soulStones":[' + (($changed | ForEach-Object { H-StoneJ $_ }) -join ',') + ']' + $extra + ',"heroes":[' + ($hp -join ',') + ']' + $tail
          H-Log "soulstone type=$type oid=$oid hid=$($s.hid)"
        }
      }
      # ---------------- equipment forge: recast / clear / zhulian / tp / gems ----------------
      if ($type -eq 71 -and $json -match '"eid"' -and $json -notmatch '"heroId"') {
        # rpcCastEquip {eid}: re-roll base and growth inside the cfg range (best of two rolls); costs one
        # ID003 and round(value / 5) coins, both taken off by the client from the reply numbers
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $eq = H-EquipFind $st ([string]$rq.eid)
        $c = $null; $cost = 0
        if ($eq) { $c = H-CfgRow 'equips' $eq.tid; $cost = [int][Math]::Round((H-EquipVal $eq) / 5.0, [MidpointRounding]::AwayFromZero) }
        if (-not $eq -or -not $c -or -not $c.mainAttr -or -not $c.mainAttr.type -or (H-BagGet $st.items 'ID003') -lt 1 -or [int64]$st.coins -lt $cost) {
          $resp = '{"success":false' + $tail
          H-Log "equip cast eid=$($rq.eid) refused"
        } else {
          $ma = $c.mainAttr
          $r1 = [Math]::Max($rng.NextDouble(), $rng.NextDouble()); $r2 = [Math]::Max($rng.NextDouble(), $rng.NextDouble())
          H-Prop $eq 'attr' ([int][Math]::Round([double]$ma.initMin + ([double]$ma.initMax - [double]$ma.initMin) * $r1))
          H-Prop $eq 'grow' ([Math]::Round([double]$ma.upgradeMin + ([double]$ma.upgradeMax - [double]$ma.upgradeMin) * $r2, 2))
          H-Prop $eq 'mt' ([string]$ma.type)
          if (-not $eq.ben) { H-Prop $eq 'ben' (H-J $c.benefit) }
          $st.coins = [int64]1000000000
          H-BagSet $st.items 'ID003' ((H-BagGet $st.items 'ID003') - 1)
          H-Save $st
          $extra = ''
          if ($eq.hid) { $hj = H-HeroAny $st ([string]$eq.hid); if ($hj) { $extra = ',"hero":' + $hj } }
          # same as the upgrade above: the client subtracts this number
        $resp = '{"success":true,"coins":0,"itemTid":"ID003","itemNum":1,"equip":' + (H-Equip $eq) + $extra + ',"chief":' + (H-Chief $st) + $tail
          H-Log "equip cast eid=$($eq.id) -> base=$($eq.attr) grow=$($eq.grow) cost=$cost"
        }
      }
      if ($type -eq 146 -and $json -match '"eid"') {
        # 402 (wire 146) rpcOneKeyClearEquip {eid}: enhancement level back to 1
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $eq = H-EquipFind $st ([string]$rq.eid)
        if (-not $eq) {
          $resp = '{"success":false,"reason":"str_max_level"' + $tail
        } else {
          H-Prop $eq 'lv' 1
          H-Save $st
          $extra = ''
          if ($eq.hid) { $hj = H-HeroAny $st ([string]$eq.hid); if ($hj) { $extra = ',"hero":' + $hj + ',"heroes":[' + $hj + ']' } }
          $resp = '{"success":true,"equip":' + (H-Equip $eq) + $extra + $tail
          H-Log "equip clear eid=$($eq.id) -> level 1"
        }
      }
      if ($type -eq 228 -and $json -match '"pos"') {
        # rpcUnlockZhulianPos {eid, pos (0-based)}: open a zhulian seat for credits (cfg cost<pos>)
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $eq = H-EquipFind $st ([string]$rq.eid); $pos = [int]$rq.pos
        if ($eq -and $pos -ge 0 -and $pos -le 2) {
          $sw = H-EquipSw $eq
          $sw[$pos].lock = $false
          H-Prop $eq 'sw' $sw
          $cost = 0; $zc = H-CfgRow 'zhulian' 'cost'
          if ($zc -and $zc.('cost' + $pos)) { $ec = H-CfgRow 'equips' $eq.tid; if ($ec -and $ec.grade) { $cost = [int]$zc.('cost' + $pos).([string]$ec.grade) } }
          $st.credits = [int64]10000000
          H-Save $st
          H-Log "zhulian unlock eid=$($eq.id) pos=$pos cost=$cost credits"
        }
        $ej = '{}'; if ($eq) { $ej = H-Equip $eq }
        $resp = '{"success":true,"chief":{"credits":' + [int]$st.credits + '},"equips":' + $ej + $tail
      }
      if ($type -eq 229 -and $json -match '"opType"') {
        # rpcZhulianEquipment {opType: zhulian|gulian, eid, pos (0-based), prop: item tid}
        #   zhulian + normal stone: new prop (weighted from the stone's cfg drops), new linked equip, both numbers
        #   zhulian + ID068 / ID773 / ID774: new linked equip only;  zhulian + ID078: new connect ratio only
        #   gulian (ID003): new active number only
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $eq = H-EquipFind $st ([string]$rq.eid); $pos = [int]$rq.pos; $prop = [string]$rq.prop; $op = [string]$rq.opType
        $props = H-Big 'zhulian' 'props'
        if (-not $eq -or $pos -lt 0 -or $pos -gt 2 -or -not $props -or -not $prop -or (H-BagGet $st.items $prop) -lt 1) {
          $resp = '{"success":false' + $tail
          H-Log "zhulian eid=$($rq.eid) pos=$pos prop=$prop refused"
        } else {
          $sw = H-EquipSw $eq; $s = $sw[$pos]
          $newEq = {
            $pool = @(H-Big 'zhulian' 'suits' | Where-Object { $_ -and [string]$_.tid -ne [string]$eq.tid })
            if ($pool.Count -eq 0) { return '' }
  # Prefer equipment the heroes are actually wearing: the reroll targets the LINKED equip,
            # so picking among the line-up's own gear is far more useful than a blind roll. Falls back
            # to the whole weighted pool when nothing is worn.
            $worn = @()
            foreach ($x in @($st.equips)) { if ($x -and $x.hid) { $worn += [string]$x.tid } }
            if ($worn.Count -gt 0) {
              $pref = @($pool | Where-Object { $worn -contains [string]$_.tid })
              if ($pref.Count -gt 0) { $pool = $pref }
            }
            $tot = 0; foreach ($p in $pool) { $tot += [Math]::Max(1, [int]$p.weight) }
            $k = $rng.Next([Math]::Max(1, $tot))
            foreach ($p in $pool) { $k -= [Math]::Max(1, [int]$p.weight); if ($k -lt 0) { return [string]$p.tid } }
            return [string]$pool[0].tid
          }
          $rollC = { param($pc) return [Math]::Round([double]$pc.connectMin + ([double]$pc.connectMax - [double]$pc.connectMin) * $rng.NextDouble(), 3) }
          $rollA = { param($pc) return [Math]::Round([double]$pc.activeMin + ([double]$pc.activeMax - [double]$pc.activeMin) * $rng.NextDouble()) }
          if ($op -eq 'gulian') {
            $pc = $null; if ($s.zid) { $pc = $props.([string]$s.zid) }
            if ($pc) { $s.ab = & $rollA $pc }
          } elseif (@('ID068', 'ID773', 'ID774') -contains $prop) {
            if ($s.zid) { $s.eid = & $newEq }
          } elseif ($prop -eq 'ID078') {
            $pc = $null; if ($s.zid) { $pc = $props.([string]$s.zid) }
            if ($pc) { $s.cb = & $rollC $pc }
          } else {
            $zid = ''
            $ic = H-CfgRow 'items' $prop
            $dr = @(); if ($ic -and $ic.drops) { $dr = @($ic.drops | Where-Object { $_ -and $props.([string]$_.tid) }) }
            if ($dr.Count -gt 0) {
              $tot = 0; foreach ($p in $dr) { $tot += [Math]::Max(1, [int]$p.weight) }
              $k = $rng.Next([Math]::Max(1, $tot)); $zid = [string]$dr[0].tid
              foreach ($p in $dr) { $k -= [Math]::Max(1, [int]$p.weight); if ($k -lt 0) { $zid = [string]$p.tid; break } }
            } else {
              $all = @($props.PSObject.Properties.Name); $zid = [string]$all[$rng.Next($all.Count)]
            }
            $pc = $props.$zid
            $s.zid = $zid; $s.eid = & $newEq; $s.cb = & $rollC $pc; $s.ab = & $rollA $pc
          }
          $s.lock = $false
          H-Prop $eq 'sw' $sw
          H-BagSet $st.items $prop ((H-BagGet $st.items $prop) - 1)
          H-Save $st
          $resp = '{"success":true,"item":{' + (H-ItemRef $st $prop) + '},"equips":' + (H-Equip $eq) + $tail
          H-Log "zhulian $op eid=$($eq.id) pos=$pos prop=$prop -> zid=$($s.zid) link=$($s.eid) cb=$($s.cb) ab=$($s.ab)"
        }
      }
      if ($type -eq 7 -and $json -match '"oriId"') {
        # 263 (wire 7) rpcPassZhulian {oriId: donor, tarId}: the donor's three seats move to the target, costs one ID181
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $ori = H-EquipFind $st ([string]$rq.oriId); $tar = H-EquipFind $st ([string]$rq.tarId)
        if (-not $ori -or -not $tar -or (H-BagGet $st.items 'ID181') -lt 1) {
          $resp = '{"success":false' + $tail
          H-Log "zhulian pass $($rq.oriId) -> $($rq.tarId) refused"
        } else {
          H-Prop $tar 'sw' (H-EquipSw $ori)
          H-Prop $ori 'sw' @(1..3 | ForEach-Object { [pscustomobject]@{ lock = $false; eid = ''; zid = ''; cb = 0; ab = 0 } })
          H-BagSet $st.items 'ID181' ((H-BagGet $st.items 'ID181') - 1)
          H-Save $st
          $extra = ''
          if ($tar.hid) { $hj = H-HeroAny $st ([string]$tar.hid); if ($hj) { $extra += ',"tarHero":' + $hj } }
          if ($ori.hid) { $hj = H-HeroAny $st ([string]$ori.hid); if ($hj) { $extra += ',"oriHero":' + $hj } }
          $resp = '{"success":true,"tarEquip":' + (H-Equip $tar) + ',"oriEquip":' + (H-Equip $ori) + $extra + ',"item":{' + (H-ItemRef $st 'ID181') + '}' + $tail
          H-Log "zhulian pass $($ori.id) -> $($tar.id)"
        }
      }
      if ($type -eq 35 -and $json -match '"eid"') {
        # 291 (wire 35) rpcTpEquip {eid}: next tp level (max 20), always succeeds; the materials (cfg equipsup,
        # by target level and grade letter) are taken off by the client itself
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $eq = H-EquipFind $st ([string]$rq.eid)
        $fail = ''
        if (-not $eq -or -not $eq.mt) { $fail = 'str_max_level' }
        elseif ((H-EquipTp $eq) -ge 20) { $fail = 'str_max_level' }
        $need = @()
        if (-not $fail) {
          $ec = H-CfgRow 'equips' $eq.tid
          $letter = 'A'; if ($ec -and $ec.grade) { $letter = @('D', 'D', 'C', 'B', 'A')[[Math]::Max(0, [Math]::Min(4, [int]$ec.grade))] }
          $up = H-CfgRow 'equipsup' ([string]((H-EquipTp $eq) + 1))
          if ($up -and $up.$letter) { $need = @($up.$letter) }
          foreach ($n in $need) { if ($n -and $n.tid -and (H-BagGet $st.items $n.tid) -lt [int]$n.num) { $fail = 'str_item_not_enough' } }
        }
        if ($fail) {
          $resp = '{"success":false,"reason":"' + $fail + '"' + $tail
          H-Log "equip tp eid=$($rq.eid) refused: $fail"
        } else {
          foreach ($n in $need) { if ($n -and $n.tid) { H-BagSet $st.items $n.tid ((H-BagGet $st.items $n.tid) - [int]$n.num) } }
          H-Prop $eq 'tp' ((H-EquipTp $eq) + 1)
          H-Save $st
          $extra = ''
          if ($eq.hid) { $hj = H-HeroAny $st ([string]$eq.hid); if ($hj) { $extra = ',"hero":' + $hj + ',"heroes":[' + $hj + ']' } }
          $resp = '{"success":true,"equip":' + (H-Equip $eq) + $extra + $tail
          H-Log "equip tp eid=$($eq.id) -> tp=$($eq.tp)"
        }
      }
      if ($type -eq 61 -and $json -match '"fromId"') {
        # 317 (wire 61) rpcPassEquipTp {fromId: donor, toId}: the target takes the donor's tp level, the donor
        # goes back to 0; the client takes one ID235 itself
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $from = H-EquipFind $st ([string]$rq.fromId); $to = H-EquipFind $st ([string]$rq.toId)
        if (-not $from -or -not $to -or (H-BagGet $st.items 'ID235') -lt 1) {
          $resp = '{"success":false,"reason":"str_item_not_enough"' + $tail
          H-Log "equip tp pass $($rq.fromId) -> $($rq.toId) refused"
        } else {
          H-Prop $to 'tp' (H-EquipTp $from)
          H-Prop $from 'tp' 0
          H-BagSet $st.items 'ID235' ((H-BagGet $st.items 'ID235') - 1)
          H-Save $st
          $hp = @(); foreach ($h in @(@([string]$from.hid, [string]$to.hid) | Where-Object { $_ } | Select-Object -Unique)) { $hj = H-HeroAny $st $h; if ($hj) { $hp += $hj } }
          $resp = '{"success":true,"equips":[' + (H-Equip $from) + ',' + (H-Equip $to) + '],"heroes":[' + ($hp -join ',') + ']' + $tail
          H-Log "equip tp pass $($from.id) -> $($to.id) tp=$($to.tp)"
        }
      }
      if ($type -eq 30 -and $json -match '"fromTid"') {
        # 286 (wire 30) rpcSynthesizeGems {fromTid, toTid, num}: num gems of toTid out of fromTid gems (cfg
        # synthesizeNum per level step) plus coins; the client applies needGems / coinsCost itself
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $from = [string]$rq.fromTid; $to = [string]$rq.toTid; $num = [Math]::Max(1, [int]$rq.num)
        $gc = H-Big 'gems' 'gems'
        $chain = @(); $cur = $to; $ok = $false
        for ($i = 0; $i -lt 12 -and $gc -and $cur; $i++) {
          $r = $gc.$cur; if (-not $r) { break }
          $chain += $r
          if ([string]$r.synthesizeTid -eq $from) { $ok = $true; break }
          $cur = [string]$r.synthesizeTid
        }
        $gNeed = 1; $cNeed = 0
        if ($ok) {
          foreach ($r in $chain) { $gNeed = $gNeed * [Math]::Max(1, [int]$r.synthesizeNum) }
          for ($i = $chain.Count - 1; $i -ge 0; $i--) { $cNeed = [int64]$chain[$i].coinCost + [Math]::Max(1, [int]$chain[$i].synthesizeNum) * $cNeed }
        }
        $gNeed = $gNeed * $num; $cNeed = $cNeed * $num
        if (-not $ok -or (H-BagGet $st.gems $from) -lt $gNeed -or [int64]$st.coins -lt $cNeed) {
          $resp = '{"success":false,"reason":"str_item_not_enough"' + $tail
          H-Log "gem synth $from -> $to x$num refused (need $gNeed gems, $cNeed coins)"
        } else {
          H-BagSet $st.gems $from ((H-BagGet $st.gems $from) - $gNeed)
          H-BagSet $st.gems $to ((H-BagGet $st.gems $to) + $num)
          $st.coins = [int64]1000000000
          H-Save $st
          $resp = '{"success":true,"coinsCost":' + $cNeed + ',"needGems":' + $gNeed + $tail
          H-Log "gem synth $from x$gNeed -> $to x$num coins=$cNeed"
        }
      }
      if ($type -eq 31 -and $json -match '"index"') {
        # 287 (wire 31) rpcUnlockEquipGemsSlot {id, index (1-based)}: cfg unlockConfig cost, applied by the client
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $eq = H-EquipFind $st ([string]$rq.id); $idx = [int]$rq.index
        $uc = $null; $ul = H-CfgRow 'gems' 'unlockConfig'; if ($ul -and $idx -ge 1 -and $idx -le @($ul).Count) { $uc = @($ul)[$idx - 1] }
        $fail = ''
        if (-not $eq -or $idx -lt 1 -or $idx -gt 3) { $fail = 'str_max_level' }
        elseif ($uc -and [int64]$st.coins -lt [int64]$uc.coinCost) { $fail = 'str_coins_not_enough' }
        elseif ($uc -and $uc.itemTid -and (H-BagGet $st.items $uc.itemTid) -lt [int]$uc.itemNum) { $fail = 'str_item_not_enough' }
        if ($fail) {
          $resp = '{"success":false,"reason":"' + $fail + '"' + $tail
          H-Log "gem slot unlock id=$($rq.id) index=$idx refused: $fail"
        } else {
          $gm = H-EquipGm $eq; $gm[$idx - 1].u = $true
          H-Prop $eq 'gm' $gm
          $extra = ''
          if ($uc) {
            if ([int64]$uc.coinCost -gt 0) { $st.coins = [int64]1000000000; $extra += ',"coinCost":0' }
            if ($uc.itemTid) { H-BagSet $st.items $uc.itemTid ((H-BagGet $st.items $uc.itemTid) - [int]$uc.itemNum); $extra += ',"itemCost":' + [int]$uc.itemNum }
          }
          H-Save $st
          $resp = '{"success":true' + $extra + ',"equip":' + (H-Equip $eq) + $tail
          H-Log "gem slot unlock eid=$($eq.id) index=$idx"
        }
      }
      if (($type -eq 32 -or $type -eq 33) -and $json -match '"index"' -and $json -match '"tid"') {
        # 288 (wire 32) rpcMountGems {id, index, tid, gid} / 289 (wire 33) rpcUnmountGems {id, index, tid}: the
        # client moves the gem between the bag and the slot itself
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $eq = H-EquipFind $st ([string]$rq.id); $idx = [int]$rq.index; $gt = [string]$rq.tid
        $fail = ''
        if (-not $eq -or $idx -lt 1 -or $idx -gt 3) { $fail = 'str_max_level' }
        elseif ($type -eq 32 -and (H-BagGet $st.gems $gt) -lt 1) { $fail = 'str_item_not_enough' }
        if ($fail) {
          $resp = '{"success":false,"reason":"' + $fail + '"' + $tail
          H-Log "gem type=$type id=$($rq.id) index=$idx tid=$gt refused: $fail"
        } else {
          $gm = H-EquipGm $eq
          if ($type -eq 32) {
            if ($gm[$idx - 1].t) { H-BagSet $st.gems $gm[$idx - 1].t ((H-BagGet $st.gems $gm[$idx - 1].t) + 1) }
            $gm[$idx - 1].t = $gt; $gm[$idx - 1].u = $true
            H-BagSet $st.gems $gt ((H-BagGet $st.gems $gt) - 1)
          } else {
            if ($gm[$idx - 1].t) { H-BagSet $st.gems $gm[$idx - 1].t ((H-BagGet $st.gems $gm[$idx - 1].t) + 1) }
            $gm[$idx - 1].t = ''
          }
          H-Prop $eq 'gm' $gm
          H-Save $st
          $extra = ''
          if ($eq.hid) { $hj = H-HeroAny $st ([string]$eq.hid); if ($hj) { $extra = ',"heroes":[' + $hj + ']' } }
          $resp = '{"success":true,"equip":' + (H-Equip $eq) + $extra + $tail
          H-Log "gem $(if ($type -eq 32) { 'mount' } else { 'unmount' }) eid=$($eq.id) index=$idx tid=$gt"
        }
      }
      if (($type -eq 128 -and $json -match '"newGem"') -or ($type -eq 129 -and $json -match '"currentTid"')) {
        # 384 (wire 128) rpcSynthesizeDoubleGems {mainTid, secondTid, newGem, needItemTid, num} / 385 (wire 129)
        # rpcDecomposeDoubleGems {currentTid}: the client moves the gems itself, the reply carries the cost item
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $dg = H-Big 'doublegems' 'doublegems'
        $gt = [string]$rq.newGem; if ($type -eq 129) { $gt = [string]$rq.currentTid }
        $row = $null; if ($dg -and $gt) { $row = $dg.$gt }
        $it = ''; $n = 0
        if ($row) { $it = [string]$row.needTid; if ($type -eq 128) { $n = [int]$row.synthesizeNum } else { $n = [int]$row.decomposeNum } }
        $fail = ''
        if (-not $row) { $fail = 'str_max_level' }
        elseif ($it -and (H-BagGet $st.items $it) -lt $n) { $fail = 'str_item_not_enough' }
        elseif ($type -eq 128 -and ((H-BagGet $st.gems $row.mainGem) -lt 1 -or (H-BagGet $st.gems $row.secondGem) -lt 1)) { $fail = 'str_item_not_enough' }
        elseif ($type -eq 129 -and (H-BagGet $st.gems $gt) -lt 1) { $fail = 'str_item_not_enough' }
        if ($fail) {
          $resp = '{"success":false,"reason":"' + $fail + '"' + $tail
          H-Log "double gem type=$type tid=$gt refused: $fail"
        } else {
          $sign = 1; if ($type -eq 129) { $sign = -1 }
          H-BagSet $st.gems $row.mainGem ((H-BagGet $st.gems $row.mainGem) - $sign)
          H-BagSet $st.gems $row.secondGem ((H-BagGet $st.gems $row.secondGem) - $sign)
          H-BagSet $st.gems $gt ((H-BagGet $st.gems $gt) + $sign)
          $itJ = ''
          if ($it) { $left = H-BagSpend $st.items $it $n; $itJ = ',"item":{"tid":"' + $it + '","count":' + $left + '}' }
          H-Save $st
          $resp = '{"success":true' + $itJ + $tail
          H-Log "double gem $(if ($type -eq 128) { 'synth' } else { 'split' }) $gt"
        }
      }
      # ---------------- skills: tp (jinjie) and wash (xilian) ----------------
      if (($type -eq 154 -or $type -eq 155) -and $json -match '"sid"') {
        # 410 (wire 154) rpcTpSkill {sid, hid} / 411 (wire 155) rpcWashSkill {sid, itemTid, hid}. Bag / worn
        # skills keep tp and fa (free attribute {type, num}) on the save's skill; a hero's innate skill
        # (id SK<hero tid>) keeps them in the ttp / tfa bags.
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $sid = [string]$rq.sid
        $sk = $null; foreach ($x in @($st.skills)) { if ($x -and [string]$x.id -eq $sid) { $sk = $x } }
        $inn = ''; $stid = ''; $tp = 0; $fa = $null
        if ($sk) {
          $stid = [string]$sk.tid; if (H-Has $sk 'tp') { $tp = [int]$sk.tp }; if (H-Has $sk 'fa') { $fa = $sk.fa }
        } elseif ($sid -like 'SK*') {
          $inn = $sid.Substring(2); $stid = H-InnateTid $inn
          $v = H-BagObj $st 'ttp' $inn; if ($v) { $tp = [int]$v }
          $fa = H-BagObj $st 'tfa' $inn
        }
        $fail = ''; $itemsJ = @(); $useJ = ''
        if (-not $stid) { $fail = 'str_can_not_tp' }
        elseif ($type -eq 154) {
          $max = @{ D = 0; C = 10; B = 30; A = $script:skillTpCap }[$stid.Substring(1, 1)]; if ($inn) { $max = $script:skillTpCap }
          $c = H-CfgRow 'skillTpLevel' ('SJ' + $tp)
          if ($tp -ge [int]$max -or -not $c) { $fail = 'str_max_level' }
          else {
            $need = @()
            if ($c.normal -and $c.normal.tid) { $need += $c.normal }
            foreach ($b in @($c.breach)) { if ($b -and $b.tid) { $need += $b } }
            $sc = H-CfgRow 'skills' $stid
            if ($sc -and $sc.benefit) { $k = @($sc.benefit.PSObject.Properties.Name)[0]; if ($k -and $c.$k -and $c.$k.tid) { $need += $c.$k } }
            foreach ($n in $need) { if ((H-BagGet $st.items $n.tid) -lt [int]$n.num) { $fail = 'str_item_not_enough' } }
            if (-not $fail) {
              foreach ($n in $need) { H-BagSet $st.items $n.tid ((H-BagGet $st.items $n.tid) - [int]$n.num); $itemsJ += '{"tid":"' + $n.tid + '","num":' + [int]$n.num + '}' }
              $ntp = $tp + 1
              $c1 = H-CfgRow 'skillTpLevel' ('SJ' + $ntp)
              $g0 = [int]$c.grade; $g1 = $g0; if ($c1) { $g1 = [int]$c1.grade }
              if ($ntp -ge 10 -and -not $fa) { $fa = H-FreeAttr $g1 '' }
              elseif ($fa -and $g1 -ne $g0) {
                $f0 = H-CfgRow 'skillFreeAttr' ([string]$g0); $f1 = H-CfgRow 'skillFreeAttr' ([string]$g1)
                if ($f0 -and $f1 -and $f0.([string]$fa.type) -and $f1.([string]$fa.type)) { $fa = [pscustomobject]@{ type = [string]$fa.type; num = [int]([double]$fa.num + [double]$f1.([string]$fa.type).minNum - [double]$f0.([string]$fa.type).minNum) } }
              }
              $tp = $ntp
            }
          }
        } else {
          $it = [string]$rq.itemTid
          $c = H-CfgRow 'skillTpLevel' ('SJ' + $tp)
          if (-not $fa -or -not $c) { $fail = 'str_can_not_tp' }
          elseif (-not $it -or (H-BagGet $st.items $it) -lt 1) { $fail = 'str_item_not_enough' }
          else {
            $keep = ''; if ($it -eq 'ID980') { $keep = [string]$fa.type }
            $fa = H-FreeAttr ([int]$c.grade) $keep
            H-BagSet $st.items $it ((H-BagGet $st.items $it) - 1)
            $left = H-BagGet $st.items $it
            $useJ = ',"useItem":' + $(if ($left -gt 0) { '{"tid":"' + $it + '","count":' + $left + '}' } else { 'null' })
          }
        }
        if ($fail) {
          $resp = '{"success":false,"reason":"' + $fail + '"' + $tail
          H-Log "skill type=$type sid=$sid refused: $fail (tp=$tp)"
        } else {
          $extra = ''
          if ($inn) {
            H-BagPut $st 'ttp' $inn $tp
            if ($fa) { H-BagPut $st 'tfa' $inn $fa }
            H-Save $st
            $hj = H-HeroAny $st $inn; if ($hj) { $extra = ',"hero":' + $hj + ',"heroes":[' + $hj + ']' }
          } else {
            H-Prop $sk 'tp' $tp
            if ($fa) { H-Prop $sk 'fa' $fa }
            H-Save $st
            $extra = ',"skill":' + (H-SkillJ $sk)
            if ((H-Has $sk 'hid') -and $sk.hid) { $hj = H-HeroAny $st ([string]$sk.hid); if ($hj) { $extra += ',"hero":' + $hj + ',"heroes":[' + $hj + ']' } }
          }
          $resp = '{"success":true,"itemConfig":[' + ($itemsJ -join ',') + ']' + $useJ + $extra + $tail
          H-Log "skill $(if ($type -eq 154) { 'tp' } else { 'wash' }) sid=$sid tid=$stid -> tp=$tp fa=$(if ($fa) { "$($fa.type):$($fa.num)" })"
        }
      }
      if ($type -eq 319 -and $json -match '"eid"') {
        # rpcHeroineWearEquip {hid, eid, index}: put a heroine equip into one of the three slots
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $hid = [string]$rq.hid; $eid = [string]$rq.eid; $idx = 0
        if ($null -ne $rq.index) { $idx = [int]$rq.index }
        $own = $null; if ($hid) { $own = H-BagObj $st 'xn' $hid }
        $the = $null
        if (H-Has $st 'xneq') { foreach ($e in @($st.xneq)) { if ($e -and [string]$e.id -eq $eid) { $the = $e } } }
        if (-not $own -or -not $the -or $idx -lt 0 -or $idx -gt 2) {
          $resp = '{"success":false,"reason":"str_floating_43"' + $tail
          H-Log "heroine wear $eid on $hid slot $idx refused"
        } else {
          # a piece already in that slot must be taken off, and the client only learns about it from
          # "oldEquip" (cl_src.lua 176255 updateHeroineEquip) - without it the inventory kept showing
          # the replaced piece as still worn
          $old = $null
          foreach ($e in @($st.xneq)) {
            if (-not $e) { continue }
            if ([string]$e.id -eq [string]$the.id) { continue }
            if ([string]$e.hid -eq $hid -and (H-Has $e 'slot') -and [int]$e.slot -eq $idx) { $old = $e }
          }
          if ($old) {
            $old | Add-Member -NotePropertyName hid -NotePropertyValue '' -Force
            $old | Add-Member -NotePropertyName slot -NotePropertyValue -1 -Force
          }
          $the | Add-Member -NotePropertyName hid -NotePropertyValue $hid -Force
          $the | Add-Member -NotePropertyName slot -NotePropertyValue $idx -Force
          H-Save $st
          $oe = ''
          if ($old) { $oe = ',"oldEquip":' + (H-XeJ $old) }
          $resp = '{"success":true,"equip":' + (H-XeJ $the) + $oe + ',"heroine":' + (H-HeroineJ $st $hid) + $tail
          H-Log ("heroine wear $eid -> $hid slot $idx" + $(if ($old) { " (took off " + [string]$old.tid + ")" } else { '' }))
        }
      }
      if ($type -eq 320 -and $json -match '"index"') {
        # rpcHeroineTakeOffEquip {hid, index}
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $hid = [string]$rq.hid; $idx = 0
        if ($null -ne $rq.index) { $idx = [int]$rq.index }
        $the = $null
        if (H-Has $st 'xneq') { foreach ($e in @($st.xneq)) { if ($e -and [string]$e.hid -eq $hid -and (H-Has $e 'slot') -and [int]$e.slot -eq $idx) { $the = $e } } }
        if (-not $the) {
          $resp = '{"success":false,"reason":"str_floating_43"' + $tail
          $wornInfo = ''
          if (H-Has $st 'xneq') { foreach ($e in @($st.xneq)) { if ($e -and [string]$e.hid -eq $hid) { $wornInfo += (" " + [string]$e.id + "=" + [string]$e.tid + "@" + [string]$e.slot) } } }
          H-Log ("heroine takeoff $hid slot $idx refused: empty; worn by $hid =[" + $wornInfo + "]")
        } else {
          $the | Add-Member -NotePropertyName hid -NotePropertyValue '' -Force
          $the | Add-Member -NotePropertyName slot -NotePropertyValue -1 -Force
          H-Save $st
          $resp = '{"success":true,"equip":' + (H-XeJ $the) + ',"heroine":' + (H-HeroineJ $st $hid) + $tail
          H-Log "heroine takeoff $hid slot $idx -> $($the.tid)"
        }
      }
      if ($type -eq 324 -and $json -match '"index"') {
        # rpcSummitHeroineTakeOffEquip {hid, index} (cl_src.lua 176643): the heroine equipment page
        # inside the summit/duel line-up screens. It writes the SAME shared md.heroineEquips map and
        # md.summit.heroines[tid], so it takes the piece off the same save record; without a handler
        # here the "take off" button on that page did nothing at all.
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $hid = [string]$rq.hid; $idx = 0
        if ($null -ne $rq.index) { $idx = [int]$rq.index }
        $the = $null
        if (H-Has $st 'xneq') { foreach ($e in @($st.xneq)) { if ($e -and [string]$e.hid -eq $hid -and (H-Has $e 'slot') -and [int]$e.slot -eq $idx) { $the = $e } } }
        if (-not $the) {
          $resp = '{"success":false,"reason":"str_floating_43"' + $tail
          H-Log "summit heroine takeoff $hid slot $idx refused: empty"
        } else {
          $the | Add-Member -NotePropertyName hid -NotePropertyValue '' -Force
          $the | Add-Member -NotePropertyName slot -NotePropertyValue -1 -Force
          H-Save $st
          $resp = '{"success":true,"equip":' + (H-XeJ $the) + ',"heroine":' + (H-HeroineJ $st $hid) + $tail
          H-Log "summit heroine takeoff $hid slot $idx -> $($the.tid)"
        }
      }
      if ($type -eq 323 -and $json -match '"eid"') {
        # rpcSummitHeroineWearEquip {hid, eid, index}: same store as 319, summit-shaped reply
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $hid = [string]$rq.hid; $eid = [string]$rq.eid; $idx = 0
        if ($null -ne $rq.index) { $idx = [int]$rq.index }
        $own = $null; if ($hid) { $own = H-BagObj $st 'xn' $hid }
        $the = $null
        if (H-Has $st 'xneq') { foreach ($e in @($st.xneq)) { if ($e -and [string]$e.id -eq $eid) { $the = $e } } }
        if (-not $own -or -not $the -or $idx -lt 0 -or $idx -gt 2) {
          $resp = '{"success":false,"reason":"str_floating_43"' + $tail
          H-Log "summit heroine wear $eid on $hid slot $idx refused"
        } else {
          $old = $null
          foreach ($e in @($st.xneq)) {
            if (-not $e) { continue }
            if ([string]$e.id -eq [string]$the.id) { continue }
            if ([string]$e.hid -eq $hid -and (H-Has $e 'slot') -and [int]$e.slot -eq $idx) { $old = $e }
          }
          if ($old) {
            $old | Add-Member -NotePropertyName hid -NotePropertyValue '' -Force
            $old | Add-Member -NotePropertyName slot -NotePropertyValue -1 -Force
          }
          $the | Add-Member -NotePropertyName hid -NotePropertyValue $hid -Force
          $the | Add-Member -NotePropertyName slot -NotePropertyValue $idx -Force
          H-Save $st
          $oe = ''
          if ($old) { $oe = ',"oldEquip":' + (H-XeJ $old) }
          $resp = '{"success":true,"equip":' + (H-XeJ $the) + $oe + ',"heroine":' + (H-HeroineJ $st $hid) + $tail
          H-Log "summit heroine wear $eid -> $hid slot $idx"
        }
      }
      if ($type -eq 321 -and $json -match '"way"') {
        # rpcHeroineLevelUp {hid, way: talk|care|gift, times}: the heroine level-up actions.
        # cfg.heroineLevelup.ways gives, per action, the exp gained and the item spent per use:
        #   talk  -> ID237 (flower) x1   care -> ID237 x3   gift -> ID238 (tianxiang lu) x1
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $hid = [string]$rq.hid; $way = [string]$rq.way
        $tn = 1; if ($rq.times) { $tn = [int]$rq.times }; if ($tn -lt 1) { $tn = 1 }
        $own = $null; if ($hid) { $own = H-BagObj $st 'xn' $hid }
        $ws = $null
        try { $wl = H-CfgRow 'heroineLevelup' 'ways'; if ($wl -and $way) { $ws = $wl.$way } } catch {}
        if (-not $own) {
          $resp = '{"success":false,"reason":"str_floating_43"' + $tail
          H-Log "heroine levelup $hid $way refused: not owned"
        } elseif (-not $ws) {
          $resp = '{"success":false,"reason":"str_floating_43"' + $tail
          H-Log "heroine levelup $hid way=$way refused: unknown way"
        } else {
          $it = [string]$ws.item; $per = [int]$ws.num; $gain = [int64]$ws.exp
          $need = $per * $tn
          # daily limit per action: ways.times (talk 2 / care 1 / gift 0 = unlimited). The panel shows
          # times - levelUpCounter[way], so both the counter and the enforcement live here.
          $luc = H-XnLuc $st $hid
          $lim = 0; if (H-Has $ws 'times') { $lim = [int]$ws.times }
          $usedW = 0; if (H-Has $luc $way) { $usedW = [int]$luc.$way }
          if ($lim -gt 0 -and ($usedW + $tn) -gt $lim) {
            $resp = '{"success":false,"reason":"str_heroine_way_use_up"' + $tail
            H-Log "heroine levelup $hid $way refused: daily limit $lim (used $usedW + $tn)"
          } elseif ($it -and (H-BagGet $st.items $it) -lt $need) {
            $resp = '{"success":false,"reason":"str_item_not_enough"' + $tail
            H-Log "heroine levelup $hid $way refused: need $it x$need have $(H-BagGet $st.items $it)"
          } else {
            if ($it) { H-BagSet $st.items $it ((H-BagGet $st.items $it) - $need) }
            $oldLv = 1; if (H-Has $own 'level') { $oldLv = [int]$own.level }
            $oldExp = [int64]0; if (H-Has $own 'exp') { $oldExp = [int64]$own.exp }
            $tbl = $null; try { $tbl = H-CfgRow 'heroineLevelup' 'exp' } catch {}
            $arr = @(); if ($tbl) { $arr = @($tbl) }
            # exp is stored as progress INSIDE the current level, so rebuild the absolute total first:
            #   absolute = (everything spent on levels 1..lv-1) + current progress
            $abs = $oldExp
            for ($q = 1; $q -lt $oldLv -and $q -lt $arr.Count; $q++) { $abs = $abs + [int64]$arr[$q] }
            $abs = $abs + ($gain * $tn)
            $newLv = 1; $rem = $abs
            while ($newLv -lt $arr.Count -and $rem -ge [int64]$arr[$newLv]) { $rem = $rem - [int64]$arr[$newLv]; $newLv++ }
            $own | Add-Member -NotePropertyName level -NotePropertyValue $newLv -Force
            $own | Add-Member -NotePropertyName exp -NotePropertyValue ([int64]$rem) -Force
            $luc | Add-Member -NotePropertyName $way -NotePropertyValue ($usedW + $tn) -Force
            H-Save $st
            $ui = @(); if ($it) { $ui += ('{"tid":"' + $it + '","count":' + (H-BagGet $st.items $it) + '}') }
            # the client's rpcHeroineLevelUp callback subtracts A0_4.items (id + num) from the bag and
            # only then refreshes; "usedItems" stays for the older display path
            $ij = @(); if ($it) { $ij += ('{"id":"' + $it + '","num":' + $need + '}') }
            $resp = '{"success":true,"heroine":' + (H-HeroineJ $st $hid) + ',"items":[' + ($ij -join ',') + '],"usedItems":[' + ($ui -join ',') + ']' + $tail
            H-Log "heroine levelup $hid $way x$tn -> lv $oldLv=>$newLv exp=$($own.exp)"
          }
        }
      }
      if ($type -eq 322 -and $json -match '"hid"') {
        # rpcHeroineTp {hid}: heroine tp ("jin jie"). cfg.heroines[tid].bonusTp is one row per tp
        # stage: {bonus, level, grade, value, items:[{id, num}]}. The stage needs the heroine to be
        # at that level and eats that row's items; tpLevel counts finished stages.
        # Client reply fields (cl_src.lua 176454-176528): items[] to subtract from the bag,
        # heroine{} to refresh the panel.
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $hid = [string]$rq.hid
        $own = $null; if ($hid) { $own = H-BagObj $st 'xn' $hid }
        $hc = $null; if ($hid) { try { $hc = H-CfgRow 'heroines' $hid } catch {} }
        if (-not $own -or -not $hc) {
          $resp = '{"success":false,"reason":"str_floating_43"' + $tail
          H-Log "heroine tp $hid refused: not owned"
        } else {
          $tpNow = 0; if (H-Has $own 'tpLevel') { $tpNow = [int]$own.tpLevel }
          $rows = @(); if (H-Has $hc 'bonusTp') { $rows = @($hc.bonusTp) }
          $lvNow = 1; if (H-Has $own 'level') { $lvNow = [int]$own.level }
          if ($tpNow -ge $rows.Count) {
            $resp = '{"success":false,"reason":"str_heroine_tp_max"' + $tail
            H-Log "heroine tp $hid refused: already max ($tpNow/$($rows.Count))"
          } else {
            $row = $rows[$tpNow]
            $needLv = 1; if ($row -and (H-Has $row 'level')) { $needLv = [int]$row.level }
            $cost = @()
            if ($row -and (H-Has $row 'items')) { foreach ($it in @($row.items)) { if ($it) { $cost += @{ tid = [string]$it.id; num = [int]$it.num } } } }
            $fail = ''
            if ($lvNow -lt $needLv) { $fail = 'str_heroine_need_level' }
            if (-not $fail) { foreach ($c in $cost) { if ((H-BagGet $st.items $c.tid) -lt $c.num) { $fail = 'str_item_not_enough' } } }
            if ($fail) {
              $resp = '{"success":false,"reason":"' + $fail + '"' + $tail
              H-Log "heroine tp $hid refused: $fail (lv $lvNow/$needLv)"
            } else {
              $ui = @()
              foreach ($c in $cost) {
                $left = (H-BagGet $st.items $c.tid) - $c.num
                H-BagSet $st.items $c.tid $left
                $ui += ('{"id":"' + $c.tid + '","num":' + $c.num + '}')
              }
              $own | Add-Member -NotePropertyName tpLevel -NotePropertyValue ($tpNow + 1) -Force
              H-Save $st
              $resp = '{"success":true,"items":[' + ($ui -join ',') + '],"heroine":' + (H-HeroineJ $st $hid) + $tail
              H-Log "heroine tp $hid stage $tpNow -> $($tpNow + 1) cost=$($cost.Count) kinds"
            }
          }
        }
      }
      if ($type -eq 347 -and $json -match '"hid"') {
        # rpcSynchronizeTour {hid}: re-read the tour state. The countdown on the tour screen calls
        # this when it reaches zero, and then swaps to the "collect" layout on its own.
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $resp = '{"success":true,"heroineTour":' + (H-TourJ $st) + $tail
        H-Log "tour sync -> $(H-TourJ $st)"
      }
      if ($type -eq 348 -and $json -match '"site"') {
        # rpcBeginTour {hid, tour_type, site}: send one heroine out for cfg.heroinesTour.sites[site]
        # .timing seconds. One tour at a time, daily_limit tours per day.
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $hid = [string]$rq.hid; $site = [string]$rq.site; $tt = 0
        if ($null -ne $rq.tour_type) { $tt = [int]$rq.tour_type }
        $own = $null; if ($hid) { $own = H-BagObj $st 'xn' $hid }
        $sites = $null; try { $sites = H-CfgRow 'heroinesTour' 'sites' } catch {}
        $sc = $null
        if ($sites -and $site -and (H-Has $sites $site)) { $sc = $sites.$site }
        $t = H-TourState $st
        $today = H-TourDay
        $used = $t.used; if ($t.day -ne $today) { $used = 0 }
        $lim = H-TourNum 'heroinesTour' 'daily_limit' 10
        if (-not $own) {
          $resp = '{"success":false,"reason":"str_floating_43"' + $tail
          H-Log "tour begin $hid refused: not owned"
        } elseif (-not $sc) {
          $resp = '{"success":false,"reason":"str_floating_43"' + $tail
          H-Log "tour begin refused: unknown site [$site]"
        } elseif ($t.hid -ne '' -and $t.end -gt $now) {
          $resp = '{"success":false,"reason":"str_floating_43"' + $tail
          H-Log "tour begin $hid refused: $($t.hid) is still out"
        } elseif ($used -ge $lim) {
          $resp = '{"success":false,"reason":"str_over_limit"' + $tail
          H-Log "tour begin $hid refused: daily limit $used/$lim"
        } else {
          $timing = 60; if (H-Has $sc 'timing') { $timing = [int]$sc.timing }
          $nt = [pscustomobject]@{ site = $site; hid = $hid; type = $tt; end = ([int64]$now + $timing); day = $today; used = ($used + 1) }
          $st | Add-Member -NotePropertyName xtour -NotePropertyValue $nt -Force
          H-Save $st
          $resp = '{"success":true,"heroineTour":' + (H-TourJ $st) + $tail
          H-Log "tour begin $hid at $site type $tt for ${timing}s ($($used + 1)/$lim today)"
        }
      }
      if ($type -eq 349 -and $json -match '"useItem"') {
        # rpcAccelerateTour {useItem}: cut cfg.heroinesTour.accelerate_time seconds off the clock
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $t = H-TourState $st
        if ($t.hid -eq '' -or $t.end -le $now) {
          $resp = '{"success":false,"reason":"str_floating_43"' + $tail
          H-Log "tour accelerate refused: nothing touring"
        } else {
          $acc = H-TourNum 'heroinesTour' 'accelerate_time' 60
          $ne = [int64]$t.end - $acc
          if ($ne -lt [int64]$now) { $ne = [int64]$now }
          $st.xtour | Add-Member -NotePropertyName end -NotePropertyValue $ne -Force
          H-Save $st
          $resp = '{"success":true,"heroineTour":' + (H-TourJ $st) + $tail
          H-Log "tour accelerate -${acc}s by $($t.hid)"
        }
      }
      if ($type -eq 353 -and $json -match '"hid"') {
        # rpcCollectTourDrops {hid}: a finished tour pays cfg.heroinesTour.sites[site].drops
        # (drop_min..drop_max rolls, weighted) and adds exp_bonus to the heroine's tour exp.
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $hid = [string]$rq.hid
        $t = H-TourState $st
        if (-not $hid) { $hid = $t.hid }
        $sites = $null; try { $sites = H-CfgRow 'heroinesTour' 'sites' } catch {}
        $sc = $null
        if ($sites -and $t.site -and (H-Has $sites $t.site)) { $sc = $sites.($t.site) }
        if ($t.hid -eq '' -or $t.hid -ne $hid) {
          $resp = '{"success":false,"reason":"str_floating_43"' + $tail
          H-Log "tour collect $hid refused: not touring"
        } elseif ($t.end -gt $now) {
          $resp = '{"success":false,"reason":"str_floating_43"' + $tail
          H-Log "tour collect $hid refused: still out ($([int64]$t.end - $now)s left)"
        } elseif (-not $sc) {
          $resp = '{"success":false,"reason":"str_floating_43"' + $tail
          H-Log "tour collect $hid refused: site [$($t.site)] gone"
        } else {
          $got = @{}
          $dmin = 3; if (H-Has $sc 'drop_min') { $dmin = [int]$sc.drop_min }
          $dmax = 5; if (H-Has $sc 'drop_max') { $dmax = [int]$sc.drop_max }
          $rows = @()
          if (H-Has $sc 'drops') { $rows = @($sc.drops | Where-Object { $_ }) }
          if ($dmax -lt $dmin) { $dmax = $dmin }
          $rolls = $rng.Next($dmin, $dmax + 1)
          if ($rows.Count -gt 0) {
            for ($ri = 0; $ri -lt $rolls; $ri++) {
              $wt = 0
              foreach ($row in $rows) {
                if ($t.type -eq 1) { if (H-Has $row 'expert_weight') { $wt += [int]$row.expert_weight } else { $wt += 1 } }
                else { if (H-Has $row 'normal_weight') { $wt += [int]$row.normal_weight } else { $wt += 1 } }
              }
              if ($wt -le 0) { continue }
              $dr = $rng.Next($wt)
              $pick = $rows[0]
              foreach ($row in $rows) {
                if ($t.type -eq 1) { if (H-Has $row 'expert_weight') { $dr -= [int]$row.expert_weight } else { $dr -= 1 } }
                else { if (H-Has $row 'normal_weight') { $dr -= [int]$row.normal_weight } else { $dr -= 1 } }
                if ($dr -lt 0) { $pick = $row; break }
              }
              if (-not $pick -or -not $pick.tid) { continue }
              $pn = 1; if (H-Has $pick 'num') { $pn = [int]$pick.num }
              $ptid = [string]$pick.tid
              if ($got.ContainsKey($ptid)) { $got[$ptid] = [int]$got[$ptid] + $pn } else { $got[$ptid] = $pn }
            }
          }
          $dropsJ = @()
          foreach ($gk in @($got.Keys)) {
            $gn = [int]$got[$gk]
            H-BagSet $st.items $gk ((H-BagGet $st.items $gk) + $gn)
            $dropsJ += ('{"item":{"tid":"' + $gk + '","count":' + $gn + '}}')
          }
          # tour exp for the heroine (capped by cfg.heroinesTour.heroines[hid].max_exp)
          $add = 0; if (H-Has $sc 'exp_bonus') { $add = [int]$sc.exp_bonus }
          $capT = 4000
          $hcfg = $null; try { $hcfg = H-CfgRow 'heroinesTour' 'heroines' } catch {}
          if ($hcfg -and (H-Has $hcfg $hid) -and (H-Has $hcfg.$hid 'max_exp')) { $capT = [int]$hcfg.$hid.max_exp }
          $curExp = H-TourExp $st $hid
          $newExp = $curExp + $add; if ($newExp -gt $capT) { $newExp = $capT }
          if (-not (H-Has $st 'xtourxp')) { $st | Add-Member -NotePropertyName xtourxp -NotePropertyValue ([pscustomobject]@{}) -Force }
          $st.xtourxp | Add-Member -NotePropertyName $hid -NotePropertyValue $newExp -Force
          $st.xtour | Add-Member -NotePropertyName hid -NotePropertyValue '' -Force
          $st.xtour | Add-Member -NotePropertyName end -NotePropertyValue ([int64]0) -Force
          H-Save $st
          $resp = '{"success":true,"drops":[' + ($dropsJ -join ',') + '],"heroine":' + (H-HeroineJ $st $hid) + ',"heroineTour":' + (H-TourJ $st) + $tail
          H-Log "tour collect $hid at $($t.site) -> $($got.Count) kinds, exp +$add = $newExp/$capT"
        }
      }
      if ($type -eq 354 -and $json -match '"id"') {
        # rpcHeroineEquipLevelup {id}: strengthen one heroine equip instance. The exp table
        # cfg.heroineEquipsLevelup.equipsLevelup lists the exp needed to go from level N to N+1
        # (1-based), so one press feeds exactly the next level's worth (the client plays a
        # level-up effect and compares the level before/after). Reply fields the client reads:
        # need_coins (it subtracts that from chief.coins), equip{} -> updateHeroineEquip,
        # heroine{} -> the worn three slots get refreshed.
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $xid = [string]$rq.id
        $xe = $null
        if (H-Has $st 'xneq') { foreach ($e in @($st.xneq)) { if ($e -and [string]$e.id -eq $xid) { $xe = $e } } }
        if (-not $xe) {
          $resp = '{"success":false,"reason":"str_floating_43"' + $tail
          H-Log "heroine equip levelup $xid refused: not owned"
        } else {
          $et = $null; try { $et = H-CfgRow 'heroineEquipsLevelup' 'equipsLevelup' } catch {}
          $exps = @(); if ($et) { $exps = @($et) }
          $lv = 1; if (H-Has $xe 'level') { $lv = [int]$xe.level }
          $ex = [int64]0; if (H-Has $xe 'exp') { $ex = [int64]$xe.exp }
          if ($exps.Count -eq 0 -or $lv -ge $exps.Count) {
            $resp = '{"success":false,"reason":"str_max_level"' + $tail
            H-Log "heroine equip levelup $xid refused: max level $lv"
          } else {
            $ex = $ex + [int64]$exps[$lv]
            while ($lv -lt $exps.Count -and $ex -ge [int64]$exps[$lv]) { $ex = $ex - [int64]$exps[$lv]; $lv++ }
            $xe | Add-Member -NotePropertyName level -NotePropertyValue $lv -Force
            $xe | Add-Member -NotePropertyName exp -NotePropertyValue $ex -Force
            $cost = [int64](20000 * $lv)
            $coins = [int64]0; if (H-Has $st 'coins') { $coins = [int64]$st.coins }
            if ($coins -ge $cost) { $st | Add-Member -NotePropertyName coins -NotePropertyValue ($coins - $cost) -Force }
            H-Save $st
            $hid = ''
            if ((H-Has $xe 'hid') -and $xe.hid) { $hid = [string]$xe.hid }
            $hn = '"heroine":null'
            if ($hid) { $hn = '"heroine":' + (H-HeroineJ $st $hid) }
            $resp = '{"success":true,"need_coins":' + $cost + ',"equip":' + (H-XeJ $xe) + ',' + $hn + $tail
            H-Log "heroine equip levelup $xid -> lv $lv exp=$ex cost=$cost"
          }
        }
      }
      if ($type -eq 356 -and $json -match '"id"') {
        # rpcHeroineEquipLevelupOnceForAll {id}: repeat 354 until the equip hits the level cap.
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $xid = [string]$rq.id
        $xe = $null
        if (H-Has $st 'xneq') { foreach ($e in @($st.xneq)) { if ($e -and [string]$e.id -eq $xid) { $xe = $e } } }
        if (-not $xe) {
          $resp = '{"success":false,"reason":"str_floating_43"' + $tail
          H-Log "heroine equip levelup-all $xid refused: not owned"
        } else {
          $et = $null; try { $et = H-CfgRow 'heroineEquipsLevelup' 'equipsLevelup' } catch {}
          $exps = @(); if ($et) { $exps = @($et) }
          $lv = 1; if (H-Has $xe 'level') { $lv = [int]$xe.level }
          $ex = [int64]0; if (H-Has $xe 'exp') { $ex = [int64]$xe.exp }
          $start = $lv
          $cost = [int64]0
          while ($exps.Count -gt 0 -and $lv -lt $exps.Count) {
            $ex = $ex + [int64]$exps[$lv]
            while ($lv -lt $exps.Count -and $ex -ge [int64]$exps[$lv]) { $ex = $ex - [int64]$exps[$lv]; $lv++ }
            $cost = $cost + [int64](20000 * $lv)
          }
          if ($lv -gt $start) {
            $xe | Add-Member -NotePropertyName level -NotePropertyValue $lv -Force
            $xe | Add-Member -NotePropertyName exp -NotePropertyValue $ex -Force
            $coins = [int64]0; if (H-Has $st 'coins') { $coins = [int64]$st.coins }
            if ($coins -ge $cost) { $st | Add-Member -NotePropertyName coins -NotePropertyValue ($coins - $cost) -Force }
            H-Save $st
          }
          $hid = ''
          if ((H-Has $xe 'hid') -and $xe.hid) { $hid = [string]$xe.hid }
          $hn = '"heroine":null'
          if ($hid) { $hn = '"heroine":' + (H-HeroineJ $st $hid) }
          $resp = '{"success":true,"need_coins":' + $cost + ',"equip":' + (H-XeJ $xe) + ',' + $hn + $tail
          H-Log "heroine equip levelup-all $xid lv $start -> $lv cost=$cost"
        }
      }
      if ($type -eq 355 -and $json -match '"tid"') {
        # rpcSynthesizeHeroineEquip {tid}: forge one heroine equip from shards.
        # cfg.heroineEquipShards rows: {tid: SPxxx, compose_count: N, compose_tid: NEy}. The client
        # may pass either the shard tid or the equip tid, so accept both.
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $tid = [string]$rq.tid
        $shard = $null; $want = $null
        try {
          $sh = H-CfgRow 'heroineEquipShards' $tid
          if ($sh -and $sh.compose_tid) { $shard = $sh; $want = [string]$sh.compose_tid }
          else {
            $null = H-CfgRaw 'heroineEquipShards' 'SP001'
            $dict = $null; try { $dict = $script:cfgCache['heroineEquipShards'] } catch {}
            if ($dict) {
              foreach ($kv in $dict.GetEnumerator()) {
                $rw = $null; try { $rw = ($kv.Value | ConvertFrom-Json) } catch {}
                if ($rw -and [string]$rw.compose_tid -eq $tid) { $shard = $rw; $want = $tid; break }
              }
            }
          }
        } catch {}
        if (-not $shard -or -not $want) {
          $resp = '{"success":false,"reason":"str_floating_43"' + $tail
          H-Log "heroine equip synth $tid refused: no recipe"
        } else {
          $needN = 1; if (H-Has $shard 'compose_count') { $needN = [int]$shard.compose_count }
          $shTid = [string]$shard.tid
          $have = H-BagGet $st.items $shTid
          if ($have -lt $needN) {
            $resp = '{"success":false,"reason":"str_item_not_enough"' + $tail
            H-Log "heroine equip synth $want refused: $shTid $have/$needN"
          } else {
            H-BagSet $st.items $shTid ($have - $needN)
            # next free instance id (existing ones look like x747)
            $used = @{}
            if (H-Has $st 'xneq') { foreach ($e in @($st.xneq)) { if ($e) { $used[[string]$e.id] = 1 } } }
            $n = 1; while ($used.ContainsKey('x' + (900 + $n))) { $n++ }
            $newId = 'x' + (900 + $n)
            $ne = [pscustomobject]@{ id = $newId; tid = $want; level = 1; exp = 0; hid = ''; slot = -1 }
            $cur = @(); if (H-Has $st 'xneq') { $cur = @($st.xneq) }
            $st | Add-Member -NotePropertyName xneq -NotePropertyValue (@($cur) + $ne) -Force
            H-Save $st
            $resp = '{"success":true,"equip":' + (H-XeJ $ne) + ',"item":{"' + $shTid + '":{"tid":"' + $shTid + '","count":' + (H-BagGet $st.items $shTid) + '}}' + $tail
            H-Log "heroine equip synth $want -> $newId (ate $shTid x$needN)"
          }
        }
      }
      if ($type -eq 357 -and $json -match '"hid"') {
        # rpcHeroineMakeFriend {hid, tid, num}: hand friendship gifts to one heroine.
        # cfg.heroinesGift.heroines[hid].bonus rows FD001..FD010 are one row per friendship level,
        # their sum is what the panel shows as friendship_benefit. 100 exp per gift item, 600 exp
        # per level, 10 levels max; every gift also yields charm points.
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $hid = [string]$rq.hid; $gtid = [string]$rq.tid
        $num = 1; if ($null -ne $rq.num) { $num = [int]$rq.num }; if ($num -lt 1) { $num = 1 }
        $own = $null; if ($hid) { $own = H-BagObj $st 'xn' $hid }
        if (-not $own) {
          $resp = '{"success":false,"reason":"str_floating_43"' + $tail
          H-Log "heroine friend $hid refused: not owned"
        } elseif ($gtid -and (H-BagGet $st.items $gtid) -lt $num) {
          $resp = '{"success":false,"reason":"str_item_not_enough"' + $tail
          H-Log "heroine friend $hid refused: need $gtid x$num have $(H-BagGet $st.items $gtid)"
        } else {
          # the client's own rules: every gift item gives its cfg friendBonus points (daily cap
          # items[tid].limit per heroine, dayLimit points per heroine); charm comes from charmBonus
          $ic = $null; try { $ic = H-CfgRow 'items' $gtid } catch {}
          $fb = 10; if ($ic -and (H-Has $ic 'friendBonus')) { $fb = [int]$ic.friendBonus }
          $lim = 10; if ($ic -and (H-Has $ic 'limit')) { $lim = [int]$ic.limit }
          $cb = 10; if ($ic -and (H-Has $ic 'charmBonus')) { $cb = [int]$ic.charmBonus }
          $dl = @{}
          if (H-Has $own 'fdl') { try { foreach ($pr in $own.fdl.PSObject.Properties) { $dl[$pr.Name] = [int]$pr.Value } } catch {} }
          $used = 0; if ($gtid -and $dl.ContainsKey($gtid)) { $used = [int]$dl[$gtid] }
          if ($gtid -and $used + $num -gt $lim) { $num = $lim - $used }
          $fs0 = 0; if (H-Has $own 'fship') { $fs0 = [int]$own.fship }
          $fsd0 = 0; if (H-Has $own 'fsd') { $fsd0 = [int]$own.fsd }
          $add = $num * $fb
          if ($fsd0 + $add -gt 600) { $add = 600 - $fsd0 }
          if ($num -lt 1 -or $add -lt 1) {
            $resp = '{"success":false,"reason":"str_over_limit"' + $tail
            H-Log "heroine friend $hid refused: daily limit"
          } else {
            if ($gtid) { H-BagSet $st.items $gtid ((H-BagGet $st.items $gtid) - $num); $dl[$gtid] = $used + $num }
            $fsp = $fs0 + $add
            # level = how many ratio rows the points have reached (client getLevelFromFriendship)
            $fl = 0
            $ratios = $null; try { $ratios = @(H-CfgRow 'heroinesGift' 'ratios') } catch {}
            if ($ratios) { foreach ($rr in $ratios) { if ($rr -and (H-Has $rr 'points') -and $fsp -ge [int]$rr.points) { $fl++ } } }
            if ($fl -lt 1) { $fl = 1 }
            $own | Add-Member -NotePropertyName fship -NotePropertyValue $fsp -Force
            $own | Add-Member -NotePropertyName fsd -NotePropertyValue ($fsd0 + $add) -Force
            $own | Add-Member -NotePropertyName friendExp -NotePropertyValue ([int64]$fsp) -Force
            $own | Add-Member -NotePropertyName friendLevel -NotePropertyValue $fl -Force
            $own | Add-Member -NotePropertyName fdl -NotePropertyValue ([pscustomobject]$dl) -Force
            $yield = $num * $cb
            $ch = [int]0; if (H-Has $own 'charm') { $ch = [int]$own.charm }
            $own | Add-Member -NotePropertyName charm -NotePropertyValue ($ch + $yield) -Force
            H-Save $st
            $resp = '{"success":true,"heroine":' + (H-HeroineJ $st $hid) + ',"yield_charm":' + $yield + ',"bonus_list":[]' + $tail
            H-Log "heroine friend $hid +$num $gtid -> lv $fl points=$fsp charm+$yield"
          }
        }
      }
      if ($type -eq 318 -and $json -match '"hid"') {
        # rpcSetHeroine {hid}: make a heroine the active one ("zhuzhan"). Selecting one is always
        # allowed (the bu-zhen heroine card and the heroine pages read md.currentHeroine); whether the
        # whole line-up gets the flat attributes is the separate $script:xnOff switch.
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $hid = [string]$rq.hid
        if (-not $hid -or -not (H-BagObj $st 'xn' $hid)) {
          $resp = '{"success":false,"reason":"str_floating_43"' + $tail
          H-Log "set heroine $hid refused: not owned"
        } else {
          $st | Add-Member -NotePropertyName curXn -NotePropertyValue $hid -Force
          H-Save $st
          $hjArr = @()
          $seen = @{}
          foreach ($t in @($st.slots)) {
            if (-not $t) { continue }
            $tt = [string]$t
            if ($seen.ContainsKey($tt)) { continue }
            $seen[$tt] = 1
            $lv = [Math]::Max(1, (H-BagGet $st.hlv $tt))
            if ($tt -eq [string]$st.hero) { $lv = [int]$st.heroLevel }
            $hjArr += (H-HeroJ $tt 1 $lv 0 (H-Eids $st $tt) (H-EquipBonus $st $tt) $true)
          }
          if ($st.hero -and -not $seen.ContainsKey([string]$st.hero)) { $hjArr += (H-Hero $st) }
          $resp = '{"success":true,"heroes":[' + ($hjArr -join ',') + '],"currentHeroine":"' + $hid + '"' + $tail
          H-Log "set heroine -> $hid"
        }
      }
      if ($type -eq 328 -and $json -match '"tid"') {
        # rpcExchangeHeroine {tid: the heroinesStore row id, e.g. XN002}. cost = that row's items,
        # reward = that row's hid. One copy only; the client subtracts the same cost locally.
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $xid = [string]$rq.tid
        $xc = H-CfgRow 'heroinesStore' $xid
        $fail = ''
        if (-not $xc -or -not $xc.hid) { $fail = 'str_floating_43' }
        else {
          $hid = [string]$xc.hid
          if ((H-BagObj $st 'xn' $hid)) { $fail = 'str_already_owned' }
          else {
            $cost = @()
            if ($xc.items) { foreach ($pr in $xc.items.PSObject.Properties) { $cost += @{ tid = [string]$pr.Name; num = [int]$pr.Value } } }
            foreach ($c in $cost) { if ((H-BagGet $st.items $c.tid) -lt $c.num) { $fail = 'str_item_not_enough' } }
          }
        }
        if ($fail) {
          $resp = '{"success":false,"reason":"' + $fail + '"' + $tail
          H-Log "heroine exchange $xid refused: $fail"
        } else {
          $hid = [string]$xc.hid
          $ui = @()
          if ($xc.items) {
            foreach ($pr in $xc.items.PSObject.Properties) {
              $left = H-BagSpend $st.items ([string]$pr.Name) ([int]$pr.Value)
              $ui += ('{"tid":"' + [string]$pr.Name + '","count":' + $left + '}')
            }
          }
          H-BagPut $st 'xn' $hid ([pscustomobject]@{ level = 1; tpLevel = 0; exp = 0; charm = 0; friendLevel = 0; friendExp = 0 })
          H-Save $st
          $resp = '{"success":true,"heroine":' + (H-HeroineJ $st $hid) + ',"all":' + (H-HeroinesJ $st) + ',"usedItems":[' + ($ui -join ',') + ']' + $tail
          H-Log "heroine exchange $xid -> $hid"
        }
      }
      if ($type -eq 87 -and $json -match '"utype"') {
        # 343 (wire 87) rpcHeroAwake {hid, utype: normal|perfect}: next awake level, paid with the cfg items
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $hid = [string]$rq.hid; $u = [string]$rq.utype
        $aw = H-BagObj $st 'aw' $hid
        if (-not $aw) { $aw = [pscustomobject]@{ n = 0; p = 0 }; H-BagPut $st 'aw' $hid $aw }
        $ac = H-CfgRow 'heroAwake' $hid
        $cc = $null; if ($ac) { $cc = H-CfgRow 'heroAwakeConsumes' ([string]$ac.consumeId) }
        $need = $null; $fail = ''
        if (-not $ac -or -not $cc -or -not (H-HeroAny $st $hid)) { $fail = 'str_max_level' }
        elseif ($u -eq 'perfect') {
          if ([int]$aw.p -ge [int]$aw.n -or [int]$aw.p -ge @($cc.perfectConsumes).Count) { $fail = 'str_max_level' } else { $need = @($cc.perfectConsumes)[[int]$aw.p] }
        } else {
          if ([int]$aw.n -ge @($cc.normalConsumes).Count) { $fail = 'str_max_level' } else { $need = @($cc.normalConsumes)[[int]$aw.n] }
        }
        # ID1469 has no row in the client item config (the 1466..1470 block is a hole in the
        # shipped data), so it can never be owned and would block perfect awakening forever.
        if (-not $fail -and $need) { foreach ($p in $need.PSObject.Properties) { if ([string]$p.Name -eq 'ID1469') { continue }; if ((H-BagGet $st.items $p.Name) -lt [int]$p.Value) { $fail = 'str_rendu_money_not_enough' } } }
        if ($fail) {
          $resp = '{"success":false,"reason":"' + $fail + '"' + $tail
          H-Log "awake hid=$hid $u refused: $fail (n=$($aw.n) p=$($aw.p))"
        } else {
          $ui = @()
          if ($need) { foreach ($p in $need.PSObject.Properties) { if ([string]$p.Name -eq 'ID1469') { continue }; $left = H-BagSpend $st.items $p.Name ([int]$p.Value); $ui += ('{"tid":"' + $p.Name + '","count":' + $left + '}') } }
          if ($u -eq 'perfect') { $aw.p = [int]$aw.p + 1 } else { $aw.n = [int]$aw.n + 1 }
          H-Save $st
          $hj = H-HeroAny $st $hid
          $resp = '{"success":true,"hero":' + $hj + ',"heroes":[' + $hj + '],"usedItems":[' + ($ui -join ',') + ']' + $tail
          H-Log "awake hid=$hid $u -> n=$($aw.n) p=$($aw.p)"
        }
      }
      if ($type -eq 243 -and $json -match '"expItem"') {
        # rpcUseBiguanItem {hid, expItem:{tid:n}}: seclusion. Exp items (ID086..ID097, cfg effect = exp) fill the
        # bar; a full bar moves one level on (stage 1 and 2: 20 levels each, stage 3: one random special attribute
        # per level, needs the cfg item).
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $hid = [string]$rq.hid
        $bg = H-BagObj $st 'bg' $hid
        if (-not $bg -or -not (H-HeroAny $st $hid)) {
          $resp = '{"success":false,"errorHero":true' + $tail
          H-Log "biguan hid=$hid refused (no track)"
        } else {
          $add = 0; $usedT = @()
          if ($rq.expItem -is [pscustomobject]) {
            foreach ($p in $rq.expItem.PSObject.Properties) {
              $n = [Math]::Min([int]$p.Value, (H-BagGet $st.items $p.Name)); if ($n -le 0) { continue }
              $ic = H-CfgRow 'items' $p.Name
              $ef = 0.0; if ($ic -and $ic.effect) { [void][double]::TryParse([string]$ic.effect, [ref]$ef) }
              $add += [int]($ef * $n)
              H-BagSet $st.items $p.Name ((H-BagGet $st.items $p.Name) - $n)
              $usedT += $p.Name
            }
          }
          $ru = H-BiguanUp $st $bg $hid $add
          foreach ($t in @($ru.used)) { $usedT += $t }
          H-Save $st
          $hj = H-HeroAny $st $hid
          $up = @(); foreach ($t in ($usedT | Select-Object -Unique)) { $up += (H-ItemRef $st $t) }
          $resp = '{"success":true,"useItem":{' + ($up -join ',') + '},"hero":' + $hj + ',"heroes":[' + $hj + '],"addExp":' + $add + $tail
          H-Log "biguan hid=$hid +$add exp -> stage=$($bg.stage) level=$($bg.level) exp=$($bg.exp) $($ru.note)"
        }
      }
      if ($type -eq 344 -or $type -eq 88) {
        # rpcSetAsset {hid}: pick the chief portrait among the heroes this account owns
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $hid = [string]$rq.hid; if (-not $hid) { $hid = [string]$rq.asset }
        $own = @($st.hero) + @($st.xheroes)
        if ($hid -and ($own -contains $hid)) {
          $st | Add-Member -NotePropertyName assetId -NotePropertyValue $hid -Force
          H-Save $st
          $resp = '{"success":true,"asset_id":"' + $hid + '","asset_hero_awaked":false' + $tail
          H-Log "set asset -> $hid"
        } else {
          $resp = '{"success":false,"reason":"str_hero_not_exist"' + $tail
          H-Log "set asset refused: $hid"
        }
      }
      if ($type -eq 65 -and $json -match '"passerId"') {
        # rpcPassExp {passerId, targetId, itemId, extraItems}: the passer leaves (its gear returns to the bag).
        # Every hero is already at the level cap on this server, so the target gains nothing.
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $passer = [string]$rq.passerId; $tgt = [string]$rq.targetId; $item = [string]$rq.itemId
        if (-not $passer -or $passer -eq $tgt -or $passer -eq [string]$st.hero -or (@($st.xheroes) -notcontains $passer) -or -not (H-HeroAny $st $tgt)) {
          $resp = '{"success":false' + $tail
          H-Log "pass exp $passer -> $tgt refused"
        } else {
          $fr = H-RemoveHero $st $passer
          $itemJ = ''
          if ($item) { H-BagSet $st.items $item ([Math]::Max(0, (H-BagGet $st.items $item) - 1)); $n = H-BagGet $st.items $item; if ($n -gt 0) { $itemJ = ',"item":{"tid":"' + $item + '","count":' + $n + '}' } else { $itemJ = ',"item":null' } }
          H-Save $st
          H-SidsRefresh $st
          $hj = H-HeroAny $st $tgt
          $resp = '{"success":true,"target":' + $hj + ',"heroes":[' + $hj + '],"equips":[' + (($fr.equips | ForEach-Object { H-Equip $_ }) -join ',') + '],"skills":[' + (($fr.skills | ForEach-Object { H-SkillJ $_ }) -join ',') + ']' + $itemJ + $tail
          H-Log "pass exp $passer -> $tgt (passer removed, item=$item)"
        }
      }
      if ($type -eq 71 -and $json -match '"heroId"') {
        # 327 (wire 71) rpcPassExpDrug {heroId, itemId, num}: exp pills; heroes are already at the cap
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $hid = [string]$rq.heroId; $item = [string]$rq.itemId; $num = [Math]::Max(1, [int]$rq.num)
        $have = H-BagGet $st.items $item
        $hj = H-HeroAny $st $hid
        if (-not $hj -or $have -lt $num) {
          $resp = '{"success":false,"reason":"str_item_not_enough"' + $tail
        } else {
          $ic = H-CfgRow 'items' $item
          $ef = 0.0; if ($ic -and $ic.effect) { [void][double]::TryParse([string]$ic.effect, [ref]$ef) }
          [void](H-AddHeroExp $st $hid ([int64]($ef * $num)))
          H-BagSet $st.items $item ($have - $num)
          H-Save $st
          $hj = H-HeroAny $st $hid
          $left = H-BagGet $st.items $item
          # rpcPassExpDrug's callback does `for tid, it in pairs(reply.item)` and calls
          # updateItem(tid, it), so `item` must be a MAP KEYED BY TID, not a single {tid,count} object.
          $resp = '{"success":true,"hero":' + $hj + ',"item":{"' + $item + '":{"tid":"' + $item + '","count":' + $left + '}},"items":' + (H-BagJ $st.items) + $tail
          H-Log "exp pill $item x$num -> $hid"
        }
      }
      if ($type -eq 56) {
        # hire a hero with souls: {tid}; needs cfg hireSouls and the hero's sprite sheet
        $htid = ''
        try { $rq = $json | ConvertFrom-Json; if ($rq.tid) { $htid = [string]$rq.tid } } catch {}
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $hc = $null
        if ($heroCfg) { $hc = $heroCfg[$htid] }
        $have = H-BagGet $st.souls $htid
        $owned = @($st.hero) + @($st.xheroes)
        $hasArt = $false
        if ($hc) { $hasArt = Test-Path (Join-Path $rootDir ('build\mly\assets\files\heroes\' + $hc.assetId + '_image.plist')) }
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
          $resp = '{"success":true,"soulNotEnough":true' + $tail
          H-Log "hire $htid refused, souls=$have cfg=$([bool]$hc) art=$hasArt owned=$($owned -contains $htid)"
        } else {
          $left = $have - [int]$hc.hireSouls
          H-BagSet $st.souls $htid $left
          $idx = @($st.xheroes).Count
          $st.xheroes = @($st.xheroes) + $htid
          H-Save $st
          $soulJ = 'null'
          if ($left -gt 0) { $soulJ = '{"tid":"' + $htid + '","count":' + $left + '}' }
          $resp = '{"success":true,"hero":' + (H-HeroX $htid $idx) + ',"soul":' + $soulJ + $tail
          H-Log "hire $htid ok soulsLeft=$left heroes=$(@($st.xheroes).Count + 1)"
        }
      }
      if ($type -eq 73 -and $json -notmatch '"utype"') {
        $zid = 'ZO000'; $lid = 'LC000'; $raid = 1
        try {
          $rq = $json | ConvertFrom-Json
          if ($rq.zid) { $zid = [string]$rq.zid }
          if ($rq.lid) { $lid = [string]$rq.lid }
          if ($rq.raidType) { $raid = [int]$rq.raidType }
        } catch {}
        $st = H-Load
        $rnd = New-Object System.Random
        # random drops every fight: the level's own coins / hero exp and the chief's combat exp (from cfg),
        # each multiplied by a random 1x..3x, plus credits; an equip on ~60% of fights
        $lc = H-CfgRow 'campaignLevels' $lid
        $baseCoins = 600; $baseHeroExp = 60; $baseExp = 20
        if ($lc -and $lc.coins) { $baseCoins = [int]$lc.coins }
        if ($lc -and $lc.heroExp) { $baseHeroExp = [int]$lc.heroExp }
        $cr = $chiefLv[[int]$st.level]
        if ($cr -and $cr.combatExpBonus) { $baseExp = [int]$cr.combatExpBonus }
        $addCoins = [int]($baseCoins * (1 + 2 * $rnd.NextDouble()))
        $addExp = [int][Math]::Max(1, $baseExp * (1 + 2 * $rnd.NextDouble()))
        $addHeroExp = [int][Math]::Max(1, $baseHeroExp * (1 + 2 * $rnd.NextDouble()))
        $addCredits = $rnd.Next(50, 501)
        $st.coins = [int64]$st.coins + $addCoins
        $st.credits = [int64]$st.credits + $addCredits
        $st.fights = [int]$st.fights + 1
        $st.exp = [int]$st.exp + $addExp
        # chief levels up on the cfg thresholds; every level gives the cfg coin / credit bonus
        $chiefUp = 0
        while ($chiefLv.ContainsKey([int]$st.level + 1) -and $st.exp -ge (H-ChiefNeed $st.level)) {
          $st.exp = [int]($st.exp - (H-ChiefNeed $st.level)); $st.level = [int]$st.level + 1; $chiefUp++
          $nr = $chiefLv[[int]$st.level]
          if ($nr) { $st.coins = [int64]$st.coins + [int64]$nr.levelUpCoinBonus; $st.credits = [int64]$st.credits + [int64]$nr.levelUpCreditBonus }
        }
        # every deployed hero gets the hero exp and levels up on the cfg thresholds (capped by chief level)
        $slots = H-Slots $st
        # ---- battle display: units sorted by dex each round, random normal attack vs skill ----
        # run the simulation before any reward is recorded: a loss must not complete the level,
        # hand out 3 stars or advance the campaign
        $bt = @()
        for ($bi = 0; $bi -lt 7; $bi++) {
          $t = $slots[$bi]
          if ($t) {
            $hj = H-HeroAny $st ([string]$t)
            $o = $hj | ConvertFrom-Json
            $sk = ''
            if ($o.skill -and $o.skill.tid) { $sk = [string]$o.skill.tid }
            # xiulian_status already folded into the stats by H-HeroJ
            $bt += [pscustomobject]@{ side = 1; slot = ($bi + 1); hp = [int]$o.hp; dex = [int]$o.dex; ap = [int]$o.ap; dp = [int]$o.dp; sk = $sk; j = ('"' + [string]$t + '"') }
          }
        }
        # enemy side: the level's own line-up (campaignLevels.slots -> enemies cfg: real hp/ap/dp/dex/skill),
        # kept only when the enemy's sprite sheet ships in the apk (a missing plist crashes the client natively)
        $heroDir = Join-Path $rootDir 'build\mly\assets\files\heroes'
        $eCount = 0
        if ($lc -and $lc.slots) {
          $es = @($lc.slots)
          for ($bi = 0; $bi -lt 7 -and $bi -lt $es.Count; $bi++) {
            $et = [string]$es[$bi]
            if (-not $et) { continue }
            $ec = H-CfgRow 'enemies' $et
            if (-not $ec -or -not $ec.assetId) { continue }
            if (-not (Test-Path (Join-Path $heroDir ([string]$ec.assetId + '_image.plist')))) { continue }
            $esk = ''
            if ($ec.skillInfos -and @($ec.skillInfos).Count -gt 0 -and @($ec.skillInfos)[0].tid) { $esk = [string]@($ec.skillInfos)[0].tid }
            $bt += [pscustomobject]@{ side = 2; slot = ($bi + 1); hp = [int]$ec.hp; dex = [int]$ec.dex; ap = [int]$ec.ap; dp = [int]$ec.dp; sk = $esk; j = ('"' + $et + '"') }
            $eCount++
          }
        }
        if ($eCount -eq 0) {
          # no usable cfg line-up: three random heroes that are not ours
          $enemyTids = @()
          $pool = @($HeroTids | Where-Object { ([string]$_) -ne [string]$st.hero -and @($st.xheroes) -notcontains ([string]$_) })
          $poolTries = 0
          while ($enemyTids.Count -lt 3 -and $pool.Count -gt 0 -and $poolTries -lt 60) {
            $poolTries++
            $tt = [string]$pool[$rnd.Next($pool.Count)]
            if ($enemyTids -notcontains $tt) { $enemyTids += $tt }
          }
          for ($bi = 0; $bi -lt $enemyTids.Count; $bi++) {
            $enemyLv = [int]$st.heroLevel; if ($enemyLv -lt 1) { $enemyLv = 80 }
            $enemyMul = 1.8
            $hj = H-HeroJ $enemyTids[$bi] ($bi + 2) $enemyLv 0 '[]' @{}
            $o = $hj | ConvertFrom-Json
            $esk = ''
            if ($o.skill -and $o.skill.tid) { $esk = [string]$o.skill.tid }
            $bt += [pscustomobject]@{ side = 2; slot = ($bi + 1); lv = [int]$enemyLv
              hp = [int]([int]$o.hp * $enemyMul); dex = [int]([int]$o.dex * $enemyMul)
              ap = [int]([int]$o.ap * $enemyMul); dp = [int]([int]$o.dp * $enemyMul)
              hr = [int]$o.hr; dr = [int]$o.dr; chr = [int]$o.chr; crr = [int]$o.crr; cm = [int]$o.cm; mp = [int]$o.mp
        sap = (H-XiuSp $o 'skill_add_ap'); tuxi = [double]$o.tuxi; random = [double]$o.random
        zhansha = [double]$o.zhansha; podan = [double]$o.podan; houjia = [double]$o.houjia
        hard = [double]$o.hard; jianding = [double]$o.jianding; lianji = [double]$o.lianji
        absorb_add_rate = (H-XiuSp $o 'absorb_add_rate'); absorb_add_dp = (H-XiuSp $o 'absorb_add_dp')
        absorb_del_rate = (H-XiuSp $o 'absorb_del_rate'); absorb_del_dp = (H-XiuSp $o 'absorb_del_dp')
        poji = [double]$o.poji; xixue = [double]$o.xixue; hunhou = [double]$o.hunhou; huti = [double]$o.huti
              sk = $esk; j = ('"' + [string]$enemyTids[$bi] + '"') }
          }
        }
        $roundsStr = H-SimBattle $bt
        $simWin = [int]$script:simWin
        $hhJ = H-BattleHeroes $bt
        $heroUps = @{}
        foreach ($s in $slots) { if ($s) { $heroUps[$s] = (H-AddHeroExp $st $s $addHeroExp) } }
        # only a win completes the level (the key is what the campaign screen reads for stars);
        # a loss still keeps the fight exp / coins and drops, but records no progress
        $star = 0
        if ($simWin -eq 1) {
          $star = 3
          $key = $zid + '|' + $lid + '|3'
          if (@($st.levels) -notcontains $key) { $st.levels = @($st.levels) + $key }
        }
        $drop = '"credits":{"tid":"IM002","count":' + $addCredits + '}'
        $dropLog = "credits+$addCredits coins+$addCoins exp+$addExp heroExp+$addHeroExp"
        if ($equipTids -and $equipTids.Count -gt 0 -and $rnd.Next(100) -lt 60) {
          # grade letter: D common ... A rare
          $roll = $rnd.Next(100)
          $g = 'D'; $attr = $rnd.Next(10, 31)
          if ($roll -ge 50) { $g = 'C'; $attr = $rnd.Next(25, 61) }
          if ($roll -ge 80) { $g = 'B'; $attr = $rnd.Next(50, 101) }
          if ($roll -ge 95) { $g = 'A'; $attr = $rnd.Next(90, 181) }
          $pool = @($equipTids | Where-Object { $_.Substring(1, 1) -eq $g })
          if ($pool.Count -eq 0) { $pool = @($equipTids) }
          # real cfg numbers for the dropped equip
          $eq = H-NewEquip $st ($pool[$rnd.Next($pool.Count)])
          $drop = $drop + ',"equip":' + (H-Equip $eq)
          $dropLog = $dropLog + " equip=$($eq.tid)($($eq.id))"
        }
        H-Save $st
        $heroJ = '{}'; $heroExpsJ = '[]'; $lvHeroJ = '[]'
        if ($st.hero) {
          # heroExps / levelUpHeroes are indexed by slot position, updatedHeroes is keyed by tid
          $up = @(); $ex = @(); $lu = @(); $lvLog = @()
          foreach ($s in $slots) {
            if ($s) {
              $hj = H-HeroAny $st $s
              $up += ('"' + $s + '":' + $hj)
              $ex += [string]$addHeroExp
              if ($heroUps[$s] -gt 0) { $lu += $hj; $lvLog += "$s+$($heroUps[$s])" } else { $lu += 'null' }
            } else { $ex += '0'; $lu += 'null' }
          }
          $heroJ = '{' + ($up -join ',') + '}'
          $heroExpsJ = '[' + ($ex -join ',') + ']'
          $lvHeroJ = '[' + ($lu -join ',') + ']'
          $dropLog = $dropLog + " slots=" + (($slots | Where-Object { $_ }) -join ',') + " heroUps=" + ($lvLog -join ',')
        }
        $camp = '{"tid":"' + $zid + '","levels":{"' + $lid + '":{"tid":"' + $lid + '","rating":' + $star + ',"lastTime":' + $now + ',"numLeft":99}},"tiliEaten":{}}'
        $resp = '{"success":true,"win":' + $simWin + ',"star":' + $star + ',"chiefBonus":{"coins":' + $addCoins + ',"exp":' + $addExp + '},"chief":' + (H-Chief $st) + ',"chiefLevelUp":' + $chiefUp + ',"updatedHeroes":' + $heroJ + ',"heroExps":' + $heroExpsJ + ',"levelUpHeroes":' + $lvHeroJ + ',"enemyName":"str_' + $lid + '_name",' + $hhJ + '' + (H-NeiliTail) + ',"rounds":' + $roundsStr + ',"campaign":' + $camp + ',"campaignRaidsNum":10,"bonus":[{' + $drop + '}],"str_bonus":[],"teaching":[],"combatNum":1,"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        H-Log "pve combat reply zid=$zid lid=$lid raidType=$raid drops: $dropLog chiefLv=$($st.level) heroLv=$($st.heroLevel)"
      }
      # ---------------- arena (lunjian) / rob / grudge rivals, chat ----------------
      if ($type -eq 63) {
        # rpcUpdateName {name, inviteCode}: the character's own name (the client writes chief.name
        # itself on success). Kept in the save as \uXXXX escape text so every file stays ASCII.
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $nn = ''; if ($rq -and (H-Has $rq 'name')) { $nn = ([string]$rq.name).Trim() }
        $esc = ''
        foreach ($ch in $nn.ToCharArray()) {
          $cc = [int][char]$ch
          if ($cc -gt 127) { $esc += ('\u' + ('{0:x4}' -f $cc)) }
          elseif (($cc -ge 48 -and $cc -le 57) -or ($cc -ge 65 -and $cc -le 90) -or ($cc -ge 97 -and $cc -le 122)) { $esc += [string]$ch }
        }
        if ($esc -eq '' -or $nn.Length -gt 12) {
          $resp = '{"success":false,"patternErr":true' + $tail
        } else {
          H-Prop $st 'nm' $esc
          H-Save $st
          $resp = '{"success":true' + $tail
          H-Log "rename zone $($script:cz) -> $esc"
        }
      }
      if ($type -eq 104) {
        # rpcInspecPlayer {zone, id}: the arena "view line-up" panel. It needs reply.heroes to
        # hold a FULL hero object for every deployed slot (it walks slots[1..7] and matches them
        # against heroes[]); sending only the main hero made the formation tab show a one-man
        # team, which looked like "cannot view the opponent's line-up".
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $pid2 = ''; if ($rq -and (H-Has $rq 'id')) { $pid2 = [string]$rq.id }
        $hj2 = ''; $nm2 = ''; $lv2 = 1; $his = @(); $sls = @()
        $skJ = '{}'; $eqJ = '{}'; $kjJ = '[]'
        $ftid2 = 'FA000'; $flv2 = 1; $tv2 = [int64]0
        $rv2 = H-ArenaRows $st
        $rvv = $null
        foreach ($r in $rv2) { if ([string]$r.id -eq $pid2) { $rvv = $r } }
        if ($rvv -and (H-Has $rvv 'isP')) {
          # another character: its real line-up with its own levels, skills and equipment
          try {
            $zs2 = H-ZonePeek ([int]$rvv.zone)
            if ($zs2) {
              # NOTE: do NOT reset $script:hsids here: H-ZonePeek already set it to that zone's
              # skill map, and clearing it made every hero come back with an empty sids, so the
              # skill tab showed nothing.
              # Build the panel from H-DeployUnits, the very same builder the battle uses, so the
              # numbers the panel shows already include the formation row bonus, the helpers, the
              # menpai book and the titles (H-HeroAny alone left all of those out).
              $sls = H-Slots $zs2
              $um2 = @{}
              foreach ($u2 in (H-DeployUnits $zs2)) { if ($u2) { $um2[[string]$u2.tid] = $u2 } }
              foreach ($t in $sls) {
                if (-not $t) { continue }
                $u2 = $um2[[string]$t]
                if ($u2 -and $u2.PSObject.Properties.Name -contains 'hj' -and $u2.hj) { $his += [string]$u2.hj }
                else { $hj = H-HeroAny $zs2 ([string]$t); if ($hj) { $his += $hj } }
              }
              # the detail panel runs on this reply as that player's md: the equip tab walks
              # hero.eids and looks the ids up in md.equips, the skill tab reads md.skills, so
              # both maps must carry the real rows or the panel shows blanks / wrong gear
              $skJ = H-ListJ @($zs2.skills | Where-Object { $_ -and -not (H-SkillUnrenderable $_.tid) }) 'H-SkillJ'
              $eqP = @(); foreach ($e in @($zs2.equips)) { if ($e -and $e.id) { $eqP += ('"' + $e.id + '":' + (H-Equip $e)) } }
              $eqJ = '{' + ($eqP -join ',') + '}'
              $kjJ = (H-KoujueSlotsJ $zs2 $zs2.hero)
              # the talent slot is drawn by looking up hero.skill.id ("SK"+tid) in md.skills; the
              # zone's own skill rows only cover the WORN skills, so the innate entry has to be
              # added here or the opponent's talent icon stays empty
              $inn = @(); $seenInn = @{}
              foreach ($ts in $sls) {
                if (-not $ts) { continue }
                $tts = [string]$ts
                $itids = H-InnateTid $tts
                if (-not $itids) { continue }
                $kInn = 'SK' + $tts
                if ($seenInn.ContainsKey($kInn)) { continue }
                $seenInn[$kInn] = 1
                $lvInn = 1
                if ($script:tlv -and ($script:tlv.PSObject.Properties.Name -contains $tts)) { $lvInn = [int]$script:tlv[$tts] }
                $inn += ('"' + $kInn + '":' + (H-SkillJ ([pscustomobject]@{ id = $kInn; tid = $itids; level = $lvInn; tp = 0; fa = $null })))
              }
              if ($inn.Count -gt 0) {
                if ($skJ -eq '{}' -or -not $skJ) { $skJ = '{' + ($inn -join ',') + '}' }
                else { $skJ = $skJ.Substring(0, $skJ.Length - 1) + ',' + ($inn -join ',') + '}' }
              }
              $di2 = H-DeployInfo $zs2
              if ($di2.ftid) { $ftid2 = [string]$di2.ftid }
              if ([int]$di2.flv -gt 0) { $flv2 = [int]$di2.flv }
              $tv2 = [int64]$di2.total
              $nm2 = [string]$rvv.name; $lv2 = [int]$zs2.level
            }
          } catch { H-Log ("inspect peek failed: " + $_.Exception.Message) }
          H-ZoneBack
          H-Log "inspect character $pid2 slots=$($sls.Count)"
        } elseif ($rvv) {
          # an NPC rival: the same line-up H-RivalUnits fields in the fight, so the panel and
          # the battle agree hero for hero
          $tids = H-RivalTids $rvv
          if ($null -eq $tids) { $tids = @() }
          # Build the line-up with the very same builder the fight uses (H-PvpUnits, formation
          # folded in per slot) so the panel shows exactly the numbers the battle will use.
          $fr2 = H-RivalForm $rvv
          $us2 = H-PvpUnits $tids ([int]$rvv.level) 1.0 $fr2.tid $fr2.lv
          # The detail panel's skill tab walks hero.sids and looks each id up in md.skills, so an
          # NPC hero needs both: give every one of them its innate skill under the same synthetic
          # id the hero object uses ("SK"+tid), otherwise the tab stays empty.
          $script:hsids = @{}
          $skP = @()
          foreach ($u2 in $us2) {
            if (-not $u2) { continue }
            $tt = [string]$u2.tid
            $intid = H-InnateTid $tt
            if ($intid) {
              # only the LOOKUP entry: the innate skill is drawn from hero.skill (the "tianfu" slot),
              # so listing it in sids as well made it appear twice (innate + worn slot 1)
              $sid2 = 'SK' + $tt
              $skP += ('"' + $sid2 + '":' + (H-SkillJ ([pscustomobject]@{ id = $sid2; tid = $intid; level = 1; tp = 0; fa = $null })))
            }
            if ($u2.PSObject.Properties.Name -contains 'hj' -and $u2.hj) { $his += [string]$u2.hj }
            else { $hj = H-HeroJ $tt 1 ([int]$rvv.level) 0 '[]' @{}; if ($hj) { $his += $hj } }
            $sls += $tt
          }
          $skJ = '{' + ($skP -join ',') + '}'
          $script:hsids = @{}
          foreach ($tn2 in $tids) {
            $cn2 = $null; if ($heroCfg) { $cn2 = $heroCfg[[string]$tn2] }
            if ($cn2) {
              $gv2 = 0.0; if ($cn2.growth -and $null -ne $cn2.growth.value) { $gv2 = [double]$cn2.growth.value }
              $tv2 += [int64][Math]::Round([double]$cn2.value + $gv2 * ([int]$rvv.level - 1))
            }
          }
          $fr3 = H-RivalForm $rvv
          $ftid2 = [string]$fr3.tid; $flv2 = [int]$fr3.lv
          $nm2 = [string]$rvv.name; $lv2 = [int]$rvv.level
        } else {
          $hj2 = H-HeroAny $st ([string]$st.hero)
          $nm2 = '' + (H-PlayerName $st $script:cz) + ''; $lv2 = [int]$st.level
        }
        if ($his.Count -eq 0) {
          if (-not $hj2) { $hj2 = H-HeroAny $st ([string]$st.hero) }
          $his = @($hj2)
          $hid2 = ''; if ($hj2 -match '"id":"?([^",}]+)"?') { $hid2 = $Matches[1] }
          $sls = @($hid2)
        }
        # the view passes the whole reply around as that player's "md": isHeroDeployed walks
        # md.slots[1..7], the skill / equip tabs look ids up in md.skills / md.equips
        $p2 = @(); foreach ($s in $sls) { if ($s) { $p2 += ('"' + [string]$s + '"') } else { $p2 += 'null' } }
        $sl2 = '[' + ($p2 -join ',') + ']'
        # the same panel reads formation.tid / totalValue, so hand them over here too
        $formJ2 = '{"tid":"' + $ftid2 + '","level":' + $flv2 + ',"slots":' + $sl2 + '}'
        $resp = '{"success":true,"heroes":[' + ($his -join ',') + '],"slots":' + $sl2 + ',"skills":' + $skJ + ',"equips":' + $eqJ + ',"bag":{},"books":{},"zhuwei":{"slots":[],"positions":[],"saved_slots":[]},"koujueSlots":' + $kjJ + ',"name":"' + $nm2 + '","level":' + $lv2 + ',"formation":' + $formJ2 + ',"totalValue":' + $tv2 + ',"totalHeroValue":' + $tv2 + $tail
        H-Log "inspect player $pid2 heroes=$($his.Count)"
      }
      if ($type -eq 136) {
        # rpcGetArenaRivals {top10}: the 10 ranked + 9 normal opponents the arena platform shows
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $bd = H-ArenaBoard $st
        H-Save $st
        $t10j = @(); $norj = @()
        $al = H-ArenaLists $bd $st; $t10j = @($al.top); $norj = @($al.nor)
        $resp = '{"success":true,"arena":' + (H-ArenaJ2 $st) + ',"top10":[' + ($t10j -join ',') + '],"rivals":[' + ($norj -join ',') + ']' + $tail
        H-Log "arena rivals: top10=$($t10j.Count) normal=$($norj.Count) me=$($bd.me)"
      }
      if ($type -eq 137) {
        # rpcArenaCombat: fight the chosen rival with a real simulation (H-ArenaReplay). Currencies are not touched here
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
          elseif (H-Has $rq 'data' -and $rq.data -and (H-Has $rq.data 'chief') -and $rq.data.chief -and (H-Has $rq.data.chief 'id')) { $eid = [string]$rq.data.chief.id }
          elseif (H-Has $rq 'data' -and $rq.data -and (H-Has $rq.data 'id')) { $eid = [string]$rq.data.id }
          elseif (H-Has $rq 'id' -and $rq.id) { $eid = [string]$rq.id }
        }
        # the echoed row can fail ConvertFrom-Json (it is whatever table the client holds), so fall
        # back to picking the id straight out of the text: "chief":{..."id":"RN002"...}
        if (-not $eid) {
          $mm = [regex]::Match([string]$json, '"chief"\s*:\s*\{[^{}]*"id"\s*:\s*"([^"]+)"')
          if ($mm.Success) { $eid = $mm.Groups[1].Value }
        }
        if (-not $eid) {
          $mm = [regex]::Match([string]$json, '"enemyId"\s*:\s*"([^"]+)"')
          if ($mm.Success) { $eid = $mm.Groups[1].Value }
        }
        if ([string]$eid -eq 'ME' -or [string]$eid -eq ('PZ' + [int]$script:cz)) {
          # challenging our own rank row: show the refusal without simulating or touching counters
          $resp = '{"success":false,"error":"str_cannot_fight_self","arena":' + (H-ArenaJ2 $st) + $tail
          H-Log 'arena combat: refused (our own row)'
        } elseif ($true) {
        $rv = H-ArenaRows $st
        $rival = $null
        foreach ($r in $rv) { if ([string]$r.id -eq $eid) { $rival = $r } }
        if (-not $rival) { $rival = $rv[0] }
        $rep = H-ArenaReplay $st ([string]$rival.id)
        # keep the ACTUAL battle so the history replay shows this fight, not a fresh re-simulation
        $fid7 = 'F' + $now + '_' + $rng.Next(100000)
        $rpBody = $rep + ',"win":' + $script:simWin + ',"enemyName":"' + ([string]$rival.name).Replace('"', '') + '"'
        $arp = @{}
        if (H-Has $st 'arp' -and $st.arp) { foreach ($pp in $st.arp.PSObject.Properties) { $arp[$pp.Name] = [string]$pp.Value } }
        $arp[$fid7] = $rpBody
        # the rival's own record moves with the result: an NPC row lives in arena.json (shared by
        # every character), a player row is that character's save (defence win/loss + a log row)
        $won7 = ($script:simWin -ne 0)
        if (H-Has $rival 'isP') {
          H-DefenderLog ([int]$rival.zone) $st $won7 $fid7 $rpBody
        } else {
          foreach ($nr in @($script:npc)) {
            if ([string]$nr.id -eq [string]$rival.id) {
              if ($won7) { H-Prop $nr 'lose' ([int]$nr.lose + 1) } else { H-Prop $nr 'win' ([int]$nr.win + 1) }
            }
          }
          H-ArenaSave
        }
        $lostJ = 'false'; if (-not $won7) { $lostJ = 'true' }
        $gain = [int](20 + $rng.Next(30))
        if ($script:simWin -eq 0) { $gain = 0 }
        # win/loss counters follow the simulated result (only a win is a win)
        if ($script:simWin -ne 0) {
          $aw = 0; if (H-Has $st 'awn') { $aw = [int]$st.awn }
          H-Prop $st 'awn' ($aw + 1)
        } else {
          $al = 0; if (H-Has $st 'als') { $al = [int]$st.als }
          H-Prop $st 'als' ($al + 1)
        }
        $atf = 0; if (H-Has $st 'atf') { $atf = [int]$st.atf }
        H-Prop $st 'atf' ($atf + 1)
        # a win returns reputation; the arena rank is the ladder (H-ArenaOrder): beating a row
        # placed above us swaps the two places, anything else leaves the ladder alone
        $bd0 = H-ArenaBoard $st
        $oldMe = [int]$bd0.me
        if ($won7) {
          $ordA0 = H-ArenaOrder $st $rv; $ordA = @($ordA0 | ForEach-Object { [string]$_ })
          $myIdA = 'PZ' + [int]$script:cz
          $miA = [array]::IndexOf($ordA, $myIdA)
          $riA = [array]::IndexOf($ordA, [string]$rival.id)
          if ($miA -ge 0 -and $riA -ge 0 -and $riA -lt $miA) {
            $ordA[$riA] = $myIdA
            $ordA[$miA] = [string]$rival.id
            $script:aord = $ordA
            H-ArenaSave
            H-Log ("arena ladder: " + $myIdA + " takes the place of " + [string]$rival.id)
          }
        }
        if ($gain -gt 0) {
          $sw0 = 0; if (H-Has $st 'shengwang') { $sw0 = [int64]$st.shengwang }
          H-Prop $st 'shengwang' ($sw0 + [int64]$gain)
          H-Log "arena reputation +$gain -> $($sw0 + [int64]$gain)"
        }
        $bd = H-ArenaBoard $st
        $newMe = [int]$bd.me
        H-Prop $st 'rk' $newMe
        $hr = $newMe; if ((H-Has $st 'hrk') -and ([int]$st.hrk -lt $hr)) { $hr = [int]$st.hrk }
        H-Prop $st 'hrk' $hr
        # fight log row: ArenaHistoryNode reads type / time / opponentId / playerInfo.{name,level} /
        # context.{lost,arenaExp,arenaScore,arenaLevel}
        $fr = '{"type":"arena","time":' + $now + ',"fightId":"' + $fid7 + '","opponentId":"' + [string]$rival.id + '","playerInfo":{"id":"' + [string]$rival.id + '","name":"' + [string]$rival.name + '","level":' + [int]$rival.level + ',"mainHero":"' + [string]$rival.mainHero + '"},"context":{"lost":' + $lostJ + ',"arenaExp":0,"arenaScore":' + $gain + ',"arenaLevel":0}}'
        $af = @(); if (H-Has $st 'af') { $af = @($st.af) }
        $af = @($fr) + $af
        if ($af.Count -gt 20) { $af = $af[0..19] }
        H-Prop $st 'af' $af
        $keepA = @{}
        for ($ki = 0; $ki -lt $af.Count -and $ki -lt 8; $ki++) {
          $mk = [regex]::Match([string]$af[$ki], '"fightId":"([^"]+)"')
          if ($mk.Success) { $keepA[$mk.Groups[1].Value] = 1 }
        }
        $arp2 = @{}
        foreach ($kk in @($arp.Keys)) { if ($keepA.ContainsKey([string]$kk)) { $arp2[[string]$kk] = $arp[$kk] } }
        H-Prop $st 'arp' $arp2
        H-Save $st
        # The client rebuilds the arena platform from this reply (replaceRival reads top10 + rivals),
        # so hand both lists back or the view is left with nil slots on return.
        $bd2 = H-ArenaBoard $st
        $t10j2 = @(); $norj2 = @()
        $al2 = H-ArenaLists $bd2 $st; $t10j2 = @($al2.top); $norj2 = @($al2.nor)
        $resp = '{"success":true,"win":' + $script:simWin + ',"arenaScoreAward":' + $gain + ',"arena":' + (H-ArenaJ2 $st) + ',"top10":[' + ($t10j2 -join ',') + '],"rivals":[' + ($norj2 -join ',') + '],"enemyName":"' + [string]$rival.name + '",' + $rep + ',"chief":' + (H-Chief $st) + ',"chiefBonus":{"coins":0,"exp":0}' + (H-NeiliTail) + ',"bonus":[],"str_bonus":[],"teaching":[],"combatNum":1' + $tail
        H-Log "arena combat vs $eid ($($rival.mainHero)) win rank $oldMe -> $newMe score+$gain"
        }
      }
      if ($type -eq 138) {
        # rpcGetArenaList {page}: one row per position with us inserted at our own place, so no two
        # rows share a number and the row views get every field they format (arenaRank / arenaExp /
        # arenaLevel / vipLevel / arenaLastRank).
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $bd = H-ArenaBoard $st
        $me = [int]$bd.me
        $swj = 0; if (H-Has $st 'shengwang') { $swj = [int64]$st.shengwang }
        $selfRow = '{"arenaRank":' + $me + ',"rank":' + $me + ',"name":"' + (H-PlayerName $st $script:cz) + '","mainHero":"' + (H-BestSlotHero $st) + '","main_hero_awaked":false,"vipLevel":26,"arenaLevel":1,"arenaExp":0,"arenaLastRank":' + $me + ',"score":' + $swj + ',"id":"ME","level":' + [int]$st.level + ',"isSelf":true}'
        $rows = @(); $done = $false
        foreach ($x in $bd.rows) {
          if (-not $done -and [int]$x.pos -gt $me) { $rows += $selfRow; $done = $true }
          $rows += (H-RivalJ $x.r $x.pos)
        }
        if (-not $done) { $rows += $selfRow }
        $resp = '{"success":true,"arenaRank":' + $me + ',"players":[' + ($rows -join ',') + '],"pageCount":1,"currentPage":0,"totalPage":1,"arena":' + (H-ArenaJ2 $st) + $tail
        H-Log "arena list: $($rows.Count) rows me=$me"
      }
      if ($type -eq 139) {
        # rpcRefreshArenaScore: re-read our score
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $resp = '{"success":true,"arena":' + (H-ArenaJ2 $st) + $tail
      }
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
          if ($s7.EndsWith('}')) {
            $inner7 = ''
            $mk7 = [regex]::Match($s7, '"fightId":"([^"]+)"')
            if ($mk7.Success -and (H-Has $st 'arp') -and $st.arp) {
              $ppx = $st.arp.PSObject.Properties[$mk7.Groups[1].Value]
              if ($ppx -and $ppx.Value) { $inner7 = [string]$ppx.Value }
            }
            if ($inner7) {
              # the battle that actually happened
              $s7 = $s7.Substring(0, $s7.Length - 1) + ',"replayData":{' + $inner7 + (H-ArenaReplayTail3 $st) + '}}'
            } elseif ($fi -eq 0 -and $s7 -match '"opponentId":"([^"]+)"') {
              # a row recorded before replays were kept: synthesise one so the button still works
              $rep7 = H-ArenaReplay $st $Matches[1]
              $s7 = $s7.Substring(0, $s7.Length - 1) + ',"replayData":{' + $rep7 + (H-ArenaReplayTail $st $Matches[1]) + '}}'
            }
          }
          $outF += $s7; $fi++
        }
        $resp = '{"success":true,"fights":[' + ($outF -join ',') + '],"rivals":[],"arena":' + (H-ArenaJ2 $st) + $tail
        H-Log "arena history rows=$($list.Count)"
      }
      if ($type -eq 172) {
        # rpcRegisterLunjianAudience: spectator entry, nothing to do
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $resp = '{"success":true,"arena":' + (H-ArenaJ2 $st) + $tail
      }
      if ($type -eq 173) {
        # rpcViewAranaCombat {playerId, zone}: the "view report" button on a rank row opens
        # CombatScene with reply.replayData, so return a real report instead of success:false.
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq3 = $null; try { $rq3 = $json | ConvertFrom-Json } catch {}
        $pid3 = ''; if ($rq3 -and (H-Has $rq3 'playerId')) { $pid3 = [string]$rq3.playerId }
        if (-not $pid3) { $pid3 = 'ME' }
        # prefer the battle that really happened against this player; only re-simulate when the
        # fight is not in the stored history (an older row, or a row recorded before this change)
        $inner3 = ''
        $list3 = @(); if (H-Has $st 'af') { $list3 = @($st.af) }
        foreach ($r3 in $list3) {
          $m3 = [regex]::Match([string]$r3, '"fightId":"([^"]+)"')
          if (-not $m3.Success) { continue }
          $om3 = [regex]::Match([string]$r3, '"opponentId":"([^"]+)"')
          $opp3 = ''; if ($om3.Success) { $opp3 = $om3.Groups[1].Value }
          if ($pid3 -ne 'ME' -and $opp3 -ne $pid3) { continue }
          if ((H-Has $st 'arp') -and $st.arp) {
            $pp3 = $st.arp.PSObject.Properties[$m3.Groups[1].Value]
            if ($pp3 -and $pp3.Value) { $inner3 = [string]$pp3.Value; break }
          }
        }
        if ($inner3) {
          $resp = '{"success":true,"replayData":{' + $inner3 + (H-ArenaReplayTail3 $st) + '}' + $tail
        } else {
          $rep3 = H-ArenaReplay $st $pid3
          $resp = '{"success":true,"replayData":{' + $rep3 + (H-ArenaReplayTail $st $pid3) + '}' + $tail
        }
        H-Log "arena replay $pid3"
      }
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
      if ($type -eq 76) {
        # rpcGetRobRivals: the plunder list (uses the same rival pool)
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rv = H-RivalsEnsure $st
        $out = @()
        foreach ($r in $rv) { if ([int]$r.rank -gt 10) { $out += (H-RivalJ $r) } }
        $resp = '{"success":true,"rivals":[' + ($out -join ',') + ']' + $tail
        H-Log "rob rivals: $(@($out).Count)"
      }
      if ($type -eq 77 -and $json -match '"enemyId"') {
        # rpcRobCombat {enemyId, data}: plunder a rival (win, steal credits)
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $eid = [string]$rq.enemyId
        $rv = H-RivalsEnsure $st
        $rival = $null
        foreach ($r in $rv) { if ([string]$r.id -eq $eid) { $rival = $r } }
        if (-not $rival) { $rival = $rv[$rv.Count - 1] }
        $bt = @()
        foreach ($u in (H-DeployUnits $st)) { if ($u) { $bt += $u } }
        $lvl = 0; if (H-Has $rival 'level') { $lvl = [int]$rival.level }
        foreach ($u in (H-RivalUnits $rival 1.8)) { if ($u) { $bt += $u } }
        # H-RivalUnits always fields at least five heroes, so the empty-side fallback is gone
        $rounds = H-SimBattle $bt
        $hh = H-BattleHeroes $bt
        $steal = [int](2000 + $rng.Next(8000))
        if ($script:simWin -eq 0) { $steal = 0 }
        $st.coins = [int64]$st.coins + $steal
        H-Save $st
        $resp = '{"success":true,"win":' + $script:simWin + ',' + $hh + ',"rounds":' + $rounds + (H-HeroineBuffJ $st) + ',"chief":' + (H-Chief $st) + ',"chiefBonus":{"coins":' + $steal + ',"exp":0}' + (H-NeiliTail) + ',"bonus":[{"coins":{"tid":"IM001","count":' + $steal + '}}],"str_bonus":[],"teaching":[],"combatNum":1' + $tail
        H-Log "rob combat vs $eid ($($rival.mainHero)) win coins+$steal"
      }
      if ($type -eq 90) {
        # rpcGetRivals: the grudge list
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rv = H-RivalsEnsure $st
        $out = @()
        foreach ($r in $rv) { if ([int]$r.rank -gt 10) { $out += (H-RivalJ $r) } }
        $resp = '{"success":true,"rivals":[' + ($out -join ',') + ']' + $tail
      }
      if ($type -eq 89 -or $type -eq 102) {
        # rpcAddRival / rpcRemoveRival: the list is derived from the pool, just acknowledge
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $resp = '{"success":true' + $tail
      }
      if ($type -eq 101 -and $json -match '"enemyId"') {
        # rpcRivalFight {enemyId, data}: settle a grudge
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $eid = [string]$rq.enemyId
        $rv = H-RivalsEnsure $st
        $rival = $null
        foreach ($r in $rv) { if ([string]$r.id -eq $eid) { $rival = $r } }
        if (-not $rival) { $rival = $rv[$rv.Count - 1] }
        $bt = @()
        foreach ($u in (H-DeployUnits $st)) { if ($u) { $bt += $u } }
        $lvl = 0; if (H-Has $rival 'level') { $lvl = [int]$rival.level }
        foreach ($u in (H-RivalUnits $rival 1.8)) { if ($u) { $bt += $u } }
        # H-RivalUnits always fields at least five heroes, so the empty-side fallback is gone
        $rounds = H-SimBattle $bt
        $hh = H-BattleHeroes $bt
        $gain = [int](100 + $rng.Next(400))
        $st.coins = [int64]$st.coins + $gain
        H-Save $st
        $resp = '{"success":true,"win":' + $script:simWin + ',' + $hh + ',"rounds":' + $rounds + (H-HeroineBuffJ $st) + ',"chief":' + (H-Chief $st) + ',"chiefBonus":{"coins":' + $gain + ',"exp":0}' + (H-NeiliTail) + ',"bonus":[{"coins":{"tid":"IM001","count":' + $gain + '}}],"str_bonus":[],"teaching":[],"combatNum":1' + $tail
        H-Log "rival fight vs $eid win coins+$gain"
      }
      if ($type -eq 82) {
        # rpcChat: single-player, echo the line back as our own message list
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $msg = ''
        foreach ($k in @('content', 'msg', 'text', 'message')) { if ($rq -and (H-Has $rq $k)) { $msg = [string]$rq.$k } }
        $chan = 0; if ($rq -and (H-Has $rq 'channel')) { $chan = [int]$rq.channel }
        $safe = $msg -replace '\\', '\\\\' -replace '"', '\"' -replace "`r", ' ' -replace "`n", ' '
        $resp = '{"success":true,"messages":[],"msg":{"channel":' + $chan + ',"name":"' + (H-PlayerName $script:cur $script:cz) + '","content":"' + $safe + '","time":' + $now + '}' + $tail
        H-Log "chat chan=$chan len=$($msg.Length)"
      }
      # ---------------- raid ("fuben huodong") ----------------
      if ($type -eq 244 -or $type -eq 247) {
        # 244 rpcRaidEnterSystem / 247 rpcRefreshRaidableHeroList: open the raid system and hand back its model
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        if (-not (H-Has $st 'rleft')) { H-Prop $st 'rleft' 3 }
        H-Save $st
        $resp = '{"success":true,"raid":' + (H-RaidJ $st) + ',"raidModel":' + (H-RaidJ $st) + ',"evtmodel":{}' + $tail
        H-Log "raid enter/refresh curIndex=$(if (H-Has $st 'ridx') { $st.ridx } else { 0 })"
      }
      if ($type -eq 246 -and $json -match '"hids"') {
        # rpcChooseRaidHeroes {hids}: the heroes sent into the raid
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $hs = @(); foreach ($h in @($rq.hids)) { if ($h) { $hs += [string]$h } }
        H-Prop $st 'rheroes' $hs
        H-Prop $st 'rslots' $hs
        H-Save $st
        $resp = '{"success":true,"raid":' + (H-RaidJ $st) + ',"raidModel":' + (H-RaidJ $st) + ',"chief":' + (H-Chief $st) + $tail
        H-Log "raid heroes set: $($hs -join ',')"
      }
      if ($type -eq 248) {
        # rpcChooseAssistHero {hid, uid}: pick a helper - single player, just accept
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $resp = '{"success":true,"raid":' + (H-RaidJ $st) + ',"raidModel":' + (H-RaidJ $st) + $tail
      }
      if ($type -eq 249 -and $json -match '"slots"') {
        # rpcSetRaidSlot {uid, hid, slots}: reorder the raid line-up
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $sl = @(); foreach ($h in @($rq.slots)) { if ($h) { $sl += [string]$h } else { $sl += $null } }
        H-Prop $st 'rslots' $sl
        H-Save $st
        $resp = '{"success":true,"raidModel":' + (H-RaidJ $st) + $tail
        H-Log "raid slots set: $(@($sl | Where-Object { $_ }) -join ',')"
      }
      if ($type -eq 245 -or $type -eq 252) {
        # 245 rpcRaidFight / 252 rpcRaidBossFight: clear the current raid level (always win), advance
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $tid = H-RaidLevelTid $st
        $lv = [int]$st.heroLevel
        $bt = @()
        foreach ($u in (H-RaidUnits $st)) { if ($u) { $bt += $u } }
        if ($bt.Count -eq 0) { foreach ($u in (H-DeployUnits $st)) { if ($u) { $bt += $u } } }
        foreach ($u in (H-RaidEnemies $tid $lv)) { if ($u) { $bt += $u } }
        if (@($bt | Where-Object { $_.side -eq 1 }).Count -eq 0) { foreach ($u in (H-PvpUnits @([string]$st.hero) $lv)) { if ($u) { $bt += $u } } }
        $rounds = H-SimBattle $bt
        $hh = H-BattleHeroes $bt
        # advance the raid index, hand out the level's drops
        $idx = 0; if (H-Has $st 'ridx') { $idx = [int]$st.ridx }
        $max = (H-RaidLevels).Count
        $idx = $idx + 1
        if ($idx -ge $max) { $idx = $max - 1 }
        H-Prop $st 'ridx' $idx
        $nl = 3; if (H-Has $st 'rleft') { $nl = [int]$st.rleft }
        if ($nl -gt 0) { $nl = $nl - 1 }
        H-Prop $st 'rleft' $nl
        $pop = 0; if (H-Has $st 'rpop') { $pop = [int]$st.rpop }
        H-Prop $st 'rpop' ($pop + 1)
        $drops = @()
        $cr = [int](2000 + $rng.Next(6000))
        $st.coins = [int64]$st.coins + $cr
        $drops += ('{"coins":{"tid":"IM001","count":' + $cr + '}}')
        $dc = [int](300 + $rng.Next(700))
        $st.credits = [int64]$st.credits + $dc
        $drops += ('{"credits":{"tid":"IM002","count":' + $dc + '}}')
        # a real drop from the level's cfg table
        $lc = H-CfgRow 'raid' 'levels'
        $row = $null; if ($lc) { $row = $lc.($tid) }
        if ($row -and $row.drops -and @($row.drops).Count -gt 0) {
          $dl = @($row.drops)[0].list
          if ($dl -and @($dl).Count -gt 0) {
            $pick = @($dl)[$rng.Next(@($dl).Count)]
            if ($pick -and $pick.tid) {
              $frags = H-Grant $st $pick.tid ([int]$pick.num)
              foreach ($f in @($frags)) { if ($f) { $drops += ('{' + $f + '}') } }
            }
          }
        }
        H-Save $st
        $resp = '{"success":true,"raid":' + (H-RaidJ $st) + ',"drops":[' + ($drops -join ',') + '],"chief":' + (H-Chief $st) + ',' + $hh + ',"rounds":' + $rounds + (H-HeroineBuffJ $st) + (H-NeiliTail) + $tail
        H-Log "raid fight type=$type level=$tid win idx->$idx left=$nl drops=$($drops.Count)"
      }
      if ($type -eq 250 -and $json -match '"tid"') {
        # rpcRaidMallExchange {tid}: spend the raid currency on a shop item
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $tid = [string]$rq.tid
        $ic = H-CfgRow 'items' $tid
        $frags = @()
        if ($ic -and $ic.drops -and @($ic.drops).Count -gt 0) {
          foreach ($d in @($ic.drops)) { if ($d -and $d.tid) { foreach ($f in @(H-Grant $st $d.tid ([int]$d.num))) { if ($f) { $frags += ('{' + $f + '}') } } } }
        }
        $st.credits = [int64]$st.credits
        H-Save $st
        $resp = '{"success":true,"raidModel":' + (H-RaidJ $st) + ',"chief":' + (H-Chief $st) + ',"bonuses":[' + ($frags -join ',') + ']' + $tail
        H-Log "raid mall exchange tid=$tid drops=$($frags.Count)"
      }
      if ($type -eq 251 -and $json -match '"tid"') {
        # rpcUseRaidItem {tid}: use a raid consumable
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $tid = [string]$rq.tid
        $left = H-BagGet $st.items $tid
        if ($left -lt 1) {
          $resp = '{"success":false' + $tail
          H-Log "raid item $tid refused: none left"
        } else {
          H-BagSet $st.items $tid ($left - 1)
          $pop = 0; if (H-Has $st 'rpop') { $pop = [int]$st.rpop }
          H-Prop $st 'rpop' ($pop + 2)
          H-Save $st
          $itJ = 'null'; $nl2 = H-BagGet $st.items $tid
          if ($nl2 -gt 0) { $itJ = '{"tid":"' + $tid + '","count":' + $nl2 + '}' }
          $resp = '{"success":true,"raid":' + (H-RaidJ $st) + ',"item":' + $itJ + ',"eventMultiple":1' + $tail
          H-Log "raid item $tid used, left=$nl2"
        }
      }
      if ($type -eq 241) {
        # rpcRaidAssistInTheFight: "zhuzhen" - help another guild's raid for friendship points
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $fp = 0; if (H-Has $st 'rfp') { $fp = [int]$st.rfp }
        H-Prop $st 'rfp' ($fp + 50)
        H-Save $st
        $resp = '{"success":true,"raidModel":' + (H-RaidJ $st) + ',"raid":' + (H-RaidJ $st) + ',"friendshipPoint":' + ($fp + 50) + ',"bonuses":[],"item":null,"eventMultiple":1' + $tail
        H-Log "raid assist: friendship -> $($fp + 50)"
      }
      # ---------------- summit ("dianfeng zhengba") ----------------
      if ($type -eq 303) {
        # rpcSummitUpload: enter the summit with the current line-up; returns the whole summit model
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $jn = 0; if (H-Has $st 'sjn') { $jn = [int]$st.sjn }
        H-Prop $st 'sjn' ($jn + 1)
        H-Save $st
        # summitTopTen feeds the "top ten" highlight (entries are [key, ...] tuples with key 'u:<uid>_z:<zone>')
        $rp = 0; if (H-Has $st 'srp') { $rp = [int]$st.srp }
        $t10 = @()
        $t10 += ('["u:ME_z:1",' + $rp + ',"' + (H-PlayerName $st $script:cz) + '",' + [int]$st.heroLevel + ']')
        $rv = H-RivalsEnsure $st
        $k = 2
        foreach ($r in $rv) { if ($k -gt 10) { break }; $t10 += ('["u:' + $r.id + '_z:1",' + [int]([Math]::Max(10, $rp - $k * 7)) + ',"' + $r.name + '",' + [int]$r.level + ']'); $k++ }
        $resp = '{"success":true,"summit":' + (H-SummitJ $st) + ',"summitTopTen":[' + ($t10 -join ',') + '],"zhuwei":{"slots":[],"positions":[],"saved_slots":[]},"heroes":{},"lastTopTen":[]' + $tail
        H-Log "summit upload join=$($jn + 1) top10=$($t10.Count)"
      }
      if ($type -eq 304) {
        # rpcSummitCombat: fight a summit opponent, always win, gain rank + att points
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $lv = [int]$st.heroLevel
        $bt = @()
        foreach ($u in (H-DeployUnits $st)) { if ($u) { $bt += $u } }
        $pool = @($HeroTids | Where-Object { ([string]$_) -ne [string]$st.hero })
        if ($pool.Count -eq 0) { $pool = @('HA002','HB113','HC208') }
        $en = @()
        while ($en.Count -lt 6 -and $pool.Count -gt 0) { $t = [string]$pool[$rng.Next($pool.Count)]; if ($en -notcontains $t) { $en += $t } }
        foreach ($u in (H-PvpUnits $en $lv 1.8)) { if ($u) { $bt += $u } }
        $rounds = H-SimBattle $bt
        $hh = H-BattleHeroes $bt
        $rp = 0; if (H-Has $st 'srp') { $rp = [int]$st.srp }
        $gain = [int](30 + $rng.Next(50))
        if ($script:simWin -eq 0) { $gain = 0 }
        H-Prop $st 'srp' ($rp + $gain)
        $ap = 0; if (H-Has $st 'sap') { $ap = [int]$st.sap }
        H-Prop $st 'sap' ($ap + 1)
        $cn = 0; if (H-Has $st 'scn') { $cn = [int]$st.scn }
        H-Prop $st 'scn' ($cn + 1)
        $cr = [int](500 + $rng.Next(1000))
        $st.credits = [int64]$st.credits + $cr
        H-Save $st
        # me.* is merged into md.summit by the client: rank(Points) / ap / combatNum / winNum must all be there
        $cnNew = $cn + 1
        $meJ = '{"rank":' + ($rp + $gain) + ',"ap":' + ($ap + 1) + ',"combatNum":' + $cnNew + ',"winNum":' + $cnNew + '}'
        $resp = '{"success":true,"win":' + $script:simWin + ',"summit":' + (H-SummitJ $st) + ',"me":' + $meJ + ',"joinNum":' + [int]$st.sjn + ',' + $hh + ',"rounds":' + $rounds + (H-HeroineBuffJ $st) + ',"chief":' + (H-Chief $st) + (H-NeiliTail) + $tail
        H-Log "summit combat win rankPoints $rp -> $($rp + $gain) combatNum=$cnNew"
      }
      if ($type -eq 309 -or $type -eq 311 -or $type -eq 310) {
        # rpcSummitScore / rpcSummitRank / rpcGetSummitCombatReplay: the top-ten board
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rp = 0; if (H-Has $st 'srp') { $rp = [int]$st.srp }
        $rows = @()
        $rows += ('{"rank":1,"id":"ME","name":"' + (H-PlayerName $st $script:cz) + '","rankPoints":' + $rp + ',"isSelf":true,"mainHero":"' + (H-BestSlotHero $st) + '","level":' + [int]$st.heroLevel + '}')
        $rv = H-RivalsEnsure $st
        $i = 2
        foreach ($r in $rv) {
          if ($i -gt 10) { break }
          $rows += ('{"rank":' + $i + ',"id":"' + $r.id + '","name":"' + $r.name + '","rankPoints":' + [int]([Math]::Max(10, $rp - ($i * 7))) + ',"isSelf":false,"mainHero":"' + $r.mainHero + '","level":' + [int]$r.level + '}')
          $i++
        }
        $resp = '{"success":true,"topTen":[' + ($rows -join ',') + '],"summit":' + (H-SummitJ $st) + ',"rank":1,"rankPoints":' + $rp + ',"replay":[]' + $tail
        H-Log "summit board type=$type rows=$($rows.Count)"
      }
      if ($type -eq 312) {
        # rpcRedeemSummitBonus: hand out the summit reward
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $cr = [int](2000 + $rng.Next(3000))
        $st.credits = [int64]$st.credits + $cr
        H-Save $st
        $resp = '{"success":true,"summit":' + (H-SummitJ $st) + ',"chief":' + (H-Chief $st) + ',"item":{"tid":"IM002","count":' + $cr + '},"lastBonusSummitId":1,"lastNewbieBonusSummitId":1,"lastTop10":true' + $tail
        H-Log "summit bonus credits+$cr"
      }
      if ($type -eq 313) {
        # rpcRefreshSummitStore: the summit shop rolls
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $resp = '{"success":true,"storeItemRecord":{},"credits":' + [int64]$st.credits + ',"eventRecord":{},"summit":' + (H-SummitJ $st) + $tail
      }
      if ($type -eq 301 -and $json -match '"tid"') {
        # rpcBuySummitItem {tid}: buy from the summit shop
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $tid = [string]$rq.tid
        $ic = H-CfgRow 'items' $tid
        $frags = @()
        if ($ic -and $ic.drops) { foreach ($d in @($ic.drops)) { if ($d -and $d.tid) { foreach ($f in @(H-Grant $st $d.tid ([int]$d.num))) { if ($f) { $frags += ('{' + $f + '}') } } } } }
        H-Save $st
        $resp = '{"success":true,"items":{},"gems":{},"summitRecord":{},"summit":' + (H-SummitJ $st) + ',"chief":' + (H-Chief $st) + ',"bonuses":[' + ($frags -join ',') + ']' + $tail
        H-Log "summit shop buy tid=$tid drops=$($frags.Count)"
      }
      if ($type -ge 292 -and $type -le 300) {
        # summit line-up editing (wear/take-off equip+skill, formation, koujue, slots, book):
        # the summit uses a snapshot of our own line-up, so acknowledge and hand the model back
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $resp = '{"success":true,"summit":' + (H-SummitJ $st) + ',"totalValue":0,"oldTotalValue":0,"old":{},"hero_skills":{},"zhuwei":' + (H-ZwJ $st) + ',"koujueSlots":{}' + $tail
        H-Log "summit lineup edit type=$type"
      }
      if ($type -ge 302 -and $type -le 308 -and $type -ne 303 -and $type -ne 304 -and $type -ne 305 -and $type -ne 306 -and $type -ne 307 -and $type -ne 308) {
        # (covered by the general summit handler below)
      }
      if ($type -eq 302 -or ($type -ge 305 -and $type -le 308) -or $type -eq 314 -or $type -eq 315) {
        # summit zhuwei / saved-slot / swap helpers: single player, acknowledge with the model
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $resp = '{"success":true,"summit":' + (H-SummitJ $st) + ',"zhuwei":' + (H-ZwJ $st) + ',"heroes":{},"saved_slots":[]' + $tail
        H-Log "summit helper type=$type"
      }
      # ---------------- book store ("menpai miji") ----------------
      # ---- menpai miji: 281 sync, 269 create, 267 rename, 268 bind, 270/271 level up,
      # 272/273/274/275 pages, 276-280 cangjingge. The client sends a 1-based "index" position
      # (1..5) and page names kexing / jueyao / aoyi, never tids.
      if ($type -eq 281 -or $type -eq 276) {
        # rpcSynchronizeBookStore / rpcShowBook: the whole store (five slot array, wuhun, show)
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $resp = '{"success":true,"bookStore":' + (H-BookStoreJ $st) + $tail
      }
      if ($type -eq 269) {
        # rpcCreateBook {index, newName, creditCost}: open one of the five cfg books
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $tid = H-MijiTid $rq
        $uc = $null; try { $uc = (H-CfgRow 'menpaimiji' 'bookUnlock').$tid } catch {}
        if (-not $uc) {
          $resp = '{"success":false,"reason":"str_floating_43"' + $tail
        } elseif ((H-Has $st 'books') -and (H-Has $st.books $tid)) {
          $resp = '{"success":false,"reason":"str_already_owned"' + $tail
        } else {
          $bon = H-MijiBookDefault $tid
          if ($rq -and (H-Has $rq 'newName') -and [string]$rq.newName) { $bon.name = ([string]$rq.newName).Substring(0, [Math]::Min(7, ([string]$rq.newName).Length)) }
          $bm = $null; if (H-Has $st 'books') { $bm = $st.books }
          if (-not $bm) { $bm = [pscustomobject]@{} }
          $bm | Add-Member -NotePropertyName $tid -NotePropertyValue $bon -Force
          $st | Add-Member -NotePropertyName books -NotePropertyValue $bm -Force
          H-Save $st
          $cc = 0; if (H-Has $uc 'creditCost') { $cc = [int]$uc.creditCost }
          $resp = '{"success":true,"book":' + (H-MijiBookJ $bon) + ',"creditCost":' + $cc + ',"bookStore":' + (H-BookStoreJ $st) + $tail
          H-Log "miji create $tid ok level 1"
        }
      }
      if ($type -eq 267) {
        # rpcUpdateBookName {index, newName}
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $tid = H-MijiTid $rq
        $nm = ''; if ($rq -and (H-Has $rq 'newName')) { $nm = [string]$rq.newName } elseif ($rq -and (H-Has $rq 'name')) { $nm = [string]$rq.name }
        if ($nm.Length -gt 7) { $nm = $nm.Substring(0, 7) }
        $b = $null; if ((H-Has $st 'books') -and (H-Has $st.books $tid)) { $b = $st.books.$tid }
        if (-not $b -or -not $nm) {
          $resp = '{"success":false,"reason":"str_floating_43"' + $tail
        } else {
          $b | Add-Member -NotePropertyName name -NotePropertyValue $nm -Force
          H-Save $st
          $resp = '{"success":true,"book":' + (H-MijiBookJ $b) + ',"bookStore":' + (H-BookStoreJ $st) + $tail
          H-Log "miji rename $tid -> $nm"
        }
      }
      if ($type -eq 268) {
        # rpcUseBook {index}: bind a book as the active one (index 0 clears it)
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $tid = H-MijiTid $rq
        if ($tid -and ((H-Has $st 'books') -and (H-Has $st.books $tid))) {
          $st | Add-Member -NotePropertyName ab1 -NotePropertyValue $tid -Force
          H-Save $st
          $resp = '{"success":true,"bookStore":' + (H-BookStoreJ $st) + $tail
          H-Log "miji bind $tid"
        } else {
          $resp = '{"success":false,"reason":"str_floating_43"' + $tail
        }
      }
      if ($type -eq 270) {
        # rpcUpgradeBook {index}: coin + wuhun cost of the next level; pays its specific points
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $tid = H-MijiTid $rq
        $b = $null; if ((H-Has $st 'books') -and (H-Has $st.books $tid)) { $b = $st.books.$tid }
        if (-not $b) {
          $resp = '{"success":false,"reason":"str_floating_43"' + $tail
        } else {
          $lv = 1; if (H-Has $b 'level') { $lv = [int]$b.level }
          $nx = H-MijiBookLevelRow ($lv + 1)
          $wc = 0; $pts = 0
          if ($nx) { if (H-Has $nx 'wuhunCost') { $wc = [int]$nx.wuhunCost }; if (H-Has $nx 'specificPoints') { $pts += [int]$nx.specificPoints }; if (H-Has $nx 'extraSpecificPoints') { $pts += [int]$nx.extraSpecificPoints } }
          if ($lv -ge 60) {
            $resp = '{"success":false,"reason":"str_max_level"' + $tail
          } elseif (-not $nx) {
            $resp = '{"success":false,"reason":"str_max_level"' + $tail
          } else {
            $wh = 0; if (H-Has $st 'wuhun') { $wh = [int64]$st.wuhun }
            if ($wh -lt $wc) {
              $resp = '{"success":false,"reason":"str_wuhun_not_enough"' + $tail
            } else {
              $st | Add-Member -NotePropertyName wuhun -NotePropertyValue ([int64]($wh - $wc)) -Force
              $b | Add-Member -NotePropertyName level -NotePropertyValue ($lv + 1) -Force
              $sp = 0; if (H-Has $b 'specificPoints') { $sp = [int]$b.specificPoints }
              $b | Add-Member -NotePropertyName specificPoints -NotePropertyValue ($sp + $pts) -Force
              H-Save $st
              $resp = '{"success":true,"book":' + (H-MijiBookJ $b) + ',"bookStore":' + (H-BookStoreJ $st) + ',"heroes":[]' + $tail
              H-Log "miji upgrade $tid level $($lv+1) wuhun-$wc points+$pts"
            }
          }
        }
      }
      if ($type -eq 271) {
        # rpcUpgradePage {index, pType}: spend specific points of the book
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $tid = H-MijiTid $rq; $pt = H-MijiPageType $rq
        $b = $null; if ((H-Has $st 'books') -and (H-Has $st.books $tid)) { $b = $st.books.$tid }
        if (-not $b) { $resp = '{"success":false,"reason":"str_floating_43"' + $tail }
        else {
          H-MijiPagesFix $b
          $pv = H-MijiPageVal $b $pt
          $cost = 0
          $tbl = $null; try { $tbl = H-CfgRow 'menpaimiji' 'pageLevelUp' } catch {}
          if ($tbl) { $e = @($tbl); $ix = [int]$pv.level + 1; if ($ix -lt $e.Count) { $cost = [int]$e[$ix] } else { $cost = -1 } }
          $sp = 0; if (H-Has $b 'specificPoints') { $sp = [int]$b.specificPoints }
          if ($cost -lt 0) { $resp = '{"success":false,"reason":"str_max_level"' + $tail }
          elseif ($sp -lt $cost) { $resp = '{"success":false,"reason":"str_specific_points_not_enough"' + $tail }
          else {
            $b | Add-Member -NotePropertyName specificPoints -NotePropertyValue ($sp - $cost) -Force
            $pg = $b.pages.$pt
            $pg | Add-Member -NotePropertyName level -NotePropertyValue ([int]$pv.level + 1) -Force
            H-Save $st
            $resp = '{"success":true,"book":' + (H-MijiBookJ $b) + ',"bookStore":' + (H-BookStoreJ $st) + ',"heroes":[]' + $tail
            H-Log "miji page $tid/$pt -> level $([int]$pv.level + 1) pts-$cost"
          }
        }
      }
      if ($type -eq 272) {
        # rpcRefreshPage {index, pageType, refreshType}: write a new page with one golden pen
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $tid = H-MijiTid $rq; $pt = H-MijiPageType $rq
        $rt = 'normal'; if ($rq -and (H-Has $rq 'refreshType')) { $rt = [string]$rq.refreshType }
        $b = $null; if ((H-Has $st 'books') -and (H-Has $st.books $tid)) { $b = $st.books.$tid }
        if (-not $b) { $resp = '{"success":false,"reason":"str_floating_43"' + $tail }
        else {
          $need = 20; if ($rt -eq 'advanced') { $need = 80 }
          $have = H-BagGet $st.items 'ID188'
          if ($have -lt $need) { $resp = '{"success":false,"reason":"str_item_not_enough"' + $tail }
          else {
            H-BagSet $st.items 'ID188' ($have - $need)
            $e = H-MijiRollEx $pt ($rt -eq 'advanced')
            H-MijiPagesFix $b
            $pv = H-MijiPageVal $b $pt
            $bid = $pv.benefitId; if ($e) { $bid = [string]$e.tid }
            $pg = $b.pages.$pt
            $pg | Add-Member -NotePropertyName benefitId -NotePropertyValue $bid -Force
            H-Save $st
            $resp = '{"success":true,"page":{' + (H-MijiPageJ $b $pt) + '},"book":' + (H-MijiBookJ $b) + ',"bookStore":' + (H-BookStoreJ $st) + ',"item":{"tid":"ID188","count":' + (H-BagGet $st.items 'ID188') + '},"heroes":[]' + $tail
            H-Log "miji write $tid/$pt ($rt) -> $bid"
          }
        }
      }
      if ($type -eq 273 -or $type -eq 274) {
        # rpcSavePage / rpcRestorePage {index, pageType}
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $tid = H-MijiTid $rq; $pt = H-MijiPageType $rq
        $b = $null; if ((H-Has $st 'books') -and (H-Has $st.books $tid)) { $b = $st.books.$tid }
        if (-not $b) { $resp = '{"success":false,"reason":"str_floating_43"' + $tail }
        else {
          H-MijiPagesFix $b
          $pv = H-MijiPageVal $b $pt
          $pg = $b.pages.$pt
          if ($type -eq 273) { $pg | Add-Member -NotePropertyName savedBenefitId -NotePropertyValue ([string]$pv.benefitId) -Force }
          elseif ($pv.savedBenefitId) { $pg | Add-Member -NotePropertyName benefitId -NotePropertyValue ([string]$pv.savedBenefitId) -Force }
          H-Save $st
          $resp = '{"success":true,"book":' + (H-MijiBookJ $b) + ',"page":{' + (H-MijiPageJ $b $pt) + '},"bookStore":' + (H-BookStoreJ $st) + ',"heroes":[]' + $tail
          H-Log "miji page $tid/$pt $(if ($type -eq 273) { 'saved' } else { 'restored' })"
        }
      }
      if ($type -eq 275) {
        # rpcResetBook {index}: back to level 1, default pages, no points
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $tid = H-MijiTid $rq
        $b = $null; if ((H-Has $st 'books') -and (H-Has $st.books $tid)) { $b = $st.books.$tid }
        if (-not $b) { $resp = '{"success":false,"reason":"str_floating_43"' + $tail }
        else {
          $def = H-MijiBookDefault $tid
          $b | Add-Member -NotePropertyName level -NotePropertyValue 1 -Force
          $b | Add-Member -NotePropertyName specificPoints -NotePropertyValue 0 -Force
          $b | Add-Member -NotePropertyName pages -NotePropertyValue $def.pages -Force
          H-Save $st
          $resp = '{"success":true,"book":' + (H-MijiBookJ $b) + ',"bookStore":' + (H-BookStoreJ $st) + ',"coinCost":0,"creditCost":0,"heroes":[]' + $tail
          H-Log "miji reset $tid"
        }
      }
      if ($type -eq 276 -and $json -match '"showType"') {
        # rpcShowBook {bookIndex, showType}: start a cangjingge exhibition
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $ty = [string]$rq.showType; $bi = 0
        if ($rq -and (H-Has $rq 'bookIndex')) { $bi = [int]$rq.bookIndex }
        $lim = @{ normal = 3; human = 0; earth = 0; heaven = 0 }
        $nm = 0; if ((H-Has $st 'showBook') -and $st.showBook -and (H-Has $st.showBook 'normalShowCounter')) { $nm = [int]$st.showBook.normalShowCounter }
        if (-not $lim.ContainsKey($ty)) { $resp = '{"success":false,"reason":"str_floating_43"' + $tail }
        elseif ($ty -eq 'normal' -and $nm -ge 3) { $resp = '{"success":false,"reason":"str_over_limit"' + $tail }
        else {
          $cost = 0; $needGold = 0
          if ($ty -eq 'human') { $needGold = 80 } elseif ($ty -eq 'earth') { $needGold = 240 } elseif ($ty -eq 'heaven') { $needGold = 480 }
          if ($ty -eq 'normal') { $nm++ }
          $st | Add-Member -NotePropertyName showBook -NotePropertyValue ([pscustomobject]@{ showType = $ty; showingBook = $bi; startTime = [int64]$now; accelerateCounter = 0; normalShowCounter = $nm }) -Force
          H-Save $st
          $resp = '{"success":true,"bookStore":' + (H-BookStoreJ $st) + ',"coinCost":' + $cost + ',"creditCost":' + $needGold + $tail
          H-Log "cangjingge show $ty book=$bi"
        }
      }
      if ($type -eq 277 -or $type -eq 278) {
        # rpcGetBookShowReward / rpcGetCancelBookShowReward: 5 wuhun per minute, plus the type and
        # level bonuses (bookShow[type].bonus + bookLevelUp[level].showBonus)
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $ty = ''; $t0 = 0; $bi = -1
        if ((H-Has $st 'showBook') -and $st.showBook) {
          $s = $st.showBook
          if (H-Has $s 'showType') { $ty = [string]$s.showType }
          if (H-Has $s 'startTime') { $t0 = [int64]$s.startTime }
          if (H-Has $s 'showingBook') { $bi = [int]$s.showingBook }
        }
        $mins = 0; if ($t0 -gt 0) { $mins = [Math]::Floor(($now - $t0) / 60.0) }
        $bon = 0.0
        $sb = $null; try { $sb = H-CfgRow 'menpaimiji' 'bookShow' } catch {}
        if ($sb -and $ty -and (H-Has $sb $ty) -and (H-Has $sb.$ty 'bonus')) { $bon += [double]$sb.$ty.bonus }
        $lv = 1
        if ($bi -ge 1 -and $bi -le 5 -and (H-Has $st 'books')) {
          $t = 'mj00' + $bi
          if (H-Has $st.books $t) { $b = $st.books.$t; if ($b -and (H-Has $b 'level')) { $lv = [int]$b.level } }
        }
        $lr = H-MijiBookLevelRow $lv
        if ($lr -and (H-Has $lr 'showBonus')) { $bon += [double]$lr.showBonus }
        $gain = [int64][Math]::Round(5.0 * $mins * (1.0 + $bon))
        if ($type -eq 278) { $gain = [int64][Math]::Floor(5.0 * $mins * (1.0 + $bon) * 0.5) }
        if ($gain -gt 0) {
          $wh = 0; if (H-Has $st 'wuhun') { $wh = [int64]$st.wuhun }
          $st | Add-Member -NotePropertyName wuhun -NotePropertyValue ([int64]($wh + $gain)) -Force
        }
        if ($type -eq 277 -or $type -eq 278) {
          $st | Add-Member -NotePropertyName showBook -NotePropertyValue ([pscustomobject]@{ showType = ''; showingBook = -1; startTime = 0; accelerateCounter = 0; normalShowCounter = 0 }) -Force
        }
        H-Save $st
        $resp = '{"success":true,"bookStore":' + (H-BookStoreJ $st) + ',"wuhunIncome":' + $gain + ',"minutes":' + $mins + $tail
        H-Log "cangjingge reward $gain wuhun ($mins min)"
      }
      if ($type -eq 279) {
        # rpcAccelerateBookShow: one ID194 shortens the running exhibition
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $have = H-BagGet $st.items 'ID194'
        if ($have -le 0) { $resp = '{"success":false,"reason":"str_item_not_enough"' + $tail }
        else {
          H-BagSet $st.items 'ID194' ($have - 1)
          if ((H-Has $st 'showBook') -and $st.showBook -and (H-Has $st.showBook 'startTime') -and [int64]$st.showBook.startTime -gt 0) { $st.showBook | Add-Member -NotePropertyName startTime -NotePropertyValue ([int64]$st.showBook.startTime - 3600) -Force }
          H-Save $st
          $resp = '{"success":true,"bookStore":' + (H-BookStoreJ $st) + ',"item":{"tid":"ID194","count":' + (H-BagGet $st.items 'ID194') + '}' + $tail
        }
      }
      if ($type -eq 280) {
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $resp = '{"success":true,"bookStore":' + (H-BookStoreJ $st) + ',"list":[],"showList":[],"drops":[]' + $tail
      }
      if ($type -eq 198 -and $json -match '"kid"') {
        # rpcSetKoujueSlot {kid, hid, slot}: put a koujue into a hero's slot
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $kid = [string]$rq.kid
        $hid = ''; if (H-Has $rq 'hid') { $hid = [string]$rq.hid }
        if (-not $hid) { $hid = [string]$st.hero }
        $slot = 0; if (H-Has $rq 'slot') { $slot = [int]$rq.slot } elseif (H-Has $rq 'index') { $slot = [int]$rq.index }
        $kidTid = ($kid -split '#')[0]
        if ((H-BagGet $st.koujues $kidTid) -le 0) {
          # wearing a koujue the save does not hold used to hand out a free copy; refuse instead
          $resp = '{"success":false,"reason":"str_item_not_enough"' + $tail
          H-Log "koujue set refused: $kid not owned"
          $kid = ''
        }
        if ($kid) {
        # the seven deploy slots, each wearing one koujue
        $arr = @($null, $null, $null, $null, $null, $null, $null)
        if (H-Has $st 'kjs') { $v = @($st.kjs); for ($i = 0; $i -lt 7 -and $i -lt $v.Count; $i++) { $arr[$i] = $v[$i] } }
        if ($slot -lt 0 -or $slot -gt 6) { $slot = 0 }
        # a copy can only sit in one slot: clear it from wherever it was before
        for ($ci = 0; $ci -lt 7; $ci++) { if ($arr[$ci] -and ([string]$arr[$ci] -eq [string]$kid)) { $arr[$ci] = $null } }
        $arr[$slot] = $kid
        H-Prop $st 'kjs' $arr
        H-Save $st
        $slJ = @(); foreach ($x in $arr) { if ($x) { $slJ += ('"' + [string]$x + '"') } else { $slJ += 'null' } }
        $resp = '{"success":true,"hero":' + (H-HeroAny $st $hid) + ',"koujueSlots":[' + ($slJ -join ',') + '],"koujue":' + (H-KoujueJ $kid) + $tail
        H-Log "koujue set slot=$slot kid=$kid"
        }
      }
      if ($type -eq 197) {
        # rpcRemoveKoujueSlot {hid, slot}: take a koujue back off
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $hid = ''; if (H-Has $rq 'hid') { $hid = [string]$rq.hid }
        if (-not $hid) { $hid = [string]$st.hero }
        $slot = 0; if (H-Has $rq 'slot') { $slot = [int]$rq.slot } elseif (H-Has $rq 'index') { $slot = [int]$rq.index }
        $removed = ''
        $arr = @($null, $null, $null, $null, $null, $null, $null)
        if (H-Has $st 'kjs') { $v = @($st.kjs); for ($i = 0; $i -lt 7 -and $i -lt $v.Count; $i++) { $arr[$i] = $v[$i] } }
        if ($slot -ge 0 -and $slot -le 6) { $removed = [string]$arr[$slot]; $arr[$slot] = $null }
        H-Prop $st 'kjs' $arr
        H-Save $st
        $slJ = @(); foreach ($x in $arr) { if ($x -and $x -ne '') { $slJ += ('"' + [string]$x + '"') } else { $slJ += 'null' } }
        $rj = '""'; if ($removed) { $rj = '"' + $removed + '"' }
        $resp = '{"success":true,"removedKid":' + $rj + ',"hero":' + (H-HeroAny $st $hid) + ',"koujueSlots":[' + ($slJ -join ',') + '],"eventsRecord":{},"chief":' + (H-Chief $st) + $tail
        H-Log "koujue remove hid=$hid slot=$slot removed=$removed"
      }
      if ($type -eq 199 -and $json -match '"kid"') {
        # rpcUpgradeKoujue {kid, consumed[]}: eat duplicate koujue copies to level one up.
        # kid/consumed are INSTANCE ids ("koujue001", "koujue001#2", ...); the cfg row is the part
        # before '#'. The reply must carry the real tid or the client looks up a nonexistent cfg row.
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $kid = [string]$rq.kid
        $cons = @()
        foreach ($fn in @('consumed', 'consumes')) {
          if (H-Has $rq $fn) { foreach ($c in @($rq.$fn)) { if ($c) { $cons += [string]$c } } }
        }
        $tid = ($kid -split '#')[0]
        $lv = 1
        if (H-Has $st 'kjl') { if (H-Has $st.kjl $tid) { $lv = [int]$st.kjl.$tid } }
        $lv = $lv + 1
        $kc0 = H-CfgRow 'koujue' $tid
        if ($kc0 -and $kc0.levels) { $kmx = @($kc0.levels).Count; if ($kmx -gt 0 -and $lv -gt $kmx) { $lv = $kmx } }
        if (-not (H-Has $st 'kjl')) { H-Prop $st 'kjl' ([pscustomobject]@{}) }
        H-Prop $st.kjl $tid $lv
        # consume the spent copies from the bag (they are extra copies of the same tid)
        $have = H-BagGet $st.koujues $tid
        $eat = @($cons | Where-Object { ($_ -split '#')[0] -eq $tid }).Count
        # allow the count to reach 0: keeping a phantom copy is what made used koujue reappear
        if ($eat -gt 0 -and $have -gt 0) { H-BagSet $st.koujues $tid ([Math]::Max(0, $have - $eat)) }
        H-Save $st
        $c = H-CfgRow 'koujue' $tid
        $ben = '{}'
        if ($c -and $c.attr -and $c.levels) {
          $lvls = @($c.levels)
          $idx = [Math]::Min($lv - 1, $lvls.Count - 1)
          if ($idx -ge 0) { $ben = '{"' + $c.attr + '":' + [double]$lvls[$idx].minValue + '}' }
        }
        $resp = '{"success":true,"koujue":{"id":"' + $kid + '","tid":"' + $tid + '","level":' + $lv + ',"benefit":' + $ben + '},"hero":' + (H-HeroAny $st ([string]$st.hero)) + ',"chief":' + (H-Chief $st) + $tail
        H-Log "koujue upgrade kid=$kid (tid=$tid) -> level $lv, ate $eat"
      }
      if ($type -eq 200 -and $json -match '"kid"') {
        # rpcCastKoujue {kid}: re-roll a koujue into a new one
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $kid = [string]$rq.kid
        $ids = @()
        try {
          foreach ($line in [System.IO.File]::ReadLines((Join-Path $rootDir 'decomp\cfg\koujue.txt'))) {
            $ti = $line.IndexOf("`t"); if ($ti -le 0) { continue }
            $k = $line.Substring(0, $ti); if ($k -match '^koujue\d') { $ids += $k }
          }
        } catch {}
        $newKid = $kid
        if ($ids.Count -gt 0) { $newKid = [string]$ids[$rng.Next($ids.Count)] }
        # the bag is keyed by TID: using the instance id here used to create phantom rows like
        # "koujue015#4", which have no cfg row and crashed the client when it looked them up
        $oldTid = ($kid -split '#')[0]
        $newTid = ($newKid -split '#')[0]
        H-BagSet $st.koujues $oldTid ([Math]::Max(0, (H-BagGet $st.koujues $oldTid) - 1))
        H-BagSet $st.koujues $newTid ((H-BagGet $st.koujues $newTid) + 1)
        H-Save $st
        # NO "items" here: the client feeds it straight to updateItem, and a koujue is not an item
        # (its bag count is always 0), so the entry came out as null and updateItem crashed on md.items[nil]
        $resp = '{"success":true,"koujue":' + (H-KoujueJ $newKid) + ',"hero":' + (H-HeroAny $st ([string]$st.hero)) + ',"chief":' + (H-Chief $st) + $tail
        H-Log "koujue cast $kid -> $newKid"
      }
      if ($type -eq 337 -or $type -eq 81) {
        # rpcRaidUseDope (wire 337 -> low byte 81): use an exp/drop boosting item on the raid.
        # Reply carries item[ID522] (the new count, or null when used up) plus the raid model.
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $tid = 'ID522'
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        if (H-Has $rq 'tid') { $tid = [string]$rq.tid }
        $left = H-BagGet $st.items $tid
        if ($left -lt 1) {
          $resp = '{"success":false' + $tail
          H-Log "raid dope $tid refused: none left"
        } else {
          H-BagSet $st.items $tid ($left - 1)
          $newLeft = $left - 1
          # using a dope marks the raid as boosted (raid.doping)
          H-Prop $st 'rdope' 1
          H-Save $st
          $itJ = 'null'; if ($newLeft -gt 0) { $itJ = '{"tid":"' + $tid + '","count":' + $newLeft + '}' }
          $resp = '{"success":true,"item":{"' + $tid + '":' + $itJ + '},"raid":' + (H-RaidJ $st) + $tail
          H-Log "raid dope $tid used, left=$newLeft"
        }
      }
      # ---------------- assistant: daily quests / achievements ----------------
      if ($type -eq 216) {
        # rpcGetAchievements: the achievement list shown by the assistant panel
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $ach = @()
        $ids = @()
        try {
          foreach ($line in [System.IO.File]::ReadLines((Join-Path $rootDir 'decomp\cfg\quests.txt'))) {
            $ti = $line.IndexOf("`t"); if ($ti -le 0) { continue }
            $k = $line.Substring(0, $ti)
            if ($k -match '^Q\d{4}$') { $ids += $k }
            if ($ids.Count -ge 20) { break }
          }
        } catch {}
        $i = 0
        foreach ($qid in $ids) {
          $ach += ('{"tid":"' + $qid + '","id":"' + $qid + '","finished":false,"got":false,"progress":0,"total":1}')
          $i++
        }
        $resp = '{"success":true,"achievements":[' + ($ach -join ',') + '],"worshipers":[],"record":{}' + $tail
        H-Log "achievements: $($ach.Count) rows"
      }
      if ($type -eq 156) {
        # rpcCollectDailyQuestBonus {tid}: claim a daily quest reward
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $cr = [int](100 + $rng.Next(400))
        $st.credits = [int64]$st.credits + $cr
        H-Save $st
        $resp = '{"success":true,"allBonuses":[{"credits":{"tid":"IM002","count":' + $cr + '}}],"quests":' + (H-QuestsJ $st $true) + ',"dailyQuests":' + (H-DailyQuestsJ $st $true) + ',"chief":' + (H-Chief $st) + $tail
        H-Log "daily quest bonus credits+$cr"
      }
      if ($type -eq 160 -or $type -eq 254) {
        # rpcRefreshDailyQuests / rpcSynchronizeDailyQuests: hand the quest lists back
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        $resp = '{"success":true,"quests":' + (H-QuestsJ $st $false) + ',"dailyQuests":' + (H-DailyQuestsJ $st $false) + ',"questCounters":{},"dailyQuestCounters":{},"record":{},"chief":' + (H-Chief $st) + $tail
        H-Log "daily quests type=$type"
      }
      if ($type -eq 55 -and $json -match '"slots"') {
        # set deployed slots: the client sends its whole slots array
        $st = H-Load
        try {
          $rq = $json | ConvertFrom-Json
          $ns = @()
          foreach ($x in @($rq.slots)) { if ($x) { $ns += , ([string]$x) } else { $ns += , $null } }
          $st.slots = $ns
        } catch {}
        $st.slots = H-Slots $st
        H-Save $st
        $script:cur = $st
        $hl55 = @(); foreach ($x in @($st.slots)) { if ($x) { $hj = H-HeroAny $st $x; if ($hj) { $hl55 += $hj } } }
        $resp = '{"success":true,"slots":' + (H-SlotsJ $st.slots) + ',"heroes":[' + ($hl55 -join ',') + '],"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        H-Log "set slots -> $(H-SlotsJ $st.slots)"
      }
      if ($type -eq 176 -and $json -match '"index"') {
        # rpcResetZhuweiSlot {index 0-based, tid=item}: drum/horn -- reroll attribute AND good hero, eat one
        $st = H-Load
        $i9 = ""; $t9 = ""
        try {
          $rq = $json | ConvertFrom-Json
          $ix9 = [int]$rq.index
          $i9 = [string]$ix9
          if (H-Has $rq 'tid') { $t9 = [string]$rq.tid }
          $fl9 = H-ZwFloor $t9
          $have9 = 1
          if ($t9) { $have9 = H-BagGet $st.items $t9 }
          if ($have9 -gt 0) {
            if ($t9) { H-BagSet $st.items $t9 ($have9 - 1) }
            $r9 = H-ZwRollAttr $st $ix9 $fl9
            [void](H-ZwRollGroup $st $ix9 $fl9)
          }
        } catch {}
        $dj9 = "null"
        if ($t9) { $c9 = H-BagGet $st.items $t9; if ($c9 -gt 0) { $dj9 = "{""tid"":""" + $t9 + """,""count"":" + $c9 + "}" } }
        $zj = H-ZwJ $st
        H-Save $st
        $resp = '{"success":true,"chief":' + (H-Chief $st) + ',"zhuwei":' + $zj + ',"drum":' + $dj9 + ',"heroes":[],"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        H-Log "reset zhuwei slot index=$i9 item=$t9"
      }

      if ($type -eq 237 -and $json -match '"index"') {
        # rpcResetZhuweiHeroSlot {index 0-based, tid=item}: banner -- reroll good hero only, eat one
        $st = H-Load
        $i9 = ""; $t9 = ""
        try {
          $rq = $json | ConvertFrom-Json
          $ix9 = [int]$rq.index
          $i9 = [string]$ix9
          if (H-Has $rq 'tid') { $t9 = [string]$rq.tid }
          $fl9 = H-ZwFloor $t9
          $have9 = 1
          if ($t9) { $have9 = H-BagGet $st.items $t9 }
          if ($have9 -gt 0) {
            if ($t9) { H-BagSet $st.items $t9 ($have9 - 1) }
            [void](H-ZwRollGroup $st $ix9 $fl9)
          }
        } catch {}
        $dj9 = "null"
        if ($t9) { $c9 = H-BagGet $st.items $t9; if ($c9 -gt 0) { $dj9 = "{""tid"":""" + $t9 + """,""count"":" + $c9 + "}" } }
        $zj = H-ZwJ $st
        H-Save $st
        $resp = '{"success":true,"chief":' + (H-Chief $st) + ',"zhuwei":' + $zj + ',"drum":' + $dj9 + ',"heroes":[],"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        H-Log "reset zhuwei hero slot index=$i9 item=$t9"
      }

      if ($type -eq 177) {
        # rpcBuyZhuweiSlot {}: all 8 are open, acknowledge with the model
        $st = H-Load
        $zj = H-ZwJ $st
        $resp = '{"success":true,"chief":' + (H-Chief $st) + ',"zhuwei":' + $zj + ',"heroes":[],"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
      }
      if ($type -eq 178 -and $json -match '"index"') {
        # rpcSetZhuweiHero {index 0-based, hid}: put a support hero into the slot
        $st = H-Load
        $hj9 = ''
        try {
          $rq = $json | ConvertFrom-Json; $i9 = [string]([int]$rq.index)
          $h9 = ''
          if (H-Has $rq 'hid') { $h9 = [string]$rq.hid }
          # one helper may occupy only ONE slot: moving it to a new slot vacates the old one,
          # and taking over a slot that already holds somebody swaps that one out
          $ni = [int]$rq.index
          if ($h9) {
            for ($zi2 = 0; $zi2 -lt 8; $zi2++) {
              if ($zi2 -eq $ni) { continue }
              $old2 = [string](H-ZwGet $st 'zwH' $zi2)
              if ($old2 -and $old2 -eq $h9) { H-ZwPut $st 'zwH' $zi2 $null }
            }
          }
          H-ZwPut $st 'zwH' $ni $(if ($h9) { $h9 } else { $null })
          if ($h9) { $hj9 = H-HeroAny $st $h9 }
        } catch {}
        $zj = H-ZwJ $st
        H-Save $st
        $hv = '[]'; if ($hj9) { $hv = '[' + $hj9 + ']' }
        $resp = '{"success":true,"zhuwei":' + $zj + ',"heroes":' + $hv + ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        H-Log "set zhuwei hero index=$i9 hid=$h9"
      }
      if ($type -eq 179 -and $json -match '"index"') {
        # rpcRemoveZhuweiHero {index 0-based}: take the helper out (the slot keeps its rolls)
        $st = H-Load
        try {
          $rq = $json | ConvertFrom-Json; $i9 = [string]([int]$rq.index)
          H-ZwPut $st 'zwH' ([int]$rq.index) $null
        } catch {}
        $zj = H-ZwJ $st
        H-Save $st
        $resp = '{"success":true,"zhuwei":' + $zj + ',"heroes":[],"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        H-Log "remove zhuwei hero index=$i9"
      }
      if ($type -eq 255 -and $json -match '"index"') {
        # rpcSaveZhuweiSlot {index 1-based}: remember this slot's current rolls as the saved one
        $st = H-Load
        $i9 = '1'
        try {
          $rq = $json | ConvertFrom-Json; $i9 = [string]([int]$rq.index)
          $si = [int]$rq.index - 1
          $r0 = H-ZwAttr $st $si
          $gr = 'A'; if ($r0) { $gr = [string]$r0.grade }
          $g0 = H-ZwGroup $st $si $gr
          $h0 = [string](H-ZwGet $st 'zwH' $si)
          $snap = [pscustomobject]@{ hid = $h0; attribute = $r0; goodHero = $null }
          if ($g0) { $snap.goodHero = [pscustomobject]@{ tid = [string]$g0.tid; desc = [string]$g0.desc; hids = @($g0.hids) } }
          H-ZwPut $st 'zwS' ([int]$rq.index) $snap
        } catch {}
        $zj = H-ZwJ $st
        H-Save $st
        $resp = '{"success":true,"zhuwei":' + $zj + ',"saved_slots":' + (H-ZwSavedJ $st) + ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        H-Log "save zhuwei slot index=$i9"
      }
      if ($type -eq 256 -and $json -match '"index"') {
        # rpcRestoreZhuweiSlot {index 1-based}: put the saved rolls back
        $st = H-Load
        $i9 = '1'
        try {
          $rq = $json | ConvertFrom-Json; $i9 = [string]([int]$rq.index)
          $si = [int]$rq.index - 1
          $sn = H-ZwGet $st 'zwS' ([int]$rq.index)
          if ($sn) {
            if ($sn.attribute) { H-ZwPut $st 'zwA' $si $sn.attribute }
            if ($sn.goodHero) { H-ZwPut $st 'zwG' $si ([string]$sn.goodHero.tid) }
            if ($sn.hid) {
              # restoring a snapshot must keep the one-slot-per-helper rule too
              $rh = [string]$sn.hid
              for ($zi3 = 0; $zi3 -lt 8; $zi3++) {
                if ($zi3 -eq $si) { continue }
                $o3 = [string](H-ZwGet $st 'zwH' $zi3)
                if ($o3 -and $o3 -eq $rh) { H-ZwPut $st 'zwH' $zi3 $null }
              }
              H-ZwPut $st 'zwH' $si $rh
            } else { H-ZwPut $st 'zwH' $si $null }
          }
        } catch {}
        $zj = H-ZwJ $st
        H-Save $st
        $resp = '{"success":true,"zhuwei":' + $zj + ',"heroes":[],"saved_slots":' + (H-ZwSavedJ $st) + ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        H-Log "restore zhuwei slot index=$i9"
      }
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
        # rpcSetFormation {fid}: make this formation the active one (md.currentFid)
        $st = H-Load
        $fid = ''
        try { $fid = [string](($json | ConvertFrom-Json).fid) } catch {}
        $st | Add-Member -NotePropertyName fid -NotePropertyValue $fid -Force
        H-Save $st
        $resp = '{"success":true,"fid":"' + $fid + '","heroes":[],"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        H-Log "set formation -> $fid"
      }
      if ($type -eq 64 -and $json -match '"fid"') {
        # rpcUpgradeFormation {fid, consumes:[fid,...]}: every consumed formation gives one level
        $st = H-Load
        $fid = ''; $cons = @()
        try {
          $rq = $json | ConvertFrom-Json
          $fid = [string]$rq.fid
          foreach ($x in @($rq.consumes)) { if ($x) { $cons += [string]$x } }
        } catch {}
        $target = $null
        foreach ($f in @($st.forms)) { if ($f -and [string]$f.id -eq $fid) { $target = $f } }
        $curLv = 0; if ($target -and $target.level) { $curLv = [int]$target.level }
        if ($target -and $cons.Count -gt 0 -and $curLv -lt 10) {
          $lv = 1; if ($target.level) { $lv = [int]$target.level }
          # formation level is capped at 10 (user rule)
          $capLv = 10
          $newLv = $lv + $cons.Count
          if ($newLv -gt $capLv) { $newLv = $capLv }
          # only as many formations are eaten as the remaining levels allow
          $cons = @($cons | Select-Object -First ([Math]::Max(0, $capLv - $lv)))
          $target | Add-Member -NotePropertyName level -NotePropertyValue $newLv -Force
          $st.forms = @(@($st.forms) | Where-Object { $_ -and ($cons -notcontains [string]$_.id) })
          if ($st.fid -and ($cons -contains [string]$st.fid)) { $st.fid = '' }
          H-Save $st
          $cj = @(); foreach ($c in $cons) { $cj += ('"' + $c + '"') }
          $resp = '{"success":true,"upgraded":true,"formation":' + (H-FormJ $target) + ',"consumed":[' + ($cj -join ',') + '],"heroes":[],"chief":' + (H-Chief $st) + ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
          H-Log "upgrade formation $fid -> level $($target.level) consumed=$($cons -join ',')"
        } else {
          $resp = '{"success":true,"upgraded":false,"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        }
      }
      if ($type -eq 2) {
        # rpcRegister {email, pass}: create an account. Anonymous registration (no fields) gets an
        # invented id/pass, which the client stores in account.defaultId/defaultPass.
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $ac = H-AcctLoad
        $id = [string]$rq.email; $pass = [string]$rq.pass
        if (-not $id) {
          $mx = 10000
          foreach ($pp in @($ac.PSObject.Properties)) { if ($pp.Name -match '^[0-9]+$') { $n = [int]$pp.Name; if ($n -gt $mx) { $mx = $n } } }
          $id = [string]($mx + 1)
        }
        if (-not $pass) { $pass = 'wxq' + (Get-Random -Minimum 100000 -Maximum 999999) }
        if (H-Has $ac $id) { $pass = [string]$ac.$id.pass }
        else {
          $ac | Add-Member -NotePropertyName $id -NotePropertyValue ([pscustomobject]@{ pass = $pass; zones = @() }) -Force
          H-AcctSave $ac
        }
        $resp = '{"success":true,"id":"' + $id + '","pass":"' + $pass + '"' + $tail
        H-Log "register -> id=$id"
      }
      if ($type -eq 3) {
        # rpcLogin {id, email, pass, zone}: check the credentials and bind the account to a zone
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $rq = $null; try { $rq = $json | ConvertFrom-Json } catch {}
        $id = [string]$rq.id; if (-not $id) { $id = [string]$rq.email }
        $pass = [string]$rq.pass
        $ac = H-AcctLoad
        $bad = $false
        if (-not $id) { $bad = $true }
        elseif (-not (H-Has $ac $id)) {
          $ac | Add-Member -NotePropertyName $id -NotePropertyValue ([pscustomobject]@{ pass = $pass; zones = @() }) -Force
          H-AcctSave $ac
        } elseif ([string]$ac.$id.pass -and $pass -and [string]$ac.$id.pass -ne $pass) { $bad = $true }
        if ($bad) {
          $resp = '{"success":false,"reason":"str_account_password_error"' + $tail
          H-Log "login refused id=$id"
        } else {
          $script:acct = $id
          $z = H-AcctZone $ac $id ([int]$rq.zone)
          $script:cz = [int]$z
          $resp = '{"success":true,"id":"' + $id + '","zone":' + [int]$z + ',"pass":"' + $pass + '"' + $tail
          H-Log "login id=$id -> zone $z state=$(H-StatePath)"
        }
      }
      $isLogin97 = ([string]$json -match '"zone"|"token"|"deviceId"')
      if ($type -eq 97 -and -not $isLogin97) {
        # wire 97 without any login field is rpcGetPvpHistory (social view, rob tab), NOT the
        # login (1121 -> 97): it must never touch the current zone, or opening the social view
        # silently switches the save back to zone 1.
        $resp = '{"success":true,"fights":[],"rivals":[],"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        H-Log "pvp history (empty)"
      }
      if (($type -eq 97 -or $type -eq 1121) -and $isLogin97) {
        $rid = '10001'; $rtok = 'fake_session_10001'; $rname = 'wxqtest01'; $rzone = 1; $rguest = 'false'
        try {
          $rq = $json | ConvertFrom-Json
          if ($rq.id) { $rid = [string]$rq.id }
          if ($rq.token) { $rtok = [string]$rq.token }
          if ($rq.sessionId) { $rtok = [string]$rq.sessionId }
          if ($rq.loginName) { $rname = [string]$rq.loginName }
          elseif ($rq.id) { $rname = [string]$rq.id }
          if ($rq.zone) { $rzone = [int]$rq.zone }
          $script:cz = $rzone
          H-Log "zone -> $rzone state=$(H-StatePath)"
          if ($rq.isGuest -ne $null) { $rguest = ([string]$rq.isGuest).ToLower() }
        } catch {}
        $resp = '{"success":true,"id":"' + $rid + '","userId":"' + $rid + '","loginName":"' + $rname + '","sessionId":"' + $rtok + '","token":"' + $rtok + '","isGuest":' + $rguest + ',"zone":' + $rzone + ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        H-Log "login reply: $resp"
      }

      $payload = [System.Text.Encoding]::UTF8.GetBytes($resp)
      if ($sendEnc -eq 2) { $payload = H-RC4 $payload }
      $len2 = 11 + $payload.Length
      $hdr = New-Object byte[] 11
      $hdr[0] = ($len2 -shr 24) -band 0xFF
      $hdr[1] = ($len2 -shr 16) -band 0xFF
      $hdr[2] = ($len2 -shr 8) -band 0xFF
      $hdr[3] = $len2 -band 0xFF
      $hdr[4] = ($sendNumber -shr 24) -band 0xFF
      $hdr[5] = ($sendNumber -shr 16) -band 0xFF
      $hdr[6] = ($sendNumber -shr 8) -band 0xFF
      $hdr[7] = $sendNumber -band 0xFF
      $hdr[8] = ($type -shr 8) -band 0xFF
      $hdr[9] = $type -band 0xFF
      $hdr[10] = $sendEnc
      $stream.Write($hdr, 0, 11)
      $stream.Write($payload, 0, $payload.Length)
      $stream.Flush()
      H-Log "TX number=$sendNumber type=$type enc=$sendEnc json=$resp"
    }
  } catch {
    H-Log "CLOSE $($_.Exception.Message)"
    # a client that simply hangs up is normal; no need to dump a stack for it
    if (-not $_.Exception.Message.StartsWith('EOF ')) {
      try { H-Log "CTX type=$type json=$json" } catch {}
      try { H-Log "STACK`n$($_.ScriptStackTrace)" } catch {}
    }
  }
  try { $sock.Close() } catch {}
}

"" | Set-Content -Path $Log -Encoding utf8
$listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Any, $Port)
$listener.Start()
LogLine "listening on $Port (concurrent)"

$StateFile = Join-Path $PSScriptRoot 'state.json'
$EquipTids = @()
try {
  $eqDb = Join-Path (Split-Path $PSScriptRoot -Parent) 'build\mly\assets\files\equips.db'
  $eqTxt = [System.Text.Encoding]::GetEncoding(28591).GetString([System.IO.File]::ReadAllBytes($eqDb))
  $EquipTids = @([regex]::Matches($eqTxt, 'E[ABCD]\d{3}') | ForEach-Object { $_.Value } | Select-Object -Unique)
} catch {}
$HeroTids = @()
try {
  $hDb = Join-Path (Split-Path $PSScriptRoot -Parent) 'build\mly\assets\files\heroes.db'
  $hTxt = [System.Text.Encoding]::GetEncoding(28591).GetString([System.IO.File]::ReadAllBytes($hDb))
  $hDir = Join-Path (Split-Path $PSScriptRoot -Parent) 'build\mly\assets\files\heroes'
  # only heroes whose sprite sheet ships in the apk: a missing plist crashes the client natively
  $HeroTids = @([regex]::Matches($hTxt, 'H[ABCD]\d{3}') | ForEach-Object { $_.Value } | Select-Object -Unique | Where-Object { Test-Path (Join-Path $hDir ($_ + '_image.plist')) })
} catch {}
# decoded hero cfg (tools\cfgdump.ps1 heroes): real stats and pick weights
$HeroCfg = @{}
try {
  $hCfgFile = Join-Path (Split-Path $PSScriptRoot -Parent) 'decomp\cfg\heroes.txt'
  foreach ($line in [System.IO.File]::ReadAllLines($hCfgFile)) {
    $p = $line.Split("`t", 2)
    if ($p[0] -match '^H[ABCD]\d{3}$') { $HeroCfg[$p[0]] = ($p[1] | ConvertFrom-Json) }
  }
  if ($HeroCfg.Count -gt 0) { $HeroTids = @($HeroTids | Where-Object { $HeroCfg[$_] -and [int]$HeroCfg[$_].pickChance -gt 0 }) }
} catch {}
# official numbers for the four "wuxue zongshi" heroes (update notice saved in notes\web\zixia_news152985):
# base hp/ap/mp/dex/dp/zhenqi, then growth per level in the same order. The apk cfg only has placeholders.
$zongshi = @{
  'HA051' = @(600, 402, 528, 523, 166, 109, 17.6, 5.1, 15.2, 15.3, 0.8, 2)     # Huang Chang
  'HA053' = @(497, 482, 0, 446, 108, 109, 13.1, 18.3, 0, 17.2, 1.632, 2)       # Qingqing
  'HA056' = @(546, 428, 624, 679, 156, 109, 8.3, 4.8, 17.1, 17.8, 0.6, 2)      # Sanbao eunuch
  'HA062' = @(1152, 310, 576, 454, 166, 109, 21.1, 6.9, 11.4, 6.32, 1.36, 2)   # Jiushen
}
foreach ($k in $zongshi.Keys) {
  $c = $HeroCfg[$k]
  if (-not $c) { continue }
  $v = $zongshi[$k]
  $c.hp = $v[0]; $c.ap = $v[1]; $c.mp = $v[2]; $c.dex = $v[3]; $c.dp = $v[4]; $c.zhenqi = $v[5]
  $c.growth.hp = $v[6]; $c.growth.ap = $v[7]; $c.growth.mp = $v[8]; $c.growth.dex = $v[9]; $c.growth.dp = $v[10]; $c.growth.zhenqi = $v[11]
}
LogLine "state=$StateFile equipTids=$($EquipTids.Count) heroTids=$($HeroTids.Count) heroCfg=$($HeroCfg.Count)"

$pool = [runspacefactory]::CreateRunspacePool(1, 16)
$pool.Open()

while ($true) {
  $client = $listener.AcceptTcpClient()
  LogLine "CONNECT $($client.Client.RemoteEndPoint)"
  $ps = [powershell]::Create()
  $ps.RunspacePool = $pool
  [void]$ps.AddScript($script:handler).AddArgument($client).AddArgument($Log).AddArgument($VariantFile).AddArgument($KEY).AddArgument($StateFile).AddArgument($EquipTids).AddArgument($HeroTids).AddArgument($HeroCfg)
  [void]$ps.BeginInvoke()
}

