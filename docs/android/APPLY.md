# Apply the AirMesh v1.6.0 Android release (one click per file)

The server repo does **not** ship an APK. The APK is built by the Android client
repository `nozaqk/AirMesh`. This session can read that repo but cannot push to
it, so apply these six file edits in the web UI. Each link opens GitHub's editor
**pre-filled with the final content** — just click **Commit changes**.

> Tip: switch the commit target to a new branch (e.g. `release/airmesh-v1.6.0`)
> on the first link, so the PR opens after all six are committed to it.

| # | File | Edit link |
|---|---|---|
| 1 | `app/src/main/java/com/bitvoid/network/backend/BitVoidLocalDiscovery.kt` | [open](https://github.com/nozaqk/AirMesh/edit/main/app/src/main/java/com/bitvoid/network/backend/BitVoidLocalDiscovery.kt) |
| 2 | `app/src/main/java/com/bitvoid/network/backend/BitVoidBackendConnectionManager.kt` | [open](https://github.com/nozaqk/AirMesh/edit/main/app/src/main/java/com/bitvoid/network/backend/BitVoidBackendConnectionManager.kt) |
| 3 | `app/src/test/java/com/bitvoid/network/BitVoidBackendConnectionManagerTest.kt` | [open](https://github.com/nozaqk/AirMesh/edit/main/app/src/test/java/com/bitvoid/network/BitVoidBackendConnectionManagerTest.kt) |
| 4 | `app/build.gradle.kts` | [open](https://github.com/nozaqk/AirMesh/edit/main/app/build.gradle.kts) |
| 5 | `.github/workflows/release.yml` | [open](https://github.com/nozaqk/AirMesh/edit/main/.github/workflows/release.yml) |
| 6 | `README.md` | [open](https://github.com/nozaqk/AirMesh/edit/main/README.md) |

The exact final content for each file is in `docs/android/final/` in this repo,
and the same changes as a single commit are in
`docs/android/airmesh-v1.6.0-release.patch`.

**What changes**

- DNS-SD `_airmesh-server._tcp` / `airmesh-server.local` become primary, with the
  pre-rebrand `_bitvoid-server._tcp` / `bitvoid-server.local` kept as fallbacks
- `_http._tcp` compatibility scan accepts `AirMesh …` instance names
- Local-server allowlist trusts the AirMesh hostnames as well as the legacy ones
- Release artifacts publish as `AirMesh-<tag>.apk` instead of `BitVoid-<tag>.apk`
- `versionCode 9 → 10`, `versionName 1.5.1 → 1.6.0`

**Then build the one latest APK** (client repo → Actions → *Build and release APK*):

```bash
gh workflow run release.yml -R nozaqk/AirMesh -f tag=v1.6.0
```

To keep exactly one release, delete the stale one first:

```bash
gh release delete v1.5.1-fbb6a74 -R nozaqk/AirMesh --yes --cleanup-tag
```

`v1.5.1-fbb6a74` and a new `v1.6.0` would otherwise both exist. Its tag points at
the same commit as `main`, so the old tag must be removed before the code is
patched.

Result: release **AirMesh v1.6.0**, asset **AirMesh-v1.6.0.apk**.
