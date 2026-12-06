param(
  [int]$Port = 8081,
  [string]$Log = "C:\Users\leebj\Documents\Claude\wuxia-q\notes\server.log",
  [string]$VariantFile = "C:\Users\leebj\Documents\Claude\wuxia-q\notes\variant.txt"
)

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
  function H-ArenaJ($st) {
    $sw = 0; if ($st.PSObject.Properties.Name -contains 'shengwang') { $sw = [int]$st.shengwang }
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
  function H-Load {
    if (Test-Path $stateFile) {
      try {
        $o = (Get-Content $stateFile -Raw | ConvertFrom-Json)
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
          foreach ($listName in @('skills', 'forms')) {
            if (-not ($o.PSObject.Properties.Name -contains $listName)) { $o | Add-Member -NotePropertyName $listName -NotePropertyValue @() }
          }
          if (-not ($o.PSObject.Properties.Name -contains 'vipLevel')) { $o | Add-Member -NotePropertyName vipLevel -NotePropertyValue 26 }
          # innate (talent) skill levels by hero tid, read by H-HeroJ
          $script:tlv = $o.tlv
          # training-ground gains by hero tid (hero.xiulian_status) and the prestige (arena.score) they cost
          $script:xst = $o.xst
          if (-not ($o.PSObject.Properties.Name -contains 'shengwang')) { $o | Add-Member -NotePropertyName shengwang -NotePropertyValue 10000000 }
          H-SidsRefresh $o
          return $o
        }
      } catch {}
    }
    # new save: 1,000,000 credits and the top VIP level (26 = GM6; the client shows GM level = vipLevel - 20)
    return [pscustomobject]@{ hero = ''; level = 71; exp = 0; coins = 100000; credits = 1000000; vipLevel = 26; heroLevel = 220; heroExp = 0; nextEquipId = 1; fights = 0; levels = @(); equips = @(); xheroes = @(); items = [pscustomobject]@{}; souls = [pscustomobject]@{}; hlv = [pscustomobject]@{}; hexp = [pscustomobject]@{}; slots = @(); parts = [pscustomobject]@{}; koujues = [pscustomobject]@{}; gems = [pscustomobject]@{}; tlv = [pscustomobject]@{}; xst = [pscustomobject]@{}; shengwang = 10000000; skills = @(); forms = @() }
  }
  # bags (state.items / state.souls) are objects: tid -> count
  function H-BagGet($bag, $tid) {
    if ($bag -and ($bag.PSObject.Properties.Name -contains $tid)) { return [int]$bag.$tid }
    return 0
  }
  function H-BagSet($bag, $tid, $n) {
    if ($bag.PSObject.Properties.Name -contains $tid) {
      if ($n -le 0) { $bag.PSObject.Properties.Remove($tid) } else { $bag.$tid = [int]$n }
    } elseif ($n -gt 0) { $bag | Add-Member -NotePropertyName $tid -NotePropertyValue ([int]$n) }
  }
  function H-BagJ($bag) {
    $parts = @()
    if ($bag) { foreach ($p in $bag.PSObject.Properties) { if ([int]$p.Value -gt 0) { $parts += ('"' + $p.Name + '":{"tid":"' + $p.Name + '","count":' + [int]$p.Value + '}') } } }
    return '{' + ($parts -join ',') + '}'
  }
  # one row of a decoded config dump (decomp\cfg\<name>.txt, lines "key<TAB>json")
  $rootDir = Split-Path (Split-Path $stateFile -Parent) -Parent
  # each dump is read once per connection into a key -> raw json dictionary
  $cfgCache = @{}
  $rng = New-Object System.Random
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
    if ($r) { try { return ($r | ConvertFrom-Json) } catch { return $null } }
    return $null
  }
  function H-J($o) {
    if ($null -eq $o) { return '{}' }
    return (ConvertTo-Json -InputObject $o -Compress -Depth 5)
  }
  # hero object; stats come from the decoded cfg (decomp\cfg\heroes.txt): base + growth * (level - 1).
  # Without the cfg dump, fall back to generic per-grade numbers.
  function H-HeroJ($tid, $id, $level, $exp, $eids, $bonus) {
    if (-not $eids) { $eids = '[]' }
    $n = [int]$level - 1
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
    if ($bonus) {
      if ($bonus['hp']) { $hp = $hp + [int]$bonus['hp'] }
      if ($bonus['ap']) { $ap = $ap + [int]$bonus['ap'] }
      if ($bonus['mp']) { $mp = $mp + [int]$bonus['mp'] }
      if ($bonus['dex']) { $dex = $dex + [int]$bonus['dex'] }
      if ($bonus['dp']) { $dp = $dp + [int]$bonus['dp'] }
      $val = $val + [int]$bonus['hp'] + [int]$bonus['ap'] + [int]$bonus['mp'] + [int]$bonus['dex'] + [int]$bonus['dp']
    }
    # innate skill from cfg (skillId); the detail view needs tid/level/tpLevel on it
    $skillJ = '{}'
    # the four "wuxue zongshi" heroes: final art does not match the placeholder cfg, so their innate
    # skills follow the art (HA051 Huang Chang, HA053 Qingqing, HA056 Sanbao eunuch)
    $skillFix = @{ 'HA051' = 'SA007'; 'HA053' = 'SC700'; 'HA056' = 'SA013' }
    $skTid = ''
    if ($c -and $c.skillId) { $skTid = [string]$c.skillId }
    if ($skillFix.ContainsKey([string]$tid)) { $skTid = $skillFix[[string]$tid] }
    if ($skTid) {
      # the innate skill is a full skill object (benefit/growth/weight/power/value): the skill detail popup
      # calls setPower on it. Its level lives in the save's tlv bag (hero tid -> level).
      $tl = 1
      if ($script:tlv -and ($script:tlv.PSObject.Properties.Name -contains [string]$tid)) { $tl = [int]$script:tlv.([string]$tid) }
      $skillJ = (H-SkillJ ([pscustomobject]@{ id = ('SK' + $tid); tid = $skTid; level = $tl })).Replace('"hid":""', ('"hid":"' + $tid + '"'))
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
    return '{"id":"' + $tid + '","tid":"' + $tid + '","level":' + $level + ',"exp":' + $exp + ',"tpLevel":0,"star":1,"hp":' + $hp + ',"ap":' + $ap + ',"mp":' + $mp + ',"dex":' + $dex + ',"dp":' + $dp + ',"zhenqi":' + $zq + ',"wuxing":' + $wx + ',"hr":' + $hr + ',"dr":' + $dr + ',"crr":' + $crr + ',"chr":' + $chr + ',"cm":' + $cm + ',"value":' + $val + ',"eids":' + $eids + ',"biguan":{"stage":0,"level":0,"exp":0,"last3rdAdd":0},"awake":{"normal_level":0,"perfect_level":0,"marriages":{}},"equip_suits":{},"xiulian_status":' + $xsJ + ',"rendu":{"ren_tp":1,"ren_level":0,"du_tp":1,"du_level":0,"ex_benefit":{}},"sids":' + $sidsJ + ',"skill":' + $skillJ + ',"jingluos":{},"jingluos_biguan":{}}'
  }
  # ids of the equips worn by one hero: the client's equip list checks hero.eids
  function H-Eids($st, $tid) {
    $p = @()
    foreach ($e in @($st.equips)) { if ($e -and $e.hid -and ([string]$e.hid -eq [string]$tid)) { $p += ('"' + $e.id + '"') } }
    return '[' + ($p -join ',') + ']'
  }
  # sum of the worn equips' main attribute, added on top of the hero's own stats
  function H-EquipBonus($st, $tid) {
    $b = @{}
    foreach ($e in @($st.equips)) {
      if ($e -and $e.hid -and ([string]$e.hid -eq [string]$tid) -and $e.mt -and $e.attr) {
        $k = [string]$e.mt
        if ($k -eq 'hp' -or $k -eq 'ap' -or $k -eq 'mp' -or $k -eq 'dex' -or $k -eq 'dp') { $b[$k] = ([int]$b[$k] + (H-EquipMain $e)) }
      }
    }
    return $b
  }
  # extra heroes (hero picks / hires) are stored as plain tids; their level/exp live in the hlv / hexp bags
  function H-HeroX($tid, $idx) {
    $lv = 1; $ex = 0
    try { $s2 = H-Load; $lv = [Math]::Max(1, (H-BagGet $s2.hlv $tid)); $ex = H-BagGet $s2.hexp $tid } catch {}
    return (H-HeroJ $tid ($idx + 2) $lv $ex (H-Eids $s2 $tid) (H-EquipBonus $s2 $tid))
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
    if ($cr -and $cr.maxHeroLevel) { $cap = [int]$cr.maxHeroLevel }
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
    if ([string]$tid -eq [string]$st.hero) { return (H-HeroJ $st.hero 1 $st.heroLevel $st.heroExp (H-Eids $st $st.hero) (H-EquipBonus $st $st.hero)) }
    $i = [array]::IndexOf(@($st.xheroes), [string]$tid)
    if ($i -lt 0) { return $null }
    return (H-HeroJ $tid ($i + 2) ([Math]::Max(1, (H-BagGet $st.hlv $tid))) (H-BagGet $st.hexp $tid) (H-Eids $st $tid) (H-EquipBonus $st $tid))
  }
  # deployed slots: 7 entries, owned tid or null; slot 1 defaults to the main hero
  function H-Slots($st) {
    $owned = @($st.hero) + @($st.xheroes)
    $out = @()
    $src = @($st.slots)
    for ($i = 0; $i -lt 7; $i++) {
      $v = $null
      if ($i -lt $src.Count -and $src[$i] -and ($owned -contains [string]$src[$i]) -and ($out -notcontains [string]$src[$i])) { $v = [string]$src[$i] }
      $out += , $v
    }
    if (-not ($out | Where-Object { $_ }) -and $st.hero) { $out[0] = [string]$st.hero }
    return , $out
  }
  function H-SlotsJ($slots) {
    $p = @()
    foreach ($s in $slots) { if ($s) { $p += ('"' + $s + '"') } else { $p += 'null' } }
    return '[' + ($p -join ',') + ']'
  }
  function H-Save($st) {
    (ConvertTo-Json -InputObject $st -Depth 6 -Compress) | Set-Content -Path $stateFile -Encoding ascii
  }
  function H-Chief($st) {
    $vip = 0; if ($st.vipLevel) { $vip = [int]$st.vipLevel }
    return '{"id":"10001","name":"\u65e0\u540d\u4fa0\u5ba2","level":' + $st.level + ',"exp":' + $st.exp + ',"coins":' + $st.coins + ',"gold":' + $st.credits + ',"credits":' + $st.credits + ',"vipLevel":' + $vip + ',"quanyizhi":0,"quanyizhi_total":0,"quanyizhi_can_use":0,"quanyizhi_consume":0,"lastChangeTime":0,"ren_money":0,"du_money":0,"zone":1,"tili":100,"yuanqi":100,"qiyuLvups":[],"qiyuLvupsMax":0,"collectedQiyuLvups":[],"chickenEatStatus":{}}'
  }
  function H-Hero($st) {
    return (H-HeroJ $st.hero 1 $st.heroLevel $st.heroExp (H-Eids $st $st.hero) (H-EquipBonus $st $st.hero))
  }
  function H-EquipLv($e) {
    if ($e.PSObject.Properties.Name -contains 'lv' -and [int]$e.lv -gt 1) { return [int]$e.lv }
    return 1
  }
  function H-EquipMain($e) {
    return [int][Math]::Round([double]$e.attr + [double]$e.grow * ((H-EquipLv $e) - 1))
  }
  function H-Equip($e) {
    $hid = ''; if ($e.hid) { $hid = [string]$e.hid }
    if ($e.mt) {
      # real equip (cfg numbers): one main attribute, the cfg benefit list
      $ben = '{}'; if ($e.ben) { $ben = [string]$e.ben }
      $b = '{"' + $e.mt + '":' + $e.attr + '}'
      # strengthening: main attribute = base + growth x (level - 1), value grows by the cfg valueAdded
      $lv = H-EquipLv $e
      $mb = '{"' + $e.mt + '":' + (H-EquipMain $e) + '}'
      $val = [int]$e.value
      if ($lv -gt 1) { $ec = H-CfgRow 'equips' $e.tid; if ($ec -and $ec.valueAdded) { $val = $val + [int]$ec.valueAdded * ($lv - 1) } }
      return '{"id":"' + $e.id + '","tid":"' + $e.tid + '","level":' + $lv + ',"value":' + $val + ',"tpLevel":0,"hid":"' + $hid + '","base":' + $b + ',"growth":{"' + $e.mt + '":' + $e.grow + '},"mainBenefit":' + $mb + ',"benefit":' + $ben + ',"suitWith":[{"lock":false,"eid":"","zid":"","connectBenefit":0,"activeBenefit":0},{"lock":true,"eid":"","zid":"","connectBenefit":0,"activeBenefit":0},{"lock":true,"eid":"","zid":"","connectBenefit":0,"activeBenefit":0}],"gems":[{"unlocked":true},{"unlocked":false},{"unlocked":false}]}'
    }
    $a = '{"hp":' + $e.attr + ',"ap":' + $e.attr + ',"mp":' + $e.attr + ',"dex":' + $e.attr + ',"dp":' + $e.attr + ',"hr":' + $e.attr + ',"dr":' + $e.attr + ',"chr":' + $e.attr + ',"crr":' + $e.attr + ',"cm":' + $e.attr + '}'
    $g = '{"hp":1,"ap":1,"mp":1,"dex":1,"dp":1,"hr":1,"dr":1,"chr":1,"crr":1,"cm":1}'
    return '{"id":"' + $e.id + '","tid":"' + $e.tid + '","level":1,"value":' + $e.value + ',"tpLevel":0,"hid":"' + $hid + '","base":' + $a + ',"growth":' + $g + ',"mainBenefit":' + $a + ',"benefit":{},"suitWith":[{"lock":false,"eid":"","zid":"","connectBenefit":0,"activeBenefit":0},{"lock":true,"eid":"","zid":"","connectBenefit":0,"activeBenefit":0},{"lock":true,"eid":"","zid":"","connectBenefit":0,"activeBenefit":0}],"gems":[{"unlocked":true},{"unlocked":false},{"unlocked":false}]}'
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
      $eq = [pscustomobject]@{ id = $id; tid = [string]$tid; value = [int]$c.value; attr = $b; mt = [string]$ma.type; grow = $g; ben = (H-J $c.benefit) }
    } else {
      $eq = [pscustomobject]@{ id = $id; tid = [string]$tid; value = 500; attr = 50 }
    }
    $st.equips = @($st.equips) + $eq
    return $eq
  }
  # skill / formation / koujue objects follow the client's own temp models (cfg numbers at level 1)
  function H-SkillJ($s) {
    $c = H-CfgRow 'skills' $s.tid
    $lv = 1; if ($s.level) { $lv = [int]$s.level }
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
      $extra = ',"benefit":{' + ($bp -join ',') + '},"growth":' + (H-J $c.growth) + ',"weight":' + [double]$c.weight + ',"power":' + [Math]::Round([double]$c.power + $gp * $n, 2) + ',"value":' + [int]([double]$c.value + $gv * $n)
    }
    return '{"id":"' + $s.id + '","tid":"' + $s.tid + '","level":' + $lv + ',"tpLevel":0,"exp":0,"bonusLevel":0,"juejiAddLevel":0,"juejiCompleted":false,"hid":"' + $(if ($s.PSObject.Properties.Name -contains 'hid' -and $s.hid) { [string]$s.hid } else { '' }) + '"' + $extra + '}'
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
  function H-KoujueJ($tid) {
    $c = H-CfgRow 'koujue' $tid
    $ben = '{}'
    if ($c -and $c.attr -and $c.levels) { $ben = '{"' + $c.attr + '":' + [double](@($c.levels)[0].minValue) + '}' }
    return '{"id":"' + $tid + '","tid":"' + $tid + '","level":1,"benefit":' + $ben + '}'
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
      $out += ('"item":{"tid":"' + $tid + '","count":' + $t + '}')
    }
    elseif ($tid -match '^E[A-D]\d') {
      for ($i = 0; $i -lt [Math]::Min($n, 50); $i++) { $out += ('"equip":' + (H-Equip (H-NewEquip $st $tid))) }
    }
    elseif ($tid -match '^S[A-D]\d') {
      for ($i = 0; $i -lt [Math]::Min($n, 50); $i++) {
        $s = [pscustomobject]@{ id = ('s' + [int]$st.nextEquipId); tid = $tid }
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
      if ((H-BagGet $st.koujues $tid) -le 0) { H-BagSet $st.koujues $tid 1 }
      $out += ('"koujue":' + (H-KoujueJ $tid))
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
      $len = ($lh[0] -shl 24) -bor ($lh[1] -shl 16) -bor ($lh[2] -shl 8) -bor $lh[3]
      if ($len -lt 11 -or $len -gt 1048576) { throw "bad length $len" }
      $rest = H-Read ($len - 4)
      $number = ($rest[0] -shl 24) -bor ($rest[1] -shl 16) -bor ($rest[2] -shl 8) -bor $rest[3]
      $type = ($rest[4] -shl 8) -bor $rest[5]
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
      if ($variant -eq 'zones' -or $variant -eq '') { $resp = '{"serverTime":' + $now + ',"resetTime":' + $now + ',"numOpenZones":1,"result":0}' }
      if ($type -eq 51) {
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
        $heroesJ = '[]'; $slotsJ = ''
        if ($st.hero) {
          $hParts = @('"' + $st.hero + '":' + (H-Hero $st))
          $xi = 0
          foreach ($x in @($st.xheroes)) { if ($x) { $hParts += ('"' + $x + '":' + (H-HeroX $x $xi)); $xi++ } }
          $heroesJ = '{' + ($hParts -join ',') + '}'
          $slotsJ = ',"slots":' + (H-SlotsJ (H-Slots $st))
        }
        $eqParts = @()
        foreach ($e in @($st.equips)) { if ($e -and $e.id) { $eqParts += ('"' + $e.id + '":' + (H-Equip $e)) } }
        $equipsJ = '{' + ($eqParts -join ',') + '}'
        $kjParts = @()
        foreach ($kp in $st.koujues.PSObject.Properties) { $kjParts += ('"' + $kp.Name + '":' + (H-KoujueJ $kp.Name)) }
        $koujuesJ = '{' + ($kjParts -join ',') + '}'
        $storyJ = 'false'; if ($st.hero) { $storyJ = 'true' }
        $record = '{"version":1,"storyPlayed":' + $storyJ + ',"campaignRaidsNum":10,"dailySignUp":{"lastTime":0},"jianzhong":{"leftNum":0},"nextPickTimes":[0,0,0],"remainPicks":[5,1,1],"firstPaidPick":{"A":true,"B":true,"firstFree":true},"tenPicksValue":0,"continuousRewards":{"rewards":{}},"ftueDone":true,"login":{"creditBonus":0,"totalLoginDays":1}}'
        $mtree = '{"in_time":0,"normal_times":0,"prayer_times":0,"left_boxes":0,"conf":{"max_times":3,"special":false,"free_times":0,"vip_free_times":0,"prayer_credits":0,"normal_credits":0,"effects":[],"week_day":0,"day_time":0}}'
        $resp = '{"success":true,"chief":' + $chief + ',"openStores":{},"record":' + $record + ',"campaigns":' + $camps + ',"moneyTree":' + $mtree + ',"jianghu":{"code":"WXQ001","invited":[],"redeemed_bonus":[],"can_redeem":[]},"summit":{"lastRankPoints":0,"lastRank":0,"rank":0,"rankPoints":0,"attPoints":0,"combatNum":0,"joinNum":0,"heroes":{},"heroines":{},"teams":[],"zhuwei":{"slots":[],"positions":[],"saved_slots":[]}},"juxian":{"soulPoint":0,"duration":0,"lastUpdateTime":0},"zhuwei":{"slots":[],"positions":[],"saved_slots":[]},"vip":{"packageItem":{},"normalItem":{},"vipItem":{},"freeHeroes":[]},"tianxia":{"no_season_config":true,"season_begin_time":0,"season_end_time":0},"xuezhan":{"totalFights":0,"stars":{},"numScrolls":{},"lastFightTime":0,"dailyLimit":0,"attGiven":{},"attributes":[],"tripleBonus":{}},"yudong":{"lastUpdateTime":0,"leftNum":0},"arena":' + (H-ArenaJ $st) + ',"xiulian":' + (H-XiulianJ $st) + ',"cantloss":{"yuanshen":0,"nextBossTid":"","curBossTid":"","bossStatus":"","nextBossSpawnTime":0,"bossExpireTime":0},"heroes":' + $heroesJ + $slotsJ + ',"items":' + (H-BagJ $st.items) + ',"limitedItems":{},"newyuekaItems":{},"equips":' + $equipsJ + ',"timedEquips":{},"skills":' + (H-ListJ $st.skills 'H-SkillJ') + ',"formations":' + (H-ListJ $st.forms 'H-FormJ') + $(if ($st.fid) { ',"currentFid":"' + [string]$st.fid + '"' } else { '' }) + ',"parts":' + (H-BagJ $st.parts) + ',"doubleGems":{},"soulStones":{},"gems":' + (H-BagJ $st.gems) + ',"koujues":' + $koujuesJ + ',"souls":' + (H-BagJ $st.souls) + ',"quests":{},"questCounters":{},"dailyQuests":{},"dailyQuestCounters":{},"oldPlayerQuests":{},"oldPlayerCounters":{},"friends":[],"rivals":[],"mails":[],"fights":[],"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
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
            $st.credits = [int64]$st.credits - $cost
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
            $st.credits = [int64]$st.credits - $cost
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
            $st.credits = [int64]$st.credits - $cost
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
            $st.credits = [int64]$st.credits - $cost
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
        foreach ($e in @($st.equips)) {
          if ($e -and [string]$e.id -eq $eid) {
            if (-not $hid -and $e.hid) { $hid = [string]$e.hid }
            if (-not $hid) { $hid = [string]$st.hero }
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
      if ($type -eq 60 -and $json -match '"eid"' -and $json -notmatch '"tid"') {
        # take an equip off its hero: {eid}; same reply shape as wearing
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
        $resp = '{"success":true,"equip":' + $eqJ + ',"equips":[' + $eqJ + '],"hero":' + $heroJ + ',"chief":' + (H-Chief $st) + $tail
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
          $keep = @()
          foreach ($x in @($st.skills)) {
            if (-not $x) { continue }
            if ($consumes -contains [string]$x.id) { $lv = $lv + 1 } else { $keep += $x }
          }
          if ($lv -gt 100) { $lv = 100 }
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
          $keep = @()
          foreach ($x in @($st.skills)) {
            if (-not $x) { continue }
            $isC = ($consumes -contains [string]$x.id)
            if ($isC -and [string]$x.id -ne $sid) { $lv = $lv + 1 }
            else { $keep += $x }
          }
          if ($lv -gt 100) { $lv = 100 }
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
            $left = (H-BagGet $st.items 'ID016') - 1
            H-BagSet $st.items 'ID016' $left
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
          $st.shengwang = [Math]::Max(0, [int]$st.shengwang - [int]$it.shengwang_cost)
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
        # refresh the 3 exercises: always free (no countdown, no item/credit cost)
        $tail = ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        $st = H-Load
        H-XiulianRoll $st
        H-Save $st
        $resp = '{"success":true,"xiulian":' + (H-XiulianJ $st) + ',"arena":' + (H-ArenaJ $st) + ',"credits":' + [int]$st.credits + ',"item":null' + $tail
        H-Log "xiulian refresh -> $(@($st.xl.arr) -join ',')"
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
            $st.coins = [int]$st.coins - $spent
            H-Save $st
            $extra = ''
            if ($eq.hid) { $hj = H-HeroAny $st ([string]$eq.hid); if ($hj) { $extra = ',"hero":' + $hj + ',"heroes":[' + $hj + ']' } }
            $resp = '{"success":true,"coins":' + $spent + ',"levelCoinList":[' + ($lcl -join ',') + '],"equip":' + (H-Equip $eq) + $extra + $tail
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
          $resp = '{"success":true,"coins":' + $gain + $extra + $tail
          H-Log "sell equip eid=$eid +$gain coins"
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
        if (-not $hc -or -not $hasArt -or ($owned -contains $htid) -or $have -lt [int]$hc.hireSouls) {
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
      if ($type -eq 73) {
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
        $heroUps = @{}
        foreach ($s in $slots) { if ($s) { $heroUps[$s] = (H-AddHeroExp $st $s $addHeroExp) } }
        $key = $zid + '|' + $lid + '|3'
        if (@($st.levels) -notcontains $key) { $st.levels = @($st.levels) + $key }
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
        $camp = '{"tid":"' + $zid + '","levels":{"' + $lid + '":{"tid":"' + $lid + '","rating":3,"lastTime":' + $now + ',"numLeft":99}},"tiliEaten":{}}'
        # ---- battle display: units sorted by dex each round, random normal attack vs skill ----
        $bt = @()
        for ($bi = 0; $bi -lt 7; $bi++) {
          $t = $slots[$bi]
          if ($t) {
            $hj = H-HeroAny $st ([string]$t)
            $o = $hj | ConvertFrom-Json
            $sk = ''
            if ($o.skill -and $o.skill.tid) { $sk = [string]$o.skill.tid }
            if ($o.xiulian_status) { foreach ($xa in @('hp', 'dex', 'ap', 'dp')) { $o.$xa = [int]$o.$xa + [int]$o.xiulian_status.$xa } }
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
            $hj = H-HeroJ $enemyTids[$bi] ($bi + 2) 1 0 '[]' @{}
            $o = $hj | ConvertFrom-Json
            $esk = ''
            if ($o.skill -and $o.skill.tid) { $esk = [string]$o.skill.tid }
            $bt += [pscustomobject]@{ side = 2; slot = ($bi + 1); hp = [int]$o.hp; dex = [int]$o.dex; ap = [int]$o.ap; dp = [int]$o.dp; sk = $esk; j = ('"' + [string]$enemyTids[$bi] + '"') }
          }
        }
        $hpNow = @{}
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
            $targets = @($bt | Where-Object { $_.side -ne $a.side -and $hpNow["$($_.side):$($_.slot)"] -gt 0 })
            if ($targets.Count -eq 0) { break }
            $tg = $targets[$rnd.Next($targets.Count)]
            $kind = 'normal'
            if ($a.sk -and $rnd.Next(100) -lt 35) { $kind = $a.sk }
            $thp = $hpNow["$($tg.side):$($tg.slot)"]
            # target entry = [slot, dmg, hpAfter (<0 = dead), maxHp, hdcr flags, attackerHp, attackerMaxHp]
            # hdcr is a STRING of flags: 1=hit(0=dodge) 2=crit 3=huajie 4=random 5=lianji 6=xixue 7=zhansha ...
            $crit = '0'
            if ($rnd.Next(100) -lt 20) { $crit = '1' }
            # damage = attack (+-10%) minus half the target's defence, at least 15% of attack;
            # a skill hits x1.6, a crit x1.5
            $dmg = [Math]::Max($a.ap * 0.15, $a.ap * (0.9 + 0.2 * $rnd.NextDouble()) - $tg.dp * 0.5)
            if ($kind -ne 'normal') { $dmg = $dmg * 1.6 }
            if ($crit -eq '1') { $dmg = $dmg * 1.5 }
            $dmg = [Math]::Max(1, [int]$dmg)
            if ($a.side -eq 1) {
              # the player always wins: from round 4 on every hit of ours finishes its target
              if ($r -ge 4 -and $dmg -lt $thp) { $dmg = $thp }
              if ($dmg -ge $thp) { $dmg = $thp + [Math]::Max(1, [int]($tg.hp * 0.1 * $rnd.NextDouble())) }
            } else {
              # ... and the enemy never lands a killing blow (target keeps at least 1 hp)
              if ($dmg -ge $thp) { $dmg = [Math]::Max(0, $thp - 1) }
            }
            $after = $thp - $dmg
            $hpNow["$($tg.side):$($tg.slot)"] = $after
            $kindJ = '"normal"'
            if ($kind -ne 'normal') { $kindJ = '"' + $kind + '"' }
            $hdcr = '"1' + $crit + '0000000000000"'
            $acts += '[' + $a.side + ',' + $kindJ + ',' + $a.slot + ',[[' + $tg.slot + ',' + $dmg + ',' + $after + ',' + $tg.hp + ',' + $hdcr + ',' + $ahp + ',' + $a.hp + ']]]'
          }
          if ($acts.Count -gt 0) { $roundsJ += '[' + ($acts -join ',') + ']' }
        }
        $h1 = @(); for ($bi = 0; $bi -lt 7; $bi++) { $u = $bt | Where-Object { $_.side -eq 1 -and $_.slot -eq ($bi + 1) }; if ($u) { $h1 += $u.j } else { $h1 += 'null' } }
        $h2 = @(); for ($bi = 0; $bi -lt 7; $bi++) { $u = $bt | Where-Object { $_.side -eq 2 -and $_.slot -eq ($bi + 1) }; if ($u) { $h2 += $u.j } else { $h2 += 'null' } }
        $bar1 = @(); foreach ($x in $h1) { if ($x -eq 'null') { $bar1 += 'null' } else { $bar1 += '1' } }
        $bar2 = @(); foreach ($x in $h2) { if ($x -eq 'null') { $bar2 += 'null' } else { $bar2 += '1' } }
        $heroesJ = '[[' + ($h1 -join ',') + '],[' + ($h2 -join ',') + ']]'
        $barJ = '[[' + ($bar1 -join ',') + '],[' + ($bar2 -join ',') + ']]'
        $roundsStr = '[' + ($roundsJ -join ',') + ']'
        $resp = '{"success":true,"win":1,"star":3,"chiefBonus":{"coins":' + $addCoins + ',"exp":' + $addExp + '},"chief":' + (H-Chief $st) + ',"chiefLevelUp":' + $chiefUp + ',"updatedHeroes":' + $heroJ + ',"heroExps":' + $heroExpsJ + ',"levelUpHeroes":' + $lvHeroJ + ',"enemyName":"str_' + $lid + '_name","heroes":' + $heroesJ + ',"neiliHeroes":[[],[]],"initLifeBar":' + $barJ + ',"rounds":' + $roundsStr + ',"campaign":' + $camp + ',"campaignRaidsNum":10,"bonus":[{' + $drop + '}],"str_bonus":[],"teaching":[],"combatNum":1,"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        H-Log "pve combat reply zid=$zid lid=$lid raidType=$raid drops: $dropLog chiefLv=$($st.level) heroLv=$($st.heroLevel)"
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
        $resp = '{"success":true,"slots":' + (H-SlotsJ $st.slots) + ',"serverTime":' + $now + ',"resetTime":' + $now + ',"result":0}'
        H-Log "set slots -> $(H-SlotsJ $st.slots)"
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
        if ($target -and $cons.Count -gt 0) {
          $lv = 1; if ($target.level) { $lv = [int]$target.level }
          $target | Add-Member -NotePropertyName level -NotePropertyValue ($lv + $cons.Count) -Force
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
      if ($type -eq 97 -or $type -eq 1121) {
        $rid = '10001'; $rtok = 'fake_session_10001'; $rname = 'wxqtest01'; $rzone = 1; $rguest = 'false'
        try {
          $rq = $json | ConvertFrom-Json
          if ($rq.id) { $rid = [string]$rq.id }
          if ($rq.token) { $rtok = [string]$rq.token }
          if ($rq.sessionId) { $rtok = [string]$rq.sessionId }
          if ($rq.loginName) { $rname = [string]$rq.loginName }
          elseif ($rq.id) { $rname = [string]$rq.id }
          if ($rq.zone) { $rzone = [int]$rq.zone }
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

