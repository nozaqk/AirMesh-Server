import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, writeFileSync, rmSync } from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
import {
  resolveProtectedEnvFile,
  resolveBootstrapLogDir,
  loadProtectedEnv
} from "../../src/config/protectedEnv.js";

test("Windows resolves server.env inside the protected ProgramData directory", () => {
  assert.equal(
    resolveProtectedEnvFile({ ProgramData: "C:\\ProgramData" }, "win32"),
    "C:\\ProgramData\\AirMeshServer\\server.env"
  );
});

test("Windows falls back to the default ProgramData location when the variable is missing", () => {
  assert.equal(resolveProtectedEnvFile({}, "win32"), "C:\\ProgramData\\AirMeshServer\\server.env");
});

test("an explicit DOTENV_CONFIG_PATH or AIRMESH_ENV_FILE takes precedence", () => {
  assert.equal(resolveProtectedEnvFile({ DOTENV_CONFIG_PATH: "/x/a.env" }, "linux"), "/x/a.env");
  assert.equal(resolveProtectedEnvFile({ AIRMESH_ENV_FILE: "/x/b.env" }, "linux"), "/x/b.env");
});

test("Linux and macOS return no protected file (systemd or launchd supplies the variables)", () => {
  assert.equal(resolveProtectedEnvFile({}, "linux"), null);
  assert.equal(resolveProtectedEnvFile({}, "darwin"), null);
});

test("loadProtectedEnv loads CRLF env files and never overrides existing variables", () => {
  const dir = mkdtempSync(join(tmpdir(), "am-env-"));
  const file = join(dir, "server.env");
  writeFileSync(file, "AM_TEST_SECRET=from-file-value-xxxxxxxxxxxxxxxxxxxxxxxx\r\nAM_TEST_NAME=AirMesh Local Server\r\n");
  try {
    const env = { DOTENV_CONFIG_PATH: file, AM_TEST_NAME: "explicit" };
    const before = process.env.AM_TEST_SECRET;
    delete process.env.AM_TEST_SECRET;
    const result = loadProtectedEnv(env, "linux");
    assert.equal(result.loaded, true);
    assert.equal(process.env.AM_TEST_SECRET, "from-file-value-xxxxxxxxxxxxxxxxxxxxxxxx");
    assert.equal(process.env.AM_TEST_NAME, "AirMesh Local Server");
    if (before !== undefined) process.env.AM_TEST_SECRET = before;
    delete process.env.AM_TEST_SECRET;
    delete process.env.AM_TEST_NAME;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("loadProtectedEnv decodes UTF-8 BOM and UTF-16LE BOM env files accurately", () => {
  const dir = mkdtempSync(join(tmpdir(), "am-env-bom-"));
  const utf8BomFile = join(dir, "utf8bom.env");
  const utf16LeFile = join(dir, "utf16le.env");
  try {
    const body = "AM_BOM_KEY=secret-value-with-at-least-32-characters!!\r\n";
    writeFileSync(utf8BomFile, Buffer.concat([Buffer.from([0xef, 0xbb, 0xbf]), Buffer.from(body, "utf8")]));
    writeFileSync(utf16LeFile, Buffer.concat([Buffer.from([0xff, 0xfe]), Buffer.from(body, "utf16le")]));

    delete process.env.AM_BOM_KEY;
    const r1 = loadProtectedEnv({ DOTENV_CONFIG_PATH: utf8BomFile }, "linux");
    assert.equal(r1.loaded, true);
    assert.equal(process.env.AM_BOM_KEY, "secret-value-with-at-least-32-characters!!");

    delete process.env.AM_BOM_KEY;
    const r2 = loadProtectedEnv({ DOTENV_CONFIG_PATH: utf16LeFile }, "linux");
    assert.equal(r2.loaded, true);
    assert.equal(process.env.AM_BOM_KEY, "secret-value-with-at-least-32-characters!!");
    delete process.env.AM_BOM_KEY;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("resolveBootstrapLogDir honors AIRMESH_LOG_DIR, AIRMESH_DATA_DIR, and OS defaults", () => {
  assert.match(resolveBootstrapLogDir({ AIRMESH_LOG_DIR: "/tmp/custom-logs" }, "linux"), /custom-logs$/);
  assert.match(resolveBootstrapLogDir({ AIRMESH_DATA_DIR: "/tmp/custom-data" }, "linux"), /custom-data[\\/]logs$/);
  assert.equal(
    resolveBootstrapLogDir({ ProgramData: "C:\\ProgramData" }, "win32"),
    "C:\\ProgramData\\AirMeshServer\\logs"
  );
});

test("loadProtectedEnv reports a missing file without failing startup", () => {
  const result = loadProtectedEnv({ DOTENV_CONFIG_PATH: "/nonexistent/server.env" }, "linux");
  assert.deepEqual(result, { path: "/nonexistent/server.env", exists: false, loaded: false, error: "file not found" });
});
