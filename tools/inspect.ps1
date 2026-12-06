param([string]$Apk, [string]$OutDir)

Add-Type -AssemblyName System.IO.Compression.FileSystem
if (-not (Test-Path $OutDir)) { New-Item -ItemType Directory -Path $OutDir -Force | Out-Null }

$pattern = '[\x20-\x7E一-鿿＀-￯　-〿]{3,}'

function Get-AxmlStrings([byte[]]$bytes) {
    $u16 = [System.Text.Encoding]::Unicode.GetString($bytes)
    $u8  = [System.Text.Encoding]::UTF8.GetString($bytes)
    $set = New-Object System.Collections.Generic.HashSet[string]
    foreach ($s in @($u16, $u8)) {
        foreach ($m in [regex]::Matches($s, $script:pattern)) { [void]$set.Add($m.Value) }
    }
    return $set
}

$zip = [System.IO.Compression.ZipFile]::OpenRead($Apk)
try {
    $mf = $zip.Entries | Where-Object { $_.FullName -eq 'AndroidManifest.xml' }
    $ms = New-Object System.IO.MemoryStream
    $mf.Open().CopyTo($ms)
    $axml = $ms.ToArray()
    $strs = Get-AxmlStrings $axml

    Write-Output "--- $([System.IO.Path]::GetFileName($Apk))"
    $pkg = $strs | Where-Object { $_ -match '^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*){2,}$' } | Sort-Object -Unique
    Write-Output ("  packages: " + (($pkg | Select-Object -First 12) -join ' | '))
    $perm = $strs | Where-Object { $_ -like 'android.permission.*' } | Sort-Object -Unique
    Write-Output ("  perms: " + (($perm | ForEach-Object { $_.Split('.')[-1] }) -join ','))
    $urls = $strs | Where-Object { $_ -match 'https?://' } | Sort-Object -Unique
    if ($urls) { Write-Output ("  manifest-urls: " + (($urls | Select-Object -First 10) -join ' ')) }
    $acts = $strs | Where-Object { $_ -match 'Activity$' } | Sort-Object -Unique | Select-Object -First 10
    if ($acts) { Write-Output ("  acts: " + ($acts -join ' ')) }

    $hosts = New-Object System.Collections.Generic.HashSet[string]
    foreach ($e in ($zip.Entries | Where-Object { $_.FullName -match '\.(dex|js|lua)$' })) {
        $s = New-Object System.IO.MemoryStream
        $e.Open().CopyTo($s)
        $txt = [System.Text.Encoding]::ASCII.GetString($s.ToArray())
        foreach ($m in [regex]::Matches($txt, '(?i)https?://([a-z0-9\.\-]+)')) {
            [void]$hosts.Add($m.Groups[1].Value.ToLower())
        }
    }
    Write-Output ("  code-hosts ($($hosts.Count)): " + (($hosts | Sort-Object | Select-Object -First 40) -join ' '))
}
finally { $zip.Dispose() }
