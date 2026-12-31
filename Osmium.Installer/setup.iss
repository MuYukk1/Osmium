#ifndef TargetArch
  #define TargetArch "x64"
#endif
#if TargetArch == "arm64"
  #define TargetPlatform "ARM64"
  #define TargetRid "win-arm64"
  #define Install64Arch "arm64"
  #define OutputArchSuffix "_arm64"
#else
  #define TargetPlatform "x64"
  #define TargetRid "win-x64"
  #define Install64Arch "x64compatible"
  #define OutputArchSuffix ""
#endif
#define AppName       "Osmium"
#define AppVersion    "1.4.1.0"
#define AppVersionNum "1.4.1.0"
#define AppPublisher  "Osmium"
#define AppExe        "Osmium.exe"
#define AppId         "{{D84B93F2-6C1E-4A95-8B27-5E3C1094F6A2}"
#define MinimumWindowsBuild 17763
#ifndef SrcDir
  #define SrcDir      "..\src\Osmium.App\bin\" + TargetPlatform + "\Release\net10.0-windows10.0.26100.0\" + TargetRid
#endif
#define IconFile      "..\assets\osmium.ico"
#define FontName      "Microsoft YaHei UI"
#ifndef OutDir
  #define OutDir      "installer"
#endif

[Setup]
AppId={#AppId}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher={#AppPublisher}
AppCopyright=Copyright (C) 2026-2027 {#AppPublisher}
VersionInfoVersion={#AppVersionNum}
VersionInfoProductVersion={#AppVersionNum}
VersionInfoDescription={#AppName} Installer
VersionInfoOriginalFileName={#AppName}_Setup_v{#AppVersion}{#OutputArchSuffix}.exe

DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
DisableDirPage=auto
DisableReadyPage=no
ShowLanguageDialog=no

ArchitecturesInstallIn64BitMode={#Install64Arch}
PrivilegesRequired=admin
MinVersion=6.1sp1

; Always leave a log in %TEMP% ("Setup Log *.txt") so a failed install can be diagnosed.
SetupLogging=yes

OutputDir={#OutDir}
OutputBaseFilename={#AppName}_Setup_v{#AppVersion}{#OutputArchSuffix}
Compression=lzma2/ultra64
SolidCompression=yes
LZMAUseSeparateProcess=yes

WizardStyle=modern dynamic includetitlebar
WizardSizePercent=110
SetupIconFile={#IconFile}
UninstallDisplayIcon={app}\{#AppExe}
UninstallDisplayName={#AppName}

CloseApplications=force
RestartApplications=no
AllowNoIcons=yes

[Languages]
Name: "chs"; MessagesFile: "ChineseSimplified.isl"
Name: "en"; MessagesFile: "compiler:Default.isl"

[Messages]
chs.WindowsVersionNotSupported=当前Windows无法运行此安装程序。Osmium至少需要Windows 10 1809（内部版本{#MinimumWindowsBuild}），并且需要与系统架构匹配的64位安装包。
en.WindowsVersionNotSupported=This copy of Setup cannot run on your Windows system. Osmium requires Windows 10 version 1809 (build {#MinimumWindowsBuild}) or later and a 64-bit installer compatible with your system architecture.

[CustomMessages]
chs.WindowsBuildTooOld=当前Windows版本为%1。Osmium至少需要Windows 10 1809（内部版本{#MinimumWindowsBuild}）。%n%n请升级Windows后重新运行安装程序。按Win+R，输入winver可查看当前版本。
en.WindowsBuildTooOld=Your Windows version is %1. Osmium requires Windows 10 version 1809 (build {#MinimumWindowsBuild}) or later.%n%nUpdate Windows and run Setup again. Press Win+R and enter winver to check your version.
chs.UnknownArchitecture=未知
en.UnknownArchitecture=Unknown
#if TargetArch == "arm64"
chs.WrongArchitecture=当前Windows架构为%1，此安装包需要ARM64版Windows。%n%n如果当前系统是x64，请下载Windows x64安装包。32位Windows无法安装Osmium。
en.WrongArchitecture=Your Windows architecture is %1. This installer requires Windows on ARM64.%n%nFor x64 Windows, download the Windows x64 installer. Osmium requires a 64-bit edition of Windows.
#else
chs.WrongArchitecture=当前Windows架构为%1，无法运行此x64安装包。%n%n如果当前系统是ARM64，请下载Windows ARM64安装包。32位Windows无法安装Osmium。
en.WrongArchitecture=Your Windows architecture is %1 and cannot run this x64 installer.%n%nFor ARM64 Windows, download the Windows ARM64 installer. Osmium requires a 64-bit edition of Windows.
#endif

chs.DownloadingWebView2=正在获取必要组件(Microsoft Edge WebView2运行时)...
chs.InstallingWebView2=正在部署必要组件(Microsoft Edge WebView2运行时)，请稍候...
chs.InstallFailedWebView2=必要组件(Microsoft Edge WebView2运行时)部署未成功。请稍后手动安装环境，主程序将继续安装。
chs.DownloadFailedWebView2=无法获取必要组件(Microsoft Edge WebView2运行时)。请检查网络连接状态，或稍后手动完成安装。主程序将继续安装。

chs.RuntimeExecFailed=必要组件安装程序无法执行。请稍后手动安装环境，主程序将继续安装。
chs.InstallingDrivers=正在部署虚拟外设与手柄驱动，请稍候...
chs.InstallingService=正在注册系统辅助服务，请稍候...
chs.UpdateBusy=无法锁定安装目录。请等待正在进行的Osmium更新结束后重试。
chs.ServiceBusy=未能停止Osmium后台服务。请稍后重试，或重新启动电脑后再安装。
chs.RecoveryPending=上次Osmium更新尚未恢复。请先运行原安装目录中的updater\Osmium.Updater.exe，待恢复完成后再重试安装。

en.DownloadingWebView2=Retrieving prerequisite (Microsoft Edge WebView2 Runtime)...
en.InstallingWebView2=Deploying prerequisite (Microsoft Edge WebView2 Runtime), please wait...
en.InstallFailedWebView2=The deployment of the prerequisite (Microsoft Edge WebView2 Runtime) was unsuccessful. Please install it manually later. The main installation will now continue.
en.DownloadFailedWebView2=Unable to retrieve the prerequisite (Microsoft Edge WebView2 Runtime). Please verify your network connection or install it manually later. The main installation will now continue.

en.RuntimeExecFailed=The prerequisite installer failed to execute. Please install it manually later. The main installation will now continue.
en.InstallingDrivers=Deploying virtual USB and gamepad drivers, please wait...
en.InstallingService=Registering Osmium system service, please wait...
en.UpdateBusy=Setup could not lock the installation folder. Wait for any Osmium update to finish and try again.
en.ServiceBusy=The Osmium background service could not be stopped. Retry in a moment or restart Windows before installing.
en.RecoveryPending=An interrupted Osmium update needs recovery. Run updater\Osmium.Updater.exe in the existing installation folder, wait for recovery to finish, then retry Setup.

chs.TaskDesktopShortcut=创建桌面快捷方式
en.TaskDesktopShortcut=Create a desktop shortcut

chs.TaskStartMenuShortcut=创建开始菜单快捷方式
en.TaskStartMenuShortcut=Create a Start Menu shortcut

chs.TaskShortcutsGroup=附加快捷方式:
en.TaskShortcutsGroup=Additional shortcuts:

chs.TaskInstallDrivers=安装虚拟外设与手柄驱动
en.TaskInstallDrivers=Install virtual device and gamepad drivers

chs.TaskDriversGroup=驱动与组件:
en.TaskDriversGroup=Drivers and components:

chs.TaskAutoStart=开机自启动
en.TaskAutoStart=Start Osmium with Windows

chs.TaskOtherGroup=其他:
en.TaskOtherGroup=Other:

chs.UninstallShortcut=卸载{#AppName}
en.UninstallShortcut=Uninstall {#AppName}

chs.LaunchOsmium=立即启动{#AppName}
en.LaunchOsmium=Launch {#AppName}

[Tasks]
Name: "desktopicon";    Description: "{cm:TaskDesktopShortcut}";       GroupDescription: "{cm:TaskShortcutsGroup}"
Name: "startmenu";      Description: "{cm:TaskStartMenuShortcut}";   GroupDescription: "{cm:TaskShortcutsGroup}"
Name: "installdrivers"; Description: "{cm:TaskInstallDrivers}"; GroupDescription: "{cm:TaskDriversGroup}"
Name: "autostart";      Description: "{cm:TaskAutoStart}";             GroupDescription: "{cm:TaskOtherGroup}"; Flags: unchecked

[Files]
Source: "{#SrcDir}\{#AppExe}"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#SrcDir}\*";          DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs; Excludes: "*.pdb,*.lib,*.exp,*.xml,BuildHost-*,obj\*"

[Icons]
Name: "{group}\{#AppName}";          Filename: "{app}\{#AppExe}"; WorkingDir: "{app}"; Tasks: startmenu
Name: "{group}\{cm:UninstallShortcut}";     Filename: "{uninstallexe}"; Tasks: startmenu
Name: "{autodesktop}\{#AppName}";    Filename: "{app}\{#AppExe}"; WorkingDir: "{app}"; Tasks: desktopicon

[Registry]
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; \
    ValueType: string; ValueName: "{#AppName}"; ValueData: """{app}\{#AppExe}"" --startup"; \
    Flags: uninsdeletevalue; Tasks: autostart

[Run]
Filename: "{app}\{#AppExe}"; Parameters: "--install-service"; StatusMsg: "{cm:InstallingService}"; Flags: runhidden waituntilterminated; BeforeInstall: ReleaseInstallLock
Filename: "{app}\{#AppExe}"; Parameters: "--install-drivers"; StatusMsg: "{cm:InstallingDrivers}"; Flags: runhidden waituntilterminated; Tasks: installdrivers
Filename: "{app}\{#AppExe}"; WorkingDir: "{app}"; Description: "{cm:LaunchOsmium}"; Flags: nowait postinstall skipifsilent runasoriginaluser
Filename: "{app}\{#AppExe}"; WorkingDir: "{app}"; Flags: nowait skipifnotsilent runasoriginaluser; Check: IsRemoteUpdate

[UninstallRun]
Filename: "{app}\{#AppExe}"; Parameters: "--restore-wol"; Flags: runhidden waituntilterminated skipifdoesntexist; RunOnceId: "RestoreOsmiumWol"
Filename: "{app}\{#AppExe}"; Parameters: "--disable-boot-service"; Flags: runhidden waituntilterminated skipifdoesntexist; RunOnceId: "DisableOsmiumBootService"
Filename: "{app}\{#AppExe}"; Parameters: "--uninstall-service"; Flags: runhidden waituntilterminated skipifdoesntexist; RunOnceId: "UninstallOsmiumService"
Filename: "{app}\{#AppExe}"; Parameters: "--uninstall-drivers"; Flags: runhidden waituntilterminated skipifdoesntexist; RunOnceId: "UninstallOsmiumDrivers"

[InstallDelete]
Type: filesandordirs; Name: "{app}\Cache"
Type: files; Name: "{app}\resources.pri"
Type: files; Name: "{app}\avcodec-63.dll"
Type: files; Name: "{app}\avutil-61.dll"
Type: files; Name: "{app}\swscale-10.dll"
Type: files; Name: "{app}\swresample-7.dll"

[UninstallDelete]
Type: files; Name: "{app}\.osmium-update.lock"
Type: files; Name: "{app}\.osmium-inno.lock"
Type: filesandordirs; Name: "{app}\Cache"
Type: filesandordirs; Name: "{app}\Logs"
Type: dirifempty;     Name: "{app}"

[Code]

type
  TOsmiumServiceStatus = record
    ServiceType: Cardinal;
    CurrentState: Cardinal;
    Accepted: Cardinal;
    ExitCode: Cardinal;
    ServiceExitCode: Cardinal;
    CheckPoint: Cardinal;
    WaitHint: Cardinal;
  end;

var
  GDesktopIconExists: Boolean;
  GAutoStartTaskInitialized: Boolean;
  InstallLock: THandle;
  InnoLock: THandle;
  DownloadPage: TDownloadWizardPage;

function GetWindowsArchitectureName: string;
begin
  case ProcessorArchitecture of
    paX86: Result := 'x86';
    paX64: Result := 'x64';
    paArm32: Result := 'ARM32';
    paArm64: Result := 'ARM64';
  else
    Result := CustomMessage('UnknownArchitecture');
  end;
end;

function InitializeSetup: Boolean;
var
  Version: TWindowsVersion;
  MessageText: string;
begin
  GetWindowsVersionEx(Version);
  if (Version.Major < 10) or
     ((Version.Major = 10) and (Version.Minor = 0) and (Version.Build < {#MinimumWindowsBuild})) then
    MessageText := FmtMessage(CustomMessage('WindowsBuildTooOld'), [
      Format('%d.%d.%d', [Version.Major, Version.Minor, Version.Build])])
#if TargetArch == "arm64"
  else if not IsArm64 then
#else
  else if not IsX64Compatible then
#endif
    MessageText := FmtMessage(CustomMessage('WrongArchitecture'), [GetWindowsArchitectureName])
  else
    MessageText := '';

  Result := MessageText = '';
  if not Result then
  begin
    Log(MessageText);
    SuppressibleMsgBox(MessageText, mbCriticalError, MB_OK, IDOK);
  end;
end;

function GetWebView2Version(var Version: string): Boolean;
var
  RegKey: string;
begin
  RegKey := 'SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}';
  Result := RegQueryStringValue(HKLM, RegKey, 'pv', Version);
  if not Result then
    Result := RegQueryStringValue(HKCU, RegKey, 'pv', Version);

  if not Result then
  begin
    RegKey := 'SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}';
    Result := RegQueryStringValue(HKLM, RegKey, 'pv', Version);
    if not Result then
      Result := RegQueryStringValue(HKCU, RegKey, 'pv', Version);
  end;
end;

function LeadingDigits(S: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 1 to Length(S) do
  begin
    if (S[I] >= '0') and (S[I] <= '9') then
      Result := Result + S[I]
    else
      Break;
  end;
end;

function CompareVersionStr(V1, V2: string): Integer;
var
  P1, P2: Integer;
  Num1, Num2: Integer;
begin
  Result := 0;
  while (V1 <> '') or (V2 <> '') do
  begin
    P1 := Pos('.', V1);
    if P1 = 0 then P1 := Length(V1) + 1;
    P2 := Pos('.', V2);
    if P2 = 0 then P2 := Length(V2) + 1;

    if P1 > 1 then Num1 := StrToIntDef(LeadingDigits(Copy(V1, 1, P1 - 1)), 0) else Num1 := 0;
    if P2 > 1 then Num2 := StrToIntDef(LeadingDigits(Copy(V2, 1, P2 - 1)), 0) else Num2 := 0;

    if Num1 < Num2 then
    begin
      Result := -1;
      Exit;
    end
    else if Num1 > Num2 then
    begin
      Result := 1;
      Exit;
    end;

    if P1 <= Length(V1) then V1 := Copy(V1, P1 + 1, Length(V1)) else V1 := '';
    if P2 <= Length(V2) then V2 := Copy(V2, P2 + 1, Length(V2)) else V2 := '';
  end;
end;

function NeedWebView2Update: Boolean;
var
  Version: string;
begin
  if GetWebView2Version(Version) then
  begin
    if CompareVersionStr(Version, '100.0.1185.39') <= 0 then
      Result := True
    else
      Result := False;
  end
  else
    Result := True;
end;

function NextButtonClick(CurPageID: Integer): Boolean;
var
  ResultCode: Integer;
begin
  Result := True;

  if CurPageID = wpReady then
  begin
    if NeedWebView2Update() then
    begin
      DownloadPage.Show;
      try
        DownloadPage.Clear;
        DownloadPage.Add('https://go.microsoft.com/fwlink/?linkid=2124701', 'WebView2Setup.exe', '');
        try
          DownloadPage.SetText(ExpandConstant('{cm:DownloadingWebView2}'), '');
          DownloadPage.Download;
          DownloadPage.SetText(ExpandConstant('{cm:InstallingWebView2}'), '');

          if Exec(ExpandConstant('{tmp}\WebView2Setup.exe'), '/silent /install', '', SW_SHOW, ewWaitUntilTerminated, ResultCode) then
          begin
            if (ResultCode <> 0) and (ResultCode <> 1641) and (ResultCode <> 3010) then
            begin
               MsgBox(ExpandConstant('{cm:InstallFailedWebView2}'), mbError, MB_OK);
            end;
          end
          else
          begin
            MsgBox(ExpandConstant('{cm:RuntimeExecFailed}'), mbError, MB_OK);
          end;
        except
          if not DownloadPage.AbortedByUser then
            MsgBox(ExpandConstant('{cm:DownloadFailedWebView2}'), mbError, MB_OK);
        end;
      finally
        DownloadPage.Hide;
      end;
    end;
  end;
end;

function OpenLockFile(Name: String; Access, Share: Cardinal; Security: THandle;
  Creation, Flags: Cardinal; Template: THandle): THandle;
  external 'CreateFileW@kernel32.dll stdcall';
function CloseLockFile(Handle: THandle): Boolean;
  external 'CloseHandle@kernel32.dll stdcall';
function UpdateAttributes(Name: String): Cardinal;
  external 'GetFileAttributesW@kernel32.dll stdcall';

function UpdatePathMissing(Name: String): Boolean;
var
  ErrorCode: Integer;
begin
  Result := False;
  if UpdateAttributes(ExpandConstant(Name)) <> Cardinal(-1) then Exit;
  ErrorCode := DLLGetLastError;
  Result := (ErrorCode = 2) or (ErrorCode = 3); // File or path not found
end;

// An old uninstaller can leave update data behind after removing both launchers.
// Keep the backups, but never let their journal replay against a fresh installation.
function PreservePendingUpdate: Boolean;
var
  Backup, Transaction, Restart: String;
begin
  Result := False;
  if (UpdateAttributes(ExpandConstant('{app}')) and $400) <> 0 then Exit;
  Transaction := ExpandConstant('{app}\.osmium-update');
  Restart := Transaction + '.restart';
  Backup := Transaction + '.orphan-' + GetDateTimeString('yyyymmddhhnnsszzz', '', '');
  if not UpdatePathMissing('{app}\.osmium-update\journal.json') then
  begin
    if not UpdatePathMissing('{app}\{#AppExe}') or
       not UpdatePathMissing('{app}\updater\Osmium.Updater.exe') then Exit;
    if (UpdateAttributes(Transaction) and $410) <> $10 then Exit; // Plain directory
    if (UpdateAttributes(Transaction + '\journal.json') and $410) <> 0 then Exit;
    if not RenameFile(Transaction, Backup) then Exit;
  end;
  // A restart marker alone has no files to roll back. The installer repairs the service.
  if not UpdatePathMissing('{app}\.osmium-update.restart') then
  begin
    if (UpdateAttributes(Restart) and $410) <> 0 then Exit; // Plain file
    if not RenameFile(Restart, Backup + '.restart') then Exit;
  end;
  Result := True;
end;

function OpenSetupManager(Machine, Database: THandle; Access: Cardinal): THandle;
  external 'OpenSCManagerW@advapi32.dll stdcall';
function OpenSetupService(Manager: THandle; Name: String; Access: Cardinal): THandle;
  external 'OpenServiceW@advapi32.dll stdcall';
function ReadSetupService(Service: THandle; var Status: TOsmiumServiceStatus): Boolean;
  external 'QueryServiceStatus@advapi32.dll stdcall';
function StopSetupService(Service: THandle; Control: Cardinal; var Status: TOsmiumServiceStatus): Boolean;
  external 'ControlService@advapi32.dll stdcall';
function CloseSetupService(Service: THandle): Boolean;
  external 'CloseServiceHandle@advapi32.dll stdcall';

function StopOsmiumForInstall: Boolean;
var
  Manager, Service: THandle;
  Status: TOsmiumServiceStatus;
  Attempt: Integer;
  Requested: Boolean;
begin
  Result := False;
  Manager := OpenSetupManager(0, 0, 1);
  if Manager = 0 then Exit;
  try
    Service := OpenSetupService(Manager, 'OsmiumSvc', $24);
    if Service = 0 then
    begin
      Result := DLLGetLastError = 1060;
      Exit;
    end;
    try
      Requested := False;
      for Attempt := 1 to 150 do
      begin
        if not ReadSetupService(Service, Status) then Exit;
        if Status.CurrentState = 1 then
        begin
          Result := True;
          Exit;
        end;
        if not Requested and ((Status.CurrentState = 4) or (Status.CurrentState = 7)) then
          Requested := StopSetupService(Service, 1, Status);
        Sleep(100);
      end;
    finally
      CloseSetupService(Service);
    end;
  finally
    CloseSetupService(Manager);
  end;
end;

procedure ReleaseInstallLock;
begin
  if InnoLock <> 0 then
  begin
    CloseLockFile(InnoLock);
    DeleteFile(ExpandConstant('{app}\.osmium-inno.lock'));
    InnoLock := 0;
  end;
  if InstallLock <> 0 then
  begin
    CloseLockFile(InstallLock);
    InstallLock := 0;
  end;
end;

procedure DeinitializeSetup;
begin
  ReleaseInstallLock;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  DesktopPath: string;
  ShortcutPath: string;
begin
  Result := '';
  // Hold the updater's exclusive lock across InstallDelete and the entire file copy.
  ReleaseInstallLock;
  if not UpdatePathMissing('{app}') then
  begin
    InstallLock := OpenLockFile(ExpandConstant('{app}\.osmium-update.lock'),
      $80000000, 0, 0, 4, $00200000, 0); // GENERIC_READ, OPEN_ALWAYS, OPEN_REPARSE_POINT
    if InstallLock = THandle(-1) then
    begin
      InstallLock := 0;
      Result := CustomMessage('UpdateBusy');
      Exit;
    end;
    InnoLock := OpenLockFile(ExpandConstant('{app}\.osmium-inno.lock'),
      $80000000, 0, 0, 4, $00200000, 0);
    if InnoLock = THandle(-1) then
    begin
      InnoLock := 0;
      ReleaseInstallLock;
      Result := CustomMessage('UpdateBusy');
      Exit;
    end;
    if not UpdatePathMissing('{app}\.osmium-update\journal.json') or
       not UpdatePathMissing('{app}\.osmium-update.restart') then
    begin
      if not PreservePendingUpdate then
      begin
        ReleaseInstallLock;
        Result := CustomMessage('RecoveryPending');
        Exit;
      end;
    end;
  end;
  DesktopPath := ExpandConstant('{autodesktop}');
  ShortcutPath := AddBackslash(DesktopPath) + ExpandConstant('{#AppName}') + '.lnk';
  GDesktopIconExists := FileExists(ShortcutPath);

  if GDesktopIconExists and (IsTaskSelected('desktopicon') = False) then
    WizardSelectTasks('desktopicon');

  if not StopOsmiumForInstall then
  begin
    ReleaseInstallLock;
    Result := CustomMessage('ServiceBusy');
    Exit;
  end;
end;

procedure ApplyCustomFontToControl(C: TControl);
var
  I: Integer;
  F: string;
begin
  F := '{#FontName}';
  if C is TLabel             then TLabel(C).Font.Name := F
  else if C is TNewStaticText then TNewStaticText(C).Font.Name := F
  else if C is TNewCheckListBox then TNewCheckListBox(C).Font.Name := F
  else if C is TNewListBox    then TNewListBox(C).Font.Name := F
  else if C is TNewMemo       then TNewMemo(C).Font.Name := F
  else if C is TNewEdit       then TNewEdit(C).Font.Name := F
  else if C is TNewComboBox   then TNewComboBox(C).Font.Name := F
  else if C is TNewCheckBox   then TNewCheckBox(C).Font.Name := F
  else if C is TNewRadioButton then TNewRadioButton(C).Font.Name := F
  else if C is TNewButton     then TNewButton(C).Font.Name := F
  else if C is TButton        then TButton(C).Font.Name := F
  else if C is TNewProgressBar then
  else if C is TForm          then TForm(C).Font.Name := F;

  if C is TWinControl then
    for I := 0 to TWinControl(C).ControlCount - 1 do
      ApplyCustomFontToControl(TWinControl(C).Controls[I]);
end;

function IsRemoteUpdate: Boolean;
begin
  Result := ExpandConstant('{param:OSMIUMREMOTEUPDATE|0}') = '1';
end;

procedure InitializeWizard;
begin
  DownloadPage := CreateDownloadPage(SetupMessage(msgWizardPreparing), SetupMessage(msgPreparingDesc), nil);
  ApplyCustomFontToControl(WizardForm);
end;

procedure CurPageChanged(CurPageID: Integer);
var
  I: Integer;
  Arg: string;
begin
  if (CurPageID <> wpSelectTasks) or GAutoStartTaskInitialized then Exit;
  GAutoStartTaskInitialized := True;

  for I := 1 to ParamCount do
  begin
    Arg := Uppercase(ParamStr(I));
    if (Pos('/TASKS=', Arg) = 1) or (Pos('/MERGETASKS=', Arg) = 1) or
       (Pos('/LOADINF=', Arg) = 1) then Exit;
  end;

  if RegValueExists(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run', '{#AppName}') then
    WizardSelectTasks('autostart')
  else
    WizardSelectTasks('!autostart');
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssPostInstall then
    ReleaseInstallLock;
  if (CurStep = ssPostInstall) and GAutoStartTaskInitialized and (not IsTaskSelected('autostart')) then
    RegDeleteValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run', '{#AppName}');
end;

procedure InitializeUninstallProgressForm;
begin
  ApplyCustomFontToControl(UninstallProgressForm);
end;

procedure RegisterPreviousData(PreviousDataKey: Integer);
begin
  if IsTaskSelected('desktopicon') then
    SetPreviousData(PreviousDataKey, 'desktopicon', '1')
  else
    SetPreviousData(PreviousDataKey, 'desktopicon', '0');
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usUninstall then
    RegDeleteValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run', '{#AppName}');
end;
