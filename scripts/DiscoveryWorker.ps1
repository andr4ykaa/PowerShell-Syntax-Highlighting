[CmdletBinding(DefaultParameterSetName='Scan')]
param([Parameter(Mandatory=$true,ParameterSetName='Scan')][string]$Request,[Parameter(Mandatory=$true,ParameterSetName='Protocol')][switch]$ProtocolOnly)
# Binary protocol v1: little-endian magic/version, three doubles, count, UTF-8 length-prefixed string pairs.
# Publish atomically only after the complete file has been flushed and closed.
function Write-PshlDiscoveryResult {
    param([string]$Path,[object[]]$Entries,[double]$ElapsedMs,[double]$NativeMs,[double]$ModuleMs)
    $temporary=$Path+'.tmp'
    $stream=[IO.File]::Open($temporary,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try {
        $writer=[IO.BinaryWriter]::new($stream,[Text.UTF8Encoding]::new($false,$true))
        try {
            $writer.Write([int]0x4C485350); $writer.Write([int]1)
            $writer.Write($ElapsedMs); $writer.Write($NativeMs); $writer.Write($ModuleMs)
            $writer.Write([int]$Entries.Count)
            foreach ($entry in $Entries) { $writer.Write([string]$entry.Name); $writer.Write([string]$entry.ModuleName) }
        } finally { $writer.Dispose() }
    } finally { $stream.Dispose() }
    [IO.File]::Move($temporary,$Path)
}
if ($ProtocolOnly) { return }
$ErrorActionPreference='Stop'
$directory=[IO.Path]::GetDirectoryName($Request)
$phase=Join-Path $directory 'phase.txt'
function Set-Phase([string]$Name) { [IO.File]::WriteAllText($phase,$Name) }
try {
    Set-Phase 'read-request'
    # Load the fixed engine modules before narrowing module discovery roots.
    Microsoft.PowerShell.Core\Import-Module -Name (Join-Path $PSHOME 'Modules\Microsoft.PowerShell.Utility\Microsoft.PowerShell.Utility.psd1') -ErrorAction Stop
    Microsoft.PowerShell.Core\Import-Module -Name (Join-Path $PSHOME 'Modules\Microsoft.PowerShell.Management\Microsoft.PowerShell.Management.psd1') -ErrorAction Stop
    $inputData=[IO.File]::ReadAllText($Request) | ConvertFrom-Json
    # Startup can normalize PSModulePath; restore the captured environment in this process only.
    $env:PATH=$inputData.Path; $env:PATHEXT=$inputData.PathExt; $env:PSModulePath=$inputData.ModulePath
    Set-Phase 'set-location'
    if ($inputData.Location) { Microsoft.PowerShell.Management\Set-Location -LiteralPath $inputData.Location }
    $total=[Diagnostics.Stopwatch]::StartNew(); $sw=[Diagnostics.Stopwatch]::StartNew()
    $entries=[Collections.Generic.List[object]]::new()
    Set-Phase 'native-discovery'
    foreach ($cmd in @(Microsoft.PowerShell.Core\Get-Command -Name '*' -ListImported -CommandType Application,ExternalScript -ErrorAction Stop)) {
        $entries.Add([pscustomobject]@{Name=[string]$cmd.Name;ModuleName=''})
    }
    $native=$sw.Elapsed.TotalMilliseconds; $sw.Restart()
    Set-Phase 'module-discovery'
    foreach ($module in @(Microsoft.PowerShell.Core\Get-Module -ListAvailable -ErrorAction Stop)) {
        foreach ($name in $module.ExportedCommands.Keys) {
            if ($name) { $entries.Add([pscustomobject]@{Name=[string]$name;ModuleName=[string]$module.Name}) }
        }
    }
    $modules=$sw.Elapsed.TotalMilliseconds
    Set-Phase 'serialize-result'
    Write-PshlDiscoveryResult -Path (Join-Path $directory 'result.bin') -Entries ($entries.ToArray()) -ElapsedMs $total.Elapsed.TotalMilliseconds -NativeMs $native -ModuleMs $modules
    Set-Phase 'complete'
    exit 0
} catch { try { [IO.File]::AppendAllText($phase,': '+$_.Exception.Message) } catch {}; exit 1 }
