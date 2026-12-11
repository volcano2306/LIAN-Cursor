#requires -Version 5.1
[CmdletBinding()]
param(
    [string]$PayloadDir,
    [string]$OutputDir,
    [ValidatePattern('^\d{1,4}\.\d{1,4}\.\d{1,4}$')][string]$Version = '1.0.6',
    [string]$Compiler = 'makensis.exe'
)
$ErrorActionPreference = 'Stop'
if (!$PayloadDir) { $PayloadDir = Join-Path $PSScriptRoot '..\app' }
if (!$OutputDir) { $OutputDir = Join-Path $PSScriptRoot 'out' }
$payload = (Resolve-Path -LiteralPath $PayloadDir).Path
$browser = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\browser')).Path
$licenseFile = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..\LICENSE')).Path
$output = [IO.Directory]::CreateDirectory($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDir)).FullName
$compilerPath = (Get-Command $Compiler -CommandType Application -ErrorAction Stop).Source
$temp = [IO.Directory]::CreateDirectory((Join-Path ([IO.Path]::GetTempPath()) ('lian-nsis-'+[guid]::NewGuid().ToString('N')))).FullName
$enc = [Text.UTF8Encoding]::new($true)
$fileNames = @('ChooseSize.ps1','CursorTheme.ps1','SizeResources.ps1','CursorSizes.zip','preview.html','grab.css')
$cursorFiles = @('AppStarting.ani','Arrow.cur','Crosshair.cur','Grab.cur','Grabbing.cur','Hand.cur','Help.cur','IBeam.cur','No.cur','Person.cur','Pin.cur','SizeAll.cur','SizeNESW.cur','SizeNS.cur','SizeNWSE.cur','SizeWE.cur','UpArrow.cur','Wait.ani','Still\AppStarting.cur','Still\Wait.cur')
foreach($file in $cursorFiles) { $fileNames += (Join-Path 'Cursors' $file) }
try {
    $include = [Collections.Generic.List[string]]::new()
    $include.Add('!macro ExtractPayload destination')
    $ledger = [Collections.Generic.List[string]]::new()
    $directories = @{}
    foreach($file in $fileNames) {
        $path = Join-Path $payload $file
        $ledger.Add($file+'='+(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash)
        $dirName = [IO.Path]::GetDirectoryName($file)
        $outDir = '${destination}'
        if($dirName) {
            $outDir += '\' + $dirName
            $level = $dirName
            while($level) { $directories[$level] = $true; $level = [IO.Path]::GetDirectoryName($level) }
        }
        $include.Add('  SetOutPath "'+$outDir+'"')
        $include.Add('  File "${PAYLOAD}\'+$file+'"')
    }
    $include.Add('  SetOutPath "${destination}"')
    $include.Add('  File "/oname=app.ico" "${PRODUCTICON}"')
    $include.Add('  File "/oname=LICENSE.txt" "${LICENSE_FILE}"')
    $include.Add('!macroend')
    $include.Add('!macro ExtractBrowser destination')
    $include.Add('  SetOutPath "${destination}"')
    if (!(Test-Path -LiteralPath (Join-Path $browser 'manifest.json') -PathType Leaf)) { throw 'The extension manifest is missing.' }
    foreach ($file in (Get-ChildItem -LiteralPath $browser -Force | Sort-Object Name)) {
        if ($file.PSIsContainer -or $file.Name -notmatch '^[a-z0-9][a-z0-9._-]*$') { throw "Unexpected browser extension entry: $($file.Name)" }
        $include.Add('  File "${BROWSER}\'+$file.Name+'"')
        $ledger.Add('BrowserGrab\'+$file.Name+'='+(Get-FileHash -LiteralPath $file.FullName).Hash)
    }
    $include.Add('  File "/oname=LICENSE.txt" "${LICENSE_FILE}"')
    $include.Add('!macroend')
    $include.Add('!macro RemoveDualPack destination')
    foreach($file in $cursorFiles) { $include.Add('  Delete "${destination}\Color\Cursors\'+$file+'"') }
    $include.Add('  Delete "${destination}\Color\CursorSizes.zip"')
    foreach($dir in 'Color\Cursors\Still','Color\Cursors','Color') { $include.Add('  RMDir "${destination}\'+$dir+'"') }
    $include.Add('!macroend')
    $include.Add('!macro RemovePayload destination')
    foreach($file in $fileNames) { $include.Add('  Delete "${destination}\'+$file+'"') }
    $include.Add('  Delete "${destination}\app.ico"')
    $include.Add('  ReadINIStr $0 "${destination}\.lian-mouse.ini" "Package" "IncludesLicense"')
    $include.Add('  ${If} $0 == "1"')
    $include.Add('    Delete "${destination}\LICENSE.txt"')
    $include.Add('  ${EndIf}')
    $include.Add('  Delete "${destination}\.lian-mouse.ini"')
    foreach($dir in ($directories.Keys | Sort-Object {$_.Length} -Descending)) { $include.Add('  RMDir "${destination}\'+$dir+'"') }
    $include.Add('  RMDir "${destination}"')
    $include.Add('!macroend')
    $inc = Join-Path $temp 'payload.nsh'
    [IO.File]::WriteAllLines($inc,$include,$enc)
    $ledger.Add('app.ico='+(Get-FileHash -LiteralPath (Join-Path $PSScriptRoot 'app.ico')).Hash)
    $ledger.Add('LICENSE.txt='+(Get-FileHash -LiteralPath $licenseFile -Algorithm SHA256).Hash)
    $hash = [Security.Cryptography.SHA256]::Create()
    try { $id = [BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes(($ledger -join '|')))).Replace('-','').Substring(0,12) }
    finally { $hash.Dispose() }
    $artifact = Join-Path $output 'LIAN-Cursor-Setup.exe'
    $argsList = @('/INPUTCHARSET','UTF8','/V2','/WX',('/DPAYLOAD='+$payload),('/DBROWSER='+$browser),('/DPRODUCTICON='+(Join-Path $PSScriptRoot 'app.ico')),('/DLICENSE_FILE='+$licenseFile),('/DARTIFACT='+$artifact),('/DPAYLOAD_INCLUDE='+$inc),('/DRELEASE='+$Version),('/DBUILDID=v'+$Version+'-'+$id),(Join-Path $PSScriptRoot 'setup.nsi'))
    & $compilerPath @argsList
    if($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $artifact -PathType Leaf)) { throw "NSIS failed (exit $LASTEXITCODE)." }
    Get-FileHash -LiteralPath $artifact -Algorithm SHA256
} finally {
    $incPath = Join-Path $temp 'payload.nsh'
    if([IO.File]::Exists($incPath)) { [IO.File]::Delete($incPath) }
    [IO.Directory]::Delete($temp)
}
