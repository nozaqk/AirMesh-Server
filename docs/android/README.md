# Android client release — AirMesh v1.6.0

This directory carries the AirMesh Android client change that accompanies the
Server rebrand (Server v1.2.0, merged in `nozaqk/AirMesh-Server` PR #49).

## Why the patch exists instead of a PR

The client changes were written and committed on a local branch of
`nozaqk/AirMesh`, but the GitHub token available to this session is read-only
there (`git push` → `403`, PR creation → `Resource not accessible by
integration`). The commit is therefore shipped as `airmesh-v1.6.0-release.patch`
so it can be reviewed and applied with full write access.

## What it changes

| Area | Change |
|---|---|
| DNS-SD type | `_airmesh-server._tcp` (primary), `_bitvoid-server._tcp` kept as fallback, `_http._tcp` compatibility |
| Hostnames | `airmesh-server.local` primary; `bitvoid-server.local` legacy fallback |
| Instance-name matching | `_http._tcp` scan accepts `AirMesh …` names (the Server advertises `AirMesh Local Server`) |
| Health probe | accepts `service` values containing `airmesh` or `bitvoid` |
| Allowlist | trusts `airmesh-server.local` and `airmesh.local`; legacy hostnames retained |
| Release naming | `AirMesh-<tag>.apk`, release title `AirMesh <tag>` |
| Version | `versionCode 9 → 10`, `versionName 1.5.1 → 1.6.0` |
| Tests / docs | unit tests assert the AirMesh hostnames; README documents discovery |

Discovery trust is unchanged: every resolved endpoint is still verified through
`/api/v1/health` and the Server identity probe before use.

## Apply it

```bash
git clone https://github.com/nozaqk/AirMesh.git
cd AirMesh
git checkout -b release/airmesh-v1.6.0-discovery
git am /path/to/airmesh-v1.6.0-release.patch
git push origin release/airmesh-v1.6.0-discovery
# then open a PR into main
```

## Build the release APK (one latest build)

CI in the client repo runs the unit tests and assembles the debug APK for every
push and PR; the release job runs on a `v*` tag or manual dispatch. After the
patch is on `main`:

```bash
gh workflow run release.yml -R nozaqk/AirMesh -f tag=v1.6.0
```

This publishes the single latest release:

- Release: **AirMesh v1.6.0**
- Asset: **AirMesh-v1.6.0.apk**

Existing installed copies upgrade in place because `versionCode` increased from
9 to 10. The APK is debug-signed by CI (there is no release keystore checked
in), which is why earlier AirMesh releases were also `debug` builds.

## Verification performed on the patch

- Kotlin brace/paren balance verified on both edited files
- No duplicate constant declarations (the pre-existing `LEGACY_LOCAL_URL`
  SharedPreferences key was left untouched, `PC_MDNS_HOST` is still singular)
- Unit tests updated to cover the new hostnames and the `airmesh.example.com`
  rejection case
- `release.yml` contains no remaining `BitVoid` naming and references the
  `AirMesh-<tag>.apk` asset consistently

The Gradle build itself was **not** executed here: this sandbox has no JDK or
Android SDK and cannot download them. The client repo's CI will build and test
it once the patch lands.
