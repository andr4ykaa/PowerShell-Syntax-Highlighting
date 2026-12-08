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

# All discovery stays in the interactive runspace, outside PSReadLine rendering.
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
    param([Parameter(Mandatory=$true)][hashtable]$Settings, [scriptblock]$FullDiscovery = { param($Inventory) Get-PshlFullCommandNames })
    @{
        Settings=$Settings; FullDiscovery=$FullDiscovery; Initialized=$false; NextCheckUtc=[datetime]::MinValue; LastFullUtc=[datetime]::MinValue
        LastCheckUtc=[datetime]::MinValue; LastMetadataUtc=[datetime]::MinValue; LastError=$null
        NamesKey=''; MetadataKey=''; Path=$null; ModulePath=$null; PathExt=$null; Validate=$null
        Memo=@{}; MetadataRows=0; FastSkips=0; Checks=0; Hits=0; FullRefreshes=0; MetadataRefreshes=0; Failures=0
        LastCheckMs=0.0; LastFullMs=0.0; LastMetadataMs=0.0; LastReason='not-initialized'
    }
}

function global:Update-PshlCache {
    param([Parameter(Mandatory=$true)][hashtable]$State, [switch]$Force, [switch]$CheckNow)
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
        metadataRows=$State.MetadataRows; memoizedCmdlets=$State.Memo.Count; skipped=$State.FastSkips; checks=$State.Checks
        unchangedChecks=$State.Hits; fullRefreshes=$State.FullRefreshes; metadataRefreshes=$State.MetadataRefreshes; failures=$State.Failures
        lastReason=$State.LastReason; lastError=$State.LastError; lastCheckMs=[math]::Round($State.LastCheckMs,3)
        lastFullMs=[math]::Round($State.LastFullMs,3); lastMetadataMs=[math]::Round($State.LastMetadataMs,3)
        lastCheckUtc=$State.LastCheckUtc; lastFullUtc=$State.LastFullUtc; lastMetadataUtc=$State.LastMetadataUtc; nextCheckUtc=$State.NextCheckUtc
    }
}
