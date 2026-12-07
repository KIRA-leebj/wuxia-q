$p = 'C:\Users\leebj\Documents\Claude\wuxia-q\server\server2.ps1'
$s = [IO.File]::ReadAllText($p, [Text.Encoding]::ASCII)

# ---- 1. bags never go down (spending materials/items never subtracts) ----
$old1 = @'
  function H-BagSet($bag, $tid, $n) {
    if ($bag.PSObject.Properties.Name -contains $tid) {
'@
$new1 = @'
  function H-BagSet($bag, $tid, $n) {
    if ($bag.PSObject.Properties.Name -contains $tid) {
      if ([int]$n -lt [int]$bag.$tid) { return }
'@
$n1 = ([regex]::Matches($s, [regex]::Escape($old1))).Count
"h-bagset found: $n1"
if ($n1 -eq 1) { $s = $s.Replace($old1, $new1) }

# ---- 2. fixed stock / resources on every load ----
$anchor = '        $o.coins = [int64]1000000000; $o.credits = [int64]10000000'
$block = @'
        $o.coins = [int64]1000000000; $o.credits = [int64]10000000
        $o.shengwang = [int64]10000000000
        $o.renMoney = [int64]1000000; $o.duMoney = [int64]1000000
        if (-not ($o.PSObject.Properties.Name -contains 'items') -or -not $o.items) { $o | Add-Member -NotePropertyName items -NotePropertyValue ([pscustomobject]@{}) -Force }
        $fixed = @{ 'ID775' = 9999; 'ID774' = 9999; 'ID215' = 999; 'ID1315' = 999; 'ID081' = 999; 'ID016' = 999; 'ID017' = 999; 'ID254' = 999 }
        foreach ($fk in $fixed.Keys) { $o.items | Add-Member -NotePropertyName $fk -NotePropertyValue ([int]$fixed[$fk]) -Force }
        if (-not ($o.PSObject.Properties.Name -contains 'gems') -or -not $o.gems) { $o | Add-Member -NotePropertyName gems -NotePropertyValue ([pscustomobject]@{}) -Force }
        foreach ($gp in @($o.gems.PSObject.Properties)) { $gp.Value = 99 }
'@
$n2 = ([regex]::Matches($s, [regex]::Escape($anchor))).Count
"anchor found: $n2"
if ($n2 -eq 1) { $s = $s.Replace($anchor, $block) }

[IO.File]::WriteAllText($p, $s, [Text.Encoding]::ASCII)
$e = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($p, [ref]$null, [ref]$e)
"parse errors: $($e.Count)"
