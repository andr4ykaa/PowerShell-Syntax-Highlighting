# Acceptance checks

Run in a fresh isolated Windows PowerShell 5.1 session. Clear each input with Ctrl+C unless otherwise indicated.

| Test | Expected |
| --- | --- |
| `whoami`, `Get-Process`, `ls` | Green |
| `whoamiaaaaa`, `zznotacommand918273` | Red before Enter |
| `Get-Process \| Select-Object` | Both command tokens green |
| `Get-Process \| zznotacommand918273` | Second command red |
| `WHOAMI` | Green |
| Define a function then run `Update-SemanticCommandCache` | New function recognized |
| Tab, Ctrl+R, history predictions | Remain functional |
| Quoted, relative and module-qualified commands | No semantic verdict required |
| New terminal tab | No debug banner |
| Rapid typing | No noticeable typing stalls; measure refresh latency separately |

Only basic command recognition and live invalid-name highlighting were verified in the original v0.2 session. Other checks and fresh build need to be run before a release is marked stable.

## Automated checks (development)

Use a new isolated build root; the existing installation is not touched.

```powershell
$root=Join-Path $env:TEMP ('pshl-test-'+[guid]::NewGuid().ToString('N')); & .\Build.ps1 -Root $root; if ($?) { powershell.exe -NoProfile -NonInteractive -File .\tests\Test-Semantic.ps1 -Root $root }
```

The test script exits nonzero on failure. CI runs the same checks. This covers the actual predicate called by the renderer, not terminal pixels or the full upstream test suite.
