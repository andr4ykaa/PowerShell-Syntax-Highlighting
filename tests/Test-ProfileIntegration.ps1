[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$Root,
    [switch]$RunLauncherProbe
)
$ErrorActionPreference='Stop'
$script:passed=0
function Assert-True([bool]$ok,[string]$name) { if (!$ok) { throw "FAIL $name" }; $script:passed++; Write-Host ('PASS {0:D3} {1}' -f $script:passed,$name) }
$builds=@(Get-ChildItem -LiteralPath $Root -Directory -Filter 'build-*')
if ($builds.Count -ne 1) { throw 'Expected exactly one staged build.' }
$build=$builds[0].FullName
$enable=Join-Path $build 'Enable.ps1'
$manifest=Join-Path $build 'modules\PSReadLine\PSReadLine.psd1'
$moduleScript=Join-Path $build 'modules\PSReadLine\PSReadLine.psm1'
$oldPath=$env:PATH; $oldModulePath=$env:PSModulePath; $oldLocalAppData=$env:LOCALAPPDATA
$dir=Join-Path ([IO.Path]::GetTempPath()) ('pshl-profile-test-'+[guid]::NewGuid().ToString('N'))
$oldPrompt=(Get-Command prompt -CommandType Function).ScriptBlock
$exe=Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') {'pwsh.exe'} else {'powershell.exe'})
$lastExitCodeVariable=Microsoft.PowerShell.Utility\Get-Variable -Name LASTEXITCODE -Scope Global -ErrorAction Ignore
$hadLastExitCode=$null -ne $lastExitCodeVariable
$originalLastExitCode=if ($hadLastExitCode) { $lastExitCodeVariable.Value }
function Quote-PshlTestLiteral([string]$value) { "'"+$value.Replace("'","''")+"'" }
function Invoke-PshlTestChild([string]$code,[string]$config) {
    # Make terminating exceptions visible even when EncodedCommand uses CLIXML
    # on the native error stream. Explicit exit 1 checks below also name their failure.
    $wrapped='try {'+"`n"+$code+"`n"+'; exit 0 } catch { Write-Host ("CHILD ERROR: "+$_.Exception.Message); Write-Host $_.InvocationInfo.PositionMessage; Write-Host $_.ScriptStackTrace; exit 1 }'
    $encoded=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($wrapped))
    if ($config) { & $exe -NoLogo -NoProfile -NonInteractive -ConfigurationFile $config -EncodedCommand $encoded }
    else { & $exe -NoLogo -NoProfile -NonInteractive -EncodedCommand $encoded }
    if ($LASTEXITCODE -ne 0) { throw "Child probe failed: $LASTEXITCODE" }
}
try {
    $null=[IO.Directory]::CreateDirectory($dir)
    foreach ($file in @((Join-Path $Root 'Start.ps1'),(Join-Path $build 'Start.ps1'),$enable,(Join-Path $build 'ModulePath.ps1'),$moduleScript)) {
        $tokens=$null; $errors=$null
        $null=[System.Management.Automation.Language.Parser]::ParseFile($file,[ref]$tokens,[ref]$errors)
        Assert-True ($errors.Count -eq 0) ('parse '+[IO.Path]::GetFileName($file))
    }
    $moduleText=[IO.File]::ReadAllText($moduleScript)
    $statusIndex=$moduleText.IndexOf('$lastRunStatus = $?')
    $hookIndex=$moduleText.IndexOf('Invoke-PshlProfileReadLine',$statusIndex)
    $readIndex=$moduleText.IndexOf('[Microsoft.PowerShell.PSConsoleReadLine]::ReadLine',$hookIndex)
    Assert-True ($statusIndex -ge 0 -and $hookIndex -gt $statusIndex -and $readIndex -gt $hookIndex) 'original status capture precedes input hook'
    . (Join-Path $build 'ModulePath.ps1')
    Assert-True ((Join-PshlModulePath -Roots @('C:\a;C:\B\','c:/a/;c:\b;relative','C:\;C:;;relative')) -ceq 'C:\a;C:\B\;relative;C:\;C:') 'ordered dedup including drive root vs drive-relative'
    Assert-True ((Join-PshlModulePath -Roots @('a;B','b;A;c')) -ceq 'a;B;c') 'relative roots dedup without resolution'
    Assert-True ((Join-PshlModulePath -Roots @('  "C:\Modules" ;c:/modules/;relative')) -ceq 'C:\Modules;relative') 'quoted and padded absolute roots dedup'
    # Probe the exact assembly-path conflict in a separate process. Some Desktop
    # installations have no bundled PSReadLine (it is optional or installed elsewhere).
    # Prefer the bundled module; otherwise use a separate copy of the tested module.
    # The fallback still tests refusal of a different loaded assembly, not stock compatibility.
    $stockRoot=Join-Path $PSHOME 'Modules\PSReadLine'
    $stock=@()
    if (Test-Path -LiteralPath $stockRoot -PathType Container) {
        $stock=@(Get-ChildItem -LiteralPath $stockRoot -Filter PSReadLine.psd1 -File -Recurse | Select-Object -First 1)
    }
    if ($stock.Count) {
        $conflictManifest=$stock[0].FullName
        $conflictLabel='bundled DLL refused without replacement'
    } else {
        $alternate=Join-Path $dir 'alternate\PSReadLine'
        $null=[IO.Directory]::CreateDirectory((Split-Path -Parent $alternate))
        Copy-Item -LiteralPath (Split-Path -Parent $manifest) -Destination $alternate -Recurse -ErrorAction Stop
        $conflictManifest=Join-Path $alternate 'PSReadLine.psd1'
        $conflictLabel='alternate DLL path refused without replacement'
        Write-Host 'Bundled PSReadLine not found; using a separate module copy for the assembly-path conflict probe.'
    }
    $conflictDll=Join-Path (Split-Path -Parent $conflictManifest) 'Microsoft.PowerShell.PSReadLine.dll'
    $code='$ErrorActionPreference="Stop"; Import-Module '+(Quote-PshlTestLiteral $conflictManifest)+' -ErrorAction Stop; $before=[Microsoft.PowerShell.PSConsoleReadLine].Assembly.Location; if ($before -ine '+(Quote-PshlTestLiteral $conflictDll)+') { throw ("Unexpected conflict fixture DLL: "+$before) }; $blocked=$false; try { & '+(Quote-PshlTestLiteral $enable)+' } catch { $blocked=$_.Exception.Message -like "*different PSReadLine*" }; if (!$blocked -or $before -cne [Microsoft.PowerShell.PSConsoleReadLine].Assembly.Location -or (Get-Variable PshlProfileRegistration -Scope Global -ErrorAction Ignore)) { throw "Assembly conflict probe failed: refusal, loaded path or registration check" }; exit 0'
    Invoke-PshlTestChild $code
    Assert-True $true $conflictLabel
    if ($PSVersionTable.PSEdition -eq 'Core') {
        $config=Join-Path $dir 'startup.pssc'
        # Use a typed string array: the cmdlet serializer requires actual CLR strings
        # or hashtables, and does not unwrap PSObject array elements.
        New-PSSessionConfigurationFile -Path $config -SessionType Default -ModulesToImport ([string[]]@($manifest)) -ErrorAction Stop
        $code='$ErrorActionPreference="Stop"; if (!(Get-Module PSReadLine) -or [Microsoft.PowerShell.PSConsoleReadLine].Assembly.Location -ine '+(Quote-PshlTestLiteral (Join-Path $build 'modules\PSReadLine\Microsoft.PowerShell.PSReadLine.dll'))+') { throw "Core startup did not import the exact staged DLL" }; exit 0'
        Invoke-PshlTestChild $code $config
        Assert-True $true 'Core startup configuration imports exact DLL before command'
    } else { Assert-True (Test-Path -LiteralPath $manifest) 'Desktop manifest exists for startup selection' }
    # Run the negative fixture before restricting PATH/PSModulePath for the
    # positive cache test; child startup must have the original module roots.
    $code=@'
$ErrorActionPreference='Stop'
Import-Module __MANIFEST__ -Global -ErrorAction Stop
function global:Get-SemanticCacheStatus { 'USER FUNCTION' }
$expected='Conflicting command: Get-SemanticCacheStatus'
$caught=$null
try { & __ENABLE__ } catch { $caught=$_.Exception.Message }
$actual=Get-SemanticCacheStatus
$registration=Get-Variable -Name PshlProfileRegistration -Scope Global -ErrorAction Ignore
$registered=$null -ne $registration
Write-Host ('Name collision probe: caught=[{0}]; user result=[{1}]; registration exists={2}' -f $caught,($actual -join ', '),$registered)
if ($caught -cne $expected) { throw ('Expected ['+$expected+']; received ['+$caught+']') }
if ($actual -cne 'USER FUNCTION') { throw 'User function was replaced or changed.' }
if ($registered) { throw 'Unexpected profile registration after rejected activation.' }
'@
    $code=$code.Replace('__MANIFEST__',(Quote-PshlTestLiteral $manifest)).Replace('__ENABLE__',(Quote-PshlTestLiteral $enable))
    Invoke-PshlTestChild $code
    Assert-True $true 'conflicting user command preserved in isolated child'
    $rollbackStage=Join-Path $dir 'rollback-stage'
    Copy-Item -LiteralPath $build -Destination $rollbackStage -Recurse
    $rollbackHelper=Join-Path $rollbackStage 'modules\PSReadLine\SemanticSettings.ps1'
    $rollbackEnable=Join-Path $rollbackStage 'Enable.ps1'
    $code=@'
$ErrorActionPreference='Stop'
$helper=__HELPER__
$enable=__ENABLE__
$source=[IO.File]::ReadAllText($helper)
$tokens=$null
$errors=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile($helper,[ref]$tokens,[ref]$errors)
$names=@($ast.FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -like 'global:*'},$true) | ForEach-Object { $_.Name.Substring(7) })
try {
    [IO.File]::AppendAllText($helper,"`nthrow 'PSHL injected bootstrap failure'`n")
    $caught=$null
    try { & $enable } catch { $caught=$_.Exception.Message }
    if ($caught -cne 'PSHL injected bootstrap failure') { throw ('Unexpected bootstrap result: '+$caught) }
    if (Get-Variable PshlProfileRegistration -Scope Global -ErrorAction Ignore) { throw 'Bootstrap registration survived rollback.' }
    foreach ($name in $names) { if (Get-Command $name -ListImported -ErrorAction Ignore) { throw ('Helper survived rollback: '+$name) } }
} finally { [IO.File]::WriteAllText($helper,$source,[Text.UTF8Encoding]::new($false)) }
& $enable
if (!(Get-SemanticCacheStatus).enabled) { throw 'Retry did not activate.' }
Disable-SemanticHighlighting
'@
    $code=$code.Replace('__HELPER__',(Quote-PshlTestLiteral $rollbackHelper)).Replace('__ENABLE__',(Quote-PshlTestLiteral $rollbackEnable))
    Invoke-PshlTestChild $code
    Assert-True $true 'bootstrap failure rolls back helpers and permits retry'
    # A fixture for settings left by a real profile, without editing any actual profile.
    Import-Module $manifest -Global -ErrorAction Stop
    $module=Get-Module PSReadLine
    $type=[Microsoft.PowerShell.PSConsoleReadLine]
    function global:prompt { 'CUSTOM PROFILE PROMPT> ' }
    $prompt=(Get-Command prompt -CommandType Function).ScriptBlock
    Set-PSReadLineKeyHandler -Key F6 -Function BeginningOfLine
    Set-PSReadLineOption -MaximumHistoryCount 1234 -Colors @{Command='Magenta';Error='DarkRed';Parameter='Yellow'}
    $options=Get-PSReadLineOption
    $originalColors=@{Command=$options.CommandColor;Error=$options.ErrorColor;Parameter=$options.ParameterColor}
    $key=@(Get-PSReadLineKeyHandler -Bound | Where-Object Key -eq 'F6')[0].Function
    $env:PATH=$PSHOME; $env:PSModulePath=$dir; $env:LOCALAPPDATA=$dir
    $profileFiles=@($PROFILE.AllUsersAllHosts,$PROFILE.AllUsersCurrentHost,$PROFILE.CurrentUserAllHosts,$PROFILE.CurrentUserCurrentHost)
    $profileBefore=@(foreach($file in $profileFiles) { if (Test-Path -LiteralPath $file -PathType Leaf) { (Get-FileHash -LiteralPath $file).Hash } else {'missing'} })
    if (Get-Command Get-SemanticCacheStatus -ListImported -ErrorAction Ignore) { throw 'Unexpected helper conflict in positive-test process.' }
    & $enable
    $state=$global:PshlProfileRegistration.State
    Assert-True ($state.Initialized -and $state.AsyncDiscovery) 'profile activation initializes async cache'
    Assert-True ($type::SemanticCommandCount() -gt 0) 'profile activation publishes names'
    Assert-True ([object]::ReferenceEquals((Get-Command prompt -CommandType Function).ScriptBlock.Ast,$prompt.Ast)) 'prompt identity preserved'
    Assert-True ((prompt) -ceq 'CUSTOM PROFILE PROMPT> ') 'prompt output preserved'
    Assert-True (@(Get-PSReadLineKeyHandler -Bound | Where-Object Key -eq 'F6')[0].Function -eq $key) 'profile key binding preserved'
    Assert-True ((Get-PSReadLineOption).MaximumHistoryCount -eq 1234) 'profile history settings preserved'
    Assert-True ((Get-PSReadLineOption).CommandColor -ceq $originalColors.Command -and (Get-PSReadLineOption).ErrorColor -ceq $originalColors.Error -and (Get-PSReadLineOption).ParameterColor -ceq $originalColors.Parameter) 'default attach preserves colors'
    Assert-True ($env:PSModulePath -ceq $dir) 'direct attach does not modify module path'
    $exitJob=$global:PshlProfileRegistration.ExitJob
    & $enable
    Assert-True ([object]::ReferenceEquals($state,$global:PshlProfileRegistration.State) -and $exitJob.InstanceId -eq $global:PshlProfileRegistration.ExitJob.InstanceId) 'idempotent attach keeps cache and exit event'
    $savedStop=(Get-Item -LiteralPath Function:\Stop-PshlDiscoveryWorker).ScriptBlock
    try {
        function global:Stop-PshlDiscoveryWorker { param([hashtable]$State,[switch]$Wait) }
        $caught=$null
        try { Disable-SemanticHighlighting } catch { $caught=$_.Exception.Message }
        Assert-True ($caught -like '*cleanup incomplete*') 'non-completing stop reports cleanup failure'
        $status=Get-SemanticCacheStatus
        Assert-True (!$status.enabled -and $status.cleanupPending -and !$global:PshlProfileBeforeReadLine -and $type::SemanticCommandCount() -eq 0) 'stop timeout leaves semantics disabled'
        $blocked=$false
        try { & $enable } catch { $blocked=$_.Exception.Message -like '*cleanup incomplete*' }
        Assert-True $blocked 'reactivation cannot start another worker during cleanup'
    } finally { Set-Item -LiteralPath Function:\Stop-PshlDiscoveryWorker -Value $savedStop -Force }
    Disable-SemanticHighlighting
    Assert-True (!$global:PshlProfileRegistration.PendingState -and !$global:PshlProfileRegistration.ExitJob -and !(Get-SemanticCacheStatus).cleanupPending) 'retry completes pending cleanup'
    & $enable
    $state=$global:PshlProfileRegistration.State
    $exitJob=$global:PshlProfileRegistration.ExitJob
    # Refresh through the module boundary and confirm main-runspace functions
    # are still visible. The private hook itself must not enter the user catalog.
    function global:Get-PshlProfileFixture918273 { [CmdletBinding()]param([string]$Name) }
    try {
        $state.NextCheckUtc=[datetime]::MinValue
        & $module { Invoke-PshlProfileReadLine }
        Assert-True ($type::IsSemanticCommandKnown('Get-PshlProfileFixture918273')) 'input hook sees new global functions'
        Assert-True (!$type::IsSemanticCommandKnown('Invoke-PshlProfileReadLine')) 'private input hook not in user catalog'
    } finally { Remove-Item Function:global:Get-PshlProfileFixture918273 }
    $state.NextCheckUtc=[datetime]::UtcNow.AddHours(1)
    # Use the exact internal hook from the staged PSReadLine.psm1. Do not call
    # the interactive ReadLine loop in CI, which would block on console input.
    Push-Location Alias:\
    try {
        $state.ScopeAbsoluteSearchRoots=$true; $state.ScopePath=$env:PATH; $state.ScopeModulePath=$env:PSModulePath
        & $module { Invoke-PshlProfileReadLine }
        $field=$type.GetField('_semanticFileSystemContext',[Reflection.BindingFlags]'Static,NonPublic')
        Assert-True (!$field.GetValue($null)) 'input hook updates provider before deadline'
    } finally { Pop-Location }
    & $module { Invoke-PshlProfileReadLine }
    Assert-True ($field.GetValue($null)) 'input hook restores filesystem context'
    $callback=$global:PshlProfileBeforeReadLine
    $testLastExitCodeVariable=Microsoft.PowerShell.Utility\Get-Variable -Name LASTEXITCODE -Scope Global -ErrorAction Ignore
    $testHadLastExitCode=$null -ne $testLastExitCodeVariable
    $testOriginalLastExitCode=if ($testHadLastExitCode) { $testLastExitCodeVariable.Value }
    $global:LASTEXITCODE=73
    try {
        $global:PshlProfileBeforeReadLine={ $global:LASTEXITCODE=99; 'discard me' }
        $output=@(& $module { Invoke-PshlProfileReadLine })
        Assert-True ($global:LASTEXITCODE -eq 73) 'input hook preserves LASTEXITCODE'
        Assert-True ($output.Count -eq 0) 'input hook suppresses callback output'
    } finally {
        $global:PshlProfileBeforeReadLine=$callback
        if ($testHadLastExitCode) { $global:LASTEXITCODE=$testOriginalLastExitCode }
        else { Microsoft.PowerShell.Utility\Remove-Variable -Name LASTEXITCODE -Scope Global -Force -ErrorAction SilentlyContinue }
    }
    Disable-SemanticHighlighting
    Assert-True (!$state.Worker -and !$global:PshlProfileRegistration.State) 'disable stops worker and clears registration state'
    Assert-True (!$global:PshlProfileRegistration.CleanupPending -and $null -eq $global:PshlProfileRegistration.PendingState) 'disable leaves no cleanup pending'
    Assert-True ($type::SemanticCommandCount() -eq 0 -and $type::SemanticParameterCommandCount() -eq 0) 'disable clears semantic snapshots'
    Assert-True (!$global:PshlProfileBeforeReadLine) 'disable removes input callback'
    $tokens=$null; $errors=$null
    $ast=[System.Management.Automation.Language.Parser]::ParseInput('pshlMissing918273 -Bad',[ref]$tokens,[ref]$errors)
    $instance=$type.GetField('_singleton',[Reflection.BindingFlags]'NonPublic,Static').GetValue($null)
    $update=$type.GetMethod('UpdateSemanticParameterOffsets',[Reflection.BindingFlags]'NonPublic,Instance')
    $null=$update.Invoke($instance,[object[]]@($ast.PSObject.BaseObject))
    $render=$type.GetMethod('GetTokenColor',[Reflection.BindingFlags]'NonPublic,Instance')
    $commandToken=@($tokens | Where-Object { $_.TokenFlags -band [System.Management.Automation.Language.TokenFlags]::CommandName })[0]
    Assert-True ($render.Invoke($instance,[object[]]@($commandToken.PSObject.BaseObject)) -ceq (Get-PSReadLineOption).CommandColor) 'disabled renderer falls back to command syntax color'
    Assert-True (@(Get-EventSubscriber -SourceIdentifier PowerShell.Exiting -ErrorAction Ignore | Where-Object { $_.Action -and $_.Action.InstanceId -eq $exitJob.InstanceId }).Count -eq 0) 'disable unregisters owned exit event'
    Assert-True ((Get-Module PSReadLine).ModuleBase -ieq $module.ModuleBase) 'disable does not unload module'
    Assert-True (!(Get-SemanticCacheStatus).enabled) 'disabled diagnostic state'
    Disable-SemanticHighlighting
    & $enable -ApplyColors
    $after=Get-PSReadLineOption
    Assert-True ($after.CommandColor -cne $originalColors.Command -and $after.ErrorColor -cne $originalColors.Error -and $after.ParameterColor -cne $originalColors.Parameter) 'explicit apply uses configured semantic colors'
    Set-PSReadLineOption -Colors @{Parameter='White'}
    $userColor=(Get-PSReadLineOption).ParameterColor
    Disable-SemanticHighlighting
    Assert-True (!$global:PshlProfileRegistration.CleanupPending -and $null -eq $global:PshlProfileRegistration.PendingState) 'reactivation disable leaves no cleanup pending'
    $after=Get-PSReadLineOption
    Assert-True ($after.CommandColor -ceq $originalColors.Command -and $after.ErrorColor -ceq $originalColors.Error) 'disable restores owned colors'
    Assert-True ($after.ParameterColor -ceq $userColor) 'disable preserves user color changes'
    Assert-True ((prompt) -ceq 'CUSTOM PROFILE PROMPT> ' -and @(Get-PSReadLineKeyHandler -Bound | Where-Object Key -eq 'F6')[0].Function -eq $key) 'profile prompt and key binding survive lifecycle'
    $originalUpdate=(Get-Item -LiteralPath Function:\Update-PshlCache).ScriptBlock
    try {
        function global:Update-PshlCache { param([hashtable]$State,[switch]$Force) throw 'PSHL injected activation failure' }
        $caught=$null
        try { & $enable -ApplyColors } catch { $caught=$_.Exception.Message }
        Assert-True ($caught -ceq 'PSHL injected activation failure') 'activation failure propagates original error'
        Assert-True (!$global:PshlProfileRegistration.State -and !$global:PshlProfileRegistration.PendingState -and !$global:PshlProfileRegistration.ExitJob -and !$global:PshlProfileBeforeReadLine -and $type::SemanticCommandCount() -eq 0) 'activation failure detaches state and event'
        $failureColors=Get-PSReadLineOption
        Assert-True ($failureColors.CommandColor -ceq $originalColors.Command -and $failureColors.ErrorColor -ceq $originalColors.Error -and $failureColors.ParameterColor -ceq $userColor) 'activation failure restores owned and user colors'
    } finally { Set-Item -LiteralPath Function:\Update-PshlCache -Value $originalUpdate -Force }
    & $enable
    $state=$global:PshlProfileRegistration.State
    Assert-True ($state.Initialized -and (Get-SemanticCacheStatus).enabled) 'activation retries after initialization exception'
    try {
        function global:Update-PshlCache { param([hashtable]$State,[switch]$Force) throw 'PSHL injected hook failure' }
        & $module { Invoke-PshlProfileReadLine }
        Assert-True (!$state.Initialized -and $state.LastError -ceq 'PSHL injected hook failure' -and $state.NextCheckUtc -eq [datetime]::MinValue -and $type::SemanticCommandCount() -eq 0) 'hook failure clears stale snapshots and schedules recovery'
    } finally { Set-Item -LiteralPath Function:\Update-PshlCache -Value $originalUpdate -Force }
    & $module { Invoke-PshlProfileReadLine }
    Assert-True ($state.Initialized -and $type::SemanticCommandCount() -gt 0) 'next hook recovers after transient failure'
    Disable-SemanticHighlighting
    function global:PSConsoleHostReadLine { 'PSHL TEST WRAPPER' }
    try {
        $warnings=@()
        & $enable -WarningVariable warnings
        Assert-True (@($warnings | Where-Object { $_ -like '*PSConsoleHostReadLine is overridden*' }).Count -gt 0) 'shadowed ReadLine entry warns'
        Assert-True ((PSConsoleHostReadLine) -ceq 'PSHL TEST WRAPPER') 'user ReadLine wrapper preserved'
        Disable-SemanticHighlighting
    } finally { Remove-Item -LiteralPath 'Function:\PSConsoleHostReadLine' -ErrorAction Stop }
    $profileAfter=@(foreach($file in $profileFiles) { if (Test-Path -LiteralPath $file -PathType Leaf) { (Get-FileHash -LiteralPath $file).Hash } else {'missing'} })
    Assert-True (($profileBefore -join ';') -ceq ($profileAfter -join ';')) 'actual profile files unchanged'
    if ($RunLauncherProbe) {
        & (Join-Path $PSScriptRoot 'Test-ProfileLauncher.ps1') -Build $build -Directory $dir -Exe $exe -OriginalPath $oldPath -OriginalModulePath $oldModulePath -OriginalLocalAppData $oldLocalAppData
        Assert-True $true 'actual Start.ps1 -UseProfile -PreserveColors child completed'
        Assert-True (@(Get-ChildItem -LiteralPath $dir -Filter 'psrl-semantic-*.pssc' -File -ErrorAction SilentlyContinue).Count -eq 0) 'launcher leaves no temporary PSSC'
    }
    Write-Host "$script:passed profile integration checks passed"
    exit 0
} catch {
    Write-Error -ErrorAction Continue $_
    exit 1
} finally {
    if (Get-Variable -Name PshlProfileRegistration -Scope Global -ErrorAction Ignore) { try { Disable-SemanticHighlighting } catch { Write-Warning $_ } }
    Set-Item Function:global:prompt -Value $oldPrompt
    $env:PATH=$oldPath; $env:PSModulePath=$oldModulePath; $env:LOCALAPPDATA=$oldLocalAppData
    if (Test-Path -LiteralPath $dir) { [IO.Directory]::Delete($dir,$true) }
    if ($hadLastExitCode) { $global:LASTEXITCODE=$originalLastExitCode }
    else { Microsoft.PowerShell.Utility\Remove-Variable -Name LASTEXITCODE -Scope Global -Force -ErrorAction SilentlyContinue }
}
