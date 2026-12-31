; Builds GuildBankSync-Setup.exe with Inno Setup. Run app/build-installer.ps1 rather than this directly.
; Installs for the current Windows user only, so it never asks for administrator rights.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif

[Setup]
; Never change AppId: it's how a new version finds and replaces the old one.
AppId={{6D0B1C52-7A53-4E0B-9C1E-5B0F6A2E7D41}
AppName=Guild Bank Sync
AppVersion={#AppVersion}
AppPublisher=Guild Bank Sync
AppPublisherURL=https://github.com/mwdennis/guild-bank
DefaultDirName={autopf}\Guild Bank Sync
DisableDirPage=yes
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
MinVersion=10.0
OutputDir=bin
OutputBaseFilename=GuildBankSync-Setup
SetupIconFile=app.ico
UninstallDisplayName=Guild Bank Sync
UninstallDisplayIcon={app}\GuildBankSync.exe
WizardStyle=modern
Compression=lzma2
SolidCompression=yes
; The code below closes the app itself, wherever it's running from.
CloseApplications=no

[Tasks]
Name: startup; Description: "Start with Windows (recommended)"

[Files]
Source: "bin\Release\net48\GuildBankSync.exe"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\Guild Bank Sync"; Filename: "{app}\GuildBankSync.exe"

[Registry]
; The same entry the app's own "Start with Windows" box uses. This also moves it over from an older
; copy that was run from somewhere else.
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "GuildBankSync"; ValueData: """{app}\GuildBankSync.exe"" --hidden"; Tasks: startup

[Run]
Filename: "{app}\GuildBankSync.exe"; Description: "Open Guild Bank Sync"; Flags: nowait postinstall skipifsilent

[Code]
const
  RunKey = 'Software\Microsoft\Windows\CurrentVersion\Run';

procedure CloseApp;
var
  Code: Integer;
begin
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /IM GuildBankSync.exe', '', SW_HIDE, ewWaitUntilTerminated, Code);
  Sleep(500);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  CloseApp;
  Result := '';
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if (CurStep = ssPostInstall) and not WizardIsTaskSelected('startup') then
    RegDeleteValue(HKEY_CURRENT_USER, RunKey, 'GuildBankSync');
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usUninstall then
    CloseApp;
  if CurUninstallStep = usPostUninstall then
  begin
    RegDeleteValue(HKEY_CURRENT_USER, RunKey, 'GuildBankSync');
    { Settings, including the key that connects this PC to the website. }
    DelTree(ExpandConstant('{userappdata}\GuildBankSync'), True, True, True);
  end;
end;
