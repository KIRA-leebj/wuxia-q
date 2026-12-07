$p = 'C:\Users\leebj\Documents\Claude\wuxia-q\server\server2.ps1'
$s = [IO.File]::ReadAllText($p, [Text.Encoding]::ASCII)
$n1 = ([regex]::Matches($s, [regex]::Escape('[int]$st.shengwang'))).Count
$s = $s.Replace('[int]$st.shengwang', '[int64]$st.shengwang')
"sw casts: $n1"
[IO.File]::WriteAllText($p, $s, [Text.Encoding]::ASCII)
$e = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($p, [ref]$null, [ref]$e)
"parse errors: $($e.Count)"
