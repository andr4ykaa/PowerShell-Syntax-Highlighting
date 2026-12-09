[CmdletBinding()]
param([switch]$ApplyColors)
# Invoke with &, not dot-sourcing: startup must not change caller preferences.
$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or $Host.Name -ne 'ConsoleHost' -or ($PSVersionTable.PSEdition -eq 'Core' -and $PSVersionTable.PSVersion -lt [version]'7.3')) { throw 'Profile integration requires ConsoleHost on Windows PowerShell 5.1 or PowerShell 7.3+.' }
$moduleRoot = Join-Path $PSScriptRoot 'modules\PSReadLine'
$dll = [IO.Path]::GetFullPath((Join-Path $moduleRoot 'Microsoft.PowerShell.PSReadLine.dll'))
$manifest = Join-Path $moduleRoot 'PSReadLine.psd1'
if (!(Test-Path -LiteralPath $dll -PathType Leaf) -or !(Test-Path -LiteralPath $manifest -PathType Leaf)) { throw 'Patched module is missing. Build or install it first.' }
# Do not resolve the PSConsoleReadLine type or import anything before checking
# already loaded assemblies. Remove-Module cannot unload the CLR assembly.
foreach ($assembly in [AppDomain]::CurrentDomain.GetAssemblies()) {
    if ($assembly.GetName().Name -eq 'Microsoft.PowerShell.PSReadLine' -and ($assembly.IsDynamic -or ![string]::Equals($assembly.Location,$dll,[StringComparison]::OrdinalIgnoreCase))) {
        throw 'A different PSReadLine assembly is already loaded. Restart using Start.ps1 -UseProfile; no replacement was attempted.'
    }
}
$modules = @(Microsoft.PowerShell.Core\Get-Module -Name PSReadLine)
foreach ($module in $modules) {
    if (![string]::Equals($module.ModuleBase,$moduleRoot,[StringComparison]::OrdinalIgnoreCase)) { throw 'A different PSReadLine module is already imported. Restart using Start.ps1 -UseProfile.' }
}
if (Microsoft.PowerShell.Utility\Get-Variable -Name PshlCacheState -Scope Global -ErrorAction Ignore) { throw 'The isolated PSHL launcher is already active. Restart with -UseProfile instead.' }
# Local rollback code is not added to the user's global command table. It
# can also retry cleanup if the original activation was interrupted.
$rollbackBootstrap={
    param([hashtable]$Record)
    $problems=[Collections.Generic.List[string]]::new()
    foreach ($name in $Record.BootstrapNames) {
        $owned=Microsoft.PowerShell.Core\Get-Command -Name $name -CommandType Function -ListImported -ErrorAction Ignore
        if (!$owned) { continue }
        if ($owned.ScriptBlock.File -ine $Record.HelperPath -and $owned.ScriptBlock.File -ine $Record.EnablePath) {
            $problems.Add("Unowned function: $name"); continue
        }
        try { Microsoft.PowerShell.Management\Remove-Item -LiteralPath ('Function:\'+$name) -Force -ErrorAction Stop } catch { $problems.Add($_.Exception.Message) }
        if (Microsoft.PowerShell.Core\Get-Command -Name $name -CommandType Function -ListImported -ErrorAction Ignore) { $problems.Add("Function remains: $name") }
    }
    $rootVar=Microsoft.PowerShell.Utility\Get-Variable -Name PshlDiscoveryScriptRoot -Scope Global -ErrorAction Ignore
    if ($rootVar) {
        if ($rootVar.Value -ieq (Split-Path -Parent $Record.HelperPath)) {
            try { Microsoft.PowerShell.Utility\Remove-Variable -Name PshlDiscoveryScriptRoot -Scope Global -ErrorAction Stop } catch { $problems.Add($_.Exception.Message) }
        } else { $problems.Add('Unowned PshlDiscoveryScriptRoot') }
    }
    if ($problems.Count) { throw ('PSHL helper rollback incomplete: '+($problems -join '; ')) }
    Microsoft.PowerShell.Utility\Remove-Variable -Name PshlProfileRegistration -Scope Global -ErrorAction Ignore
}
$registration = Microsoft.PowerShell.Utility\Get-Variable -Name PshlProfileRegistration -Scope Global -ErrorAction Ignore
if ($registration) {
    $registration = $registration.Value
    if ($registration -isnot [hashtable] -or $registration.Owner -ne 'PSHL/Profile/v1' -or $registration.Dll -ine $dll) { throw 'A conflicting profile registration already exists.' }
    if ($registration.State) { return }
    if (!$registration.BootstrapComplete) { & $rollbackBootstrap $registration; $registration=$null }
    elseif ($registration.PendingState -or $registration.ExitJob -or $registration.AppliedColors.Count) { Disable-SemanticHighlighting }
}
if (!$registration) {
    if ((Microsoft.PowerShell.Utility\Get-Variable -Name PshlProfileBeforeReadLine -Scope Global -ErrorAction Ignore) -or (Microsoft.PowerShell.Utility\Get-Variable -Name PshlDiscoveryScriptRoot -Scope Global -ErrorAction Ignore)) { throw 'Conflicting PSHL profile helper state already exists.' }
    $tokens=$null; $errors=$null
    $helperPath=Join-Path $moduleRoot 'SemanticSettings.ps1'
    $ast=[System.Management.Automation.Language.Parser]::ParseFile($helperPath,[ref]$tokens,[ref]$errors)
    if ($errors.Count) { throw 'Invalid semantic helper script.' }
    $helperNames=@($ast.FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -like 'global:*'},$true) | ForEach-Object { $_.Name.Substring(7) })
    $helperNames+=@('Update-SemanticCommandCache','Get-SemanticCacheStatus','Disable-SemanticHighlighting')
    foreach ($name in $helperNames) {
        if (Microsoft.PowerShell.Core\Get-Command -Name $name -ListImported -ErrorAction Ignore) { throw "Conflicting command: $name" }
    }
    if (!$modules.Count) { Microsoft.PowerShell.Core\Import-Module $manifest -Global -ErrorAction Stop }
    $type=[Microsoft.PowerShell.PSConsoleReadLine]
    if (![string]::Equals($type.Assembly.Location,$dll,[StringComparison]::OrdinalIgnoreCase) -or !$type.GetMethod('ClearSemanticSnapshots')) { throw 'Wrong or incompatible PSReadLine assembly.' }
    $registration=@{Owner='PSHL/Profile/v1'; Dll=$dll; State=$null; PendingState=$null; ExitJob=$null; BeforeColors=@{}; AppliedColors=@{}; BootstrapComplete=$false; BootstrapNames=$helperNames; HelperPath=$helperPath; EnablePath=$PSCommandPath}
    try {
        $global:PshlProfileRegistration=$registration
        . $helperPath
        function global:Update-SemanticCommandCache {
            if (!$global:PshlProfileRegistration.State) { throw 'Semantic highlighting is disabled.' }
            Update-PshlCache -State $global:PshlProfileRegistration.State -Force
        }
        function global:Get-SemanticCacheStatus {
            if (!$global:PshlProfileRegistration.State) { return [pscustomobject]@{enabled=$false; cleanupPending=($null -ne $global:PshlProfileRegistration.PendingState -or $null -ne $global:PshlProfileRegistration.ExitJob -or $global:PshlProfileRegistration.AppliedColors.Count -gt 0)} }
            $status=Get-PshlCacheStatus -State $global:PshlProfileRegistration.State
            $status | Microsoft.PowerShell.Utility\Add-Member -NotePropertyName enabled -NotePropertyValue $true
            $status
        }
        function global:Disable-SemanticHighlighting {
            $reg=$global:PshlProfileRegistration
            $global:PshlProfileBeforeReadLine=$null
            if ($reg.State) { $reg.PendingState=$reg.State; $reg.State=$null }
            $problems=[Collections.Generic.List[string]]::new()
            try {
                if ($reg.PendingState) {
                    Stop-PshlDiscoveryWorker -State $reg.PendingState -Wait
                    if ($reg.PendingState.Worker) { throw 'Discovery process has not exited.' }
                    $reg.PendingState=$null
                }
            } catch { $problems.Add($_.Exception.Message) }
            finally { [Microsoft.PowerShell.PSConsoleReadLine]::ClearSemanticSnapshots() }
            if (!$reg.PendingState -and $reg.ExitJob) {
                try {
                    foreach ($subscriber in @(Microsoft.PowerShell.Utility\Get-EventSubscriber -SourceIdentifier PowerShell.Exiting -ErrorAction Ignore)) {
                        if ($subscriber.Action -and $subscriber.Action.InstanceId -eq $reg.ExitJob.InstanceId) { Microsoft.PowerShell.Utility\Unregister-Event -SubscriptionId $subscriber.SubscriptionId -ErrorAction Stop }
                    }
                    if (Microsoft.PowerShell.Core\Get-Job -InstanceId $reg.ExitJob.InstanceId -ErrorAction Ignore) { Microsoft.PowerShell.Core\Remove-Job -Job $reg.ExitJob -Force -ErrorAction Stop }
                    $reg.ExitJob=$null
                } catch { $problems.Add($_.Exception.Message) }
            }
            try {
                if ($reg.AppliedColors.Count) {
                    $current=PSReadLine\Get-PSReadLineOption
                    $restore=@{}
                    foreach ($name in $reg.AppliedColors.Keys) {
                        if ($current.($name+'Color') -ceq $reg.AppliedColors[$name]) { $restore[$name]=$reg.BeforeColors[$name] }
                    }
                    if ($restore.Count) { PSReadLine\Set-PSReadLineOption -Colors $restore -ErrorAction Stop }
                }
                $reg.BeforeColors=@{}; $reg.AppliedColors=@{}
            } catch { $problems.Add($_.Exception.Message) }
            if ($problems.Count) { throw ('Semantic highlighting is disabled; cleanup incomplete, retry Disable-SemanticHighlighting: '+($problems -join '; ')) }
        }
        $registration.BootstrapComplete=$true
    } finally {
        if (!$registration.BootstrapComplete) {
            try { & $rollbackBootstrap $registration } catch { Write-Warning $_.Exception.Message }
        }
    }
}
$type=[Microsoft.PowerShell.PSConsoleReadLine]
if (![string]::Equals($type.Assembly.Location,$dll,[StringComparison]::OrdinalIgnoreCase) -or !(Microsoft.PowerShell.Core\Get-Module -Name PSReadLine) -or !$type.GetMethod('ClearSemanticSnapshots')) { throw 'Patched PSReadLine must remain loaded.' }
$readLine=Microsoft.PowerShell.Core\Get-Command -Name PSConsoleHostReadLine -ErrorAction Ignore
if (!$readLine -or $readLine.ModuleName -ne 'PSReadLine' -or $readLine.Module.ModuleBase -ine $moduleRoot) {
    Write-Warning 'PSConsoleHostReadLine is overridden. Automatic semantic refresh requires delegation to PSReadLine\PSConsoleHostReadLine; otherwise use Update-SemanticCommandCache manually.'
}
$settings=Read-PshlSettings
$state=New-PshlCacheState -Settings $settings -AsyncDiscovery
$activated=$false
try {
    $registration.State=$state
    if ($ApplyColors) {
        $before=PSReadLine\Get-PSReadLineOption
        $colors=@{Command=$settings.commandColor;Error=$settings.errorColor;Parameter=$settings.parameterColor}
        foreach ($name in $colors.Keys) { $registration.BeforeColors[$name]=$before.($name+'Color') }
        try { PSReadLine\Set-PSReadLineOption -Colors $colors } finally {
            $after=PSReadLine\Get-PSReadLineOption
            foreach ($name in $colors.Keys) { $registration.AppliedColors[$name]=$after.($name+'Color') }
        }
    }
    $type::SetSemanticAmbiguousColor([ConsoleColor]$settings.ambiguousParameterColor)
    $registration.ExitJob=Microsoft.PowerShell.Utility\Register-EngineEvent -SourceIdentifier PowerShell.Exiting -MessageData $state -Action { try { Stop-PshlDiscoveryWorker -State $event.MessageData -Wait } catch {} }
    $null=Update-PshlCache -State $state
    if (!$state.Initialized) { throw ('Semantic cache initialization failed: '+$state.LastError) }
    $global:PshlProfileBeforeReadLine={
        $state=$global:PshlProfileRegistration.State
        if (!$state) { return }
        try { $null=Update-PshlCache -State $state }
        catch {
            [Microsoft.PowerShell.PSConsoleReadLine]::ClearSemanticSnapshots()
            $state.Initialized=$false; $state.LastError=$_.Exception.Message; $state.Failures++
            $state.NextCheckUtc=[datetime]::MinValue
        }
    }
    $activated=$true
} finally {
    if (!$activated) { try { Disable-SemanticHighlighting } catch { Write-Warning ('Profile cleanup failed: '+$_.Exception.Message) } }
}
