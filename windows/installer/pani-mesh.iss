#ifndef MyAppVersion
  #define MyAppVersion "1.4.0"
#endif
#ifndef MyAppArch
  #define MyAppArch "x64"
#endif
#ifndef MySourceDir
  #define MySourceDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef MyOutputDir
  #define MyOutputDir "..\..\dist"
#endif

[Setup]
AppId={{8E5F3E21-4B9A-4D7C-9A6E-2C1B7E8F9042}
AppName=Pani Mesh
AppVersion={#MyAppVersion}
AppPublisher=Pani Mesh
AppPublisherURL=https://github.com/reza-1985/pani-mesh
AppSupportURL=https://github.com/reza-1985/pani-mesh/issues
DefaultDirName={autopf}\Pani Mesh
DefaultGroupName=Pani Mesh
DisableProgramGroupPage=yes
PrivilegesRequired=admin
OutputDir={#MyOutputDir}
OutputBaseFilename=pani-mesh-{#MyAppVersion}-windows-{#MyAppArch}-setup
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\pani-mesh.exe
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=force
RestartApplications=no
#if MyAppArch == "arm64"
ArchitecturesInstallIn64BitMode=arm64
ArchitecturesAllowed=arm64
#else
ArchitecturesInstallIn64BitMode=x64compatible
ArchitecturesAllowed=x64compatible
#endif

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#MySourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Pani Mesh"; Filename: "{sys}\schtasks.exe"; Parameters: "/Run /TN ""PaniMesh"""; WorkingDir: "{app}"; IconFilename: "{app}\pani-mesh.exe"; Comment: "Launch Pani Mesh"
Name: "{autodesktop}\Pani Mesh"; Filename: "{sys}\schtasks.exe"; Parameters: "/Run /TN ""PaniMesh"""; WorkingDir: "{app}"; IconFilename: "{app}\pani-mesh.exe"; Tasks: desktopicon; Comment: "Launch Pani Mesh"

[Run]
; Create a highest-privilege scheduled task once during setup so launching Pani Mesh
; from its Desktop/Start Menu shortcut never asks for manual "Run as administrator".
Filename: "{sys}\schtasks.exe"; Parameters: "/Create /TN ""PaniMesh"" /TR ""\""{app}\pani-mesh.exe\"""" /SC ONCE /ST 00:00 /RL HIGHEST /F"; Flags: runhidden waituntilterminated
; Allow launching and staying alive on laptop battery, and disable the 72h execution limit.
Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -Command ""Set-ScheduledTask -TaskName 'PaniMesh' -Settings (New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Seconds 0) -MultipleInstances IgnoreNew)"""; Flags: runhidden waituntilterminated
Filename: "{sys}\schtasks.exe"; Parameters: "/Run /TN ""PaniMesh"""; Description: "{cm:LaunchProgram,Pani Mesh}"; Flags: nowait postinstall skipifsilent runhidden

[UninstallRun]
Filename: "{sys}\taskkill.exe"; Parameters: "/F /IM pani-mesh.exe /T"; Flags: runhidden; RunOnceId: "KillPaniMesh"
Filename: "{sys}\taskkill.exe"; Parameters: "/F /IM bpb-core.exe /T"; Flags: runhidden; RunOnceId: "KillPaniMeshCore"
Filename: "{sys}\taskkill.exe"; Parameters: "/F /IM bpb-psiphon.exe /T"; Flags: runhidden; RunOnceId: "KillPaniMeshPsiphon"
Filename: "{sys}\schtasks.exe"; Parameters: "/Delete /TN ""PaniMesh"" /F"; Flags: runhidden; RunOnceId: "DeletePaniMeshTask"

[Code]
function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  ResultCode: Integer;
begin
  { Force-close running Pani Mesh (including system tray) and its helper processes before replacing files. }
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /IM pani-mesh.exe /T', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /IM bpb-core.exe /T', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /IM bpb-psiphon.exe /T', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Sleep(500);
  Result := '';
end;
