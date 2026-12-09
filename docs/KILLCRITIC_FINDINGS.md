# KILLCRITIC Findings

## CONFIRMED

### Lifecycle cleanup could leave stale active state

- File: `scripts/Enable.ps1`
- Before fix: the staged implementation had no `PendingState` or
  `CleanupPending`. `Disable-SemanticHighlighting` threw on an unfinished worker
  timeout without retaining state for retry; registration could remain enabled
  or become inconsistent under re-enable.
- Mechanism: the worker handle remained in `State.Worker`; registration still held
  `State`; `Enable.ps1` only tested `registration.State`.
- Impact: `Disabled` could coexist with stale enabled state and recovery could be
  blocked or inconsistent.
- Fix: added `PendingState` and `CleanupPending`, set disabled state before throwing
  on pending cleanup, and blocked re-enable until cleanup is complete.
- Evidence: final Core and Desktop profile suites 46/46 after the fix, including
  lifecycle fault injection and launcher probes.

### Runtime and AST targets currently exceed documented goals

- Core benchmark: unchanged due-check P95 was 47.039 ms, while the informal target
  was 10 ms.
- Core AST including reflection: P95 38.3 us, while the target was 25 us.
- Prompt gate P95 was 7.5 us and median 2.4 us in the benchmark; maximum was
  15.427 ms.
- The test output is a component benchmark, not end-to-end keystroke latency.

### Desktop discovery is synchronous and materially slower

- Desktop system-module diagnostic: module discovery 7.816 s, full scan 8.183 s,
  5550 command names, 438 parameter commands.
- Core diagnostic: full catalog wall time 1.287 s.
- This is a real environment measurement, not a latency guarantee for all hosts.

### Binary catalog resource limits are absent

- File: `src/SemanticSnapshotV2.cs`
- The reader uses count against the remaining stream but has no explicit maximum
  file size or maximum record/string size.
- Malformed length prefixes and UTF-8 decoding are delegated to `BinaryReader`,
  with only basic count and trailing-data checks.
- Impact: adversarial or corrupt catalog files can attempt excessive allocation
  before a clear application-level resource limit is reached.

### Repeated worker cancellation is process-based, not Job Object-based

- File: `scripts/SemanticSettings.ps1`
- The implementation kills the process handle created for the worker and waits for
  bounded cleanup.
- Abrupt parent termination is not guaranteed to clean up the child.
- Windows Job Objects are not used, so nested Job Objects and Windows Terminal
  behavior remain unverified.

### Exact upstream checkout does not produce a proven reproducible build

- File: `Build.ps1`
- `git clone --depth 1 --branch v2.4.5` and commit `98d5610` are not enough by
  themselves to prove byte reproducibility.
- `InvokeBuild` is not locked to a repository manifest.
- NuGet restore is not locked.
- The build uses regex replacement of upstream source files.
- Impact: deterministic output is not established and partial regex patches can
  drift after upstream changes.

### Distribution has SHA checks but no source authentication

- Files: `Install.ps1`, `scripts/New-Package.ps1`
- SHA-256 validates the selected archive against the selected checksum entry.
- It does not authenticate the installer, checksum file, or archive publisher.
- TOCTOU between resolution, checksum calculation, and extraction is not eliminated
  by a simple hash check.

## REJECTED

### Ubuntu is inappropriate for the VirusTotal badge workflow

- Rejected: `ubuntu-latest` is appropriate for
  `virustotal.yml`.
- The workflow uses Python, the GitHub API, the VirusTotal API, HTTPS downloads,
  SHA-256, and Git. It does not build or run Windows PSReadLine code.
- The badge workflow should remain Ubuntu unless cross-platform behavior is
  intentionally moved to a Windows host.

### Upstream SHA alone proves source authenticity

- Rejected: exact SHA proves which upstream commit was checked out, not that the
  pinned repository, package restore, or final DLL is authentic or reproducible.
- The final artifact still needs provenance and, where required, signing.

## UNVERIFIED

- Real profile startup with external prompt frameworks.
- Full ConsoleHost/ConPTY keyboard, ANSI, completion, history, Ctrl+C, and
  multiline behavior.
- Windows 5.1 interactive visual checks.
- Full upstream PSReadLine test suite.
- Complete DynamicParam/provider behavior.
- Wildcard and unloaded module export completeness.
- Abrupt parent-process termination cleanup.
- Job Object behavior in nested Windows Terminal/CI hosts.
- Cross-directory byte reproducibility.

## DESIGN LIMITATIONS

- AST analysis is conservative, not a PowerShell interpreter.
- Parameter metadata is intentionally partial for dynamic and unsupported cases.
- Known command names remain green; uncertain parameter misses remain neutral.
- The catalog is snapshot-based and can lag runtime mutations.
- Profile integration cannot unload or replace an already loaded incompatible
  PSReadLine assembly.
- The patched PSReadLine assembly uses internal PSReadLine state and reflection.

## TECHNICAL DEBT

- Split `SemanticSettings.ps1` responsibilities.
- Lock build dependencies and add provenance.
- Replace regex patches with contextual patch files.
- Add explicit binary IPC resource limits and fuzzing.
- Reduce AST P95 and due-check latency.
- Add real ConPTY and upstream PSReadLine tests.

## P2 Resolution Matrix

| Previous finding | Evidence | Status |
|---|---|---|
| Formal/common prefix precedence | `scripts/SemanticSettings.ps1` uses exact metadata rows and `src/SemanticSnapshotV2.cs` exact/prefix classification. Real binder differential cases pass in both editions. | REJECTED as defect; semantics are covered. |
| Complex AST correctness | `src/SemanticSnapshotV2.cs` uses conservative AST traversal and explicit uncertainty barriers. It does not model arbitrary runtime scope. | DESIGN LIMITATION / TECHNICAL DEBT. |
| Synchronous broad discovery | Async worker path is in `scripts/SemanticSettings.ps1`; synchronous path remains only for baseline/test comparison. | CONFIRMED limitation, not merge regression. |
| Metadata coverage | Partial markers and reflection/AST metadata are isolated in `scripts/SemanticSettings.ps1` and `src/SemanticSnapshotV2.cs`. Unsupported cases stay partial. | CONFIRMED limitation. |
| Failure clearing snapshots | `Update-PshlAsyncCache` preserves same-key catalog on worker failure and invalidates changed keys. | CONFIRMED safe policy; no merge blocker. |
| Daily driver/profile integration | Profile hook is opt-in, assembly conflict refusal is explicit, and profile suite now includes launcher and cleanup-fault probes. | CONFIRMED feature with remaining interactive E2E. |
| Process-wide/static snapshots | Snapshots are process-wide and owned by the PSReadLine type; worker never publishes directly. Multi-runspace ownership remains documented limitation. | CONFIRMED limitation. |
| Regex build patches | `Build.ps1` uses match-count guarded regex patches and exact upstream SHA. It can still fail/require maintenance, but not silently partially patch a context. | CONFIRMED TECHNICAL DEBT. |
| JSON strictness | `Read-PshlSettings` rejects unknown fields and invalid types/colors/ranges. | CONFIRMED safe behavior; no reproducible defect. |
| Tests/benchmarks | Suites exercise parser and actual `GetTokenColor`, while terminal pixels and full render remain separate. | CONFIRMED limitation. |
| Documentation consolidation | Current audit and testing documents overlap, but no runtime defect is inferred from documentation duplication. | TECHNICAL DEBT. |
