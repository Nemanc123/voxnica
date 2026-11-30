; Установщик Voxnica Stage для Windows (Inno Setup 6).
; Отдельный AppId и папка: не трогает production-клиент и его сессию.
;
; Собирается скриптом build-stage.ps1.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif

#ifndef AppOutputSuffix
  #define AppOutputSuffix ""
#endif

#ifndef ReleaseDir
  #define ReleaseDir "..\..\app\build\windows\x64\runner\Release"
#endif

#define AppName "Voxnica Stage"
#define AppExe "voxnica-stage.exe"
#define AppPublisher "Voxnica"

[Setup]
; Отдельный AppId: Windows считает это вторым приложением, а не обновлением.
AppId={{B7E4D3A2-5C1F-4F8E-9A3B-2D6C8E1F4A77}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher={#AppPublisher}
DefaultDirName={autopf}\Voxnica Stage
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\..\dist
OutputBaseFilename=VoxnicaStageSetup-{#AppVersion}{#AppOutputSuffix}
SetupIconFile=..\..\app\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExe}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
; Не закрывать production Voxnica и не перезапускать её.
CloseApplications=no
RestartApplications=no

[Languages]
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
; Все файлы, кроме исходного exe.
Source: "{#ReleaseDir}\*"; DestDir: "{app}"; Excludes: "voxnica.exe"; Flags: ignoreversion recursesubdirs createallsubdirs
; exe переименовываем, чтобы Stage можно было запустить рядом с production.
Source: "{#ReleaseDir}\voxnica.exe"; DestDir: "{app}"; DestName: "{#AppExe}"; Flags: ignoreversion

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExe}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent
