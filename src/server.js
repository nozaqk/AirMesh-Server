#!/usr/bin/env node
import { appendFileSync, mkdirSync } from "node:fs";
import { join } from "node:path";
import { protectedEnvStatus, resolveBootstrapLogDir } from "./config/protectedEnv.js";
import { createServerInstance } from "./app.js";

function writeBootstrapLog(level, eventCode, message, context = undefined) {
  try {
    const logDir = resolveBootstrapLogDir(process.env, process.platform);
    mkdirSync(logDir, { recursive: true, mode: 0o700 });
    const entry = {
      timestamp: new Date().toISOString(),
      level,
      component: "bootstrap",
      eventCode,
      requestId: null,
      message,
      ...(context ? { context } : {})
    };
    appendFileSync(join(logDir, "airmesh-server.log"), `${JSON.stringify(entry)}\n`, {
      encoding: "utf8",
      mode: 0o600
    });
  } catch {
    // Best-effort bootstrap logging; stderr still receives diagnostics below.
  }
}

writeBootstrapLog("info", "server.booting", "Starting AirMesh Server background process.", {
  pid: process.pid,
  platform: process.platform,
  nodeVersion: process.version,
  protectedEnvPath: protectedEnvStatus.path,
  protectedEnvLoaded: protectedEnvStatus.loaded
});

let server;
try {
  server = await createServerInstance({ env: process.env });
  const info = await server.start();
  server.app.log.info(
    `AirMesh Server listening on ${server.ctx.config.host}:${info.port} (serverId=${info.serverId}, mDNS=${info.mdns.started ? "active" : "disabled"})`
  );
} catch (err) {
  const errMsg = err?.message || String(err);
  writeBootstrapLog("error", "server.startup_failed", `Failed to start AirMesh Server: ${errMsg}`, {
    code: err?.code || null,
    protectedEnvPath: protectedEnvStatus.path,
    protectedEnvExists: protectedEnvStatus.exists,
    protectedEnvError: protectedEnvStatus.error
  });
  console.error("Failed to start AirMesh Server:", errMsg);
  process.exit(1);
}

let shuttingDown = false;
async function shutdown(signal) {
  if (shuttingDown) return;
  shuttingDown = true;
  server.app.log.info(`Received ${signal}, shutting down AirMesh Server cleanly...`);
  try {
    await server.close();
    process.exit(0);
  } catch (err) {
    writeBootstrapLog("error", "server.shutdown_failed", `Error during shutdown: ${err?.message || String(err)}`);
    console.error("Error during shutdown:", err);
    process.exit(1);
  }
}

server.onShutdownRequested(() => shutdown("IPC_ADMIN_SHUTDOWN"));
process.on("SIGINT", () => shutdown("SIGINT"));
process.on("SIGTERM", () => shutdown("SIGTERM"));

// The native Windows service signals graceful shutdown by closing the child stdin pipe.
if (process.env.AIRMESH_SERVICE_STDIN_SHUTDOWN === "1") {
  process.stdin.on("end", () => shutdown("SERVICE_STOP"));
  process.stdin.on("error", () => {});
  process.stdin.resume();
  if (typeof process.stdin.unref === "function") process.stdin.unref();
}
