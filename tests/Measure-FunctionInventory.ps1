[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$Root,[ValidateRange(1,512)][int]$FunctionCount=128,[ValidateRange(1024,131072)][int]$BodyChars=16384,[ValidateRange(5,100)][int]$Samples=20)
$ErrorActionPreference='Stop'
$builds=@(Get-ChildItem -LiteralPath $Root -Directory -Filter 'build-*')
if ($builds.Count -ne 1) { throw 'Expected exactly one staged build.' }
$module=Join-Path $builds[0].FullName 'modules\PSReadLine'
Import-Module (Join-Path $module 'PSReadLine.psd1') -ErrorAction Stop
if ([Microsoft.PowerShell.PSConsoleReadLine].Assembly.Location -ine (Join-Path $module 'Microsoft.PowerShell.PSReadLine.dll')) { throw 'Wrong module assembly' }
. (Join-Path $module 'SemanticSettings.ps1')
# No fixture execution or broad discovery. Use the actual imported inventory,
# actual metadata refresh and unchanged-due cache branch on either version.
$names=[Collections.Generic.List[string]]::new()
$prefix='Invoke-PshlInventoryBench'+[guid]::NewGuid().ToString('N')
$payload='x' * $BodyChars
try {
    for ($i=0; $i -lt $FunctionCount; $i++) {
        $name=$prefix+$i
        Set-Item -LiteralPath "Function:global:$name" -Value ([scriptblock]::Create('[CmdletBinding()]param([string]$Name) <#'+$payload+$i+'#> $true'))
        $names.Add($name)
    }
    $state=New-PshlCacheState -Settings @{refreshSeconds=15;fullRefreshSeconds=3600;validateParameters=$true} -FullDiscovery {param($inventory) [string[]]@($inventory.Commands.Name)}
    $null=Update-PshlCache -State $state
    for ($i=0; $i -lt 3; $i++) { $null=Update-PshlCache -State $state -CheckNow }
    if ($state.Failures -or $state.LastReason -ne 'unchanged') { throw 'Benchmark warmup did not stabilize.' }
    $full=$state.FullRefreshes; $metadata=$state.MetadataRefreshes; $key=$state.MetadataKey
    $times=[Collections.Generic.List[double]]::new()
    $allocatedMethod=[GC].GetMethod('GetAllocatedBytesForCurrentThread',[type[]]@())
    $gc0=[GC]::CollectionCount(0); $gc1=[GC]::CollectionCount(1); $gc2=[GC]::CollectionCount(2)
    $allocatedBefore=if ($allocatedMethod) { [long]$allocatedMethod.Invoke($null,$null) } else { $null }
    for ($i=0; $i -lt $Samples; $i++) {
        $timer=[Diagnostics.Stopwatch]::StartNew(); $null=Update-PshlCache -State $state -CheckNow; $timer.Stop()
        $times.Add($timer.Elapsed.TotalMilliseconds)
        if ($state.LastReason -ne 'unchanged' -or $state.Failures -or $state.MetadataKey -cne $key -or $state.FullRefreshes -ne $full -or $state.MetadataRefreshes -ne $metadata) { throw 'Unexpected cache invalidation during benchmark.' }
    }
    $allocatedAfter=if ($allocatedMethod) { [long]$allocatedMethod.Invoke($null,$null) } else { $null }
    $sorted=@($times | Sort-Object)
    $middle=[int][Math]::Floor($Samples/2)
    $median=if ($Samples%2) { $sorted[$middle] } else { ($sorted[$middle-1]+$sorted[$middle])/2 }
    [pscustomobject]@{
        edition=$PSVersionTable.PSVersion.ToString(); root=$Root; functions=$FunctionCount; sourcePayloadChars=([long]$FunctionCount*$BodyChars)
        metadataKeyChars=$key.Length; metadataKeyUtf16PayloadBytes=([long]$key.Length*2); samples=$Samples
        unchangedDueCheckMedianMs=$median; unchangedDueCheckP95Ms=$sorted[[int][Math]::Ceiling($Samples*0.95)-1]; unchangedDueCheckMaxMs=$sorted[-1]
        allocatedBytesPerCheck=if ($allocatedMethod) { ($allocatedAfter-$allocatedBefore)/$Samples } else { $null }
        gen0Collections=[GC]::CollectionCount(0)-$gc0; gen1Collections=[GC]::CollectionCount(1)-$gc1; gen2Collections=[GC]::CollectionCount(2)-$gc2
        fullRefreshes=$state.FullRefreshes; metadataRefreshes=$state.MetadataRefreshes; failures=$state.Failures
    } | ConvertTo-Json
} finally {
    foreach ($name in $names) { Remove-Item -LiteralPath "Function:\$name" -ErrorAction SilentlyContinue }
}
