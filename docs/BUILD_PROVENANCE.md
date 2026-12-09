# Build Provenance

## Current evidence

- Builds successfully checked out upstream commit
  `98d5610f7210924b79f553d982e10a9bd64dd52f`.
- The build clone warning showed `v2.4.5` resolves to a tag object, but the build
  later verified the exact commit SHA.
- The build uses `InvokeBuild 5.14.23`, .NET SDK 8.0.428, and network restore.
- No repository `global.json`, NuGet lock file, or InvokeBuild pin manifest exists.
- The build patches upstream source with regex substitutions and copies the C#
  source before invoking `InvokeBuild`.

## Provenance gate

Required evidence for a release build:

1. Exact upstream commit fetch and detached-HEAD verification.
2. Locked toolchain versions.
3. Locked package restore.
4. Context-verified patch files.
5. Deterministic staged archive layout.
6. SHA-256 for ZIP and every release file.
7. GitHub Artifact Attestation or equivalent provenance.
8. Authenticode signing if Windows trust distribution is required.

## Independent reproduction result

Two independent builds of the same post-fix source state were completed and
packaged:

- Fixed build A SHA-256:
  `42ABAA16D952519C3C1DEF3386A6C36DB735EF49192C2463CF015A7C9AC7A02E`
- Fixed build B SHA-256:
  `B1F4BDC163A6D7CE3643CBF599B6B1FAC17F06E34E54A9B2FA8577AB7E55AE89`

The result is `ByteEqual=False`. This is direct evidence that the current ZIP
is not byte-reproducible in the tested independent directories.

Likely contributors to further investigation are ZIP entry timestamps,
NuGet restore metadata, source paths embedded by compiler/toolchain, and build
tool output, but no claim of the exact cause is made until entry-level
comparison is performed.

## Entry-level reproduction evidence

Two fixed-source package ZIPs were extracted independently:

- File list: 16 files in build A, 16 files in build B.
- Both ZIPs have identical entry order.
- Only 3 extracted files have different SHA-256 values:
  - `modules/PSReadLine/Microsoft.PowerShell.PSReadLine.dll`
  - `modules/PSReadLine/net6plus/Microsoft.PowerShell.PSReadLine.Polyfiller.dll`
  - `modules/PSReadLine/netstd/Microsoft.PowerShell.PSReadLine.Polyfiller.dll`
- No PDB files are present in the package.
- Main and polyfiller DLL assembly names/sizes are identical between builds.
- MVID values differ for all 3 DLLs.
- PE timestamp fields are identical in the three differing DLLs.
- ZIP entry timestamps differ for 9 entries, including 3 differing DLLs.
- Entry sizes and entry ordering match; compression metadata showed no
  additional differing order or size evidence.
- No absolute source/build path was established in the text/manifest comparison;
  only the ZIP/container timestamps and compiled MVID values are confirmed
  nondeterministic observations.

Conclusion: this is real DLL binary nondeterminism, not only a ZIP timestamp
container difference. The exact compiler inputs producing MVID differences remain
to be isolated, and the build is therefore not byte-reproducible.
