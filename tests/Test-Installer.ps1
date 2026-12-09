[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$Package)
$ErrorActionPreference = 'Stop'
$Package = (Resolve-Path -LiteralPath $Package).ProviderPath
$installer = Join-Path $Package 'Install.ps1'
$work = Join-Path ([IO.Path]::GetTempPath()) ('pshl-installer-test-' + [guid]::NewGuid().ToString('N'))
$root = Join-Path $work 'installed'
$script:passed=0
function Assert-True([bool]$ok,[string]$name) { if (!$ok) { throw "FAIL $name" }; $script:passed++; Write-Host "PASS $name" }
try {
    New-Item -ItemType Directory -Path $work | Out-Null
    $bad = Join-Path $work 'bad.txt'
    (('0' * 64) + '  PSReadLine.zip') | Set-Content -LiteralPath $bad -Encoding ASCII
    $blocked = $false
    try { & $installer -Root $root -Checksums $bad } catch { $blocked = $_.Exception.Message -like '*SHA-256 mismatch*' }
    Assert-True ($blocked -and !(Test-Path -LiteralPath $root)) 'bad checksum rejected before installation'
    & $installer -Root $root
    Assert-True (Test-Path -LiteralPath (Join-Path $root 'Start.ps1') -PathType Leaf) 'launcher installed'
    Assert-True (Test-Path -LiteralPath (Join-Path $root 'Enable.ps1') -PathType Leaf) 'profile activation installed'
    Assert-True (Test-Path -LiteralPath (Join-Path $root 'ModulePath.ps1') -PathType Leaf) 'module path helper installed'
    Assert-True (Test-Path -LiteralPath (Join-Path $root 'modules\PSReadLine\Microsoft.PowerShell.PSReadLine.dll') -PathType Leaf) 'module installed'
    Assert-True (Test-Path -LiteralPath (Join-Path $root 'modules\PSReadLine\SemanticSettings.ps1') -PathType Leaf) 'settings helper installed'
    Assert-True (Test-Path -LiteralPath (Join-Path $root 'modules\PSReadLine\DiscoveryWorker.ps1') -PathType Leaf) 'discovery worker installed'
    $blocked = $false
    try { & $installer -Root $root } catch { $blocked = $_.Exception.Message -like '*Destination already exists*' }
    Assert-True $blocked 'existing installation protected'
    & (Join-Path $root 'Uninstall.ps1') -WhatIf
    Assert-True (Test-Path -LiteralPath $root) 'uninstall WhatIf preserves installation'
    & (Join-Path $root 'Uninstall.ps1') -Confirm:$false
    Assert-True (!(Test-Path -LiteralPath $root)) 'installation removed'
    Write-Host "$script:passed installer checks passed"
} finally { if (Test-Path -LiteralPath $work) { [IO.Directory]::Delete($work,$true) } }
