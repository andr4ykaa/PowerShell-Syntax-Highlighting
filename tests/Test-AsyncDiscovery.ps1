param([Parameter(Mandatory=$true)][string]$Root)
$ErrorActionPreference = 'Stop'
$oldPath=$env:PATH; $oldModulePath=$env:PSModulePath; $oldPathExt=$env:PATHEXT
$dir=Join-Path ([IO.Path]::GetTempPath()) ('pshl-async-'+[guid]::NewGuid().ToString('N'))
$state=$null; $exitCode=0; $script:passed=0
function Assert-Equal($actual,$expected,[string]$name) {
    if ($actual -ne $expected) { throw "$name : expected $expected, got $actual" }
    $script:passed++; Write-Host "PASS $name"
}
function Wait-Worker([hashtable]$State) {
    $until=[datetime]::UtcNow.AddSeconds(35)
    while ($State.Worker -and !$State.Worker.Handle.IsCompleted) {
        if ([datetime]::UtcNow -gt $until) {
            $job=$State.Worker
            Write-Host ('Worker timeout: invocation={0}; elapsed={1:F1}s' -f $job.PowerShell.InvocationStateInfo.State,([datetime]::UtcNow-$job.StartedUtc).TotalSeconds)
            foreach ($message in $job.PowerShell.Streams.Verbose) { Write-Host $message.Message }
            foreach ($record in $job.PowerShell.Streams.Error) { Write-Host ('Worker error: '+$record.ToString()) }
            throw 'Discovery worker timeout.'
        }
        Start-Sleep -Milliseconds 30
    }
    if ($State.Worker) {
        foreach ($message in $State.Worker.PowerShell.Streams.Verbose) { Write-Host $message.Message }
    }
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
    Assert-Equal ($type::SemanticCommandCount()) 0 'no false unknown verdict before complete catalog'
    Complete-Catalog $state
    Assert-Equal ($type::IsSemanticCommandKnown('pshlasyncfirst918273')) $true 'external command discovered'
    Assert-Equal ($type::IsSemanticCommandKnown('pshlasyncscript918273.ps1')) $true 'external PowerShell script discovered'
    Assert-Equal ($type::IsSemanticCommandKnown('Get-PshlAsyncProbe918273')) $true 'available module export discovered'
    Assert-Equal ([IO.File]::Exists($marker)) $false 'module not imported during discovery'
    Assert-Equal ($type::IsSemanticCommandKnown('Get-Process')) $true 'main-runspace cmdlet preserved'
    Assert-Equal ($type::SemanticParameterCommandCount() -gt 0) $true 'parameter snapshot present'
    $starts=$state.WorkerStarts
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
    Complete-Catalog $state
    Assert-Equal ($type::IsSemanticCommandKnown('pshlasyncsecond918273')) $true 'new PATH snapshot published'
    Assert-Equal ($type::IsSemanticCommandKnown('pshlasyncfirst918273')) $false 'old external command absent'
    Assert-Equal ($type::IsSemanticCommandKnown('Get-PshlAsyncProbe918273')) $true 'module export preserved after PATH change'
    Assert-Equal ([IO.File]::Exists($marker)) $false 'module still not imported'
    Assert-Equal $state.Failures 0 'no worker failures'
    Assert-Equal ($null -eq $state.Worker) $true 'completed worker disposed'
    Write-Host ('Last scan phases: native={0:F1} ms; modules={1:F1} ms; total={2:F1} ms' -f $state.LastNativeMs,$state.LastModuleMs,$state.LastFullMs)
    Write-Host "$script:passed async discovery checks passed"
} catch { Write-Error -ErrorAction Continue $_; $exitCode=1 }
finally {
    if ($state -and $state.Worker) { $state.Worker.PowerShell.Dispose() }
    Remove-Item Function:\pshlasyncfunction918273 -ErrorAction SilentlyContinue
    $env:PATH=$oldPath; $env:PSModulePath=$oldModulePath; $env:PATHEXT=$oldPathExt
    if ([IO.Directory]::Exists($dir)) { [IO.Directory]::Delete($dir,$true) }
}
exit $exitCode
