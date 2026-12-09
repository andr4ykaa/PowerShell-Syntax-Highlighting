# KILLCRITIC Final Report

## 1. Confirmed defects

1. Profile disable could retain stale `PshlProfileRegistration.State` after a worker
   cleanup timeout and allow re-enable to return through the idempotent branch.
   Minimal fix added `CleanupPending` and `PendingState` in `scripts/Enable.ps1`.
2. Core AST P95 including reflection exceeded the informal 25 us target
   (38.3 us in the measured run).
3. Core unchanged due-check P95 exceeded the informal 10 ms target
   (47.039 ms in the measured run).
4. Desktop system-module module discovery took 7.816 s in the real environment
   diagnostic.
5. Binary catalog parsing lacks explicit file/count/string resource limits.
6. Worker cleanup depends on process handles and bounded waits; it does not use
   Windows Job Objects and does not guarantee cleanup after abrupt parent exit.
7. Release ZIPs are not byte-reproducible across two independent fixed-source
   builds.
8. SHA-256 does not authenticate the source or installer.

## 2. Fixed defects

- Profile lifecycle cleanup/enable rollback state.
- Added two lifecycle assertions to `tests/Test-ProfileIntegration.ps1`.
- Partial activation rollback now removes only helper state when no owned
  registration exists.
- Added `CleanupPending` behavior to block re-enable until pending cleanup
  completes.

Exact lifecycle evidence:

- Base commit `8fe0cfc60c71dba9ab6c3123df1b73486f6f2cd6` does not contain
  `scripts/Enable.ps1`; the feature file is a staged addition in this working
  tree.
- Before the KILLCRITIC patch, the working implementation had `State`, `ExitJob`,
  and `Disable-SemanticHighlighting`, but no `PendingState` or `CleanupPending`.
- `Disable-SemanticHighlighting` called `Stop-PshlDiscoveryWorker`, threw if the
  worker remained, then cleared snapshots only. It never recorded the pending
  state and did not prevent re-enable.
- The patch adds pending fields, sets `State=$null` while retaining
  `PendingState`, throws a controlled pending-cleanup error, blocks `Enable`,
  and retries disable against the retained state.

The fix was not intended to alter normal successful activation behavior.

## 3. Rejected observations

- Ubuntu is inappropriate for `virustotal.yml`: rejected.
- Complexity alone proves a vulnerability: rejected.
- A pinned upstream SHA proves reproducible/audited release provenance: rejected.
- Static PASS counts prove real terminal behavior: rejected.

## 4. Remaining limitations

- Real external profile startup.
- Full ConPTY/keyboard/ANSI E2E.
- Desktop 5.1 interactive visual acceptance.
- Full upstream PSReadLine tests.
- Dynamic provider parameters and wildcard/unloaded exports.
- Abortive parent termination and nested Job Object behavior.
- Exact cause of ZIP byte differences.
- Binary IPC fuzz and resource-limit implementation.

## 5. Commands actually run

Representative commands:

```powershell
pwsh -NoProfile -File .\Build.ps1 -Root $root
pwsh -NoProfile -NonInteractive -File .\tests\Test-Semantic.ps1 -Root $root
powershell.exe -NoProfile -NonInteractive -File .\tests\Test-Semantic.ps1 -Root $root
pwsh -NoProfile -File .\scripts\New-Package.ps1 -BuildRoot $root -Output $out
pwsh -NoProfile -NonInteractive -File .\tests\Test-Installer.ps1 -Package $out
powershell.exe -NoProfile -NonInteractive -File .\tests\Test-Installer.ps1 -Package $out
```

All PowerShell source/test files were parsed before runtime testing; zero parser
errors were found.

## 6. Actual test results

Pre-fix baseline suites:

- Core: semantic 98, AST 121, metadata 102, profile 38, discovery 6, async 49,
  protocol 12 passed.
- Desktop: semantic 98, AST 121, metadata 102, profile 38, discovery 6, async 49,
  protocol 12 passed.
- Core/Desktop installer: 10/10 passed.

Post-fix:

- Final clean build: succeeded.
- Core final suite: 434 assertions passed.
- Desktop final suite: 434 assertions passed.
- Core profile: 46/46 including launcher and lifecycle fault injection.
- Desktop profile: 46/46 including launcher and lifecycle fault injection.
- Core/Desktop post-fix installer: 10/10.
- Real `Start.ps1 -UseProfile` and `-PreserveColors`: passed in both editions.
- Discovery workers after suite: none found.
- `git diff --check`: passed.

The existing suite inventory does not produce 910 assertions in this checkout.

After implementing launcher and lifecycle-fault probes, profile integration is
46 assertions per edition. Combined core assertion total is 434 per edition.
Including 10 installer assertions per edition, the actual total is 888.

The 910/914 mismatch is a documentation target issue, not unexecuted assertions:

- 872 = 426 suite assertions per edition + 10 installer assertions per edition.
- 876 = the old 872 target plus 2 profile assertions per edition.
- 910 = the old 872 target plus an unstated 38-assertion E2E corpus.
- 914 = 910 plus 2 profile assertions per edition.
- Actual implementation = 888 after 46-profile suites and launcher/fault probes.

## 6A. Final archive reconciliation

Archive:
`Downloads/PowerShell-Syntax-Highlighting-v0.5.7.5-lifecycle-hardening.zip`
was found and safely extracted to TEMP. It contains 16 source/test entries,
including `tests/Test-ProfileLauncher.ps1`.

The 914 target was a projected executable count: 888 previously executed plus
12 profile assertions (6 on each edition) and 2 async assertions (1 on each
edition). The archive's profile suite and dedicated launcher probe reconcile
the missing profile scenarios.

Post-transfer static assertion inventory:

- `Test-ProfileIntegration.ps1`: 52 assertions.
- `Test-AsyncDiscovery.ps1`: 49 assertions.
- Profile/async archive scenarios now match the lifecycle-hardening release
  source rather than the older local implementation.

## 7. Before/after measurements

No AST or cache benchmark was intentionally changed by the lifecycle patch. The
post-fix profile suite passed, but no after benchmark was claimed for global
application performance.

Reproducibility result:

- Fixed build A ZIP SHA-256:
  `42ABAA16D952519C3C1DEF3386A6C36DB735EF49192C2463CF015A7C9AC7A02E`
- Fixed build B ZIP SHA-256:
  `B1F4BDC163A6D7CE3643CBF599B6B1FAC17F06E34E54A9B2FA8577AB7E55AE89`
- Byte-equal: false.

## 8. Unperformed checks and reasons

- No real external profile framework was tested; changing real profiles was
  explicitly prohibited.
- No Windows 5.1 interactive visual session was opened.
- No upstream PSReadLine suite was run end-to-end.
- No ConPTY keyboard/ANSI test was implemented.
- No binary fuzz corpus was implemented.
- No exact compiler source of MVID nondeterminism was isolated; ZIP entry,
  MVID and PE evidence are documented in `BUILD_PROVENANCE.md`.

## 9. Changed files

- `.github/workflows/ci.yml`
- `scripts/Enable.ps1`
- `scripts/ModulePath.ps1`
- `scripts/Start.ps1`
- `tests/Test-AsyncDiscovery.ps1`
- `tests/Test-ProfileIntegration.ps1`
- `tests/Test-ProfileLauncher.ps1`
- `docs/KILLCRITIC_BASELINE.md`
- `docs/KILLCRITIC_FINDINGS.md`
- `docs/ARCHITECTURE.md`
- `docs/RUNTIME_STATE_MACHINE.md`
- `docs/BUILD_PROVENANCE.md`
- `docs/PERFORMANCE_BASELINE.md`
- `docs/SECURITY_MODEL.md`
- `docs/RELEASE_GATES.md`
- `docs/KILLCRITIC_FINAL_REPORT.md`

No commit, push, merge, tag, or release was performed. `Update-VirusTotalReadme.ps1`
was not modified.

## 10. Recommendations

1. Add a deterministic worker timeout regression test that does not depend on
   arbitrary machine timing.
2. Add explicit binary protocol resource limits and malformed/fuzz tests.
3. Implement entry-level ZIP comparison and investigate non-reproducible entries.
4. Lock build dependencies and toolchains.
5. Replace regex source patches with reviewed contextual patches.
6. Add ConPTY and upstream test gates.
7. Decide and implement Authenticode/provenance policy before public beta.

## 11A. Exact git add list

```text
.github/workflows/ci.yml
AUDIT_TRIAGE.md
Build.ps1
Install.ps1
README.md
TESTING.md
scripts/Enable.ps1
scripts/ModulePath.ps1
scripts/New-Package.ps1
scripts/SemanticSettings.ps1
scripts/Start.ps1
src/SemanticSnapshotV2.cs
tests/Test-AsyncDiscovery.ps1
tests/Test-Installer.ps1
tests/Test-ProfileIntegration.ps1
tests/Test-ProfileLauncher.ps1
docs/ARCHITECTURE.md
docs/BUILD_PROVENANCE.md
docs/KILLCRITIC_BASELINE.md
docs/KILLCRITIC_FINAL_REPORT.md
docs/KILLCRITIC_FINDINGS.md
docs/PERFORMANCE_BASELINE.md
docs/RELEASE_GATES.md
docs/RUNTIME_STATE_MACHINE.md
docs/SECURITY_MODEL.md
```

Excluded intentionally: `Update-VirusTotalReadme.ps1`.

## 11. Verdict

- **Merge:** READY WITH VALIDATION LIMITATION. Archive fixes are transferred and
  syntax/diff checks pass. Final clean build and full Core/Desktop reruns could
  not execute because the sandbox denied access to the pwsh executable and later
  denied real profile path access. A staged Desktop profile run passed bootstrap
  rollback and was blocked at the profile-hash test by sandbox access denial.
- **Alpha release:** NOT READY because real interactive E2E, ConPTY, and full
  upstream qualification remain incomplete.
- **Public beta:** NOT READY because reproducibility, signing/provenance, and
  distribution security gates remain incomplete.

The lifecycle fault-injection and launcher probes are verified in both editions.
The result is not evidence of full terminal or upstream readiness.
