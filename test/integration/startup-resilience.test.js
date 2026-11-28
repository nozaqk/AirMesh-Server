import test from "node:test";
import assert from "node:assert/strict";
import net from "node:net";
import { spawn } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { join, dirname } from "node:path";
import { tmpdir } from "node:os";
import { fileURLToPath } from "node:url";
import { createServerInstance } from "../../src/app.js";
import { sendAdminIpcRequest } from "../../src/ipc/adminIpcClient.js";
import { DiscoveryService } from "../../src/network/discoveryService.js";

const repoRoot = join(dirname(fileURLToPath(import.meta.url)), "..", "..");

function makeIpcPath(dir, label) {
  if (process.platform === "win32") {
    return `\\\\.\\pipe\\bitvoid-test-${label}-${process.pid}-${Date.now()}`;
  }
  return join(dir, `${label}.sock`);
}

function listenOnRandomPort(host = "127.0.0.1") {
  return new Promise((resolve, reject) => {
    const srv = net.createServer();
    srv.once("error", reject);
    srv.listen(0, host, () => {
      const addr = srv.address();
      resolve({ server: srv, port: addr.port });
    });
  });
}

function closeNetServer(srv) {
  return new Promise((resolve) => srv.close(() => resolve()));
}

test("createServerInstance.start automatically falls back when preferred port is already occupied unless BITVOID_STRICT_PORT=true", async () => {
  const dir = mkdtempSync(join(tmpdir(), "bv-port-fallback-"));
  const blocker = await listenOnRandomPort("127.0.0.1");

  let strictServer = null;
  let fallbackServer = null;
  try {
    // 1. Strict port mode rejects with EADDRINUSE
    strictServer = await createServerInstance({
      env: {},
      overrides: {
        BITVOID_HOST: "127.0.0.1",
        BITVOID_PORT: String(blocker.port),
        BITVOID_STRICT_PORT: "true",
        BITVOID_TOKEN_SECRET: "a".repeat(48),
        BITVOID_DATA_DIR: join(dir, "strict"),
        BITVOID_IPC_PATH: makeIpcPath(dir, "strict"),
        BITVOID_IPC_ENABLED: "true",
        BITVOID_MDNS_ENABLED: "false",
        BITVOID_LOGGER: "false",
        BITVOID_TEST_FAST_HASH: "true"
      }
    });
    await assert.rejects(() => strictServer.start(), /EADDRINUSE|EACCES/);
    await strictServer.close();
    strictServer = null;

    // 2. Default resilient mode falls back cleanly to an available port and reports activePort via IPC
    fallbackServer = await createServerInstance({
      env: {},
      overrides: {
        BITVOID_HOST: "127.0.0.1",
        BITVOID_PORT: String(blocker.port),
        BITVOID_TOKEN_SECRET: "b".repeat(48),
        BITVOID_DATA_DIR: join(dir, "fallback"),
        BITVOID_IPC_PATH: makeIpcPath(dir, "fallback"),
        BITVOID_IPC_ENABLED: "true",
        BITVOID_MDNS_ENABLED: "false",
        BITVOID_LOGGER: "false",
        BITVOID_TEST_FAST_HASH: "true"
      }
    });
    const info = await fallbackServer.start();
    assert.notEqual(info.port, blocker.port);
    assert.equal(fallbackServer.ctx.activePort, info.port);

    const ipcPath = info.ipc.ipcPath;
    const login = await sendAdminIpcRequest({
      ipcPath,
      method: "admin.login",
      params: { username: "AirMesh.Bit", password: "Airmesh123" }
    });
    await sendAdminIpcRequest({
      ipcPath,
      method: "admin.changePassword",
      authToken: login.token,
      params: { currentPassword: "Airmesh123", newPassword: "ResilientAdminPassword!2026" }
    });
    const overview = await sendAdminIpcRequest({
      ipcPath,
      method: "overview.get",
      authToken: login.token
    });
    assert.equal(overview.server.port, info.port);
  } finally {
    if (strictServer) await strictServer.close();
    if (fallbackServer) await fallbackServer.close();
    await closeNetServer(blocker.server);
    rmSync(dir, { recursive: true, force: true });
  }
});

test("src/server.js persists early bootstrap and startup failure diagnostics to bitvoid-server.log before exit", async () => {
  const dir = mkdtempSync(join(tmpdir(), "bv-boot-log-"));
  try {
    const exitCode = await new Promise((resolve, reject) => {
      const child = spawn(process.execPath, [join(repoRoot, "src", "server.js")], {
        cwd: repoRoot,
        env: {
          ...process.env,
          DOTENV_CONFIG_PATH: join(dir, "nonexistent.env"),
          BITVOID_DATA_DIR: dir,
          BITVOID_TOKEN_SECRET: "short-secret"
        },
        stdio: ["ignore", "pipe", "pipe"]
      });
      child.once("error", reject);
      child.once("exit", (code) => resolve(code));
    });

    assert.equal(exitCode, 1);
    const logPath = join(dir, "logs", "bitvoid-server.log");
    assert.equal(existsSync(logPath), true, "Bootstrap log file must exist even when loadConfig throws");

    const lines = readFileSync(logPath, "utf8").trim().split(/\r?\n/).map((l) => JSON.parse(l));
    assert.ok(lines.some((entry) => entry.eventCode === "server.booting"));
    assert.ok(lines.some((entry) => entry.eventCode === "server.startup_failed" && /BITVOID_TOKEN_SECRET/.test(entry.message)));
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("DiscoveryService absorbs asynchronous mDNS socket errors without crashing the process", () => {
  const logged = [];
  const svc = new DiscoveryService({
    config: {
      mdnsEnabled: true,
      displayName: "AirMesh Test",
      port: 18787,
      networkMode: "lan",
      tls: { enabled: false }
    },
    serverId: "srv_test_mdns",
    logService: { write: (entry) => logged.push(entry) }
  });

  svc.start();
  try {
    if (svc.bonjour?.server?.mdns) {
      svc.bonjour.server.mdns.emit("error", Object.assign(new Error("bind EACCES 0.0.0.0:5353"), { code: "EACCES" }));
      assert.ok(logged.some((e) => e.eventCode === "mdns.failed"));
    }
  } finally {
    svc.stop();
  }
});
