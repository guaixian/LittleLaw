; LittleLaw Windows 安装程序(Inno Setup 6)
; CI: & "C:\Program Files (x86)\Inno Setup 6\ISCC.exe" /DAppVersion=2.6.13 tool\installer\littlelaw.iss

#ifndef AppVersion
  #define AppVersion "2.6.13"
#endif

[Setup]
AppId={{B3E0A62C-61C5-4E6A-9A2F-7D9E44D8C101}
AppName=LittleLaw
AppVersion={#AppVersion}
AppPublisher=oulanxian
DefaultDirName={autopf}\LittleLaw
DefaultGroupName=LittleLaw
OutputDir=..\..\app\build\windows-installer
OutputBaseFilename=littlelaw-windows-x64-setup
SetupIconFile=..\..\app\windows\runner\resources\app_icon.ico
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
DisableProgramGroupPage=yes
UsePreviousAppDir=yes
CloseApplications=yes
RestartApplications=no
Uninstallable=yes
CreateUninstallRegKey=yes
UninstallDisplayIcon={app}\littlelaw.exe

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"

[Files]
Source: "..\..\app\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\LittleLaw"; Filename: "{app}\littlelaw.exe"
Name: "{autodesktop}\LittleLaw"; Filename: "{app}\littlelaw.exe"

[Run]
Filename: "{app}\littlelaw.exe"; Description: "启动 LittleLaw"; Flags: postinstall nowait skipifsilent
