[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$Root,[ValidateRange(100,100000)][int]$Iterations=10000,[ValidateRange(3,30)][int]$RefreshSamples=10)
$ErrorActionPreference='Stop'
$builds=@(Get-ChildItem -LiteralPath $Root -Directory -Filter 'build-*')
if ($builds.Count -ne 1) { throw 'Use a fresh build root containing exactly one build.' }
$module=Join-Path $builds[0].FullName 'modules\PSReadLine'
Import-Module (Join-Path $module 'PSReadLine.psd1') -ErrorAction Stop
$type=[Microsoft.PowerShell.PSConsoleReadLine]
if (![string]::Equals($type.Assembly.Location,(Join-Path $module 'Microsoft.PowerShell.PSReadLine.dll'),[StringComparison]::OrdinalIgnoreCase)) { throw 'Wrong module assembly' }
. (Join-Path $module 'SemanticSettings.ps1')
# Ensure representative built-in modules are imported; no user-supplied command execution.
$null=Microsoft.PowerShell.Management\Get-Process -Id $PID
$null=Microsoft.PowerShell.Utility\Get-Date
$method=$type.GetMethod('UpdateSemanticParameterOffsets',[Reflection.BindingFlags]'NonPublic,Instance')
$instance=$type.GetField('_singleton',[Reflection.BindingFlags]'NonPublic,Static').GetValue($null)
$sw=[Diagnostics.Stopwatch]::new()
$discovery=[Collections.Generic.List[double]]::new()
$snapshot=[Collections.Generic.List[double]]::new()
$namesTiming=[Collections.Generic.List[double]]::new()
for ($i=0; $i -lt $RefreshSamples; $i++) {
    $sw.Restart(); $names=[string[]]@(Get-Command -Name '*' -CommandType All -ErrorAction SilentlyContinue | ForEach-Object Name); $null=$type::SetSemanticCommandNames($names); $sw.Stop(); $namesTiming.Add($sw.Elapsed.TotalMilliseconds)
    $sw.Restart(); $specs=[string[]]@(Get-PshlStaticParameterSpecs); $sw.Stop(); $discovery.Add($sw.Elapsed.TotalMilliseconds)
    $sw.Restart(); $count=$type::SetSemanticParameterNames($specs); $sw.Stop(); $snapshot.Add($sw.Elapsed.TotalMilliseconds)
}
if ($count -eq 0) { throw 'No parameter metadata collected' }
$cases=@('Get-Process -Name explorer','Get-Process -NoSuchParameter','Get-Process -In','gps -Name explorer','Get-Process | Select-Object -NoSuchProperty','git -NoSuchParameter')
$astArgs=@(foreach($line in $cases){ $tokens=$null; $errors=$null; $ast=[System.Management.Automation.Language.Parser]::ParseInput($line,[ref]$tokens,[ref]$errors); [pscustomobject]@{ Arguments=[object[]]@($ast.PSObject.BaseObject) } })
for($i=0;$i -lt 1000;$i++){ $null=$method.Invoke($instance,$astArgs[$i % $astArgs.Count].Arguments) }
$latency=[Collections.Generic.List[double]]::new()
for($i=0;$i -lt $Iterations;$i++){ $arguments=$astArgs[$i % $astArgs.Count].Arguments; $sw.Restart(); $null=$method.Invoke($instance,$arguments); $sw.Stop(); $latency.Add($sw.Elapsed.TotalMilliseconds*1000) }
# Measure the real cache update helper and the exact gate used by prompt separately.
$settings=@{ refreshSeconds=300; fullRefreshSeconds=3600; validateParameters=$true }
$state=New-PshlCacheState -Settings $settings
$sw.Restart(); $null=Update-PshlCache -State $state; $sw.Stop(); $initialMs=$sw.Elapsed.TotalMilliseconds
if (!$state.Initialized) { throw $state.LastError }
$null=Update-PshlCache -State $state -CheckNow
$fullTiming=[Collections.Generic.List[double]]::new()
$dueTiming=[Collections.Generic.List[double]]::new()
$gateTiming=[Collections.Generic.List[double]]::new()
for($i=0;$i -lt $RefreshSamples;$i++) {
    $sw.Restart(); $null=Update-PshlCache -State $state -Force; $sw.Stop(); $fullTiming.Add($sw.Elapsed.TotalMilliseconds)
    if (!$state.Initialized) { throw $state.LastError }
    $fullBefore=$state.FullRefreshes; $metaBefore=$state.MetadataRefreshes
    $sw.Restart(); $null=Update-PshlCache -State $state -CheckNow; $sw.Stop(); $dueTiming.Add($sw.Elapsed.TotalMilliseconds)
    if ($state.FullRefreshes -ne $fullBefore -or $state.MetadataRefreshes -ne $metaBefore -or $state.LastReason -ne 'unchanged') { throw 'Environment changed during unchanged benchmark' }
}
for($i=0;$i -lt $Iterations;$i++) {
    $sw.Restart()
    if ([datetime]::UtcNow -ge $state.NextCheckUtc) { $null=Update-PshlCache -State $state } else { $state.FastSkips++ }
    $sw.Stop(); $gateTiming.Add($sw.Elapsed.TotalMilliseconds*1000)
}
function Get-Stats([double[]]$Values){ $sorted=@($Values | Sort-Object); [ordered]@{ first=[math]::Round($Values[0],3); median=[math]::Round($sorted[[int][math]::Floor(($sorted.Count-1)/2)],3); p95=[math]::Round($sorted[[int][math]::Ceiling($sorted.Count*0.95)-1],3); max=[math]::Round($sorted[-1],3) } }
[ordered]@{ shell=[string]$PSVersionTable.PSVersion; commandNames=$type::SemanticCommandCount(); parameterCommandNames=$type::SemanticParameterCommandCount(); metadataRows=$state.MetadataRows; refreshSamples=$RefreshSamples; analysisIterations=$Iterations; commandCache_ms=(Get-Stats $namesTiming.ToArray()); metadataDiscovery_ms=(Get-Stats $discovery.ToArray()); metadataSnapshot_ms=(Get-Stats $snapshot.ToArray()); astClassificationIncludingReflection_us=(Get-Stats $latency.ToArray()); initialRefresh_ms=[math]::Round($initialMs,3); forcedRefresh_ms=(Get-Stats $fullTiming.ToArray()); unchangedDueCheck_ms=(Get-Stats $dueTiming.ToArray()); promptGate_us=(Get-Stats $gateTiming.ToArray()); cacheStatus=(Get-PshlCacheStatus -State $state) } | ConvertTo-Json -Depth 4
