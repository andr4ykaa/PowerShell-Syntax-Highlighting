$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or ($PSVersionTable.PSEdition -eq 'Core' -and $PSVersionTable.PSVersion -lt [version]'7.3')) { throw 'Use Windows PowerShell 5.1 or PowerShell 7.3+ on Windows.' }
$exe = Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })
$old = $env:PSModulePath
$oldOriginal = $env:PSRL_SEMANTIC_ORIGINAL_PATH
$oldRoot = $env:PSRL_SEMANTIC_MODULE_ROOT
$config = $null
try {
    $env:PSRL_SEMANTIC_ORIGINAL_PATH = $old
    $env:PSRL_SEMANTIC_MODULE_ROOT = Join-Path $PSScriptRoot 'modules'
    $env:PSModulePath = $env:PSRL_SEMANTIC_MODULE_ROOT
    $cmd = {
        $ErrorActionPreference = 'Stop'
        try {
        $manifest = Join-Path $env:PSRL_SEMANTIC_MODULE_ROOT 'PSReadLine\PSReadLine.psd1'
        Import-Module $manifest -ErrorAction Stop
        $type = [Microsoft.PowerShell.PSConsoleReadLine]
        if (!$type.GetMethod('SetSemanticCommandNames') -or !$type.GetMethod('SetSemanticParameterNames') -or ![string]::Equals($type.Assembly.Location, (Join-Path $env:PSRL_SEMANTIC_MODULE_ROOT 'PSReadLine\Microsoft.PowerShell.PSReadLine.dll'), [StringComparison]::OrdinalIgnoreCase)) { throw ('Wrong assembly: ' + $type.Assembly.Location) }
        . (Join-Path $env:PSRL_SEMANTIC_MODULE_ROOT 'PSReadLine\SemanticSettings.ps1')
        $env:PSModulePath += ';' + $env:PSRL_SEMANTIC_ORIGINAL_PATH + ';' + (Join-Path $PSHOME 'Modules')
        Remove-Item Env:PSRL_SEMANTIC_ORIGINAL_PATH,Env:PSRL_SEMANTIC_MODULE_ROOT -ErrorAction SilentlyContinue
        $global:PshlSettings = Read-PshlSettings
        $type::SetSemanticAmbiguousColor([ConsoleColor]$global:PshlSettings.ambiguousParameterColor)
        Set-PSReadLineOption -Colors @{Command=$global:PshlSettings.commandColor;Error=$global:PshlSettings.errorColor;Parameter=$global:PshlSettings.parameterColor;InlinePrediction=$global:PshlSettings.inlinePredictionColor} -PredictionSource History -PredictionViewStyle InlineView -MaximumHistoryCount 100000 -HistoryNoDuplicates -HistorySaveStyle SaveIncrementally
        Set-PSReadLineKeyHandler -Key Tab -Function MenuComplete
        Set-PSReadLineKeyHandler -Key UpArrow -Function HistorySearchBackward
        Set-PSReadLineKeyHandler -Key DownArrow -Function HistorySearchForward
        Set-PSReadLineKeyHandler -Chord Ctrl+r -Function ReverseSearchHistory
        $global:SemanticRefreshAt = [datetime]::MinValue
        function global:Update-SemanticCommandCache {
            $names = [string[]]@(Get-Command -Name '*' -CommandType All -ErrorAction SilentlyContinue | ForEach-Object Name)
            $specs = [string[]]@()
            # Never keep stale parameter verdicts if discovery fails.
            try {
                if ($global:PshlSettings.validateParameters) { $specs = [string[]]@(Get-PshlStaticParameterSpecs) }
            } catch { $specs = [string[]]@() }
            $null = [Microsoft.PowerShell.PSConsoleReadLine]::SetSemanticParameterNames($specs)
            if ($names.Count -eq 0) {
                $global:SemanticRefreshAt = [datetime]::UtcNow.AddSeconds($global:PshlSettings.refreshSeconds)
                return [Microsoft.PowerShell.PSConsoleReadLine]::SemanticCommandCount()
            }
            $count = [Microsoft.PowerShell.PSConsoleReadLine]::SetSemanticCommandNames($names)
            $global:SemanticRefreshAt = [datetime]::UtcNow.AddSeconds($global:PshlSettings.refreshSeconds)
            return $count
        }
        function global:prompt {
            $ok = $?
            if ([datetime]::UtcNow -ge $global:SemanticRefreshAt) {
                try { $null = Update-SemanticCommandCache } catch { $global:SemanticRefreshAt = [datetime]::UtcNow.AddSeconds($global:PshlSettings.refreshSeconds) }
            }
            $p = $PWD.Path
            if ($p -eq $HOME) { $p = '~' } elseif ($p.StartsWith($HOME + '\',[StringComparison]::OrdinalIgnoreCase)) { $p = '~' + $p.Substring($HOME.Length) }
            $color = if ($ok) {'Green'} else {'Red'}
            Write-Host ([char]0x279C) -ForegroundColor $color -NoNewline
            Write-Host " $p" -ForegroundColor Cyan -NoNewline
            return ' '
        }
        $count = Update-SemanticCommandCache
        if ($count -eq 0) { Write-Warning 'Empty command snapshot; semantic coloring disabled.' }
        } catch { Write-Error -ErrorAction Continue $_; exit 1 }
    }
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cmd.ToString()))
    if ($PSVersionTable.PSEdition -eq 'Core') {
        # ConsoleHost skips its automatic PSReadLine import when a session configuration is supplied.
        $config = Join-Path ([IO.Path]::GetTempPath()) ('psrl-semantic-' + [guid]::NewGuid().ToString('N') + '.pssc')
        New-PSSessionConfigurationFile -Path $config -SessionType Default -ErrorAction Stop
        & $exe -NoLogo -NoProfile -ConfigurationFile $config -NoExit -EncodedCommand $encoded
    } else {
        & $exe -NoLogo -NoProfile -NoExit -EncodedCommand $encoded
    }
} finally {
    if ($config) { Remove-Item -LiteralPath $config -Force -ErrorAction SilentlyContinue }
    $env:PSModulePath = $old
    $env:PSRL_SEMANTIC_ORIGINAL_PATH = $oldOriginal
    $env:PSRL_SEMANTIC_MODULE_ROOT = $oldRoot
}
