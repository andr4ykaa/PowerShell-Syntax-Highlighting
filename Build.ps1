[CmdletBinding()]
param([string]$Root = (Join-Path $env:LOCALAPPDATA 'PSReadLine-Semantic-V05'))
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -ne 'Core' -or $PSVersionTable.PSVersion -lt [version]'7.2' -or [Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) { throw 'Build on Windows using PowerShell 7.2 or newer (pwsh). The resulting module supports both editions.' }
$null = Get-Command git.exe, dotnet.exe -ErrorAction Stop
if (-not (Get-Module -ListAvailable InvokeBuild)) { throw 'Install InvokeBuild first: Install-Module InvokeBuild -Scope CurrentUser' }
$revision = '98d5610f7210924b79f553d982e10a9bd64dd52f'
$Root = [IO.Path]::GetFullPath($Root)
$source = Join-Path $Root ('src-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $Root -Force | Out-Null
& git clone --depth 1 --branch v2.4.5 https://github.com/PowerShell/PSReadLine.git $source
if ($LASTEXITCODE -ne 0) { throw 'git clone failed' }
$head = & git -C $source rev-parse HEAD
if ($LASTEXITCODE -ne 0 -or $head -ne $revision) { throw 'Unexpected upstream commit' }
$render = Join-Path $source 'PSReadLine\Render.cs'
$code = [IO.File]::ReadAllText($render)
$pattern = '(?s)(if\s*\(\(token\.TokenFlags\s*&\s*TokenFlags\.CommandName\)\s*!=\s*0\)\s*\{\s*)return\s+_options\._commandColor;'
if ([regex]::Matches($code,$pattern).Count -ne 1) { throw 'Unexpected Render.cs command-color branch' }
[IO.File]::WriteAllText($render,[regex]::Replace($code,$pattern,'${1}return GetSemanticCommandColor(token);'),[Text.UTF8Encoding]::new($false))
# Attach parameter classification to the existing parser and token-color method.
$code = [IO.File]::ReadAllText($render)
$parsePattern = '(?m)(^\s*_ast = Parser\.ParseInput\(text, out _tokens, out _parseErrors\);)'
$colorPattern = '(?m)(^\s*case TokenKind\.Parameter:)(\s*case TokenKind\.Generic[^\r\n]+:)'
if ([regex]::Matches($code,$parsePattern).Count -ne 1 -or [regex]::Matches($code,$colorPattern).Count -ne 1) { throw 'Unexpected upstream parameter hook' }
$code = [regex]::Replace($code,$parsePattern,'${1}' + "`n            UpdateSemanticParameterOffsets(_ast);")
$code = [regex]::Replace($code,$colorPattern,'${1}' + "`n                return GetSemanticParameterColor(token);" + '${2}')
[IO.File]::WriteAllText($render,$code,[Text.UTF8Encoding]::new($false))
Copy-Item (Join-Path $PSScriptRoot 'src\SemanticSnapshotV2.cs') (Join-Path $source 'PSReadLine\SemanticSnapshotV2.cs')
Import-Module InvokeBuild -ErrorAction Stop
Push-Location $source
try { Invoke-Build LayoutModule (Join-Path $source 'PSReadLine.build.ps1') -Configuration Release } finally { Pop-Location }
$built = Join-Path $source 'bin\Release\PSReadLine'
foreach ($file in @('PSReadLine.psd1','PSReadLine.psm1','Microsoft.PowerShell.PSReadLine.dll','Microsoft.PowerShell.Pager.dll','netstd\Microsoft.PowerShell.PSReadLine.Polyfiller.dll','net6plus\Microsoft.PowerShell.PSReadLine.Polyfiller.dll','License.txt')) {
    if (!(Test-Path -LiteralPath (Join-Path $built $file) -PathType Leaf)) { throw "Build output missing: $file" }
}
$stage = Join-Path $Root ('build-' + [guid]::NewGuid().ToString('N'))
$modules = Join-Path $stage 'modules'
New-Item -ItemType Directory -Path $modules -Force | Out-Null
Copy-Item $built (Join-Path $modules 'PSReadLine') -Recurse
# Patch the module's actual ConsoleHost input boundary, not the user's prompt.
$moduleScript=Join-Path $modules 'PSReadLine\PSReadLine.psm1'
$moduleCode=[IO.File]::ReadAllText($moduleScript)
$hookPattern='(?m)^(\s*)\[Microsoft\.PowerShell\.PSConsoleReadLine\]::ReadLine\(\$host\.Runspace, \$ExecutionContext, \$lastRunStatus\)\s*$'
if ([regex]::Matches($moduleCode,$hookPattern).Count -ne 1) { throw 'Unexpected upstream ReadLine entry point' }
$moduleCode=[regex]::Replace($moduleCode,$hookPattern,'${1}Invoke-PshlProfileReadLine' + "`n" + '${1}[Microsoft.PowerShell.PSConsoleReadLine]::ReadLine($host.Runspace, $ExecutionContext, $lastRunStatus)')
$hook=@'
# Internal input-boundary hook; the original PSConsoleHostReadLine has already
# captured $? before entering this helper. No callback in isolated mode.
function Invoke-PshlProfileReadLine {
    if ($global:PshlProfileBeforeReadLine -isnot [scriptblock]) { return }
    $exitVariable=Microsoft.PowerShell.Utility\Get-Variable -Name LASTEXITCODE -Scope Global -ErrorAction Ignore
    $hadExitCode=$null -ne $exitVariable
    $savedExitCode=if ($hadExitCode) { $exitVariable.Value }
    try { $null = & $global:PshlProfileBeforeReadLine }
    catch { [Microsoft.PowerShell.PSConsoleReadLine]::ClearSemanticSnapshots() }
    finally {
        if ($hadExitCode) { $global:LASTEXITCODE=$savedExitCode }
        else { Microsoft.PowerShell.Utility\Remove-Variable -Name LASTEXITCODE -Scope Global -ErrorAction Ignore }
    }
}
'@
[IO.File]::WriteAllText($moduleScript,$hook+"`n"+$moduleCode,[Text.UTF8Encoding]::new($false))
Copy-Item (Join-Path $PSScriptRoot 'scripts\SemanticSettings.ps1') (Join-Path $modules 'PSReadLine\SemanticSettings.ps1')
Copy-Item (Join-Path $PSScriptRoot 'scripts\DiscoveryWorker.ps1') (Join-Path $modules 'PSReadLine\DiscoveryWorker.ps1')
foreach ($file in @('Start.ps1','Enable.ps1','ModulePath.ps1')) { Copy-Item (Join-Path $PSScriptRoot ('scripts\'+$file)) (Join-Path $stage $file) }
$entry = Join-Path $Root 'Start.ps1'
[IO.File]::WriteAllText($entry,('param([switch]$UseProfile,[switch]$PreserveColors)' + "`n" + '& ' + "'" + (Join-Path $stage 'Start.ps1').Replace("'","''") + "'" + ' -UseProfile:$UseProfile -PreserveColors:$PreserveColors'),[Text.UTF8Encoding]::new($false))
Write-Host "Built: $stage" -ForegroundColor Green
Write-Host "Run: & '$entry'"
