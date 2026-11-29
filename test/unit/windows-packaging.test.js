import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
const read = (rel) => readFileSync(join(root, rel), "utf8");

test("Windows WinSW service loads the protected env file via DOTENV_CONFIG_PATH, not --env-file", () => {
  const xml = read("packaging/windows/AirMeshServer.xml");
  assert.match(xml, /<env name="DOTENV_CONFIG_PATH" value="C:\\ProgramData\\AirMeshServer\\server\.env" \/>/);
  assert.doesNotMatch(xml, /--env-file/);
  assert.match(xml, /<arguments>"%BASE%\\server\\src\\server\.js"<\/arguments>/);
});

test("Windows desktop embeds the elevation manifest once via the linker, not as a compiled RT_MANIFEST", () => {
  const cmake = read("desktop/CMakeLists.txt");
  assert.match(cmake, /\/MANIFEST:EMBED/);
  assert.match(cmake, /\/MANIFESTINPUT:\$\{CMAKE_CURRENT_SOURCE_DIR\}\/airmesh-server-desktop\.manifest/);
  // Only the icon-only resource file may be compiled; it must not carry a manifest.
  const rc = read("desktop/airmesh-server-desktop.rc");
  assert.match(rc, /IDI_ICON1 ICON "resources\/airmesh\.ico"/);
  assert.doesNotMatch(rc, /RT_MANIFEST|\b24\b/);
});

test("Windows desktop manifest requests administrator elevation for service control", () => {
  const manifest = read("desktop/airmesh-server-desktop.manifest");
  assert.match(manifest, /requestedExecutionLevel level="requireAdministrator"/);
});

test("Windows linker UAC level matches the embedded manifest to avoid mt.exe C1010001", () => {
  const cmake = read("desktop/CMakeLists.txt");
  assert.match(cmake, /\/MANIFESTUAC:level='requireAdministrator' uiAccess='false'/);
});

test("Windows upgrade stops the previous service via the logged stop script, not an inline command", () => {
  const iss = read("packaging/windows/airmesh-server.iss");
  const script = read("packaging/windows/stop-previous-service.ps1");
  assert.match(iss, /Source: "stop-previous-service\.ps1"; DestDir: "\{tmp\}"; Flags: dontcopy/);
  assert.match(iss, /ExtractTemporaryFile\('stop-previous-service\.ps1'\)/);
  assert.match(iss, /-ServiceName AirMeshServer/);
  assert.match(iss, /airmesh-stop\.log/);
  assert.match(script, /sc\.exe stop/);
  assert.match(script, /Stop-Process -Id/);
  assert.match(script, /exit 2/);
});

test("Windows app icon is embedded in the desktop exe and used by the installer", () => {
  const cmake = read("desktop/CMakeLists.txt");
  const iss = read("packaging/windows/airmesh-server.iss");
  assert.match(cmake, /target_sources\(airmesh-server-desktop PRIVATE airmesh-server-desktop\.rc\)/);
  assert.match(iss, /SetupIconFile=\.\.\\\.\.\\desktop\\resources\\airmesh\.ico/);
  assert.match(iss, /Flags: nowait postinstall skipifsilent shellexec/);
});

test("Cross-platform service recovery, IPC diagnostics, and bundle alignment are enforced", () => {
  const xml = read("packaging/windows/AirMeshServer.xml");
  const onfailures = xml.match(/<onfailure\s+action="restart"/g) || [];
  assert.ok(onfailures.length >= 3, "WinSW should configure at least 3 restart recovery actions");

  const ipcCpp = read("desktop/src/IpcClient.cpp");
  assert.match(ipcCpp, /QLocalSocket::ServerNotFoundError/);
  assert.match(ipcCpp, /AirMesh Server background service is not running yet/);

  const plist = read("packaging/macos/com.airmesh.server.plist");
  assert.match(plist, /\/Applications\/AirMesh Server\.app\/Contents\/Resources\/start-server\.sh/);

  const startSh = read("packaging/macos/start-server.sh");
  assert.match(startSh, /DOTENV_CONFIG_PATH/);
  assert.doesNotMatch(startSh, /--env-file=/);

  const releaseYml = read(".github/workflows/release.yml");
  assert.match(releaseYml, /AirMesh Server\.app/);
  assert.match(releaseYml, /stage-qt-runtime\.sh/);
  assert.match(releaseYml, /--latest/);
});

test("installer preserves the service script's diagnostics instead of discarding them", () => {
  const iss = read("packaging/windows/airmesh-server.iss");
  // A failure must point at a real log file, not a fictional "installer log".
  assert.match(iss, /ServiceLog := ExpandConstant\('\{commonappdata\}\\AirMeshServer\\service-logs\\install-service\.log'\)/);
  assert.match(iss, /-LogPath "' \+ ServiceLog \+ '"/);
  // Do not hide PowerShell: its transcript explains any service configuration failure.
  assert.match(iss, /SW_SHOWNORMAL, ewWaitUntilTerminated/);
  // The stop pre-step may stay hidden; the service configuration step must not.
  const postInstallBlock = iss.slice(iss.indexOf("ServiceLog :="));
  assert.doesNotMatch(postInstallBlock, /SW_HIDE/);
  assert.match(iss, /IntToStr\(ResultCode\)/);
  assert.match(iss, /SetupLogging=yes/);
});

test("service script logs every step and never exits nonzero without a reason", () => {
  const script = read("packaging/windows/install-service.ps1");
  assert.match(script, /\[string\]\$LogPath = ""/);
  assert.match(script, /function Write-Diag/);
  assert.match(script, /function Test-Elevated/);
  // The action switch must run inside a try/catch that records the failure.
  assert.match(script, /try \{\s*switch \(\$Action\)/);
  assert.match(script, /catch \{\s*Write-Diag "FAILED: /);
  assert.match(script, /exit 1/);
});

test("reinstalling an already-registered service waits out SCM marked-for-deletion", () => {
  const script = read("packaging/windows/install-service.ps1");
  assert.match(script, /ERROR_SERVICE_MARKED_FOR_DELETE|marked for deletion/);
  assert.match(script, /sc\.exe query \$ServiceName/);
  // Both the service object and the SCM record must be gone before re-creating it.
  assert.match(script, /\$serviceGone/);
  assert.match(script, /\$recordGone/);
});

test("desktop Start Service repairs a registered service that will not start", () => {
  const cpp = read("desktop/src/ServiceController.cpp");
  // Must not only self-heal when the service is absent.
  assert.match(cpp, /runInstallScript\(installScript, installRoot, outputMessage, &startOutput\)/);
  assert.match(cpp, /if \(started && waitForLocalIpc/);
  assert.match(cpp, /bool ServiceController::waitForLocalIpc/);
  assert.match(cpp, /connectToServer\(QStringLiteral\("airmesh-server-admin"\)\)/);
});

test("desktop start uses a timeout long enough for a service reinstall", () => {
  const cpp = read("desktop/src/ServiceController.cpp");
  const header = read("desktop/src/ServiceController.h");
  assert.match(header, /int timeoutMs = 30000/);
  assert.match(cpp, /180000/);
});

test("dashboard log panel reads the installer's own service transcript", () => {
  const cpp = read("desktop/src/ServiceController.cpp");
  assert.match(cpp, /install-service\.log/);
  // The empty state must list every path that was checked.
  assert.match(cpp, /message\.append\(QStringLiteral\("  %1"\)/);
});

test("service diagnostics never fail the script they are diagnosing", () => {
  const script = read("packaging/windows/install-service.ps1");
  const tailFn = script.slice(script.indexOf("function Write-LogTail"), script.indexOf("function Invoke-WinSw"));
  // Reading a log the service still holds must be caught, not abort diagnostics.
  assert.match(tailFn, /try \{/);
  assert.match(tailFn, /could not read this log/);
  const diagFn = script.slice(script.indexOf("function Write-ServiceFailureDiagnostics"), script.indexOf("function Remove-ExistingService"));
  assert.match(diagFn, /sc\.exe diagnostics unavailable/);
  // Never let a failing sc.exe query terminate the diagnostics.
  assert.match(diagFn, /\$ErrorActionPreference = "SilentlyContinue"/);
});

test("service script never pipes native stderr under ErrorActionPreference=Stop", () => {
  const script = read("packaging/windows/install-service.ps1");
  // PowerShell 5.1 turns 'native 2>&1' into a terminating NativeCommandError when
  // $ErrorActionPreference is 'Stop'. "Service does not exist" is expected output in
  // the removal wait, so that pattern would always throw instead of reporting "gone".
  const code = script
    .split("\n")
    .filter((line) => !line.trim().startsWith("#"))
    .join("\n");
  assert.doesNotMatch(code, /&\s*sc\.exe[^\n]*2>&1/);
  assert.match(script, /function Test-ServiceRecordPresent/);
  assert.match(script, /& sc\.exe query \$ServiceName \*> \$null/);
  assert.match(script, /\$recordGone = -not \(Test-ServiceRecordPresent\)/);
});

test("upgrade keeps data-directory ACLs intact for a service that is still holding logs", () => {
  const script = read("packaging/windows/install-service.ps1");
  const aclBlock = script.slice(script.indexOf("Restrict the database"), script.indexOf("function Wait-ServiceAndIpcReady"));
  // Grant before removing inheritance: a single /inheritance:r ... /T /C pass strips
  // inherited access from a locked log file and then cannot add the grant, leaving the
  // file inaccessible to LocalSystem itself (WIN32_EXIT_CODE 1064 + access-denied logs).
  const grantIndex = aclBlock.indexOf('"/grant:r"');
  const inheritIndex = aclBlock.indexOf('"/inheritance:r"');
  assert.ok(grantIndex >= 0 && inheritIndex >= 0);
  assert.ok(grantIndex < inheritIndex, "explicit grant must be applied before inheritance is removed");
  // native stderr must not be able to terminate the script
  assert.match(script, /function Invoke-Icacls/);
  // The only direct icacls invocation must be the guarded one inside Invoke-Icacls.
  const directCalls = (script.match(/& icacls\.exe/g) || []).length;
  assert.equal(directCalls, 1, "icacls must only be called through Invoke-Icacls");
  assert.match(script, /\$null = & icacls\.exe @Arguments \*>&1/);
});

test("service diagnostics fall back to the event log when files are unreadable", () => {
  const script = read("packaging/windows/install-service.ps1");
  assert.match(script, /Get-WinEvent -FilterHashtable/);
  assert.match(script, /ProviderName = "Service Control Manager"/);
});
