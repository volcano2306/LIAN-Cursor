#requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string]$PreviousInstaller,[Parameter(Mandatory)][string]$Installer,
      [Parameter(Mandatory)][ValidateSet('Proportional','Original','Disabled','Legacy104')][string]$Prior)
$ErrorActionPreference='Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') {throw 'This test requires a disposable GitHub-hosted Windows desktop.'}
$PreviousInstaller=(Resolve-Path -LiteralPath $PreviousInstaller).Path
$Installer=(Resolve-Path -LiteralPath $Installer).Path
$installRoot=Join-Path $env:RUNNER_TEMP ('LIAN pixels '+[guid]::NewGuid().ToString('N'))
$psExe=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$uninstallKey='HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\LIAN-Cursor'
$cache=Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'LianKeepsakeCursor'
$backup=Join-Path $cache 'original.clixml'
$roles=[ordered]@{Arrow=32512;IBeam=32513;Wait=32514;Crosshair=32515;UpArrow=32516;SizeNWSE=32642;SizeNESW=32643;SizeWE=32644;SizeNS=32645;SizeAll=32646;No=32648;Hand=32649;AppStarting=32650;Help=32651;Pin=32671;Person=32672}

Add-Type -ReferencedAssemblies @('System.Drawing.dll','System.dll') -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
public static class OriginalPixelProbe {
    [DllImport("user32.dll",EntryPoint="SystemParametersInfoW")] public static extern bool Query(uint action,uint n,out int value,uint flags);
    [DllImport("user32.dll",EntryPoint="SystemParametersInfoW")] public static extern bool Update(uint action,uint n,IntPtr value,uint flags);
    [DllImport("user32.dll")] static extern IntPtr LoadCursorW(IntPtr p,IntPtr id);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern IntPtr LoadImageW(IntPtr p,string path,uint type,int w,int h,uint flags);
    [DllImport("user32.dll")] static extern bool DestroyCursor(IntPtr cursor);
    [DllImport("user32.dll")] static extern bool DrawIconEx(IntPtr dc,int x,int y,IntPtr handle,int width,int height,uint step,IntPtr brush,uint flags);
    [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr ctx);
    [DllImport("user32.dll")] static extern uint SetThreadCursorCreationScaling(uint dpi);
    [DllImport("user32.dll")] static extern bool GetIconInfo(IntPtr cursor,out Icon i);
    [DllImport("gdi32.dll")] static extern int GetObjectW(IntPtr bitmap,int bytes,out BitmapInfo info);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr obj);
    [StructLayout(LayoutKind.Sequential)] struct Icon { public int type,x,y; public IntPtr mask,color; }
    [StructLayout(LayoutKind.Sequential)] struct BitmapInfo { public int type,w,h,pitch; public ushort planes,bpp; public IntPtr pixels; }
    public static int[] Geometry(IntPtr handle) {
        Icon i; if(!GetIconInfo(handle,out i))throw new Exception("GetIconInfo");
        try {
            BitmapInfo b; if(i.color==IntPtr.Zero || GetObjectW(i.color,Marshal.SizeOf(typeof(BitmapInfo)),out b)==0)
                throw new Exception("No color bitmap");
            return new[]{b.w,b.h,i.x,i.y,(int)b.bpp};
        } finally { if(i.mask!=IntPtr.Zero)DeleteObject(i.mask); if(i.color!=IntPtr.Zero)DeleteObject(i.color); }
    }
    static string Digest(IntPtr handle,int side,uint step) {
        using(var image=new Bitmap(2*side,side,PixelFormat.Format32bppRgb)){
            using(var g=Graphics.FromImage(image)){
                g.Clear(Color.White); g.FillRectangle(Brushes.Black,0,0,side,side);
                var dc=g.GetHdc(); try {
                    if(!DrawIconEx(dc,0,0,handle,side,side,step,IntPtr.Zero,3) ||
                       !DrawIconEx(dc,side,0,handle,side,side,step,IntPtr.Zero,3))throw new Exception("DrawIconEx");
                } finally {g.ReleaseHdc(dc);}
            }
            var bits=image.LockBits(new Rectangle(0,0,2*side,side),ImageLockMode.ReadOnly,PixelFormat.Format32bppRgb);
            var bytes=new byte[8*side*side];
            try {Marshal.Copy(bits.Scan0,bytes,0,bytes.Length);}finally{image.UnlockBits(bits);}
            for(int i=3;i<bytes.Length;i+=4)bytes[i]=0;
            using(var sha=SHA256.Create())return BitConverter.ToString(sha.ComputeHash(bytes));
        }
    }
    public static int Verify(int id,string file,int side,int frames) {
        var old=SetThreadDpiAwarenessContext(new IntPtr(-4)); uint prev=SetThreadCursorCreationScaling(1);
        IntPtr expected=IntPtr.Zero;
        try {
            expected=LoadImageW(IntPtr.Zero,file,2,side,side,16);
            var live=LoadCursorW(IntPtr.Zero,new IntPtr(id)); if(live==IntPtr.Zero || expected==IntPtr.Zero)throw new Exception("LoadCursor");
            var a=Geometry(live); var b=Geometry(expected);
            if(a[0]!=side||a[1]!=side||a[4]!=32||String.Join(",",a)!=String.Join(",",b))throw new Exception("Wrong shared dimensions, hotspot or depth for "+file);
            var unique=new HashSet<string>();
            for(uint i=0;i<frames;i++){
                string reference=Digest(expected,side,i);
                if(Digest(live,side,i)!=reference)throw new Exception("Shared and original artwork differ: role "+id+" frame "+i);
                unique.Add(reference);
            }
            return unique.Count;
        }finally{if(expected!=IntPtr.Zero)DestroyCursor(expected);SetThreadCursorCreationScaling(prev);if(old!=IntPtr.Zero)SetThreadDpiAwarenessContext(old);}
    }
}
'@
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

function RunInstaller([string]$exe,[string]$arguments) {
    $p=Start-Process -FilePath $exe -ArgumentList $arguments -WindowStyle Hidden -PassThru -Wait
    try { if ($p.ExitCode -ne 0) {throw "Installer returned $($p.ExitCode)."} }
    finally {$p.Dispose()}
}
function Registered([string]$version) {
    $installed=Get-ItemProperty -LiteralPath $uninstallKey
    if ($installed.DisplayVersion -ne $version -or $installed.InstallLocation.TrimEnd('\') -ine $installRoot.TrimEnd('\')){
        throw "Unexpected registration for $version."
    }
    return $installed.InstalledRuntime
}
function Backend([string]$action,[int]$size=0,[string]$display='') {
    $options=@('-NoProfile','-NonInteractive','-ExecutionPolicy','RemoteSigned','-File',(Join-Path $runtime 'CursorTheme.ps1'),'-Action',$action,'-Json')
    if($size){$options+=@('-Size',$size)}
    if($display){$options+=@('-DisplayMode',$display)}
    $json=& $psExe @options
    if($LASTEXITCODE -ne 0){throw "Installed controller failed: $action $display"}
    return (($json -join [Environment]::NewLine)|ConvertFrom-Json)
}
function CheckPanel([int]$size,[bool]$enabled) {
    $panelScript=Join-Path $runtime 'ChooseSize.ps1'
    $data=& $psExe -NoProfile -NonInteractive -STA -ExecutionPolicy RemoteSigned -File $panelScript -CheckOnly
    if($LASTEXITCODE -ne 0){throw 'Control panel failed to load.'}
    $panel=($data -join [Environment]::NewLine)|ConvertFrom-Json
    if($panel.Selected -ne $size -or $panel.Enabled -ne $enabled -or $panel.RestoreAvailable -ne $enabled -or
       $panel.AvailableSizes.Count -ne 18 -or $panel.ThumbWidth -le 0 -or $panel.ThumbHeight -le 0) {
        throw "Installed control panel has the wrong slider or state: $size / $enabled"
    }
    $state=Backend GetState
    if($panel.DefaultSelected -ne $state.StandardDefaultSize -or $panel.StandardDefaultSize -ne $state.StandardDefaultSize){throw 'The panel shows the wrong fallback size.'}
    # Check the installed window layout as well as its instantiated controls.
    $markup=[regex]::Match([IO.File]::ReadAllText($panelScript),'(?s)<Window\s.*?</Window>').Value
    if(!$markup -or ([xml]$markup).SelectSingleNode("//*[local-name()='CheckBox']") -or
       $panel.PSObject.Properties['OriginalPixels'] -or $panel.PSObject.Properties['DisplayMode']){throw 'A legacy display option remains in the panel.'}
}
function Exact([int]$size) {
    $state=Backend GetState
    if(!$state.Enabled -or $state.Size -ne $size -or $state.DisplayMode -ne 'Original' -or
       $state.SystemBaseSize -ne 32 -or $state.DefaultSize -ne $state.StandardDefaultSize -or
       $state.SharedWidthAtDisplayDpi -ne $size -or $state.DefaultSizes.Count -ne 18 -or
       @($state.DefaultSizes | Where-Object {$_ -ne $state.StandardDefaultSize}).Count){throw "Original-pixel geometry failed at $size."}
    $system=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Control Panel\Cursors')
    try {
        foreach($role in $roles.Keys){
            $path=[string]$system.GetValue($role)
            $animated=$role -in 'Wait','AppStarting'
            if($animated -and !$path.EndsWith('.ani')){throw "Lost animation in $role."}
            $steps=if($animated){12}else{1}
            $distinct=[OriginalPixelProbe]::Verify($roles[$role],$path,$size,$steps)
            if($animated -and $distinct -lt 2){throw "Only one distinct frame for $role."}
        }
    } finally {$system.Dispose()}
    Write-Host "Verified exact color, dimensions and hotspots of all 16 shared roles at $size px, including both 12-step animations."
}
if(Test-Path -LiteralPath $uninstallKey){throw 'This test needs a fresh runner.'}
$legacy=$Prior -eq 'Legacy104'
$priorVersion=if($legacy){'1.0.4'}else{'1.0.5'}
$expectedHash=if($legacy){'6CCB9DBC5C3782BAC7ACF216540E300660EDA2881C8F2D23150E783D1E5B7139'}else{'07DCA3B7870E4DF575ED284AFD62EFD01FE83676344CDABE753862922C8CBF2B'}
if((Get-FileHash -LiteralPath $PreviousInstaller).Hash -ne $expectedHash){throw "Unexpected released $priorVersion installer."}
$flag=Join-Path $cache 'original-pixels.flag'
$baseline=Read-Scheme
$initialMotion=0
if(![OriginalPixelProbe]::Query(0x1042,0,[ref]$initialMotion,0)){throw 'Cannot read the Windows animation setting.'}
try {
    if(![OriginalPixelProbe]::Update(0x1043,0,[IntPtr]1,2)){throw 'Cannot enable Windows cursor animation.'}
    RunInstaller $PreviousInstaller ('/S /D='+$installRoot)
    $runtime=Registered $priorVersion
    # Use a non-default size, so a reset to the default 80 px cannot pass.
    $size=88
    if($legacy){$old=Backend SetSize $size}
    else{
        $oldChoice=if($Prior -eq 'Disabled'){'Original'}else{$Prior}
        $old=Backend SetSize $size $oldChoice
        if($old.DisplayMode -ne $oldChoice -or (Test-Path -LiteralPath $flag) -ne ($oldChoice -eq 'Original')){throw 'The v1.0.5 fixture did not enter the requested mode.'}
    }
    if($Prior -eq 'Disabled'){$old=Backend Restore}
    if($old.Enabled -ne ($Prior -ne 'Disabled') -or $old.PreferredSize -ne $size){throw 'Incorrect previous activation or preferred size.'}
    $saved=(Get-FileHash -LiteralPath $backup -Algorithm SHA256).Hash
    RunInstaller $Installer ('/S /D='+$installRoot)
    $runtime=Registered '1.0.6'
    $fresh=Backend GetState
    if($fresh.Enabled -ne $old.Enabled -or $fresh.PreferredSize -ne $size -or $fresh.DisplayMode -ne 'Original' -or
       (Test-Path -LiteralPath $flag) -or (Get-FileHash -LiteralPath $backup -Algorithm SHA256).Hash -ne $saved){
        throw 'Upgrade changed the activation, remembered size or backup, or retained the old preference.'
    }
    CheckPanel $size $fresh.Enabled
    if(!$fresh.Enabled){
        if((Read-Scheme) -cne $baseline){throw 'A disabled upgrade altered the original cursor scheme.'}
        $null=Backend Install
        $saved=(Get-FileHash -LiteralPath $backup -Algorithm SHA256).Hash
    }
    Exact $size
    CheckPanel $size $true
    # Older callers still supplying Proportional must get the same rendering path.
    $null=Backend SetSize 80 Proportional
    Exact 80
    $null=Backend SetSize 128
    Exact 128
    # Rebuild the shared system handles from the registered paths, like a new desktop.
    if(![OriginalPixelProbe]::Update(0x57,0,[IntPtr]::Zero,2)){throw 'Unable to reload the registered cursor scheme.'}
    $null=Backend Refresh
    Exact 128
    CheckPanel 128 $true
    if((Get-FileHash -LiteralPath $backup -Algorithm SHA256).Hash -ne $saved){throw 'Resizing or refreshing replaced the original backup.'}
    $off=Backend Restore
    if($off.Enabled -or $off.PreferredSize -ne 128 -or (Read-Scheme) -cne $baseline){throw 'Disabling did not restore the original scheme or keep the chosen size.'}
    $null=Backend Install
    Exact 128
    RunInstaller (Join-Path $installRoot 'Uninstall.exe') '/S'
    if((Test-Path -LiteralPath $uninstallKey) -or (Read-Scheme) -cne $baseline -or
       (Test-Path -LiteralPath (Join-Path $cache 'original-pixels.flag'))){throw 'Uninstall did not restore the original user settings.'}
    Write-Host "Automatic original pixels passed from $priorVersion ($Prior), including panel, resize, refresh, restore, reactivation and uninstall."
} finally {
    [void][OriginalPixelProbe]::Update(0x1043,0,[IntPtr]$initialMotion,2)
}
