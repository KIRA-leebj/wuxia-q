$p = 'C:/Users/leebj/Documents/Claude/wuxia-q/server/server2.ps1'
$b = [System.IO.File]::ReadAllBytes($p)
$n = 0
foreach ($x in $b) { if ($x -gt 127) { $n++ } }
Write-Output ('non-ascii bytes: ' + $n)
$tokens = $null; $errors = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($p, [ref]$tokens, [ref]$errors)
Write-Output ('parse errors: ' + $errors.Count)
$errors | Select-Object -First 5 | ForEach-Object { Write-Output ('ERR line ' + $_.Extent.StartLineNumber + ': ' + $_.Message) }
