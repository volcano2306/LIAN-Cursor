#requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$PreviousInstaller,
    [Parameter(Mandatory)][string]$Installer,
    [Parameter(Mandatory)][ValidateSet('Enabled','Disabled')][string]$State
)
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') {
    throw 'Upgrade tests require a disposable Windows runner.'
}
$prior = (Resolve-Path -LiteralPath $PreviousInstaller).Path
$current = (Resolve-Path -LiteralPath $Installer).Path
if ((Get-FileHash -LiteralPath $prior).Hash -ne '2D37012E265C8094A517E48B74334F12BB2062D4A2DC532F2F4AE7D66BD2BA3B') {
    throw 'Unexpected v1.0.3 installer.'
}
$oldName = 'LIAN-MOUSE'
$newName = 'LIAN-Cursor'
$apps = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall'
$run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$desktop = [Environment]::GetFolderPath('DesktopDirectory')
$backup = Join-Path $env:LOCALAPPDATA 'LianKeepsakeCursor\original.clixml'
$oldBrowser = Join-Path $env:LOCALAPPDATA "$oldName\BrowserGrab"
$location = Join-Path $env:RUNNER_TEMP 'Original custom install location'
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
function Run-Package($path,$arguments) {
    $p = Start-Process -FilePath $path -ArgumentList $arguments -PassThru -WindowStyle Hidden -Wait
    try { if ($p.ExitCode -ne 0) { throw "Package returned $($p.ExitCode)" } }
    finally { $p.Dispose() }
}
function Read-Arrow {
    $key = Get-Item -LiteralPath 'HKCU:\Control Panel\Cursors'
    @($key.GetValue(''), $key.GetValue('Arrow'), $key.GetValue('IBeam'), $key.GetValue('SizeWE')) -join '|'
}
function Invoke-Controller($runtime, $action, [int]$size = 0) {
    $params = @('-NoProfile','-NonInteractive','-ExecutionPolicy','RemoteSigned','-File',
        (Join-Path $runtime 'CursorTheme.ps1'),'-Action',$action,'-Json')
    if ($size) { $params += @('-Size',$size) }
    $result = & $powershell @params
    if ($LASTEXITCODE) { throw "Controller failed on $action" }
    ($result -join [Environment]::NewLine) | ConvertFrom-Json
}
$original = Read-Arrow
Run-Package $prior "/S /D=$location"
$installed = Get-ItemProperty -LiteralPath "$apps\$oldName"
$null = Invoke-Controller $installed.InstalledRuntime 'SetSize' 64
if ($State -eq 'Disabled') { $null = Invoke-Controller $installed.InstalledRuntime 'Restore' }
$prevState = Invoke-Controller $installed.InstalledRuntime 'GetState'
if ($prevState.Enabled -ne ($State -eq 'Enabled') -or $prevState.PreferredSize -ne 64) { throw 'Legacy setup failed.' }
$beforeHash = (Get-FileHash -LiteralPath $backup).Hash
$destination = $location
if ($State -eq 'Disabled') {
    $destination = Join-Path $env:RUNNER_TEMP 'New custom install location'
    Run-Package $current "/S /D=$destination"
} else {
    Run-Package $current '/S'
}
$new = Get-ItemProperty -LiteralPath "$apps\$newName"
if ($new.DisplayName -ne $newName -or $new.DisplayVersion -ne [Diagnostics.FileVersionInfo]::GetVersionInfo($current).ProductVersion -or $new.InstallLocation -ne $destination) {
    throw 'Unexpected registered name, version or install directory.'
}
if ((Test-Path -LiteralPath "$apps\$oldName") -or (Test-Path -LiteralPath (Join-Path $desktop "$oldName.lnk")) -or
    !(Test-Path -LiteralPath (Join-Path $desktop "$newName.lnk"))) { throw 'Desktop or uninstall registration was not migrated.' }
$stateAfter = Invoke-Controller $new.InstalledRuntime 'GetState'
if ($stateAfter.Enabled -ne $prevState.Enabled -or $stateAfter.PreferredSize -ne $prevState.PreferredSize -or
    ($stateAfter.Enabled -and $stateAfter.Size -ne 64)) { throw 'Upgrade changed activation or selected size.' }
if ($stateAfter.DisplayMode -ne 'Original' -or
    ($stateAfter.Enabled -and ($stateAfter.SystemBaseSize -ne 32 -or $stateAfter.SharedWidthAtDisplayDpi -ne 64))) {
    throw 'Legacy upgrade did not select automatic original-pixel rendering.'
}
if ((Get-FileHash -LiteralPath $backup).Hash -ne $beforeHash) { throw 'Upgrade replaced the original recovery point.' }
if ($State -eq 'Enabled' -and (Get-Item -LiteralPath 'HKCU:\Control Panel\Cursors').GetValue('') -cne $newName) {
    throw 'Active theme still has the old name.'
}
if ($State -eq 'Disabled' -and (Read-Arrow) -ne $original) { throw 'The disabled upgrade replaced active Windows cursors.' }
$startup = Get-Item -LiteralPath $run -ErrorAction SilentlyContinue
if ($startup -and $startup.GetValueNames() -contains "$oldName-ThemeSize") { throw 'Old startup entry remains.' }
$extension = Get-Content -Raw -LiteralPath (Join-Path $oldBrowser 'manifest.json') -Encoding UTF8 | ConvertFrom-Json
if (!$extension.name.StartsWith($newName)) { throw 'Registered unpacked extension was not updated at its stable path.' }
Run-Package (Join-Path $destination 'Uninstall.exe') '/S'
if ((Read-Arrow) -ne $original -or (Test-Path -LiteralPath "$apps\$newName") -or (Test-Path -LiteralPath (Join-Path $desktop "$newName.lnk"))) {
    throw 'Uninstall after upgrade failed to restore the original profile.'
}
Write-Output "Real v1.0.3 $State upgrade passed with the expected install directory, 64px preference and recovery point."
