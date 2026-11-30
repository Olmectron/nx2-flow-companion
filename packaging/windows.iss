; The companion's Windows setup: one file to double-click. It installs for the current user only
; (no administrator needed), adds a Start menu entry and starts the companion when it is done.
;   iscc /DAppVersion=0.1.0 /DSourceDir=..\build\windows\x64\runner\Release packaging\windows.iss

#ifndef AppVersion
  #define AppVersion "0.1.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\build\windows\x64\runner\Release"
#endif

[Setup]
AppId={{6A2F3C1E-8E1B-4C55-9B2D-0E7A1F2B9C41}
AppName=nx2-flow companion
AppVersion={#AppVersion}
AppPublisher=Olmectron
DefaultDirName={localappdata}\Programs\nx2-flow companion
DefaultGroupName=nx2-flow companion
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
OutputDir=..\dist
OutputBaseFilename=nx2-flow-companion-windows-setup
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\nx2-flow-companion.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion

[Icons]
Name: "{group}\nx2-flow companion"; Filename: "{app}\nx2-flow-companion.exe"
Name: "{userdesktop}\nx2-flow companion"; Filename: "{app}\nx2-flow-companion.exe"; Tasks: desktopicon

[Tasks]
Name: "desktopicon"; Description: "A shortcut on the desktop"; Flags: unchecked

[Run]
Filename: "{app}\nx2-flow-companion.exe"; Description: "Start nx2-flow companion"; Flags: nowait postinstall skipifsilent
