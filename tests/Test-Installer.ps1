#requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Archive','Lifecycle')][string]$Mode,
    [Parameter(Mandatory)][string]$Installer,
    [Parameter(Mandatory)][string]$Payload,
    [string]$WorkRoot = [IO.Path]::GetTempPath()
)

$ErrorActionPreference = 'Stop'
$Installer = (Resolve-Path -LiteralPath $Installer).Path
$Payload = (Resolve-Path -LiteralPath $Payload).Path
$WorkRoot = (Resolve-Path -LiteralPath $WorkRoot).Path
$work = Join-Path $WorkRoot ('lian-installer-qa-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($work)

function Report([string]$message) {
    Write-Output $message
    if ($env:GITHUB_STEP_SUMMARY) {
        [IO.File]::AppendAllText($env:GITHUB_STEP_SUMMARY, "$message`r`n`r`n", [Text.UTF8Encoding]::new($false))
    }
}

function Compare-Payload([string]$root) {
    $runtime = @(Get-ChildItem -LiteralPath $root -Recurse -File -Filter 'CursorTheme.ps1' | Where-Object {
        [IO.File]::Exists((Join-Path $_.DirectoryName 'CursorSizes.zip'))
    })
    if ($runtime.Count -ne 1) { throw "Expected one runtime directory under $root. Found $($runtime.Count)." }
    $actual = $runtime[0].DirectoryName
    $count = 0
    foreach ($file in (Get-ChildItem -LiteralPath $Payload -File -Recurse)) {
        $relative = $file.FullName.Substring($Payload.Length + 1)
        $copy = Join-Path $actual $relative
        if (![IO.File]::Exists($copy) -or (Get-FileHash -LiteralPath $file.FullName).Hash -ne (Get-FileHash -LiteralPath $copy).Hash) {
            throw "Packaged file differs from source: $relative"
        }
        $count++
    }
    if ($count -lt 26 -or [IO.Directory]::Exists((Join-Path $actual 'Color'))) { throw 'Expected one fixed-colour cursor pack and its controller.' }
    $sourceLicense = Join-Path $PSScriptRoot '..\LICENSE'
    $installedLicense = Join-Path $actual 'LICENSE.txt'
    if (![IO.File]::Exists($installedLicense) -or (Get-FileHash -LiteralPath $sourceLicense).Hash -ne (Get-FileHash -LiteralPath $installedLicense).Hash) {
        throw 'The installed copyright and non-commercial use notice differs from the repository notice.'
    }
    return $actual
}

function Read-Scheme {
    $cu = [Microsoft.Win32.Registry]::CurrentUser
    $fields = [ordered]@{
        'Control Panel\Cursors' = @('', 'Scheme Source', 'CursorBaseSize', 'Arrow','Help','AppStarting','Wait','Crosshair','IBeam','NWPen','No','SizeNS','SizeWE','SizeNWSE','SizeNESW','SizeAll','UpArrow','Hand','Pin','Person')
        'Software\Microsoft\Accessibility' = @('CursorSize','CursorType','CursorColor')
        'Software\Microsoft\Windows\CurrentVersion\Run' = @('LIAN-Cursor-ThemeSize')
    }
    $entries = [ordered]@{}
    foreach ($path in $fields.Keys) {
        $key = $cu.OpenSubKey($path)
        try {
            foreach ($name in $fields[$path]) {
                $value = if ($null -ne $key -and $key.GetValueNames() -contains $name) {
                    @($key.GetValueKind($name).ToString(), $key.GetValue($name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames))
                } else { @() }
                $entries["$path|$name"] = @($value)
            }
        } finally { if ($key) { $key.Dispose() } }
    }
    return ($entries | ConvertTo-Json -Depth 4 -Compress)
}

function Compare-BrowserPayload([string]$destination) {
    $source = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\src\browser')).Path
    $paths = @((Get-ChildItem -LiteralPath $source -File).FullName) + @((Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\LICENSE')).Path)
    foreach ($path in $paths) {
        $name = [IO.Path]::GetFileName($path)
        if ($name -ceq 'LICENSE') { $name = 'LICENSE.txt' }
        $copy = Join-Path $destination $name
        if (![IO.File]::Exists($copy) -or (Get-FileHash -LiteralPath $copy).Hash -ne (Get-FileHash -LiteralPath $path).Hash) { throw "Packaged browser file differs: $name" }
    }
}

function Invoke-Native([string]$file, [string]$arguments) {
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = $file
    $info.Arguments = $arguments
    $info.UseShellExecute = $false
    $process = [Diagnostics.Process]::Start($info)
    try {
        if (!$process.WaitForExit(180000)) { throw "$([IO.Path]::GetFileName($file)) timed out." }
        if ($process.ExitCode -ne 0) { throw "$([IO.Path]::GetFileName($file)) returned $($process.ExitCode)." }
    } finally { $process.Dispose() }
}

function Invoke-Theme([string]$root, [string]$action, [int]$size = 0, [string]$style = '') {
    $argsList = @('-NoProfile','-NonInteractive','-ExecutionPolicy','RemoteSigned','-File',(Join-Path $root 'CursorTheme.ps1'),'-Action',$action,'-Json')
    if ($size) { $argsList += @('-Size', $size) }
    if ($style) { $argsList += @('-Mode', $style) }
    $text = & $powershell @argsList
    if ($LASTEXITCODE -ne 0) { throw "Controller command failed: $action" }
    return (($text -join [Environment]::NewLine) | ConvertFrom-Json)
}

if ($Mode -eq 'Archive') {
    $sevenZip = (Get-Command 7z.exe -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty Source)
    if (!$sevenZip) { $sevenZip = Join-Path $env:ProgramFiles '7-Zip\7z.exe' }
    if (![IO.File]::Exists($sevenZip)) { throw '7-Zip is required for offline installer verification.' }
    $out = Join-Path $work 'Extracted'
    & $sevenZip x -y -bso0 -bsp0 "-o$out" -- $Installer
    if ($LASTEXITCODE -ne 0) { throw '7-Zip could not extract the self-contained installer.' }
    $null = Compare-Payload $out
    $manifests = @(Get-ChildItem -LiteralPath $out -File -Filter manifest.json -Recurse)
    if ($manifests.Count -ne 1) {throw 'Expected one unpacked Chromium extension.'}
    $browser = $manifests[0].DirectoryName
    Compare-BrowserPayload $browser
    $sync = (Get-ChildItem -LiteralPath $out -File -Recurse -Filter BrowserPayload.ps1 | Select-Object -First 1).FullName
    if (!$sync -or (Get-FileHash -LiteralPath $sync).Hash -ne (Get-FileHash -LiteralPath (Join-Path $PSScriptRoot '..\src\installer\BrowserPayload.ps1')).Hash) { throw 'Extension updater does not match its source.' }
    $checker = (Get-ChildItem -LiteralPath $out -File -Recurse -Filter Test-ProductShortcut.ps1 | Select-Object -First 1).FullName
    if (!$checker -or (Get-FileHash -LiteralPath $checker).Hash -ne (Get-FileHash -LiteralPath (Join-Path $PSScriptRoot '..\src\installer\Test-ProductShortcut.ps1')).Hash) { throw 'Shortcut migration check differs from its source.' }
    $localState = Join-Path $work 'Simulated app data'
    $managed = Join-Path $localState 'BrowserGrab'
    $index = Join-Path $localState 'BrowserGrab.files.json'
    $undo = Join-Path $work 'Rollback'
    & $sync -Action Install -Owner Portable -Source $browser -StateRoot $localState
    Compare-BrowserPayload $managed
    $oldIndex = (Get-FileHash -LiteralPath $index).Hash
    $upgradeSource = [IO.Directory]::CreateDirectory((Join-Path $work 'New extension')).FullName
    foreach ($asset in (Get-ChildItem -LiteralPath $browser -File)) { [IO.File]::Copy($asset.FullName,(Join-Path $upgradeSource $asset.Name)) }
    $newPopup = Join-Path $upgradeSource 'popup.html'
    [IO.File]::AppendAllText($newPopup,'<!-- newer version -->')
    & $sync -Action Install -Owner Installer -Source $upgradeSource -StateRoot $localState -RollbackDir $undo
    if ((Get-FileHash -LiteralPath $newPopup).Hash -ne (Get-FileHash -LiteralPath (Join-Path $managed 'popup.html')).Hash) { throw 'Extension upgrade did not replace the old file at its stable path.' }
    if (@((ConvertFrom-Json ([IO.File]::ReadAllText($index))).Owners).Count -ne 2) { throw 'Missing shared extension ownership.' }
    & $sync -Action Rollback -Owner Installer -StateRoot $localState -RollbackDir $undo
    if ((Get-FileHash -LiteralPath $index).Hash -ne $oldIndex) { throw 'Extension rollback did not restore ownership.' }
    Compare-BrowserPayload $managed
    & $sync -Action Install -Owner Installer -Source $browser -StateRoot $localState
    & $sync -Action Remove -Owner Installer -StateRoot $localState
    Compare-BrowserPayload $managed
    $changed = Join-Path $managed 'popup.html'
    $note = Join-Path $managed 'user-note.txt'
    [IO.File]::WriteAllText($changed,'user edit')
    [IO.File]::WriteAllText($note,'user file')
    $null = & $sync -Action Install -Owner Portable -Source $browser -StateRoot $localState
    & $sync -Action Remove -Owner Portable -StateRoot $localState
    $null = & $sync -Action Install -Owner Installer -Source $browser -StateRoot $localState
    if ([IO.File]::Exists($index) -or [IO.File]::Exists((Join-Path $managed 'manifest.json')) -or
        [IO.File]::ReadAllText($changed) -ne 'user edit' -or [IO.File]::ReadAllText($note) -ne 'user file') { throw 'Unmanaged or modified extension files were overwritten or removed.' }
    Report 'The offline EXE contains the matching cursor runtime, browser extension and license. Extension rollback, shared portable ownership, uninstall and user-file preservation passed in isolation.'
    return
}

# The lifecycle test intentionally installs a desktop shortcut and changes the
# current user's real cursor. Restrict it to a disposable hosted runner.
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') {
    throw 'Run Lifecycle only on a disposable GitHub-hosted Windows runner. Archive is safe on a working profile.'
}

$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$desktop = [Environment]::GetFolderPath('DesktopDirectory')
$shortcut = Join-Path $desktop 'LIAN-Cursor.lnk'
$uninstallKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\LIAN-Cursor'
$installRoot = Join-Path $work '自选目录 (offline)\LIAN-Cursor'
$local = [Environment]::GetFolderPath('LocalApplicationData')
$browserFolder = Join-Path $local 'LIAN-Cursor\BrowserGrab'
$browserIndex = Join-Path $local 'LIAN-Cursor\BrowserGrab.files.json'
$restorePoint = Join-Path $local 'LianKeepsakeCursor\original.clixml'
if ((Test-Path -LiteralPath $uninstallKey) -or (Test-Path -LiteralPath $shortcut) -or (Test-Path -LiteralPath $restorePoint) -or (Test-Path -LiteralPath $browserFolder) -or (Test-Path -LiteralPath $browserIndex)) {
    throw 'Expected a clean runner profile.'
}
$initial = Read-Scheme
$beforeShortcuts = @(Get-ChildItem -LiteralPath $desktop -File -Filter '*.lnk' | ForEach-Object Name)

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class LianRunnerDesktop {
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern uint GetFinalPathNameByHandleW(Microsoft.Win32.SafeHandles.SafeFileHandle handle, System.Text.StringBuilder path, uint count, uint flags);
    public static string NormalizeFile(string path) {
        using (var stream=System.IO.File.Open(Environment.ExpandEnvironmentVariables(path),System.IO.FileMode.Open,System.IO.FileAccess.Read,System.IO.FileShare.ReadWrite | System.IO.FileShare.Delete)) {
            var text=new System.Text.StringBuilder(512);
            uint n=GetFinalPathNameByHandleW(stream.SafeFileHandle,text,(uint)text.Capacity,0);
            if(n>=text.Capacity) {
                text.Capacity=(int)n+1;
                n=GetFinalPathNameByHandleW(stream.SafeFileHandle,text,(uint)text.Capacity,0);
            }
            if(n==0) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
            return text.ToString();
        }
    }
    [DllImport("user32.dll", SetLastError=true)] static extern IntPtr OpenInputDesktop(uint flags, bool inherit, uint access);
    [DllImport("user32.dll", SetLastError=true)] static extern bool CloseDesktop(IntPtr desktop);
    [DllImport("user32.dll", CharSet=CharSet.Unicode, SetLastError=true)] static extern IntPtr LoadCursorW(IntPtr module, IntPtr id);
    [DllImport("user32.dll", SetLastError=true)] static extern IntPtr CopyIcon(IntPtr cursor);
    [DllImport("user32.dll", SetLastError=true)] static extern bool SetSystemCursor(IntPtr cursor, uint id);
    [DllImport("user32.dll", SetLastError=true)] static extern bool DestroyCursor(IntPtr cursor);
    [DllImport("user32.dll", EntryPoint="SystemParametersInfoW", SetLastError=true)] static extern bool Read(uint action, uint param, out int result, uint flags);
    [DllImport("user32.dll", EntryPoint="SystemParametersInfoW", SetLastError=true)] static extern bool Update(uint action, uint param, IntPtr data, uint flags);
    [DllImport("user32.dll")] static extern uint SetThreadCursorCreationScaling(uint dpi);
    public static string Check() {
        IntPtr desktop=OpenInputDesktop(0,false,1);
        if(desktop==IntPtr.Zero) return "no accessible Windows input desktop";
        CloseDesktop(desktop);
        int size;
        if(!Read(0x2028,0,out size,0) || size<=0) return "cursor base-size API is unavailable";
        try { uint previous=SetThreadCursorCreationScaling(96); SetThreadCursorCreationScaling(previous); }
        catch(EntryPointNotFoundException) { return "cursor creation DPI API is unavailable"; }
        IntPtr current=LoadCursorW(IntPtr.Zero,new IntPtr(32512));
        IntPtr copy=CopyIcon(current);
        if(copy==IntPtr.Zero) return "the runner cannot read a system cursor";
        if(!SetSystemCursor(copy,32512)){DestroyCursor(copy);return "the runner cannot set a system cursor";}
        if(!Update(0x57,0,IntPtr.Zero,2)) throw new InvalidOperationException("Could not reload the runner's original cursor.");
        return null;
    }
}
'@
$limitation = [LianRunnerDesktop]::Check()
if ($limitation) {
    # Start with a package-owned, disabled prior installation on this disposable
    # runner. This exercises the real EXE's upgrade and uninstall paths even
    # where Windows does not let the job change a live cursor.
    $previous = Join-Path $work 'previous version'
    $priorRuntime = Join-Path $previous 'app\disabled-fixture'
    [void][IO.Directory]::CreateDirectory($priorRuntime)
    [IO.File]::WriteAllText((Join-Path $priorRuntime '.lian-mouse.ini'), "[Package]`r`nOwner=volcano2306.LIAN-MOUSE.7942e792`r`n")
    [void][IO.Directory]::CreateDirectory((Join-Path $priorRuntime 'Color\Cursors'))
    $oldCursor=Join-Path $priorRuntime 'Color\Cursors\Arrow.cur'
    $oldUserFile=Join-Path $priorRuntime 'Color\user-note.txt'
    [IO.File]::WriteAllBytes($oldCursor,[byte[]]@(1))
    [IO.File]::WriteAllText($oldUserFile,'user file')
    $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Software\Microsoft\Windows\CurrentVersion\Uninstall\LIAN-MOUSE')
    try {
        $key.SetValue('InstallLocation',$previous)
        $key.SetValue('InstalledRuntime',$priorRuntime)
        $key.SetValue('DisplayVersion','0.0.0')
    } finally { $key.Dispose() }
    Report "Fresh activation, active upgrade and live cursor restoration could not be tested because $limitation. A disabled-installation fixture will exercise the actual EXE's installation and removal of files, Windows registration and shortcut."
    Write-Output "::warning::Interactive installation coverage unavailable: $limitation"
}

function Run-Install {
    # NSIS consumes /D= and the entire remainder of the command line.
    Invoke-Native $Installer "/S /D=$installRoot"
    if (!(Test-Path -LiteralPath $uninstallKey)) { throw 'Windows does not list the installed application.' }
    $arp = Get-ItemProperty -LiteralPath $uninstallKey
    if ($arp.DisplayVersion -ne ([Diagnostics.FileVersionInfo]::GetVersionInfo($Installer).ProductVersion)) {throw 'Registered version differs from the installer.'}
    if ([IO.Path]::GetFullPath($arp.InstallLocation).TrimEnd('\') -ne [IO.Path]::GetFullPath($installRoot).TrimEnd('\')) { throw 'The selected installation directory was ignored.' }
    if (!(Test-Path -LiteralPath $shortcut)) { throw 'The desktop shortcut is missing.' }
    $extras = @(Get-ChildItem -LiteralPath $desktop -File -Filter '*.lnk' | Where-Object Name -notin $beforeShortcuts)
    if ($extras.Count -ne 1 -or $extras[0].Name -ne 'LIAN-Cursor.lnk') { throw 'Expected exactly one new desktop shortcut.' }
    $runtime = Compare-Payload $installRoot
    Compare-BrowserPayload $browserFolder
    # Explorer's ShellLink object preserves Unicode paths across code pages.
    $shell = New-Object -ComObject Shell.Application
    try {
        $folder = $shell.NameSpace([IO.Path]::GetDirectoryName($shortcut))
        $link = $folder.ParseName([IO.Path]::GetFileName($shortcut)).GetLink
        $target = $link.Path
        $arguments = $link.Arguments
    } finally { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($shell) }
    $launcher = [Environment]::ExpandEnvironmentVariables($target)
    $scriptMatch = [regex]::Match($arguments, '(?i)(?:^|\s)-File\s+"(?<file>[^"]+)"\s*$')
    $expectedScript = Join-Path $runtime 'ChooseSize.ps1'
    if (![IO.File]::Exists($launcher) -or !$scriptMatch.Success) {
        throw "Invalid desktop shortcut. Target=[$launcher] Arguments=[$arguments] ExpectedScript=[$expectedScript]"
    }
    $actualScript = [Environment]::ExpandEnvironmentVariables($scriptMatch.Groups['file'].Value)
    $allowedLaunchers = @($powershell, (Join-Path $env:SystemRoot 'SysWOW64\WindowsPowerShell\v1.0\powershell.exe')) |
        Where-Object { [IO.File]::Exists($_) } | ForEach-Object { [LianRunnerDesktop]::NormalizeFile($_) }
    if ([LianRunnerDesktop]::NormalizeFile($launcher) -notin $allowedLaunchers -or
        ![IO.File]::Exists($actualScript) -or [LianRunnerDesktop]::NormalizeFile($actualScript) -ne [LianRunnerDesktop]::NormalizeFile($expectedScript)) {
        throw "Desktop shortcut points elsewhere. Target=[$launcher] Arguments=[$arguments] ExpectedScript=[$expectedScript]"
    }
    if (!$limitation) { Invoke-Native $launcher ($arguments + ' -CheckOnly') }
    return $runtime
}

$runtime = Run-Install
if ($limitation -and (([IO.File]::Exists($oldCursor)) -or ![IO.File]::Exists($oldUserFile))) {throw 'Legacy colour-pack cleanup changed unrelated files or left its old asset behind.'}
$fresh = Invoke-Theme $runtime 'GetState'
if (!$limitation) {
    if (!$fresh.Enabled -or $fresh.Mode -ne 'Color' -or $fresh.Size -ne 80 -or $fresh.AvailableSizes.Count -ne 18 -or
        $fresh.DisplayMode -ne 'Original' -or $fresh.SystemBaseSize -ne 32 -or $fresh.SharedWidthAtDisplayDpi -ne 80 -or
        $fresh.DefaultSize -ne $fresh.StandardDefaultSize) { throw 'The first installation did not activate original pixels and the standard default cursor size.' }
    $chooser = & $powershell -NoProfile -NonInteractive -STA -ExecutionPolicy RemoteSigned -File (Join-Path $runtime 'ChooseSize.ps1') -CheckOnly
    $controls = ($chooser -join [Environment]::NewLine | ConvertFrom-Json)
    if ($LASTEXITCODE -ne 0 -or $controls.Selected -ne 80 -or !$controls.BrowserExtensionAvailable) { throw 'The installed control panel failed its window, slider or extension check.' }
    $saved = (Get-FileHash -LiteralPath $restorePoint).Hash
    $legacy = Invoke-Theme $runtime 'SetSize' 64 'Inverted'
    if ($legacy.Mode -ne 'Color' -or $legacy.Size -ne 64) {throw 'The former style argument must select fixed colour at the requested size.'}
    $runtime = Run-Install
    $upgrade = Invoke-Theme $runtime 'GetState'
    if (!$upgrade.Enabled -or $upgrade.Mode -ne 'Color' -or $upgrade.Size -ne 64 -or (Get-FileHash -LiteralPath $restorePoint).Hash -ne $saved) { throw 'Reinstallation changed the active size, fixed-colour pack or restore point.' }
    $null = Invoke-Theme $runtime 'Restore'
    if ((Read-Scheme) -ne $initial) { throw 'Disabling the theme did not restore the original cursor settings.' }
} elseif ($fresh.Enabled -or (Read-Scheme) -ne $initial) {
    throw 'Installing over a disabled profile modified Windows cursor settings.'
}
$runtime = Run-Install
if ((Invoke-Theme $runtime 'GetState').Enabled -or (Read-Scheme) -ne $initial) { throw 'Reinstallation re-enabled a disabled theme.' }
if (!$limitation) { $null = Invoke-Theme $runtime 'Install' 80 'Color' }

$note = Join-Path $installRoot 'user-note.txt'
[IO.File]::WriteAllText($note, 'user file')
$browserNote = Join-Path $browserFolder 'user-note.txt'
[IO.File]::WriteAllText($browserNote,'user file')
$uninstall = Join-Path $installRoot 'Uninstall.exe'
# NSIS launches a temporary uninstaller to delete the original EXE. On
# Windows, Start-Process -Wait waits for the launcher and its descendants.
$launcher = Start-Process -FilePath $uninstall -ArgumentList '/S' -WindowStyle Hidden -Wait -PassThru
try { $exitCode = $launcher.ExitCode } finally { $launcher.Dispose() }
$final = Read-Scheme
if ($exitCode -ne 0 -or $final -ne $initial -or (Test-Path -LiteralPath $uninstallKey)) {
    $before = ConvertFrom-Json -InputObject $initial
    $after = ConvertFrom-Json -InputObject $final
    $changed = @(foreach ($key in $before.PSObject.Properties) {
        if ((ConvertTo-Json -InputObject $key.Value -Compress) -cne (ConvertTo-Json -InputObject $after.PSObject.Properties[$key.Name].Value -Compress)) { $key.Name }
    })
    throw ("Uninstall did not finish with the original Windows settings. Launcher={0}, registered={1}, runtime={2}, uninstaller={3}, changed fields=[{4}]." -f
        $exitCode,(Test-Path -LiteralPath $uninstallKey),(Test-Path -LiteralPath $runtime),[IO.File]::Exists($uninstall),($changed -join ', '))
}
if ((Test-Path -LiteralPath $shortcut) -or (Test-Path -LiteralPath $uninstallKey) -or (Test-Path -LiteralPath $runtime) -or [IO.File]::Exists($uninstall)) { throw 'Uninstall left installed files or shell registration behind.' }
if (![IO.File]::Exists($note) -or [IO.File]::ReadAllText($note) -ne 'user file') { throw 'Uninstall removed unrelated user data.' }
if ([IO.File]::Exists($browserIndex) -or [IO.File]::Exists((Join-Path $browserFolder 'manifest.json')) -or [IO.File]::ReadAllText($browserNote) -ne 'user file') { throw 'Uninstall removed unrelated browser files or left its own extension installed.' }
if (!$limitation) {
    Report 'A clean Windows installation, custom path with spaces and Unicode, single desktop shortcut, active and disabled reinstall, and uninstall with exact settings restoration all passed.'
} else {
    Report 'The original EXE installed its full payload to a custom path with spaces and Unicode, registered exactly one desktop shortcut, reinstalled over an inactive scheme and removed its files and registration. User files were preserved.'
}
