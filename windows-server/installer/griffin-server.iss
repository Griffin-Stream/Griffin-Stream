; Inno Setup script for Griffin Stream Server
; Build with: iscc griffin-server.iss  (or via windows-server\build-release.ps1)
;
; Design notes:
; - Installs PER-USER into %LOCALAPPDATA%\GriffinStream so the server can write its
;   runtime files (server.pfx, authorized_keys.json, etc.) next to the exe
;   WITHOUT any code changes and WITHOUT requiring administrator rights.
; - The Windows Firewall rules (TCP 8888 + UDP 8889) are the only step that needs elevation;
;   applied once after files are installed via a single UAC prompt (hidden netsh helper).
; - In-app updates launch this Setup with /VERYSILENT; AppMutex + CloseApplications
;   coordinate a clean replace without force-close dialogs when the app exits first.

#define AppName "Griffin Stream Server"
#define AppPublisher "Griffin Stream"
#define AppExeName "Server.exe"
#define AppUrl "https://griffinstream.app"
; AppVersion can be overridden from the command line: iscc /DAppVersion=1.0.0 ...
#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif
; SourceDir is the published, self-contained server folder. Override with /DSourceDir=...
#ifndef SourceDir
  #define SourceDir "..\..\dist\server"
#endif

[Setup]
AppId={{8F3B2E1C-7A4D-4C9E-9B2A-2D6E5C1A9B07}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher={#AppPublisher}
AppPublisherURL={#AppUrl}
AppSupportURL={#AppUrl}
AppUpdatesURL={#AppUrl}/download
AppContact=griffinstream.app@gmail.com
AppCopyright=Copyright (C) 2026 {#AppPublisher}
AppComments=Low-latency remote desktop server for the Griffin Stream Android app.
VersionInfoVersion={#AppVersion}
VersionInfoCompany={#AppPublisher}
VersionInfoProductName={#AppName}
VersionInfoDescription={#AppName} Setup
VersionInfoCopyright=Copyright (C) 2026 {#AppPublisher}
DefaultDirName={localappdata}\GriffinStream
DefaultGroupName=Griffin Stream
DisableProgramGroupPage=yes
DisableWelcomePage=no
PrivilegesRequired=lowest
OutputDir=..\..\dist
OutputBaseFilename=GriffinStreamServer-Setup
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
WizardSizePercent=110
SetupIconFile=griffin.ico
WizardImageFile=wizard-large.bmp
WizardSmallImageFile=wizard-small.bmp
LicenseFile=LICENSE.txt
UninstallDisplayName={#AppName}
UninstallDisplayIcon={app}\griffin.ico
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
; Match Mutex created in Server Program.cs.
AppMutex=Local\GriffinStreamServer
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
; Desktop/startup stay optional (unchecked). Firewall is checked by default so phones can
; Connect (TCP 8888) and Find PCs (UDP 8889); the user can uncheck it before install.
Name: "desktopicon"; Description: "Create a desktop shortcut (optional)"; GroupDescription: "Optional shortcuts:"; Flags: unchecked
Name: "startup"; Description: "Start Griffin Stream Server automatically when I sign in (optional)"; GroupDescription: "Optional startup:"; Flags: unchecked
Name: "firewall"; Description: "Allow phone connections in Windows Firewall (TCP 8888 + UDP 8889) - recommended so phones on your Wi-Fi can find and connect to this PC (requires administrator approval)"; GroupDescription: "Network access:";

[Files]
; Bundles the entire self-contained publish output (Server.exe, .NET runtime, ffmpeg.exe, DLLs).
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "griffin.ico"; DestDir: "{app}"; Flags: ignoreversion
Source: "firewall-allow.vbs"; DestDir: "{app}"; Flags: ignoreversion
Source: "firewall-remove.vbs"; DestDir: "{app}"; Flags: ignoreversion
Source: "firewall-allow.cmd"; DestDir: "{app}"; Flags: ignoreversion
Source: "firewall-remove.cmd"; DestDir: "{app}"; Flags: ignoreversion
Source: "firewall-allow.ps1"; DestDir: "{app}"; Flags: ignoreversion
Source: "firewall-remove.ps1"; DestDir: "{app}"; Flags: ignoreversion
; Install README but do not auto-open (no isreadme - that defaults the Finished checkbox on).
Source: "README-SERVER.txt"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{group}\Griffin Stream Server"; Filename: "{app}\{#AppExeName}"; IconFilename: "{app}\griffin.ico"
Name: "{group}\Griffin Stream Website"; Filename: "{#AppUrl}"
Name: "{group}\Uninstall Griffin Stream Server"; Filename: "{uninstallexe}"
Name: "{userdesktop}\Griffin Stream Server"; Filename: "{app}\{#AppExeName}"; IconFilename: "{app}\griffin.ico"; Tasks: desktopicon

[Registry]
; Optional per-user autostart (no elevation needed). Removed automatically on uninstall.
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "GriffinStreamServer"; ValueData: """{app}\{#AppExeName}"""; Flags: uninsdeletevalue; Tasks: startup

[Run]
; Optional README open - unchecked by default (first-time users are not pushed into Notepad).
Filename: "{app}\README-SERVER.txt"; Description: "View README (optional)"; \
  Flags: postinstall shellexec skipifsilent skipifdoesntexist unchecked
; Launch after Finish. Checked by default. Firewall is applied earlier (see [Code]) so it
; cannot block or replace this step, and no second firewall checkbox appears here.
Filename: "{app}\{#AppExeName}"; Description: "Launch Griffin Stream Server now"; \
  Flags: nowait postinstall skipifsilent; WorkingDir: "{app}"

[UninstallDelete]
; Remove runtime-generated leftovers the installer doesn't track. User data (paired devices +
; license) is handled separately by the uninstall prompt in [Code] below.
Type: filesandordirs; Name: "{app}\logs"
Type: files; Name: "{app}\crash_log.txt"
Type: dirifempty; Name: "{app}"

[Code]
function RunFirewallHelperElevated(const HelperFileName: String): Boolean;
var
  ResultCode: Integer;
  Helper: String;
  Params: String;
begin
  // Elevate wscript with //B (batch/no UI). VBS runs netsh with window style 0 so no
  // console/PowerShell flash — ShellExec(SW_HIDE) alone does not hide elevated .cmd consoles.
  Result := False;
  Helper := ExpandConstant('{app}\' + HelperFileName);
  if not FileExists(Helper) then
  begin
    Log(HelperFileName + ' missing; skipping firewall helper');
    Exit;
  end;

  Params := ExpandConstant('//B //Nologo "' + Helper + '"');
  if not ShellExec('runas', ExpandConstant('{sys}\wscript.exe'), Params,
       ExpandConstant('{app}'), SW_HIDE, ewWaitUntilTerminated, ResultCode) then
  begin
    Log('Firewall elevation cancelled or failed for ' + HelperFileName);
    Exit;
  end;
  if ResultCode <> 0 then
    Log(HelperFileName + ' exited with code ' + IntToStr(ResultCode));
  Result := ResultCode = 0;
end;

procedure ApplyFirewallRules;
begin
  // One UAC prompt after files are on disk. Cancel/failure is non-fatal —
  // the GUI "Allow phone connections" button can retry.
  if not WizardIsTaskSelected('firewall') then
    Exit;
  RunFirewallHelperElevated('firewall-allow.vbs');
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssPostInstall then
    ApplyFirewallRules;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usUninstall then
  begin
    // Best-effort removal of firewall rules (single UAC, no console). Ignore cancel/failure.
    RunFirewallHelperElevated('firewall-remove.vbs');

    // Offer a full clean wipe. The ViGEmBus gamepad driver is a separate, shared kernel driver we
    // never installed, so it is intentionally left in place (removing it could break other apps).
    if MsgBox(
      'Also remove your paired devices and Pro license from this PC?' + #13#10 + #13#10 +
      'Choose No if you plan to reinstall and want to keep your pairings and license.',
      mbConfirmation, MB_YESNO) = IDYES then
    begin
      DeleteFile(ExpandConstant('{app}\server.pfx'));
      DeleteFile(ExpandConstant('{app}\server.pfx.dpapi'));
      DeleteFile(ExpandConstant('{app}\authorized_keys.json'));
      DeleteFile(ExpandConstant('{app}\authorized_keys.txt')); // legacy
      DeleteFile(ExpandConstant('{app}\password.hash'));
      // License cache lives in the Roaming profile, not the install folder.
      DelTree(ExpandConstant('{userappdata}\GriffinStream'), True, True, True);
    end;
  end;
end;
