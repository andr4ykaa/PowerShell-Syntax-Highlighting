param([Parameter(Mandatory=$true)][string]$Root)
$ErrorActionPreference = 'Stop'
$oldLocation=$ExecutionContext.SessionState.Path.CurrentFileSystemLocation.Path; $oldPath=$env:PATH; $oldModulePath=$env:PSModulePath; $oldPathExt=$env:PATHEXT
$dir=Join-Path ([IO.Path]::GetTempPath()) ('pshl-async-'+[guid]::NewGuid().ToString('N'))
$state=$null; $exitCode=0; $script:passed=0
function Assert-Equal($actual,$expected,[string]$name) {
    if ($actual -ne $expected) { throw "$name : expected $expected, got $actual" }
    $script:passed++; Write-Host "PASS $name"
}
function Wait-Worker([hashtable]$State) {
    $until=[datetime]::UtcNow.AddSeconds(35)
    while ($State.Worker -and !$State.Worker.Process.HasExited) {
        if ([datetime]::UtcNow -gt $until) { throw ('Discovery worker timeout; phase='+ (Get-PshlWorkerPhase $State.Worker)) }
        Start-Sleep -Milliseconds 30
    }
    if ($State.Worker) { Write-Host ('worker phase: '+(Get-PshlWorkerPhase $State.Worker)) }
}
function Get-CommandTokenColor([string]$Name) {
    $t=$null; $e=$null
    $null=[System.Management.Automation.Language.Parser]::ParseInput($Name,[ref]$t,[ref]$e)
    $token=@($t | Where-Object { $_.TokenFlags -band [System.Management.Automation.Language.TokenFlags]::CommandName })[0]
    $renderer=$type.GetMethod('GetTokenColor',[Reflection.BindingFlags]'NonPublic,Instance')
    $instance=$type.GetField('_singleton',[Reflection.BindingFlags]'NonPublic,Static').GetValue($null)
    return $renderer.Invoke($instance,[object[]]@($token.PSObject.BaseObject))
}
function Complete-Catalog([hashtable]$State) {
    $until=[datetime]::UtcNow.AddSeconds(45)
    do {
        Wait-Worker $State
        $null=Update-PshlCache -State $State -CheckNow
        if ($State.Failures) { throw "Async failure: $($State.LastError)" }
        if ([datetime]::UtcNow -gt $until) { throw 'Catalog publication timeout.' }
    } while ($State.Worker -or !$State.CatalogReady)
}
try {
    $builds=@(Get-ChildItem -LiteralPath $Root -Directory -Filter 'build-*')
    if ($builds.Count -ne 1) { throw 'Expected exactly one staged build.' }
    $manifest=Join-Path $builds[0].FullName 'modules\PSReadLine\PSReadLine.psd1'
    Import-Module $manifest -ErrorAction Stop
    $type=[Microsoft.PowerShell.PSConsoleReadLine]
    if (!$type.Assembly.Location.StartsWith($builds[0].FullName+'\',[StringComparison]::OrdinalIgnoreCase)) { throw 'Wrong assembly' }
    . (Join-Path (Split-Path $manifest -Parent) 'SemanticSettings.ps1')
    $launcher=Join-Path $builds[0].FullName 'Start.ps1'
    $tokens=$null; $errors=$null
    $null=[System.Management.Automation.Language.Parser]::ParseFile($launcher,[ref]$tokens,[ref]$errors)
    Assert-Equal $errors.Count 0 'launcher parses'
    # Verify the disputed formal/common abbreviation against the actual binder.
    function Invoke-PshlBinderProbe { [CmdletBinding()] param([string]$InputObject) $InputObject }
    $binderResult=$null; $binderError=$null
    try { $binderResult=Invoke-PshlBinderProbe -In 'binder-probe' -ErrorAction Stop } catch { $binderError=$_.FullyQualifiedErrorId }
    Write-Host "Binder formal/common prefix: result=$binderResult; error=$binderError"
    Assert-Equal $binderResult 'binder-probe' 'actual binder prefers sole formal match'
    Assert-Equal $binderError $null 'formal/common prefix accepted by binder'
    $null=Microsoft.PowerShell.Management\Get-Process -Id $PID
    $a=Join-Path $dir 'a'; $b=Join-Path $dir 'b'
    $null=[IO.Directory]::CreateDirectory($a); $null=[IO.Directory]::CreateDirectory($b)
    [IO.File]::WriteAllText((Join-Path $a 'pshlasyncfirst918273.cmd'),'@exit /b 0')
    [IO.File]::WriteAllText((Join-Path $a 'g++.cmd'),'@exit /b 0')
    [IO.File]::WriteAllText((Join-Path $b 'pshlasyncsecond918273.cmd'),'@exit /b 0')
    # A real, isolated module catalog. Avoid the runner's large installed-module inventory.
    $moduleRoot=Join-Path $dir 'modules'; $probeName='PshlAsyncProbe918273'
    $probeModule=Join-Path $moduleRoot $probeName
    $null=[IO.Directory]::CreateDirectory($probeModule)
    $marker=Join-Path $probeModule 'imported.marker'
    [IO.File]::WriteAllText((Join-Path $probeModule ($probeName+'.psm1')), "[IO.File]::WriteAllText((Join-Path `$PSScriptRoot 'imported.marker'),'imported')`nfunction Get-PshlAsyncProbe918273 { 'probe' }")
    [IO.File]::WriteAllText((Join-Path $probeModule ($probeName+'.psd1')), "@{ RootModule='$probeName.psm1'; ModuleVersion='1.0.0'; GUID='b44af4b5-1a0b-49e9-91f7-2570767ecf6c'; FunctionsToExport=@('Get-PshlAsyncProbe918273'); CmdletsToExport=@(); AliasesToExport=@(); VariablesToExport=@() }")
    [IO.File]::WriteAllText((Join-Path $a 'pshlasyncscript918273.ps1'),'# discovery only')
    $env:PATH=$a; $env:PATHEXT='.COM;.EXE;.BAT;.CMD'; $env:PSModulePath=$moduleRoot
    $state=New-PshlCacheState -Settings @{refreshSeconds=15; fullRefreshSeconds=120; validateParameters=$true} -AsyncDiscovery
    $null=Update-PshlCache -State $state
    Assert-Equal $state.WorkerStarts 1 'initial worker scheduled'
    Assert-Equal $state.CatalogReady $false 'initial publication deferred'
    Assert-Equal ($type::IsSemanticCommandKnown('Get-Process')) $true 'main command present before complete catalog'
    Assert-Equal ($type::IsSemanticCommandKnown('g++')) $false 'plus command absent before discovery'
    Assert-Equal (Get-CommandTokenColor 'Get-Process') ($type::GetOptions().CommandColor) 'known command colored before completion'
    Assert-Equal (Get-CommandTokenColor 'pshlunknown918273') ($type::GetOptions().DefaultTokenColor) 'unknown stays neutral before completion'
    Assert-Equal ($type::IsSemanticCommandKnown('pshlunknown918273')) $false 'syntax fallback does not mark unknown as known'
    Complete-Catalog $state
    Assert-Equal ($type::IsSemanticCommandKnown('pshlasyncfirst918273')) $true 'external command discovered'
    Assert-Equal ($type::IsSemanticCommandKnown('g++')) $true 'plus executable discovered asynchronously'
    Assert-Equal ($type::IsSemanticCommandKnown('pshlasyncscript918273.ps1')) $true 'external PowerShell script discovered'
    Assert-Equal ($type::IsSemanticCommandKnown('Get-PshlAsyncProbe918273')) $true 'available module export discovered'
    Assert-Equal ([IO.File]::Exists($marker)) $false 'module not imported during discovery'
    Assert-Equal ($type::IsSemanticCommandKnown('Get-Process')) $true 'main-runspace cmdlet preserved'
    Assert-Equal ($type::SemanticParameterCommandCount() -gt 0) $true 'parameter snapshot present'
    Assert-Equal (Get-CommandTokenColor 'pshlunknown918273') ($type::GetOptions().ErrorColor) 'unknown red after complete catalog'
    # The requested cwd does not exist. Absolute search roots must still work.
    $missing=Join-Path $dir 'nonexistent-cwd'
    Start-PshlDiscoveryWorker -State $state -Location $missing -Key $state.DiscoveryKey
    Complete-Catalog $state
    Assert-Equal $state.CatalogReady $true 'absolute scan succeeds with missing requested cwd'
    Assert-Equal ($type::IsSemanticCommandKnown('pshlasyncfirst918273')) $true 'missing cwd retains external discovery'
    $starts=$state.WorkerStarts; $key=$state.DiscoveryKey
    Microsoft.PowerShell.Management\Set-Location -LiteralPath $b
    $null=Update-PshlCache -State $state -CheckNow
    Assert-Equal $state.DiscoveryKey $key 'absolute search roots ignore cd'
    Assert-Equal $state.WorkerStarts $starts 'cd does not rescan absolute search roots'
    Assert-Equal $state.CatalogReady $true 'cd preserves catalog'
    Assert-Equal ($type::IsSemanticCommandKnown('pshlasyncfirst918273')) $true 'cd preserves external names'
    $env:PATH=$a+';.'
    Assert-Equal ((Get-PshlDiscoveryKey -Location $a) -cne (Get-PshlDiscoveryKey -Location $b)) $true 'relative search roots include cwd'
    $env:PATH=$a
    Microsoft.PowerShell.Management\Set-Location -LiteralPath $oldLocation
    function global:pshlasyncfunction918273 { 'test' }
    $null=Update-PshlCache -State $state -CheckNow
    Assert-Equal ($type::IsSemanticCommandKnown('pshlasyncfunction918273')) $true 'main-runspace function published'
    Assert-Equal $state.WorkerStarts $starts 'function does not trigger broad scan'
    Remove-Item Function:\pshlasyncfunction918273
    $null=Update-PshlCache -State $state -CheckNow
    Assert-Equal ($type::IsSemanticCommandKnown('pshlasyncfunction918273')) $false 'main-runspace function removed'
    $null=Update-PshlCache -State $state -Force
    Wait-Worker $state
    $env:PATH=$b
    $null=Update-PshlCache -State $state -CheckNow
    Assert-Equal ($state.WorkerDiscards -ge 1) $true 'superseded worker discarded'
    Assert-Equal ($type::IsSemanticCommandKnown('pshlasyncfirst918273')) $false 'old PATH snapshot invalidated'
    Assert-Equal ($type::IsSemanticCommandKnown('g++')) $false 'plus command invalidated with old PATH'
    Assert-Equal ($type::IsSemanticCommandKnown('Get-Process')) $true 'PATH invalidation keeps main commands'
    Assert-Equal (Get-CommandTokenColor 'pshlunknown918273') ($type::GetOptions().DefaultTokenColor) 'PATH invalidation keeps misses neutral'
    Complete-Catalog $state
    Assert-Equal ($type::IsSemanticCommandKnown('pshlasyncsecond918273')) $true 'new PATH snapshot published'
    Assert-Equal ($type::IsSemanticCommandKnown('pshlasyncfirst918273')) $false 'old external command absent'
    Assert-Equal ($type::IsSemanticCommandKnown('Get-PshlAsyncProbe918273')) $true 'module export preserved after PATH change'
    Assert-Equal ([IO.File]::Exists($marker)) $false 'module still not imported'
    Assert-Equal $state.Failures 0 'no worker failures'
    Assert-Equal ($null -eq $state.Worker) $true 'completed worker disposed'
    Write-Host ('Last scan phases: native={0:F1} ms; modules={1:F1} ms; total={2:F1} ms' -f $state.LastNativeMs,$state.LastModuleMs,$state.LastFullMs)
    # Force a predictable blocked child process, not a slow machine or a flaky time race.
    $realScript=$state.WorkerScript
    $slow=Join-Path $dir "slow worker's probe.ps1"
    [IO.File]::WriteAllText($slow,"param([string]`$Request)`n[IO.File]::WriteAllText((Join-Path ([IO.Path]::GetDirectoryName(`$Request)) 'phase.txt'),'test-delay')`n[Threading.Thread]::Sleep(60000)")
    $state.WorkerScript=$slow
    $null=Update-PshlCache -State $state -Force
    $until=[datetime]::UtcNow.AddSeconds(15)
    while ((Get-PshlWorkerPhase $state.Worker) -ne 'test-delay') {
        if ($state.Worker.Process.HasExited -or [datetime]::UtcNow -gt $until) { throw 'Slow child did not reach test phase.' }
        Start-Sleep -Milliseconds 30
    }
    $oldWorkerPid=$state.Worker.Process.Id; $cancelCount=$state.WorkerCancels; $discardCount=$state.WorkerDiscards
    $state.WorkerScript=$realScript
    $null=Update-PshlCache -State $state -Force
    Assert-Equal $state.WorkerCancels ($cancelCount+1) 'force cancels active process'
    Assert-Equal $state.WorkerDiscards ($discardCount+1) 'active superseded generation discarded'
    Complete-Catalog $state
    Assert-Equal ($null -eq $state.Worker) $true 'replacement finishes after cancellation'
    $oldProc=$null
    try { $oldProc=[Diagnostics.Process]::GetProcessById($oldWorkerPid) } catch {}
    if ($oldProc) { try { Assert-Equal $oldProc.HasExited $true 'superseded process terminated' } finally { $oldProc.Dispose() } }
    else { Assert-Equal $true $true 'superseded process terminated' }
    $state.WorkerScript=$slow
    $null=Update-PshlCache -State $state -Force
    $until=[datetime]::UtcNow.AddSeconds(15)
    while ((Get-PshlWorkerPhase $state.Worker) -ne 'test-delay') {
        if ($state.Worker.Process.HasExited -or [datetime]::UtcNow -gt $until) { throw 'Slow child did not reach test phase.' }
        Start-Sleep -Milliseconds 30
    }
    $state.Worker.Guard.Dispose()
    $state.Worker.Guard=[Microsoft.PowerShell.PshlDiscoveryProcessGuard]::new($state.Worker.Process,200)
    Assert-Equal ($state.Worker.Process.WaitForExit(5000)) $true 'watchdog stops worker without prompt polling'
    Assert-Equal $state.Worker.Guard.TimeoutTriggered $true 'watchdog marked deadline'
    $null=Update-PshlCache -State $state -CheckNow
    Assert-Equal $state.WorkerTimeouts 1 'deadline counted'
    Assert-Equal $state.LastWorkerPhase 'test-delay' 'timeout reports blocking phase'
    Assert-Equal $state.CatalogReady $true 'timeout preserves same-key catalog'
    Assert-Equal ($type::IsSemanticCommandKnown('pshlasyncsecond918273')) $true 'timeout preserves known external names'
    Wait-Worker $state
    $null=Update-PshlCache -State $state -CheckNow
    Assert-Equal ($null -eq $state.Worker) $true 'timed out process cleaned up'
    Assert-Equal ($state.RetryAfterUtc -gt [datetime]::UtcNow) $true 'timeout retry backoff'
    $state.WorkerScript=$realScript
    $null=Update-PshlCache -State $state -Force
    Wait-Worker $state
    $null=Update-PshlCache -State $state -CheckNow
    Assert-Equal $state.LastError $null 'force recovers after timeout'
    Assert-Equal ($null -eq $state.Worker) $true 'recovered process cleaned up'
    Write-Host "$script:passed async discovery checks passed"
} catch { Write-Error -ErrorAction Continue $_; $exitCode=1 }
finally {
    if ($state -and $state.Worker) { Stop-PshlDiscoveryWorker -State $state -Wait }
    Microsoft.PowerShell.Management\Set-Location -LiteralPath $oldLocation
    Remove-Item Function:\pshlasyncfunction918273 -ErrorAction SilentlyContinue
    $env:PATH=$oldPath; $env:PSModulePath=$oldModulePath; $env:PATHEXT=$oldPathExt
    if ([IO.Directory]::Exists($dir)) { [IO.Directory]::Delete($dir,$true) }
}
exit $exitCode
