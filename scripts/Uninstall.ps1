[CmdletBinding(SupportsShouldProcess=$true,ConfirmImpact='High')]
param()
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath($PSScriptRoot)
$marker = Join-Path $root '.pshl-installation'
if (!(Test-Path -LiteralPath $marker -PathType Leaf) -or (Get-Content -LiteralPath $marker -Raw) -notmatch '^PowerShell-Syntax-Highlighting/v1:[0-9a-f]{64}$') { throw 'Not an installation managed by this installer.' }
if ((Get-Item -LiteralPath $root -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Refusing to remove a reparse point.' }
if ($PSCmdlet.ShouldProcess($root,'Remove isolated PowerShell Syntax Highlighting installation')) {
    [IO.Directory]::Delete($root,$true)
    Write-Host 'Uninstalled. Existing PowerShell profiles and modules were not modified.' -ForegroundColor Green
}
