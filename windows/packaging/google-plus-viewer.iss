; Inno Setup 6 script for the Windows installer. Run through
; windows\packaging\build_windows.ps1, which passes AppVersion, BundleDir
; and OutDir.

#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif
#ifndef BundleDir
  #define BundleDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef OutDir
  #define OutDir "..\..\dist"
#endif

[Setup]
; Keep this id: it tells Windows that new versions replace old ones.
AppId={{6D1B9C2E-4F7A-4E0B-9C3D-2A8F5E7B1C40}
AppName=Google+ Archive Viewer
AppVersion={#AppVersion}
AppPublisher=Locke Huang
AppPublisherURL=https://github.com/lockekk/google-plus-viewer
DefaultDirName={autopf}\Google+ Archive Viewer
DefaultGroupName=Google+ Archive Viewer
DisableProgramGroupPage=yes
; Per-user install by default (no admin prompt); the user can pick all users.
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir={#OutDir}
OutputBaseFilename=Google+_Archive_Viewer-{#AppVersion}-setup
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\google-plus-viewer.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
LicenseFile=..\..\LICENSE

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#BundleDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Google+ Archive Viewer"; Filename: "{app}\google-plus-viewer.exe"
Name: "{autodesktop}\Google+ Archive Viewer"; Filename: "{app}\google-plus-viewer.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\google-plus-viewer.exe"; Description: "{cm:LaunchProgram,Google+ Archive Viewer}"; Flags: nowait postinstall skipifsilent
