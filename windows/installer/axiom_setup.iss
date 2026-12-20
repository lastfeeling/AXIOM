; AXIOM Windows x64 Installer Script (Inno Setup 6)
#ifndef MyAppVersion
  #define MyAppVersion "1.0.5"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir "..\..\dist"
#endif
#ifndef OutputBaseFilename
  #define OutputBaseFilename "AXIOM-v1.0.5-windows-x64-setup"
#endif

[Setup]
AppId={{9A3E5F12-7B44-4E8D-9C21-4F8A21D9E601}}
AppName=AXIOM
AppVersion={#MyAppVersion}
AppVerName=AXIOM {#MyAppVersion}
AppPublisher=lastfeeling
AppPublisherURL=https://github.com/lastfeeling/AXIOM
DefaultDirName={autopf}\AXIOM
DefaultGroupName=AXIOM
AllowNoIcons=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
OutputDir={#OutputDir}
OutputBaseFilename={#OutputBaseFilename}
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\AXIOM.exe
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Additional icons:"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\AXIOM"; Filename: "{app}\AXIOM.exe"
Name: "{group}\Uninstall AXIOM"; Filename: "{uninstallexe}"
Name: "{autodesktop}\AXIOM"; Filename: "{app}\AXIOM.exe"; Tasks: desktopicon

[UninstallRun]
Filename: "{app}\AXIOM.exe"; Parameters: "--uninstall-service"; Flags: runhidden skipifdoesntexist; RunOnceId: "UninstallAxiomTunService"

[Run]
Filename: "{app}\AXIOM.exe"; Description: "Launch AXIOM"; Flags: nowait postinstall skipifsilent
