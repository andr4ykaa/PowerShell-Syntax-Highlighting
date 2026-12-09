# Release Gates

## Merge

Status: **READY WITH VALIDATION LIMITATION** for the functional merge.

The archive fixes are present and parsed. Full clean-build/Core/Desktop reruns
could not execute because the sandbox denied the pwsh executable and real
profile path access.

The lifecycle fault-injection, profile suite, launcher probe, and installer suite
have passed in Core and Desktop. Reproducibility, signing, upstream qualification,
and full interactive E2E are downstream gates and are not merge blockers.

Merge blockers are limited to:

- A real runtime/security regression discovered by the final clean suite.
- An unresolved worker-process or CleanupPending lifecycle regression.
- A failing git diff or build smoke check.

## Alpha release

Status: **NOT READY**.

Required:

- Real profile startup in both editions.
- ConPTY smoke test.
- Interactive worker pending/publication checks.
- Binary IPC malformed-input and fuzz tests.
- Distribution and TOCTOU tests.

## Public beta

Status: **NOT READY**.

Required:

- Provenance/signing decision.
- Upstream applicable test suite.
- Stable AST/P95 measurements.
- Repeatable build evidence.
- Complete public beta documentation and support boundary.
