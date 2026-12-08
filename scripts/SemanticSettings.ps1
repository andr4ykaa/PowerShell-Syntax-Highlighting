# Loaded only by the isolated launcher (and its tests).
function global:Read-PshlSettings {
    param([string]$Path = (Join-Path $env:LOCALAPPDATA 'PowerShell-Syntax-Highlighting.config.json'))
    $defaults = @{ commandColor='Green'; errorColor='Red'; parameterColor='Cyan'; inlinePredictionColor='DarkGray'; refreshSeconds=15; validateParameters=$true }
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
    # No command names from user input, no dynamic parameter discovery, no native flags.
    $candidates = @('Get-Process','Get-Date','Select-Object','Measure-Object','Sort-Object','Write-Output','Write-Host','Format-Table','Format-List','Get-Random')
    $dynamicInterface = [type][System.Management.Automation.IDynamicParameters]
    foreach ($name in $candidates) {
        try {
            $resolved = @(Get-Command -Name $name -ListImported -All -ErrorAction SilentlyContinue)
            if ($resolved.Count -ne 1 -or $resolved[0] -isnot [System.Management.Automation.CmdletInfo]) { continue }
            $cmd = $resolved[0]
            if ($cmd.ModuleName -notin @('Microsoft.PowerShell.Management','Microsoft.PowerShell.Utility') -or $dynamicInterface.IsAssignableFrom($cmd.ImplementingType)) { continue }
            foreach ($param in $cmd.Parameters.Values) {
                foreach ($paramName in @($param.Name) + @($param.Aliases)) {
                    if ($paramName -match '^[A-Za-z][A-Za-z0-9_-]*$') { "$name|$paramName" }
                }
            }
        } catch { continue }
    }
}
