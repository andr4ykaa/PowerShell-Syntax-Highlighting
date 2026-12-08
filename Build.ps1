[CmdletBinding()]
param([string]$Root = (Join-Path $env:LOCALAPPDATA 'PSReadLine-Semantic-Public'))
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -ne 'Desktop') { throw 'Run this build using Windows PowerShell 5.1.' }
$null = Get-Command git.exe, dotnet.exe -ErrorAction Stop
if (-not (Get-Module -ListAvailable InvokeBuild)) { throw 'Install InvokeBuild first: Install-Module InvokeBuild -Scope CurrentUser' }
$revision = 'd2e770f93b7a53d8660a6402eb29d1ae1c35e767'
$source = Join-Path $Root ('src-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $Root -Force | Out-Null
& git clone --depth 1 --branch v2.3.6 https://github.com/PowerShell/PSReadLine.git $source
if ($LASTEXITCODE -ne 0) { throw 'git clone failed' }
$head = & git -C $source rev-parse HEAD
if ($LASTEXITCODE -ne 0 -or $head -ne $revision) { throw 'Unexpected upstream commit' }
$render = Join-Path $source 'PSReadLine\Render.cs'
$code = [IO.File]::ReadAllText($render)
$pattern = '(?s)(if\s*\(\(token\.TokenFlags\s*&\s*TokenFlags\.CommandName\)\s*!=\s*0\)\s*\{\s*)return\s+_options\._commandColor;'
if ([regex]::Matches($code,$pattern).Count -ne 1) { throw 'Unexpected Render.cs command-color branch' }
[IO.File]::WriteAllText($render,[regex]::Replace($code,$pattern,'${1}return IsUnknownSnapshotCommand(token) ? _options._errorColor : _options._commandColor;'),[Text.UTF8Encoding]::new($false))
Copy-Item (Join-Path $PSScriptRoot 'src\SemanticSnapshotV2.cs') (Join-Path $source 'PSReadLine\SemanticSnapshotV2.cs')
Import-Module InvokeBuild -ErrorAction Stop
Push-Location $source
try { Invoke-Build LayoutModule (Join-Path $source 'PSReadLine.build.ps1') -Configuration Release -Framework net462 } finally { Pop-Location }
$built = Join-Path $source 'bin\Release\PSReadLine'
if (!(Test-Path (Join-Path $built 'Microsoft.PowerShell.PSReadLine2.dll'))) { throw 'Build did not produce the expected DLL' }
$stage = Join-Path $Root ('build-' + [guid]::NewGuid().ToString('N'))
$modules = Join-Path $stage 'modules'
New-Item -ItemType Directory -Path $modules -Force | Out-Null
Copy-Item $built (Join-Path $modules 'PSReadLine') -Recurse
Copy-Item (Join-Path $PSScriptRoot 'scripts\Start.ps1') (Join-Path $stage 'Start.ps1')
$entry = Join-Path $Root 'Start.ps1'
[IO.File]::WriteAllText($entry,('& ' + "'" + (Join-Path $stage 'Start.ps1').Replace("'","''") + "'"),[Text.UTF8Encoding]::new($false))
Write-Host "Built: $stage" -ForegroundColor Green
Write-Host "Run: & '$entry'"
