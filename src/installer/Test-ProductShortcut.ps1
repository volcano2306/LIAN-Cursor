#requires -Version 5.1
param([Parameter(Mandatory)][string]$Link,[Parameter(Mandatory)][string]$Runtime)
$ErrorActionPreference = 'Stop'
if (![IO.File]::Exists($Link) -or ![IO.Directory]::Exists($Runtime)) { exit 1 }
$shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($Link)
$expected = '-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy RemoteSigned -File "' +
    [IO.Path]::Combine($Runtime,'ChooseSize.ps1') + '"'
$exe = [IO.Path]::Combine([Environment]::SystemDirectory,'WindowsPowerShell\v1.0\powershell.exe')
if ($shortcut.TargetPath -eq $exe -and $shortcut.Arguments -eq $expected) { exit 0 }
exit 1
