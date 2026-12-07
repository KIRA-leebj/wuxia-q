$root = 'C:\Users\leebj\Documents\Claude\wuxia-q'
$p = Join-Path $root 'server\server2.ps1'
$stateFile = Join-Path $root 'server\state.json'

# ---- backup save ----
Copy-Item $stateFile (Join-Path $root 'server\state.before-money.json') -Force

# ---- set the save to 10亿 coins / 1000万 credits ----
$st = Get-Content $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json
$st.coins = [int64]1000000000
$st.credits = [int64]10000000
(ConvertTo-Json -InputObject $st -Depth 6 -Compress) | Set-Content -Path $stateFile -Encoding ascii
"save: coins=$($st.coins) credits=$($st.credits)"

# ---- patch the server ----
$s = [IO.File]::ReadAllText($p, [Text.Encoding]::ASCII)
$pairs = @(
  @('$st.credits = [int64]$st.credits - $cost',        '$st.credits = [int64]10000000'),
  @('$st.coins = [int]$st.coins - $spent',             '$st.coins = [int64]1000000000'),
  @('$st.coins = [int64]$st.coins - $cost',            '$st.coins = [int64]1000000000'),
  @('$st.credits = [Math]::Max(0, [int]$st.credits - $cost)', '$st.credits = [int64]10000000'),
  @('$st.coins = [int64]$st.coins - $cNeed',           '$st.coins = [int64]1000000000'),
  @('$st.coins = [int64]$st.coins - [int64]$uc.coinCost;', '$st.coins = [int64]1000000000;')
)
foreach ($pair in $pairs) {
  $n = ([regex]::Matches($s, [regex]::Escape($pair[0]))).Count
  "$n x $($pair[0])"
  $s = $s.Replace($pair[0], $pair[1])
}

# ---- clamp on load so nothing can ever drag it below the target ----
$anchor = '        $o = (Get-Content $stateFile -Raw | ConvertFrom-Json)'
$clamp = '        $o = (Get-Content $stateFile -Raw | ConvertFrom-Json)' + "`r`n" +
         '        $o.coins = [int64]1000000000; $o.credits = [int64]10000000'
$n = ([regex]::Matches($s, [regex]::Escape($anchor))).Count
"anchor found: $n"
if ($n -eq 1) { $s = $s.Replace($anchor, $clamp) }

[IO.File]::WriteAllText($p, $s, [Text.Encoding]::ASCII)
$e = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($p, [ref]$null, [ref]$e)
"parse errors: $($e.Count)"
