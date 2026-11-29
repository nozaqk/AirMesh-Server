import { mkdtempSync, rmSync } from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { randomBytes } from "node:crypto";
import { createServerInstance } from "../../src/app.js";

export async function createTestServer(extraOverrides = {}) {
  const workDir = mkdtempSync(join(tmpdir(), "airmesh-test-"));
  const secret = randomBytes(48).toString("base64");

  const overrides = {
    AIRMESH_TOKEN_SECRET: secret,
    AIRMESH_HOST: "127.0.0.1",
    AIRMESH_PORT: "0",
    AIRMESH_DISPLAY_NAME: "AirMesh Test Server",
    AIRMESH_DATA_DIR: workDir,
    AIRMESH_DATABASE_PATH: join(workDir, "airmesh.sqlite"),
    AIRMESH_MEDIA_DIR: join(workDir, "media"),
    AIRMESH_BACKUP_DIR: join(workDir, "backups"),
    AIRMESH_LOG_DIR: join(workDir, "logs"),
    AIRMESH_IPC_PATH: process.platform === "win32"
      ? `\\\\.\\pipe\\airmesh-test-${process.pid}-${randomBytes(8).toString("hex")}`
      : join(workDir, "airmesh-admin.sock"),
    AIRMESH_IPC_ENABLED: "false",
    AIRMESH_MDNS_ENABLED: "false",
    AIRMESH_LOGGER: "false",
    AIRMESH_TEST_FAST_HASH: "true",
    AIRMESH_RATE_LIMIT_MAX: "1000",
    AIRMESH_AUTH_RATE_LIMIT_MAX: "20",
    ...extraOverrides
  };

  const server = await createServerInstance({ env: {}, overrides });

  return {
    workDir,
    secret,
    server,
    app: server.app,
    ctx: server.ctx,
    async listen() {
      const info = await server.start();
      const baseUrl = `http://127.0.0.1:${info.port}`;
      const wsUrl = `ws://127.0.0.1:${info.port}/api/v1/events`;
      return { ...info, baseUrl, wsUrl };
    },
    async cleanup() {
      await server.close();
      rmSync(workDir, { recursive: true, force: true });
    }
  };
}
