param([Parameter(Mandatory=$true)][string]$Root)
$ErrorActionPreference='Stop'
$work=Join-Path ([IO.Path]::GetTempPath()) ('pshl-protocol-'+[guid]::NewGuid().ToString('N'))
$script:passed=0; $exitCode=0
function Assert-True([bool]$Condition,[string]$Name) {
    if (!$Condition) { throw "FAIL $Name" }
    $script:passed++; Write-Host "PASS $Name"
}
function Assert-Rejected([string]$Path,[string]$Name) {
    $rejected=$false
    try { $null=[Microsoft.PowerShell.PshlDiscoveryResult]::Read($Path) } catch { $rejected=$true }
    Assert-True $rejected $Name
}
try {
    $builds=@(Get-ChildItem -LiteralPath $Root -Directory -Filter 'build-*')
    if ($builds.Count -ne 1) { throw 'Expected exactly one staged build.' }
    $manifest=Join-Path $builds[0].FullName 'modules\PSReadLine\PSReadLine.psd1'
    Import-Module $manifest -ErrorAction Stop
    if (![Microsoft.PowerShell.PSConsoleReadLine].Assembly.Location.StartsWith($builds[0].FullName+'\',[StringComparison]::OrdinalIgnoreCase)) { throw 'Wrong assembly' }
    . (Join-Path (Split-Path $manifest -Parent) 'DiscoveryWorker.ps1') -ProtocolOnly
    $null=[IO.Directory]::CreateDirectory($work)
    $path=Join-Path $work 'result.bin'
    $entries=[Collections.Generic.List[object]]::new()
    $unicode=[string][char]0x0416+[char]0x6C34
    for ($i=0;$i -lt 40000;$i++) {
        $entries.Add([pscustomobject]@{Name=('Get-PshlLargeCatalogCommand{0:D5}{1}' -f $i,$unicode); ModuleName=('Pshl.Large.Catalog.Example.Module.With.Long.Name.'+$unicode)})
    }
    $entries.Add([pscustomobject]@{Name="native`tprobe.ps1"; ModuleName=''})
    $clock=[Diagnostics.Stopwatch]::StartNew()
    Write-PshlDiscoveryResult -Path $path -Entries ($entries.ToArray()) -ElapsedMs 15.5 -NativeMs 5.25 -ModuleMs 10.25
    $writeMs=$clock.Elapsed.TotalMilliseconds; $clock.Restart()
    $result=[Microsoft.PowerShell.PshlDiscoveryResult]::Read($path)
    $readMs=$clock.Elapsed.TotalMilliseconds
    Assert-True (([IO.FileInfo]::new($path)).Length -gt 2MB) 'binary catalog exceeds 2 MiB'
    Assert-True ($result.Entries.Length -eq 40001) 'large catalog count roundtrip'
    $equal=$true
    for ($i=0;$i -lt $entries.Count;$i++) {
        if ($result.Entries[$i].Name -cne $entries[$i].Name -or $result.Entries[$i].ModuleName -cne $entries[$i].ModuleName) { $equal=$false; break }
    }
    Assert-True $equal 'all names and module names roundtrip including Unicode and separators'
    Assert-True ($result.ElapsedMs -eq 15.5 -and $result.NativeMs -eq 5.25 -and $result.ModuleMs -eq 10.25) 'timings roundtrip'
    Assert-True (![IO.File]::Exists($path+'.tmp')) 'atomic publication leaves no temporary result'
    Write-Host ('Large catalog: {0} bytes, write={1:F1} ms, read={2:F1} ms' -f ([IO.FileInfo]::new($path)).Length,$writeMs,$readMs)
    $small=Join-Path $work 'small.bin'
    Write-PshlDiscoveryResult -Path $small -Entries @([pscustomobject]@{Name='probe';ModuleName=''}) -ElapsedMs 1 -NativeMs 0 -ModuleMs 0
    $bytes=[IO.File]::ReadAllBytes($small)
    $bad=Join-Path $work 'bad.bin'
    $copy=[byte[]]$bytes.Clone(); $copy[0]=0; [IO.File]::WriteAllBytes($bad,$copy); Assert-Rejected $bad 'bad magic rejected'
    $copy=[byte[]]$bytes.Clone(); $copy[4]=2; [IO.File]::WriteAllBytes($bad,$copy); Assert-Rejected $bad 'unsupported version rejected'
    $copy=[byte[]]$bytes.Clone(); [Array]::Copy([BitConverter]::GetBytes([double]::NaN),0,$copy,8,8); [IO.File]::WriteAllBytes($bad,$copy); Assert-Rejected $bad 'invalid timing rejected'
    $copy=[byte[]]$bytes.Clone(); [Array]::Copy([BitConverter]::GetBytes([int]::MaxValue),0,$copy,32,4); [IO.File]::WriteAllBytes($bad,$copy); Assert-Rejected $bad 'impossible count rejected before allocation'
    [IO.File]::WriteAllBytes($bad,[byte[]]$bytes[0..($bytes.Length-2)]); Assert-Rejected $bad 'truncated record rejected'
    [IO.File]::WriteAllBytes($bad,[byte[]]($bytes+0)); Assert-Rejected $bad 'trailing data rejected'
    $empty=Join-Path $work 'empty.bin'; Write-PshlDiscoveryResult -Path $empty -Entries @() -ElapsedMs 0 -NativeMs 0 -ModuleMs 0
    Assert-True (([Microsoft.PowerShell.PshlDiscoveryResult]::Read($empty)).Entries.Length -eq 0) 'empty catalog roundtrip'
    Write-Host "$script:passed discovery protocol checks passed"
} catch { Write-Error -ErrorAction Continue $_; $exitCode=1 }
finally { if ([IO.Directory]::Exists($work)) { [IO.Directory]::Delete($work,$true) } }
exit $exitCode
