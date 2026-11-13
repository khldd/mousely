; Mousely Host installer (Inno Setup 6).
;
; Build the host first, then compile this script:
;   flutter build windows --release        (in host_windows)
;   iscc installer\mousely.iss
; or run tools\build_release.ps1, which does both.
;
; What it does beyond copying files:
;   * adds ONE Windows Firewall rule: inbound TCP to mousely_host.exe on the
;     control port, on the Private profile only. Public networks (cafes,
;     airports) stay closed even if you click "Allow" somewhere later.
;   * optionally starts the host with Windows, quietly in the tray.
;   * on uninstall, removes the rule and the startup entry and puts back any
;     notification settings Mousely changed.

#define AppName "Mousely Host"
#define AppVersion "2.0.0"
#define AppExe "mousely_host.exe"
#define ControlPort "47655"
#define BuildDir "..\host_windows\build\windows\x64\runner\Release"

[Setup]
AppId={{6E2F0C8A-6A1B-4C0E-9C55-3F1C7D2B9A10}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher=Mousely
DefaultDirName={autopf}\Mousely Host
DefaultGroupName=Mousely
DisableProgramGroupPage=yes
; The firewall rule needs administrator rights, once, at install time. The
; host itself always runs as a normal user.
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\dist
OutputBaseFilename=MouselyHostSetup-{#AppVersion}
SetupIconFile=..\host_windows\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExe}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes

[Tasks]
Name: "startup"; Description: "Start Mousely Host when I sign in (runs in the tray)"; Flags: unchecked
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked

[Files]
Source: "{#BuildDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Registry]
; Same entry the host's own "Start with Windows" switch writes.
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "Mousely Host"; ValueData: """{app}\{#AppExe}"" --minimized"; Flags: uninsdeletevalue; Tasks: startup

[Run]
; Replace any earlier rule rather than stacking duplicates.
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=""Mousely Host"""; Flags: runhidden; StatusMsg: "Configuring Windows Firewall..."
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall add rule name=""Mousely Host"" dir=in action=allow program=""{app}\{#AppExe}"" protocol=TCP localport={#ControlPort} profile=private enable=yes description=""Lets your paired phone reach Mousely Host on private networks only."""; Flags: runhidden
Filename: "{app}\{#AppExe}"; Description: "Open Mousely Host"; Flags: nowait postinstall skipifsilent runasoriginaluser

[UninstallRun]
; Restores notifications and removes the startup entry for this account.
Filename: "{app}\{#AppExe}"; Parameters: "--uninstall"; Flags: runhidden waituntilterminated; RunOnceId: "MouselyCleanup"
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=""Mousely Host"""; Flags: runhidden; RunOnceId: "MouselyFirewall"

[UninstallDelete]
; Pairings, the host's private key and the activity log. Removing them means
; every phone must pair again if Mousely is reinstalled.
Type: filesandordirs; Name: "{userappdata}\Mousely"
