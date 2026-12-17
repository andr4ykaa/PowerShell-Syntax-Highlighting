# Real full-discovery integration, with a controlled PATH and module search path.
param([Parameter(Mandatory=$true)][string]$Root)
$ErrorActionPreference = 'Stop'
$oldPath = $env:PATH; $oldModulePath = $env:PSModulePath; $oldPathExt = $env:PATHEXT
$probeDir = Join-Path ([IO.Path]::GetTempPath()) ('pshl-discovery-' + [guid]::NewGuid().ToString('N'))
$script:passed = 0
$script:timer = [Diagnostics.Stopwatch]::StartNew()
function Assert-Equal($actual,$expected,[string]$name) {
    if ($actual -ne $expected) { throw "$name : expected $expected, got $actual" }
    $script:passed++
    Write-Host ("PASS {0:D3} {1} (since previous assertion: {2:F1} ms)" -f $script:passed,$name,$script:timer.Elapsed.TotalMilliseconds)
    $script:timer.Restart()
}
function Invoke-Discovery([hashtable]$State,[string]$Label) {
    Write-Host "BEGIN real discovery: $Label"
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $null = Update-PshlCache -State $State -CheckNow
    Write-Host ("END real discovery: {0:F1} ms; reason={1}; full={2:F1} ms; metadata={3:F1} ms" -f $sw.Elapsed.TotalMilliseconds,$State.LastReason,$State.LastFullMs,$State.LastMetadataMs)
    if (!$State.Initialized -or $State.LastReason -eq 'error') { throw "Discovery failed: $($State.LastError)" }
}
$exitCode = 0
try {
    $builds = @(Get-ChildItem -LiteralPath $Root -Directory -Filter 'build-*')
    if ($builds.Count -ne 1) { throw 'Use a fresh build root containing exactly one build.' }
    $manifest = Join-Path $builds[0].FullName 'modules\PSReadLine\PSReadLine.psd1'
    Import-Module $manifest -ErrorAction Stop
    $type = [Microsoft.PowerShell.PSConsoleReadLine]
    if (!$type.Assembly.Location.StartsWith($builds[0].FullName + '\',[StringComparison]::OrdinalIgnoreCase)) { throw 'Wrong PSReadLine assembly' }
    . (Join-Path (Split-Path $manifest -Parent) 'SemanticSettings.ps1')
    $null = Microsoft.PowerShell.Management\Get-Process -Id $PID
    $null = [IO.Directory]::CreateDirectory($probeDir)
    $env:PATH = $probeDir
    $env:PATHEXT = '.COM;.EXE;.BAT;.CMD'
    $env:PSModulePath = Join-Path $PSHOME 'Modules'
    $settings = @{ refreshSeconds=15; fullRefreshSeconds=120; validateParameters=$true }
    # No injected provider: exercise the exact production discovery path.
    $state = New-PshlCacheState -Settings $settings
    Invoke-Discovery $state 'initial'
    Assert-Equal ($type::IsSemanticCommandKnown('Get-Process')) $true 'real cmdlet present'
    Assert-Equal ($type::IsSemanticCommandKnown('pshlpathprobe918273')) $false 'external probe initially absent'
    Assert-Equal ($type::IsSemanticCommandKnown('g++')) $false 'plus command initially absent'
    $probe = Join-Path $probeDir 'pshlpathprobe918273.cmd'
    $plusProbe = Join-Path $probeDir 'g++.cmd'
    [IO.File]::WriteAllText($probe,'@exit /b 0')
    [IO.File]::WriteAllText($plusProbe,'@exit /b 0')
    $state.LastFullUtc = [datetime]::UtcNow.AddSeconds(-121)
    Invoke-Discovery $state 'file added'
    Assert-Equal ($type::IsSemanticCommandKnown('pshlpathprobe918273')) $true 'periodic scan discovers new executable'
    Assert-Equal ($type::IsSemanticCommandKnown('g++')) $true 'periodic scan discovers plus executable'
    [IO.File]::Delete($probe)
    [IO.File]::Delete($plusProbe)
    $state.LastFullUtc = [datetime]::UtcNow.AddSeconds(-121)
    Invoke-Discovery $state 'file removed'
    Assert-Equal ($type::IsSemanticCommandKnown('pshlpathprobe918273')) $false 'periodic scan removes missing executable'
    Assert-Equal ($type::IsSemanticCommandKnown('g++')) $false 'periodic scan removes plus executable'
    Assert-Equal $state.FullRefreshes 3 'exactly three real scans'
    Assert-Equal $state.Failures 0 'real discovery failures'
    Write-Host "$script:passed discovery checks passed"
} catch { Write-Error -ErrorAction Continue $_; $exitCode = 1 }
finally {
    $env:PATH = $oldPath; $env:PSModulePath = $oldModulePath; $env:PATHEXT = $oldPathExt
    if ([IO.Directory]::Exists($probeDir)) { [IO.Directory]::Delete($probeDir,$true) }
}
exit $exitCode
