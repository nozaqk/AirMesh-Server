; AirMesh Server Windows Installer (Inno Setup 6+)
; Bundles: pinned Node.js runtime, AirMesh Server core, native Qt 6 Desktop Dashboard,
; Start Menu shortcuts, and Windows Service lifecycle integration.
; Upgrades and uninstalls NEVER delete %ProgramData%\AirMeshServer user data automatically.

#ifndef MyAppVersion
  #define MyAppVersion "1.3.2"
#endif

[Setup]
AppId={{8D4F62C1-4287-4929-9F6B-74C9C1F3B82A}
AppName=AirMesh Server
AppVersion={#MyAppVersion}
AppPublisher=AirMesh
DefaultDirName={autopf}\AirMesh Server
SetupIconFile=..\..\desktop\resources\airmesh.ico
UninstallDisplayIcon={app}\desktop\airmesh-server-desktop.exe
DefaultGroupName=AirMesh Server
DisableProgramGroupPage=yes
OutputDir=..\..\dist
OutputBaseFilename=AirMesh-Server-{#MyAppVersion}-windows-x64-setup
Compression=lzma2/ultra64
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=admin
CloseApplications=yes
RestartApplications=no
SetupLogging=yes
UsePreviousAppDir=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Files]
Source: "stop-previous-service.ps1"; DestDir: "{tmp}"; Flags: dontcopy deleteafterinstall
; Staged bundle directory prepared by CI: dist\stage-windows\*
Source: "..\..\dist\stage-windows\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\AirMesh Server"; Filename: "{app}\desktop\airmesh-server-desktop.exe"
Name: "{group}\Uninstall AirMesh Server"; Filename: "{uninstallexe}"
Name: "{autodesktop}\AirMesh Server"; Filename: "{app}\desktop\airmesh-server-desktop.exe"; Tasks: desktopicon

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut for AirMesh Server"; GroupDescription: "Additional shortcuts:"
Name: "startup"; Description: "Start AirMesh Server automatically after you sign in (recommended)"; GroupDescription: "Startup:"
Name: "installservice"; Description: "Install and start AirMesh Server background Windows Service"; GroupDescription: "Background service:"

[Run]
Filename: "{app}\desktop\airmesh-server-desktop.exe"; Description: "Launch AirMesh Server"; Flags: nowait postinstall skipifsilent shellexec

[UninstallRun]
Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -Command ""Remove-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'AirMeshServerDashboard' -ErrorAction SilentlyContinue"""; Flags: runhidden waituntilterminated
Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\packaging\windows\install-service.ps1"" -Action uninstall -InstallDir ""{app}"""; Flags: runhidden waituntilterminated

[Code]
const
  RunKey = 'Software\Microsoft\Windows\CurrentVersion\Run';
  RunValueName = 'AirMeshServerDashboard';

procedure SetAutoStartPath(const AppPath: String);
begin
  RegWriteStringValue(HKCU, RunKey, RunValueName, AppPath);
end;

procedure RemoveAutoStart();
begin
  RegDeleteValue(HKCU, RunKey, RunValueName);
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  ResultCode: Integer;
  ServiceScript: string;
  PowerShellParams: string;
  StopLog: string;
  ServiceLog: string;
begin
  if CurStep = ssPostInstall then
  begin
    if WizardIsTaskSelected('startup') then
      SetAutoStartPath(ExpandConstant('{app}\desktop\airmesh-server-desktop.exe'))
    else
      RemoveAutoStart();
  end;

  if CurStep = ssInstall then
  begin
    // Stop the previous service before Inno Setup replaces the wrapper executable.
    // The script is extracted to the temp dir and logs to airmesh-stop.log there for diagnosis.
    ExtractTemporaryFile('stop-previous-service.ps1');
    StopLog := ExpandConstant('{tmp}\airmesh-stop.log');
    PowerShellParams := '-NoProfile -ExecutionPolicy Bypass -File "' +
      ExpandConstant('{tmp}\stop-previous-service.ps1') +
      '" -ServiceName AirMeshServer -InstallDir "' + ExpandConstant('{app}') +
      '" -LogPath "' + StopLog + '"';
    if not Exec(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'),
      PowerShellParams, '', SW_HIDE, ewWaitUntilTerminated, ResultCode) then
      RaiseException('Could not start PowerShell to stop the previous AirMesh Server service.');
    if ResultCode <> 0 then
      RaiseException('Could not stop the previous AirMesh Server service before upgrading. ' +
        'Stop the "AirMesh Server" service in Services (or uninstall the previous version), then run setup again. ' +
        'Details: ' + StopLog);
  end;

  if CurStep = ssPostInstall then
  begin
    ServiceScript := ExpandConstant('{app}\packaging\windows\install-service.ps1');
    ServiceLog := ExpandConstant('{commonappdata}\AirMeshServer\service-logs\install-service.log');
    if WizardIsTaskSelected('installservice') then
      PowerShellParams := '-NoProfile -ExecutionPolicy Bypass -File "' + ServiceScript +
        '" -Action install -InstallDir "' + ExpandConstant('{app}') +
        '" -LogPath "' + ServiceLog + '"'
    else
      PowerShellParams := '-NoProfile -ExecutionPolicy Bypass -File "' + ServiceScript +
        '" -Action uninstall -InstallDir "' + ExpandConstant('{app}') +
        '" -LogPath "' + ServiceLog + '"';

    // Do not hide PowerShell: its transcript is the only explanation when service
    // configuration fails, and it is also written to ServiceLog for later inspection.
    if not Exec(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'),
      PowerShellParams, '', SW_SHOWNORMAL, ewWaitUntilTerminated, ResultCode) then
      RaiseException('Could not start PowerShell to configure the AirMesh Server service.');
    if ResultCode <> 0 then
      RaiseException('AirMesh Server service configuration failed (PowerShell exit code ' +
        IntToStr(ResultCode) + ').' + #13#10#13#10 +
        'The dashboard and server files were installed. Details were written to:' + #13#10 +
        ServiceLog + #13#10#13#10 +
        'You can also open "AirMesh Server" from the Start Menu and press "Start Service", ' +
        'or start the "AirMesh Server" service from Services (services.msc).');
  end;
end;
