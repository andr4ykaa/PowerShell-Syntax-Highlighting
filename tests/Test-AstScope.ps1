[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$Root,[ValidateRange(100,100000)][int]$Iterations=2000)
$ErrorActionPreference='Stop'
$builds=@(Get-ChildItem -LiteralPath $Root -Directory -Filter 'build-*')
if ($builds.Count -ne 1) { throw 'Expected exactly one staged build.' }
$module=Join-Path $builds[0].FullName 'modules\PSReadLine'
Import-Module (Join-Path $module 'PSReadLine.psd1') -ErrorAction Stop
$type=[Microsoft.PowerShell.PSConsoleReadLine]
if (![string]::Equals($type.Assembly.Location,(Join-Path $module 'Microsoft.PowerShell.PSReadLine.dll'),[StringComparison]::OrdinalIgnoreCase)) { throw 'Wrong module assembly' }
$instance=$type.GetField('_singleton',[Reflection.BindingFlags]'NonPublic,Static').GetValue($null)
$renderer=$type.GetMethod('GetTokenColor',[Reflection.BindingFlags]'NonPublic,Instance')
$offsets=$type.GetMethod('UpdateSemanticParameterOffsets',[Reflection.BindingFlags]'NonPublic,Instance')
Set-PSReadLineOption -Colors @{Command='Green';Error='Red';Parameter='Cyan';Default='White'}
$options=$type::GetOptions()
$normal=[string]$options.ParameterColor; $red=[string]$options.ErrorColor; $green=[string]$options.CommandColor; $neutral=[string]$options.DefaultTokenColor
$type::SetSemanticAmbiguousColor([ConsoleColor]::Yellow)
$yellow="$([char]27)[93m"
if (@($normal,$red,$green,$neutral,$yellow | Select-Object -Unique).Count -ne 5) { throw 'Expected distinguishable test colors' }
$script:passed=0
function Assert-Equal($actual,$expected,[string]$name) {
    if ($actual -cne $expected) { throw "$name : expected '$expected', got '$actual'" }
    $script:passed++; Write-Host ('PASS {0:D3} {1}' -f $script:passed,$name)
}
function Read-Ast([string]$line,[switch]$AllowErrors) {
    $tokens=$null; $errors=$null
    $ast=[System.Management.Automation.Language.Parser]::ParseInput($line,[ref]$tokens,[ref]$errors)
    if (!$AllowErrors -and $errors.Count) { throw "Invalid test input: $line : $($errors[0].Message)" }
    [pscustomobject]@{Ast=$ast;Tokens=$tokens}
}
function Get-Colors([string]$line,[string]$spelling,[switch]$Command) {
    $parsed=Read-Ast $line
    $null=$offsets.Invoke($instance,[object[]]@($parsed.Ast.PSObject.BaseObject))
    $commandOffsets=@()
    if ($Command) { $commandOffsets=@($parsed.Ast.FindAll({param($n) $n -is [System.Management.Automation.Language.CommandAst]},$true) | ForEach-Object { if ($_.CommandElements.Count) { $_.CommandElements[0].Extent.StartOffset } }) }
    foreach ($token in $parsed.Tokens) {
        if ($token.Text -cne $spelling) { continue }
        if ($Command) {
            if (!($token.TokenFlags -band [System.Management.Automation.Language.TokenFlags]::CommandName) -or $token.Extent.StartOffset -notin $commandOffsets) { continue }
        } elseif ($token.Kind -ne [System.Management.Automation.Language.TokenKind]::Parameter) { continue }
        [string]$renderer.Invoke($instance,[object[]]@($token.PSObject.BaseObject))
    }
}
function Test-Colors([string]$line,[string]$spelling,[string[]]$expected,[switch]$Command) {
    $actual=@(Get-Colors $line $spelling -Command:$Command)
    if ($actual.Count -ne $expected.Count) { throw "Wrong token count ($($actual.Count)) for $spelling in $line" }
    Assert-Equal ([string]::Join('|',$actual)) ([string]::Join('|',$expected)) "$line / $spelling"
}
$null=$type::SetSemanticCommandNames([string[]]@('Get-Process','Get-Date','Select-Object','ForEach-Object','Set-Alias','gps','pshlmutate','pshlchain','pshlfunction','pshlfnalias','pshlcycle','pshlcycle2','pshlduplicate','cd','rm','cp','mv','mkdir','md','Remove-Item','Copy-Item','Move-Item','Set-Location','New-Item','Set-Item','Pop-Location'))
$specs=[string[]]@('Get-Process|Name|Name|formal','Get-Process|Id|Id|formal','Get-Process|InputObject|InputObject|formal','Get-Process|IncludeUserName|IncludeUserName|formal','Get-Process|InformationAction|InformationAction|common','Get-Date|Date|Date|formal','Select-Object|Property|Property|formal','gps|Name|Name|formal')
$null=$type::SetSemanticParameterNames($specs)
$type::SetSemanticScopeInventory([string[]]@('gps|Get-Process','pshlmutate|Set-Alias','pshlchain|pshlmutate','pshlfunction|','pshlfnalias|pshlfunction','pshlcycle|pshlcycle2','pshlcycle2|pshlcycle','pshlduplicate|Get-Process','pshlduplicate|Get-Date','cd|Set-Location','rm|Remove-Item','cp|Copy-Item','mv|Move-Item','md|mkdir','mkdir|@file:mkdir','Remove-Item|@file:Remove-Item','Copy-Item|@file:Copy-Item','Move-Item|@file:Move-Item','Set-Location|@file:Set-Location','New-Item|@file:New-Item','Set-Item|@file:Set-Item'))
$type::SetSemanticScopeContext($true,$true)
# Positive coverage: current execution scope, no explicit resolution effects.
Test-Colors 'Get-Date; Get-Process -Bad' '-Bad' @($red)
Test-Colors 'Get-Process -Bad; Get-Process -Bad' '-Bad' @($red,$red)
Test-Colors 'Get-Date -Name; Get-Process -Name' '-Name' @($red,$normal)
Test-Colors '$p = Get-Process -Bad' '-Bad' @($red)
Test-Colors '$p = (Get-Process -Bad)' '-Bad' @($red)
Test-Colors '$p = $(Get-Process -Bad)' '-Bad' @($red)
Test-Colors '$p = @(Get-Process -Bad)' '-Bad' @($red)
Test-Colors 'Get-Process -Name $(Get-Date -Bad)' '-Bad' @($red)
Test-Colors 'if ($true) { Get-Process -Bad } else { Get-Process -Bad }' '-Bad' @($red,$red)
Test-Colors 'if (Get-Process -Bad) { Get-Date }' '-Bad' @($red)
Test-Colors 'foreach ($p in 1,2) { Get-Process -Bad }' '-Bad' @($red)
Test-Colors 'while ($false) { Get-Process -Bad }' '-Bad' @($red)
Test-Colors 'for ($i=0; $i -lt 1; $i++) { Get-Process -Bad }' '-Bad' @($red)
Test-Colors 'switch (1) { 1 { Get-Process -Bad } }' '-Bad' @($red)
Test-Colors 'try { Get-Process -Bad } catch { Get-Date -Bad }' '-Bad' @($red,$red)
Test-Colors "Get-Date`nGet-Process -Bad" '-Bad' @($red)
Test-Colors '$p = Get-Process -In' '-In' @($yellow)
Test-Colors 'Get-Date; gps -Bad' '-Bad' @($red)
Test-Colors 'Get-Process -Name $env:USERNAME -Bad' '-Bad' @($red)
Test-Colors 'Get-Process -Bad | Select-Object -Bad' '-Bad' @($red,$red)
# Everyday scope regressions: inert bodies must not affect the outer input.
Test-Colors 'Get-Process -Bad | ForEach-Object { $_.ToString() }' '-Bad' @($red)
Test-Colors 'Get-Process | ForEach-Object { $_.ToString() }' 'Get-Process' @($green) -Command
Test-Colors 'Get-Process | ForEach-Object { $_.ToString() }' 'ForEach-Object' @($green) -Command
Test-Colors 'Get-Process -Name (Get-Date).ToString() -Bad' '-Bad' @($red)
Test-Colors 'Get-Process -Name (Get-Date).ToString()' 'Get-Process' @($green) -Command
Test-Colors '$b = { function foo {} }; Get-Process -Bad' '-Bad' @($red)
Test-Colors '$b = { $x.Mutate(); Set-Alias gps Get-Date }; Get-Process -Bad' '-Bad' @($red)
Test-Colors '$b = { ${function:Get-Process} = {} }; Get-Process -Bad' '-Bad' @($red)
Test-Colors 'Get-Process | ForEach-Object { Get-Process }' 'Get-Process' @($green,$green) -Command
Test-Colors 'Get-Process | ForEach-Object { Set-Alias gps Get-Date }; gps -Bad' '-Bad' @($normal)
Test-Colors 'Get-Process | ForEach-Object { $x.Mutate() }; Get-Process -Bad' '-Bad' @($normal)
Test-Colors 'Get-Process -Name $obj.ToString() -Bad' '-Bad' @($normal)
Test-Colors 'mkdir build; Get-Process -Bad' '-Bad' @($red)
Test-Colors 'md build; Get-Process -Bad' '-Bad' @($red)
Test-Colors 'rm old.log; pshlunknown918273' 'pshlunknown918273' @($red) -Command
Test-Colors 'rm -LiteralPath old.log -Force; Get-Process -Bad' '-Bad' @($red)
Test-Colors 'cp a b; Get-Process -Bad' '-Bad' @($red)
Test-Colors 'mv a b; Get-Process -Bad' '-Bad' @($red)
Test-Colors 'cd build; Get-Process -Bad' '-Bad' @($red)
Test-Colors 'cd Alias:; Get-Process -Bad' '-Bad' @($normal)
Test-Colors 'rm Alias:gps; Get-Process -Bad' '-Bad' @($normal)
Test-Colors 'rm $path; Get-Process -Bad' '-Bad' @($normal)
Test-Colors 'rm @paths; Get-Process -Bad' '-Bad' @($normal)
Test-Colors 'rm -Pa old.log; Get-Process -Bad' '-Bad' @($normal)
Test-Colors 'Get-Date | rm old.log; Get-Process -Bad' '-Bad' @($normal)
Test-Colors 'Pop-Location; Get-Process -Bad' '-Bad' @($normal)
$type::SetSemanticScopeContext($false,$true)
Test-Colors 'rm gps; Get-Process -Bad' '-Bad' @($normal)
$type::SetSemanticScopeContext($true,$false)
Test-Colors 'cd build; Get-Process -Bad' '-Bad' @($normal)
$type::SetSemanticScopeContext($true,$true)
# Deferred code and possible command-resolution mutation are not interpreted.
Test-Colors 'Get-Process -Bad; ForEach-Object { Get-Process -Bad }' '-Bad' @($red,$normal)
Test-Colors '$s = { Get-Process -Bad }' '-Bad' @($normal)
Test-Colors '$s = { Get-Process -Bad }' 'Get-Process' @($green) -Command
Test-Colors '$s = { pshlunknown918273 }' 'pshlunknown918273' @($neutral) -Command
Test-Colors '$s = { g++abracadabra918273 }' 'g++abracadabra918273' @($neutral) -Command
Test-Colors '& $command; g++abracadabra918273' 'g++abracadabra918273' @($neutral) -Command
Test-Colors 'function Get-Process { param($Bad) }; Get-Process -Bad' '-Bad' @($normal)
Test-Colors 'function pshlnewfunction { }; pshlnewfunction' 'pshlnewfunction' @($neutral) -Command
Test-Colors 'Get-Process -Bad; function Get-Process {}' '-Bad' @($normal)
Test-Colors 'if ($false) { Set-Alias Get-Process Get-Date }; Get-Process -Bad' '-Bad' @($normal)
Test-Colors 'Set-Alias gps Get-Date; gps -Bad' '-Bad' @($normal)
Test-Colors 'pshlchain gps Get-Date; gps -Bad' '-Bad' @($normal)
Test-Colors 'pshlfnalias; Get-Process -Bad' '-Bad' @($normal)
Test-Colors 'pshlcycle; Get-Process -Bad' '-Bad' @($normal)
Test-Colors 'pshlduplicate; Get-Process -Bad' '-Bad' @($normal)
Test-Colors 'Microsoft.PowerShell.Utility\Set-Alias gps Get-Date; gps -Bad' '-Bad' @($normal)
Test-Colors '${function:Get-Process} = {}; Get-Process -Bad' '-Bad' @($normal)
Test-Colors '$env:PATH = ""; Get-Process -Bad' '-Bad' @($normal)
Test-Colors 'Set-Item function:Get-Process {}; Get-Process -Bad' '-Bad' @($normal)
Test-Colors 'Import-Module Fake; Get-Process -Bad' '-Bad' @($normal)
Test-Colors '. .\script.ps1; Get-Process -Bad' '-Bad' @($normal)
Test-Colors '& $command; Get-Process -Bad' '-Bad' @($normal)
Test-Colors '& { Get-Process -Bad }' '-Bad' @($normal)
Test-Colors "& 'Get-Process' -Bad" '-Bad' @($normal)
Test-Colors 'Get-Process @args -Bad; Get-Date -Bad' '-Bad' @($normal,$red)
Test-Colors 'Get-Process -Bad; $x.Mutate()' '-Bad' @($normal)
Test-Colors 'cd' 'cd' @($green) -Command
Test-Colors 'pshlfunction' 'pshlfunction' @($green) -Command
Test-Colors 'Get-Process -Bad' '-Bad' @($red)
Test-Colors 'pshlunknown918273' 'pshlunknown918273' @($red) -Command
Test-Colors 'Get-Process -Name' '-Name' @($normal)
# Incomplete input should not carry a previous buffer's offsets into the next one.
$null=Get-Colors 'Get-Process -Bad' '-Bad'
$null=$offsets.Invoke($instance,[object[]]@($null))
$parsed=Read-Ast 'Get-Process -Bad'
$token=@($parsed.Tokens | Where-Object Text -eq '-Bad')[0]
Assert-Equal ([string]$renderer.Invoke($instance,[object[]]@($token.PSObject.BaseObject))) $normal 'null AST clears previous offsets'
# Real binder differential: safe advanced function, fixed literal calls only.
function Invoke-PshlBinderFixture {
    [CmdletBinding()]param([Alias('Names','Label')][string]$Name,[string]$Namespace,[string]$InputObject)
    return $true
}
$fixtureRows=[Collections.Generic.List[string]]::new()
$common=@('Verbose','Debug','ErrorAction','WarningAction','InformationAction','ProgressAction','ErrorVariable','WarningVariable','InformationVariable','OutVariable','OutBuffer','PipelineVariable')
foreach ($p in (Get-Command Invoke-PshlBinderFixture -CommandType Function).Parameters.Values) {
    $kind=if ($p.Name -in $common) {'common'} else {'formal'}
    foreach ($spelling in @($p.Name)+@($p.Aliases)) { if ($spelling) { $fixtureRows.Add("Invoke-PshlBinderFixture|$spelling|$($p.Name)|$kind") } }
}
$null=$type::SetSemanticParameterNames($fixtureRows.ToArray())
$cases=@(
    @{Line='Invoke-PshlBinderFixture -Name x';Token='-Name';Call={Invoke-PshlBinderFixture -Name x};Verdict='Valid'},
    @{Line='Invoke-PshlBinderFixture -Names x';Token='-Names';Call={Invoke-PshlBinderFixture -Names x};Verdict='Valid'},
    @{Line='Invoke-PshlBinderFixture -Lab x';Token='-Lab';Call={Invoke-PshlBinderFixture -Lab x};Verdict='Valid'},
    @{Line='Invoke-PshlBinderFixture -Na x';Token='-Na';Call={Invoke-PshlBinderFixture -Na x};Verdict='Ambiguous'},
    @{Line='Invoke-PshlBinderFixture -In x';Token='-In';Call={Invoke-PshlBinderFixture -In x};Verdict='Valid'},
    @{Line='Invoke-PshlBinderFixture -InformationA SilentlyContinue';Token='-InformationA';Call={Invoke-PshlBinderFixture -InformationA SilentlyContinue};Verdict='Valid'},
    @{Line='Invoke-PshlBinderFixture -Inf SilentlyContinue';Token='-Inf';Call={Invoke-PshlBinderFixture -Inf SilentlyContinue};Verdict='Ambiguous'},
    @{Line='Invoke-PshlBinderFixture -Ver';Token='-Ver';Call={Invoke-PshlBinderFixture -Ver};Verdict='Valid'},
    @{Line='Invoke-PshlBinderFixture -NoSuchParameter x';Token='-NoSuchParameter';Call={Invoke-PshlBinderFixture -NoSuchParameter x};Verdict='Unknown'}
)
foreach ($case in $cases) {
    $actual='Valid'
    try { if ((& $case.Call) -ne $true) { throw 'Unexpected fixture output' } }
    catch {
        $id=($_.FullyQualifiedErrorId -split ',')[0]
        if ($id -eq 'AmbiguousParameter') { $actual='Ambiguous' }
        elseif ($id -eq 'NamedParameterNotFound') { $actual='Unknown' }
        else { throw }
    }
    Assert-Equal $actual $case.Verdict "actual binder $($case.Token)"
    $expected=if ($actual -eq 'Ambiguous') {$yellow} elseif ($actual -eq 'Unknown') {$red} else {$normal}
    Test-Colors $case.Line $case.Token @($expected)
}
# Real inventory wiring: arbitrary alias chains to a mutator and a function.
. (Join-Path $module 'SemanticSettings.ps1')
function global:pshlScopeFixture918273 { 'fixture' }
Set-Alias -Name pshlScopeMutator918273 -Value Set-Alias -Scope Global
Set-Alias -Name pshlScopeChain918273 -Value pshlScopeMutator918273 -Scope Global
Set-Alias -Name pshlScopeFn918273 -Value pshlScopeFixture918273 -Scope Global
try {
    $state=New-PshlCacheState -Settings @{refreshSeconds=15;fullRefreshSeconds=120;validateParameters=$true} -FullDiscovery {param($inventory) [string[]]@($inventory.Commands.Name)}
    $null=Microsoft.PowerShell.Management\Get-Process -Id $PID
    $null=Update-PshlCache -State $state
    Assert-Equal $state.Failures 0 'real inventory publication'
    $type::SetSemanticScopeContext($true,$true)
    Test-Colors 'Remove-Item old.log; Get-Process -Bad' '-Bad' @($red)
    Test-Colors 'mkdir build; Get-Process -Bad' '-Bad' @($red)
    Test-Colors 'mkdir Function:foo; Get-Process -Bad' '-Bad' @($normal)
    $savedMkdir=(Microsoft.PowerShell.Core\Get-Command mkdir -CommandType Function -ErrorAction Stop).ScriptBlock
    try {
        Set-Item Function:global:mkdir -Value { 'redefined fixture' }
        $null=Update-PshlCache -State $state -CheckNow
        Assert-Equal $state.Failures 0 'mkdir redefinition detected by inventory'
        $type::SetSemanticScopeContext($true,$true)
        Test-Colors 'mkdir build; Get-Process -Bad' '-Bad' @($normal)
    } finally {
        Set-Item Function:global:mkdir -Value $savedMkdir
        $null=Update-PshlCache -State $state -CheckNow
    }
    $type::SetSemanticScopeContext($true,$true)
    Test-Colors 'mkdir build; Get-Process -Bad' '-Bad' @($red)
    # Exercise the actual staged launcher prompt, not just its cache helper.
    $launcherTokens=$null; $launcherErrors=$null
    $launcherAst=[System.Management.Automation.Language.Parser]::ParseFile((Join-Path $builds[0].FullName 'Start.ps1'),[ref]$launcherTokens,[ref]$launcherErrors)
    Assert-Equal $launcherErrors.Count 0 'staged launcher parses'
    $promptNodes=@($launcherAst.FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ieq 'global:prompt'},$true))
    Assert-Equal $promptNodes.Count 1 'staged launcher defines one global prompt'
    $body=$promptNodes[0].Body.Extent.Text
    $promptBody=[scriptblock]::Create($body.Substring(1,$body.Length-2))
    $previousState=Get-Variable -Name PshlCacheState -Scope Global -ErrorAction SilentlyContinue
    $previousStateValue=if ($previousState) { $previousState.Value } else { $null }
    $savedPath=$env:PATH; $savedModulePath=$env:PSModulePath
    $global:PshlCacheState=$state
    $savedAsync=$state.AsyncDiscovery
    Push-Location -LiteralPath ([IO.Path]::GetTempPath())
    try {
        $state.AsyncDiscovery=$true
        # Controlled absolute roots; no real discovery should run in this test.
        $env:PATH=$PSHOME; $env:PSModulePath=Join-Path $PSHOME 'Modules'
        $state.NextCheckUtc=[datetime]::UtcNow.AddMinutes(5)
        $checks=$state.Checks; $full=$state.FullRefreshes; $skips=$state.FastSkips; $starts=$state.WorkerStarts
        $null=& $promptBody
        Test-Colors 'Remove-Item old.log; Get-Process -Bad' '-Bad' @($red)
        Push-Location Alias:
        try {
            $null=& $promptBody
            Test-Colors 'Remove-Item gps; Get-Process -Bad' '-Bad' @($normal)
        } finally { Pop-Location }
        $null=& $promptBody
        Test-Colors 'Remove-Item old.log; Get-Process -Bad' '-Bad' @($red)
        $env:PATH='.;'+$env:PATH
        $null=& $promptBody
        Test-Colors 'Remove-Item old.log; Get-Process -Bad' '-Bad' @($normal)
        $env:PATH=$PSHOME
        $null=& $promptBody
        Test-Colors 'Remove-Item old.log; Get-Process -Bad' '-Bad' @($red)
        Assert-Equal $state.Checks $checks 'prompt context changes do not enter discovery'
        Assert-Equal $state.FullRefreshes $full 'prompt context changes do not scan'
        Assert-Equal $state.WorkerStarts $starts 'not-due prompts do not start a worker'
        Assert-Equal ($state.FastSkips-$skips) 5 'each not-due prompt increments fast skip once'
        # Measure just the production not-due helper, without host output.
        $sw=[Diagnostics.Stopwatch]::StartNew()
        for ($i=0;$i -lt 500;$i++) { $null=Update-PshlCache -State $state }
        $sw.Stop()
        Write-Host ('Prompt context fast path: mean={0:F2} us; n=500 (no host output)' -f ($sw.Elapsed.TotalMilliseconds*2))
    } finally {
        $state.AsyncDiscovery=$savedAsync
        $env:PATH=$savedPath; $env:PSModulePath=$savedModulePath
        Pop-Location
        if ($previousState) { $global:PshlCacheState=$previousStateValue } else { Remove-Variable -Name PshlCacheState -Scope Global -ErrorAction SilentlyContinue }
        $null=Update-PshlCache -State $state
    }
    Test-Colors 'pshlScopeChain918273 gps Get-Date; Get-Process -Bad' '-Bad' @($normal)
    Test-Colors 'pshlScopeFn918273; Get-Process -Bad' '-Bad' @($normal)
    Set-Alias -Name pshlScopeMutator918273 -Value Get-Process -Scope Global
    $null=Update-PshlCache -State $state -CheckNow
    Assert-Equal $state.Failures 0 'alias retarget publication'
    Test-Colors 'pshlScopeChain918273 -Bad; Get-Process -Bad' '-Bad' @($red,$red)
    Set-Alias -Name pshlScopeMutator918273 -Value Set-Alias -Scope Global
    $state.Settings.validateParameters=$false
    $null=Update-PshlCache -State $state -CheckNow
    Assert-Equal $state.Failures 0 'scope inventory with parameter validation disabled'
    Test-Colors 'pshlScopeChain918273 gps Get-Date; Get-Process' 'Get-Process' @($green) -Command
    Test-Colors 'Get-Process' 'Get-Process' @($green) -Command
} finally {
    Remove-Item Alias:\pshlScopeMutator918273,Alias:\pshlScopeChain918273,Alias:\pshlScopeFn918273 -ErrorAction SilentlyContinue
    Remove-Item Function:\pshlScopeFixture918273 -ErrorAction SilentlyContinue
}
# Warm pre-parsed AST timings, reflection included; no discovery, I/O or parsing.
foreach ($benchmark in @(@{Name='simple';Line='Get-Process -Bad'},@{Name='compound';Line='$p = Get-Process -Bad; if ($p) { Get-Date -Bad }'},@{Name='scope-barrier';Line='Set-Alias gps Get-Date; gps -Bad'})) {
    $parsed=Read-Ast $benchmark.Line; $arguments=[object[]]@($parsed.Ast.PSObject.BaseObject)
    for ($i=0;$i -lt 500;$i++) { $null=$offsets.Invoke($instance,$arguments) }
    $times=[Collections.Generic.List[double]]::new(); $sw=[Diagnostics.Stopwatch]::new()
    for ($i=0;$i -lt $Iterations;$i++) { $sw.Restart(); $null=$offsets.Invoke($instance,$arguments); $sw.Stop(); $times.Add($sw.Elapsed.TotalMilliseconds*1000) }
    $times.Sort(); $median=$times[[int][math]::Floor(($times.Count-1)/2)]; $p95=$times[[int][math]::Ceiling($times.Count*0.95)-1]
    Write-Host ('AST {0}: median={1:F2} us; p95={2:F2} us; max={3:F2} us; n={4}' -f $benchmark.Name,$median,$p95,$times[$times.Count-1],$times.Count)
}
Write-Host "$script:passed AST scope and binder checks passed"
