param([string]$Output)
$ErrorActionPreference = 'Stop'
if (-not $Output) {
    $Output = Join-Path (Split-Path -Parent $PSScriptRoot) 'LIAN-MOUSE.exe'
}
$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path -LiteralPath $compiler)) {
    $compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
}
$arguments = @('/nologo','/target:winexe','/optimize+','/platform:anycpu','/utf8output','/codepage:65001',
    ("/out:" + $Output),("/win32manifest:" + (Join-Path $PSScriptRoot 'app.manifest')),
    ("/win32icon:" + (Join-Path $PSScriptRoot 'art\app.ico')),
    '/r:System.dll','/r:System.Core.dll','/r:System.Drawing.dll',
    '/r:System.Windows.Forms.dll','/r:System.Web.Extensions.dll')
foreach ($size in 32,40,48,56,64,72,80,88,96,104,112,120,128) {
    $arguments += '/resource:' + (Join-Path $PSScriptRoot ("art\{0}.png" -f $size)) + ",Arrow.$size.png"
}
$arguments += (Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.cs' -File).FullName
& $compiler @arguments
if ($LASTEXITCODE -ne 0) { throw "Compiler exit code $LASTEXITCODE" }
Get-Item -LiteralPath $Output
