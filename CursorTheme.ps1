#requires -Version 5.1
[CmdletBinding()]
param(
    [ValidateSet('GetState','Install','Restore','SetSize')][string]$Action = 'Install',
    [int]$Size,
    [switch]$Json
)

$ErrorActionPreference = 'Stop'
$themeName = 'LIAN-MOUSE'
$legacyName = 'LIAN 拾光'
$roles = @('Arrow', 'Help', 'AppStarting', 'Wait', 'Crosshair', 'IBeam', 'NWPen', 'No',
    'SizeNS', 'SizeWE', 'SizeNWSE', 'SizeNESW', 'SizeAll', 'UpArrow', 'Hand', 'Pin', 'Person')
$penRole = 'NWPen'
$penIndex = [Array]::IndexOf($roles, $penRole)
$activeNames = @('', 'Scheme Source') + $roles
# 沿用旧安装目录，让现有用户继续使用原始备份和光标缓存。
$storageFolder = 'LianKeepsakeCursor'
$profilePrefix = '%LOCALAPPDATA%\' + $storageFolder + '\'
$dataDir = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) $storageFolder
$backupPath = Join-Path $dataDir 'original.clixml'
$sizes = @(32,40,48,56,64,72,80,88,96,104,112,120,128)
$sizeSpecified = $PSBoundParameters.ContainsKey('Size')
$sizeKeyPath = 'Software\Microsoft\Accessibility'
if ($Json) { [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false) }

function Initialize-NativeMethods {
    if ('LianMouse.ControlNative' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace LianMouse {
    public static class ControlNative {
        [DllImport("user32.dll", EntryPoint="SystemParametersInfoW", ExactSpelling=true, SetLastError=true)]
        public static extern bool Query(uint action, uint unused, out int result, uint flags);
        [DllImport("user32.dll", EntryPoint="SystemParametersInfoW", ExactSpelling=true, SetLastError=true)]
        public static extern bool Update(uint action, uint unused, IntPtr data, uint flags);
        [DllImport("kernel32.dll", EntryPoint="MoveFileExW", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
        public static extern bool MoveBackup(string source, string destination, uint flags);
        [DllImport("user32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        static extern IntPtr LoadCursorW(IntPtr module, IntPtr cursor);
        [DllImport("user32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        static extern IntPtr LoadImageW(IntPtr module, string file, uint type, int width, int height, uint flags);
        [DllImport("user32.dll", SetLastError=true)] static extern bool SetSystemCursor(IntPtr cursor,uint id);
        [DllImport("user32.dll")] static extern bool DestroyCursor(IntPtr cursor);
        [DllImport("user32.dll")] static extern bool GetIconInfo(IntPtr cursor,out IconInfo info);
        [DllImport("gdi32.dll")] static extern int GetObjectW(IntPtr bmp,int bytes,out Bitmap bitmap);
        [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr handle);
        [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
        [DllImport("user32.dll")] static extern uint SetThreadCursorCreationScaling(uint dpi);
        [DllImport("user32.dll")] static extern uint GetDpiForSystem();
        [DllImport("user32.dll")] static extern int GetSystemMetricsForDpi(int metric,uint dpi);
        [StructLayout(LayoutKind.Sequential)] struct IconInfo {public int icon,x,y; public IntPtr mask,color;}
        [StructLayout(LayoutKind.Sequential)] struct Bitmap {public int type,width,height,stride; public ushort planes,bits; public IntPtr pixels;}
        public static int MonitorPixels(int size) {
            IntPtr prev=SetThreadDpiAwarenessContext(new IntPtr(-4));
            try {
                int baseWidth=GetSystemMetricsForDpi(13,96);
                int displayWidth=GetSystemMetricsForDpi(13,GetDpiForSystem());
                return baseWidth>0 && displayWidth>0 ? (int)Math.Round(size*(double)displayWidth/baseWidth) : size;
            } finally {if(prev!=IntPtr.Zero)SetThreadDpiAwarenessContext(prev);}
        }
        public static int SharedWidth(int id) {
            IntPtr h=LoadCursorW(IntPtr.Zero,new IntPtr(id));
            IconInfo info; Bitmap bmp;
            if(h==IntPtr.Zero || !GetIconInfo(h,out info))return 0;
            try {
                IntPtr image=info.color!=IntPtr.Zero?info.color:info.mask;
                if(GetObjectW(image,Marshal.SizeOf(typeof(Bitmap)),out bmp)<=0)return 0;
                int height=info.color!=IntPtr.Zero?bmp.height:bmp.height/2;
                return bmp.width==height ? bmp.width : 0;
            } finally {
                if(info.color!=IntPtr.Zero)DeleteObject(info.color);
                if(info.mask!=IntPtr.Zero)DeleteObject(info.mask);
            }
        }
        public static void SetRole(uint id,string path,int pixels) {
            uint prev=0; bool hasScaling=true;
            try {prev=SetThreadCursorCreationScaling(1);} catch(EntryPointNotFoundException){hasScaling=false;}
            try {
                IntPtr h=LoadImageW(IntPtr.Zero,path,2,pixels,pixels,16);
                if(h==IntPtr.Zero)throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
                if(!SetSystemCursor(h,id)){
                    int error=Marshal.GetLastWin32Error(); DestroyCursor(h);
                    throw new System.ComponentModel.Win32Exception(error);
                }
            } finally {if(hasScaling)SetThreadCursorCreationScaling(prev);}
        }
    }
}
'@
}

function Update-CursorDisplay {
    if (-not [LianMouse.ControlNative]::Update(0x0057, 0, [IntPtr]::Zero, 2)) {
        $code = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
        throw "Windows 未能刷新鼠标指针（错误码 $code）。"
    }
}

function Set-LiveSize([int]$pixels) {
    # 0x2028/0x2029 是 Windows 10/11 的实时基准尺寸操作。只在原生读回成功时接受更新。
    $actual = 0
    if ([LianMouse.ControlNative]::Query(0x2028,0,[ref]$actual,0) -and $actual -eq $pixels) { return }
    if (-not [LianMouse.ControlNative]::Update(0x2029,0,[IntPtr]$pixels,3) -or
        -not [LianMouse.ControlNative]::Query(0x2028,0,[ref]$actual,0)) {
        throw 'Windows 未能应用所选的指针尺寸。'
    }
    if ($actual -ne $pixels) { throw "Windows 将 $pixels 像素调整为了 $actual 像素。" }
}

function Confirm-LiveRoles($paths,[int]$pixels,$beforeSizing) {
    $ids=@{Arrow=32512;IBeam=32513;Wait=32514;Crosshair=32515;UpArrow=32516;SizeNWSE=32642;
        SizeNESW=32643;SizeWE=32644;SizeNS=32645;SizeAll=32646;No=32648;Hand=32649;
        AppStarting=32650;Help=32651;Pin=32671;Person=32672}
    # 同一调用线程看到的共享句柄可能是基准尺寸，也可能按系统显示器 DPI 缩放。
    $expected=$pixels
    if ($beforeSizing.ArrowWidth -gt 0 -and $beforeSizing.ArrowWidth -ne $beforeSizing.Live -and
        $beforeSizing.ArrowWidth -eq [LianMouse.ControlNative]::MonitorPixels($beforeSizing.Live)) {
        $expected=[LianMouse.ControlNative]::MonitorPixels($pixels)
    }
    foreach($role in $ids.Keys) {
        $id=$ids[$role]
        $width=[LianMouse.ControlNative]::SharedWidth($id)
        if ($width -eq $expected) { continue }
        $file=[Environment]::ExpandEnvironmentVariables($paths[$role])
        [LianMouse.ControlNative]::SetRole($id,$file,$expected)
        if ([LianMouse.ControlNative]::SharedWidth($id) -ne $expected) {
            throw "Windows 未能按所选尺寸显示 $role 指针。"
        }
    }
}

function Get-ThemePaths([int]$pixels) {
    $enabled = 1
    $useStill = [LianMouse.ControlNative]::Query(0x1042, 0, [ref]$enabled, 0) -and $enabled -eq 0
    $sourceDir = Join-Path $PSScriptRoot 'Cursors'
    $systemFiles = [ordered]@{}
    foreach ($role in $roles) {
        if ($role -eq $penRole) { continue }
        $systemFiles[$role] = if ($role -in 'AppStarting', 'Wait') { "$role.ani" } else { "$role.cur" }
    }
    # 安装 16 个系统角色。两枚抓手供应用使用，手写指针沿用用户设置。
    $packageFiles = @($systemFiles.Values) + @('Grab.cur', 'Grabbing.cur', 'Still\Wait.cur', 'Still\AppStarting.cur')
    $items = foreach ($file in $packageFiles) {
        $source = Join-Path $sourceDir $file
        if (-not [IO.File]::Exists($source)) { throw "缺少指针文件：$file。请完整解压后重试。" }
        [pscustomobject]@{ Name = $file; Source = $source; Hash = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash }
    }

    # 以内容区分版本，重复安装同一套指针会复用已校验的文件。
    $ledger = "single-v1|$pixels|" + (($items | ForEach-Object { $_.Name + '=' + $_.Hash }) -join '|')
    if ($pixels -notin 32,48,64,96,128) {
        $extra = Join-Path $PSScriptRoot 'CursorSizes.zip'
        if (-not [IO.File]::Exists($extra)) { throw '缺少 CursorSizes.zip，请完整解压程序包。' }
        $ledger += '|intermediate=' + (Get-FileHash -LiteralPath $extra -Algorithm SHA256).Hash
    }
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $digest = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($ledger)) } finally { $sha.Dispose() }
    $version = ([BitConverter]::ToString($digest) -replace '-', '').Substring(0, 24)
    $dest = Join-Path $dataDir $version
    [void][IO.Directory]::CreateDirectory((Join-Path $dest 'Still'))
    $hashFile = Join-Path $dest 'checksums.clixml'
    $hashes = @{}
    if ([IO.File]::Exists($hashFile)) {
        try { $cache = Import-Clixml -LiteralPath $hashFile; if ($cache -is [hashtable]) { $hashes=$cache } } catch { }
    }
    $changed = $false
    foreach ($item in $items) {
        $target = Join-Path $dest $item.Name
        if ($hashes.ContainsKey($item.Name) -and [IO.File]::Exists($target) -and
            (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -eq $hashes[$item.Name]) { continue }
        $pending = $target + '.pending'
        Write-LianSizedCursor -Source $item.Source -Destination $pending -Size $pixels
        $hashes[$item.Name] = (Get-FileHash -LiteralPath $pending -Algorithm SHA256).Hash
        if (-not [LianMouse.ControlNative]::MoveBackup($pending,$target,9)) {
            throw "无法保存指针文件：$($item.Name)。"
        }
        $changed = $true
    }
    if ($changed) { $hashes | Export-Clixml -LiteralPath $hashFile -Force }
    $paths = @{}
    foreach ($role in $systemFiles.Keys) {
        $selected = $systemFiles[$role]
        if ($useStill -and $selected.EndsWith('.ani')) { $selected = 'Still\' + [IO.Path]::ChangeExtension($selected,'cur') }
        $paths[$role] = $profilePrefix + $version + '\' + $selected
    }
    return $paths
}

function Read-Entry($key, [string]$name) {
    $entry = [ordered]@{ Name = $name; Exists = $null -ne $key -and $key.GetValueNames() -contains $name; Kind = ''; Data = $null }
    if ($entry.Exists) {
        $entry.Kind = $key.GetValueKind($name).ToString()
        $entry.Data = $key.GetValue($name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    }
    [pscustomobject]$entry
}

function Get-Snapshot {
    $base = Read-Entry $cursorKey 'CursorBaseSize'
    $live = 0
    if (-not [LianMouse.ControlNative]::Query(0x2028,0,[ref]$live,0) -or $live -le 0) {
        $live = Get-ConfiguredSize $base
    }
    [pscustomobject]@{
        Format = 1
        Restored = $false
        Active = @(foreach ($name in $activeNames) { Read-Entry $cursorKey $name })
        # 保留旧备份字段，同时独立保存公开名称原有的注册表值。
        Scheme = Read-Entry $schemeKey $legacyName
        PublicScheme = Read-Entry $schemeKey $themeName
        Sizing = [pscustomobject]@{ Base = $base; Step = Read-Entry $accessKey 'CursorSize'; Live = $live
            ArrowWidth = [LianMouse.ControlNative]::SharedWidth(32512) }
    }
}

function Get-ConfiguredSize($base) {
    $n = 0
    if ($base.Exists -and [int]::TryParse([string]$base.Data,[ref]$n) -and $n -gt 0) { return $n }
    return 32
}

function Get-ControllerState {
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Control Panel\Cursors')
    try {
        Initialize-NativeMethods
        $live = 0
        if (-not [LianMouse.ControlNative]::Query(0x2028,0,[ref]$live,0) -or $live -le 0) {
            $live = Get-ConfiguredSize (Read-Entry $key 'CursorBaseSize')
        }
        [pscustomobject]@{
            Enabled = Test-ActiveTheme $key
            Size = $live
            EffectiveSize = [LianMouse.ControlNative]::SharedWidth(32512)
            AvailableSizes = $sizes
        }
    } finally { if ($key) { $key.Dispose() } }
}

function Write-Result([string]$message) {
    if ($Json) { Get-ControllerState | ConvertTo-Json -Compress }
    elseif ($Action -eq 'GetState') { Get-ControllerState }
    else { Write-Host $message }
}

function Assert-Snapshot($saved) {
    if ($saved.Format -ne 1 -or $saved.Restored -isnot [bool] -or $saved.Active.Count -ne $activeNames.Count -or
        $saved.Scheme.Name -cne $legacyName -or ($null -ne $saved.PublicScheme -and $saved.PublicScheme.Name -cne $themeName)) {
        throw '备份格式不正确，未修改现有指针。'
    }
    for ($i = 0; $i -lt $activeNames.Count; $i++) {
        if ($saved.Active[$i].Name -cne $activeNames[$i]) { throw '备份内的指针名称不匹配。' }
    }
    $entries = @($saved.Active) + @($saved.Scheme)
    if ($null -ne $saved.PublicScheme) { $entries += $saved.PublicScheme }
    if ($null -ne $saved.Sizing) {
        if ($saved.Sizing.Base.Name -cne 'CursorBaseSize' -or $saved.Sizing.Step.Name -cne 'CursorSize' -or
            $saved.Sizing.Live -isnot [int] -or $saved.Sizing.Live -le 0) { throw '备份内的指针尺寸无效。' }
        $entries += @($saved.Sizing.Base,$saved.Sizing.Step)
    }
    foreach ($entry in $entries) {
        if ($entry.Exists -isnot [bool] -or ($entry.Exists -and $entry.Kind -notin @('String','ExpandString','DWord','QWord','MultiString','Binary','None'))) {
            throw '备份内的注册表值无效。'
        }
    }
}

function Restore-Entry($key, $entry) {
    if (-not $entry.Exists) { $key.DeleteValue($entry.Name, $false); return }
    $kind = [Microsoft.Win32.RegistryValueKind]$entry.Kind
    $data = $entry.Data
    switch ($entry.Kind) {
        'MultiString' { $data = [string[]]$data }
        'Binary'      { $data = [byte[]]$data }
        'None'        { $data = [byte[]]$data }
        'DWord'       { $data = [int]$data }
        'QWord'       { $data = [long]$data }
    }
    $key.SetValue($entry.Name, $data, $kind)
}

function Restore-Snapshot($saved) {
    Restore-Sizing $saved.Sizing
    foreach ($entry in $saved.Active) { Restore-Entry $cursorKey $entry }
    Restore-Entry $schemeKey $saved.Scheme
    if ($null -ne $saved.PublicScheme) { Restore-Entry $schemeKey $saved.PublicScheme }
}

function Restore-Sizing($sizing) {
    if ($null -eq $sizing) { return }
    Set-LiveSize $sizing.Live
    Restore-Entry $cursorKey $sizing.Base
    Restore-Entry $accessKey $sizing.Step
}

function Confirm-RestoredArrow($saved) {
    if ($null -eq $saved.Sizing -or $saved.Sizing.ArrowWidth -le 0) { return }
    $pixels=[int]$saved.Sizing.ArrowWidth
    $width=[LianMouse.ControlNative]::SharedWidth(32512)
    if ($width -eq $pixels) { return }
    # 用户可能在不同缩放比例的显示器上恢复。基准值由 Set-LiveSize 单独核验。
    $base=[int]$saved.Sizing.Live
    if ($width -gt 0 -and $width -in $base,([LianMouse.ControlNative]::MonitorPixels($base))) { return }
    $original=[Environment]::ExpandEnvironmentVariables([string]$saved.Active[2].Data)
    if ([IO.File]::Exists($original)) { [LianMouse.ControlNative]::SetRole(32512,$original,$pixels) }
    if ([LianMouse.ControlNative]::SharedWidth(32512) -ne $pixels) { throw 'Windows 未能恢复原箭头的显示尺寸。' }
}

function Get-ManagedRelative([string]$path) {
    if (-not $path) { return '' }
    $path = $path.Replace('/', '\')
    foreach ($prefix in $profilePrefix, ($dataDir + '\')) {
        if ($path.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)) { return $path.Substring($prefix.Length) }
    }
    return ''
}

function Test-OwnedFields([string[]]$fields) {
    if ($fields.Count -ne $roles.Count) { return $false }
    $arrow = Get-ManagedRelative $fields[0]
    if ($arrow -notmatch '^([0-9a-f]{24})\\Arrow\.cur$') { return $false }
    $dir = $Matches[1] + '\'
    for ($i=1; $i -lt $roles.Count; $i++) {
        $role=$roles[$i]
        if ($role -eq $penRole) { continue }
        $actual=Get-ManagedRelative $fields[$i]
        if ($role -in 'AppStarting','Wait') {
            if ($actual -notin ($dir+$role+'.ani'),($dir+'Still\'+$role+'.cur')) { return $false }
        } elseif ($actual -ne ($dir+$role+'.cur')) { return $false }
    }
    return $true
}

function Test-OwnedScheme($entry) {
    if (-not $entry.Exists -or $entry.Kind -notin 'String','ExpandString') { return $false }
    return Test-OwnedFields (([string]$entry.Data).Split(','))
}

function Test-ActiveTheme($key) {
    $name=(Read-Entry $key '').Data
    if ($name -notin $themeName,$legacyName) { return $false }
    $fields = @(foreach ($role in $roles) { [string](Read-Entry $key $role).Data })
    if (Test-OwnedFields $fields) { return $true }
    # 用户可以单独调整某个活动角色。仍由本程序持有的命名方案及其箭头可以识别此情形。
    $schemes=$key.OpenSubKey('Schemes')
    try {
        $entry=Read-Entry $schemes $name
        if (-not (Test-OwnedScheme $entry)) { return $false }
        return (Get-ManagedRelative $fields[0]) -eq (Get-ManagedRelative (([string]$entry.Data).Split(',')[0]))
    } finally { if ($schemes) { $schemes.Dispose() } }
}

function Test-LegacyPen([string]$path) {
    # 精确匹配旧版安装器的内容版本目录，保留用户其他目录中同名的手写指针。
    return (Get-ManagedRelative $path) -match '^[0-9A-F]{24}\\NWPen\.cur$'
}

function Get-PenForUpgrade($current, $saved) {
    if (-not (Test-LegacyPen $current.Data)) { return $current }
    if ($null -ne $saved) {
        $original = $saved.Active[2 + $penIndex]
        if (-not (Test-LegacyPen $original.Data)) { return $original }
    }
    $default = '%SystemRoot%\Cursors\aero_pen.cur'
    if (-not [IO.File]::Exists([Environment]::ExpandEnvironmentVariables($default))) { $default = '' }
    return [pscustomobject]@{ Name = $penRole; Exists = $true; Kind = 'ExpandString'; Data = $default }
}

function Restore-NamedScheme($entry, $pen) {
    if ($entry.Exists -and $entry.Kind -in 'String','ExpandString') {
        $fields = ([string]$entry.Data).Split(',')
        if ($fields.Count -gt $penIndex -and (Test-LegacyPen $fields[$penIndex])) {
            $fields[$penIndex] = [string]$pen.Data
            $schemeKey.SetValue($entry.Name, ($fields -join ','), [Microsoft.Win32.RegistryValueKind]$entry.Kind)
            return
        }
    }
    Restore-Entry $schemeKey $entry
}

function Save-Backup($record) {
    $pending = Join-Path $dataDir 'original.pending.clixml'
    $record | Export-Clixml -LiteralPath $pending -Depth 6 -Force
    Assert-Snapshot (Import-Clixml -LiteralPath $pending)
    if (-not [LianMouse.ControlNative]::MoveBackup($pending, $backupPath, 9)) {
        $code = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
        throw "Windows 未能保存指针备份（错误码 $code）。"
    }
}

$lock = $null
$cursorKey = $null
$schemeKey = $null
$accessKey = $null
try {
    if ($Action -eq 'GetState') { Write-Result; return }
    if (($sizeSpecified -and ($Size -notin $sizes -or $Action -eq 'Restore')) -or ($Action -eq 'SetSize' -and -not $sizeSpecified)) {
        throw '请选择 32 至 128 像素间的 8 像素档位。'
    }
    if ($Action -eq 'SetSize' -and -not (Get-ControllerState).Enabled) { throw '请先启用 LIAN-MOUSE，再调节尺寸。' }
    if ($Action -eq 'Restore' -and -not [IO.Directory]::Exists($dataDir)) {
        if ((Get-ControllerState).Enabled) { throw '找不到启用前的备份，无法恢复原指针。' }
        Write-Result '没有需要恢复的备份。'
        return
    }
    [void][IO.Directory]::CreateDirectory($dataDir)
    try {
        $lock = [IO.File]::Open((Join-Path $dataDir 'session.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
    } catch [IO.IOException] { throw '无法锁定指针配置。如果安装或恢复正在运行，请稍后重试。' }
    $saved = $null
    if ([IO.File]::Exists($backupPath)) {
        $saved = Import-Clixml -LiteralPath $backupPath
        Assert-Snapshot $saved
    } elseif ($Action -eq 'Restore') {
        if ((Get-ControllerState).Enabled) { throw '找不到启用前的备份，无法恢复原指针。' }
        Write-Result '没有需要恢复的备份。'
        return
    }

    Initialize-NativeMethods
    $cursorKey = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Control Panel\Cursors')
    $schemeKey = $cursorKey.CreateSubKey('Schemes')
    $accessKey = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($sizeKeyPath)
    $before = Get-Snapshot
    $currentPen = $before.Active[2 + $penIndex]
    $pen = Get-PenForUpgrade $currentPen $saved
    $isActive = Test-ActiveTheme $cursorKey
    $isRegistered = Test-OwnedScheme $before.PublicScheme
    $oldRegistered = Test-OwnedScheme $before.Scheme
    $activating = $Action -in 'Install','SetSize'
    if ($Action -eq 'SetSize' -and -not $isActive) { throw '请先启用 LIAN-MOUSE，再调节尺寸。' }
    if ($activating -and $isActive -and $null -eq $saved) {
        throw '找不到启用前的备份。请在 Windows 鼠标设置中选好希望恢复的方案，再启用 LIAN-MOUSE。'
    }
    if ($activating) {
        if (-not $sizeSpecified) {
            $Size = $sizes | Sort-Object { [Math]::Abs($_ - $before.Sizing.Live) } | Select-Object -First 1
        }
        . (Join-Path $PSScriptRoot 'SizeResources.ps1')
        $paths = Get-ThemePaths $Size
    }
    if ($activating -and ($null -eq $saved -or $saved.Restored -or -not $isActive)) {
        $baseline = Get-Snapshot
        if ($null -ne $saved) {
            if ($isActive) { $baseline.Active = $saved.Active }
            if ($oldRegistered) { $baseline.Scheme = $saved.Scheme }
            if ($isRegistered -and $null -ne $saved.PublicScheme) { $baseline.PublicScheme = $saved.PublicScheme }
        }
        if (Test-LegacyPen $baseline.Active[2 + $penIndex].Data) { $baseline.Active[2 + $penIndex] = $pen }
        Save-Backup $baseline
        $saved = $baseline
    } elseif ($activating -and ($null -eq $saved.Sizing -or $null -eq $saved.PublicScheme)) {
        if ($null -eq $saved.Sizing) { $saved | Add-Member -NotePropertyName Sizing -NotePropertyValue $before.Sizing -Force }
        if ($null -eq $saved.PublicScheme) { $saved | Add-Member -NotePropertyName PublicScheme -NotePropertyValue $before.PublicScheme -Force }
        Save-Backup $saved
    } elseif ($Action -eq 'Restore' -and $saved.Restored -and -not $isActive) {
        Write-Result '当前已使用其他鼠标指针。'
        return
    }
    try {
        if ($activating) {
            $expand = [Microsoft.Win32.RegistryValueKind]::ExpandString
            Set-LiveSize $Size
            foreach ($role in $paths.Keys) { $cursorKey.SetValue($role, $paths[$role], $expand) }
            Restore-Entry $cursorKey $pen
            $paths[$penRole] = [string]$pen.Data
            $fields = foreach ($role in $roles) { $paths[$role] }
            $schemeKey.SetValue($themeName, ($fields -join ','), $expand)
            $cursorKey.SetValue('', $themeName, [Microsoft.Win32.RegistryValueKind]::String)
            $cursorKey.SetValue('Scheme Source', 1, [Microsoft.Win32.RegistryValueKind]::DWord)
            $cursorKey.SetValue('CursorBaseSize', $Size, [Microsoft.Win32.RegistryValueKind]::DWord)
            $step = 1 + [int][Math]::Round(($Size - 32) / 16.0,[MidpointRounding]::AwayFromZero)
            $accessKey.SetValue('CursorSize', $step, [Microsoft.Win32.RegistryValueKind]::DWord)
        } else {
            # 正在使用另一套方案时，保留它的活动指针。如果安装前已有同名方案，则归还其名称。
            if ($isActive) {
                Restore-Sizing $saved.Sizing
                foreach ($entry in $saved.Active) {
                    if ($entry.Name -ne $penRole) { Restore-Entry $cursorKey $entry }
                }
                Restore-Entry $cursorKey $pen
            }
            if ($isRegistered -and $null -ne $saved.PublicScheme) {
                if ($saved.PublicScheme.Exists) { Restore-NamedScheme $saved.PublicScheme $pen }
                else { Restore-NamedScheme $before.PublicScheme $pen }
            }
        }
        if ($oldRegistered) {
            if ($saved.Scheme.Exists -and -not (Test-OwnedScheme $saved.Scheme)) { Restore-NamedScheme $saved.Scheme $pen }
            else { $schemeKey.DeleteValue($legacyName,$false) }
        }
        if ($activating -or $isActive) { Update-CursorDisplay }
        if ($activating) { Confirm-LiveRoles $paths $Size $before.Sizing }
        elseif ($isActive) { Confirm-RestoredArrow $saved }
        if ($Action -eq 'Restore') {
            $saved.Restored = $true
            Save-Backup $saved
        }
    } catch {
        $reason = $_.Exception.Message
        try { Restore-Snapshot $before; Update-CursorDisplay; Confirm-RestoredArrow $before }
        catch { throw "操作失败：$reason 回退时也遇到问题。原始备份保存在 $backupPath。" }
        throw "操作失败，已回退：$reason"
    }
    if ($Action -eq 'Restore') {
        if ($isActive) { Write-Result '已恢复安装前的鼠标指针。' }
        else { Write-Result '已保留当前使用的鼠标指针。' }
    } else {
        Write-Result '已应用 LIAN-MOUSE 鼠标指针。'
    }
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
} finally {
    if ($accessKey) { $accessKey.Dispose() }
    if ($schemeKey) { $schemeKey.Dispose() }
    if ($cursorKey) { $cursorKey.Dispose() }
    if ($lock) { $lock.Dispose() }
}
