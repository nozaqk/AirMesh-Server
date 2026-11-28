import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
const read = (rel) => readFileSync(join(root, rel), "utf8");

test("Windows WinSW service loads the protected env file via DOTENV_CONFIG_PATH, not --env-file", () => {
  const xml = read("packaging/windows/BitVoidServer.xml");
  assert.match(xml, /<env name="DOTENV_CONFIG_PATH" value="C:\\ProgramData\\BitVoidServer\\server\.env" \/>/);
  assert.doesNotMatch(xml, /--env-file/);
  assert.match(xml, /<arguments>"%BASE%\\server\\src\\server\.js"<\/arguments>/);
});

test("Windows desktop embeds the elevation manifest once via the linker, not as a compiled RT_MANIFEST", () => {
  const cmake = read("desktop/CMakeLists.txt");
  assert.match(cmake, /\/MANIFEST:EMBED/);
  assert.match(cmake, /\/MANIFESTINPUT:\$\{CMAKE_CURRENT_SOURCE_DIR\}\/bitvoid-server-desktop\.manifest/);
  // Only the icon-only resource file may be compiled; it must not carry a manifest.
  const rc = read("desktop/bitvoid-server-desktop.rc");
  assert.match(rc, /IDI_ICON1 ICON "resources\/airmesh\.ico"/);
  assert.doesNotMatch(rc, /RT_MANIFEST|\b24\b/);
});

test("Windows desktop manifest requests administrator elevation for service control", () => {
  const manifest = read("desktop/bitvoid-server-desktop.manifest");
  assert.match(manifest, /requestedExecutionLevel level="requireAdministrator"/);
});

test("Windows linker UAC level matches the embedded manifest to avoid mt.exe C1010001", () => {
  const cmake = read("desktop/CMakeLists.txt");
  assert.match(cmake, /\/MANIFESTUAC:level='requireAdministrator' uiAccess='false'/);
});

test("Windows upgrade stops the previous service via the logged stop script, not an inline command", () => {
  const iss = read("packaging/windows/bitvoid-server.iss");
  const script = read("packaging/windows/stop-previous-service.ps1");
  assert.match(iss, /Source: "stop-previous-service\.ps1"; DestDir: "\{tmp\}"; Flags: dontcopy/);
  assert.match(iss, /ExtractTemporaryFile\('stop-previous-service\.ps1'\)/);
  assert.match(iss, /-ServiceName BitVoidServer/);
  assert.match(iss, /airmesh-stop\.log/);
  assert.match(script, /sc\.exe stop/);
  assert.match(script, /Stop-Process -Id/);
  assert.match(script, /exit 2/);
});

test("Windows app icon is embedded in the desktop exe and used by the installer", () => {
  const cmake = read("desktop/CMakeLists.txt");
  const iss = read("packaging/windows/bitvoid-server.iss");
  assert.match(cmake, /target_sources\(bitvoid-server-desktop PRIVATE bitvoid-server-desktop\.rc\)/);
  assert.match(iss, /SetupIconFile=\.\.\\\.\.\\desktop\\resources\\airmesh\.ico/);
  assert.match(iss, /Flags: nowait postinstall skipifsilent shellexec/);
});

test("Cross-platform service recovery, IPC diagnostics, and bundle alignment are enforced", () => {
  const xml = read("packaging/windows/BitVoidServer.xml");
  const onfailures = xml.match(/<onfailure\s+action="restart"/g) || [];
  assert.ok(onfailures.length >= 3, "WinSW should configure at least 3 restart recovery actions");

  const ipcCpp = read("desktop/src/IpcClient.cpp");
  assert.match(ipcCpp, /QLocalSocket::ServerNotFoundError/);
  assert.match(ipcCpp, /AirMesh Server background service is not running yet/);

  const plist = read("packaging/macos/com.bitvoid.server.plist");
  assert.match(plist, /\/Applications\/AirMesh Server\.app\/Contents\/Resources\/start-server\.sh/);

  const startSh = read("packaging/macos/start-server.sh");
  assert.match(startSh, /DOTENV_CONFIG_PATH/);
  assert.doesNotMatch(startSh, /--env-file=/);

  const releaseYml = read(".github/workflows/release.yml");
  assert.match(releaseYml, /AirMesh Server\.app/);
  assert.match(releaseYml, /stage-qt-runtime\.sh/);
  assert.match(releaseYml, /--latest/);
});
