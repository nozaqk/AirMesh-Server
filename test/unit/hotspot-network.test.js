import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { execFileSync } from "node:child_process";
import { classifyIpv4, classifyIpv6, inspectNetworkInterfaces } from "../../src/network/interfaceMonitor.js";
import { HotspotManager } from "../../src/network/hotspotManager.js";
import { VpnProfileManager } from "../../src/network/vpnProfileManager.js";
import { loadTlsContext } from "../../src/network/tlsManager.js";
import { UpdateService, compareSemver } from "../../src/services/updateService.js";
import { openDatabase } from "../../src/db/database.js";
import { runMigrations } from "../../src/db/migrator.js";
import { MIGRATIONS } from "../../src/db/migrations/index.js";
import { sha256Hex } from "../../src/security/crypto.js";

test("Network interface monitor classifies LAN, VPN overlay, loopback, and public exposure warnings", () => {
  assert.equal(classifyIpv4("192.168.1.25"), "private-lan");
  assert.equal(classifyIpv4("10.8.0.1"), "private-lan");
  assert.equal(classifyIpv4("100.101.102.103"), "vpn-cgnat");
  assert.equal(classifyIpv4("127.0.0.1"), "loopback");
  assert.equal(classifyIpv4("203.0.113.10"), "public");
  assert.equal(classifyIpv6("fd12:3456::1"), "private-ula");

  const inspected = inspectNetworkInterfaces({
    port: 8787,
    tlsEnabled: true,
    hostBind: "0.0.0.0",
    rawInterfaces: {
      lo: [{ address: "127.0.0.1", family: "IPv4", internal: true }],
      wlan0: [{ address: "192.168.1.42", family: "IPv4", internal: false }],
      wg0: [{ address: "10.66.66.1", family: "IPv4", internal: false }],
      eth0: [{ address: "203.0.113.5", family: "IPv4", internal: false }]
    }
  });

  assert.equal(inspected.recommendedLanUrls.length, 1);
  assert.equal(inspected.recommendedLanUrls[0].url, "https://192.168.1.42:8787");
  assert.equal(inspected.recommendedVpnUrls.length, 1);
  assert.equal(inspected.recommendedVpnUrls[0].url, "https://10.66.66.1:8787");
  assert.ok(inspected.publicExposureWarning.includes("203.0.113.5"));
});

test("HotspotManager accurately detects Linux, Windows, and macOS capabilities without faking support", async () => {
  // 1. Linux capable adapter + successful start/stop
  const linuxCapable = new HotspotManager({
    platform: "linux",
    runCommand: async (cmd, args) => {
      if (cmd === "nmcli" && args[0] === "--version") return { ok: true, stdout: "nmcli tool, version 1.44.0" };
      if (cmd === "nmcli" && args.includes("status")) return { ok: true, stdout: "wlan0:wifi:disconnected\neth0:ethernet:connected\n" };
      if (cmd === "iw") return { ok: true, stdout: "\tSupported interface modes:\n\t\t * managed\n\t\t * AP\n" };
      if (cmd === "nmcli" && args[0] === "connection") return { ok: true, stdout: "" };
      if (cmd === "nmcli" && args[2] === "hotspot") return { ok: true, stdout: "Device 'wlan0' successfully activated" };
      return { ok: false, stderr: "unexpected" };
    }
  });

  const cap1 = await linuxCapable.detectCapability();
  assert.equal(cap1.supported, true);
  assert.equal(cap1.apModeConfirmed, true);

  const started = await linuxCapable.startHotspot({ ssid: "AirMesh-Lab" });
  assert.equal(started.active, true);
  assert.equal(started.interfaceName, "wlan0");
  // No password supplied: the built-in AirMesh password is used, never a random one.
  assert.equal(started.passphrase, "AIRMESH123@");

  const stopped = await linuxCapable.stopHotspot();
  assert.equal(stopped.stopped, true);
  assert.equal(linuxCapable.getStatus().active, false);

  // 2. Linux driver without AP support -> must report supported=false
  const linuxNoAp = new HotspotManager({
    platform: "linux",
    runCommand: async (cmd, args) => {
      if (cmd === "nmcli" && args[0] === "--version") return { ok: true, stdout: "nmcli 1.44" };
      if (cmd === "nmcli" && args.includes("status")) return { ok: true, stdout: "wlan0:wifi:disconnected\n" };
      if (cmd === "iw") return { ok: true, stdout: "\tSupported interface modes:\n\t\t * managed\n" };
      return { ok: false, stderr: "" };
    }
  });
  const capNoAp = await linuxNoAp.detectCapability();
  assert.equal(capNoAp.supported, false);
  assert.match(capNoAp.reason, /AP/i);

  // 3. Windows WinRT Enabled detection, with an *offline* PC (no Internet profile).
  // This is the case that matters: a capable Wi-Fi card on a LAN-only machine used to be
  // reported Unsupported because detection asked the Internet connection profile.
  const winCapable = new HotspotManager({
    platform: "win32",
    runCommand: async (cmd) => {
      if (cmd === "powershell.exe") return { ok: true, stdout: "CAPABILITY=Enabled\r\nSTATE=Off\r\n" };
      if (cmd === "netsh") return { ok: true, stdout: "Interface name: Wi-Fi\nHosted network supported : No\n" };
      return { ok: false, stderr: "" };
    }
  });
  const winCap = await winCapable.detectCapability();
  assert.equal(winCap.supported, true, "an offline PC with a Wi-Fi card must still be able to host");
  assert.equal(winCap.adapter, "windows-winrt-tethering");
  assert.equal(winCap.autoStart, true);

  // 3b. Windows start actually starts the access point and reports success.
  const winStart = new HotspotManager({
    platform: "win32",
    runCommand: async (cmd, args) => {
      if (cmd === "powershell.exe" && args.includes("-File")) {
        return { ok: true, stdout: '{"ok":true,"ssid":"AirMesh-Local","detail":"broadcasting","error":null}' };
      }
      if (cmd === "powershell.exe") return { ok: true, stdout: "CAPABILITY=Enabled; STATE=Off;" };
      if (cmd === "netsh") return { ok: true, stdout: "Interface name: Wi-Fi\n" };
      return { ok: false, stderr: "" };
    }
  });
  const startedWin = await winStart.startHotspot({ ssid: "AirMesh-Local" });
  assert.equal(startedWin.active, true);
  assert.equal(startedWin.ssid, "AirMesh-Local");
  // Built-in password when none is supplied; it must be a usable value, never null.
  assert.equal(startedWin.passphrase, "AIRMESH123@");

  // 3c. A refusal from Windows surfaces as an error, never as silent "active".
  const winDenied = new HotspotManager({
    platform: "win32",
    runCommand: async (cmd, args) => {
      if (cmd === "powershell.exe" && args.includes("-File")) {
        return { ok: false, code: 1, stdout: '{"ok":false,"error":"Windows denied the request. Access is denied."}' };
      }
      if (cmd === "powershell.exe") return { ok: true, stdout: "CAPABILITY=Enabled" };
      if (cmd === "netsh") return { ok: true, stdout: "Interface name: Wi-Fi\n" };
      return { ok: false, stderr: "" };
    }
  });
  await assert.rejects(
    () => winDenied.startHotspot({ ssid: "AirMesh-Local", passphrase: "correcthorse" }),
    (err) => err.code === "hotspot_permission_denied" && /denied/i.test(err.message)
  );

  // 4. macOS reports honest unsupported API with Internet Sharing / LAN fallback instructions
  const macMgr = new HotspotManager({ platform: "darwin" });
  const macCap = await macMgr.detectCapability();
  assert.equal(macCap.supported, false);
  assert.ok(macCap.instructions.length >= 2);
});

test("TLS certificate loader extracts X.509 SHA-256 fingerprint and VpnProfileManager creates trusted server profiles", () => {
  const dir = mkdtempSync(join(tmpdir(), "airmesh-tls-"));
  const db = openDatabase(":memory:");
  try {
    runMigrations(db, MIGRATIONS);

    // Generate a real test X.509 certificate with openssl
    const keyPath = join(dir, "server.key");
    const certPath = join(dir, "server.crt");
    execFileSync("openssl", [
      "req", "-x509", "-newkey", "rsa:2048", "-nodes",
      "-keyout", keyPath, "-out", certPath,
      "-days", "365", "-subj", "/CN=airmesh-vpn.internal"
    ], { stdio: "pipe" });

    const tlsCtx = loadTlsContext({ enabled: true, certPath, keyPath, caPath: "" });
    assert.equal(tlsCtx.enabled, true);
    assert.match(tlsCtx.certificateInfo.fingerprint256, /^([0-9A-F]{2}:){31}[0-9A-F]{2}$/);
    assert.ok(tlsCtx.certificateInfo.daysRemaining > 300);

    const vpnMgr = new VpnProfileManager({
      db,
      config: { displayName: "Campus Central", deploymentMode: "centrally-hosted", networkMode: "vpn" },
      serverId: "srv_campus01",
      tlsContext: tlsCtx
    });

    const profile = vpnMgr.createProfile({
      name: "Campus WireGuard Hub",
      provider: "wireguard",
      endpointHost: "10.66.66.1",
      endpointPort: 8787,
      dnsName: "airmesh.campus.internal"
    });
    assert.equal(profile.provider, "wireguard");
    assert.equal(profile.certFingerprint256, tlsCtx.certificateInfo.fingerprint256);

    const bootstrap = vpnMgr.buildTrustBootstrapPayload({ endpointUrl: "https://airmesh.campus.internal:8787" });
    assert.equal(bootstrap.serverId, "srv_campus01");
    assert.equal(bootstrap.tlsRequired, true);
    assert.equal(bootstrap.tlsCertFingerprint256, tlsCtx.certificateInfo.fingerprint256);
    assert.equal(vpnMgr.listProfiles().length, 1);
  } finally {
    db.close();
    rmSync(dir, { recursive: true, force: true });
  }
});

test("UpdateService compares semver and validates artifact SHA-256 digests", () => {
  const dir = mkdtempSync(join(tmpdir(), "airmesh-upd-"));
  const db = openDatabase(":memory:");
  try {
    runMigrations(db, MIGRATIONS);
    assert.equal(compareSemver("1.2.0", "1.1.0"), 1);
    assert.equal(compareSemver("1.1.0", "1.1.0"), 0);
    assert.equal(compareSemver("1.0.9", "1.1.0"), -1);

    const artifactPath = join(dir, "airmesh-server-1.4.0.deb");
    writeFileSync(artifactPath, "signed-release-binary-bytes");
    const expectedHash = sha256Hex(Buffer.from("signed-release-binary-bytes"));

    const upd = new UpdateService({ db });
    const status = upd.loadReleaseManifest({
      version: "1.4.0",
      releaseNotes: "Security improvements",
      publishedAt: "2026-12-01T00:00:00Z",
      artifacts: [{ filename: "airmesh-server-1.4.0.deb", platform: "linux-x64", sha256: expectedHash, sizeBytes: 27 }]
    });
    assert.equal(status.updateAvailable, true);
    assert.equal(status.availableVersion, "1.4.0");

    const ok = upd.verifyArtifactFile(artifactPath, expectedHash);
    assert.equal(ok.ok, true);

    const bad = upd.verifyArtifactFile(artifactPath, "0".repeat(64));
    assert.equal(bad.ok, false);
  } finally {
    db.close();
    rmSync(dir, { recursive: true, force: true });
  }
});

test("Windows hotspot helpers ship with the app and are resolved from the install root", async () => {
  const { existsSync, readFileSync } = await import("node:fs");
  const { dirname, join } = await import("node:path");
  const { fileURLToPath } = await import("node:url");
  // fileURLToPath, not URL.pathname: on Windows the latter yields "/D:/..." which is not
  // a usable path - the same trap that broke the theme header generator.
  const repo = join(dirname(fileURLToPath(import.meta.url)), "..", "..");

  for (const helper of ["start-hotspot.ps1", "stop-hotspot.ps1"]) {
    const path = join(repo, "packaging", "windows", helper);
    assert.ok(existsSync(path), `${helper} must exist`);
    const body = readFileSync(path, "utf8");
    // These are the two calls that actually turn the access point on/off.
    if (helper.startsWith("start")) {
      assert.match(body, /ConfigureAccessPointAsync/, "must configure SSID/passphrase");
      assert.match(body, /StartTetheringAsync/, "must start the access point");
      assert.match(body, /GetConnectionProfiles/, "must not rely on an Internet profile");
      assert.doesNotMatch(body, /GetInternetConnectionProfile\(\)\s*$/m,
        "offline PCs have no Internet profile");
    } else {
      assert.match(body, /StopTetheringAsync/);
    }

    // Regression guard for v1.3.8, which shipped:
    //   Windows could not start the hotspot: Hotspot start failed:
    //   Cannot find an overload for "AsTask" and the argument count: "1".
    // Calling an AsTask overload directly makes Windows PowerShell pick the overload at
    // runtime, and it cannot resolve the WinRT ones. Everything must go through reflection
    // or status polling instead.
    // Only executable lines count: the fix is documented in comments, and those comments
    // legitimately quote the broken call.
    const code = body
      .split(/\r?\n/)
      .filter((line) => !/^\s*#/.test(line))
      .join("\n");

    assert.doesNotMatch(
      code,
      /\[System\.WindowsRuntimeSystemExtensions\]::AsTask\s*\(/,
      `${helper} must not call AsTask through the PowerShell method binder`
    );
    assert.doesNotMatch(
      code,
      /\.AsTask\s*\(/,
      `${helper} must not call an instance AsTask overload`
    );

    // Whatever path is used, the script must still be able to surface a WinRT failure
    // instead of reporting success: every await route needs an error branch.
    assert.match(
      body,
      /GetResults\(\)|\$task\.Result/,
      `${helper} must read the async result`
    );
    assert.match(body, /Wait-Async|MakeGenericMethod/, `${helper} must wait on the async result`);
  }

  // The start helper must expose the CI self-test hook and handle a failed action rather
  // than assuming every async action succeeds.
  const startBody = readFileSync(join(repo, "packaging", "windows", "start-hotspot.ps1"), "utf8");
  assert.match(startBody, /\[switch\]\$SelfTest/, "start helper must support -SelfTest for CI");
  assert.match(startBody, /Await-Action/, "start helper must await ConfigureAccessPointAsync");
  assert.match(startBody, /"Error"/, "a failed async action must not be treated as success");
  // The helper is launched with -Json; the dashboard parses the last stdout line as JSON.
  assert.match(startBody, /ConvertTo-Json/, "helper must emit the JSON line the dashboard parses");

  // The release pipeline must copy them into the Windows payload, or the shipped app can
  // detect a capable adapter but never broadcast.
  const release = readFileSync(join(repo, ".github", "workflows", "release.yml"), "utf8");
  assert.match(release, /start-hotspot\.ps1/);
  assert.match(release, /stop-hotspot\.ps1/);
});

test("the hotspot password survives in status until the hotspot stops", async () => {
  // The generated password used to be returned once and then forgotten, so closing the
  // notice bar left the operator locked out of their own network. The dashboard reads it
  // back from status while broadcasting.
  const mgr = new HotspotManager({
    platform: "linux",
    runCommand: async (cmd, args) => {
      if (cmd === "nmcli" && args[0] === "--version") return { ok: true, stdout: "nmcli 1.44" };
      if (cmd === "nmcli" && args.includes("status")) return { ok: true, stdout: "wlan0:wifi:disconnected\n" };
      if (cmd === "iw") return { ok: true, stdout: "Supported interface modes:\n * AP\n" };
      if (cmd === "nmcli") return { ok: true, stdout: "activated" };
      return { ok: false, stderr: "" };
    }
  });

  assert.equal(mgr.getStatus().passphrase, null, "nothing to show before start");

  const started = await mgr.startHotspot({ ssid: "AirMesh-Lab" });
  const pw = started.passphrase;
  // The password is the built-in one when the operator does not supply their own; what
  // matters here is that it is a real, usable value rather than null.
  assert.equal(pw, "AIRMESH123@");

  // A fresh status read (what the dashboard polls) must still carry it.
  assert.equal(mgr.getStatus().passphrase, pw, "password must be readable while broadcasting");
  assert.equal(mgr.getStatus().ssid, "AirMesh-Lab");

  await mgr.stopHotspot();
  assert.equal(mgr.getStatus().passphrase, null, "password must not outlive the hotspot");

  // An operator-supplied password is also reported back, not just generated ones.
  const started2 = await mgr.startHotspot({ ssid: "AirMesh-Lab", passphrase: "correcthorsebattery" });
  assert.equal(started2.passphrase, "correcthorsebattery");
  assert.equal(mgr.getStatus().passphrase, "correcthorsebattery");
});

test("Network screen shows the join password while broadcasting", async () => {
  const { readFileSync } = await import("node:fs");
  const { dirname, join } = await import("node:path");
  const { fileURLToPath } = await import("node:url");
  const repo = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
  const qml = readFileSync(join(repo, "desktop", "qml", "views", "NetworkView.qml"), "utf8");

  assert.match(qml, /hotspotState\.passphrase/, "must read the password from hotspot status");
  assert.match(qml, /Join from a phone/, "must present the join details");
  assert.match(qml, /selectByMouse:\s*true/, "password must be selectable so it can be copied");
  assert.match(qml, /root\.passwordVisible/, "must have a show/hide toggle");

  // The operator sets the password, and can change it while broadcasting.
  assert.match(qml, /updateHotspotCredentials/, "must call the update path");
  assert.match(qml, /draftPassword/, "must track the password being typed");
  assert.match(qml, /passwordProblem/, "must validate before applying");
  assert.match(qml, /Apply changes/, "must offer applying edits while live");
  assert.doesNotMatch(qml, /enabled:\s*!root\.hosting/, "fields must not lock while broadcasting");
});

test("the operator can change the hotspot password or name without stopping it", async () => {
  const calls = [];
  const mgr = new HotspotManager({
    platform: "linux",
    runCommand: async (cmd, args) => {
      calls.push([cmd, ...args].join(" "));
      if (cmd === "nmcli" && args[0] === "--version") return { ok: true, stdout: "nmcli 1.44" };
      if (cmd === "nmcli" && args.includes("status")) return { ok: true, stdout: "wlan0:wifi:disconnected\n" };
      if (cmd === "iw") return { ok: true, stdout: "Supported interface modes:\n * AP\n" };
      return { ok: true, stdout: "ok" };
    }
  });

  await mgr.startHotspot({ ssid: "AirMesh-Local" });
  const generated = mgr.getStatus().passphrase;

  // 1. Change just the password; the network name must survive.
  const pwChange = await mgr.updateCredentials({ passphrase: "myNewPassword123" });
  assert.equal(pwChange.changed, true);
  assert.equal(pwChange.ssid, "AirMesh-Local");
  assert.equal(pwChange.passphrase, "myNewPassword123");
  assert.notEqual(generated, "myNewPassword123");

  // 2. Change just the name; the password must survive.
  const nameChange = await mgr.updateCredentials({ ssid: "My Home Net" });
  assert.equal(nameChange.ssid, "My Home Net");
  assert.equal(nameChange.passphrase, "myNewPassword123");

  // 3. The change reached the operating system, not just our own state.
  const applied = calls.filter((c) => c.includes("hotspot")).pop();
  assert.ok(applied.includes("myNewPassword123"), "nmcli must receive the new password");
  assert.ok(applied.includes("My Home Net"), "nmcli must receive the new name");

  // 4. Empty input is a no-op rather than a wipe.
  assert.equal((await mgr.updateCredentials({})).changed, false);

  // 5. A password the OS would reject is refused before anything changes.
  await assert.rejects(
    () => mgr.updateCredentials({ passphrase: "short" }),
    (err) => err.code === "hotspot_invalid_passphrase"
  );
  assert.equal(mgr.getStatus().passphrase, "myNewPassword123");

  // 6. Nothing to change when it is off.
  await mgr.stopHotspot();
  await assert.rejects(
    () => mgr.updateCredentials({ passphrase: "anotherlongpass" }),
    (err) => err.code === "hotspot_not_active"
  );
});

test("AirMesh broadcasts its own network with no setup, from server start", async () => {
  // The operator should never have to invent an SSID or password. AirMesh ships with
  // "AirMesh" / "AIRMESH123@" and starts broadcasting as soon as the server runs.
  const { DEFAULT_HOTSPOT_SSID, DEFAULT_HOTSPOT_PASSPHRASE, HOTSPOT_DEFAULTS } = await import(
    "../../src/network/hotspotManager.js"
  );
  assert.equal(DEFAULT_HOTSPOT_SSID, "AirMesh");
  assert.equal(DEFAULT_HOTSPOT_PASSPHRASE, "AIRMESH123@");
  assert.deepEqual({ ...HOTSPOT_DEFAULTS }, { ssid: "AirMesh", passphrase: "AIRMESH123@" });

  const launched = [];
  const mgr = new HotspotManager({
    platform: "win32",
    runCommand: async (cmd, args) => {
      launched.push(args.join(" "));
      return { ok: true, stdout: '{"ok":true,"ssid":"AirMesh","detail":"broadcasting","error":null}' };
    }
  });
  mgr.detectCapability = async () => ({ supported: true, wifiInterfaces: [{ name: "Wi-Fi" }] });

  // 1. Starting with no arguments at all must use the built-in network, not a random
  //    password that the operator never sees.
  const started = await mgr.startHotspot();
  assert.equal(started.ssid, "AirMesh");
  assert.equal(started.passphrase, "AIRMESH123@");
  const psCall = launched.find((c) => c.includes("start-hotspot.ps1"));
  assert.match(psCall, /-Ssid AirMesh\b/);
  assert.match(psCall, /-Passphrase AIRMESH123@/);

  // 2. New password behaviour must be unchanged when one IS supplied.
  launched.length = 0;
  await mgr.stopHotspot();
  const custom = await mgr.startHotspot({ passphrase: "Operator-Chosen-1" });
  assert.equal(custom.passphrase, "Operator-Chosen-1");
});

test("hotspot autostart runs at server start and degrades quietly", async () => {
  const { HotspotManager: Hub } = await import("../../src/network/hotspotManager.js");

  // 1. Starts the built-in network with no configuration.
  const calls = [];
  const mgr = new Hub({
    platform: "win32",
    runCommand: async (cmd, args) => {
      calls.push(args.join(" "));
      return { ok: true, stdout: '{"ok":true,"ssid":"AirMesh"}' };
    }
  });
  mgr.detectCapability = async () => ({ supported: true });
  const first = await mgr.autoStart();
  assert.equal(first.started, true);
  assert.equal(first.status.ssid, "AirMesh");
  assert.equal(first.status.passphrase, "AIRMESH123@");

  // 2. Running it twice must not restart or disturb a live hotspot.
  const second = await mgr.autoStart();
  assert.equal(second.started, false);
  assert.equal(second.reason, "already-active");

  // 3. A host that cannot host must not throw: a missing adapter may not stop the server.
  const unsupported = new Hub({ platform: "win32", runCommand: async () => ({ ok: false }) });
  unsupported.detectCapability = async () => ({ supported: false, reason: "No Wi-Fi adapter" });
  const skipped = await unsupported.autoStart();
  assert.equal(skipped.started, false);
  assert.equal(skipped.reason, "unsupported");
  assert.match(skipped.error, /No Wi-Fi adapter/);

  // 4. A real start failure is reported, not thrown.
  const failing = new Hub({ platform: "win32", runCommand: async () => ({ ok: true, stdout: "" }) });
  failing.detectCapability = async () => ({ supported: true });
  const failed = await failing.autoStart();
  assert.equal(failed.started, false);
  assert.equal(failed.reason, "start-failed");
  assert.ok(failed.error, "the reason must reach the log");
});

test("hotspot identity is configurable but has a working default", async () => {
  const { loadConfig } = await import("../../src/config/env.js");
  const base = {
    AIRMESH_TOKEN_SECRET: "x".repeat(48),
    AIRMESH_DATABASE_PATH: "/tmp/airmesh-config-test.sqlite"
  };

  const defaults = loadConfig(base);
  assert.equal(defaults.hotspotAutoStart, true);
  assert.equal(defaults.hotspotSsid, "AirMesh");
  assert.equal(defaults.hotspotPassphrase, "AIRMESH123@");

  // Opting out keeps the hotspot off until it is started by hand.
  assert.equal(loadConfig({ ...base, AIRMESH_HOTSPOT_AUTOSTART: "false" }).hotspotAutoStart, false);
  assert.equal(loadConfig({ ...base, AIRMESH_HOTSPOT_AUTOSTART: "true" }).hotspotAutoStart, true);

  const custom = loadConfig({
    ...base,
    AIRMESH_HOTSPOT_SSID: "School-WiFi",
    AIRMESH_HOTSPOT_PASSPHRASE: "Secret123"
  });
  assert.equal(custom.hotspotSsid, "School-WiFi");
  assert.equal(custom.hotspotPassphrase, "Secret123");

  // A value Windows would refuse must fail loudly at startup, not at hotspot time.
  assert.throws(() => loadConfig({ ...base, AIRMESH_HOTSPOT_PASSPHRASE: "short" }), /AIRMESH_HOTSPOT_PASSPHRASE/);
  assert.throws(() => loadConfig({ ...base, AIRMESH_HOTSPOT_SSID: "x".repeat(40) }), /AIRMESH_HOTSPOT_SSID/);
});

test("a phone that cannot get an address is diagnosed, not just called broadcasting", async () => {
  // "Obtaining IP address" means the access point is up but nothing answers DHCP. The two
  // causes AirMesh can detect on Windows are Internet Connection Sharing taking over the
  // address server, and a firewall or VPN blocking it.
  const diag =
    '{"ok":false,"failures":["Internet Connection Sharing is enabled (192.168.1.1). While it is ' +
    'on, Windows Mobile Hotspot cannot hand out addresses and every phone hangs on ' +
    "'Obtaining IP address'.\"],\"warnings\":[],\"notes\":[\"Hotspot adapter address: 192.168.137.1\"]}";

  const mgr = new HotspotManager({
    platform: "win32",
    runCommand: async (cmd, args) => {
      if (args.join(" ").includes("diagnose-hotspot.ps1")) {
        return { ok: false, code: 1, stdout: diag, stderr: "" };
      }
      return { ok: true, stdout: '{"ok":true,"ssid":"AirMesh","detail":"broadcasting","error":null}' };
    }
  });
  mgr.detectCapability = async () => ({ supported: true });
  const started = await mgr.startHotspot();

  assert.equal(started.active, true, "the hotspot still reports as broadcasting");
  assert.ok(started.joinProblem, "but the join problem must be reported too");
  assert.match(started.joinProblem.reasons[0], /Internet Connection Sharing/);
  // Status polling must keep showing it, so the dashboard never claims phones can join.
  assert.ok(mgr.getStatus().joinProblem, "joinProblem must survive in status");

  // A clean diagnosis leaves joinProblem null so the UI keeps its positive wording.
  const clean = new HotspotManager({
    platform: "win32",
    runCommand: async (cmd, args) => {
      if (args.join(" ").includes("diagnose-hotspot.ps1")) {
        return { ok: true, stdout: '{"ok":true,"failures":[],"warnings":[],"notes":[]}' };
      }
      return { ok: true, stdout: '{"ok":true,"ssid":"AirMesh"}' };
    }
  });
  clean.detectCapability = async () => ({ supported: true });
  assert.equal((await clean.startHotspot()).joinProblem, null);
});

test("the join diagnosis can never break a working hotspot", async () => {
  // Every failure mode of the diagnostic must degrade to "unknown", never to a failed start.
  const cases = {
    "helper missing": async () => ({ ok: false, stderr: "ENOENT" }),
    "helper throws": async () => {
      throw new Error("spawn failed");
    },
    "unparseable output": async () => ({ ok: true, stdout: "PowerShell banner only" }),
    "empty payload": async () => ({ ok: true, stdout: '{"ok":true}' })
  };

  for (const [label, diagnostic] of Object.entries(cases)) {
    const mgr = new HotspotManager({
      platform: "win32",
      runCommand: async (cmd, args) => {
        if (args.join(" ").includes("diagnose-hotspot.ps1")) return diagnostic();
        return { ok: true, stdout: '{"ok":true,"ssid":"AirMesh"}' };
      }
    });
    mgr.detectCapability = async () => ({ supported: true });
    const started = await mgr.startHotspot();
    assert.equal(started.active, true, `${label}: hotspot must still start`);
    assert.equal(started.joinProblem, null, `${label}: must degrade to unknown`);
  }
});

test("the diagnosis helper ships and is parseable", async () => {
  const { readFileSync, existsSync } = await import("node:fs");
  const { dirname, join } = await import("node:path");
  const { fileURLToPath } = await import("node:url");
  const repo = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
  const path = join(repo, "packaging", "windows", "diagnose-hotspot.ps1");
  assert.ok(existsSync(path), "diagnose-hotspot.ps1 must ship with the app");
  const body = readFileSync(path, "utf8");

  // It must detect the documented causes and never silently rewrite firewall rules.
  assert.match(body, /SharedAccess/, "must detect Internet Connection Sharing");
  assert.match(body, /FirewallProduct/, "must detect a third-party firewall");
  assert.match(body, /VPN/i, "must detect a VPN kill switch");
  assert.doesNotMatch(body, /Set-NetFirewallRule|New-NetFirewallRule|Disable-NetFirewallRule/,
    "must never change firewall rules on the operator's PC");
  assert.doesNotMatch(body, /\bRemove-NetAdapter\b|\bUninstall-/,
    "must never remove adapters or software");
  assert.match(body, /ConvertTo-Json/, "must emit the JSON the server parses");

  // And the release pipeline has to ship it, or the diagnosis silently never runs.
  const release = readFileSync(join(repo, ".github", "workflows", "release.yml"), "utf8");
  assert.match(release, /diagnose-hotspot\.ps1/, "the release payload must include the helper");
});
