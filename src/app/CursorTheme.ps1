#requires -Version 5.1
[CmdletBinding()]
param(
    [ValidateSet('GetState','Setup','Install','Restore','SetSize','Refresh')][string]$Action = 'Install',
    [int]$Size,
    [ValidateSet('Inverted','Color')][string]$Mode,
    [ValidateSet('Proportional','Original')][string]$DisplayMode,
    [switch]$Json,
    [switch]$UpdateExisting,
    [string]$PreviousRuntime,
    [switch]$RemoveScheme
)

$ErrorActionPreference = 'Stop'
$themeName = 'LIAN-Cursor'
$previousName = 'LIAN-MOUSE'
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
$displayPreference = Join-Path $dataDir 'original-pixels.flag'
$startupPath = 'Software\Microsoft\Windows\CurrentVersion\Run'
$startupName = $themeName + '-ThemeSize'
$previousStartup = $previousName + '-ThemeSize'
$sizes = @(32,40,48,56,64,72,80,88,96,104,112,120,128,144,160,192,224,256)
$sizeSpecified = $PSBoundParameters.ContainsKey('Size')
$settingUpApp = $Action -eq 'Setup'
$sizeKeyPath = 'Software\Microsoft\Accessibility'
if ($Json) { [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false) }

function Initialize-NativeMethods {
    if ('LianCursor.ControlNative' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace LianCursor {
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
        [DllImport("user32.dll", SetLastError=true)] static extern bool GetIconInfo(IntPtr cursor,out IconInfo info);
        [DllImport("gdi32.dll")] static extern int GetObjectW(IntPtr bmp,int bytes,out Bitmap bitmap);
        [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr handle);
        [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
        [DllImport("user32.dll")] static extern uint SetThreadCursorCreationScaling(uint dpi);
        [DllImport("user32.dll")] static extern uint GetDpiForSystem();
        [DllImport("user32.dll")] static extern int GetSystemMetricsForDpi(int metric,uint dpi);
        [StructLayout(LayoutKind.Sequential)] struct IconInfo {public int icon,x,y; public IntPtr mask,color;}
        [StructLayout(LayoutKind.Sequential)] struct Bitmap {public int type,width,height,stride; public ushort planes,bits; public IntPtr pixels;}
        public static uint SizingDpi() {
            IntPtr previous=SetThreadDpiAwarenessContext(new IntPtr(-4));
            try { uint dpi=GetDpiForSystem(); return dpi>0 ? dpi : 96; }
            finally { if(previous!=IntPtr.Zero)SetThreadDpiAwarenessContext(previous); }
        }
        public static int MonitorPixels(int size) {
            IntPtr prev=SetThreadDpiAwarenessContext(new IntPtr(-4));
            try {
                int baseWidth=GetSystemMetricsForDpi(13,96);
                int displayWidth=GetSystemMetricsForDpi(13,GetDpiForSystem());
                return baseWidth>0 && displayWidth>0 ? (int)Math.Round(size*(double)displayWidth/baseWidth) : size;
            } finally {if(prev!=IntPtr.Zero)SetThreadDpiAwarenessContext(prev);}
        }
        public static string WidthFailure {get;private set;}
        static bool ReadBitmap(IntPtr handle,out Bitmap bitmap) {
            bitmap=new Bitmap();
            return handle!=IntPtr.Zero && GetObjectW(handle,Marshal.SizeOf(typeof(Bitmap)),out bitmap)>0 &&
                   bitmap.width>0 && bitmap.height>0;
        }
        public static int SharedWidth(int id) {
            IntPtr h=LoadCursorW(IntPtr.Zero,new IntPtr(id));
            IconInfo info;
            WidthFailure=null;
            if(h==IntPtr.Zero){WidthFailure="LoadCursorW: "+Marshal.GetLastWin32Error();return 0;}
            if(!GetIconInfo(h,out info)){WidthFailure="GetIconInfo: "+Marshal.GetLastWin32Error();return 0;}
            try {
                Bitmap color, mask;
                // Scaling around the hotspot can round the two axes differently.
                if(ReadBitmap(info.color,out color) && Math.Abs(color.width-color.height)<=1)return color.width;
                if(ReadBitmap(info.mask,out mask)) {
                    int height=info.color==IntPtr.Zero ? mask.height/2 : mask.height;
                    if(Math.Abs(mask.width-height)<=1)return mask.width;
                }
                WidthFailure="GetObjectW: color "+color.width+"x"+color.height+", mask "+mask.width+"x"+mask.height;
                return 0;
            } finally {
                if(info.color!=IntPtr.Zero)DeleteObject(info.color);
                if(info.mask!=IntPtr.Zero)DeleteObject(info.mask);
            }
        }
        public static int DisplaySharedWidth(int id) {
            IntPtr previous=SetThreadDpiAwarenessContext(new IntPtr(-4));
            try {return SharedWidth(id);}
            finally {if(previous!=IntPtr.Zero)SetThreadDpiAwarenessContext(previous);}
        }
        public static void SetRole(uint id,string path,int pixels) { SetRoleAtDpi(id,path,pixels,1); }
        public static void SetThemedRole(uint id,string path,int pixels,uint creationDpi) {
            IntPtr previous=SetThreadDpiAwarenessContext(new IntPtr(-4));
            try {SetRoleAtDpi(id,path,pixels,creationDpi);}
            finally {if(previous!=IntPtr.Zero)SetThreadDpiAwarenessContext(previous);}
        }
        static void SetRoleAtDpi(uint id,string path,int pixels,uint creationDpi) {
            uint prev=0; bool hasScaling=true;
            try {prev=SetThreadCursorCreationScaling(creationDpi);} catch(EntryPointNotFoundException){hasScaling=false;}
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
    if (-not [LianCursor.ControlNative]::Update(0x0057, 0, [IntPtr]::Zero, 2)) {
        $code = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
        throw "Windows 未能刷新鼠标指针（错误码 $code）。"
    }
}

function Set-LiveSize([int]$pixels) {
    # 0x2028/0x2029 是 Windows 10/11 的实时基准尺寸操作。只在原生读回成功时接受更新。
    $actual = 0
    if ([LianCursor.ControlNative]::Query(0x2028,0,[ref]$actual,0) -and $actual -eq $pixels) { return }
    if (-not [LianCursor.ControlNative]::Update(0x2029,0,[IntPtr]$pixels,3) -or
        -not [LianCursor.ControlNative]::Query(0x2028,0,[ref]$actual,0)) {
        throw 'Windows 未能应用所选的指针尺寸。'
    }
    if ($actual -ne $pixels) { throw "Windows 将 $pixels 像素调整为了 $actual 像素。" }
}

function Get-DisplayPreference {
    if ([IO.File]::Exists($displayPreference)) { return 'Original' }
    return 'Proportional'
}

function Set-DisplayPreference([string]$selection) {
    if ($selection -eq (Get-DisplayPreference)) { return }
    if ($selection -eq 'Original') {
        [IO.File]::Open($displayPreference,'CreateNew','Write','None').Dispose()
    } else {
        [IO.File]::Delete($displayPreference)
    }
}

function Get-SystemBaseSize([int]$themeSize,[string]$selection='Proportional') {
    if ($selection -eq 'Original') { return 32 }
    [Math]::Max(1,[int][Math]::Round($themeSize * 64.0 / [LianCursor.ControlNative]::SizingDpi(),[MidpointRounding]::AwayFromZero))
}

function Get-DefaultDisplaySize([int]$base) {
    [int][Math]::Round($base * [LianCursor.ControlNative]::SizingDpi() / 96.0,[MidpointRounding]::AwayFromZero)
}

function Confirm-LiveRoles($paths,[int]$pixels,[string]$selection) {
    $ids=@{Arrow=32512;IBeam=32513;Wait=32514;Crosshair=32515;UpArrow=32516;SizeNWSE=32642;
        SizeNESW=32643;SizeWE=32644;SizeNS=32645;SizeAll=32646;No=32648;Hand=32649;
        AppStarting=32650;Help=32651;Pin=32671;Person=32672}
    $base=0
    if (-not [LianCursor.ControlNative]::Query(0x2028,0,[ref]$base,0) -or $base -le 0) {
        throw 'Windows 未返回当前系统光标基准。'
    }
    if ($selection -eq 'Original' -and $base -ne 32) { throw 'Windows 未能恢复标准指针大小。' }
    $dpi=[LianCursor.ControlNative]::SizingDpi()
    # Windows additionally magnifies system cursors by base/32 at composition time.
    $oneToOneDpi=$dpi*$base/32.0
    $nativeDpi=[int][Math]::Round($oneToOneDpi,[MidpointRounding]::AwayFromZero)
    $expectedShared=[int][Math]::Round($pixels*32.0/$base,[MidpointRounding]::AwayFromZero)
    $explicitWidth=[int][Math]::Ceiling($pixels*32.0/$base)
    $nativeWidth=$pixels
    $small=$nativeDpi -lt 96
    if ($small) {
        $nativeDpi=[int][Math]::Round($dpi*[Math]::Sqrt($base/32.0),[MidpointRounding]::AwayFromZero)
        # At 200%, a 40px source and 122 DPI produce 41px. Loading at 99px
        # with the display's own 192 DPI yields the requested 40px on screen.
        if ($nativeDpi -lt 96 -or ($dpi -eq 192 -and $base -eq 13 -and $pixels -eq 40)) {
            $nativeDpi=$dpi
            $nativeWidth=$explicitWidth
        }
    }
    foreach($role in $ids.Keys) {
        if (-not $paths.ContainsKey($role)) {continue}
        $id=$ids[$role]
        $file=[Environment]::ExpandEnvironmentVariables($paths[$role])
        if ($selection -eq 'Original') {
            [LianCursor.ControlNative]::SetThemedRole($id,$file,$pixels,1)
            $actual=[LianCursor.ControlNative]::DisplaySharedWidth($id)
            if ($actual -ne $pixels) { throw "Windows 为 $role 返回了 $actual 像素，原图为 $pixels 像素。" }
            continue
        }
        $sourcePixels=$nativeWidth
        $creationDpi=$nativeDpi
        $matched=$false
        for($attempt=0;$attempt -lt 4;$attempt++) {
            [LianCursor.ControlNative]::SetThemedRole($id,$file,$sourcePixels,$creationDpi)
            $actual=[LianCursor.ControlNative]::DisplaySharedWidth($id)
            if ($actual -le 0) {
                throw "无法读取 $role 的共享光标尺寸（$([LianCursor.ControlNative]::WidthFailure)）。"
            }
            $matched=if ($small) {
                [Math]::Round($actual*$base/32.0,[MidpointRounding]::AwayFromZero) -eq $pixels
            } else { [Math]::Abs($actual-$expectedShared) -le 1 }
            if ($matched) {break}
            # Below 96 DPI Windows can select a different scale while making the
            # shared cursor. Retry at monitor DPI and size the image explicitly.
            if ($attempt -eq 0 -and ($sourcePixels -ne $explicitWidth -or $creationDpi -ne $dpi)) {$sourcePixels=$explicitWidth}
            else {
                $next=[int][Math]::Round($sourcePixels*$expectedShared/[double]$actual,[MidpointRounding]::AwayFromZero)
                if ($next -eq $sourcePixels) {$next += [Math]::Sign($expectedShared-$actual)}
                if ($next -lt 1 -or $next -gt 1024) {break}
                $sourcePixels=$next
            }
            $creationDpi=$dpi
        }
        if (!$matched) {
            throw "Windows 为 $role 返回 $actual 像素的共享图像，预期为 $expectedShared 像素。"
        }
    }
}

function Get-ThemePaths([int]$pixels) {
    $enabled = 1
    $useStill = [LianCursor.ControlNative]::Query(0x1042, 0, [ref]$enabled, 0) -and $enabled -eq 0
    $sourceDir = Join-Path $PSScriptRoot 'Cursors'
    $archive = Join-Path $PSScriptRoot 'CursorSizes.zip'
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
    # Preserve cache identity for installations already using the colour pack.
    $ledger += '|mode=color'
    if (-not (Test-LianEmbeddedSize $pixels)) {
        if (-not [IO.File]::Exists($archive)) { throw '缺少 CursorSizes.zip，请完整解压程序包。' }
        $ledger += '|intermediate=' + (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash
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
        Write-LianSizedCursor -Source $item.Source -Destination $pending -Size $pixels -ArchivePath $archive
        $hashes[$item.Name] = (Get-FileHash -LiteralPath $pending -Algorithm SHA256).Hash
        if (-not [LianCursor.ControlNative]::MoveBackup($pending,$target,9)) {
            throw "无法保存指针文件：$($item.Name)。"
        }
        $changed = $true
    }
    if ($changed) { $hashes | Export-Clixml -LiteralPath $hashFile -Force }
    $marker = Join-Path $dest 'color-mode'
    if (-not [IO.File]::Exists($marker)) { [IO.File]::WriteAllBytes($marker,[byte[]]@()) }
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
    if (-not [LianCursor.ControlNative]::Query(0x2028,0,[ref]$live,0) -or $live -le 0) {
        $live = Get-ConfiguredSize $base
    }
    [pscustomobject]@{
        Format = 1
        Restored = $false
        Active = @(foreach ($name in $activeNames) { Read-Entry $cursorKey $name })
        # 保留旧备份字段，同时独立保存公开名称原有的注册表值。
        Scheme = Read-Entry $schemeKey $legacyName
        PublicScheme = Read-Entry $schemeKey $previousName
        CursorScheme = Read-Entry $schemeKey $themeName
        Sizing = [pscustomobject]@{ Base = $base; Step = Read-Entry $accessKey 'CursorSize'; Live = $live
            ArrowWidth = [LianCursor.ControlNative]::SharedWidth(32512) }
    }
}

function Get-ConfiguredSize($base) {
    $n = 0
    if ($base.Exists -and [int]::TryParse([string]$base.Data,[ref]$n) -and $n -gt 0) { return $n }
    return 32
}

function Get-AssetSize([string]$path) {
    $relative=Get-ManagedRelative $path
    if ($relative -notmatch '^[0-9a-f]{24}\\Arrow\.cur$') {return 0}
    $file=Join-Path $dataDir $relative
    if (-not [IO.File]::Exists($file)) {return 0}
    $stream=[IO.File]::OpenRead($file)
    try {
        $bytes=[byte[]]::new(8)
        if ($stream.Read($bytes,0,8) -ne 8 -or [BitConverter]::ToUInt16($bytes,0) -ne 0 -or
            [BitConverter]::ToUInt16($bytes,2) -ne 2 -or [BitConverter]::ToUInt16($bytes,4) -ne 1 -or
            $bytes[6] -ne $bytes[7]) {return 0}
        $size=if ($bytes[6]) {[int]$bytes[6]} else {256}
        if ($size -in $sizes) {return $size}
        return 0
    } finally {$stream.Dispose()}
}

# Reapply only the role files owned by this cache. Keep any manually replaced role.
function Restore-ThemeRoles($entries,[int]$pixels,[string]$selection) {
    $relative=Get-ManagedRelative $entries[2].Data
    if ($pixels -le 0 -or $relative -notmatch '^([0-9a-f]{24})\\Arrow\.cur$') {return}
    $dir=$Matches[1]+'\'
    $paths=@{}
    foreach($item in $entries){
        $role=$item.Name
        if ($role -notin $roles -or $role -eq $penRole) {continue}
        $name=Get-ManagedRelative ([string]$item.Data)
        if ($name -in @(($dir+$role+'.cur'),($dir+$role+'.ani'),($dir+'Still\'+$role+'.cur'))) {
            $paths[$role]=$item.Data
        }
    }
    Confirm-LiveRoles $paths $pixels $selection
}

function Get-ControllerState {
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Control Panel\Cursors')
    try {
        Initialize-NativeMethods
        $live = 0
        if (-not [LianCursor.ControlNative]::Query(0x2028,0,[ref]$live,0) -or $live -le 0) {
            $live = Get-ConfiguredSize (Read-Entry $key 'CursorBaseSize')
        }
        $enabled = Test-ActiveTheme $key
        $preferredSize=Get-AssetSize (Get-PreferredArrow $key $enabled)
        $themeSize=if ($enabled) {$preferredSize} else {0}
        $selection=Get-DisplayPreference
        $managedSize=$themeSize -gt 0 -and $live -eq (Get-SystemBaseSize $themeSize $selection)
        $standard=Get-DefaultDisplaySize 32
        $proportional=@(foreach ($n in $sizes) {Get-DefaultDisplaySize (Get-SystemBaseSize $n)})
        $roleWidth=[LianCursor.ControlNative]::DisplaySharedWidth(32512)
        [pscustomobject]@{
            Enabled = $enabled
            Mode = 'Color'
            DisplayMode = $selection
            StandardDefaultSize = $standard
            ProportionalDefaultSizes = $proportional
            PreferredSize = $preferredSize
            Size = if ($themeSize) {$themeSize} else {$live}
            SystemBaseSize = $live
            DefaultSize = Get-DefaultDisplaySize $live
            EffectiveSize = if($managedSize){[int][Math]::Round($roleWidth*$live/32.0,[MidpointRounding]::AwayFromZero)}else{[LianCursor.ControlNative]::SharedWidth(32512)}
            EffectiveSizeIsEstimate = $managedSize
            SharedWidthAtDisplayDpi = $roleWidth
            AvailableSizes = $sizes
            DefaultSizes = if ($selection -eq 'Original') { @($standard) * $sizes.Count } else { $proportional }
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
        $saved.Scheme.Name -cne $legacyName -or ($null -ne $saved.PublicScheme -and $saved.PublicScheme.Name -cne $previousName) -or ($null -ne $saved.CursorScheme -and $saved.CursorScheme.Name -cne $themeName)) {
        throw '备份格式不正确，未修改现有指针。'
    }
    for ($i = 0; $i -lt $activeNames.Count; $i++) {
        if ($saved.Active[$i].Name -cne $activeNames[$i]) { throw '备份内的指针名称不匹配。' }
    }
    $entries = @($saved.Active) + @($saved.Scheme)
    if ($null -ne $saved.PublicScheme) { $entries += $saved.PublicScheme }
    if ($null -ne $saved.CursorScheme) { $entries += $saved.CursorScheme }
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
    if ($null -ne $saved.CursorScheme) { Restore-Entry $schemeKey $saved.CursorScheme }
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
    $width=[LianCursor.ControlNative]::SharedWidth(32512)
    if ($width -eq $pixels) { return }
    # 用户可能在不同缩放比例的显示器上恢复。基准值由 Set-LiveSize 单独核验。
    $base=[int]$saved.Sizing.Live
    if ($width -gt 0 -and $width -in $base,([LianCursor.ControlNative]::MonitorPixels($base))) { return }
    $original=[Environment]::ExpandEnvironmentVariables([string]$saved.Active[2].Data)
    if ([IO.File]::Exists($original)) { [LianCursor.ControlNative]::SetRole(32512,$original,$pixels) }
    if ([LianCursor.ControlNative]::SharedWidth(32512) -ne $pixels) { throw 'Windows 未能恢复原箭头的显示尺寸。' }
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

function Get-PreferredArrow($key,[bool]$active) {
    if ($active) {return (Read-Entry $key 'Arrow').Data}
    if ($null -eq $key) {return}
    $schemes=$key.OpenSubKey('Schemes')
    try {
        foreach ($name in $themeName,$previousName,$legacyName) {
            $entry=Read-Entry $schemes $name
            if (Test-OwnedScheme $entry) {return ([string]$entry.Data).Split(',')[0]}
        }
    } finally {if ($schemes) {$schemes.Dispose()}}
}

function Test-ColorCache([string]$arrow) {
    $relative = Get-ManagedRelative $arrow
    if ($relative -match '^([0-9A-F]{24})\\Arrow\.cur$') {
        $marker = Join-Path (Join-Path $dataDir $Matches[1]) 'color-mode'
        return [IO.File]::Exists($marker)
    }
    return $false
}

function Test-ActiveTheme($key) {
    $name=(Read-Entry $key '').Data
    if ($name -notin $themeName,$previousName,$legacyName) { return $false }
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

function Restore-PreviousName($current,$original,$pen) {
    if (Test-OwnedScheme $current) {
        if ($original -and $original.Exists -and !(Test-OwnedScheme $original)) { Restore-NamedScheme $original $pen }
        else { $schemeKey.DeleteValue($current.Name,$false) }
    }
}

function Save-Backup($record) {
    $pending = Join-Path $dataDir 'original.pending.clixml'
    $record | Export-Clixml -LiteralPath $pending -Depth 6 -Force
    Assert-Snapshot (Import-Clixml -LiteralPath $pending)
    if (-not [LianCursor.ControlNative]::MoveBackup($pending, $backupPath, 9)) {
        $code = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
        throw "Windows 未能保存指针备份（错误码 $code）。"
    }
}

function Update-LoginEntry($key,$before,[bool]$enable) {
    $exe=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
    $prefix='"'+$exe+'" -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy RemoteSigned -File "'
    $suffix='" -Action Refresh'
    $command=$prefix+$PSCommandPath+$suffix
    $installed=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\Microsoft\Windows\CurrentVersion\Uninstall\LIAN-Cursor')
    try {$prior=if ($installed) {$installed.GetValue('InstalledRuntime')}} finally {if ($installed) {$installed.Dispose()}}
    if ($settingUpApp -and $PreviousRuntime) {$prior=$PreviousRuntime}
    # Windows limits a Run command line to 260 characters. An installer-managed
    # location can be resolved on login even when the chosen directory is long.
    $viaRegistration='"'+$exe+'" -NoP -NonI -W Hidden -EP RemoteSigned -C "& (Join-Path (gp HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\LIAN-Cursor).InstalledRuntime CursorTheme.ps1) -Action Refresh"'
    if ($command.Length -gt 260 -and ($settingUpApp -or $prior -eq $PSScriptRoot)) {$command=$viaRegistration}
    if ($before.Exists) {
        $value=[string]$before.Data
        $owned=$value -eq $command -or $value -eq $viaRegistration -or $value -eq $viaRegistration.Replace($themeName,$previousName)
        if (!$owned -and $value.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -and $value.EndsWith($suffix,[StringComparison]::OrdinalIgnoreCase)) {
            $path=$value.Substring($prefix.Length,$value.Length-$prefix.Length-$suffix.Length)
            $owned=$path -eq $PSCommandPath
            foreach ($name in $themeName,$previousName) {
                $root=Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) ($name+'\')
                if ($path.StartsWith($root,[StringComparison]::OrdinalIgnoreCase) -and
                    $path.Substring($root.Length) -match '^[A-Z0-9_-]+\\CursorTheme\.ps1$') { $owned=$true }
            }
            if (!$owned) {
                if ($prior -and [IO.Path]::IsPathRooted($prior)) {
                    $owned=$path -eq [IO.Path]::Combine($prior,'CursorTheme.ps1')
                }
            }
            # A portable copy of the first dual-size controller may have been moved anywhere.
            if (!$owned -and [IO.Path]::GetFileName($path) -eq 'CursorTheme.ps1' -and [IO.File]::Exists($path)) {
                $owned=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -eq '202091CCC62F2E0073E6741873F01B77D993BFADA36355654FDFEFB4800C0FF0'
            }
        }
        if (!$owned) {
            if ($enable) { throw '已有其他程序占用了 LIAN-Cursor 的登录项名称。' }
            return
        }
        if (!$enable) { $key.DeleteValue($before.Name,$false); return }
        if ($value -eq $command) { return }
    }
    if ($enable) { $key.SetValue($before.Name,$command,[Microsoft.Win32.RegistryValueKind]::String) }
}

function Set-LoginRefresh($key,$before,[bool]$enable) {
    Update-LoginEntry $key $before $enable
    if ($previousLogin.Exists) { Update-LoginEntry $key $previousLogin $false }
}

$lock = $null
$cursorKey = $null
$schemeKey = $null
$accessKey = $null
$startupKey = $null
$startupBefore = $null
try {
    if ((($UpdateExisting -or $PreviousRuntime) -and $Action -ne 'Setup') -or ($RemoveScheme -and $Action -ne 'Restore')) {throw '此参数不适用于所选操作。'}
    if ($DisplayMode -and $Action -notin 'Install','SetSize') {throw '显示模式仅适用于启用或调整光标。'}
    if ($Action -eq 'GetState') { Write-Result; return }
    if (($sizeSpecified -and ($Size -notin $sizes -or $Action -in 'Restore','Refresh')) -or ($Action -eq 'SetSize' -and -not $sizeSpecified)) {
        throw ('可选指针尺寸为 ' + ($sizes -join '、') + ' 像素。')
    }
    if ($Action -eq 'SetSize' -and -not (Get-ControllerState).Enabled) { throw '请先启用 LIAN-Cursor，再调节尺寸。' }
    if ($Action -eq 'Refresh' -and -not (Get-ControllerState).Enabled) {return}
    if ($Action -eq 'Restore' -and -not [IO.Directory]::Exists($dataDir)) {
        if ((Get-ControllerState).Enabled) { throw '找不到启用前的备份，无法恢复原指针。' }
        Write-Result '没有需要恢复的备份。'
        return
    }
    [void][IO.Directory]::CreateDirectory($dataDir)
    try {
        $lock = [IO.File]::Open((Join-Path $dataDir 'session.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
    } catch [IO.IOException] { throw '无法锁定指针配置。如果安装或恢复正在运行，请稍后重试。' }
    $previousSelection=Get-DisplayPreference
    $selection=if ($DisplayMode) {$DisplayMode} else {$previousSelection}
    $saved = $null
    if ([IO.File]::Exists($backupPath)) {
        $saved = Import-Clixml -LiteralPath $backupPath
        Assert-Snapshot $saved
    } elseif ($Action -eq 'Restore') {
        if ((Get-ControllerState).Enabled) { throw '找不到启用前的备份，无法恢复原指针。' }
        if ($RemoveScheme) { Set-DisplayPreference 'Proportional' }
        Write-Result '没有需要恢复的备份。'
        return
    }

    Initialize-NativeMethods
    $cursorKey = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Control Panel\Cursors')
    $schemeKey = $cursorKey.CreateSubKey('Schemes')
    $accessKey = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($sizeKeyPath)
    $before = Get-Snapshot
    # Keep the first recovery snapshot intact on an ordinary rename. A pre-existing
    # scheme under the new name also needs a recovery record before it is replaced.
    if ($saved -and $null -eq $saved.CursorScheme) {
        $priorCursor = if (Test-OwnedScheme $before.CursorScheme) { Read-Entry $null $themeName } else { $before.CursorScheme }
        $saved | Add-Member -NotePropertyName CursorScheme -NotePropertyValue $priorCursor
        if ($priorCursor.Exists) { Save-Backup $saved }
    }
    $currentPen = $before.Active[2 + $penIndex]
    $pen = Get-PenForUpgrade $currentPen $saved
    $isActive = Test-ActiveTheme $cursorKey
    $preferredArrow=Get-PreferredArrow $cursorKey $isActive
    $preferredSize=Get-AssetSize $preferredArrow
    $previousThemeSize=if ($isActive) {$preferredSize} else {0}
    if ($Action -eq 'Setup') {
        # An upgrade must respect a replacement theme and the user's own recovery point.
        if (!$isActive -and ($UpdateExisting -or $null -ne $saved)) {
            $startupKey=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($startupPath)
            $startupBefore=Read-Entry $startupKey $startupName
            $previousLogin=Read-Entry $startupKey $previousStartup
            try {
                $previousScheme = @($before.CursorScheme,$before.PublicScheme,$before.Scheme) | Where-Object { Test-OwnedScheme $_ } | Select-Object -First 1
                if ($previousScheme -and $preferredSize -and (!$before.CursorScheme.Exists -or (Test-OwnedScheme $before.CursorScheme))) {
                    $fields = ([string]$previousScheme.Data).Split(',')
                    if (!(Test-ColorCache $preferredArrow)) {
                        . (Join-Path $PSScriptRoot 'SizeResources.ps1')
                        $fixed=Get-ThemePaths $preferredSize
                        $fixed[$penRole]=$fields[$penIndex]
                        $fields=foreach ($role in $roles) {$fixed[$role]}
                    }
                    $schemeKey.SetValue($themeName,($fields -join ','),[Microsoft.Win32.RegistryValueKind]::ExpandString)
                    Restore-PreviousName $before.PublicScheme $saved.PublicScheme $pen
                    Restore-PreviousName $before.Scheme $saved.Scheme $pen
                }
                Set-LoginRefresh $startupKey $startupBefore $false
            } catch {
                Restore-Entry $schemeKey $before.CursorScheme
                Restore-Entry $schemeKey $before.PublicScheme
                Restore-Entry $schemeKey $before.Scheme
                Restore-Entry $startupKey $startupBefore
                Restore-Entry $startupKey $previousLogin
                throw
            }
            Write-Result '已保留当前鼠标指针。'
            return
        }
        if (!$isActive) {
            if (!$sizeSpecified) {$Size=80;$sizeSpecified=$true}
        }
        $Action='Install'
    }
    if ($Action -eq 'Refresh') {
        if (!$previousThemeSize -or $before.Sizing.Live -ne (Get-SystemBaseSize $previousThemeSize $selection)) {
            if ($Json) {Write-Result}
            return
        }
        if (Test-ColorCache $preferredArrow) {
            try { Restore-ThemeRoles $before.Active $preferredSize $selection }
            catch { Update-CursorDisplay; throw }
            if ($Json) {Write-Result}
            return
        }
        $Action='SetSize'
        $Size=$preferredSize
        $sizeSpecified=$true
    }
    $isRegistered = Test-OwnedScheme $before.CursorScheme
    $oldRegistered = Test-OwnedScheme $before.Scheme
    $activating = $Action -in 'Install','SetSize'
    if ($Action -eq 'SetSize' -and -not $isActive) { throw '请先启用 LIAN-Cursor，再调节尺寸。' }
    if ($activating -and $isActive -and $null -eq $saved) {
        throw '找不到启用前的备份。请在 Windows 鼠标设置中选好希望恢复的方案，再启用 LIAN-Cursor。'
    }
    if ($activating) {
        if (-not $sizeSpecified) {
            $Size = if ($preferredSize) {$preferredSize}
                    else {$sizes | Sort-Object { [Math]::Abs($_ - $before.Sizing.Live) } | Select-Object -First 1}
        }
        . (Join-Path $PSScriptRoot 'SizeResources.ps1')
        $paths = Get-ThemePaths $Size
    }
    if ($activating -and ($null -eq $saved -or -not $isActive)) {
        $baseline = Get-Snapshot
        if ($null -ne $saved) {
            if ($oldRegistered) { $baseline.Scheme = $saved.Scheme }
            if ((Test-OwnedScheme $before.PublicScheme) -and $saved.PublicScheme) { $baseline.PublicScheme = $saved.PublicScheme }
            if ($isRegistered -and $null -ne $saved.CursorScheme) { $baseline.CursorScheme = $saved.CursorScheme }
        }
        if (Test-LegacyPen $baseline.Active[2 + $penIndex].Data) { $baseline.Active[2 + $penIndex] = $pen }
        Save-Backup $baseline
        $saved = $baseline
    } elseif ($activating -and ($null -eq $saved.Sizing -or $null -eq $saved.CursorScheme)) {
        if ($null -eq $saved.Sizing) { $saved | Add-Member -NotePropertyName Sizing -NotePropertyValue $before.Sizing -Force }
        if ($null -eq $saved.CursorScheme) { $saved | Add-Member -NotePropertyName CursorScheme -NotePropertyValue $before.CursorScheme -Force }
        Save-Backup $saved
    }
    $startupKey=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($startupPath)
    $startupBefore=Read-Entry $startupKey $startupName
    $previousLogin=Read-Entry $startupKey $previousStartup
    if ($Action -eq 'Restore' -and $saved.Restored -and -not $isActive -and (!$RemoveScheme -or !$isRegistered)) {
        Set-LoginRefresh $startupKey $startupBefore $false
        if ($RemoveScheme) { Set-DisplayPreference 'Proportional' }
        Write-Result '当前已使用其他鼠标指针。'
        return
    }
    try {
        if ($activating) {
            $expand = [Microsoft.Win32.RegistryValueKind]::ExpandString
            $systemBase=Get-SystemBaseSize $Size $selection
            Set-LiveSize $systemBase
            foreach ($role in $paths.Keys) { $cursorKey.SetValue($role, $paths[$role], $expand) }
            Restore-Entry $cursorKey $pen
            $paths[$penRole] = [string]$pen.Data
            $fields = foreach ($role in $roles) { $paths[$role] }
            $schemeKey.SetValue($themeName, ($fields -join ','), $expand)
            $cursorKey.SetValue('', $themeName, [Microsoft.Win32.RegistryValueKind]::String)
            $cursorKey.SetValue('Scheme Source', 1, [Microsoft.Win32.RegistryValueKind]::DWord)
            $cursorKey.SetValue('CursorBaseSize', $systemBase, [Microsoft.Win32.RegistryValueKind]::DWord)
            $step = [Math]::Max(1,1 + [int][Math]::Round(($systemBase - 32) / 16.0,[MidpointRounding]::AwayFromZero))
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
            if ($isRegistered -and $null -ne $saved.CursorScheme) {
                if ($saved.CursorScheme.Exists) { Restore-NamedScheme $saved.CursorScheme $pen }
                elseif ($RemoveScheme) { $schemeKey.DeleteValue($themeName,$false) }
                else { Restore-NamedScheme $before.CursorScheme $pen }
            }
        }
        Restore-PreviousName $before.PublicScheme $saved.PublicScheme $pen
        Restore-PreviousName $before.Scheme $saved.Scheme $pen
        if ($activating -or $isActive) { Update-CursorDisplay }
        if ($activating) { Confirm-LiveRoles $paths $Size $selection }
        elseif ($isActive) { Confirm-RestoredArrow $saved }
        Set-LoginRefresh $startupKey $startupBefore $activating
        if ($activating) { Set-DisplayPreference $selection }
        if ($Action -eq 'Restore') {
            if ($RemoveScheme) { Set-DisplayPreference 'Proportional' }
            $saved.Restored = $true
            Save-Backup $saved
        }
    } catch {
        $reason = $_.Exception.Message
        try {
            Set-DisplayPreference $previousSelection
            Restore-Entry $startupKey $startupBefore
            Restore-Entry $startupKey $previousLogin
            Restore-Snapshot $before
            Update-CursorDisplay
            if ($previousThemeSize) {Restore-ThemeRoles $before.Active $previousThemeSize $previousSelection}
            else {Confirm-RestoredArrow $before}
        }
        catch { throw "操作失败：$reason 回退时也遇到问题。原始备份保存在 $backupPath。" }
        throw "操作失败，已回退：$reason"
    }
    if ($Action -eq 'Restore') {
        if ($isActive) { Write-Result '已恢复安装前的鼠标指针。' }
        else { Write-Result '已保留当前使用的鼠标指针。' }
    } else {
        Write-Result '已应用 LIAN-Cursor 鼠标指针。'
    }
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
} finally {
    if ($startupKey) { $startupKey.Dispose() }
    if ($accessKey) { $accessKey.Dispose() }
    if ($schemeKey) { $schemeKey.Dispose() }
    if ($cursorKey) { $cursorKey.Dispose() }
    if ($lock) { $lock.Dispose() }
}
