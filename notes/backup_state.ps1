param([string]$tag)
$root = 'C:\Users\leebj\Documents\Claude\wuxia-q'
if (-not $tag) { $tag = 'manual' }
$d = Join-Path $root ('backup\' + $tag)
New-Item -ItemType Directory -Force -Path $d | Out-Null
Copy-Item (Join-Path $root 'server\state.json') $d -Force
$z8 = Join-Path $root 'server\state.z8.json'
if (Test-Path $z8) { Copy-Item $z8 $d -Force }
Get-ChildItem $d | Select-Object Name, Length | Format-Table -AutoSize
