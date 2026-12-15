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
    return `\\\\.\\pipe\\airmesh-test-${label}-${process.pid}-${Date.now()}`;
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

test("createServerInstance.start automatically falls back when preferred port is already occupied unless AIRMESH_STRICT_PORT=true", async () => {
  const dir = mkdtempSync(join(tmpdir(), "am-port-fallback-"));
  const blocker = await listenOnRandomPort("127.0.0.1");

  let strictServer = null;
  let fallbackServer = null;
  try {
    // 1. Strict port mode rejects with EADDRINUSE
    strictServer = await createServerInstance({
      env: {},
      overrides: {
        AIRMESH_HOST: "127.0.0.1",
        AIRMESH_PORT: String(blocker.port),
        AIRMESH_STRICT_PORT: "true",
        AIRMESH_TOKEN_SECRET: "a".repeat(48),
        AIRMESH_DATA_DIR: join(dir, "strict"),
        AIRMESH_IPC_PATH: makeIpcPath(dir, "strict"),
        AIRMESH_IPC_ENABLED: "true",
        AIRMESH_MDNS_ENABLED: "false",
        AIRMESH_LOGGER: "false",
        AIRMESH_TEST_FAST_HASH: "true"
      }
    });
    await assert.rejects(() => strictServer.start(), /EADDRINUSE|EACCES/);
    await strictServer.close();
    strictServer = null;

    // 2. Default resilient mode falls back cleanly to an available port and reports activePort via IPC
    fallbackServer = await createServerInstance({
      env: {},
      overrides: {
        AIRMESH_HOST: "127.0.0.1",
        AIRMESH_PORT: String(blocker.port),
        AIRMESH_TOKEN_SECRET: "b".repeat(48),
        AIRMESH_DATA_DIR: join(dir, "fallback"),
        AIRMESH_IPC_PATH: makeIpcPath(dir, "fallback"),
        AIRMESH_IPC_ENABLED: "true",
        AIRMESH_MDNS_ENABLED: "false",
        AIRMESH_LOGGER: "false",
        AIRMESH_TEST_FAST_HASH: "true"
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

test("src/server.js persists early bootstrap and startup failure diagnostics to airmesh-server.log before exit", async () => {
  const dir = mkdtempSync(join(tmpdir(), "am-boot-log-"));
  try {
    const exitCode = await new Promise((resolve, reject) => {
      const child = spawn(process.execPath, [join(repoRoot, "src", "server.js")], {
        cwd: repoRoot,
        env: {
          ...process.env,
          DOTENV_CONFIG_PATH: join(dir, "nonexistent.env"),
          AIRMESH_DATA_DIR: dir,
          AIRMESH_TOKEN_SECRET: "short-secret"
        },
        stdio: ["ignore", "pipe", "pipe"]
      });
      child.once("error", reject);
      child.once("exit", (code) => resolve(code));
    });

    assert.equal(exitCode, 1);
    const logPath = join(dir, "logs", "airmesh-server.log");
    assert.equal(existsSync(logPath), true, "Bootstrap log file must exist even when loadConfig throws");

    const lines = readFileSync(logPath, "utf8").trim().split(/\r?\n/).map((l) => JSON.parse(l));
    assert.ok(lines.some((entry) => entry.eventCode === "server.booting"));
    assert.ok(lines.some((entry) => entry.eventCode === "server.startup_failed" && /AIRMESH_TOKEN_SECRET/.test(entry.message)));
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

test("service host stdin EOF triggers a clean server shutdown", { timeout: 30000 }, async () => {
  const dir = mkdtempSync(join(tmpdir(), "am-stdin-stop-"));
  const listener = await listenOnRandomPort();
  await closeNetServer(listener.server);
  const child = spawn(process.execPath, [join(repoRoot, "src", "server.js")], {
    cwd: repoRoot,
    env: {
      ...process.env,
      DOTENV_CONFIG_PATH: join(dir, "missing.env"),
      AIRMESH_DATA_DIR: dir,
      AIRMESH_HOST: "127.0.0.1",
      AIRMESH_PORT: String(listener.port),
      AIRMESH_TOKEN_SECRET: "x".repeat(48),
      AIRMESH_IPC_ENABLED: "false",
      AIRMESH_MDNS_ENABLED: "false",
      AIRMESH_TEST_FAST_HASH: "true",
      AIRMESH_SERVICE_STDIN_SHUTDOWN: "1"
    },
    stdio: ["pipe", "ignore", "pipe"]
  });
  let stderr = "";
  child.stderr.on("data", (data) => { stderr += data; });
  const finished = new Promise((resolve, reject) => {
    child.once("error", reject);
    child.once("exit", (code, signal) => resolve({ code, signal }));
  });
  try {
    let ready = false;
    for (let i = 0; i < 100 && !ready && child.exitCode === null; i++) {
      try {
        const response = await fetch(`http://127.0.0.1:${listener.port}/api/v1/health`);
        ready = response.ok;
      } catch { /* server is still starting */ }
      if (!ready) await new Promise((resolve) => setTimeout(resolve, 100));
    }
    assert.ok(ready, `server did not start: ${stderr}`);
    child.stdin.end();
    const result = await Promise.race([
      finished,
      new Promise((_, reject) => setTimeout(() => reject(new Error("server did not exit after EOF")), 10000).unref())
    ]);
    assert.deepEqual(result, { code: 0, signal: null });
  } finally {
    if (child.exitCode === null && child.signalCode === null) {
      child.kill();
      await finished;
    }
    rmSync(dir, { recursive: true, force: true });
  }
});
