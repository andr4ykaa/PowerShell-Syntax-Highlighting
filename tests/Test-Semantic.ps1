param([Parameter(Mandatory=$true)][string]$Root)
$ErrorActionPreference = 'Stop'
try {
    $builds = @(Get-ChildItem -LiteralPath $Root -Directory -Filter 'build-*')
    if ($builds.Count -ne 1) { throw 'Use a fresh build root containing exactly one build.' }
    $manifest = Join-Path $builds[0].FullName 'modules\PSReadLine\PSReadLine.psd1'
    Import-Module $manifest -ErrorAction Stop
    $type = [Microsoft.PowerShell.PSConsoleReadLine]
    if (!$type.Assembly.Location.StartsWith($builds[0].FullName + '\', [StringComparison]::OrdinalIgnoreCase)) { throw 'Wrong PSReadLine assembly' }
    $renderer = $type.GetMethod('GetTokenColor', [Reflection.BindingFlags]'NonPublic,Instance')
    $singleton = $type.GetField('_singleton', [Reflection.BindingFlags]'NonPublic,Static')
    if (!$renderer -or !$singleton) { throw 'Renderer hook unavailable' }
    $instance = $singleton.GetValue($null)
    $options = $type::GetOptions()
    $commandColor = $options.CommandColor
    $errorColor = $options.ErrorColor
    if ($commandColor -eq $errorColor) { throw 'Renderer colors must differ for this test' }
    $script:passed = 0
    $script:assertTimer = [Diagnostics.Stopwatch]::StartNew()
    function Assert-Equal($actual, $expected, [string]$name) {
        if ($actual -ne $expected) { throw "$name : expected $expected, got $actual" }
        $script:passed++
        Write-Host ("PASS {0:D3} {1} (since previous assertion: {2:F1} ms)" -f $script:passed,$name,$script:assertTimer.Elapsed.TotalMilliseconds)
        $script:assertTimer.Restart()
    }
    function Test-Token([string]$inputText, [string]$name, [bool]$expected) {
        $tokens=$null; $errors=$null
        $null=[System.Management.Automation.Language.Parser]::ParseInput($inputText,[ref]$tokens,[ref]$errors)
        $token=@($tokens | Where-Object { $_.Text -eq $name -and ($_.TokenFlags -band [System.Management.Automation.Language.TokenFlags]::CommandName) })
        if ($token.Count -ne 1) { throw "Expected one command token: $name in $inputText" }
        Assert-Equal (($renderer.Invoke($instance, [object[]]@($token[0].PSObject.BaseObject))) -eq $errorColor) $expected "classification: $inputText / $name"
    }
    function Test-RenderColor([string]$inputText, [string]$name, [string]$expected) {
        $tokens=$null; $errors=$null
        $null=[System.Management.Automation.Language.Parser]::ParseInput($inputText,[ref]$tokens,[ref]$errors)
        $token=@($tokens | Where-Object { $_.Text -eq $name -and ($_.TokenFlags -band [System.Management.Automation.Language.TokenFlags]::CommandName) })
        if ($token.Count -ne 1) { throw "Expected one command token: $name in $inputText" }
        Assert-Equal ($renderer.Invoke($instance, [object[]]@($token[0].PSObject.BaseObject))) $expected "render color: $inputText / $name"
    }
    Assert-Equal ([string](Get-Module PSReadLine).Version) '2.4.5' 'module version'
    $env:PATHEXT='.COM;.EXE;.BAT;.CMD'
    $null=$type::SetSemanticCommandNames([string[]]@('Get-Process','get-process','whoami.exe','ls','Select-Object','test-function','bad name','g++','G++','g++.exe','c++'))
    Assert-Equal ($type::SemanticCommandCount()) 9 'unique names and executable stems'
    Assert-Equal ($type::IsSemanticCommandKnown('WHOAMI')) $true 'case-insensitive executable stem'
    Assert-Equal ($type::IsSemanticCommandKnown('G++')) $true 'case-insensitive plus command lookup'
    Assert-Equal ($type::IsSemanticCommandKnown('g++.exe')) $true 'plus executable name retained'
    Assert-Equal ($type::IsSemanticCommandKnown('c++')) $true 'plus command name retained'
    Assert-Equal ($type::IsSemanticCommandKnown('bad name')) $false 'reject unsupported name'
    Test-Token 'whoami' 'whoami' $false
    Test-Token 'whoamiaaaaa' 'whoamiaaaaa' $true
    Test-Token 'g++' 'g++' $false
    Test-Token 'G++' 'G++' $false
    Test-Token 'g++.exe' 'g++.exe' $false
    Test-Token 'c++' 'c++' $false
    Test-Token 'g++abracadabra918273' 'g++abracadabra918273' $true
    Test-Token 'Get-Process' 'Get-Process' $false
    Test-Token 'ls' 'ls' $false
    Test-Token 'test-function' 'test-function' $false
    Test-Token 'Get-Process | Select-Object' 'Select-Object' $false
    Test-Token 'Get-Process | zznotacommand918273' 'zznotacommand918273' $true
    Test-Token '.\example.ps1' '.\example.ps1' $false
    Test-RenderColor 'whoami' 'whoami' $commandColor
    Test-RenderColor 'whoamiaaaaa' 'whoamiaaaaa' $errorColor
    Test-RenderColor 'g++' 'g++' $commandColor
    Test-RenderColor 'g++.exe' 'g++.exe' $commandColor
    Test-RenderColor 'c++' 'c++' $commandColor
    Test-RenderColor 'g++abracadabra918273' 'g++abracadabra918273' $errorColor
    Test-RenderColor '.\g++' '.\g++' $commandColor
    Test-RenderColor 'Get-Process | zznotacommand918273' 'zznotacommand918273' $errorColor
    Test-RenderColor '.\example.ps1' '.\example.ps1' $commandColor
    $null=$type::SetSemanticCommandNames([string[]]@('new-function'))
    Assert-Equal ($type::IsSemanticCommandKnown('ls')) $false 'replace snapshot'
    Test-Token 'new-function' 'new-function' $false
    $null=$type::SetSemanticCommandNames([string[]]@())
    Test-Token 'unknown' 'unknown' $false
    # Parameter regression tests exercise the real parser and real color method.
    $offsets = $type.GetMethod('UpdateSemanticParameterOffsets', [Reflection.BindingFlags]'NonPublic,Instance')
    if (!$offsets) { throw 'Parameter AST hook missing' }
    $parameterColor = $options.ParameterColor
    if ($parameterColor -eq $errorColor) { throw 'Parameter and error colors must differ' }
    function Test-ParameterColor([string]$inputText, [string]$name, [string]$expected) {
        $tokens=$null; $errors=$null
        $ast=[System.Management.Automation.Language.Parser]::ParseInput($inputText,[ref]$tokens,[ref]$errors)
        $null=$offsets.Invoke($instance, [object[]]@($ast.PSObject.BaseObject))
        $token=@($tokens | Where-Object { $_.Text -eq $name -and $_.Kind -eq [System.Management.Automation.Language.TokenKind]::Parameter })
        if ($token.Count -ne 1) { throw "Expected one parameter token: $name in $inputText" }
        Assert-Equal ($renderer.Invoke($instance, [object[]]@($token[0].PSObject.BaseObject))) $expected "parameter color: $inputText / $name"
    }
    $null=$type::SetSemanticParameterNames([string[]]@('Get-Process|Name','Get-Process|Id','Get-Process|ProcessName','Get-Process|Verbose','Select-Object|Property','invalid row'))
    Assert-Equal ($type::SemanticParameterCommandCount()) 2 'parameter metadata command count'
    Test-ParameterColor 'Get-Process -Name explorer' '-Name' $parameterColor
    Test-ParameterColor 'Get-Process -NAME explorer' '-NAME' $parameterColor
    Test-ParameterColor 'Get-Process -Na explorer' '-Na' $parameterColor
    Test-ParameterColor 'Get-Process -ProcessName explorer' '-ProcessName' $parameterColor
    Test-ParameterColor 'Get-Process -Verbose' '-Verbose' $parameterColor
    Test-ParameterColor 'Get-Process -NoSuchParameter' '-NoSuchParameter' $errorColor
    Test-ParameterColor 'Get-Process | Select-Object -NoSuchProperty' '-NoSuchProperty' $errorColor
    Test-ParameterColor 'Get-Process -Property' '-Property' $errorColor
    Test-ParameterColor 'git -NoSuchParameter' '-NoSuchParameter' $parameterColor
    Test-ParameterColor 'Get-Content -NoSuchParameter' '-NoSuchParameter' $parameterColor
    Test-ParameterColor 'gps -NoSuchParameter' '-NoSuchParameter' $parameterColor
    Test-ParameterColor "& 'Get-Process' -NoSuchParameter" '-NoSuchParameter' $parameterColor
    Test-ParameterColor 'Get-Process @args -NoSuchParameter' '-NoSuchParameter' $parameterColor
    Test-ParameterColor 'Get-Process; Get-Process -NoSuchParameter' '-NoSuchParameter' $errorColor
    $null=$type::SetSemanticParameterNames([string[]]@())
    Test-ParameterColor 'Get-Process -NoSuchParameter' '-NoSuchParameter' $parameterColor
    . (Join-Path (Split-Path $manifest -Parent) 'SemanticSettings.ps1')
    # Exercise metadata collection against the real installed built-in cmdlet.
    $null=Microsoft.PowerShell.Management\Get-Process -Id $PID
    $specs=[string[]]@(Get-PshlStaticParameterSpecs)
    Assert-Equal ($specs -contains 'Get-Process|Name|Name|formal') $true 'real cmdlet parameter discovery'
    $null=$type::SetSemanticParameterNames($specs)
    Test-ParameterColor 'Get-Process -NoSuchParameter' '-NoSuchParameter' $errorColor
    function global:Get-Process { param([switch]$NoSuchParameter) }
    try {
        $specs=[string[]]@(Get-PshlStaticParameterSpecs)
        Assert-Equal ($specs -contains 'Get-Process|Name|Name|formal') $false 'shadowed command excluded'
    } finally { Remove-Item Function:\Get-Process -ErrorAction SilentlyContinue }
    # Exact names beat prefixes; aliases belonging to one parameter do not create ambiguity.
    $type::SetSemanticAmbiguousColor([ConsoleColor]::Yellow)
    $ambiguousColor = "$([char]27)[93m"
    $null=$type::SetSemanticParameterNames([string[]]@('Get-Process|Name|Name|formal','Get-Process|Names|Name|formal','Get-Process|Namespace|Namespace|formal','Get-Process|InputObject|InputObject|formal','Get-Process|InformationAction|InformationAction|common','Get-Process|IncludeUserName|IncludeUserName|formal','Get-Process|Verbose|Verbose|common','Get-Process|Debug|Debug|common'))
    Test-ParameterColor 'Get-Process -Name' '-Name' $parameterColor
    Test-ParameterColor 'Get-Process -Names' '-Names' $parameterColor
    Test-ParameterColor 'Get-Process -Na' '-Na' $ambiguousColor
    Test-ParameterColor 'Get-Process -In' '-In' $ambiguousColor
    Test-ParameterColor 'Get-Process -Inf' '-Inf' $parameterColor
    $null=$type::SetSemanticParameterNames([string[]]@('Get-Process|Name|Name|formal','Get-Process|Names|Name|formal','Get-Process|InputObject|InputObject|formal','Get-Process|InformationAction|InformationAction|common'))
    Test-ParameterColor 'Get-Process -Na' '-Na' $parameterColor
    Test-ParameterColor 'Get-Process -In' '-In' $parameterColor
    $type::SetSemanticAmbiguousColor([ConsoleColor]::Magenta)
    $null=$type::SetSemanticParameterNames([string[]]@('Get-Process|InputObject','Get-Process|IncludeUserName'))
    Test-ParameterColor 'Get-Process -In' '-In' "$([char]27)[95m"
    $type::SetSemanticAmbiguousColor([ConsoleColor]::Yellow)
    # Reset stale verdicts when the metadata snapshot is cleared.
    $null=$type::SetSemanticParameterNames([string[]]@())
    Test-ParameterColor 'Get-Process -In' '-In' $parameterColor
    Set-Alias -Name pshltestalias -Value Get-Process -Scope Global
    Set-Alias -Name pshltestchain -Value pshltestalias -Scope Global
    Set-Alias -Name pshltestdynamic -Value Get-Content -Scope Global
    try {
        $specs=[string[]]@(Get-PshlStaticParameterSpecs)
        Assert-Equal ($specs -contains 'Get-Service|Name|Name|formal') $true 'discovery beyond old allowlist'
        Assert-Equal ($specs -contains 'pshltestalias|Name|Name|formal') $true 'alias discovered'
        Assert-Equal ($specs -contains 'pshltestchain|Name|Name|formal') $true 'alias chain discovered'
        Assert-Equal ($specs -contains 'pshltestdynamic|!partial') $true 'dynamic alias marked partial'
        $null=$type::SetSemanticParameterNames($specs)
        Test-ParameterColor 'pshltestalias -NoSuchParameter' '-NoSuchParameter' $errorColor
        Test-ParameterColor 'pshltestchain -Name' '-Name' $parameterColor
        Test-ParameterColor 'Get-Service -NoSuchParameter' '-NoSuchParameter' $errorColor
        Test-ParameterColor 'pshltestdynamic -NoSuchParameter' '-NoSuchParameter' $parameterColor
        function global:Get-Process { param([switch]$NoSuchParameter) }
        try {
            $specs=[string[]]@(Get-PshlStaticParameterSpecs)
            Assert-Equal (@($specs -like 'pshltestalias|*').Count) 0 'alias to shadowed target excluded'
        } finally { Remove-Item Function:\Get-Process -ErrorAction SilentlyContinue }
    } finally { Remove-Item Alias:\pshltestalias,Alias:\pshltestchain,Alias:\pshltestdynamic -ErrorAction SilentlyContinue }
    function Invoke-PshlTestRefresh {
        param([hashtable]$State, [switch]$Force, [switch]$CheckNow)
        $sw = [Diagnostics.Stopwatch]::StartNew()
        Write-Host ("BEGIN cache refresh at line {0}, force={1}, checkNow={2}" -f $MyInvocation.ScriptLineNumber,$Force,$CheckNow)
        try { Update-PshlCache @PSBoundParameters }
        finally { Write-Host ("END cache refresh: {0:F1} ms; reason={1}" -f $sw.Elapsed.TotalMilliseconds,$State.LastReason) }
    }
    $originalPath = $env:PATH; $originalModulePath = $env:PSModulePath
    try {
        $env:PATH = $PSHOME
        $env:PSModulePath = Join-Path $PSHOME 'Modules'
        # Performance cache regressions use the same helper as the interactive prompt.
        $settings = @{ refreshSeconds=15; fullRefreshSeconds=120; validateParameters=$true }
        # Only full name discovery is substituted. Inventory, metadata, snapshots and invalidation are real.
        $state = New-PshlCacheState -Settings $settings -FullDiscovery {
            param($inventory)
            [string[]]@($inventory.Commands.Name)
        }
        $null = Invoke-PshlTestRefresh -State $state
        Assert-Equal $state.Initialized $true 'cache initialized'
        Assert-Equal ($state.Failures) 0 'initial cache discovery succeeded'
        Assert-Equal ($type::IsSemanticCommandKnown('Get-Process')) $true 'initial command snapshot populated'
        Assert-Equal ($state.Memo.ContainsKey('Get-Process')) $true 'static cmdlet memo populated'
        $null = Invoke-PshlTestRefresh -State $state
        Assert-Equal $state.FastSkips 1 'not-due refresh bypasses discovery'
        # Allow for modules loaded during initial discovery, then verify stable checks.
        $null = Invoke-PshlTestRefresh -State $state -CheckNow
        $fullBefore = $state.FullRefreshes; $metaBefore = $state.MetadataRefreshes; $hitsBefore = $state.Hits
        $null = Invoke-PshlTestRefresh -State $state -CheckNow
        Assert-Equal $state.FullRefreshes $fullBefore 'unchanged check skips full scan'
        Assert-Equal $state.MetadataRefreshes $metaBefore 'unchanged check skips metadata build'
        Assert-Equal $state.Hits ($hitsBefore+1) 'unchanged check counted'
        $memoBefore = $state.Memo['Get-Process']
        Set-Alias -Name pshlcachealias -Value Get-Process -Scope Global
        try {
            $null = Invoke-PshlTestRefresh -State $state -CheckNow
            Assert-Equal ($type::IsSemanticCommandKnown('pshlcachealias')) $true 'new alias enters command cache'
            Test-ParameterColor 'pshlcachealias -NoSuchParameter' '-NoSuchParameter' $errorColor
            Assert-Equal ([object]::ReferenceEquals($memoBefore,$state.Memo['Get-Process'])) $true 'unchanged cmdlet metadata reused'
            $fullBefore = $state.FullRefreshes; $metaBefore = $state.MetadataRefreshes
            Set-Alias -Name pshlcachealias -Value Get-Content -Scope Global
            $null = Invoke-PshlTestRefresh -State $state -CheckNow
            Assert-Equal $state.FullRefreshes $fullBefore 'alias retarget avoids full scan'
            Assert-Equal $state.MetadataRefreshes ($metaBefore+1) 'alias retarget invalidates metadata'
            Test-ParameterColor 'pshlcachealias -NoSuchParameter' '-NoSuchParameter' $parameterColor
            Set-Alias -Name pshlcachealias -Value Get-Process -Scope Global
            $null = Invoke-PshlTestRefresh -State $state -CheckNow
            function global:Get-Process { param([switch]$NoSuchParameter) }
            try {
                $null = Invoke-PshlTestRefresh -State $state -CheckNow
                Test-ParameterColor 'pshlcachealias -NoSuchParameter' '-NoSuchParameter' $parameterColor
                Assert-Equal ($state.Memo.ContainsKey('Get-Process')) $false 'shadowed memo pruned'
            } finally { Remove-Item Function:\Get-Process -ErrorAction SilentlyContinue }
            $null = Invoke-PshlTestRefresh -State $state -CheckNow
            Test-ParameterColor 'pshlcachealias -NoSuchParameter' '-NoSuchParameter' $errorColor
        } finally { Remove-Item Alias:\pshlcachealias -ErrorAction SilentlyContinue }
        $null = Invoke-PshlTestRefresh -State $state -CheckNow
        Assert-Equal ($type::IsSemanticCommandKnown('pshlcachealias')) $false 'removed alias leaves cache'
        function global:pshlcachefunction { 'test' }
        try {
            $null = Invoke-PshlTestRefresh -State $state -CheckNow
            Assert-Equal ($type::IsSemanticCommandKnown('pshlcachefunction')) $true 'new function enters cache'
        } finally { Remove-Item Function:\pshlcachefunction -ErrorAction SilentlyContinue }
        $null = Invoke-PshlTestRefresh -State $state -CheckNow
        Assert-Equal ($type::IsSemanticCommandKnown('pshlcachefunction')) $false 'removed function leaves cache'
        $oldPath = $env:PATH
        try {
            $env:PATH = $oldPath + ';' + $PSHOME
            $fullBefore = $state.FullRefreshes
            $null = Invoke-PshlTestRefresh -State $state -CheckNow
            Assert-Equal $state.FullRefreshes ($fullBefore+1) 'PATH change invalidates command cache'
            Assert-Equal $state.LastReason 'environment' 'PATH invalidation reason'
        } finally { $env:PATH = $oldPath }
        $null = Invoke-PshlTestRefresh -State $state -CheckNow
        $state.LastFullUtc = [datetime]::UtcNow.AddSeconds(-121)
        $fullBefore = $state.FullRefreshes
        $null = Invoke-PshlTestRefresh -State $state -CheckNow
        Assert-Equal $state.FullRefreshes ($fullBefore+1) 'periodic full discovery'
        $fullBefore = $state.FullRefreshes
        $null = Invoke-PshlTestRefresh -State $state -Force
        Assert-Equal $state.FullRefreshes ($fullBefore+1) 'manual force bypasses gate'
        Assert-Equal $state.LastReason 'forced' 'manual force reason'
        $settings.validateParameters = $false
        $null = Invoke-PshlTestRefresh -State $state -CheckNow
        Assert-Equal ($type::SemanticParameterCommandCount()) 0 'validation disabled clears snapshot'
        Assert-Equal $state.Memo.Count 0 'validation disabled clears memo'
        $settings.validateParameters = $true
        $null = Invoke-PshlTestRefresh -State $state -CheckNow
        Assert-Equal ($state.Memo.ContainsKey('Get-Process')) $true 'validation restored'
        $status = Get-PshlCacheStatus -State $state
        Assert-Equal $status.failures 0 'cache diagnostics report no failures'
        Assert-Equal $status.parameterCommandNames ($type::SemanticParameterCommandCount()) 'cache diagnostics reflect renderer'
    } finally { $env:PATH = $originalPath; $env:PSModulePath = $originalModulePath }
    $configPath=Join-Path ([IO.Path]::GetTempPath()) ('pshl-config-test-' + [guid]::NewGuid().ToString('N') + '.json')
    try {
        $settings=Read-PshlSettings -Path $configPath
        Assert-Equal $settings.commandColor 'Green' 'default color'
        Assert-Equal $settings.ambiguousParameterColor 'Yellow' 'default ambiguous color'
        Assert-Equal $settings.fullRefreshSeconds 120 'default full refresh interval'
        Assert-Equal $settings.validateParameters $true 'default validation enabled'
        '{"commandColor":"Yellow","ambiguousParameterColor":"Magenta","refreshSeconds":30,"fullRefreshSeconds":240,"validateParameters":false}' | Set-Content -LiteralPath $configPath -Encoding ASCII
        $settings=Read-PshlSettings -Path $configPath
        Assert-Equal $settings.commandColor 'Yellow' 'custom command color'
        Assert-Equal $settings.ambiguousParameterColor 'Magenta' 'custom ambiguous color'
        Assert-Equal $settings.refreshSeconds 30 'custom refresh interval'
        Assert-Equal $settings.fullRefreshSeconds 240 'custom full refresh interval'
        Assert-Equal $settings.validateParameters $false 'validation disabled by configuration'
        Assert-Equal $settings.errorColor 'Red' 'partial configuration inherits defaults'
        '{"commandColor":"not-a-color","refreshSeconds":0}' | Set-Content -LiteralPath $configPath -Encoding ASCII
        $settings=Read-PshlSettings -Path $configPath
        Assert-Equal $settings.refreshSeconds 15 'invalid settings fall back to defaults'
        '{"fullRefreshSeconds":0}' | Set-Content -LiteralPath $configPath -Encoding ASCII
        $settings=Read-PshlSettings -Path $configPath
        Assert-Equal $settings.fullRefreshSeconds 120 'invalid full refresh interval falls back'
    } finally { Remove-Item -LiteralPath $configPath -Force -ErrorAction SilentlyContinue }
    Write-Host "$script:passed checks passed"
    exit 0
} catch { Write-Error -ErrorAction Continue $_; exit 1 }
