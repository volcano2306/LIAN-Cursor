#requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Install','Remove','Rollback')][string]$Action,
    [Parameter(Mandatory)][ValidateSet('Installer','Portable')][string]$Owner,
    [string]$Source,
    [string]$License,
    [string]$StateRoot,
    [string]$RollbackDir
)
$ErrorActionPreference = 'Stop'
$format = 'volcano2306.LIAN-Cursor.BrowserGrab/1'
$legacyFormat = 'volcano2306.LIAN-MOUSE.BrowserGrab/1'
if (!$StateRoot) {
    $local = [Environment]::GetFolderPath('LocalApplicationData')
    $StateRoot = Join-Path $local 'LIAN-Cursor'
    $legacy = Join-Path $local 'LIAN-MOUSE'
    # Registered unpacked extensions must stay at the path previously selected in the browser.
    if (![IO.File]::Exists((Join-Path $StateRoot 'BrowserGrab.files.json')) -and
        [IO.File]::Exists((Join-Path $legacy 'BrowserGrab.files.json'))) {
        try {
            $indexData = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText((Join-Path $legacy 'BrowserGrab.files.json')))
            if ($indexData.Format -ceq $legacyFormat) { $StateRoot=$legacy; $format=$legacyFormat }
        } catch {}
    }
}
$folder = Join-Path $StateRoot 'BrowserGrab'
$index = Join-Path $StateRoot 'BrowserGrab.files.json'
$scratch = if ($RollbackDir) { $RollbackDir } else { Join-Path ([IO.Path]::GetTempPath()) ('lian-browser-'+[guid]::NewGuid().ToString('N')) }
$journal = Join-Path $scratch 'changes.json'

function Assert-PlainPath([string]$path) {
    if ((Test-Path -LiteralPath $path) -and ((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "Unexpected linked path: $path"
    }
}
function File-Hash([string]$path) {
    if ([IO.File]::Exists($path)) { return (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash }
}
function Check-Name([string]$name) {
    if ($name -notmatch '^[a-z0-9][a-z0-9._-]*$' -or $name -in 'previous-index','changes.json') { throw "Unexpected extension filename: $name" }
}
function Publish-File([string]$tmp,[string]$path) {
    if ([IO.File]::Exists($path)) {
        $save = $tmp + '.old'
        try { [IO.File]::Replace($tmp,$path,$save) }
        finally { if ([IO.File]::Exists($save)) { [IO.File]::Delete($save) } }
    } else { [IO.File]::Move($tmp,$path) }
}
function Write-JsonFile([string]$path,$value) {
    $tmp = $path + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
    try {
        [IO.File]::WriteAllText($tmp,(ConvertTo-Json -InputObject $value -Depth 5 -Compress),[Text.UTF8Encoding]::new($false))
        Publish-File $tmp $path
    } finally { if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) } }
}
function Read-JsonFile([string]$path) { return (ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($path))) }
function Remove-Empty([string]$dir) {
    if ([IO.Directory]::Exists($dir) -and ![IO.Directory]::GetFileSystemEntries($dir).Length) { [IO.Directory]::Delete($dir) }
}
function Undo-Changes {
    if (![IO.File]::Exists($journal)) { return }
    $state = Read-JsonFile $journal
    if ($state.Format -cne $format -or $state.Root -ne [IO.Path]::GetFullPath($StateRoot)) { throw 'Unexpected rollback journal.' }
    if ($state.AppliedIndex -and $state.AppliedIndex -ne (File-Hash $index)) { return }
    [void][IO.Directory]::CreateDirectory($folder)
    foreach ($item in $state.Changes) {
        Check-Name $item.Name
        $file = Join-Path $folder $item.Name
        Assert-PlainPath $file
        if ($state.AppliedIndex -and (File-Hash $file) -ne $item.NewHash) { continue }
        $backup = Join-Path $scratch $item.Name
        if ([IO.File]::Exists($backup)) { [IO.File]::Copy($backup,$file,$true) }
        elseif ([IO.File]::Exists($file)) { [IO.File]::Delete($file) }
    }
    $previous = Join-Path $scratch 'previous-index'
    if ([IO.File]::Exists($previous)) { [IO.File]::Copy($previous,$index,$true) }
    elseif ([IO.File]::Exists($index)) { [IO.File]::Delete($index) }
    [IO.File]::Delete($journal)
    Remove-Empty $folder
    Remove-Empty $StateRoot
}

$mutex = [Threading.Mutex]::new($false,'Local\LIAN-MOUSE-BrowserGrab-7942e792')
$locked = $false
try {
    try { $locked = $mutex.WaitOne(30000) } catch [Threading.AbandonedMutexException] { $locked = $true }
    if (!$locked) { throw 'Another browser extension update is running.' }
    Assert-PlainPath $StateRoot
    Assert-PlainPath $folder
    Assert-PlainPath $index
    if ($Action -eq 'Rollback') { Undo-Changes; return }

    $owned = @{}
    $owners = @()
    if ([IO.File]::Exists($index)) {
        try { $state = Read-JsonFile $index } catch { Write-Output 'Existing unmanaged ownership file preserved.'; return }
        if ($state.Format -cnotin @($format,$legacyFormat) -or !$state.Files -or !$state.Owners) { Write-Output 'Existing unmanaged ownership file preserved.'; return }
        foreach ($entry in $state.Files) {
            Check-Name $entry.Name
            if ($entry.Hash -notmatch '^[0-9a-f]{64}$') { throw 'Invalid extension file hash.' }
            $owned[$entry.Name] = $entry.Hash
        }
        $owners = @($state.Owners)
    } elseif ([IO.Directory]::Exists($folder) -and [IO.Directory]::GetFileSystemEntries($folder).Length) {
        Write-Output 'Existing unmanaged BrowserGrab directory preserved.'
        return
    }
    $desired = @{}
    $files = @{}
    if ($Action -eq 'Install') {
        if (!$Source -or ![IO.File]::Exists((Join-Path $Source 'manifest.json'))) { throw 'The browser extension manifest is missing.' }
        foreach ($file in (Get-ChildItem -LiteralPath $Source -Force)) {
            Check-Name $file.Name
            if ($file.PSIsContainer) { throw "Unexpected subdirectory: $($file.Name)" }
            $files[$file.Name] = $file.FullName
        }
        if ($License) { $files['LICENSE.txt'] = $License }
        if (!$files.ContainsKey('LICENSE.txt')) { throw 'The extension license is missing.' }
        foreach ($name in $files.Keys) { $desired[$name] = File-Hash $files[$name] }
        if ($Owner -notin $owners) { $owners += $Owner }
    } else {
        if ($Owner -notin $owners) { return }
        $owners = @($owners | Where-Object { $_ -ne $Owner })
        if ($owners.Count) { $state.Owners = $owners; Write-JsonFile $index $state; return }
    }

    $changes = @()
    foreach ($name in @(@($desired.Keys) + @($owned.Keys) | Sort-Object -Unique)) {
        $file = Join-Path $folder $name
        Assert-PlainPath $file
        $actual = File-Hash $file
        if ($actual -and $actual -ne $owned[$name]) {
            if ($Action -eq 'Install') { Write-Output "Modified or unmanaged extension file preserved: $name"; return }
            continue
        }
        if ($actual -ne $desired[$name]) { $changes += [pscustomobject]@{ Name = $name; NewHash = $desired[$name] } }
    }
    if ($Action -eq 'Install' -and !$changes.Count -and $state -and $Owner -in $state.Owners -and $desired.Count -eq $owned.Count) { return }
    [void][IO.Directory]::CreateDirectory($scratch)
    if ([IO.Directory]::GetFileSystemEntries($scratch).Length) { throw 'The rollback directory must be empty.' }
    if ([IO.File]::Exists($index)) { [IO.File]::Copy($index,(Join-Path $scratch 'previous-index')) }
    foreach ($item in $changes) {
        $file = Join-Path $folder $item.Name
        if ([IO.File]::Exists($file)) { [IO.File]::Copy($file,(Join-Path $scratch $item.Name)) }
    }
    $snapshot = [ordered]@{ Format=$format; Root=[IO.Path]::GetFullPath($StateRoot); Changes=@($changes) }
    Write-JsonFile $journal $snapshot
    try {
        [void][IO.Directory]::CreateDirectory($folder)
        foreach ($item in $changes) {
            $file = Join-Path $folder $item.Name
            if ($files.ContainsKey($item.Name)) {
                $staged = $file + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
                try {
                    [IO.File]::Copy($files[$item.Name],$staged)
                    if ((File-Hash $staged) -ne $desired[$item.Name]) { throw "Incomplete extension file: $($item.Name)" }
                    Publish-File $staged $file
                } finally { if ([IO.File]::Exists($staged)) { [IO.File]::Delete($staged) } }
            } else { [IO.File]::Delete($file) }
        }
        if ($Action -eq 'Install') {
            $entries = @(foreach ($name in ($desired.Keys | Sort-Object)) { [ordered]@{Name=$name; Hash=$desired[$name]} })
            Write-JsonFile $index ([ordered]@{Format=$format; Owners=@($owners); Files=$entries})
            if ($RollbackDir) {
                $snapshot.AppliedIndex = File-Hash $index
                Write-JsonFile $journal $snapshot
            }
        } else {
            [IO.File]::Delete($index)
            Remove-Empty $folder
            Remove-Empty $StateRoot
        }
    } catch { Undo-Changes; throw }
} finally {
    if (!$RollbackDir -and [IO.Directory]::Exists($scratch)) {
        foreach ($file in [IO.Directory]::GetFiles($scratch)) { [IO.File]::Delete($file) }
        Remove-Empty $scratch
    }
    if ($locked) { $mutex.ReleaseMutex() }
    $mutex.Dispose()
}
