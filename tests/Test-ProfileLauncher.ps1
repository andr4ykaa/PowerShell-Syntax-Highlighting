[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$Build,[Parameter(Mandatory=$true)][string]$Directory,[Parameter(Mandatory=$true)][string]$Exe,[string]$OriginalPath,[string]$OriginalModulePath,[string]$OriginalLocalAppData)
$ErrorActionPreference='Stop'
$fixture=Join-Path $Directory 'launcher-fixture'
Copy-Item -LiteralPath $Build -Destination $fixture -Recurse
$temp=Join-Path $Directory 'launcher-temp'
$null=[IO.Directory]::CreateDirectory($temp)
$marker=Join-Path $temp 'probe-success.txt'
$real=Join-Path $fixture 'Enable.Real.ps1'
Move-Item -LiteralPath (Join-Path $fixture 'Enable.ps1') -Destination $real
$wrapper=@'
[CmdletBinding()]
param([switch]$ApplyColors)
$ErrorActionPreference='Stop'
try {
    if ($ApplyColors) { throw 'PreserveColors was not forwarded.' }
    if (@(Get-ChildItem -LiteralPath __TEMP__ -Filter 'psrl-semantic-*.pssc' -File).Count) { throw 'Temporary config still exists at activation boundary.' }
    if ($PSVersionTable.PSEdition -eq 'Core' -and [Environment]::CommandLine -notmatch '(?i)-ConfigurationFile') { throw 'Missing Core startup configuration.' }
    if ([Environment]::CommandLine -match '(?i)(?:^|\s)-NoProfile(?:\s|$)') { throw 'Child incorrectly skips profiles.' }
    $promptBefore=(Get-Command prompt -CommandType Function).ScriptBlock
    PSReadLine\Set-PSReadLineOption -Colors @{Command='Magenta';Error='DarkRed';Parameter='White'}
    $options=PSReadLine\Get-PSReadLineOption
    $before=@{Command=[string]$options.CommandColor;Error=[string]$options.ErrorColor;Parameter=[string]$options.ParameterColor}
    & (Join-Path $PSScriptRoot 'Enable.Real.ps1')
    $after=PSReadLine\Get-PSReadLineOption
    if ($after.CommandColor -cne $before.Command -or $after.ErrorColor -cne $before.Error -or $after.ParameterColor -cne $before.Parameter) { throw 'Launcher did not preserve colors.' }
    if (![object]::ReferenceEquals((Get-Command prompt -CommandType Function).ScriptBlock.Ast,$promptBefore.Ast)) { throw 'Launcher replaced prompt.' }
    if (!(Get-SemanticCacheStatus).enabled -or [Microsoft.PowerShell.PSConsoleReadLine].Assembly.Location -ine (Join-Path $PSScriptRoot 'modules\PSReadLine\Microsoft.PowerShell.PSReadLine.dll')) { throw 'Actual launcher failed activation or selected wrong DLL.' }
    Disable-SemanticHighlighting
    [IO.File]::WriteAllText(__MARKER__,'PASS')
    $Host.SetShouldExit(0)
    exit 0
} catch { Write-Host ('LAUNCHER PROBE ERROR: '+$_); $Host.SetShouldExit(1); exit 1 }
'@
function Quote-Literal([string]$s) { "'"+$s.Replace("'","''")+"'" }
$wrapper=$wrapper.Replace('__TEMP__',(Quote-Literal $temp)).Replace('__MARKER__',(Quote-Literal $marker))
[IO.File]::WriteAllText((Join-Path $fixture 'Enable.ps1'),$wrapper,[Text.UTF8Encoding]::new($false))
$command='$ErrorActionPreference="Stop"; & '+(Quote-Literal (Join-Path $fixture 'Start.ps1'))+' -UseProfile -PreserveColors; exit $LASTEXITCODE'
$encoded=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
$psi=[Diagnostics.ProcessStartInfo]::new()
$psi.FileName=$Exe; $psi.Arguments='-NoLogo -NoProfile -NonInteractive -EncodedCommand '+$encoded
$psi.UseShellExecute=$false; $psi.CreateNoWindow=$true
$psi.RedirectStandardOutput=$true; $psi.RedirectStandardError=$true; $psi.RedirectStandardInput=$true
$psi.EnvironmentVariables['TEMP']=$temp; $psi.EnvironmentVariables['TMP']=$temp
$psi.EnvironmentVariables['PATH']=$OriginalPath; $psi.EnvironmentVariables['PSModulePath']=$OriginalModulePath; $psi.EnvironmentVariables['LOCALAPPDATA']=$OriginalLocalAppData
$process=[Diagnostics.Process]::Start($psi)
try {
    $process.StandardInput.Close()
    $stdout=$process.StandardOutput.ReadToEndAsync(); $stderr=$process.StandardError.ReadToEndAsync()
    if (!$process.WaitForExit(60000)) {
        try { & (Join-Path $env:SystemRoot 'System32\taskkill.exe') /PID $process.Id /T /F | Out-Null } catch {}
        throw 'Actual profile launcher probe timed out.'
    }
    if (!$stdout.Wait(5000) -or !$stderr.Wait(5000)) { throw 'Launcher output streams did not close.' }
    Write-Host $stdout.Result
    if ($stderr.Result) { Write-Host $stderr.Result }
    if ($process.ExitCode -ne 0 -or ![IO.File]::Exists($marker) -or [IO.File]::ReadAllText($marker) -cne 'PASS') { throw ('Actual launcher probe failed, exit='+$process.ExitCode) }
    if (@(Get-ChildItem -LiteralPath $temp -Filter 'psrl-semantic-*.pssc' -File).Count) { throw 'Temporary config survived launcher exit.' }
} finally { $process.Dispose() }
