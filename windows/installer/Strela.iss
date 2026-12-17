#ifndef AppVersion
  #define AppVersion "0.2.0"
#endif
#ifndef PublishDir
  #define PublishDir "..\..\build\windows\app"
#endif
#ifndef OutputDir
  #define OutputDir "..\..\build\windows"
#endif
[Setup]
AppId={{8F9CED77-4ED4-48A7-A022-A1F3E456878F}
AppName=Strela
AppVersion={#AppVersion}
AppPublisher=vlados
AppPublisherURL=https://github.com/vlados/strela
AppSupportURL=https://github.com/vlados/strela/issues
DefaultDirName={localappdata}\Programs\Strela
DefaultGroupName=Strela
UninstallDisplayIcon={app}\Strela.exe
OutputDir={#OutputDir}
OutputBaseFilename=Strela-{#AppVersion}-windows-x64-setup
SetupIconFile=..\Strela\Assets\Strela.ico
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.19045
ChangesAssociations=yes
CloseApplications=yes
RestartApplications=no
DisableProgramGroupPage=yes
LicenseFile=..\..\LICENSE

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
Name: "bulgarian"; MessagesFile: "compiler:Languages\Bulgarian.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked
Name: "registerlinks"; Description: "Offer Strela in Open with and Default apps for .torrent files and magnet links"

[Files]
Source: "{#PublishDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Strela"; Filename: "{app}\Strela.exe"
Name: "{autodesktop}\Strela"; Filename: "{app}\Strela.exe"; Tasks: desktopicon

[Registry]
; Register candidates. Windows keeps the user's existing default choice.
Root: HKCU; Subkey: "Software\Classes\Strela.Torrent"; ValueType: string; ValueName: ""; ValueData: "BitTorrent file"; Flags: uninsdeletekey; Tasks: registerlinks
Root: HKCU; Subkey: "Software\Classes\Strela.Torrent\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{app}\Strela.exe,0"; Tasks: registerlinks
Root: HKCU; Subkey: "Software\Classes\Strela.Torrent\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\Strela.exe"" ""%1"""; Tasks: registerlinks
Root: HKCU; Subkey: "Software\Classes\.torrent\OpenWithProgids"; ValueType: string; ValueName: "Strela.Torrent"; ValueData: ""; Flags: uninsdeletevalue; Tasks: registerlinks
Root: HKCU; Subkey: "Software\Classes\Strela.Magnet"; ValueType: string; ValueName: ""; ValueData: "Magnet link"; Flags: uninsdeletekey; Tasks: registerlinks
Root: HKCU; Subkey: "Software\Classes\Strela.Magnet"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""; Tasks: registerlinks
Root: HKCU; Subkey: "Software\Classes\Strela.Magnet\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\Strela.exe"" ""%1"""; Tasks: registerlinks
Root: HKCU; Subkey: "Software\Strela\Capabilities"; ValueType: string; ValueName: "ApplicationName"; ValueData: "Strela"; Flags: uninsdeletekey; Tasks: registerlinks
Root: HKCU; Subkey: "Software\Strela\Capabilities"; ValueType: string; ValueName: "ApplicationDescription"; ValueData: "Native BitTorrent client"; Tasks: registerlinks
Root: HKCU; Subkey: "Software\Strela\Capabilities\FileAssociations"; ValueType: string; ValueName: ".torrent"; ValueData: "Strela.Torrent"; Tasks: registerlinks
Root: HKCU; Subkey: "Software\Strela\Capabilities\URLAssociations"; ValueType: string; ValueName: "magnet"; ValueData: "Strela.Magnet"; Tasks: registerlinks
Root: HKCU; Subkey: "Software\RegisteredApplications"; ValueType: string; ValueName: "Strela"; ValueData: "Software\Strela\Capabilities"; Flags: uninsdeletevalue; Tasks: registerlinks

[Run]
Filename: "{app}\Strela.exe"; Description: "{cm:LaunchProgram,Strela}"; Flags: nowait postinstall skipifsilent
