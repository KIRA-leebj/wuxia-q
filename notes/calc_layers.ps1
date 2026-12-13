$ErrorActionPreference = 'Stop'
$root = 'C:\Users\leebj\Documents\Claude\wuxia-q'
function CfgFile($name) {
  $m = @{}
  $p = Join-Path $root "decomp\cfg\$name.txt"
  foreach ($ln in [IO.File]::ReadLines($p)) {
    $i = $ln.IndexOf([char]9); if ($i -lt 0) { continue }
    try { $m[$ln.Substring(0, $i)] = ($ln.Substring($i + 1) | ConvertFrom-Json) } catch {}
  }
  return $m
}
$mar = CfgFile 'marriages'
$rendu = CfgFile 'heroRendu'
$awake = CfgFile 'heroAwake'
$heroCfg = CfgFile 'heroes'
$biguan = CfgFile 'biguan'
$koujueCfg = CfgFile 'koujue'
$skillAdd = CfgFile 'skillAddValue'
$heroines = CfgFile 'heroines'
$heroineEquips = CfgFile 'heroineEquips'
$xeLv = CfgFile 'heroineEquipsLevelup'
$main5 = @('hp','ap','mp','dex','dp')
# soul stones: split the rows like the server (atkSoul / defSoul, skip scope/random/all/basis)
$ssAttr = @{ atkSoul = @(); defSoul = @() }
foreach ($ln in [IO.File]::ReadLines((Join-Path $root 'decomp\cfg\soulstoneattrs.txt'))) {
  $i = $ln.IndexOf([char]9); if ($i -le 0) { continue }
  try { $r = $ln.Substring($i + 1) | ConvertFrom-Json } catch { continue }
  if (($r.PSObject.Properties.Name -contains 'scope') -or (@('random','all','basis') -contains [string]$r.attrName)) { continue }
  if ($r.soulType -eq 'defSoul') { $ssAttr.defSoul += $r } else { $ssAttr.atkSoul += $r }
}
$zlProps = $null
foreach ($ln in [IO.File]::ReadLines((Join-Path $root 'decomp\cfg\zhulian.txt'))) {
  if ($ln.StartsWith("props`t")) {
    $s = $ln.Substring(6)
    try { $zlProps = $s | ConvertFrom-Json } catch {
      # PS 5.1 rejects the cfg's empty-string property names; drop them like the server does
      $s = $s -replace '""\s*:\s*\{[^{}]*\}', ''
      $s = $s -replace '""\s*:\s*(null|true|false|-?[0-9]+(\.[0-9]+)?|"[^"]*")', ''
      $s = $s -replace ',\s*,', ',' -replace '\{\s*,', '{' -replace ',\s*\}', '}'
      try { $zlProps = $s | ConvertFrom-Json } catch { $zlProps = $null }
    }
    break
  }
}

function KVal($tid, $inst, $lv) {
  $c = $koujueCfg[$tid]
  if (-not $c -or -not $c.attr -or -not $c.levels) { return 0.0 }
  $lvls = @($c.levels)
  $idx = [Math]::Min($lv - 1, $lvls.Count - 1); if ($idx -lt 0) { return 0.0 }
  $mn = [double]$lvls[$idx].minValue; $mx = [double]$lvls[$idx].maxValue
  if ($mx -le $mn) { return $mn }
  $h = 0
  foreach ($ch in ([string]$inst).ToCharArray()) { $h = ($h * 31 + [int][char]$ch) % 100003 }
  $r = 0.85 + (($h % 16) / 100.0)
  $v = $mn + ($mx - $mn) * $r
  if ([string]$c.type -eq 'percent') { return [Math]::Round($v, 4) }
  return [Math]::Round($v)
}
function XeRatio($c) {
  if (-not $c) { return 1.0 }
  $tab = $xeLv['ratio']; if (-not $tab) { return 1.0 }
  $r = 1.0
  $g = [string]$c.grade; $t = [string]$c.type
  if ($g -and $tab.PSObject.Properties.Name -contains $g) { $r *= [double]$tab.$g }
  if ($t -and $tab.PSObject.Properties.Name -contains $t) { $r *= [double]$tab.$t }
  return $r
}
function HeroLayers($tid, $h, $equips, $save) {
  $r = @{}; $f = @{}
  $src = [ordered]@{}
  foreach ($a in @('hp','ap','mp','dex','dp','hr','dr','chr','crr','cm','lianji','xixue','zhansha','podan','tuxi','hunhou','huti','poji','houjia','jianding','hard','random','skill_add_rate','skill_add_ap')) { $r[$a]=0.0; $f[$a]=0.0 }
  function SnapF($h) { $s=@{}; foreach ($k in $h.Keys) { $s[$k]=$h[$k] }; return $s }
  function DiffF($before, $h) { $d=@{}; foreach ($k in $h.Keys) { $v=$h[$k]-[double]$before[$k]; if ($v -ne 0) { $d[$k]=$v } }; return $d }
  function AR($h,$k,$v) { if ($h.ContainsKey($k)) { $h[$k] += [double]$v } }
  function AF($h,$k,$v) { if ($h.ContainsKey($k)) { $h[$k] += [double]$v } }
  # ---- equipment (gamedata already carries the computed numbers) ----
  $eqMain=@{}; $eqBenR=@{}; $eqBenF=@{}; $eqGems=@{}; $eqZlR=@{}; $eqZlF=@{}
  $wornT = @(); foreach ($eid in @($h.eids)) { $e=$equips.$eid; if ($e) { $wornT += [string]$e.tid } }
  foreach ($eid in @($h.eids)) {
    $e = $equips.$eid; if (-not $e) { continue }
    if ($e.mainBenefit) { foreach ($pp in $e.mainBenefit.PSObject.Properties) { $eqMain[$pp.Name] = [double]$eqMain[$pp.Name] + [double]$pp.Value } }
    if ($e.benefit) { foreach ($pp in $e.benefit.PSObject.Properties) { if ($main5 -contains $pp.Name) { $eqBenR[$pp.Name] = [double]$eqBenR[$pp.Name] + [double]$pp.Value } else { $eqBenF[$pp.Name] = [double]$eqBenF[$pp.Name] + [double]$pp.Value } } }
    foreach ($g in @($e.gems)) { if ($g -and $g.tid) { $eqGems[$g.tid] = [int]$eqGems[$g.tid] + 1 } }
    foreach ($s in @($e.suitWith)) {
      if (-not $s -or -not $s.zid -or -not $zlProps) { continue }
      $pc = $zlProps.($s.zid); if (-not $pc) { continue }
      $eqZlR[$pc.connectType] = [double]$eqZlR[$pc.connectType] + [double]$s.connectBenefit
      if ($wornT -contains [string]$s.eid) { $m = 1.0; if ([int]$e.level -ge 90) { $m = [int]$e.level / 90.0 }; $eqZlF[$pc.activeType] = [double]$eqZlF[$pc.activeType] + [double]$s.activeBenefit * $m }
    }
  }
  foreach ($a in $main5) { if ($eqMain[$a]) { AF $f $a $eqMain[$a] }; if ($eqBenR[$a]) { AR $r $a $eqBenR[$a] } }
  foreach ($k in $eqBenF.Keys) { AF $f $k $eqBenF[$k] }
  foreach ($k in $eqZlR.Keys) { AR $r $k $eqZlR[$k] }
  foreach ($k in $eqZlF.Keys) { AF $f $k $eqZlF[$k] }
  # ---- jingluo / special acupoints: flat ----
  foreach ($j in @($h.jingluos)) { if ($j.benefit) { foreach ($pp in $j.benefit.PSObject.Properties) { AF $f $pp.Name $pp.Value } } }
  foreach ($j in @($h.jingluos_biguan)) { if ($j.benefit) { foreach ($pp in $j.benefit.PSObject.Properties) { AF $f $pp.Name $pp.Value } } }
  # ---- biguan: stage 1 flat, stage 2 growth x n (needs $n), add list flat ----
  $gr = @{}
  $c = $heroCfg[[string]$tid]
  $ht = 'att'; if ($c.heroType) { $ht = [string]$c.heroType }
  $bg = $save.bg.$tid
  $bgFlat = @{}; $bgGr = @{}
  if ($bg) {
    $stg0 = [int]$bg.stage; $lvl0 = [int]$bg.level
    for ($s = 1; $s -le 2; $s++) {
      $rows = @($biguan[[string]$s])
      $done = 0
      if ($stg0 -gt $s) { $done = $rows.Count } elseif ($stg0 -eq $s) { $done = $lvl0 }
      if ($s -eq 2 -and $stg0 -ge 3) { $done = $rows.Count }
      if ($done -gt $rows.Count) { $done = $rows.Count }
      for ($k = 0; $k -lt $done -and $k -lt $rows.Count; $k++) {
        foreach ($pr in @($rows[$k].$ht)) {
          if ($pr -and @($pr).Count -ge 2) {
            if ($s -eq 2) { $bgGr[[string]$pr[0]] = [double]$bgGr[[string]$pr[0]] + [double]$pr[1] }
            else { $bgFlat[[string]$pr[0]] = [double]$bgFlat[[string]$pr[0]] + [double]$pr[1] }
          }
        }
      }
    }
    if ($bg.PSObject.Properties.Name -contains 'add') { foreach ($sa in @($bg.add)) { if ($sa -and $sa.name) { $bgFlat[[string]$sa.name] = [double]$bgFlat[[string]$sa.name] + [double]$sa.value } } }
  }
  # ---- soul stones ----
  $ssR=@{}; $ssF=@{}
  foreach ($st in @($save.ss)) {
    if (-not $st -or [string]$st.hid -ne [string]$tid) { continue }
    $sub = 'atkSoul'; if ([string]$st.tid -eq 'SS002') { $sub = 'defSoul' }
    foreach ($a in @($st.at)) {
      $row = $null; foreach ($p in @($ssAttr[$sub])) { if ([string]$p.tid -eq [string]$a.t) { $row = $p; break } }
      if (-not $row) { continue }
      if ([string]$row.attrType -ne 'value') { $ssR[[string]$row.attrName] = [double]$ssR[[string]$row.attrName] + [double]$a.v }
      else { $ssF[[string]$row.attrName] = [double]$ssF[[string]$row.attrName] + [double]$a.v }
    }
  }
  foreach ($k in $ssR.Keys) { AR $r $k $ssR[$k] }
  foreach ($k in $ssF.Keys) { AF $f $k $ssF[$k] }
  # ---- koujue: worn copy per deploy slot, level from kjl ----
  $kjF=@{}; $kjR=@{}
  if ($save.kjs) {
    $sl = @($save.slots); $idx = [array]::IndexOf($sl, [string]$tid)
    if ($idx -ge 0) {
      $arr = @($save.kjs)
      if ($idx -lt $arr.Count) {
        foreach ($kid in @($arr[$idx])) {
          if (-not $kid) { continue }
          $ktid = ([string]$kid -split '#')[0]
          if ($ktid -notmatch '^koujue\d') { continue }
          $kc = $koujueCfg[$ktid]; if (-not $kc -or -not $kc.attr) { continue }
          $kv = 1; if ($save.kjl -and $save.kjl.PSObject.Properties.Name -contains $ktid) { $kv = [Math]::Max(1,[int]$save.kjl.$ktid) }
          $val = KVal $ktid $kid $kv
          if ($val -le 0) { continue }
          $kk = [string]$kc.attr
          $isR = ([string]$kc.type -eq 'percent') -and ($kk -ne 'hard') -and ($kk -ne 'random')
          if ($isR) { $kjR[$kk] = [double]$kjR[$kk] + $val } else { $kjF[$kk] = [double]$kjF[$kk] + $val }
        }
      }
    }
  }
  foreach ($k in $kjR.Keys) { AR $r $k $kjR[$k] }
  foreach ($k in $kjF.Keys) { AF $f $k $kjF[$k] }
  # ---- skills: tp benefit + free attribute ----
  $skF=@{}
  $skList = @()
  $inn = ''; if ($c.skillId) { $inn = [string]$c.skillId }
  if ($tid -eq 'HA056') { $inn='SA013' }; if ($tid -eq 'HA053') { $inn='SC700' }; if ($tid -eq 'HA051') { $inn='SA007' }
  # the innate skill keeps tp / fa in the ttp / tfa bags, and those bags are keyed by the HERO
  # tid (server2.ps1 H-HeroGrow line ~1069), not by the skill tid
  $stp = 0; $sfa = $null
  if ($inn) { if ($save.ttp -and $save.ttp.PSObject.Properties.Name -contains [string]$tid) { $stp=[int]$save.ttp.([string]$tid) }; if ($save.tfa -and $save.tfa.PSObject.Properties.Name -contains [string]$tid) { $sfa=$save.tfa.([string]$tid) } ; $skList += [pscustomobject]@{ sid=$inn; tp=$stp; fa=$sfa } }
  foreach ($s in @($save.skills)) { if ($s -and [string]$s.hid -eq [string]$tid) { $skList += [pscustomobject]@{ sid=[string]$s.tid; tp=[int]$s.tp; fa=$s.fa } } }
  foreach ($s in $skList) {
    if ($s.tp -gt 0) { $av=$skillAdd[$s.sid]; if ($av -and $av.type) { $sum=0.0; $list=@($av.addValue); for ($i=0;$i -lt $s.tp -and $i -lt $list.Count;$i++){$sum+=[double]$list[$i]}; $skF[[string]$av.type]=[double]$skF[[string]$av.type]+$sum } }
    if ($s.fa -and $s.fa.type) { $skF[[string]$s.fa.type]=[double]$skF[[string]$s.fa.type]+[double]$s.fa.num }
  }
  foreach ($k in $skF.Keys) { AF $f $k $skF[$k] }
  # ---- xiulian ----
  if ($h.xiulian_status) { foreach ($pp in $h.xiulian_status.PSObject.Properties) { AF $f $pp.Name $pp.Value } }
  # ---- marriages ----
  $marR=@{}; $marF=@{}
  foreach ($mid in @($h.fmids)) { $mc=$mar[[string]$mid]; if (-not $mc -or -not $mc.benefit) { continue }; foreach ($pp in $mc.benefit.PSObject.Properties) { if ($main5 -contains $pp.Name) { $marR[$pp.Name]=[double]$marR[$pp.Name]+[double]$pp.Value } else { $marF[$pp.Name]=[double]$marF[$pp.Name]+[double]$pp.Value } } }
  foreach ($k in $marR.Keys) { AR $r $k $marR[$k] }
  foreach ($k in $marF.Keys) { AF $f $k $marF[$k] }
  # ---- rendu ----
  $rd=$save.rd.$tid; if ($rd) { $rc=$rendu[[string]$tid]; if ($rc) { foreach ($u in @('ren','du')) { $tp=[int]$rd.($u+'_tp'); $lvl=[int]$rd.($u+'_level'); $pages=@($rc.$u); for ($p=1;$p -le $tp -and $p -le $pages.Count;$p++) { $n=6; if ($p -eq $tp) { $n=$lvl }; $ent=@($pages[$p-1]); for ($k=0;$k -lt $n -and $k -lt $ent.Count;$k++) { $it=$ent[$k]; if ($it) { $isR = ([string]$it.type -ne 'v'); if ($isR) { AR $r $it.att $it.value } else { AF $f $it.att $it.value } } } } } } }
  # ---- awake ----
  $aw=$save.aw.$tid; if ($aw) { $ac=$awake[[string]$tid]; if ($ac) { $an=[int]$aw.n; $ap2=[int]$aw.p; $nb=@($ac.normalBonus); for ($k=0;$k -lt $an -and $k -lt $nb.Count;$k++) { foreach ($b in @($nb[$k].bonus)) { if (-not $b) { continue }; $isR=([string]$b.type -ne 'v'); if ($isR) { AR $r $b.att $b.value } else { AF $f $b.att $b.value } } }; $pb=@($ac.perfectBonus); for ($k=0;$k -lt $ap2 -and $k -lt $pb.Count;$k++) { foreach ($b in @($pb[$k])) { if ($b) { $isR=([string]$b.type -ne 'v'); if ($isR) { AR $r $b.att $b.value } else { AF $f $b.att $b.value } } } } } }
  # ---- heroine + her worn equip ----
  $xnF=@{}
  if ($save.curXn) {
    $xt = [string]$save.curXn; $xc = $heroines[$xt]; $own = $save.xn.$xt
    if ($xc -and $own) {
      $lv = 1; if ($own.level) { $lv=[int]$own.level }
      if ($xc.benefit) { foreach ($pp in $xc.benefit.PSObject.Properties) { $b=$pp.Value; if ($b -and $b.att) { $xnF[[string]$b.att]=[double]$xnF[[string]$b.att]+([double]$b.base+[double]$b.growth*($lv-1)) } } }
      $tp=0; if ($own.tpLevel) { $tp=[int]$own.tpLevel }
      foreach ($pair in @(@('bonusType','bonusTp','bonus'),@('bonusType2','bonusTp2','bonus2'))) { $ty=''; if ($xc.PSObject.Properties.Name -contains $pair[0]) { $ty=[string]$xc.($pair[0]) }; if (-not $ty) { continue }; $val=0.0; if ($tp -ge 1 -and $xc.PSObject.Properties.Name -contains $pair[1]) { $arr=@($xc.($pair[1])); $ix=[Math]::Min([Math]::Max(0,$tp-1),[Math]::Max(0,$arr.Count-1)); if ($arr.Count -gt 0) { $el=$arr[$ix]; if ($el -is [pscustomobject]) { if ($el.PSObject.Properties.Name -contains 'bonus') { $val=[double]$el.bonus } } else { $val=[double]$el } } }; if ($val -eq 0 -and $tp -ge 1 -and $xc.PSObject.Properties.Name -contains $pair[2]) { $val=[double]$xc.($pair[2]) }; if ($val -ne 0) { $xnF[$ty]=[double]$xnF[$ty]+$val } }
    }
    foreach ($xe in @($save.xneq)) { if (-not $xe -or [string]$xe.hid -ne $xt) { continue }; $xc2=$heroineEquips[[string]$xe.tid]; if (-not $xc2 -or -not $xc2.bonus) { continue }; $lv=1; if ($xe.level) { $lv=[int]$xe.level }; foreach ($b in @($xc2.bonus)) { if ($b -and $b.att) { $xnF[[string]$b.att]=[double]$xnF[[string]$b.att]+([double]$b.base+[double]$b.growth*($lv-1)*(XeRatio $xc2)) } } }
  }
  foreach ($k in $xnF.Keys) { AF $f $k $xnF[$k] }
  # ---- gather ----
  $tp2=[int]$h.tpLevel; $pl2=[int]$h.potentialLevel; $lv2=[int]$h.level
  $n = $lv2 + $tp2 + $pl2 - 1
  $base=@{}
  foreach ($a in $main5) { $base[$a]=[int][Math]::Round([double]$c.$a + [double]$c.growth.$a * $n) }
  # stage-2 growth applies to the base before the ratio bucket; stage-1 / stage-3 flat lands in the flat bucket
  $own=@{}
  foreach ($a in $main5) { $own[$a]=[double]$base[$a]; if ($bgGr.ContainsKey($a)) { $own[$a] += $bgGr[$a] * $n } }
  foreach ($k in $bgFlat.Keys) { AF $f $k $bgFlat[$k] }
  $pred=@{}
  foreach ($a in $main5) { $pred[$a]=[int][Math]::Round($own[$a]*(1+$r[$a])+$f[$a]) }
  foreach ($a in @('hr','dr','chr','crr','cm','lianji','xixue','zhansha','podan','tuxi','hunhou','huti','poji','houjia','jianding','hard','random')) { $pred[$a]=[int][Math]::Round([double]$c.$a + $f[$a]) }
  return [pscustomobject]@{ n=$n; base=$base; own=$own; pred=$pred; r=$r; f=$f; bgGr=$bgGr; bgFlat=$bgFlat; eqMain=$eqMain; eqBenR=$eqBenR; eqGems=$eqGems; ssR=$ssR; ssF=$ssF; kjR=$kjR; kjF=$kjF; skF=$skF; xnF=$xnF }
}

foreach ($spec in @(@('notes/dump_z8.json','server/state.z8.json',@('HA356','HA355','HA354')),@('notes/dump_z2.json','server/state.z2.json',@('HA352')))) {
  $d = Get-Content (Join-Path $root $spec[0]) -Raw | ConvertFrom-Json
  $save = Get-Content (Join-Path $root $spec[1]) -Raw | ConvertFrom-Json
  foreach ($tid in $spec[2]) {
    $h = $d.heroes.$tid
    $L = HeroLayers $tid $h $d.equips $save
    "$tid n=$($L.n) base=" + (($L.base.Keys|ForEach-Object{$_+':'+$L.base[$_]}) -join ' ')
    "   own(stage2 growth added)=" + (($L.own.Keys|ForEach-Object{$_+':'+[Math]::Round($L.own[$_])}) -join ' ')
    "   r=" + (($L.r.Keys|Where-Object{$L.r[$_] -ne 0}|ForEach-Object{$_+':'+[Math]::Round($L.r[$_],3)}) -join ' ')
    "   f=" + (($L.f.Keys|Where-Object{$L.f[$_] -ne 0}|ForEach-Object{$_+':'+[Math]::Round($L.f[$_])}) -join ' ')
    "   bgFlat=" + (($L.bgFlat.Keys|ForEach-Object{$_+':'+[Math]::Round($L.bgFlat[$_])}) -join ' ')
    "   bgGr  =" + (($L.bgGr.Keys|ForEach-Object{$_+':'+[Math]::Round($L.bgGr[$_],3)}) -join ' ')
    "   xnF=" + (($L.xnF.Keys|ForEach-Object{$_+':'+[Math]::Round($L.xnF[$_])}) -join ' ')
    "   ssF=" + (($L.ssF.Keys|ForEach-Object{$_+':'+[Math]::Round($L.ssF[$_])}) -join ' ') + " skF=" + (($L.skF.Keys|ForEach-Object{$_+':'+[Math]::Round($L.skF[$_])}) -join ' ')
    "   pred=" + (($L.pred.Keys|ForEach-Object{$_+':'+$L.pred[$_]}) -join ' ')
    "   live=hp:$($h.hp) ap:$($h.ap) mp:$($h.mp) dex:$($h.dex) dp:$($h.dp) hr:$($h.hr) dr:$($h.dr) chr:$($h.chr) crr:$($h.crr) cm:$($h.cm)"
  }
}
