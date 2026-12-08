param([Parameter(Mandatory=$true)][string]$Root,[switch]$SystemModulesOnly)
$ErrorActionPreference='Stop'
$oldModulePath=$env:PSModulePath; $state=$null; $code=0
try {
    $builds=@(Get-ChildItem -LiteralPath $Root -Directory -Filter 'build-*')
    if ($builds.Count -ne 1) { throw 'Expected exactly one staged build.' }
    $manifest=Join-Path $builds[0].FullName 'modules\PSReadLine\PSReadLine.psd1'
    Import-Module $manifest -ErrorAction Stop
    . (Join-Path (Split-Path $manifest -Parent) 'SemanticSettings.ps1')
    if ($SystemModulesOnly) { $env:PSModulePath=Join-Path $PSHOME 'Modules' }
    Write-Host ('Edition='+$PSVersionTable.PSEdition+'; version='+$PSVersionTable.PSVersion+'; PSModulePath='+$env:PSModulePath)
    $state=New-PshlCacheState -Settings @{refreshSeconds=15; fullRefreshSeconds=120; validateParameters=$true} -AsyncDiscovery
    $clock=[Diagnostics.Stopwatch]::StartNew(); $null=Update-PshlCache -State $state
    $phase=''
    while (!$state.CatalogReady -and !$state.Failures) {
        if ($state.Worker) {
            $next=Get-PshlWorkerPhase $state.Worker
            if ($next -ne $phase) { $phase=$next; Write-Host ('{0:F1}s: {1}' -f $clock.Elapsed.TotalSeconds,$phase) }
        }
        if ($clock.Elapsed.TotalSeconds -gt 45) { throw 'Diagnostic deadline exceeded.' }
        Start-Sleep -Milliseconds 100
        $null=Update-PshlCache -State $state
    }
    Get-PshlCacheStatus -State $state | Format-List
    if ($state.Failures -or !$state.CatalogReady) { throw ('Real environment discovery failed: '+$state.LastError) }
    Write-Host ('PASS real environment catalog; wall time {0:F1} ms' -f $clock.Elapsed.TotalMilliseconds)
} catch { Write-Error -ErrorAction Continue $_; $code=1 }
finally { if ($state -and $state.Worker) { Stop-PshlDiscoveryWorker -State $state -Wait }; $env:PSModulePath=$oldModulePath }
exit $code
