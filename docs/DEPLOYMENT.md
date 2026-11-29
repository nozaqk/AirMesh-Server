# AirMesh Server Deployment Guide

AirMesh Server uses **one unified Server core** for both **self-hosted** (local computer/laptop/dedicated machine) and **centrally hosted** (campus server, VPS, or private cloud VM) deployments. Administration in both modes happens through the native **Qt 6 Desktop Dashboard** (or local **airmesh-admin** CLI) — never through a browser admin website or the Android app.

No ESP-12E, ESP8266, ESP32, or separate microcontroller gateway is required.

---

## 1. Self-Hosted Deployment

1. Install the platform package for your OS (Windows EXE installer, Linux DEB/RPM/AppImage, or macOS DMG) or run from source with Node.js 22+.
2. Set AIRMESH_DEPLOYMENT_MODE=self-hosted and AIRMESH_NETWORK_MODE=lan (or hotspot where hardware supports it).
3. On first startup, the Server creates the built-in Server Administrator **AirMesh.Bit** with the default password **Airmesh123**. No enrollment file or command is needed.
4. Launch the **AirMesh Server Dashboard** and sign in as **AirMesh.Bit** / **Airmesh123**. The dashboard then requires you to set a new password (minimum 12 characters) before anything else opens. Change the default on every server you deploy.

### Linux desktop administration permissions

The DEB package runs the Server as the dedicated `airmesh` service user and exposes its local administration socket only to the separate `airmesh-admin` group. The package adds the invoking terminal user to that group when the package manager provides `SUDO_USER`. If the package was installed by a graphical package manager, add your login user manually:

```bash
sudo usermod -aG airmesh-admin "$USER"
```

Log out and back in after changing group membership. The group can access the local IPC socket, but it cannot read the SQLite database or the Server environment file/token secret.

### Windows service installation

The Windows installer bundles the pinned Node.js runtime, the native desktop dashboard, and the WinSW service wrapper. The installer registers **AirMesh Server** as an automatic Windows service and starts it. The native dashboard requests Administrator elevation through UAC because it manages a LocalSystem service and reads the protected first-run enrollment file. The service reads its protected configuration from %ProgramData%\AirMeshServer\server.env; the SQLite database, media, logs, and backups remain in the same persistent data directory across upgrades and uninstall.

The Windows installer only opens TCP port 8787 for the **Private** firewall profile. It does not add a Public-profile firewall exception. The service wrapper and service definition are installed beside the bundled runtime.

---

## 2. Centrally Hosted Deployment

1. Provision a Linux/Windows/macOS host with persistent storage and private VPN connectivity (e.g. WireGuard).
2. Configure the environment file for the operating system:
   ```env
   AIRMESH_DEPLOYMENT_MODE=centrally-hosted
   AIRMESH_NETWORK_MODE=vpn
   AIRMESH_MDNS_ENABLED=false
   AIRMESH_TLS_CERT=/etc/airmesh-server/certs/server.crt
   AIRMESH_TLS_KEY=/etc/airmesh-server/certs/server.key
   ```
3. Bind to the VPN interface IP or restrict host firewall rules strictly to the VPN subnet. **Never** expose unencrypted port 8787, the SQLite database, or the local IPC administration socket to the public Internet.
4. Administer via the local Desktop Dashboard or over SSH using airmesh-admin (talking to the protected Unix domain socket; packaged Linux installs grant only the airmesh-admin group access).

### macOS service installation

After dragging **AirMesh Server.app** into `/Applications`, run **Install AirMesh Server.command** from the DMG. It registers a per-user LaunchAgent, creates a unique token secret on first start, and launches the background Server when that user is logged in. The first-run enrollment code is stored in the protected `~/Library/Application Support/AirMeshServer` data directory.

To remove only the LaunchAgent, run **Uninstall AirMesh Server Service.command** from the DMG. This does not delete the app or any database, media, logs, backups, or configuration. The Server service runs in the signed-in user's session; it is not a system-wide daemon.

## 3. OS Background Service Managers

| Platform | Service Manager | Unit / Helper | Default OS Data Directory |
|---|---|---|---|
| Windows | Windows Service (AirMeshServer) | packaging/windows/install-service.ps1 + WinSW | %ProgramData%\AirMeshServer |
| Linux | systemd (airmesh-server.service) | packaging/linux/airmesh-server.service | /var/lib/airmesh-server |
| macOS | launchd (com.airmesh.server) | packaging/macos/com.airmesh.server.plist | ~/Library/Application Support/AirMeshServer |

Upgrades and uninstalls preserve the data directory intentionally.

### 3.1 Upgrading from the pre-rebrand (BitVoid) naming

Version 1.3.0 renames every user-facing and operational BitVoid identifier to AirMesh. Environment variables, service names, package names, data directories, JWT `iss`/`aud` values, mDNS service types, IPC endpoints, and log filenames all changed. Existing installations therefore need a one-time migration:

| Item | Pre-rebrand | AirMesh |
|---|---|---|
| Environment variable prefix | `BITVOID_*` | `AIRMESH_*` |
| Windows service | `BitVoidServer` | `AirMeshServer` |
| Linux systemd unit | `bitvoid-server.service` | `airmesh-server.service` |
| Linux service user/group | `bitvoid` / `bitvoid-admin` | `airmesh` / `airmesh-admin` |
| macOS LaunchAgent | `com.bitvoid.server` | `com.airmesh.server` |
| OS data directory | `.../BitVoidServer` or `/var/lib/bitvoid-server` | `.../AirMeshServer` or `/var/lib/airmesh-server` |
| Log file | `bitvoid-server.log` | `airmesh-server.log` |
| mDNS service type | `_bitvoid-server._tcp` | `_airmesh-server._tcp` |

To migrate:

1. Stop and uninstall the old service; the installers remove the legacy Windows directory (`BitVoid Server`) and macOS LaunchAgent automatically when they are still present.
2. Rename the data directory and the `*.sqlite` database file, then rename the `BITVOID_*` keys in `server.env`/`.env` to `AIRMESH_*`. Keep the same `AIRMESH_TOKEN_SECRET` value so existing sessions and encrypted configuration continue to work.
3. Reinstall the package. Encrypted backups written under the old name still verify and restore, and Android clients must be updated to the `_airmesh-server._tcp` discovery type.

### 3.2 First-run password change is rejected ("Administrator authentication is required.") on 1.3.0

Builds of the Desktop app shipped with **1.3.0** could not complete the mandatory first-run password change. Every attempt, with any password, failed with **"Administrator authentication is required."**

This was a client bug, not a password or permissions problem: the Desktop app attached the administrator credential *inside* the request parameters, while the local IPC server only read it from the request envelope. Authentication is checked before the form's contents, so the reset could never succeed.

**Fix:** install **1.3.1** or later — it needs no other change. The server now accepts the credential in either position, and the Desktop app sends it where the IPC server reads it.

The 1.3.0 Dashboard cannot be worked around from inside the app; there is no CLI password command in that build either. No data is lost by upgrading: the existing database, enrollment state, and API settings are reused, so the first-run dialog simply completes once the password is accepted.


### 3.3 Windows installer reports "service configuration failed" (1.3.1)

Builds of **1.3.1** could not install on Windows at all: setup aborted with **"AirMesh Server service configuration failed"** and the service stayed stopped.

Two causes, both fixed in **1.3.2**:

1. **Permissions were stripped from a file the service still held open.** During an upgrade the data-directory hardening removed inherited permissions and then failed to add the replacement grant on the service's own log file, leaving it accessible to nobody — including the service account. The service wrapper aborted (`WIN32_EXIT_CODE 1064`) and every log needed to diagnose it became access-denied.
2. **The failure was invisible.** PowerShell ran hidden and its output was discarded, so the reported error pointed at a log file that was never written.

Upgrade to **1.3.3** or later. 1.3.2 fixed the ordering but could not repair a machine that 1.3.1 had already damaged: files with a DACL that grants nobody access cannot be repaired by granting, because opening the file to change its permissions is itself denied. 1.3.3 takes ownership first (`/setowner`), then resets and rewrites the DACL, which works even on a zero-access file.

If setup still fails, this sequence — run from an **administrator** Command Prompt — is exactly what the installer does:

```bat
sc stop AirMeshServer
sc delete AirMeshServer
takeown /F "%ProgramData%\AirMeshServer" /R /D Y
icacls "%ProgramData%\AirMeshServer" /reset /T /C /Q
icacls "%ProgramData%\AirMeshServer" /grant "*S-1-5-18:(OI)(CI)(F)" "*S-1-5-32-544:(OI)(CI)(F)" /T /C /Q
```

Only permissions change; the database and configuration in that folder are preserved.

If an install of 1.3.0 or 1.3.1 has left a half-registered service behind, 1.3.2's dashboard **Start Service** button repairs it. If Windows reports the service as *marked for deletion*, restart the computer and run setup again.

Diagnostics from any service step are written to `%ProgramData%\AirMeshServer\service-logs\install-service.log` and can be read from the dashboard with **Read Disk Logs**.



## 4. Firewall Guidance

- **Windows:** Allow TCP port 8787 only on the Private profile.
- **Linux (UFW — restrict to trusted LAN or VPN subnet):**
  ```bash
  sudo ufw allow from 192.168.1.0/24 to any port 8787 proto tcp
  ```
- **macOS:** Allow incoming connections for the AirMesh Server runtime only on trusted private networks.

## 5. Consistent Online Backups & Verified Restoration

AirMesh Server uses SQLite's online backup API (db.backup()) so consistent snapshots work safely while the Server is live in WAL mode.

```bash
AIRMESH_BACKUP_PASSPHRASE="your-strong-passphrase" npm run backup -- create
AIRMESH_BACKUP_PASSPHRASE="your-strong-passphrase" npm run backup -- verify <backupId>
AIRMESH_BACKUP_PASSPHRASE="your-strong-passphrase" npm run backup -- restore <backupId> /path/to/airmesh.sqlite /path/to/media
```

Always store encrypted backup files and backup passphrases separately and keep both private.
