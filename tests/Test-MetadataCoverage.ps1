[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$Root)
$ErrorActionPreference='Stop'
$builds=@(Get-ChildItem -LiteralPath $Root -Directory -Filter 'build-*')
if ($builds.Count -ne 1) { throw 'Expected exactly one staged build.' }
$module=Join-Path $builds[0].FullName 'modules\PSReadLine'
Import-Module (Join-Path $module 'PSReadLine.psd1') -ErrorAction Stop
$type=[Microsoft.PowerShell.PSConsoleReadLine]
if (![string]::Equals($type.Assembly.Location,(Join-Path $module 'Microsoft.PowerShell.PSReadLine.dll'),[StringComparison]::OrdinalIgnoreCase)) { throw 'Wrong module assembly' }
. (Join-Path $module 'SemanticSettings.ps1')
$instance=$type.GetField('_singleton',[Reflection.BindingFlags]'NonPublic,Static').GetValue($null)
$renderer=$type.GetMethod('GetTokenColor',[Reflection.BindingFlags]'NonPublic,Instance')
$offsets=$type.GetMethod('UpdateSemanticParameterOffsets',[Reflection.BindingFlags]'NonPublic,Instance')
Set-PSReadLineOption -Colors @{Command='Green';Error='Red';Parameter='Cyan';Default='White'}
$type::SetSemanticAmbiguousColor([ConsoleColor]::Yellow)
$options=$type::GetOptions(); $normal=[string]$options.ParameterColor; $red=[string]$options.ErrorColor; $yellow="$([char]27)[93m"
$script:passed=0
function Assert-Equal($actual,$expected,[string]$name) {
    if ($actual -cne $expected) { throw "$name : expected '$expected', got '$actual'" }
    $script:passed++; Write-Host ('PASS {0:D3} {1}' -f $script:passed,$name)
}
function Test-Color([string]$line,[string]$spelling,[string]$expected) {
    $tokens=$null; $errors=$null
    $ast=[System.Management.Automation.Language.Parser]::ParseInput($line,[ref]$tokens,[ref]$errors)
    if ($errors.Count) { throw "Invalid fixture: $line" }
    $null=$offsets.Invoke($instance,[object[]]@($ast.PSObject.BaseObject))
    $token=@($tokens | Where-Object { $_.Text -ceq $spelling -and $_.Kind -eq [System.Management.Automation.Language.TokenKind]::Parameter })
    if ($token.Count -ne 1) { throw "Expected one parameter: $spelling" }
    Assert-Equal ([string]$renderer.Invoke($instance,[object[]]@($token[0].PSObject.BaseObject))) $expected "$line / $spelling"
}
# Marker order must not affect incomplete snapshots; preserve the old row API.
$null=$type::SetSemanticParameterNames([string[]]@('pshlPartial|Name|Name|formal','pshlPartial|Namespace|Namespace|formal','pshlPartial|!partial','pshlEarly|!partial','pshlEarly|Name|Name|formal','pshlComplete|Name|Name|formal','pshlComplete|Namespace|Namespace|formal'))
Assert-Equal ($type::SemanticPartialParameterCommandCount()) 2 'partial marker count'
Test-Color 'pshlPartial -Missing' '-Missing' $normal
Test-Color 'pshlPartial -Na' '-Na' $normal
Test-Color 'pshlEarly -Missing' '-Missing' $normal
Test-Color 'pshlComplete -Missing' '-Missing' $red
Test-Color 'pshlComplete -Na' '-Na' $yellow
$null=$type::SetSemanticParameterNames([string[]]@())
Assert-Equal ($type::SemanticPartialParameterCommandCount()) 0 'clear removes partial records'
# Real imported functions: static AST only, no dynamicparam invocation.
$global:PshlMetadataDynamicCalls918273=0
function global:Invoke-PshlMetaAdvanced918273 {
    [CmdletBinding()]param([Alias('Label')][string]$Name,[string]$Namespace,[string]$InputObject)
    $true
}
function global:Invoke-PshlMetaOrdinary918273 { param([string]$Name) $args.Count }
function global:Invoke-PshlMetaHeader918273([string]$Name) { $args.Count }
function global:Invoke-PshlMetaDynamic918273 {
    [CmdletBinding()]param([string]$Name,[string]$Namespace)
    dynamicparam {
        $global:PshlMetadataDynamicCalls918273++
        $attributes=[Collections.ObjectModel.Collection[Attribute]]::new()
        $attributes.Add([System.Management.Automation.ParameterAttribute]::new())
        $dict=[System.Management.Automation.RuntimeDefinedParameterDictionary]::new()
        $dict.Add('DynamicName',[System.Management.Automation.RuntimeDefinedParameter]::new('DynamicName',[string],$attributes))
        $dict
    }
    process { $PSBoundParameters['DynamicName'] }
}
function global:Invoke-PshlMetaComplex918273 {
    [CmdletBinding(SupportsShouldProcess=$true,DefaultParameterSetName='Main',PositionalBinding=$false)]
    param([Parameter(Mandatory=$true,Position=0,ParameterSetName='Main')][ValidateSet('x','y')][string]$Name,
          [Parameter(ValueFromPipelineByPropertyName=$true)][ValidateNotNullOrEmpty()][string]$Namespace,
          [ValidateNotNull()][string]$Other)
    $true
}
function global:Invoke-PshlMetaRemaining918273 { [CmdletBinding()]param([Parameter(ValueFromRemainingArguments=$true)][string[]]$Rest) $true }
function global:Invoke-PshlMetaUnsupported918273 { [CmdletBinding()]param([ValidateScript({ $true })][string]$Name) $true }
function global:Invoke-PshlMetaNoShould918273 { [CmdletBinding(SupportsShouldProcess=$false)]param([string]$Name) $true }
Set-Alias -Name pshlMetaAlias918273 -Value Invoke-PshlMetaAdvanced918273 -Scope Global
Set-Alias -Name pshlMetaChain918273 -Value pshlMetaAlias918273 -Scope Global
Set-Alias -Name pshlMetaDynamicAlias918273 -Value Invoke-PshlMetaDynamic918273 -Scope Global
$fixtureModule=$null
try {
    # New-Module is an explicit test fixture, never a discovery action.
    $fixtureModule=New-Module -Name PshlMetadataFixture918273 -ScriptBlock {
        function Invoke-PshlMetaModule918273 { [CmdletBinding()]param([string]$Value) $true }
        Export-ModuleMember -Function Invoke-PshlMetaModule918273
    }
    Import-Module $fixtureModule -Global -ErrorAction Stop
    $null=Microsoft.PowerShell.Management\Get-Process -Id $PID
    $null=Microsoft.PowerShell.Management\Get-Item -LiteralPath $PSHOME
    $memo=@{}
    $specs=[string[]]@(Get-PshlStaticParameterSpecs -MetadataCache $memo)
    $null=$type::SetSemanticParameterNames($specs)
    Assert-Equal ($specs -contains 'Invoke-PshlMetaAdvanced918273|Name|Name|formal') $true 'advanced AST parameter'
    Assert-Equal ($specs -contains 'Invoke-PshlMetaAdvanced918273|Label|Name|formal') $true 'literal alias AST parameter'
    Assert-Equal ($specs -contains 'Invoke-PshlMetaAdvanced918273|!partial') $false 'simple advanced function complete'
    Assert-Equal ($specs -contains 'Invoke-PshlMetaAdvanced918273|ea|ErrorAction|common') $true 'actual common alias inherited'
    Assert-Equal ($specs -contains 'Invoke-PshlMetaOrdinary918273|!partial') $true 'ordinary function partial'
    Assert-Equal ($specs -contains 'Invoke-PshlMetaHeader918273|Name|Name|formal') $true 'function header parameters'
    Assert-Equal ($specs -contains 'Invoke-PshlMetaHeader918273|!partial') $true 'function header partial'
    Assert-Equal ($specs -contains 'Invoke-PshlMetaDynamic918273|!partial') $true 'dynamic function partial'
    Assert-Equal ($specs -contains 'Invoke-PshlMetaDynamic918273|Name|Name|formal') $true 'dynamic function static parameter'
    Assert-Equal ($global:PshlMetadataDynamicCalls918273) 0 'metadata discovery does not execute dynamicparam'
    Assert-Equal ($specs -contains 'Invoke-PshlMetaComplex918273|!partial') $false 'literal binding and validation attributes complete'
    Assert-Equal ($specs -contains 'Invoke-PshlMetaComplex918273|WhatIf|WhatIf|common') $true 'WhatIf metadata inherited'
    Assert-Equal ($specs -contains 'Invoke-PshlMetaComplex918273|Confirm|Confirm|common') $true 'Confirm metadata inherited'
    Assert-Equal ($specs -contains 'Invoke-PshlMetaRemaining918273|!partial') $true 'remaining arguments stay partial'
    Assert-Equal ($specs -contains 'Invoke-PshlMetaUnsupported918273|!partial') $true 'unsupported validation stays partial'
    Assert-Equal ($specs -contains 'Invoke-PshlMetaNoShould918273|!partial') $false 'explicit false binding complete'
    Assert-Equal ($specs -contains 'Invoke-PshlMetaNoShould918273|WhatIf|WhatIf|common') $false 'false binding excludes WhatIf'
    Test-Color 'Invoke-PshlMetaComplex918273 -Name x' '-Name' $normal
    Test-Color 'Invoke-PshlMetaComplex918273 -WhatIf' '-WhatIf' $normal
    Test-Color 'Invoke-PshlMetaComplex918273 -Confirm' '-Confirm' $normal
    Test-Color 'Invoke-PshlMetaComplex918273 -Missing x' '-Missing' $red
    Test-Color 'Invoke-PshlMetaComplex918273 -Na x' '-Na' $yellow
    Test-Color 'Invoke-PshlMetaRemaining918273 -Missing' '-Missing' $normal
    Test-Color 'Invoke-PshlMetaUnsupported918273 -Missing' '-Missing' $normal
    Test-Color 'Invoke-PshlMetaNoShould918273 -WhatIf' '-WhatIf' $red
    Assert-Equal ($specs -contains 'pshlMetaChain918273|Label|Name|formal') $true 'function alias chain inherits rows'
    Assert-Equal ($specs -contains 'pshlMetaDynamicAlias918273|!partial') $true 'function alias inherits partial marker'
    Assert-Equal ($specs -contains 'Invoke-PshlMetaModule918273|Value|Value|formal') $true 'imported non-stock script module parameter'
    Assert-Equal ($specs -contains 'Invoke-PshlMetaModule918273|!partial') $false 'simple module function complete'
    Assert-Equal ($specs -contains 'Get-Content|!partial') $true 'dynamic cmdlet partial'
    Assert-Equal ($specs -contains 'Get-Content|Path|Path|formal') $true 'dynamic cmdlet static reflection'
    Assert-Equal ($specs -contains 'Get-Process|!partial') $false 'stock static cmdlet remains complete'
    # A synthetic module-less CmdletInfo forces the non-stock reflection branch
    # without compiler dependencies or importing arbitrary DLLs.
    $stock=Microsoft.PowerShell.Core\Get-Command Get-Process -CommandType Cmdlet
    $synthetic=[System.Management.Automation.CmdletInfo]::new('Invoke-PshlCompiledProbe918273',$stock.ImplementingType)
    $syntheticRows=[string[]]@(Get-PshlStaticParameterSpecs -Commands @($synthetic))
    Assert-Equal ($syntheticRows -contains 'Invoke-PshlCompiledProbe918273|!partial') $true 'non-stock compiled metadata partial'
    Assert-Equal ($syntheticRows -contains 'Invoke-PshlCompiledProbe918273|Name|Name|formal') $true 'non-stock compiled static name'
    Assert-Equal ($syntheticRows -contains 'Invoke-PshlCompiledProbe918273|ProcessName|Name|formal') $true 'non-stock compiled literal alias'
    Test-Color 'Invoke-PshlMetaAdvanced918273 -Missing' '-Missing' $red
    Test-Color 'Invoke-PshlMetaAdvanced918273 -Na' '-Na' $yellow
    Test-Color 'Invoke-PshlMetaAdvanced918273 -Label x' '-Label' $normal
    Test-Color 'Invoke-PshlMetaAdvanced918273 -ea Stop' '-ea' $normal
    Test-Color 'Invoke-PshlMetaAdvanced918273 -In x' '-In' $normal
    Test-Color 'pshlMetaChain918273 -Missing' '-Missing' $red
    Test-Color 'Invoke-PshlMetaOrdinary918273 -Missing' '-Missing' $normal
    Test-Color 'Invoke-PshlMetaDynamic918273 -DynamicName x' '-DynamicName' $normal
    Test-Color 'Invoke-PshlMetaDynamic918273 -Na x' '-Na' $normal
    Test-Color 'pshlMetaDynamicAlias918273 -Missing' '-Missing' $normal
    Test-Color 'Invoke-PshlMetaModule918273 -Missing' '-Missing' $red
    Test-Color 'Get-Content -Raw' '-Raw' $normal
    Test-Color 'Get-Content -Missing' '-Missing' $normal
    $sample=[IO.Path]::GetTempFileName()
    try {
        [IO.File]::WriteAllText($sample,'fixture')
        Assert-Equal (Microsoft.PowerShell.Management\Get-Content -LiteralPath $sample -Raw) 'fixture' 'real filesystem dynamic parameter binds'
    } finally { [IO.File]::Delete($sample) }
    # Differential checks use the collected production rows, not hand-built metadata.
    foreach ($case in @(
        @{Call={Invoke-PshlMetaAdvanced918273 -Label x};Line='Invoke-PshlMetaAdvanced918273 -Label x';Token='-Label';Verdict='Valid'},
        @{Call={Invoke-PshlMetaAdvanced918273 -Na x};Line='Invoke-PshlMetaAdvanced918273 -Na x';Token='-Na';Verdict='AmbiguousParameter'},
        @{Call={Invoke-PshlMetaAdvanced918273 -Missing x};Line='Invoke-PshlMetaAdvanced918273 -Missing x';Token='-Missing';Verdict='NamedParameterNotFound'},
        @{Call={Invoke-PshlMetaAdvanced918273 -In x};Line='Invoke-PshlMetaAdvanced918273 -In x';Token='-In';Verdict='Valid'}
    )) {
        $verdict='Valid'
        try { $null=& $case.Call } catch { $verdict=($_.FullyQualifiedErrorId -split ',')[0] }
        Assert-Equal $verdict $case.Verdict "binder $($case.Token)"
        $color=if ($verdict -eq 'AmbiguousParameter') {$yellow} elseif ($verdict -eq 'NamedParameterNotFound') {$red} else {$normal}
        Test-Color $case.Line $case.Token $color
    }
    Assert-Equal ((Invoke-PshlMetaOrdinary918273 -Missing x) -is [int]) $true 'ordinary binder accepts unbound arguments'
    Assert-Equal ($global:PshlMetadataDynamicCalls918273) 0 'renderer does not execute dynamicparam'
    Assert-Equal (Invoke-PshlMetaDynamic918273 -DynamicName fixture) 'fixture' 'dynamic parameter actual binder accepts'
    Assert-Equal ($global:PshlMetadataDynamicCalls918273) 1 'only explicit invocation runs dynamicparam'
    foreach ($case in @(
        @{Call={Invoke-PshlMetaComplex918273 -Name x -WhatIf};Line='Invoke-PshlMetaComplex918273 -WhatIf';Token='-WhatIf';Verdict='Valid'},
        @{Call={Invoke-PshlMetaComplex918273 -Name x -Confirm:$false};Line='Invoke-PshlMetaComplex918273 -Confirm';Token='-Confirm';Verdict='Valid'},
        @{Call={Invoke-PshlMetaComplex918273 -Name x -Missing x};Line='Invoke-PshlMetaComplex918273 -Missing x';Token='-Missing';Verdict='NamedParameterNotFound'},
        @{Call={Invoke-PshlMetaComplex918273 -Na x};Line='Invoke-PshlMetaComplex918273 -Na x';Token='-Na';Verdict='AmbiguousParameter'},
        @{Call={Invoke-PshlMetaNoShould918273 -WhatIf};Line='Invoke-PshlMetaNoShould918273 -WhatIf';Token='-WhatIf';Verdict='NamedParameterNotFound'}
    )) {
        $verdict='Valid'
        try { $null=& $case.Call } catch { $verdict=($_.FullyQualifiedErrorId -split ',')[0] }
        Assert-Equal $verdict $case.Verdict "rich binder $($case.Token)"
        $color=if ($verdict -eq 'AmbiguousParameter') {$yellow} elseif ($verdict -eq 'NamedParameterNotFound') {$red} else {$normal}
        Test-Color $case.Line $case.Token $color
    }
    # Real cache invalidation for same-name function replacement and module removal.
    $state=New-PshlCacheState -Settings @{refreshSeconds=15;fullRefreshSeconds=120;validateParameters=$true} -FullDiscovery {param($inventory) [string[]]@($inventory.Commands.Name)}
    $null=Update-PshlCache -State $state
    Assert-Equal $state.Failures 0 'metadata cache initialized'
    $memoBefore=$state.Memo['Invoke-PshlMetaAdvanced918273']; $refresh=$state.MetadataRefreshes; $full=$state.FullRefreshes
    $definitionBefore=$memoBefore.Definition; $keyBefore=$state.MetadataKey
    Assert-Equal ($definitionBefore -match '^[0-9]{1,20}$') $true 'memo stores compact definition identity'
    $null=Update-PshlCache -State $state -CheckNow
    Assert-Equal ([object]::ReferenceEquals($memoBefore,$state.Memo['Invoke-PshlMetaAdvanced918273'])) $true 'unchanged function memo retained'
    Assert-Equal $state.MetadataKey $keyBefore 'unchanged inventory identity is stable'
    Assert-Equal $state.MetadataRefreshes $refresh 'unchanged inventory does not rebuild metadata'
    Set-Item Function:global:Invoke-PshlMetaAdvanced918273 -Value { [CmdletBinding()]param([string]$Other) $true }
    $null=Update-PshlCache -State $state -CheckNow
    Assert-Equal $state.Failures 0 'same-name replacement refresh succeeds'
    Assert-Equal ($state.MetadataRefreshes -gt $refresh) $true 'same-name function invalidates metadata'
    Assert-Equal ($state.Memo['Invoke-PshlMetaAdvanced918273'].Definition -cne $definitionBefore) $true 'replacement receives a new identity'
    Assert-Equal $state.FullRefreshes $full 'function metadata update avoids broad scan'
    Test-Color 'Invoke-PshlMetaAdvanced918273 -Name x' '-Name' $red
    Test-Color 'pshlMetaChain918273 -Other x' '-Other' $normal
    Test-Color 'pshlMetaChain918273 -Label x' '-Label' $red
    Remove-Module PshlMetadataFixture918273 -Force
    $fixtureModule=$null
    $null=Update-PshlCache -State $state -CheckNow
    Assert-Equal ($state.Memo.ContainsKey('Invoke-PshlMetaModule918273')) $false 'removed module function memo pruned'
    Assert-Equal ($global:PshlMetadataDynamicCalls918273) 1 'refresh does not execute dynamicparam'
    $status=Get-PshlCacheStatus -State $state
    Assert-Equal ($status.partialParameterCommandNames -gt 0) $true 'diagnostics expose partial coverage'
    Assert-Equal ($status.memoizedFunctions -gt 0) $true 'diagnostics expose function memo'
    # Stress real imported inventory, not a mocked list. 64 x 16 KiB bodies,
    # never invoke them. MetadataKey growth must depend on count, not body size.
    $largeNames=[Collections.Generic.List[string]]::new()
    $payload='PshlLargeBodySentinel918273' + ('x' * 16384)
    $before=Get-PshlCacheInventory
    try {
        for ($i=0; $i -lt 64; $i++) {
            $name='Invoke-PshlLarge918273' + $i
            $body=[scriptblock]::Create('[CmdletBinding()]param([string]$Name) <#' + $payload + $i + '#> $true')
            Set-Item -LiteralPath "Function:global:$name" -Value $body
            $largeNames.Add($name)
        }
        $large=Get-PshlCacheInventory
        Assert-Equal (@($large.Commands | Where-Object { $_.Name -like 'Invoke-PshlLarge918273*' }).Count) 64 'large functions present in real inventory'
        Assert-Equal ($large.MetadataKey.Contains($payload)) $false 'inventory does not retain large function source'
        Assert-Equal (($large.MetadataKey.Length - $before.MetadataKey.Length) -lt 16384) $true 'inventory key growth bounded for 1 MiB source'
        $times=[Collections.Generic.List[double]]::new()
        for ($i=0; $i -lt 10; $i++) {
            $timer=[Diagnostics.Stopwatch]::StartNew(); $again=Get-PshlCacheInventory; $timer.Stop()
            $times.Add($timer.Elapsed.TotalMilliseconds)
            if ($again.MetadataKey -cne $large.MetadataKey) { throw 'Unchanged large inventory key changed.' }
        }
        Assert-Equal $again.MetadataKey $large.MetadataKey 'large inventory identity stable over ten checks'
        $sorted=@($times | Sort-Object)
        Write-Host ("Large inventory: functions=64; source chars~1048576; key delta chars={0}; median={1:N3} ms; p95={2:N3} ms; n=10" -f ($large.MetadataKey.Length-$before.MetadataKey.Length),(($sorted[4]+$sorted[5])/2),$sorted[9])
        $name=$largeNames[0]
        Set-Item -LiteralPath "Function:global:$name" -Value ([scriptblock]::Create('[CmdletBinding()]param([string]$Next) <#' + $payload + '0#> $true'))
        $changed=Get-PshlCacheInventory
        Assert-Equal $changed.NamesKey $large.NamesKey 'same-length replacement preserves name key'
        Assert-Equal ($changed.MetadataKey -cne $large.MetadataKey) $true 'same-length replacement invalidates compact key'
    } finally {
        foreach ($name in $largeNames) { Remove-Item -LiteralPath "Function:\$name" -ErrorAction SilentlyContinue }
    }
    $after=Get-PshlCacheInventory
    Assert-Equal $after.NamesKey $before.NamesKey 'large fixture names removed'
    Assert-Equal $after.MetadataKey $before.MetadataKey 'large fixture identities removed from inventory'
    Write-Host "$script:passed metadata coverage checks passed"
    Write-Host "Coverage: parameter names=$($status.parameterCommandNames); partial=$($status.partialParameterCommandNames); memoized cmdlets=$($status.memoizedCmdlets); functions=$($status.memoizedFunctions); last metadata ms=$($status.lastMetadataMs)"
} finally {
    if ($fixtureModule) { Remove-Module PshlMetadataFixture918273 -Force -ErrorAction SilentlyContinue }
    Remove-Item Alias:\pshlMetaAlias918273,Alias:\pshlMetaChain918273,Alias:\pshlMetaDynamicAlias918273 -ErrorAction SilentlyContinue
    Remove-Item Function:\Invoke-PshlMetaAdvanced918273,Function:\Invoke-PshlMetaOrdinary918273,Function:\Invoke-PshlMetaHeader918273,Function:\Invoke-PshlMetaDynamic918273,Function:\Invoke-PshlMetaComplex918273,Function:\Invoke-PshlMetaRemaining918273,Function:\Invoke-PshlMetaUnsupported918273,Function:\Invoke-PshlMetaNoShould918273 -ErrorAction SilentlyContinue
    Remove-Variable PshlMetadataDynamicCalls918273 -Scope Global -ErrorAction SilentlyContinue
}
