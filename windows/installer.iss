; Script do instalador Windows — Caderno de Estudos (study_notes)
; Execute `flutter build windows --release` antes de compilar este arquivo no Inno Setup.

#define MyAppName "Caderno de Estudos"
#define MyAppVersion "1.6.0"
#define MyAppPublisher "ottonluis15"
#define MyAppURL "https://github.com/ottonluis15/StudyNotes"
#define MyAppExeName "study_notes.exe"
#define BuildDir "..\build\windows\x64\runner\Release"

[Setup]
; Gere um GUID único no menu Tools -> Generate GUID caso queira alterar o identificador
AppId={{8F3A2B1C-4D5E-4F6A-9B8C-1D2E3F4A5B6C}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}
AppUpdatesURL={#MyAppURL}/releases
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
; Instala para o usuário atual sem exigir senha de administrador (troque para "admin" para todos os usuários)
PrivilegesRequired=lowest
SetupIconFile=runner\resources\app_icon.ico
OutputDir=..\dist
OutputBaseFilename=CadernoDeEstudos-Setup-{#MyAppVersion}
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible

[Languages]
Name: "brazilianportuguese"; MessagesFile: "compiler:Languages\BrazilianPortuguese.isl"

[Tasks]
Name: "desktopicon"; Description: "Criar atalho na Área de Trabalho"; GroupDescription: "Atalhos adicionais:"

[Files]
; Executável principal
Source: "{#BuildDir}\{#MyAppExeName}"; DestDir: "{app}"; Flags: ignoreversion
; Todas as DLLs e a pasta data\ (essencial para o Flutter abrir)
Source: "{#BuildDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "Abrir {#MyAppName} agora"; Flags: nowait postinstall skipifsilent
