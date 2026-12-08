# Loaded only by the isolated launcher (and its tests).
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
        elseif ($cmd -is [System.Management.Automation.CmdletInfo]) { $detail += "|$($cmd.ImplementingType.AssemblyQualifiedName)|$($cmd.Module.Path)" }
        $details.Add($detail)
    }
    foreach ($module in @(Microsoft.PowerShell.Core\Get-Module -All)) { $details.Add("module|$($module.Name)|$($module.Version)|$($module.Path)") }
    $names.Sort([StringComparer]::Ordinal)
    $details.Sort([StringComparer]::Ordinal)
    @{ Commands=$commands; NamesKey=[string]::Join("`n",$names.ToArray()); MetadataKey=[string]::Join("`n",$details.ToArray()) }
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
        Worker=$null; Generation=0; DiscoveryKey=$null; CatalogReady=$false; CatalogEntries=@(); ScanRequested=$false
        WorkerStarts=0; WorkerDiscards=0; WorkerFailures=0; NamePublications=0; LastInventoryMs=0.0; LastNativeMs=0.0; LastModuleMs=0.0; NextCheckUtc=[datetime]::MinValue; LastFullUtc=[datetime]::MinValue
        LastCheckUtc=[datetime]::MinValue; LastMetadataUtc=[datetime]::MinValue; LastError=$null
        NamesKey=''; MetadataKey=''; Path=$null; ModulePath=$null; PathExt=$null; Validate=$null
        Memo=@{}; MetadataRows=0; FastSkips=0; Checks=0; Hits=0; FullRefreshes=0; MetadataRefreshes=0; Failures=0
        LastCheckMs=0.0; LastFullMs=0.0; LastMetadataMs=0.0; LastReason='not-initialized'
    }
}

# The worker discovers external programs and available module commands only.
# User functions and aliases always come from the interactive runspace.
function global:Get-PshlDiscoveryKey {
    param([string]$Location)
    [string]::Join("`0", [string[]]@($env:PATH,$env:PATHEXT,$env:PSModulePath,$Location))
}

function global:Start-PshlDiscoveryWorker {
    param([hashtable]$State,[string]$Location,[string]$Key)
    if ($State.Worker) { throw 'Discovery worker already exists.' }
    $worker = [System.Management.Automation.PowerShell]::Create()
    try {
        $code = {
            param([string]$Location,[string]$ExpectedKey)
            $ErrorActionPreference = 'Stop'
            $VerbosePreference = 'Continue'
            Write-Verbose 'worker: setting filesystem location'
            Microsoft.PowerShell.Management\Set-Location -LiteralPath $Location
            $makeKey = { [string]::Join("`0",[string[]]@($env:PATH,$env:PATHEXT,$env:PSModulePath,$ExecutionContext.SessionState.Path.CurrentFileSystemLocation.Path)) }
            if ((& $makeKey) -cne $ExpectedKey) {
                Write-Verbose 'worker: discovery key changed before scan'
                return [pscustomobject]@{Valid=$false; Entries=@(); ElapsedMs=0.0; NativeMs=0.0; ModuleMs=0.0}
            }
            $sw = [Diagnostics.Stopwatch]::StartNew()
            $phase = [Diagnostics.Stopwatch]::StartNew()
            $entries = [Collections.Generic.List[object]]::new()
            # Limit Get-Command to external commands; do not trigger broad module command discovery.
            Write-Verbose 'worker: native discovery begin'
            foreach ($cmd in @(Microsoft.PowerShell.Core\Get-Command -Name '*' -ListImported -CommandType Application,ExternalScript -ErrorAction Stop)) {
                $entries.Add([pscustomobject]@{Name=[string]$cmd.Name; ModuleName=''})
            }
            $nativeMs = $phase.Elapsed.TotalMilliseconds
            Write-Verbose ('worker: native discovery end ({0:F1} ms, {1} entries)' -f $nativeMs,$entries.Count)
            $phase.Restart()
            # Available modules are inspected for advertised exports, not imported or invoked.
            Write-Verbose 'worker: available module discovery begin'
            foreach ($module in @(Microsoft.PowerShell.Core\Get-Module -ListAvailable -ErrorAction Stop)) {
                foreach ($name in $module.ExportedCommands.Keys) {
                    if ($name) { $entries.Add([pscustomobject]@{Name=[string]$name; ModuleName=[string]$module.Name}) }
                }
            }
            $moduleMs = $phase.Elapsed.TotalMilliseconds
            Write-Verbose ('worker: available module discovery end ({0:F1} ms, {1} total entries)' -f $moduleMs,$entries.Count)
            $sw.Stop()
            [pscustomobject]@{Valid=((& $makeKey) -ceq $ExpectedKey); Entries=$entries.ToArray(); ElapsedMs=$sw.Elapsed.TotalMilliseconds; NativeMs=$nativeMs; ModuleMs=$moduleMs}
        }
        $null = $worker.AddScript($code.ToString()).AddArgument($Location).AddArgument($Key)
        $handle = $worker.BeginInvoke()
        $State.Worker = @{PowerShell=$worker; Handle=$handle; Key=$Key; Generation=$State.Generation; StartedUtc=[datetime]::UtcNow}
        $State.WorkerStarts++
    } catch { $worker.Dispose(); throw }
}

function global:Publish-PshlAsyncNames {
    param([hashtable]$State,[hashtable]$Inventory)
    $type = [Microsoft.PowerShell.PSConsoleReadLine]
    if (!$State.CatalogReady) {
        # An incomplete snapshot would mark valid external commands as unknown.
        $null = $type::SetSemanticCommandNames([string[]]@())
        return
    }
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
    $null = $type::SetSemanticCommandNames($array)
    $State.NamePublications++
}

function global:Update-PshlAsyncCache {
    param([hashtable]$State,[switch]$Force,[switch]$CheckNow)
    $type = [Microsoft.PowerShell.PSConsoleReadLine]
    $now = [datetime]::UtcNow
    if (!$Force -and !$CheckNow -and $now -lt $State.NextCheckUtc -and !($State.Worker -and $State.Worker.Handle.IsCompleted)) {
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
            $null = $type::SetSemanticCommandNames([string[]]@())
        }
        if ($Force) { $State.Generation++; $State.ScanRequested=$true; $State.Memo.Clear() }
        $stage = [Diagnostics.Stopwatch]::StartNew()
        $inventory = Get-PshlCacheInventory
        $stage.Stop(); $State.LastInventoryMs = $stage.Elapsed.TotalMilliseconds
        $namesChanged = $State.NamesKey -cne $inventory.NamesKey
        $metadataChanged = !$State.Initialized -or $State.MetadataKey -cne $inventory.MetadataKey -or $State.Validate -ne $settings.validateParameters
        $published = $false
        $workerFailed = $false
        if ($State.Worker -and $State.Worker.Handle.IsCompleted) {
            $job = $State.Worker
            $State.Worker = $null
            try {
                $result = @($job.PowerShell.EndInvoke($job.Handle))
                if ($result.Count -ne 1 -or $job.PowerShell.HadErrors) { throw 'Incomplete background command discovery.' }
                # Reject results for superseded environment/force requests; never publish from the worker.
                if ($job.Generation -ne $State.Generation -or $job.Key -cne $key -or !$result[0].Valid -or (Get-PshlDiscoveryKey -Location $location) -cne $key) {
                    $State.WorkerDiscards++
                    $State.ScanRequested = $true
                } else {
                    $State.CatalogEntries = @($result[0].Entries)
                    $State.CatalogReady = $true
                    $State.LastFullUtc = [datetime]::UtcNow
                    $State.LastFullMs = [double]$result[0].ElapsedMs
                    $State.LastNativeMs = [double]$result[0].NativeMs
                    $State.LastModuleMs = [double]$result[0].ModuleMs
                    $State.FullRefreshes++
                    $State.LastError = $null
                    $published = $true
                }
            } catch {
                $State.WorkerFailures++; $State.Failures++; $State.LastError=$_.Exception.Message
                $workerFailed=$true; $State.ScanRequested=$true
                # Keep the last catalog for the SAME environment on transient failure.
                # A changed discovery key has already invalidated the catalog above.
                if (!$State.CatalogReady) { $null=$type::SetSemanticCommandNames([string[]]@()) }
            } finally { $job.PowerShell.Dispose() }
        }
        if (!$State.Worker -and !$workerFailed -and ($State.ScanRequested -or !$State.CatalogReady -or ($now-$State.LastFullUtc).TotalSeconds -ge $settings.fullRefreshSeconds)) {
            Start-PshlDiscoveryWorker -State $State -Location $location -Key $key
            $State.ScanRequested=$false
        }
        if ($metadataChanged -or $Force) {
            $stage.Restart()
            $specs=[string[]]@()
            if ($settings.validateParameters) { $specs=[string[]]@(Get-PshlStaticParameterSpecs -Commands $inventory.Commands -MetadataCache $State.Memo) }
            else { $State.Memo.Clear() }
            $null=$type::SetSemanticParameterNames($specs)
            $State.MetadataRows=$specs.Count; $State.MetadataRefreshes++
            $State.LastMetadataUtc=[datetime]::UtcNow
            $stage.Stop(); $State.LastMetadataMs=$stage.Elapsed.TotalMilliseconds
        }
        if ($published -or $namesChanged -or $metadataChanged) { Publish-PshlAsyncNames -State $State -Inventory $inventory }
        $State.LastReason = if ($workerFailed) {'async-error'} elseif ($published) {'async-published'} elseif ($State.Worker) {'async-pending'} elseif ($metadataChanged -or $Force) {'metadata-change'} else {'unchanged'}
        if ($State.LastReason -eq 'unchanged') { $State.Hits++ }
        $State.NamesKey=$inventory.NamesKey; $State.MetadataKey=$inventory.MetadataKey
        $State.Path=$env:PATH; $State.ModulePath=$env:PSModulePath; $State.PathExt=$env:PATHEXT
        $State.Validate=$settings.validateParameters; $State.Initialized=$true
    } catch {
        $null=$type::SetSemanticCommandNames([string[]]@()); $null=$type::SetSemanticParameterNames([string[]]@())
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
    if ($State.AsyncDiscovery) { return (Update-PshlAsyncCache -State $State -Force:$Force -CheckNow:$CheckNow) }
    $type = [Microsoft.PowerShell.PSConsoleReadLine]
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
        namePublications=$State.NamePublications; lastInventoryMs=[math]::Round($State.LastInventoryMs,3)
        lastNativeMs=[math]::Round($State.LastNativeMs,3); lastModuleMs=[math]::Round($State.LastModuleMs,3)
        metadataRows=$State.MetadataRows; memoizedCmdlets=$State.Memo.Count; skipped=$State.FastSkips; checks=$State.Checks
        unchangedChecks=$State.Hits; fullRefreshes=$State.FullRefreshes; metadataRefreshes=$State.MetadataRefreshes; failures=$State.Failures
        lastReason=$State.LastReason; lastError=$State.LastError; lastCheckMs=[math]::Round($State.LastCheckMs,3)
        lastFullMs=[math]::Round($State.LastFullMs,3); lastMetadataMs=[math]::Round($State.LastMetadataMs,3)
        lastCheckUtc=$State.LastCheckUtc; lastFullUtc=$State.LastFullUtc; lastMetadataUtc=$State.LastMetadataUtc; nextCheckUtc=$State.NextCheckUtc
    }
}
