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

# 1. per-zone state path helper + H-Load/H-Save use it
$o = @'
  function H-Load {
    if (Test-Path $stateFile) {
'@
$n = @'
  function H-StatePath {
    # multi-account: every game zone ("zone" 2..N) gets its own save file; zone 1 keeps state.json
    if ($script:cz -gt 1) { return (Join-Path (Split-Path $stateFile -Parent) ('state.z' + $script:cz + '.json')) }
    return $stateFile
  }

  function H-Load {
    $sf = H-StatePath
    if ($script:cz -gt 1 -and -not (Test-Path $sf) -and (Test-Path $stateFile)) { Copy-Item $stateFile $sf -Force }
    if (Test-Path $sf) {
'@
$s = Rep $s $o $n 1
$s = Rep $s @'
        $o = (Get-Content $stateFile -Raw | ConvertFrom-Json)
'@ @'
        $o = (Get-Content $sf -Raw | ConvertFrom-Json)
'@ 1
$s = Rep $s @'
    (ConvertTo-Json -InputObject $st -Depth 6 -Compress) | Set-Content -Path $stateFile -Encoding ascii
'@ @'
    (ConvertTo-Json -InputObject $st -Depth 6 -Compress) | Set-Content -Path (H-StatePath) -Encoding ascii
'@ 1

# 2. init current zone
$s = Rep $s @'
  function H-StatePath {
'@ @'
  $script:cz = 1

  function H-StatePath {
'@ 1

# 3. login sets the zone
$s = Rep $s @'
          if ($rq.zone) { $rzone = [int]$rq.zone }
'@ @'
          if ($rq.zone) { $rzone = [int]$rq.zone }
          $script:cz = $rzone
          H-Log "zone -> $rzone state=$(H-StatePath)"
'@ 1

# 4. chief zone echoes the current zone
$s = Rep $s @'
,"zone":1,"tili":100,"yuanqi":100,
'@ @'
,"zone":' + $script:cz + ',"tili":100,"yuanqi":100,
'@ 1

$s = $s.Replace("`n", "`r`n")
[IO.File]::WriteAllText($p, $s, [Text.Encoding]::ASCII)
$e = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($p, [ref]$null, [ref]$e)
"parse errors: $($e.Count)"
