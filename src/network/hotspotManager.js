import { execFile } from "node:child_process";
import { promisify } from "node:util";
import { randomBytes } from "node:crypto";
import { existsSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const execFileAsync = promisify(execFile);

const MODULE_DIR = dirname(fileURLToPath(import.meta.url));
// The PowerShell helpers ship beside the packaged server; in a source checkout they live
// in packaging/windows/. Both are probed so the manager works in dev and after install.
export const WINDOWS_HELPER_CANDIDATES = [
  // Installed layout: <app>\server\src\network\hotspotManager.js -> <app>\packaging\windows
  join(MODULE_DIR, "..", "..", "..", "packaging", "windows", "start-hotspot.ps1"),
  // Source checkout: <repo>\src\network -> <repo>\packaging\windows
  join(MODULE_DIR, "..", "..", "packaging", "windows", "start-hotspot.ps1"),
  // Server-only npm install with the packaging folder copied in beside src/
  join(MODULE_DIR, "..", "..", "..", "..", "packaging", "windows", "start-hotspot.ps1"),
  // Last resort: beside the server entry point.
  join(MODULE_DIR, "..", "..", "..", "start-hotspot.ps1")
];

/** Reads the single JSON line the PowerShell helpers print, ignoring any banner noise. */
function parseHelperJson(stdout) {
  const text = String(stdout || "").trim();
  if (!text) return null;
  const lastLine = text.split(/\r?\n/).filter((l) => l.trim().startsWith("{")).pop();
  if (!lastLine) return null;
  try {
    return JSON.parse(lastLine);
  } catch {
    return null;
  }
}

async function defaultCommandRunner(command, args, timeoutMs = 8000) {
  try {
    const { stdout, stderr } = await execFileAsync(command, args, {
      timeout: timeoutMs,
      windowsHide: true
    });
    return { ok: true, code: 0, stdout: String(stdout || ""), stderr: String(stderr || "") };
  } catch (err) {
    return {
      ok: false,
      code: typeof err.code === "number" ? err.code : -1,
      stdout: String(err.stdout || ""),
      stderr: String(err.stderr || err.message || ""),
      notFound: err.code === "ENOENT"
    };
  }
}

export function generateHotspotPassphrase() {
  // 16 random bytes -> 22+ URL-safe high-entropy WPA2/WPA3 passphrase chars
  return randomBytes(16).toString("base64url");
}

/**
 * The AirMesh network ships with its own identity so an operator never has to invent one.
 * These are the values used when nothing else is configured: the hotspot broadcasts as
 * "AirMesh" with a known password the moment the server starts.
 *
 * Deliberately boring and stable: phones remember a network by SSID, so changing these
 * would strand every device that already joined.
 */
export const DEFAULT_HOTSPOT_SSID = "AirMesh";
export const DEFAULT_HOTSPOT_PASSPHRASE = "AIRMESH123@";

/** Every value the hotspot may be configured with, in one place. */
export const HOTSPOT_DEFAULTS = Object.freeze({
  ssid: DEFAULT_HOTSPOT_SSID,
  passphrase: DEFAULT_HOTSPOT_PASSPHRASE
});

export const HOTSPOT_PASSPHRASE_MIN = 8;
export const HOTSPOT_PASSPHRASE_MAX = 63;

/**
 * The single source of truth for "can this become a Wi-Fi password". WPA2/WPA3 allows
 * 8-63 printable ASCII characters; the dashboard uses the same limits so it can disable
 * Apply with the right reason instead of letting the user type something Windows refuses.
 */
export function checkHotspotPassphrase(passphrase) {
  if (typeof passphrase !== "string") {
    return { ok: false, reason: "Password must be text." };
  }
  if (/[\r\n\u0000]/.test(passphrase)) {
    return { ok: false, reason: "Password cannot contain line breaks." };
  }
  const bytes = Buffer.byteLength(passphrase, "utf8");
  if (bytes < HOTSPOT_PASSPHRASE_MIN) {
    return { ok: false, reason: `Password must be at least ${HOTSPOT_PASSPHRASE_MIN} characters.` };
  }
  if (bytes > HOTSPOT_PASSPHRASE_MAX) {
    return { ok: false, reason: `Password must be ${HOTSPOT_PASSPHRASE_MAX} characters or fewer.` };
  }
  // Non-ASCII would work on some drivers and fail on others; the dashboard promises it
  // works everywhere, so keep it to printable ASCII.
  if (!/^[\x20-\x7E]+$/.test(passphrase)) {
    return { ok: false, reason: "Use letters, numbers and standard symbols only." };
  }
  return { ok: true, reason: "" };
}

function validateSsid(ssid) {
  if (typeof ssid !== "string") return false;
  const trimmed = ssid.trim();
  const bytes = Buffer.byteLength(trimmed, "utf8");
  return bytes >= 1 && bytes <= 32 && !/[\r\n\u0000]/.test(trimmed);
}

function validatePassphrase(passphrase) {
  return checkHotspotPassphrase(passphrase).ok;
}

/**
 * Cross-platform OS-native Wi-Fi Hotspot Capability Detector & Controller.
 * - Never assumes hardware/driver/OS support.
 * - Never assumes root/Administrator privileges.
 * - Uses safe execFile (no shell interpolation) with platform-specific interfaces:
 *   - Linux: NetworkManager (`nmcli`) + `iw list` AP capability check
 *   - Windows: WinRT Mobile Hotspot / `netsh wlan show drivers`
 *   - macOS: honest unsupported programmatic API report + Internet Sharing guidance + LAN fallback
 */
export class HotspotManager {
  constructor({
    platform = process.platform,
    runCommand = defaultCommandRunner,
    auditService = null
  } = {}) {
    this.platform = platform;
    this.runCommand = runCommand;
    this.auditService = auditService;
    this.state = {
      active: false,
      ssid: null,
      passphrase: null,
      interfaceName: null,
      security: "WPA2/WPA3-PSK",
      startedAt: null,
      connectionName: null
    };
  }

  async detectCapability() {
    if (this.platform === "linux") {
      return this._detectLinux();
    }
    if (this.platform === "win32") {
      return this._detectWindows();
    }
    if (this.platform === "darwin") {
      return this._detectMacOS();
    }
    return {
      platform: this.platform,
      supported: false,
      adapter: "unsupported-os",
      wifiInterfaces: [],
      requiresElevation: false,
      reason: `Direct Wi-Fi hotspot hosting is not supported on platform "${this.platform}".`,
      instructions: [
        "Use Mode 2 (Existing Wi-Fi Router or Ethernet LAN) so Android devices reach AirMesh Server over the local network."
      ]
    };
  }

  async _detectLinux() {
    const nmCheck = await this.runCommand("nmcli", ["--version"]);
    if (!nmCheck.ok) {
      return {
        platform: "linux",
        supported: false,
        adapter: "linux-networkmanager",
        wifiInterfaces: [],
        requiresElevation: false,
        reason: "NetworkManager (nmcli) is not installed or unavailable on this Linux host.",
        instructions: [
          "Install and enable NetworkManager to use direct Wi-Fi hotspot mode on Linux.",
          "Alternatively, connect this computer and Android phones to an existing Wi-Fi router or Ethernet LAN (Mode 2)."
        ]
      };
    }

    const devRes = await this.runCommand("nmcli", ["-t", "-f", "DEVICE,TYPE,STATE", "device", "status"]);
    const wifiInterfaces = [];
    if (devRes.ok) {
      for (const line of devRes.stdout.split("\n")) {
        const [device, type, state] = line.trim().split(":");
        if (type === "wifi" && device) {
          wifiInterfaces.push({ name: device, state: state || "unknown" });
        }
      }
    }

    if (wifiInterfaces.length === 0) {
      return {
        platform: "linux",
        supported: false,
        adapter: "linux-networkmanager",
        wifiInterfaces: [],
        requiresElevation: false,
        reason: "No Wi-Fi network adapter was detected by NetworkManager on this machine.",
        instructions: [
          "Attach a Wi-Fi adapter that supports AP mode, or use Mode 2 (Ethernet / existing router LAN)."
        ]
      };
    }

    const iwRes = await this.runCommand("iw", ["list"]);
    const apModeConfirmed = iwRes.ok ? /^\s*\*\s+AP\b/m.test(iwRes.stdout) : null;
    if (apModeConfirmed === false) {
      return {
        platform: "linux",
        supported: false,
        adapter: "linux-networkmanager",
        wifiInterfaces,
        apModeConfirmed: false,
        requiresElevation: false,
        reason: "The installed Wi-Fi adapter driver does not report AP (Access Point) mode support.",
        instructions: [
          "Use an external AP-capable Wi-Fi adapter or run AirMesh Server in Mode 2 (Existing Wi-Fi Router / Ethernet LAN)."
        ]
      };
    }

    return {
      platform: "linux",
      supported: true,
      adapter: "linux-networkmanager",
      wifiInterfaces,
      apModeConfirmed: apModeConfirmed === true ? true : "unverified-iw-unavailable",
      requiresElevation: false,
      permissionNote:
        "Starting a hotspot requires Polkit permission `org.freedesktop.NetworkManager.network-control` (or administrator authorization when prompted).",
      instructions: [
        "Select a Wi-Fi interface, choose an SSID and WPA2/WPA3 passphrase, and activate Hotspot mode from the Desktop Dashboard."
      ]
    };
  }

  async _detectWindows() {
    // Capability must be read from the *adapter* profile, never from
    // GetInternetConnectionProfile(): that call returns $null on an offline PC, which made
    // a perfectly capable Wi-Fi card report "Unavailable" and disabled the Start button.
    // AirMesh's whole point is working with no Internet, so this is the normal case.
    const psScript = [
      "$ErrorActionPreference='SilentlyContinue'",
      "Add-Type -AssemblyName System.Runtime.WindowsRuntime | Out-Null",
      "[Windows.Networking.Connectivity.NetworkInformation,Windows.Networking.Connectivity,ContentType=WindowsRuntime] | Out-Null",
      "[Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager,Windows.Networking.NetworkOperators,ContentType=WindowsRuntime] | Out-Null",
      "$best=$null",
      "foreach ($p in [Windows.Networking.Connectivity.NetworkInformation]::GetConnectionProfiles()) {",
      "  $a=@($p.NetworkAdapter)",
      "  foreach ($n in $a) {",
      "    if ($null -eq $n) { continue }",
      "    if ($n.IanaInterfaceType -ne 71) { continue }",
      "    $c=[Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager]::GetTetheringCapabilityFromConnectionProfile($p)",
      "    if ($null -ne $c) { Write-Output ('CAPABILITY=' + $c.ToString()) }",
      "    $m=[Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager]::CreateFromConnectionProfile($p)",
      "    if ($null -ne $m) { Write-Output ('STATE=' + $m.TetheringOperationalState.ToString()) }",
      "    break",
      "  }",
      "  if ($c -ne $null) { break }",
      "}",
      // Fall back to the no-argument capability probe available on Windows 10 2004+.
      "if ($null -eq $c) {",
      "  $c2=[Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager]::GetTetheringCapabilityFromConnectionProfile([Windows.Networking.Connectivity.NetworkInformation]::GetInternetConnectionProfile())",
      "  if ($null -ne $c2) { Write-Output ('CAPABILITY=' + $c2.ToString()) }",
      "}"
    ].join("; ");

    const winrt = await this.runCommand("powershell.exe", [
      "-NoProfile",
      "-NonInteractive",
      "-Command",
      psScript
    ]);

    const netsh = await this.runCommand("netsh", ["wlan", "show", "drivers"]);
    const hasWifiDriver = netsh.ok && /Interface name\s*:/i.test(netsh.stdout);
    const hostedSupported = netsh.ok && /Hosted network supported\s*:\s*Yes/i.test(netsh.stdout);

    const out = winrt.stdout || "";
    const capabilityMatch = out.match(/CAPABILITY=([A-Za-z]+)/);
    const stateMatch = out.match(/STATE=([A-Za-z]+)/);
    const winrtText = capabilityMatch ? capabilityMatch[1] : "";
    const operationalState = stateMatch ? stateMatch[1] : "Unknown";

    if (!hasWifiDriver) {
      return {
        platform: "win32",
        supported: false,
        adapter: "windows-winrt-tethering",
        adapterName: null,
        wifiInterfaces: [],
        requiresElevation: true,
        hotspotState: operationalState,
        reason: "No Wi-Fi adapter was detected on this PC.",
        instructions: [
          "Plug in a Wi-Fi adapter, or use Mode 2 (router or Ethernet LAN) to reach this Server."
        ]
      };
    }

    // "Enabled" is the documented ready value; "Allowed" appears on some builds where the
    // adapter can host but a per-user toggle is politely permissive.
    const capable = winrtText === "Enabled" || winrtText === "Allowed";
    const blockedByPolicy = winrtText === "DisabledByPolicy";

    return {
      platform: "win32",
      // A Wi-Fi driver that advertises hosted-network support can host even when the WinRT
      // probe is inconclusive, so either signal is enough. The start path reports the real
      // outcome; refusing to try is worse than a clear error message.
      supported: capable || (!winrt.ok && hostedSupported),
      adapter: "windows-winrt-tethering",
      adapterName: "Wi-Fi",
      wifiInterfaces: [{ name: "Wi-Fi", state: "available" }],
      winrtCapability: winrtText || "Unavailable",
      hostedNetworkLegacySupported: hostedSupported,
      requiresElevation: true,
      hotspotState: operationalState,
      active: operationalState === "On",
      // AirMesh starts the hotspot itself through WinRT; the operator never has to enable
      // Windows Mobile Hotspot or turn on the PC hotspot first.
      autoStart: true,
      permissionNote: capable
        ? "Windows will ask once for elevation the first time AirMesh starts the hotspot."
        : undefined,
      reason: blockedByPolicy
        ? "Mobile hotspot is disabled by group policy on this PC."
        : capable
          ? undefined
          : "The Wi-Fi adapter did not report Mobile Hotspot capability.",
      instructions: [
        "Press Start hotspot: AirMesh turns the Wi-Fi access point on through Windows tethering. No Windows Settings step is needed.",
        "If a UAC prompt appears, approve it once so AirMesh can configure the adapter."
      ]
    };
  }

  async _detectMacOS() {
    return {
      platform: "darwin",
      supported: false,
      adapter: "macos-system-settings-only",
      wifiInterfaces: [],
      requiresElevation: false,
      reason:
        "macOS does not provide a supported, unprivileged programmatic API for third-party apps to create an encrypted WPA2/WPA3 Wi-Fi access point directly.",
      instructions: [
        "Option A (Recommended): Connect the Mac and Android phones to an existing Wi-Fi router or Ethernet LAN (Mode 2).",
        "Option B (macOS Internet Sharing): Open System Settings -> General -> Sharing -> Internet Sharing, share from Ethernet to Wi-Fi with WPA2/WPA3 enabled, then connect Android to the Mac's local IP on port 8787."
      ]
    };
  }

  async startHotspot({
    ssid = DEFAULT_HOTSPOT_SSID,
    passphrase = DEFAULT_HOTSPOT_PASSPHRASE,
    interfaceName = null,
    actorId = "admin"
  } = {}) {
    const capability = await this.detectCapability();
    if (!capability.supported) {
      const err = new Error(capability.reason || "Wi-Fi hotspot mode is not supported on this host.");
      err.code = "hotspot_unsupported";
      err.capability = capability;
      throw err;
    }

    if (!validateSsid(ssid)) {
      throw new Error("Hotspot SSID must be 1-32 UTF-8 bytes without control characters.");
    }
    // No silent randomness: the network either carries the operator's password or the one
    // AirMesh ships with. A generated password used to appear only in a notice, so the
    // operator could not rejoin the network after dismissing it.
    const finalPassphrase =
      typeof passphrase === "string" && passphrase.length > 0 ? passphrase : DEFAULT_HOTSPOT_PASSPHRASE;
    const passCheck = checkHotspotPassphrase(finalPassphrase);
    if (!passCheck.ok) {
      // A password the helper generates is always valid; this only fires for operator input.
      throw new Error(passCheck.reason || "Hotspot password is not valid.");
    }

    if (this.platform === "linux") {
      const targetIf = interfaceName || capability.wifiInterfaces[0]?.name;
      if (!targetIf || !/^[a-zA-Z0-9._-]{1,32}$/.test(targetIf)) {
        throw new Error("Invalid Wi-Fi interface name.");
      }

      const conName = "airmesh-hotspot";
      // Remove any previous airmesh-hotspot profile cleanly before activating.
      await this.runCommand("nmcli", ["connection", "delete", conName]);

      const res = await this.runCommand("nmcli", [
        "device",
        "wifi",
        "hotspot",
        "ifname",
        targetIf,
        "con-name",
        conName,
        "ssid",
        ssid.trim(),
        "password",
        finalPassphrase
      ]);

      if (!res.ok) {
        const denied = /not authorized|permission|privilege|polkit/i.test(res.stderr);
        const err = new Error(
          denied
            ? `Insufficient permissions to start Wi-Fi hotspot on ${targetIf}. Grant NetworkManager network-control permission or run in LAN mode.`
            : `Failed to start Linux Wi-Fi hotspot on ${targetIf}: ${res.stderr.trim() || "unknown error"}`
        );
        err.code = denied ? "hotspot_permission_denied" : "hotspot_start_failed";
        throw err;
      }

      this.state = {
        active: true,
        ssid: ssid.trim(),
        // Kept so the dashboard can always show how to join; cleared when the hotspot
        // stops, which is exactly the lifetime the credential is valid for.
        passphrase: finalPassphrase,
        interfaceName: targetIf,
        security: "WPA2/WPA3-PSK",
        startedAt: new Date().toISOString(),
        connectionName: conName
      };

      if (this.auditService) {
        this.auditService.record({
          actorType: "admin",
          actorId,
          action: "network.hotspot.start",
          targetType: "interface",
          targetId: targetIf,
          outcome: "success",
          details: { ssid: this.state.ssid, security: this.state.security }
        });
      }

      return {
        ...this.state,
        // Returned once to the local Desktop Dashboard administrator so they can display/QR it.
        passphrase: finalPassphrase
      };
    }

    if (this.platform === "win32") {
      const started = await this._startWindows(ssid.trim(), finalPassphrase);
      return {
        ...started,
        // Returned once to the local Desktop Dashboard administrator so they can display/QR it.
        passphrase: finalPassphrase
      };
    }

    throw new Error("Hotspot activation is not available on this platform.");
  }

  /**
   * Turns the Windows Wi-Fi access point on through the WinRT tethering API, driven by a
   * PowerShell helper. This is the same subsystem Windows Settings -> Mobile hotspot uses;
   * doing it here is what lets AirMesh run like a Wi-Fi sharing app with no manual step.
   */
  async _startWindows(ssid, passphrase) {
    const helper = WINDOWS_HELPER_CANDIDATES.find((candidate) => existsSync(candidate));
    if (!helper) {
      const err = new Error(
        "The AirMesh hotspot helper (start-hotspot.ps1) is missing from this installation. Reinstall AirMesh Server."
      );
      err.code = "hotspot_helper_missing";
      throw err;
    }

    const args = [
      "-NoProfile",
      "-NonInteractive",
      "-ExecutionPolicy",
      "Bypass",
      "-File",
      helper,
      "-Ssid",
      ssid,
      "-Json"
    ];
    if (passphrase) args.push("-Passphrase", passphrase);

    // Starting a hosted network can take a few seconds while Windows programs the adapter.
    const res = await this.runCommand("powershell.exe", args, 45000);
    const payload = parseHelperJson(res.stdout);

    if (!res.ok || !payload || payload.ok !== true) {
      const raw = (payload && payload.error) || res.stderr || res.stdout || "";
      const denied = /access is denied|0x80070005|elevation|administrator/i.test(raw);
      const err = new Error(
        denied
          ? "Windows denied the hotspot request. Approve the administrator prompt, then press Start hotspot again."
          : `Windows could not start the hotspot: ${String(raw).trim() || "unknown error"}`
      );
      err.code = denied ? "hotspot_permission_denied" : "hotspot_start_failed";
      throw err;
    }

    this.state = {
      active: true,
      ssid,
      passphrase,
      interfaceName: "Wi-Fi",
      security: "WPA2/WPA3-PSK",
      startedAt: new Date().toISOString(),
      connectionName: "airmesh-hotspot"
    };

    // Broadcasting is not the same as being joinable. A phone that authenticates and then sits
    // on "Obtaining IP address" cannot reach the server at all, so the two most common causes
    // on Windows are checked right away and reported while the operator is still looking at
    // the screen.
    this.state.joinProblem = await this._diagnoseWindowsJoin();

    if (this.auditService) {
      this.auditService.record({
        actorType: "admin",
        actorId: "admin",
        action: "network.hotspot.start",
        targetType: "interface",
        targetId: "Wi-Fi",
        outcome: "success",
        details: {
          ssid: this.state.ssid,
          security: this.state.security,
          joinable: this.state.joinProblem === null
        }
      });
    }

    return this.state;
  }

  /**
   * Explains why a phone cannot obtain an address, or returns null when nothing is wrong.
   *
   * Deliberately best-effort: a diagnostic that throws must never make a working hotspot look
   * broken, so every failure here degrades to "unknown" instead of propagating.
   */
  async _diagnoseWindowsJoin() {
    const helper = WINDOWS_HELPER_CANDIDATES
      .map((candidate) => candidate.replace("start-hotspot.ps1", "diagnose-hotspot.ps1"))
      .find((candidate) => existsSync(candidate));
    if (!helper) return null;

    try {
      const res = await this.runCommand(
        "powershell.exe",
        ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", helper, "-Json"],
        25000
      );
      const payload = parseHelperJson(res.stdout);
      if (!payload) return null;
      const problems = Array.isArray(payload.failures) ? payload.failures.filter(Boolean) : [];
      if (problems.length === 0) return null;
      return { reasons: problems, notes: Array.isArray(payload.notes) ? payload.notes : [] };
    } catch {
      return null;
    }
  }

  /**
   * Change the network name and/or password while the hotspot is on. This is the feature
   * that makes the hotspot feel like the operator's own: nothing has to be stopped, and
   * connected devices simply reconnect with the new password.
   *
   * Linux re-creates the NetworkManager profile with the new values. Windows re-applies
   * the access point configuration and restarts tethering, because WinRT has no way to
   * mutate a live AP.
   */
  async updateCredentials({ ssid = null, passphrase = null, actorId = "admin" } = {}) {
    if (!this.state.active) {
      const err = new Error("Start the hotspot before changing its details.");
      err.code = "hotspot_not_active";
      throw err;
    }

    const nextSsid = ssid && String(ssid).trim().length > 0 ? String(ssid).trim() : this.state.ssid;
    if (!validateSsid(nextSsid)) {
      const err = new Error("Network name must be 1-32 characters with no line breaks.");
      err.code = "hotspot_invalid_ssid";
      throw err;
    }

    let nextPass = this.state.passphrase;
    if (typeof passphrase === "string" && passphrase.length > 0) {
      const check = checkHotspotPassphrase(passphrase);
      if (!check.ok) {
        const err = new Error(check.reason);
        err.code = "hotspot_invalid_passphrase";
        throw err;
      }
      nextPass = passphrase;
    }

    const unchanged = nextSsid === this.state.ssid && nextPass === this.state.passphrase;
    if (unchanged) {
      return { ...this.state, changed: false };
    }

    if (this.platform === "linux" && this.state.interfaceName) {
      // Reuse the start path: nmcli replaces the profile atomically, so there is no
      // window where the hotspot is down without one being configured.
      const previous = { ...this.state };
      this.state = { ...this.state, active: false };
      try {
        await this.startHotspot({
          ssid: nextSsid,
          passphrase: nextPass,
          interfaceName: previous.interfaceName,
          actorId
        });
      } catch (err) {
        this.state = previous;
        throw err;
      }
    } else if (this.platform === "win32") {
      const previous = { ...this.state };
      try {
        await this._startWindows(nextSsid, nextPass);
      } catch (err) {
        this.state = previous;
        throw err;
      }
    } else {
      const err = new Error("Changing hotspot details is not supported on this platform.");
      err.code = "hotspot_unsupported";
      throw err;
    }

    this.state = {
      ...this.state,
      ssid: nextSsid,
      passphrase: nextPass,
      active: true
    };

    if (this.auditService) {
      this.auditService.record({
        actorType: "admin",
        actorId,
        action: "network.hotspot.updateCredentials",
        targetType: "interface",
        targetId: this.state.interfaceName,
        outcome: "success",
        details: { ssid: this.state.ssid }
      });
    }

    return { ...this.state, changed: true };
  }

  async stopHotspot({ actorId = "admin" } = {}) {
    if (!this.state.active) {
      return { stopped: true, wasActive: false };
    }

    if (this.platform === "linux" && this.state.connectionName) {
      await this.runCommand("nmcli", ["connection", "down", this.state.connectionName]);
    }

    if (this.platform === "win32") {
      // Best effort: the AP may already be off (reboot, or the operator used Windows
      // Settings), and that is not an error the caller needs to see.
      const stopHelper = WINDOWS_HELPER_CANDIDATES
        .map((c) => c.replace("start-hotspot.ps1", "stop-hotspot.ps1"))
        .find((candidate) => existsSync(candidate));
      if (stopHelper) {
        await this.runCommand("powershell.exe", [
          "-NoProfile",
          "-NonInteractive",
          "-ExecutionPolicy",
          "Bypass",
          "-File",
          stopHelper,
          "-Json"
        ], 30000);
      }
    }

    const prevIf = this.state.interfaceName;
    this.state = {
      active: false,
      ssid: null,
      // Dropped with the hotspot: the credential is only valid while it broadcasts.
      passphrase: null,
      interfaceName: null,
      security: "WPA2/WPA3-PSK",
      startedAt: null,
      connectionName: null
    };

    if (this.auditService) {
      this.auditService.record({
        actorType: "admin",
        actorId,
        action: "network.hotspot.stop",
        targetType: "interface",
        targetId: prevIf,
        outcome: "success"
      });
    }

    return { stopped: true, wasActive: true };
  }

  /**
   * Broadcasts as soon as the server is running, using whatever the operator configured or
   * the built-in AirMesh network when nothing was configured.
   *
   * Silently does nothing when the host cannot host a hotspot or when one is already on.
   * A failure is returned rather than thrown: the server must finish starting even when the
   * Wi-Fi adapter cannot broadcast, or a missing adapter would take the whole server down.
   */
  async autoStart({ ssid = DEFAULT_HOTSPOT_SSID, passphrase = DEFAULT_HOTSPOT_PASSPHRASE } = {}) {
    if (this.state.active) {
      return { started: false, reason: "already-active", status: this.getStatus() };
    }

    let capability;
    try {
      capability = await this.detectCapability();
    } catch (err) {
      return { started: false, reason: "capability-check-failed", error: err.message };
    }
    if (!capability.supported) {
      return {
        started: false,
        reason: "unsupported",
        error: capability.reason || "Wi-Fi hotspot mode is not supported on this host."
      };
    }

    try {
      await this.startHotspot({
        ssid: ssid || DEFAULT_HOTSPOT_SSID,
        passphrase: passphrase || DEFAULT_HOTSPOT_PASSPHRASE,
        actorId: "system"
      });
      return { started: true, status: this.getStatus() };
    } catch (err) {
      return { started: false, reason: "start-failed", error: err.message, code: err.code || null };
    }
  }

  getStatus() {
    return { ...this.state };
  }
}
