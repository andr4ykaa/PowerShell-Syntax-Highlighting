[CmdletBinding()]
param([switch]$UseProfile,[switch]$PreserveColors)
$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or ($PSVersionTable.PSEdition -eq 'Core' -and $PSVersionTable.PSVersion -lt [version]'7.3')) { throw 'Use Windows PowerShell 5.1 or PowerShell 7.3+ on Windows.' }
$exe = Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })
$old = $env:PSModulePath
$oldOriginal = $env:PSRL_SEMANTIC_ORIGINAL_PATH
$oldRoot = $env:PSRL_SEMANTIC_MODULE_ROOT
$config = $null
. (Join-Path $PSScriptRoot 'ModulePath.ps1')
try {
    if ($UseProfile) {
        # Core skips automatic PSReadLine import with a session configuration.
        # Import our exact manifest in initial session state, then let ConsoleHost
        # run its normal profiles before the activation command. Desktop uses
        # its normal startup module resolution; Enable refuses any stock DLL.
        $moduleRoot=Join-Path $PSScriptRoot 'modules'
        $manifest=Join-Path $moduleRoot 'PSReadLine\PSReadLine.psd1'
        $enable=Join-Path $PSScriptRoot 'Enable.ps1'
        $command="try { & '" + $enable.Replace("'","''") + "'" + $(if (!$PreserveColors) { ' -ApplyColors' }) + " } catch { Write-Warning ('PSHL activation failed: ' + `$_.Exception.Message) }"
        $encoded=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
        if ($PSVersionTable.PSEdition -eq 'Core') {
            $config=Join-Path ([IO.Path]::GetTempPath()) ('psrl-semantic-profile-'+[guid]::NewGuid().ToString('N')+'.pssc')
            # Use a typed string array: the cmdlet serializer requires actual CLR strings
            # or hashtables, and does not unwrap PSObject array elements.
            New-PSSessionConfigurationFile -Path $config -SessionType Default -ModulesToImport ([string[]]@($manifest)) -ErrorAction Stop
        }
        if ($config) { $command="try { [IO.File]::Delete('" + $config.Replace("'","''") + "') } catch { Write-Warning ('PSHL startup config cleanup: ' + `$_.Exception.Message) }; " + $command }
        $encoded=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
        $env:PSModulePath=Join-PshlModulePath -Roots @($moduleRoot,$old,(Join-Path $PSHOME 'Modules'))
        if ($config) { & $exe -NoLogo -ConfigurationFile $config -NoExit -EncodedCommand $encoded }
        else { & $exe -NoLogo -NoExit -EncodedCommand $encoded }
        return
    }
    if ($PreserveColors) { throw '-PreserveColors requires -UseProfile.' }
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
        . (Join-Path (Split-Path $env:PSRL_SEMANTIC_MODULE_ROOT -Parent) 'ModulePath.ps1')
        $env:PSModulePath = Join-PshlModulePath -Roots @($env:PSModulePath,$env:PSRL_SEMANTIC_ORIGINAL_PATH,(Join-Path $PSHOME 'Modules'))
        Remove-Item Env:PSRL_SEMANTIC_ORIGINAL_PATH,Env:PSRL_SEMANTIC_MODULE_ROOT -ErrorAction SilentlyContinue
        $global:PshlSettings = Read-PshlSettings
        $type::SetSemanticAmbiguousColor([ConsoleColor]$global:PshlSettings.ambiguousParameterColor)
        Set-PSReadLineOption -Colors @{Command=$global:PshlSettings.commandColor;Error=$global:PshlSettings.errorColor;Parameter=$global:PshlSettings.parameterColor;InlinePrediction=$global:PshlSettings.inlinePredictionColor} -PredictionSource History -PredictionViewStyle InlineView -MaximumHistoryCount 100000 -HistoryNoDuplicates -HistorySaveStyle SaveIncrementally
        Set-PSReadLineKeyHandler -Key Tab -Function MenuComplete
        Set-PSReadLineKeyHandler -Key UpArrow -Function HistorySearchBackward
        Set-PSReadLineKeyHandler -Key DownArrow -Function HistorySearchForward
        Set-PSReadLineKeyHandler -Chord Ctrl+r -Function ReverseSearchHistory
        $global:PshlCacheState = New-PshlCacheState -Settings $global:PshlSettings -AsyncDiscovery
        $null = Register-EngineEvent -SourceIdentifier PowerShell.Exiting -MessageData $global:PshlCacheState -Action { try { Stop-PshlDiscoveryWorker -State $event.MessageData -Wait } catch {} }
        function global:Update-SemanticCommandCache {
            Update-PshlCache -State $global:PshlCacheState -Force
        }
        function global:Get-SemanticCacheStatus {
            Get-PshlCacheStatus -State $global:PshlCacheState
        }
        function global:prompt {
            $ok = $?
            # Refresh provider/search-root context on every prompt. Update-PshlCache
            # owns the discovery deadline and worker-ready gate; no duplicate gate here.
            $null = Update-PshlCache -State $global:PshlCacheState
            $p = $PWD.Path
            if ($p -eq $HOME) { $p = '~' } elseif ($p.StartsWith($HOME + '\',[StringComparison]::OrdinalIgnoreCase)) { $p = '~' + $p.Substring($HOME.Length) }
            $color = if ($ok) {'Green'} else {'Red'}
            Write-Host ([char]0x279C) -ForegroundColor $color -NoNewline
            Write-Host " $p" -ForegroundColor Cyan -NoNewline
            return ' '
        }
        $count = Update-PshlCache -State $global:PshlCacheState
        if (!$global:PshlCacheState.Initialized) { Write-Warning ('Semantic cache initialization failed: ' + $global:PshlCacheState.LastError) }
        } catch { Write-Error -ErrorAction Continue $_; exit 1 }
    }
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cmd.ToString()))
    if ($PSVersionTable.PSEdition -eq 'Core') {
        # ConsoleHost skips its automatic PSReadLine import when a session configuration is supplied.
        $config = Join-Path ([IO.Path]::GetTempPath()) ('psrl-semantic-' + [guid]::NewGuid().ToString('N') + '.pssc')
        New-PSSessionConfigurationFile -Path $config -SessionType Default -ErrorAction Stop
        $command="try { [IO.File]::Delete('" + $config.Replace("'","''") + "') } catch { Write-Warning ('PSHL startup config cleanup: ' + `$_.Exception.Message) }; " + $cmd.ToString()
        $encoded=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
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
