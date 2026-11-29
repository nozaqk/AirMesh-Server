import test from "node:test";
import assert from "node:assert/strict";
import { existsSync, statSync } from "node:fs";
import { createTestServer } from "../helpers/testContext.js";
import { sendAdminIpcRequest } from "../../src/ipc/adminIpcClient.js";

test("Protected local IPC administration: owner-only socket, built-in default administrator with forced password change, token separation, and all dashboard controls", async () => {
  const env = await createTestServer({ AIRMESH_IPC_ENABLED: "true" });
  try {
    const info = await env.listen();
    const ipcPath = info.ipc.ipcPath;
    assert.equal(info.ipc.enabled, true);

    // Unix sockets are filesystem entries; Windows named pipes are not.
    if (process.platform !== "win32") {
      assert.ok(existsSync(ipcPath));
      const mode = statSync(ipcPath).mode & 0o777;
      assert.equal(mode, 0o600, "Admin IPC Unix socket must be chmod 0600");
    } else {
      assert.match(ipcPath, /^\\\\\.\\pipe\\airmesh-test-/);
    }

    // 2. The built-in default administrator exists from first start.
    const status0 = await sendAdminIpcRequest({ ipcPath, method: "admin.status" });
    assert.equal(status0.initialized, true);

    // Unauthenticated management call must fail
    await assert.rejects(
      () => sendAdminIpcRequest({ ipcPath, method: "overview.get" }),
      /authentication is required/i
    );

    // Register a regular Node and verify its JWT CANNOT authenticate to the Admin IPC!
    const nodeReg = await (
      await fetch(`${info.baseUrl}/api/v1/account/register`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({
          username: "managed_node",
          password: "ManagedNodePassword!123",
          device: { displayName: "Android Phone", platform: "android" }
        })
      })
    ).json();

    await assert.rejects(
      () =>
        sendAdminIpcRequest({
          ipcPath,
          method: "overview.get",
          authToken: nodeReg.token
        }),
      /invalid or expired administrator session/i
    );

    // 3. Sign in with the built-in default administrator. A password change is required.
    const defaultLogin = await sendAdminIpcRequest({
      ipcPath,
      method: "admin.login",
      params: { username: "AirMesh.Bit", password: "Airmesh123" }
    });
    assert.equal(defaultLogin.admin.username, "AirMesh.Bit");
    assert.equal(defaultLogin.admin.passwordChangeRequired, true);
    const sessionToken = defaultLogin.token;

    // Every other administration command is blocked until the password changes.
    await assert.rejects(
      () => sendAdminIpcRequest({ ipcPath, method: "overview.get", authToken: sessionToken }),
      /Change the default administrator password/
    );

    await assert.rejects(
      () =>
        sendAdminIpcRequest({
          ipcPath,
          method: "admin.changePassword",
          authToken: sessionToken,
          params: { currentPassword: "WrongPassword!!", newPassword: "AdminStrongPassword!2026" }
        }),
      /Current password is incorrect/
    );

    await assert.rejects(
      () =>
        sendAdminIpcRequest({
          ipcPath,
          method: "admin.changePassword",
          authToken: sessionToken,
          params: { currentPassword: "Airmesh123", newPassword: "Airmesh123" }
        }),
      /must be between 12/
    );

    const changed = await sendAdminIpcRequest({
      ipcPath,
      method: "admin.changePassword",
      authToken: sessionToken,
      params: { currentPassword: "Airmesh123", newPassword: "AdminStrongPassword!2026" }
    });
    assert.equal(changed.changed, true);

    // The default password no longer signs in; the new one does, without the change requirement.
    await assert.rejects(
      () =>
        sendAdminIpcRequest({
          ipcPath,
          method: "admin.login",
          params: { username: "AirMesh.Bit", password: "Airmesh123" }
        }),
      /Invalid administrator credentials/
    );
    const newLogin = await sendAdminIpcRequest({
      ipcPath,
      method: "admin.login",
      params: { username: "airmesh.bit", password: "AdminStrongPassword!2026" }
    });
    assert.equal(newLogin.admin.passwordChangeRequired, false);
    const adminToken = newLogin.token;

    // The session that changed the password stays signed in and can now use the dashboard.
    const afterChange = await sendAdminIpcRequest({ ipcPath, method: "overview.get", authToken: sessionToken });
    assert.ok(afterChange.server);

    // 4. Exercise all 10 Dashboard domains over local IPC
    const overview = await sendAdminIpcRequest({ ipcPath, method: "overview.get", authToken: adminToken });
    assert.equal(overview.server.serverId, info.serverId);
    assert.equal(overview.metrics.nodes.total, 1);

    const nodesRes = await sendAdminIpcRequest({ ipcPath, method: "nodes.list", authToken: adminToken });
    assert.equal(nodesRes.nodes.length, 1);
    assert.equal(nodesRes.nodes[0].username, "managed_node");

    const devicesRes = await sendAdminIpcRequest({ ipcPath, method: "devices.list", authToken: adminToken });
    assert.equal(devicesRes.devices.length, 1);

    const sessionsRes = await sendAdminIpcRequest({ ipcPath, method: "sessions.list", authToken: adminToken });
    assert.equal(sessionsRes.sessions.length, 1);

    // Suspend Node through Admin IPC -> revokes its sessions
    const suspendRes = await sendAdminIpcRequest({
      ipcPath,
      method: "nodes.setStatus",
      authToken: adminToken,
      params: { nodeId: nodeReg.account.id, status: "suspended", reason: "audit_check" }
    });
    assert.equal(suspendRes.node.status, "suspended");
    assert.equal(suspendRes.revokedSessions, 1);

    // Network overview & VPN profile creation
    const netRes = await sendAdminIpcRequest({ ipcPath, method: "network.overview", authToken: adminToken });
    assert.ok(netRes.interfaces);
    assert.equal(typeof netRes.hotspot.capability.supported, "boolean");

    const vpnRes = await sendAdminIpcRequest({
      ipcPath,
      method: "network.vpn.create",
      authToken: adminToken,
      params: { name: "HQ WireGuard", provider: "wireguard", endpointHost: "10.90.0.1", endpointPort: 8787 }
    });
    assert.equal(vpnRes.profile.name, "HQ WireGuard");

    // Logs, audit, security
    const logsRes = await sendAdminIpcRequest({ ipcPath, method: "logs.query", authToken: adminToken });
    assert.ok(Array.isArray(logsRes.entries));

    const auditRes = await sendAdminIpcRequest({ ipcPath, method: "audit.query", authToken: adminToken });
    assert.ok(auditRes.events.some((e) => e.action === "admin.password.change"));

    const secRes = await sendAdminIpcRequest({ ipcPath, method: "security.overview", authToken: adminToken });
    assert.equal(secRes.adminSessions.length, 2, "Both the default-login session and the new login are active");

    // Backups & Database
    const bkpCreate = await sendAdminIpcRequest({
      ipcPath,
      method: "backups.create",
      authToken: adminToken,
      params: { passphrase: "AdminBackupPassphrase#2026" }
    });
    assert.equal(bkpCreate.backup.encrypted, true);

    const bkpVerify = await sendAdminIpcRequest({
      ipcPath,
      method: "backups.verify",
      authToken: adminToken,
      params: { backupId: bkpCreate.backup.id, passphrase: "AdminBackupPassphrase#2026" }
    });
    assert.equal(bkpVerify.ok, true);

    const dbStatus = await sendAdminIpcRequest({ ipcPath, method: "database.status", authToken: adminToken });
    assert.equal(dbStatus.integrity.ok, true);
    assert.equal(dbStatus.migrations.pendingCount, 0);

    // Encrypted config & updates
    const setCfg = await sendAdminIpcRequest({
      ipcPath,
      method: "config.setEncrypted",
      authToken: adminToken,
      params: { key: "relay.turn.secret", value: "encrypted-turn-credential" }
    });
    assert.equal(setCfg.saved, true);

    const upd = await sendAdminIpcRequest({ ipcPath, method: "updates.status", authToken: adminToken });
    assert.equal(upd.installedVersion, "1.3.0");

    // Admin logout revokes session immediately
    const logoutRes = await sendAdminIpcRequest({ ipcPath, method: "admin.logout", authToken: adminToken });
    assert.equal(logoutRes.revoked, true);

    await assert.rejects(
      () => sendAdminIpcRequest({ ipcPath, method: "overview.get", authToken: adminToken }),
      /revoked or expired/i
    );

    // Signed in again with the new password
    const login2 = await sendAdminIpcRequest({
      ipcPath,
      method: "admin.login",
      params: { username: "AirMesh.Bit", password: "AdminStrongPassword!2026" }
    });
    assert.ok(login2.token);
  } finally {
    await env.cleanup();
  }
});


test("explicit admin IPC socket permissions are applied to the socket", async () => {
  if (process.platform === "win32") return;
  const env = await createTestServer({
    AIRMESH_IPC_ENABLED: "true",
    AIRMESH_IPC_SOCKET_MODE: "0660"
  });
  try {
    const info = await env.listen();
    const socketMode = statSync(info.ipc.ipcPath).mode & 0o777;
    assert.equal(socketMode, 0o660);
  } finally {
    await env.cleanup();
  }
});

test("admin IPC accepts the credential at the JSON-RPC envelope or params level and remembers the login per connection", async () => {
  const env = await createTestServer({ AIRMESH_IPC_ENABLED: "true" });
  try {
    const info = await env.listen();
    const ipcPath = info.ipc.ipcPath;
    const login = await sendAdminIpcRequest({
      ipcPath,
      method: "admin.login",
      params: { username: "AirMesh.Bit", password: "Airmesh123", clientInfo: "ipc-auth-shape" }
    });
    assert.equal(login.admin.passwordChangeRequired, true);

    // Envelope-level credential (documented contract, used by src/ipc/adminIpcClient.js).
    await assert.rejects(
      () => sendAdminIpcRequest({
        ipcPath,
        method: "admin.changePassword",
        params: { currentPassword: "Airmesh123", newPassword: "Short" }
      }),
      // Missing credential -> authentication error before password validation.
      (err) => /authentication is required/i.test(err.message)
    );

    // params-level credential: the shape the Qt desktop client used to send. Regression
    // guard for "Administrator authentication is required" on the first-run password change.
    const changedViaParams = await sendAdminIpcRequest({
      ipcPath,
      method: "admin.changePassword",
      params: {
        currentPassword: "Airmesh123",
        newPassword: "DesktopPassword123!",
        authToken: login.token
      }
    });
    assert.equal(changedViaParams.changed, true);
  } finally {
    await env.cleanup();
  }
});
