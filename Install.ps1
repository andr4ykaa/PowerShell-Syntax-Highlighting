[CmdletBinding()]
param(
    [string]$Archive = (Join-Path $PSScriptRoot 'PSReadLine.zip'),
    [string]$Checksums = (Join-Path $PSScriptRoot 'SHA256SUMS.txt'),
    [string]$Root = (Join-Path $env:LOCALAPPDATA 'PowerShell-Syntax-Highlighting')
)
$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) { throw 'Windows only.' }
$Root = [IO.Path]::GetFullPath($Root).TrimEnd('\')
$parent = [IO.Path]::GetDirectoryName($Root)
if (!$parent -or !(Test-Path -LiteralPath $parent -PathType Container)) { throw 'Installation parent must be an existing directory.' }
if (Test-Path -LiteralPath $Root) { throw 'Destination already exists. Uninstall the previous version or use a new directory.' }
$lines = @(Get-Content -LiteralPath $Checksums | Where-Object { $_ -match '^[0-9a-fA-F]{64}\s+\*?PSReadLine\.zip\s*$' })
if ($lines.Count -ne 1) { throw 'Expected exactly one SHA-256 entry for PSReadLine.zip.' }
$expected = ($lines[0] -split '\s+')[0]
Add-Type -AssemblyName System.IO.Compression
$stage = Join-Path $parent ('.pshl-install-' + [guid]::NewGuid().ToString('N'))
$stream = $null; $zip = $null
try {
    $stream = [IO.File]::Open((Resolve-Path -LiteralPath $Archive).ProviderPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    $actual = (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash
    if ($actual -ne $expected) { throw 'SHA-256 mismatch. Installation aborted.' }
    $stream.Position = 0
    $zip = [IO.Compression.ZipArchive]::new($stream, [IO.Compression.ZipArchiveMode]::Read, $true)
    New-Item -ItemType Directory -Path $stage | Out-Null
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($entry in $zip.Entries) {
        $name = $entry.FullName.Replace('\','/')
        $relative = $name.TrimEnd('/')
        if (!$relative -or $name.StartsWith('/') -or ($relative -notmatch '^(Start\.ps1|Enable\.ps1|ModulePath\.ps1|Uninstall\.ps1|modules(?:/PSReadLine(?:/[A-Za-z0-9_.-]+)*)?)$')) { throw "Unexpected archive entry: $name" }
        foreach ($part in $relative.Split('/')) {
            if ($part -in @('.','..') -or $part.EndsWith('.') -or $part -match '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)') { throw "Unsafe archive entry: $name" }
        }
        if (!$seen.Add($relative)) { throw "Duplicate archive entry: $name" }
        $dest = [IO.Path]::GetFullPath((Join-Path $stage $relative))
        if (!$dest.StartsWith($stage + '\', [StringComparison]::OrdinalIgnoreCase)) { throw 'Archive entry escapes installation directory.' }
        if ($name.EndsWith('/')) { [IO.Directory]::CreateDirectory($dest) | Out-Null; continue }
        [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest)) | Out-Null
        $inputStream = $entry.Open()
        try {
            $outputStream = [IO.File]::Open($dest,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
            try { $inputStream.CopyTo($outputStream) } finally { $outputStream.Dispose() }
        } finally { $inputStream.Dispose() }
    }
    foreach ($file in @('Start.ps1','Enable.ps1','ModulePath.ps1','Uninstall.ps1','modules\PSReadLine\PSReadLine.psd1','modules\PSReadLine\PSReadLine.psm1','modules\PSReadLine\SemanticSettings.ps1','modules\PSReadLine\DiscoveryWorker.ps1','modules\PSReadLine\Microsoft.PowerShell.PSReadLine.dll','modules\PSReadLine\Microsoft.PowerShell.Pager.dll','modules\PSReadLine\netstd\Microsoft.PowerShell.PSReadLine.Polyfiller.dll','modules\PSReadLine\net6plus\Microsoft.PowerShell.PSReadLine.Polyfiller.dll','modules\PSReadLine\License.txt')) {
        if (!(Test-Path -LiteralPath (Join-Path $stage $file) -PathType Leaf)) { throw "Incomplete package: $file" }
    }
    [IO.File]::WriteAllText((Join-Path $stage '.pshl-installation'), 'PowerShell-Syntax-Highlighting/v1:' + $actual.ToLowerInvariant())
    [IO.Directory]::Move($stage,$Root)
    Write-Host "Installed: $Root" -ForegroundColor Green
    Write-Host "Launch: & '$Root\Start.ps1'"
    Write-Host "Remove: & '$Root\Uninstall.ps1'"
} finally {
    if ($zip) { $zip.Dispose() }
    if ($stream) { $stream.Dispose() }
    if (Test-Path -LiteralPath $stage) { [IO.Directory]::Delete($stage,$true) }
}
