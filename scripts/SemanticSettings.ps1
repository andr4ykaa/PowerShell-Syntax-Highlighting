# Loaded only by the isolated launcher (and its tests).
# The helpers are global; capture their source directory in the same scope.
$global:PshlDiscoveryScriptRoot = $PSScriptRoot
function global:Read-PshlSettings {
    param([string]$Path = (Join-Path $env:LOCALAPPDATA 'PowerShell-Syntax-Highlighting.config.json'))
    $defaults = @{ commandColor='Green'; errorColor='Red'; parameterColor='Cyan'; ambiguousParameterColor='Yellow'; inlinePredictionColor='DarkGray'; refreshSeconds=15; fullRefreshSeconds=120; validateParameters=$true }
    if (!(Test-Path -LiteralPath $Path)) { return $defaults }
    try {
        $data = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        if ($data -isnot [pscustomobject]) { throw 'Expected a JSON object.' }
        $settings = $defaults.Clone()
        foreach ($prop in $data.PSObject.Properties) {
            $name = $prop.Name
            $value = $prop.Value
            if (!$defaults.ContainsKey($name)) { throw "Unknown setting: $name" }
            switch ($name) {
                'refreshSeconds' {
                    if ($value -isnot [int] -and $value -isnot [long]) { throw 'refreshSeconds must be an integer.' }
                    if ($value -lt 1 -or $value -gt 300) { throw 'refreshSeconds must be between 1 and 300.' }
                }
                'fullRefreshSeconds' {
                    if ($value -isnot [int] -and $value -isnot [long]) { throw 'fullRefreshSeconds must be an integer.' }
                    if ($value -lt 1 -or $value -gt 3600) { throw 'fullRefreshSeconds must be between 1 and 3600.' }
                }
                'validateParameters' { if ($value -isnot [bool]) { throw 'validateParameters must be Boolean.' } }
                default {
                    if ($value -isnot [string] -or $value -notin [Enum]::GetNames([ConsoleColor])) { throw "Invalid console color: $name" }
                }
            }
            $settings[$name] = $value
        }
        return $settings
    } catch { Write-Warning "Invalid PSHL settings; using defaults. $($_.Exception.Message)"; return $defaults }
}

function global:Get-PshlStaticParameterSpecs {
    param([object[]]$Commands, [hashtable]$MetadataCache)
    if (!$PSBoundParameters.ContainsKey('Commands')) { $Commands = @(Microsoft.PowerShell.Core\Get-Command -Name '*' -ListImported -All -CommandType Alias,Function,Filter,Cmdlet -ErrorAction Stop) }
    if ($null -eq $MetadataCache) { $MetadataCache = @{} }
    # Inspect only already-imported commands. Never resolve a name from typed input.
    # Ignore all duplicate names, including shadowed cmdlets and aliases.
    $byName = @{}
    foreach ($cmd in $commands) {
        if ($cmd.Name -notmatch '^[\p{L}\p{N}_][\p{L}\p{N}_.-]*$') { continue }
        if ($byName.ContainsKey($cmd.Name)) { $byName[$cmd.Name] = $null }
        else { $byName[$cmd.Name] = $cmd }
    }
    $modules = @('Microsoft.PowerShell.Core','Microsoft.PowerShell.Management','Microsoft.PowerShell.Utility','Microsoft.PowerShell.Security','Microsoft.PowerShell.Diagnostics','Microsoft.PowerShell.Host')
    $common = @('Verbose','Debug','ErrorAction','WarningAction','InformationAction','ProgressAction','ErrorVariable','WarningVariable','InformationVariable','OutVariable','OutBuffer','PipelineVariable','WhatIf','Confirm')
    $dynamicInterface = [System.Management.Automation.IDynamicParameters]
    $metadata = @{}
    foreach ($name in $byName.Keys) {
        $cmd = $byName[$name]
        if ($cmd -isnot [System.Management.Automation.CmdletInfo] -or $cmd.ModuleName -notin $modules) { continue }
        try {
            if (!$cmd.ImplementingType -or $dynamicInterface.IsAssignableFrom($cmd.ImplementingType)) { continue }
            $cached = $MetadataCache[$name]
            if ($null -ne $cached -and $cached.Type -eq $cmd.ImplementingType -and $cached.ModulePath -ceq $cmd.Module.Path) {
                $metadata[$name] = $cached.Rows
                continue
            }
            $parameters = $cmd.Parameters
            if (!$parameters -or $parameters.Count -eq 0) { continue }
            $rows = [Collections.Generic.List[string]]::new()
            $complete = $true
            foreach ($param in $parameters.Values) {
                # Avoid partial metadata: a missing name could cause a false error.
                if ($param.Name -notmatch '^[A-Za-z][A-Za-z0-9_-]*$') { $complete = $false; break }
                $kind = if ($param.Name -in $common) { 'common' } else { 'formal' }
                foreach ($spelling in @($param.Name) + @($param.Aliases)) {
                    if ([string]::IsNullOrEmpty($spelling)) { continue }
                    if ($spelling -notmatch '^[A-Za-z][A-Za-z0-9_-]*$') { $complete = $false; break }
                    $rows.Add("$spelling|$($param.Name)|$kind")
                }
                if (!$complete) { break }
            }
            if ($complete -and $rows.Count -gt 0) {
                $metadata[$name] = $rows.ToArray()
                $MetadataCache[$name] = @{ Type=$cmd.ImplementingType; ModulePath=$cmd.Module.Path; Rows=$metadata[$name] }
            }
        } catch { continue }
    }
    # Prune removed or shadowed cmdlets, keeping the memo bounded.
    foreach ($name in @($MetadataCache.Keys)) { if (!$metadata.ContainsKey($name)) { $MetadataCache.Remove($name) } }
    foreach ($name in $metadata.Keys) {
        foreach ($row in $metadata[$name]) { "$name|$row" }
    }
    # Follow alias definitions within the captured map; no autoload or invocation.
    foreach ($name in $byName.Keys) {
        if ($byName[$name] -isnot [System.Management.Automation.AliasInfo]) { continue }
        $visited = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $target = $name
        while ($target -and $byName.ContainsKey($target) -and $byName[$target] -is [System.Management.Automation.AliasInfo]) {
            if (!$visited.Add($target)) { $target = $null; break }
            $target = $byName[$target].Definition
        }
        if ($target -and $metadata.ContainsKey($target)) {
            foreach ($row in $metadata[$target]) { "$name|$row" }
        }
    }
}

# Imported-command inventory stays in the interactive runspace, outside PSReadLine rendering.
function global:Get-PshlCacheInventory {
    $commands = @(Microsoft.PowerShell.Core\Get-Command -Name '*' -ListImported -All -CommandType Alias,Function,Filter,Cmdlet -ErrorAction Stop)
    $names = [Collections.Generic.List[string]]::new()
    $details = [Collections.Generic.List[string]]::new()
    foreach ($cmd in $commands) {
        $name = [string]$cmd.Name
        $kind = [string]$cmd.CommandType
        $names.Add($name)
        $detail = "$name|$kind|$($cmd.ModuleName)"
        if ($cmd -is [System.Management.Automation.AliasInfo]) { $detail += "|$($cmd.Definition)" }
        elseif ($cmd -is [System.Management.Automation.FunctionInfo] -and $name -ieq 'mkdir') { $detail += "|$($cmd.Definition)" }
        elseif ($cmd -is [System.Management.Automation.CmdletInfo]) { $detail += "|$($cmd.ImplementingType.AssemblyQualifiedName)|$($cmd.Module.Path)" }
        $details.Add($detail)
    }
    foreach ($module in @(Microsoft.PowerShell.Core\Get-Module -All)) { $details.Add("module|$($module.Name)|$($module.Version)|$($module.Path)") }
    $names.Sort([StringComparer]::Ordinal)
    $details.Sort([StringComparer]::Ordinal)
    @{ Commands=$commands; NamesKey=[string]::Join("`n",$names.ToArray()); MetadataKey=[string]::Join("`n",$details.ToArray()) }
}

# Capture alias targets, arbitrary functions and narrowly trusted file operations.
# The default mkdir definition comes from the current engine, not a hardcoded
# source hash or an invocation of user code. A redefined mkdir is not trusted.
function global:Publish-PshlScopeInventory {
    param([hashtable]$Inventory)
    $rows = [Collections.Generic.List[string]]::new()
    $fileOps = @('Set-Item','New-Item','Remove-Item','Rename-Item','Copy-Item','Move-Item','Clear-Item','Set-Location','Push-Location')
    $stockNewItem = @($Inventory.Commands | Where-Object { $_.Name -ieq 'New-Item' -and $_ -is [System.Management.Automation.CmdletInfo] })
    $trustedNewItem = $stockNewItem.Count -eq 1 -and $stockNewItem[0].ModuleName -eq 'Microsoft.PowerShell.Management' -and $stockNewItem[0].ImplementingType.FullName -eq 'Microsoft.PowerShell.Commands.NewItemCommand'
    foreach ($cmd in $Inventory.Commands) {
        if ($cmd -is [System.Management.Automation.AliasInfo]) {
            $target = [string]$cmd.Definition
            if ($target.StartsWith('@file:',[StringComparison]::Ordinal)) { $target = '' }
            $rows.Add("$($cmd.Name)|$target")
        }
        elseif ($cmd.CommandType -in @([System.Management.Automation.CommandTypes]::Function,[System.Management.Automation.CommandTypes]::Filter)) {
            $target = ''
            if ($cmd.Name -ieq 'mkdir' -and $trustedNewItem) {
                try {
                    if ($null -eq (Get-Variable -Name PshlStockMkdirDefinition -Scope Global -ErrorAction SilentlyContinue)) {
                        $global:PshlStockMkdirDefinition = ''
                        $default = @([System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault2().Commands | Where-Object { $_ -is [System.Management.Automation.Runspaces.SessionStateFunctionEntry] -and $_.Name -ieq 'mkdir' })
                        if ($default.Count -eq 1) { $global:PshlStockMkdirDefinition = ([string]$default[0].Definition).Replace("`r`n","`n").Trim() }
                    }
                    if ($global:PshlStockMkdirDefinition -and ([string]$cmd.Definition).Replace("`r`n","`n").Trim() -ceq $global:PshlStockMkdirDefinition) { $target = '@file:mkdir' }
                } catch { $target = '' }
            }
            $rows.Add("$($cmd.Name)|$target")
        } elseif ($cmd -is [System.Management.Automation.CmdletInfo] -and $cmd.Name -in $fileOps) {
            $target = ''
            $expectedType = 'Microsoft.PowerShell.Commands.' + $cmd.Name.Replace('-','') + 'Command'
            if ($cmd.ModuleName -eq 'Microsoft.PowerShell.Management' -and $cmd.ImplementingType.FullName -eq $expectedType) { $target = '@file:' + $cmd.Name }
            $rows.Add("$($cmd.Name)|$target")
        }
    }
    [Microsoft.PowerShell.PSConsoleReadLine]::SetSemanticScopeInventory($rows.ToArray())
}

function global:Get-PshlFullCommandNames {
    # Default production provider; the deterministic cache tests can inject a bounded provider.
    $all = @(Microsoft.PowerShell.Core\Get-Command -Name '*' -CommandType All -ErrorAction SilentlyContinue)
    if ($all.Count -eq 0) { throw 'Empty command discovery result.' }
    [string[]]@($all.Name)
}

function global:New-PshlCacheState {
    param([Parameter(Mandatory=$true)][hashtable]$Settings, [scriptblock]$FullDiscovery = { param($Inventory) Get-PshlFullCommandNames }, [switch]$AsyncDiscovery)
    @{
        Settings=$Settings; FullDiscovery=$FullDiscovery; AsyncDiscovery=[bool]$AsyncDiscovery; Initialized=$false;
        Worker=$null; WorkerScript=(Join-Path $global:PshlDiscoveryScriptRoot 'DiscoveryWorker.ps1'); WorkerTimeoutSeconds=30; WorkerTimeouts=0; WorkerCancels=0; LastWorkerPhase=''; RetryAfterUtc=[datetime]::MinValue; Generation=0; DiscoveryKey=$null; CatalogReady=$false; CatalogEntries=@(); ScanRequested=$false
        WorkerStarts=0; WorkerDiscards=0; WorkerFailures=0; NamePublications=0; LastInventoryMs=0.0; LastNativeMs=0.0; LastModuleMs=0.0; NextCheckUtc=[datetime]::MinValue; LastFullUtc=[datetime]::MinValue
        LastCheckUtc=[datetime]::MinValue; LastMetadataUtc=[datetime]::MinValue; LastError=$null
        NamesKey=''; MetadataKey=''; Path=$null; ModulePath=$null; PathExt=$null; Validate=$null
        Memo=@{}; MetadataRows=0; FastSkips=0; Checks=0; Hits=0; FullRefreshes=0; MetadataRefreshes=0; Failures=0
        LastCheckMs=0.0; LastFullMs=0.0; LastMetadataMs=0.0; LastReason='not-initialized'
    }
}

# The worker discovers external programs and available module commands only.
# User functions and aliases always come from the interactive runspace.
# CWD only matters if a search root is relative (including drive-relative Windows paths).
function global:Test-PshlRelativeSearchRoot {
    foreach ($part in ([string]$env:PATH + ';' + [string]$env:PSModulePath).Split(';')) {
        $part = $part.Trim().Trim('"')
        if (!$part) { continue }
        if ($part -notmatch '^(?:[A-Za-z]:[\\/]|[\\/]{2})') { return $true }
    }
    return $false
}
function global:Get-PshlDiscoveryKey {
    param([string]$Location)
    $cwd = if (Test-PshlRelativeSearchRoot) { $Location } else { '' }
    [string]::Join("`0", [string[]]@($env:PATH,$env:PATHEXT,$env:PSModulePath,$cwd))
}

function global:Get-PshlWorkerPhase {
    param([hashtable]$Job)
    try { if ([IO.File]::Exists($Job.PhasePath)) { return [IO.File]::ReadAllText($Job.PhasePath) } } catch {}
    return 'starting'
}

function global:Stop-PshlDiscoveryWorker {
    param([hashtable]$State,[switch]$Wait)
    if (!$State.Worker) { return }
    $job=$State.Worker
    # Kill only the process created by this state. No wait on an unresponsive runspace.
    if (!$job.Process.HasExited) { try { $job.Process.Kill() } catch { if (!$job.Process.HasExited) { throw } } }
    if ($Wait -and !$job.Process.HasExited) { $null=$job.Process.WaitForExit(2000) }
    # Retain handle until process exit, so repeated requests cannot spawn unbounded workers.
    if (!$job.Process.HasExited) { return }
    $State.Worker=$null
    $job.Guard.Dispose()
    $job.Process.Dispose()
    try { [IO.Directory]::Delete($job.Directory,$true) } catch {}
}

function global:Start-PshlDiscoveryWorker {
    param([hashtable]$State,[string]$Location,[string]$Key)
    if ($State.Worker) { throw 'Discovery worker already exists.' }
    $directory=Join-Path ([IO.Path]::GetTempPath()) ('pshl-worker-'+[guid]::NewGuid().ToString('N'))
    $null=[IO.Directory]::CreateDirectory($directory)
    $request=Join-Path $directory 'request.json'
    $proc=$null; $guard=$null
    try {
        $scanLocation=if (Test-PshlRelativeSearchRoot) { $Location } else { '' }
        $json=@{Path=$env:PATH; PathExt=$env:PATHEXT; ModulePath=$env:PSModulePath; Location=$scanLocation} | ConvertTo-Json -Compress
        [IO.File]::WriteAllText($request,$json,[Text.UTF8Encoding]::new($false))
        $exe=Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') {'pwsh.exe'} else {'powershell.exe'})
        $psi=[Diagnostics.ProcessStartInfo]::new()
        $psi.FileName=$exe
        # WorkingDirectory is stable even if the user's current folder disappears.
        $psi.WorkingDirectory=$directory
        if ($psi.PSObject.Properties['ArgumentList']) {
            foreach ($arg in @('-NoLogo','-NoProfile','-NonInteractive','-File',$State.WorkerScript,'-Request',$request)) { $psi.ArgumentList.Add($arg) }
        } else {
            # .NET Framework fallback: both arguments are absolute file paths, with no trailing slash or quotes.
            if ($State.WorkerScript.Contains('"') -or $request.Contains('"')) { throw 'Invalid worker path.' }
            $psi.Arguments='-NoLogo -NoProfile -NonInteractive -File "'+$State.WorkerScript+'" -Request "'+$request+'"'
        }
        $psi.UseShellExecute=$false; $psi.CreateNoWindow=$true
        $psi.RedirectStandardOutput=$true; $psi.RedirectStandardError=$true
        $proc=[Diagnostics.Process]::Start($psi)
        $guard=[Microsoft.PowerShell.PshlDiscoveryProcessGuard]::new($proc,[int]($State.WorkerTimeoutSeconds*1000))
        $stdout=$proc.StandardOutput.ReadToEndAsync(); $stderr=$proc.StandardError.ReadToEndAsync()
        $State.Worker=@{Process=$proc; Guard=$guard; Stdout=$stdout; Stderr=$stderr; Directory=$directory; PhasePath=(Join-Path $directory 'phase.txt'); ResultPath=(Join-Path $directory 'result.bin'); Key=$Key; Generation=$State.Generation; StartedUtc=[datetime]::UtcNow; Cancelled=$false}
        $State.WorkerStarts++
    } catch {
        if ($guard) { $guard.Dispose() }
        if ($proc) { try { if (!$proc.HasExited) { $proc.Kill() } } catch {}; $proc.Dispose() }
        try { [IO.Directory]::Delete($directory,$true) } catch {}
        throw
    }
}

function global:Test-PshlWorkerDue {
    param([hashtable]$State)
    if (!$State.Worker) { return $false }
    return ($State.Worker.Process.HasExited -or $State.Worker.Guard.TimeoutTriggered -or ([datetime]::UtcNow-$State.Worker.StartedUtc).TotalSeconds -ge $State.WorkerTimeoutSeconds)
}

function global:Publish-PshlAsyncNames {
    param([hashtable]$State,[hashtable]$Inventory)
    $type = [Microsoft.PowerShell.PSConsoleReadLine]
    $loaded = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($module in @(Microsoft.PowerShell.Core\Get-Module -All)) { $null = $loaded.Add($module.Name) }
    $names = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($cmd in $Inventory.Commands) { $null = $names.Add($cmd.Name) }
    foreach ($entry in $State.CatalogEntries) {
        # For an imported module, the main runspace is authoritative (including removals).
        if (!$entry.ModuleName -or !$loaded.Contains($entry.ModuleName)) { $null = $names.Add($entry.Name) }
    }
    $array = [string[]]::new($names.Count)
    $names.CopyTo($array)
    if ($State.CatalogReady) { $null = $type::SetSemanticCommandNames($array) }
    else { $null = $type::SetSemanticPartialCommandNames($array) }
    $State.NamePublications++
}

function global:Update-PshlAsyncCache {
    param([hashtable]$State,[switch]$Force,[switch]$CheckNow)
    $type = [Microsoft.PowerShell.PSConsoleReadLine]
    $now = [datetime]::UtcNow
    if (!$Force -and !$CheckNow -and $now -lt $State.NextCheckUtc -and !(Test-PshlWorkerDue -State $State)) {
        $State.FastSkips++
        return $type::SemanticCommandCount()
    }
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $State.Checks++
    $settings = $State.Settings
    try {
        $location = $ExecutionContext.SessionState.Path.CurrentFileSystemLocation.Path
        $key = Get-PshlDiscoveryKey -Location $location
        $environmentChanged = $State.DiscoveryKey -cne $key
        if ($environmentChanged) {
            $State.DiscoveryKey = $key
            $State.Generation++
            $State.CatalogReady = $false
            $State.CatalogEntries = @()
            $State.ScanRequested = $true
            $State.RetryAfterUtc=[datetime]::MinValue
        }
        if ($Force) { $State.Generation++; $State.ScanRequested=$true; $State.RetryAfterUtc=[datetime]::MinValue; $State.Memo.Clear() }
        $stage = [Diagnostics.Stopwatch]::StartNew()
        $inventory = Get-PshlCacheInventory
        $stage.Stop(); $State.LastInventoryMs = $stage.Elapsed.TotalMilliseconds
        $namesChanged = $State.NamesKey -cne $inventory.NamesKey
        $metadataChanged = !$State.Initialized -or $State.MetadataKey -cne $inventory.MetadataKey -or $State.Validate -ne $settings.validateParameters
        $published = $false
        $workerFailed = $false
        if ($State.Worker) {
            $job=$State.Worker
            $State.LastWorkerPhase=Get-PshlWorkerPhase $job
            $superseded=($job.Generation -ne $State.Generation -or $job.Key -cne $key)
            $expired=($job.Guard.TimeoutTriggered -or (!$job.Process.HasExited -and ($now-$job.StartedUtc).TotalSeconds -ge $State.WorkerTimeoutSeconds))
            if ($superseded -or $expired -or $job.Cancelled) {
                if (!$job.Cancelled) {
                    $job.Cancelled=$true
                    $State.WorkerCancels++
                    if ($superseded) { $State.WorkerDiscards++ }
                    else {
                        $State.WorkerTimeouts++; $State.WorkerFailures++; $State.Failures++
                        $State.LastError='Discovery timeout: '+$State.LastWorkerPhase
                        $State.RetryAfterUtc=$now.AddSeconds($settings.fullRefreshSeconds)
                        $workerFailed=$true
                    }
                }
                $State.ScanRequested=$true
                Stop-PshlDiscoveryWorker -State $State
            } elseif ($job.Process.HasExited) {
                try {
                    if ($job.Process.ExitCode -ne 0 -or ![IO.File]::Exists($job.ResultPath)) {
                        $detail=if ($job.Stderr.IsCompleted -and !$job.Stderr.IsFaulted -and !$job.Stderr.IsCanceled) { [string]$job.Stderr.Result } else { '' }
                        if ($detail.Length -gt 500) { $detail=$detail.Substring(0,500) }
                        throw ('Discovery failed at '+$State.LastWorkerPhase+'; exit='+$job.Process.ExitCode+'; '+$detail)
                    }
                    $result=[Microsoft.PowerShell.PshlDiscoveryResult]::Read($job.ResultPath)
                    if ((Get-PshlDiscoveryKey -Location $location) -cne $key) { throw 'Invalid discovery result.' }
                    $State.CatalogEntries=@($result.Entries)
                    $State.CatalogReady=$true
                    $State.LastFullUtc=[datetime]::UtcNow
                    $State.LastFullMs=[double]$result.ElapsedMs
                    $State.LastNativeMs=[double]$result.NativeMs
                    $State.LastModuleMs=[double]$result.ModuleMs
                    $State.FullRefreshes++; $State.LastError=$null; $published=$true
                } catch {
                    $State.WorkerFailures++; $State.Failures++; $State.LastError=$_.Exception.Message
                    $workerFailed=$true; $State.ScanRequested=$true
                    $State.RetryAfterUtc=$now.AddSeconds($settings.fullRefreshSeconds)
                } finally { Stop-PshlDiscoveryWorker -State $State }
            }
        }
        if (!$State.Worker -and !$workerFailed -and $now -ge $State.RetryAfterUtc -and ($State.ScanRequested -or !$State.CatalogReady -or ($now-$State.LastFullUtc).TotalSeconds -ge $settings.fullRefreshSeconds)) {
            try {
                Start-PshlDiscoveryWorker -State $State -Location $location -Key $key
                $State.ScanRequested=$false
            } catch {
                $State.WorkerFailures++; $State.Failures++; $State.LastError=$_.Exception.Message
                $workerFailed=$true; $State.ScanRequested=$true
                $State.RetryAfterUtc=$now.AddSeconds($settings.fullRefreshSeconds)
            }
        }
        if ($metadataChanged -or $Force) {
            $stage.Restart()
            $specs=[string[]]@()
            if ($settings.validateParameters) { $specs=[string[]]@(Get-PshlStaticParameterSpecs -Commands $inventory.Commands -MetadataCache $State.Memo) }
            else { $State.Memo.Clear() }
            Publish-PshlScopeInventory -Inventory $inventory
            $null=$type::SetSemanticParameterNames($specs)
            $State.MetadataRows=$specs.Count; $State.MetadataRefreshes++
            $State.LastMetadataUtc=[datetime]::UtcNow
            $stage.Stop(); $State.LastMetadataMs=$stage.Elapsed.TotalMilliseconds
        }
        if ($environmentChanged -or $published -or $namesChanged -or $metadataChanged) { Publish-PshlAsyncNames -State $State -Inventory $inventory }
        $State.LastReason = if ($workerFailed -or (!$State.Worker -and $State.LastError)) {'async-error'} elseif ($published) {'async-published'} elseif ($State.Worker) {'async-pending'} elseif ($metadataChanged -or $Force) {'metadata-change'} else {'unchanged'}
        if ($State.LastReason -eq 'unchanged') { $State.Hits++ }
        $State.NamesKey=$inventory.NamesKey; $State.MetadataKey=$inventory.MetadataKey
        $State.Path=$env:PATH; $State.ModulePath=$env:PSModulePath; $State.PathExt=$env:PATHEXT
        $State.Validate=$settings.validateParameters; $State.Initialized=$true
    } catch {
        $null=$type::SetSemanticPartialCommandNames([string[]]@()); $null=$type::SetSemanticParameterNames([string[]]@()); $type::SetSemanticScopeInventory([string[]]@())
        $State.Initialized=$false; $State.CatalogReady=$false; $State.CatalogEntries=@(); $State.ScanRequested=$true
        $State.Generation++; $State.MetadataRows=0; $State.Failures++; $State.LastError=$_.Exception.Message; $State.LastReason='error'; $State.Memo.Clear()
    } finally {
        $timer.Stop(); $State.LastCheckMs=$timer.Elapsed.TotalMilliseconds
        $State.LastCheckUtc=[datetime]::UtcNow; $State.NextCheckUtc=$State.LastCheckUtc.AddSeconds($settings.refreshSeconds)
    }
    return $type::SemanticCommandCount()
}

function global:Update-PshlCache {
    param([Parameter(Mandatory=$true)][hashtable]$State, [switch]$Force, [switch]$CheckNow)
    $type = [Microsoft.PowerShell.PSConsoleReadLine]
    # The current provider can change even when discovery is not due. Do not
    # reuse FileSystem assumptions from a previous prompt on Alias:/Function:.
    if (!$State.ContainsKey('ScopeAbsoluteSearchRoots') -or $State.ScopePath -cne $env:PATH -or $State.ScopeModulePath -cne $env:PSModulePath) {
        $State.ScopeAbsoluteSearchRoots = !(Test-PshlRelativeSearchRoot)
        $State.ScopePath = $env:PATH; $State.ScopeModulePath = $env:PSModulePath
    }
    $type::SetSemanticScopeContext(($ExecutionContext.SessionState.Path.CurrentLocation.Provider.Name -eq 'FileSystem'),[bool]$State.ScopeAbsoluteSearchRoots)
    if ($State.AsyncDiscovery) { return (Update-PshlAsyncCache -State $State -Force:$Force -CheckNow:$CheckNow) }
    $now = [datetime]::UtcNow
    if (!$Force -and !$CheckNow -and $now -lt $State.NextCheckUtc) {
        $State.FastSkips++
        return $type::SemanticCommandCount()
    }
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $State.Checks++
    $settings = $State.Settings
    try {
        $inventory = Get-PshlCacheInventory
        $environmentChanged = $State.Path -cne $env:PATH -or $State.ModulePath -cne $env:PSModulePath -or $State.PathExt -cne $env:PATHEXT
        $namesChanged = $State.NamesKey -cne $inventory.NamesKey
        $metadataChanged = $State.MetadataKey -cne $inventory.MetadataKey -or $State.Validate -ne $settings.validateParameters
        $reason = if ($Force) {'forced'} elseif (!$State.Initialized) {'initial'} elseif ($environmentChanged) {'environment'} elseif ($namesChanged) {'imported-names'} elseif (($now - $State.LastFullUtc).TotalSeconds -ge $settings.fullRefreshSeconds) {'periodic'} else {''}
        if ($reason) {
            $stageTimer = [Diagnostics.Stopwatch]::StartNew()
            $names = [string[]]@(& $State.FullDiscovery $inventory)
            if ($names.Count -eq 0) { throw 'Empty command discovery result.' }
            $null = $type::SetSemanticCommandNames($names)
            $stageTimer.Stop()
            $State.LastFullMs = $stageTimer.Elapsed.TotalMilliseconds
            $State.FullRefreshes++
            $State.LastFullUtc = [datetime]::UtcNow
            # Full discovery may change imported modules; do not fingerprint an older view.
            $inventory = Get-PshlCacheInventory
        }
        if ($Force) { $State.Memo.Clear() }
        if ($reason -or $metadataChanged) {
            $stageTimer = [Diagnostics.Stopwatch]::StartNew()
            $specs = [string[]]@()
            if ($settings.validateParameters) { $specs = [string[]]@(Get-PshlStaticParameterSpecs -Commands $inventory.Commands -MetadataCache $State.Memo) }
            else { $State.Memo.Clear() }
            Publish-PshlScopeInventory -Inventory $inventory
            $null = $type::SetSemanticParameterNames($specs)
            $State.MetadataRows = $specs.Count
            $State.MetadataRefreshes++
            $State.LastMetadataUtc = [datetime]::UtcNow
            $stageTimer.Stop()
            $State.LastMetadataMs = $stageTimer.Elapsed.TotalMilliseconds
            $State.LastReason = if ($reason) { $reason } else { 'metadata-change' }
        } else {
            $State.Hits++
            $State.LastReason = 'unchanged'
        }
        $State.NamesKey = $inventory.NamesKey
        $State.MetadataKey = $inventory.MetadataKey
        $State.Path = $env:PATH; $State.ModulePath = $env:PSModulePath; $State.PathExt = $env:PATHEXT
        $State.Validate = $settings.validateParameters
        $State.Initialized = $true
        $State.LastError = $null
    } catch {
        # Fail open: no false red verdict from an invalidated snapshot.
        $null = $type::SetSemanticParameterNames([string[]]@())
        $type::SetSemanticScopeInventory([string[]]@())
        $null = $type::SetSemanticCommandNames([string[]]@())
        $State.Initialized = $false; $State.MetadataRows = 0; $State.Failures++
        $State.LastError = $_.Exception.Message; $State.LastReason = 'error'; $State.Memo.Clear()
    } finally {
        $timer.Stop()
        $State.LastCheckMs = $timer.Elapsed.TotalMilliseconds
        $State.LastCheckUtc = [datetime]::UtcNow
        $State.NextCheckUtc = $State.LastCheckUtc.AddSeconds($settings.refreshSeconds)
    }
    return $type::SemanticCommandCount()
}

function global:Get-PshlCacheStatus {
    param([Parameter(Mandatory=$true)][hashtable]$State)
    $type = [Microsoft.PowerShell.PSConsoleReadLine]
    [pscustomobject][ordered]@{
        commandNames=$type::SemanticCommandCount(); parameterCommandNames=$type::SemanticParameterCommandCount()
        asyncDiscovery=$State.AsyncDiscovery; catalogReady=$State.CatalogReady; workerPending=($null -ne $State.Worker)
        workerStarts=$State.WorkerStarts; workerDiscards=$State.WorkerDiscards; workerFailures=$State.WorkerFailures
        workerTimeouts=$State.WorkerTimeouts; workerCancels=$State.WorkerCancels; lastWorkerPhase=$State.LastWorkerPhase; retryAfterUtc=$State.RetryAfterUtc
        namePublications=$State.NamePublications; lastInventoryMs=[math]::Round($State.LastInventoryMs,3)
        lastNativeMs=[math]::Round($State.LastNativeMs,3); lastModuleMs=[math]::Round($State.LastModuleMs,3)
        metadataRows=$State.MetadataRows; memoizedCmdlets=$State.Memo.Count; skipped=$State.FastSkips; checks=$State.Checks
        unchangedChecks=$State.Hits; fullRefreshes=$State.FullRefreshes; metadataRefreshes=$State.MetadataRefreshes; failures=$State.Failures
        lastReason=$State.LastReason; lastError=$State.LastError; lastCheckMs=[math]::Round($State.LastCheckMs,3)
        lastFullMs=[math]::Round($State.LastFullMs,3); lastMetadataMs=[math]::Round($State.LastMetadataMs,3)
        lastCheckUtc=$State.LastCheckUtc; lastFullUtc=$State.LastFullUtc; lastMetadataUtc=$State.LastMetadataUtc; nextCheckUtc=$State.NextCheckUtc
    }
}
