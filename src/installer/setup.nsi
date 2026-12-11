Unicode true
ManifestDPIAware true
RequestExecutionLevel user
AllowSkipFiles off
SetCompressor /SOLID lzma
!include "MUI2.nsh"
!include "LogicLib.nsh"
!include "FileFunc.nsh"
!include "x64.nsh"
!include "${PAYLOAD_INCLUDE}"

!define P "LIAN-Cursor"
!define KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\LIAN-Cursor"
!define OLDKEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\LIAN-MOUSE"
; Preserve the package identity and installation lock across the rename.
!define OWNER "volcano2306.LIAN-MOUSE.7942e792"
!define MUI_ICON "${PRODUCTICON}"
!define MUI_UNICON "${PRODUCTICON}"
Name "${P}"
OutFile "${ARTIFACT}"
InstallDir "$LOCALAPPDATA\Programs\LIAN-Cursor"
InstallDirRegKey HKCU "${KEY}" "InstallLocation"
BrandingText "${P}"
VIProductVersion "${RELEASE}.0"
VIAddVersionKey /LANG=1033 "ProductName" "LIAN-Cursor"
VIAddVersionKey /LANG=1033 "FileDescription" "LIAN-Cursor offline cursor installer"
VIAddVersionKey /LANG=1033 "FileVersion" "${RELEASE}"
VIAddVersionKey /LANG=1033 "ProductVersion" "${RELEASE}"
VIAddVersionKey /LANG=1033 "CompanyName" "volcano2306"
VIAddVersionKey /LANG=1033 "LegalCopyright" "volcano2306"

!define MUI_DIRECTORYPAGE_TEXT_TOP "$(DirectoryIntro)"
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"
!insertmacro MUI_LANGUAGE "SimpChinese"

LangString DirectoryIntro ${LANG_ENGLISH} "Choose where to install LIAN-Cursor. Non-commercial use only. You may modify and share the project under the terms in LICENSE.txt."
LangString DirectoryIntro ${LANG_SIMPCHINESE} "选择 LIAN-Cursor 的安装位置。本项目仅限非商业用途，可按许可条款修改和分享。完整许可随程序保存在 LICENSE.txt 中。"
LangString Busy ${LANG_ENGLISH} "A LIAN-Cursor installation is already running."
LangString Busy ${LANG_SIMPCHINESE} "另一个 LIAN-Cursor 安装或卸载操作正在进行。"
LangString BadPath ${LANG_ENGLISH} "Choose a folder where you can create files. Setup will preserve unrelated files."
LangString BadPath ${LANG_SIMPCHINESE} "请选择有写入权限的文件夹，安装程序会保留已有的其他文件。"
LangString Collision ${LANG_ENGLISH} "The destination contains a shortcut or uninstaller that belongs to another installation. Choose another location or rename the conflicting item."
LangString Collision ${LANG_SIMPCHINESE} "目标位置已有其他安装创建的同名快捷方式或卸载程序。请更换安装位置或重命名冲突的项目。"
LangString InstallError ${LANG_ENGLISH} "Setup could not apply the cursor theme. The previous installation has been kept. See Details for the system message."
LangString InstallError ${LANG_SIMPCHINESE} "未能应用光标主题，已保留原安装。可在“显示详细信息”中查看系统错误。"
LangString RestoreError ${LANG_ENGLISH} "Windows could not restore your previous cursor scheme. Your installation is still available."
LangString RestoreError ${LANG_SIMPCHINESE} "Windows 未能恢复原光标方案，已保留现有安装，可稍后重试。"
LangString UnknownInstall ${LANG_ENGLISH} "The registered installation does not match this uninstaller."
LangString UnknownInstall ${LANG_SIMPCHINESE} "这个卸载程序与当前登记的安装位置不一致。"

Var PsExe
Var ActualDir
Var OldRoot
Var OldRuntime
Var OldVersion
Var Valid
Var MutexHandle
Var LegacyRegistration
Var MovedLink
Var MovedUninstaller
Var HadLink
Var HadUninstaller
Var BrowserStaged

Var Staged

!macro SharedInit PREFIX
Function ${PREFIX}InitEnvironment
  SetShellVarContext current
  ${If} ${RunningX64}
    SetRegView 64
    StrCpy $PsExe "$WINDIR\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
  ${Else}
    StrCpy $PsExe "$SYSDIR\WindowsPowerShell\v1.0\powershell.exe"
  ${EndIf}
  System::Call 'kernel32::CreateMutexW(p 0,i 0,w "Local\LIAN-MOUSE-Setup-7942e792")p.r0 ?e'
  Pop $1
  StrCpy $MutexHandle $0
  ${If} $1 = 183
    MessageBox MB_OK|MB_ICONINFORMATION "$(Busy)" /SD IDOK
    SetErrorLevel 1618
    Quit
  ${EndIf}
  ReadRegStr $OldRoot HKCU "${KEY}" "InstallLocation"
  ReadRegStr $OldRuntime HKCU "${KEY}" "InstalledRuntime"
  ReadRegStr $OldVersion HKCU "${KEY}" "DisplayVersion"
  ${If} $OldRoot == ""
    ReadRegStr $OldRoot HKCU "${OLDKEY}" "InstallLocation"
    ReadRegStr $OldRuntime HKCU "${OLDKEY}" "InstalledRuntime"
    ReadRegStr $OldVersion HKCU "${OLDKEY}" "DisplayVersion"
    ${If} $OldRoot != ""
      StrCpy $LegacyRegistration 1
    ${EndIf}
  ${EndIf}
  StrCpy $Valid "0"
  ${If} $OldRoot != ""
  ${AndIf} $OldRuntime != ""
    ${GetParent} "$OldRuntime" $0
    ${If} $0 == "$OldRoot\app"
      ReadINIStr $1 "$OldRuntime\.lian-mouse.ini" "Package" "Owner"
      ${If} $1 == "${OWNER}"
        StrCpy $Valid "1"
      ${EndIf}
    ${EndIf}
  ${EndIf}
FunctionEnd
!macroend
!insertmacro SharedInit ""
!insertmacro SharedInit "un."

Function .onInit
  Call InitEnvironment
  ${If} $LegacyRegistration == 1
  ${AndIf} $Valid == 1
    ; NSIS removes its final /D= parameter from $CMDLINE.
    System::Call 'kernel32::GetCommandLineW() w.r0'
    ClearErrors
    ${GetOptions} $0 "/D=" $1
    ${If} ${Errors}
      StrCpy $INSTDIR "$OldRoot"
    ${EndIf}
    ClearErrors
  ${EndIf}
  ${If} $OldRoot != ""
  ${AndIf} $Valid != "1"
    MessageBox MB_OK|MB_ICONSTOP "$(UnknownInstall)" /SD IDOK
    SetErrorLevel 2
    Abort
  ${EndIf}
FunctionEnd

Function un.onInit
  Call un.InitEnvironment
  ${If} $Valid != "1"
  ${OrIf} $LegacyRegistration == 1
  ${OrIf} $OldRoot != $INSTDIR
    MessageBox MB_OK|MB_ICONSTOP "$(UnknownInstall)" /SD IDOK
    SetErrorLevel 2
    Abort
  ${EndIf}
FunctionEnd

!macro Register ARoot ARuntime AVersion
  WriteRegStr HKCU "${KEY}" "DisplayName" "${P}"
  WriteRegStr HKCU "${KEY}" "DisplayVersion" "${AVersion}"
  WriteRegStr HKCU "${KEY}" "Publisher" "volcano2306"
  WriteRegStr HKCU "${KEY}" "URLInfoAbout" "https://github.com/volcano2306/LIAN-Cursor"
  WriteRegStr HKCU "${KEY}" "DisplayIcon" '"${ARuntime}\app.ico",0'
  WriteRegStr HKCU "${KEY}" "InstallLocation" "${ARoot}"
  WriteRegStr HKCU "${KEY}" "InstalledRuntime" "${ARuntime}"
  WriteRegStr HKCU "${KEY}" "UninstallString" '"${ARoot}\Uninstall.exe"'
  WriteRegStr HKCU "${KEY}" "QuietUninstallString" '"${ARoot}\Uninstall.exe" /S'
  WriteRegDWORD HKCU "${KEY}" "NoModify" 1
  WriteRegDWORD HKCU "${KEY}" "NoRepair" 1
!macroend

!macro CopyChecked src dst label
  System::Call 'kernel32::CopyFileW(w "${src}",w "${dst}",i 0)i.r0'
  StrCmp $0 0 ${label}
!macroend

Function Rollback
  SetOutPath "$TEMP"
  ${If} $BrowserStaged == 1
    nsExec::ExecToLog '"$PsExe" -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "$PLUGINSDIR\BrowserPayload.ps1" -Action Rollback -Owner Installer -RollbackDir "$PLUGINSDIR\browser-rollback"'
    Pop $0
    StrCpy $BrowserStaged 0
  ${EndIf}
  ${If} $MovedLink == 1
    ${If} $HadLink == 1
      CopyFiles /SILENT "$PLUGINSDIR\old-link.lnk" "$DESKTOP\LIAN-Cursor.lnk"
    ${Else}
      Delete "$DESKTOP\LIAN-Cursor.lnk"
    ${EndIf}
  ${EndIf}
  ${If} $MovedUninstaller == 1
    ${If} $HadUninstaller == 1
      CopyFiles /SILENT "$PLUGINSDIR\old-uninstall.exe" "$INSTDIR\Uninstall.exe"
    ${Else}
      Delete "$INSTDIR\Uninstall.exe"
    ${EndIf}
  ${EndIf}
  ${If} $Staged == 1
    !insertmacro RemovePayload "$ActualDir"
    RMDir "$INSTDIR\app"
    RMDir "$INSTDIR"
  ${EndIf}
FunctionEnd

Function .onInstFailed
  Call Rollback
FunctionEnd

Section "LIAN-Cursor" Main
  InitPluginsDir
  SetOutPath "$PLUGINSDIR"
  File "Test-ProductShortcut.ps1"
  ${If} ${FileExists} "$DESKTOP\LIAN-Cursor.lnk"
    ${If} $Valid != "1"
      Goto collision
    ${EndIf}
    nsExec::ExecToStack '"$PsExe" -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "$PLUGINSDIR\Test-ProductShortcut.ps1" -Link "$DESKTOP\LIAN-Cursor.lnk" -Runtime "$OldRuntime"'
    Pop $0
    Pop $1
    StrCmp $0 0 +2
      Goto collision
    !insertmacro CopyChecked "$DESKTOP\LIAN-Cursor.lnk" "$PLUGINSDIR\old-link.lnk" noaccess
    StrCpy $HadLink 1
  ${EndIf}
  ${If} ${FileExists} "$INSTDIR\Uninstall.exe"
    ${If} $Valid != "1"
    ${OrIf} $OldRoot != $INSTDIR
      Goto collision
    ${EndIf}
    !insertmacro CopyChecked "$INSTDIR\Uninstall.exe" "$PLUGINSDIR\old-uninstall.exe" noaccess
    StrCpy $HadUninstaller 1
  ${EndIf}
  StrCpy $ActualDir "$INSTDIR\app\${BUILDID}"
  StrCpy $1 0
  FindEmptyDirectory:
    IfFileExists "$ActualDir" 0 haveDirName
    IntOp $1 $1 + 1
    StrCpy $ActualDir "$INSTDIR\app\${BUILDID}-$1"
    Goto FindEmptyDirectory
  haveDirName:
  ClearErrors
  CreateDirectory "$ActualDir"
  IfErrors noaccess
  StrCpy $Staged 1
  WriteINIStr "$ActualDir\.lian-mouse.ini" "Package" "Owner" "${OWNER}"
  IfErrors noaccess
  WriteINIStr "$ActualDir\.lian-mouse.ini" "Package" "IncludesLicense" "1"
  IfErrors noaccess
  WriteINIStr "$ActualDir\.lian-mouse.ini" "Package" "CursorPacks" "1"
  IfErrors noaccess
  !insertmacro ExtractPayload "$ActualDir"
  ClearErrors
  SetOutPath "$ActualDir"
  CreateShortCut "$PLUGINSDIR\new-link.lnk" "$WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" '-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy RemoteSigned -File "$ActualDir\ChooseSize.ps1"' "$ActualDir\app.ico" 0 SW_SHOWNORMAL "" "LIAN-Cursor"
  IfErrors noaccess
  WriteUninstaller "$PLUGINSDIR\new-uninstall.exe"
  IfErrors noaccess
  !insertmacro CopyChecked "$PLUGINSDIR\new-uninstall.exe" "$INSTDIR\Uninstall.exe" noaccess
  StrCpy $MovedUninstaller 1
  !insertmacro CopyChecked "$PLUGINSDIR\new-link.lnk" "$DESKTOP\LIAN-Cursor.lnk" noaccess
  StrCpy $MovedLink 1
  SetOutPath "$PLUGINSDIR"
  File "BrowserPayload.ps1"
  !insertmacro ExtractBrowser "$PLUGINSDIR\BrowserGrab"
  SetOutPath "$ActualDir"
  nsExec::ExecToLog '"$PsExe" -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "$PLUGINSDIR\BrowserPayload.ps1" -Action Install -Owner Installer -Source "$PLUGINSDIR\BrowserGrab" -RollbackDir "$PLUGINSDIR\browser-rollback"'
  Pop $0
  StrCmp $0 0 +2
    Goto noaccess
  StrCpy $BrowserStaged 1
  ; Keep the old runtime until registration and the controller's reversible
  ; activation both succeed. A registry failure must precede any theme switch.
  ClearErrors
  !insertmacro Register "$INSTDIR" "$ActualDir" "${RELEASE}"
  IfErrors registrationFailed
  StrCpy $2 ""
  ${If} $Valid == "1"
    StrCpy $2 ' -UpdateExisting -PreviousRuntime "$OldRuntime"'
  ${EndIf}
  nsExec::ExecToStack '"$PsExe" -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "$ActualDir\CursorTheme.ps1" -Action Setup$2'
  Pop $0
  Pop $1
  DetailPrint "$1"
  StrCmp $0 0 completed registrationFailed
  completed:
    StrCpy $BrowserStaged 0
    StrCpy $Staged 0
    StrCpy $MovedLink 0
    StrCpy $MovedUninstaller 0
    SetOutPath "$TEMP"
    ${If} $LegacyRegistration == 1
      ${If} ${FileExists} "$DESKTOP\LIAN-MOUSE.lnk"
        nsExec::ExecToStack '"$PsExe" -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "$PLUGINSDIR\Test-ProductShortcut.ps1" -Link "$DESKTOP\LIAN-MOUSE.lnk" -Runtime "$OldRuntime"'
        Pop $0
        Pop $1
        ${If} $0 == 0
          Delete "$DESKTOP\LIAN-MOUSE.lnk"
        ${EndIf}
      ${EndIf}
      DeleteRegKey HKCU "${OLDKEY}"
    ${EndIf}
    ${If} $Valid == "1"
      ReadINIStr $0 "$OldRuntime\.lian-mouse.ini" "Package" "CursorPacks"
      ${If} $0 == ""
        !insertmacro RemoveDualPack "$OldRuntime"
      ${EndIf}
      !insertmacro RemovePayload "$OldRuntime"
      ${If} $OldRoot != $INSTDIR
        Delete "$OldRoot\Uninstall.exe"
        RMDir "$OldRoot\app"
        RMDir "$OldRoot"
      ${EndIf}
    ${EndIf}
    SetErrorLevel 0
    Goto done
  registrationFailed:
    ${If} $LegacyRegistration == 1
      DeleteRegKey HKCU "${KEY}"
    ${ElseIf} $Valid == "1"
      !insertmacro Register "$OldRoot" "$OldRuntime" "$OldVersion"
    ${Else}
      DeleteRegKey HKCU "${KEY}"
    ${EndIf}
    MessageBox MB_OK|MB_ICONSTOP "$(InstallError)" /SD IDOK
    SetErrorLevel 2
    Abort
  collision:
    MessageBox MB_OK|MB_ICONSTOP "$(Collision)" /SD IDOK
    SetErrorLevel 3
    Abort
  noaccess:
    MessageBox MB_OK|MB_ICONSTOP "$(BadPath)" /SD IDOK
    SetErrorLevel 5
    Abort
  done:
SectionEnd

Section "Uninstall"
  InitPluginsDir
  SetOutPath "$PLUGINSDIR"
  File "BrowserPayload.ps1"
  File "Test-ProductShortcut.ps1"
  ; PowerShell Add-Type resolves assemblies from the current directory. The
  ; NSIS plugin directory contains a native System.dll with the same name.
  SetOutPath "$OldRuntime"
  nsExec::ExecToStack '"$PsExe" -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "$OldRuntime\CursorTheme.ps1" -Action Restore -RemoveScheme'
  Pop $0
  Pop $1
  DetailPrint "$1"
  ${If} $0 != 0
    MessageBox MB_OK|MB_ICONSTOP "$(RestoreError)" /SD IDOK
    SetErrorLevel 2
    Abort
  ${EndIf}
  nsExec::ExecToLog '"$PsExe" -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "$PLUGINSDIR\BrowserPayload.ps1" -Action Remove -Owner Installer'
  Pop $0
  ${If} $0 != 0
    MessageBox MB_OK|MB_ICONSTOP "$(BadPath)" /SD IDOK
    SetErrorLevel 5
    Abort
  ${EndIf}
  SetOutPath "$TEMP"
  nsExec::ExecToStack '"$PsExe" -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "$PLUGINSDIR\Test-ProductShortcut.ps1" -Link "$DESKTOP\LIAN-Cursor.lnk" -Runtime "$OldRuntime"'
  Pop $0
  Pop $1
  ${If} $0 == 0
    Delete "$DESKTOP\LIAN-Cursor.lnk"
  ${EndIf}
  !insertmacro RemovePayload "$OldRuntime"
  DeleteRegKey HKCU "${KEY}"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR\app"
  RMDir "$INSTDIR"
  SetErrorLevel 0
SectionEnd
