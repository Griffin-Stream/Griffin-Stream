; Inno Setup script for Griffin Stream Server
; Build with: iscc griffin-server.iss  (or via windows-server\build-release.ps1)
;
; Design notes:
; - Setup elevates once (PrivilegesRequired=admin) so Windows Firewall rules can be
;   applied with hidden netsh under that same elevation — no PowerShell / WScript UAC.
; - App files still install to %LOCALAPPDATA%\GriffinStream so Server.exe can write
;   runtime files (server.pfx, authorized_keys.json) next to the exe without running elevated.
; - Post-install Launch uses runasoriginaluser so the server starts as the normal user
;   (DPAPI CurrentUser cert storage, no unnecessary admin token).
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
; Elevate Setup once (commercial pattern). Firewall uses that elevation via hidden netsh.
; Per-user install dir + HKCU autostart are intentional (writable runtime next to exe).
PrivilegesRequired=admin
UsedUserAreasWarning=no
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
Name: "firewall"; Description: "Allow phone connections in Windows Firewall (TCP 8888 + UDP 8889) - recommended so phones on your Wi-Fi can find and connect to this PC"; GroupDescription: "Network access:";

[Files]
; Bundles the entire self-contained publish output (Server.exe, .NET runtime, ffmpeg.exe, DLLs).
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "griffin.ico"; DestDir: "{app}"; Flags: ignoreversion
; GUI "Allow phone connections" retry (elevates this .cmd once if install firewall was skipped).
Source: "firewall-allow.cmd"; DestDir: "{app}"; Flags: ignoreversion
Source: "firewall-remove.cmd"; DestDir: "{app}"; Flags: ignoreversion
; Install README but do not auto-open (no isreadme - that defaults the Finished checkbox on).
Source: "README-SERVER.txt"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{group}\Griffin Stream Server"; Filename: "{app}\{#AppExeName}"; IconFilename: "{app}\griffin.ico"
Name: "{group}\Griffin Stream Website"; Filename: "{#AppUrl}"
Name: "{group}\Uninstall Griffin Stream Server"; Filename: "{uninstallexe}"
Name: "{userdesktop}\Griffin Stream Server"; Filename: "{app}\{#AppExeName}"; IconFilename: "{app}\griffin.ico"; Tasks: desktopicon

[Registry]
; Optional per-user autostart. Removed automatically on uninstall.
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "GriffinStreamServer"; ValueData: """{app}\{#AppExeName}"""; Flags: uninsdeletevalue; Tasks: startup

[Run]
; Optional README open - unchecked by default (first-time users are not pushed into Notepad).
Filename: "{app}\README-SERVER.txt"; Description: "View README (optional)"; \
  Flags: postinstall shellexec skipifsilent skipifdoesntexist unchecked runasoriginaluser
; Launch as the normal (non-elevated) user so DPAPI / per-user state stays correct.
Filename: "{app}\{#AppExeName}"; Description: "Launch Griffin Stream Server now"; \
  Flags: nowait postinstall skipifsilent runasoriginaluser; WorkingDir: "{app}"

[UninstallRun]
; Setup/uninstall are already elevated — remove rules with hidden netsh (no scripts).
Filename: "{sys}\netsh.exe"; \
  Parameters: "advfirewall firewall delete rule name=""Griffin Stream Server (TCP 8888)"""; \
  Flags: runhidden; RunOnceId: "RemoveGriffinFwTcp"
Filename: "{sys}\netsh.exe"; \
  Parameters: "advfirewall firewall delete rule name=""Griffin Stream Server (UDP 8889)"""; \
  Flags: runhidden; RunOnceId: "RemoveGriffinFwUdp"
Filename: "{sys}\netsh.exe"; \
  Parameters: "advfirewall firewall delete rule name=""Griffin Stream Server"""; \
  Flags: runhidden; RunOnceId: "RemoveGriffinFwLegacy"

[UninstallDelete]
; Remove runtime-generated leftovers the installer doesn't track. User data (paired devices +
; license) is handled separately by the uninstall prompt in [Code] below.
Type: filesandordirs; Name: "{app}\logs"
Type: files; Name: "{app}\crash_log.txt"
Type: dirifempty; Name: "{app}"

[Code]
procedure NetshHidden(const Params: String);
var
  ResultCode: Integer;
begin
  // Already running elevated (PrivilegesRequired=admin). SW_HIDE — no console flash.
  Exec(ExpandConstant('{sys}\netsh.exe'), Params, '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
end;

procedure ApplyFirewallRules;
begin
  if not WizardIsTaskSelected('firewall') then
    Exit;

  // Idempotent: delete then add (delete failure when missing is fine).
  NetshHidden('advfirewall firewall delete rule name="Griffin Stream Server (TCP 8888)"');
  NetshHidden('advfirewall firewall add rule name="Griffin Stream Server (TCP 8888)" dir=in action=allow protocol=TCP localport=8888 profile=any');

  NetshHidden('advfirewall firewall delete rule name="Griffin Stream Server (UDP 8889)"');
  NetshHidden('advfirewall firewall add rule name="Griffin Stream Server (UDP 8889)" dir=in action=allow protocol=UDP localport=8889 profile=any');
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
