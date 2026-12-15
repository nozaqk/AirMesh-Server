; AirMesh Server Windows Installer (Inno Setup 6+)
; Bundles: pinned Node.js runtime, AirMesh Server core, native Qt 6 Desktop Dashboard,
; Start Menu shortcuts, and Windows Service lifecycle integration.
; Upgrades and uninstalls NEVER delete %ProgramData%\AirMeshServer user data automatically.

#ifndef MyAppVersion
  #define MyAppVersion "1.4.1"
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

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  ResultCode: Integer;
  PowerShellParams: string;
  StopLog: string;
begin
  Result := '';
  ExtractTemporaryFile('stop-previous-service.ps1');
  StopLog := ExpandConstant('{tmp}\airmesh-stop.log');
  PowerShellParams := '-NoProfile -ExecutionPolicy Bypass -File "' +
    ExpandConstant('{tmp}\stop-previous-service.ps1') +
    '" -ServiceName AirMeshServer -InstallDir "' + ExpandConstant('{app}') +
    '" -LogPath "' + StopLog + '"';
  if not Exec(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'),
    PowerShellParams, '', SW_HIDE, ewWaitUntilTerminated, ResultCode) then
    Result := 'Could not launch the service stop helper. Setup cannot safely replace running files.'
  else if ResultCode <> 0 then
    Result := 'Could not stop the previous AirMesh Server service. Details: ' + StopLog;
  if Result <> '' then Log(Result);
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  ResultCode: Integer;
  ServiceScript: string;
  PowerShellParams: string;
  ServiceLog: string;
begin
  if CurStep = ssPostInstall then
  begin
    if WizardIsTaskSelected('startup') then
      SetAutoStartPath(ExpandConstant('{app}\desktop\airmesh-server-desktop.exe'))
    else
      RemoveAutoStart();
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
    begin
      Log('Could not start PowerShell to configure the AirMesh Server service.');
      SuppressibleMsgBox('The files were installed, but the service helper could not be launched. Review ' + ServiceLog,
        mbError, MB_OK, IDOK);
    end
    else if ResultCode <> 0 then
    begin
      Log('Service configuration failed with exit code ' + IntToStr(ResultCode));
      SuppressibleMsgBox('The files were installed, but service configuration failed (exit code ' +
        IntToStr(ResultCode) + '). Review ' + ServiceLog + ' or open the dashboard and press Start Service.',
        mbError, MB_OK, IDOK);
    end;
  end;
end;
