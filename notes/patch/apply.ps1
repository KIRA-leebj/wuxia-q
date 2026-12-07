# one-off: splices the equip / skill patches into server\server2.ps1 (ASCII, CRLF) and syntax-checks it
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$f = Join-Path $root 'server\server2.ps1'
$t = [IO.File]::ReadAllText($f)
function Get-Patch($n) { return (([IO.File]::ReadAllText((Join-Path $PSScriptRoot $n))) -replace "`r`n", "`n" -replace "`n", "`r`n").TrimEnd() + "`r`n" }
function Swap-Range([string]$text, [string]$from, [string]$to, [string]$new) {
  $a = $text.IndexOf($from); if ($a -lt 0) { throw "start not found: $from" }
  $b = $text.IndexOf($to, $a); if ($b -lt 0) { throw "end not found: $to" }
  return $text.Substring(0, $a) + $new + $text.Substring($b)
}
function Swap-One([string]$text, [string]$old, [string]$new) {
  $a = $text.IndexOf($old); if ($a -lt 0) { throw "not found: $old" }
  if ($text.IndexOf($old, $a + 1) -ge 0) { throw "not unique: $old" }
  return $text.Substring(0, $a) + $new + $text.Substring($a + $old.Length)
}
if ($t.Contains('function H-EquipFind')) { throw 'already applied' }

# 1. equip helpers + H-Equip
$t = Swap-Range $t '  function H-EquipLv($e) {' "  # new equip with the cfg's own numbers" (Get-Patch 'a_equip_funcs.txt')
# 2. H-EquipBonus
$t = Swap-Range $t '  function H-EquipBonus($st, $tid) {' '  # extra heroes (hero picks / hires)' ('  # sum of what the worn equips give: main attribute, extra attributes, gems, zhulian' + "`r`n" + (Get-Patch 'b_equip_bonus.txt'))
# 3. handlers
$t = Swap-One $t "      if (`$type -eq 87 -and `$json -match '`"utype`"') {" ((Get-Patch 'c_handlers.txt') + "      if (`$type -eq 87 -and `$json -match '`"utype`"') {")
# 4. skill helpers + H-SkillJ
$t = Swap-Range $t '  function H-SkillJ($s) {' '  function H-FormJ($f) {' (Get-Patch 'd_skill_funcs.txt')
# 5. innate skill in H-HeroJ
$oldInn = @'
    $skillFix = @{ 'HA051' = 'SA007'; 'HA053' = 'SC700'; 'HA056' = 'SA013' }
    $skTid = ''
    if ($c -and $c.skillId) { $skTid = [string]$c.skillId }
    if ($skillFix.ContainsKey([string]$tid)) { $skTid = $skillFix[[string]$tid] }
'@ -replace "`r`n", "`n" -replace "`n", "`r`n"
$t = Swap-One $t $oldInn ('    $skTid = H-InnateTid $tid')
$oldInn2 = '      $skillJ = (H-SkillJ ([pscustomobject]@{ id = (''SK'' + $tid); tid = $skTid; level = $tl })).Replace('
$newInn2 = '      $itp = 0; $ifa = $null' + "`r`n" + '      if ($script:cur) { $v = H-BagObj $script:cur ''ttp'' $tid; if ($v) { $itp = [int]$v }; $ifa = H-BagObj $script:cur ''tfa'' $tid }' + "`r`n" + '      $skillJ = (H-SkillJ ([pscustomobject]@{ id = (''SK'' + $tid); tid = $skTid; level = $tl; tp = $itp; fa = $ifa })).Replace('
$t = Swap-One $t $oldInn2 $newInn2
# 6. H-HeroGrow: skill tp benefit + free attribute
$oldGrow = '    return @{ flat = $flat; ratio = $ratio; val = $val; jlJ = '
$newGrow = @'
    # skill "jinjie": the tp benefit and the free attribute of the innate skill and of the worn skills
    $skl = @()
    $itid = H-InnateTid $tid
    if ($itid) { $skl += [pscustomobject]@{ tid = $itid; tp = (H-BagObj $st 'ttp' $tid); fa = (H-BagObj $st 'tfa' $tid) } }
    foreach ($s in @($st.skills)) { if ($s -and (H-Has $s 'hid') -and [string]$s.hid -eq [string]$tid) { $skl += $s } }
    foreach ($s in $skl) {
      $stp = 0; if (H-Has $s 'tp') { $stp = [int]$s.tp }
      if ($stp -gt 0) { $tb = H-SkillTpBen $s.tid $stp; if ($tb.type -and $tb.sum) { H-AddAttr $flat $ratio $tb.type $tb.sum $false } }
      if ((H-Has $s 'fa') -and $s.fa.type) { H-AddAttr $flat $ratio $s.fa.type $s.fa.num $false }
    }

'@ -replace "`r`n", "`n" -replace "`n", "`r`n"
$t = Swap-One $t $oldGrow ($newGrow + $oldGrow)
# 7. material pack 3
$oldPack = '    @{ ID1315 = 999; ID1316 = 999; ID1317 = 999; ID1319 = 999 }' + "`r`n" + '  )'
$newPack = '    @{ ID1315 = 999; ID1316 = 999; ID1317 = 999; ID1319 = 999 },' + "`r`n" +
  '    # equip forge and skill tp / wash materials; this pack also adds coins and gems (see H-Load)' + "`r`n" +
  '    @{ ID003 = 999; ID181 = 99; ID197 = 99; ID215 = 999; ID216 = 999; ID217 = 999; ID218 = 999; ID235 = 99; ID775 = 99; ID068 = 99; ID078 = 99; ID773 = 99; ID774 = 99; ID038 = 99; ID793 = 99; ID794 = 99; ID795 = 99; ID951 = 999; ID952 = 999; ID953 = 999; ID954 = 999; ID955 = 999; ID956 = 999; ID957 = 999; ID958 = 999; ID971 = 99; ID972 = 99; ID973 = 99; ID979 = 99; ID980 = 99 }' + "`r`n" + '  )'
$t = Swap-One $t $oldPack $newPack
$oldMi = '              if ($mi -eq 1) { foreach ($sk in @(''SS001'', ''SS002'', ''SS001'', ''SS002'')) { [void](H-StoneNew $o $sk) } }'
$newMi = $oldMi + "`r`n" + @'
              if ($mi -eq 2) {
                $o.coins = [int64]$o.coins + 100000000
                $gc = H-CfgRow 'gems' 'gems'
                if ($gc) { foreach ($gp in $gc.PSObject.Properties) { if ([int]$gp.Value.level -eq 7) { H-BagSet $o.gems $gp.Name ((H-BagGet $o.gems $gp.Name) + 3) } elseif ([int]$gp.Value.level -eq 6) { H-BagSet $o.gems $gp.Name ((H-BagGet $o.gems $gp.Name) + 4) } } }
              }
'@ -replace "`r`n", "`n" -replace "`n", "`r`n"
$newMi = $newMi.TrimEnd()
$t = Swap-One $t $oldMi $newMi
# 8. login: yudong opened (shows the skill "jinjie" button) and the monthly card the "clear" button asks for
$t = Swap-One $t '"yudong":{"lastUpdateTime":0,"leftNum":0}' '"yudong":{"lastUpdateTime":0,"leftNum":0,"opened":true,"ticket":0,"freeRefreshNum":0,"useRefreshNum":0,"storeItemRecord":{},"tools":{},"attributes":{}},"newyueka":{"cards":["newyk004"],"totalCredits":18000,"surplusTime":0}'

[IO.File]::WriteAllText($f, $t, (New-Object Text.UTF8Encoding $false))
$bad = @([IO.File]::ReadAllBytes($f) | Where-Object { $_ -gt 127 }).Count
$errs = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($f, [ref]$null, [ref]$errs)
"non-ascii bytes: $bad; parse errors: $(@($errs).Count); lines: $((Get-Content $f).Count)"
$errs | Select-Object -First 8 | ForEach-Object { "$($_.Extent.StartLineNumber): $($_.Message)" }
