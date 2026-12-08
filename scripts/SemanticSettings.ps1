# Loaded only by the isolated launcher (and its tests).
function global:Read-PshlSettings {
    param([string]$Path = (Join-Path $env:LOCALAPPDATA 'PowerShell-Syntax-Highlighting.config.json'))
    $defaults = @{ commandColor='Green'; errorColor='Red'; parameterColor='Cyan'; ambiguousParameterColor='Yellow'; inlinePredictionColor='DarkGray'; refreshSeconds=15; validateParameters=$true }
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
    # Inspect only already-imported commands. Never resolve a name from typed input.
    # Ignore all duplicate names, including shadowed cmdlets and aliases.
    $commands = @(Microsoft.PowerShell.Core\Get-Command -Name '*' -ListImported -All -CommandType Alias,Function,Filter,Cmdlet -ErrorAction Stop)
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
            if ($complete -and $rows.Count -gt 0) { $metadata[$name] = $rows.ToArray() }
        } catch { continue }
    }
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
