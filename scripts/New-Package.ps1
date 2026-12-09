[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$BuildRoot,[Parameter(Mandatory=$true)][string]$Output)
$ErrorActionPreference = 'Stop'
$builds = @(Get-ChildItem -LiteralPath $BuildRoot -Directory -Filter 'build-*')
if ($builds.Count -ne 1) { throw 'Expected exactly one staged build.' }
$build = $builds[0].FullName
$Output = [IO.Path]::GetFullPath($Output)
if (Test-Path -LiteralPath $Output) { throw 'Output must be a new directory.' }
$repo = Split-Path $PSScriptRoot -Parent
$stage = Join-Path ([IO.Path]::GetTempPath()) ('pshl-package-' + [guid]::NewGuid().ToString('N'))
try {
    New-Item -ItemType Directory -Path $stage,$Output | Out-Null
    Copy-Item -LiteralPath (Join-Path $build 'modules') -Destination $stage -Recurse
    Copy-Item -LiteralPath (Join-Path $build 'Start.ps1'),(Join-Path $build 'Enable.ps1'),(Join-Path $build 'ModulePath.ps1'),(Join-Path $PSScriptRoot 'Uninstall.ps1') -Destination $stage
    $zip = Join-Path $Output 'PSReadLine.zip'
    Compress-Archive -LiteralPath (Join-Path $stage 'Start.ps1'),(Join-Path $stage 'Enable.ps1'),(Join-Path $stage 'ModulePath.ps1'),(Join-Path $stage 'Uninstall.ps1'),(Join-Path $stage 'modules') -DestinationPath $zip
    Copy-Item -LiteralPath (Join-Path $repo 'Install.ps1') -Destination $Output
    $hash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
    "$hash  PSReadLine.zip" | Set-Content -LiteralPath (Join-Path $Output 'SHA256SUMS.txt') -Encoding ASCII
    Write-Host "Package: $Output"
} finally { if (Test-Path -LiteralPath $stage) { [IO.Directory]::Delete($stage,$true) } }
