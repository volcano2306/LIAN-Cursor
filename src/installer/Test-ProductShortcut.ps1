#requires -Version 5.1
param([Parameter(Mandatory)][string]$Link,[Parameter(Mandatory)][string]$Runtime)
$ErrorActionPreference = 'Stop'
if (![IO.File]::Exists($Link) -or ![IO.Directory]::Exists($Runtime)) { exit 1 }
$shell = New-Object -ComObject Shell.Application
try {
    $folder = $shell.NameSpace([IO.Path]::GetDirectoryName($Link))
    $shortcut = $folder.ParseName([IO.Path]::GetFileName($Link)).GetLink
    $target = [Environment]::ExpandEnvironmentVariables($shortcut.Path)
    $arguments = $shortcut.Arguments
} finally { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($shell) }
$pattern = '^-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy RemoteSigned -File "(?<script>[^"]+)"$'
if ($arguments -notmatch $pattern) { exit 1 }
$script = [Environment]::ExpandEnvironmentVariables($Matches.script)
if (![IO.File]::Exists($script) -or ![IO.File]::Exists($target)) { exit 1 }
# Compare both long and DOS path forms. Windows stores known shell targets in either form.
$files = New-Object -ComObject Scripting.FileSystemObject
function Get-FilePath([string]$path) {
    $file = $files.GetFile($path)
    if ($file.ShortPath) { return $file.ShortPath }
    return $file.Path
}
try {
    $expected = [IO.Path]::Combine($Runtime,'ChooseSize.ps1')
    if (![IO.File]::Exists($expected) -or (Get-FilePath $script) -ne (Get-FilePath $expected)) { exit 1 }
    $targetPath = Get-FilePath $target
    foreach ($system in ([Environment]::SystemDirectory),(Join-Path $env:SystemRoot 'SysWOW64')) {
        $exe = [IO.Path]::Combine($system,'WindowsPowerShell\v1.0\powershell.exe')
        if ([IO.File]::Exists($exe) -and $targetPath -eq (Get-FilePath $exe)) { exit 0 }
    }
} finally { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($files) }
exit 1
