# Remove enemy-only skills (no player-facing source, no icon art) from the live saves and the
# new-game template. Run from the repo root.
$root = Split-Path -Parent $PSScriptRoot
$tids = @('SA607', 'SA903', 'SA909', 'SA911', 'SA912', 'SA913', 'SA914', 'SA915', 'SA916', 'SA921')
$files = @('state.json', 'state.z2.json', 'state.z8.json', 'state.template.json')
foreach ($f in $files) {
  $p = Join-Path $root ('server\' + $f)
  if (-not (Test-Path $p)) { "$f MISSING"; continue }
  $o = Get-Content $p -Raw | ConvertFrom-Json
  $before = @($o.skills).Count
  $removed = @(@($o.skills) | Where-Object { $_ -and ($tids -contains [string]$_.tid) })
  $o.skills = @(@($o.skills) | Where-Object { $_ -and ($tids -notcontains [string]$_.tid) })
  $after = @($o.skills).Count
  (ConvertTo-Json -InputObject $o -Depth 20 -Compress) | Set-Content -Path $p -Encoding ascii
  "$f : skills $before -> $after (removed $($removed.Count): $(@($removed | ForEach-Object { $_.id }) -join ','))"
}
