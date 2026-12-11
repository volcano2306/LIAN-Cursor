#requires -Version 5.1
[CmdletBinding()]
param([switch]$CheckOnly)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
Add-Type -AssemblyName PresentationFramework

function Start-CursorCommand([ValidateSet('GetState','Install','Restore')][string]$Action,[int]$Size,[string]$DisplayMode) {
    $backend = Join-Path $PSScriptRoot 'CursorTheme.ps1'
    if (-not [IO.File]::Exists($backend)) { throw '找不到同目录的 CursorTheme.ps1。' }
    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.FileName = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
    $start.Arguments = '-NoLogo -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "' +
        $backend + '" -Action ' + $Action + ' -Json'
    if ($Action -eq 'Install') {
        if ($DisplayMode -notin 'Original','Proportional') { throw '请选择光标显示模式。' }
        $start.Arguments += ' -Size ' + $Size + ' -DisplayMode ' + $DisplayMode
    }
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardError = $true
    $start.RedirectStandardOutput = $true
    $start.StandardOutputEncoding = [Text.Encoding]::UTF8
    $start.StandardErrorEncoding = [Text.Encoding]::UTF8
    $child = [Diagnostics.Process]::Start($start)
    [pscustomobject]@{
        Action = $Action
        DisplayMode = $DisplayMode
        Process = $child
        Output = $child.StandardOutput.ReadToEndAsync()
        ErrorText = $child.StandardError.ReadToEndAsync()
    }
}

function Read-CursorResult($request) {
    try {
        $request.Process.WaitForExit()
        $output = $request.Output.GetAwaiter().GetResult().Trim()
        $reason = $request.ErrorText.GetAwaiter().GetResult().Trim()
        if ($request.Process.ExitCode -ne 0) {
            if ($reason) { throw $reason }
            if ($output) { throw $output }
            throw ('管理脚本退出，错误码 ' + $request.Process.ExitCode + '。')
        }
        $result = ConvertFrom-Json -InputObject $output
        if ($result.Enabled -isnot [bool] -or $result.Size -le 0 -or -not $result.AvailableSizes -or
            $result.DefaultSizes.Count -ne $result.AvailableSizes.Count -or
            $result.ProportionalDefaultSizes.Count -ne $result.AvailableSizes.Count -or
            $result.DisplayMode -notin 'Original','Proportional' -or $result.StandardDefaultSize -le 0) {
            throw '管理脚本返回的光标状态不完整。'
        }
        return $result
    } finally { $request.Process.Dispose() }
}

try {
    $state = Read-CursorResult (Start-CursorCommand GetState)
    [int[]]$sizes = $state.AvailableSizes
    [int[]]$defaults = $state.ProportionalDefaultSizes
    $defaultSize = if ($state.PreferredSize -in $sizes) { [int]$state.PreferredSize } else { 80 }
    $nearest = $sizes | Sort-Object { [Math]::Abs($_ - $defaultSize) }, { $_ } | Select-Object -First 1

    [xml]$layout = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="LIAN-Cursor" Width="370" SizeToContent="Height" ResizeMode="NoResize"
        WindowStartupLocation="CenterScreen" Background="White"
        FontFamily="Segoe UI, Microsoft YaHei UI" FontSize="14" UseLayoutRounding="True">
  <Window.Resources>
    <Style x:Key="RailButton" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate>
      </Setter.Value></Setter>
    </Style>
  </Window.Resources>
  <StackPanel Margin="24,21,24,20">
    <TextBlock x:Name="ThemeStatus" Margin="0,0,0,16" FontWeight="SemiBold"/>
    <DockPanel>
      <TextBlock DockPanel.Dock="Right" x:Name="SizeText" FontWeight="SemiBold"/>
      <TextBlock Text="光标大小"/>
    </DockPanel>
    <Slider x:Name="SizeSlider" Height="42" Margin="0,4,0,0" Minimum="0"
            SmallChange="1" LargeChange="1" TickFrequency="1" IsSnapToTickEnabled="True"
            IsMoveToPointEnabled="True" AutomationProperties.Name="光标大小">
      <Slider.Template><ControlTemplate TargetType="Slider">
        <Grid Background="Transparent">
          <Border Height="4" Margin="12,0" VerticalAlignment="Center" CornerRadius="2"
                  Background="{DynamicResource {x:Static SystemColors.ControlLightBrushKey}}"/>
          <Track x:Name="PART_Track" Minimum="{TemplateBinding Minimum}" Maximum="{TemplateBinding Maximum}"
                 Value="{Binding RelativeSource={RelativeSource TemplatedParent}, Path=Value, Mode=TwoWay}">
            <Track.DecreaseRepeatButton><RepeatButton Command="Slider.DecreaseLarge" Style="{StaticResource RailButton}"/></Track.DecreaseRepeatButton>
            <Track.Thumb>
              <Thumb Width="24" Height="12" Focusable="False">
                <Thumb.Template><ControlTemplate TargetType="Thumb">
                  <Border x:Name="Knob" Background="#6C6C6C" CornerRadius="4"/>
                  <ControlTemplate.Triggers>
                    <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Knob" Property="Background" Value="#595959"/></Trigger>
                    <Trigger Property="IsDragging" Value="True"><Setter TargetName="Knob" Property="Background" Value="#454545"/></Trigger>
                    <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Knob" Property="Background" Value="#ABABAB"/></Trigger>
                  </ControlTemplate.Triggers>
                </ControlTemplate></Thumb.Template>
              </Thumb>
            </Track.Thumb>
            <Track.IncreaseRepeatButton><RepeatButton Command="Slider.IncreaseLarge" Style="{StaticResource RailButton}"/></Track.IncreaseRepeatButton>
          </Track>
        </Grid>
      </ControlTemplate></Slider.Template>
    </Slider>
    <CheckBox x:Name="OriginalPixels" Content="按原图显示" Margin="0,0,0,3"/>
    <TextBlock Margin="20,0,0,11" FontSize="12" Foreground="{DynamicResource {x:Static SystemColors.GrayTextBrushKey}}"
               Text="勾选后，系统默认指针使用 Windows 标准大小。"/>
    <TextBlock x:Name="Problem" Visibility="Collapsed" TextWrapping="Wrap" Foreground="#982C2C"
               Margin="0,0,0,10"/>
    <DockPanel Margin="0,5,0,0" LastChildFill="False">
      <Button x:Name="RestoreButton" DockPanel.Dock="Left" Padding="12,5" Content="恢复原光标"/>
      <Button x:Name="ApplyButton" DockPanel.Dock="Right" IsDefault="True" Padding="17,5"/>
    </DockPanel>
    <Expander x:Name="BrowserTools" Header="浏览器看图抓手" Visibility="Collapsed" Margin="0,17,0,0" FontSize="13">
      <StackPanel Margin="19,7,0,0">
        <TextBlock TextWrapping="Wrap" Foreground="#454545" Text="在 Chrome 或 Edge 的扩展管理页打开开发者模式，选择“加载已解压的扩展”，载入下方文件夹。在原本就能用抓手平移大图的网页上，点扩展图标启用。"/>
        <Button x:Name="OpenBrowserFolder" Content="打开扩展文件夹" HorizontalAlignment="Left" Padding="9,3" Margin="0,7,0,0"/>
      </StackPanel>
    </Expander>
  </StackPanel>
</Window>
'@
    $reader = [Xml.XmlNodeReader]::new($layout)
    try { $window = [Windows.Markup.XamlReader]::Load($reader) } finally { $reader.Close() }
    $iconPath=Join-Path $PSScriptRoot 'app.ico'
    if ([IO.File]::Exists($iconPath)) {
        $stream=[IO.File]::OpenRead($iconPath)
        try {
            $window.Icon=[Windows.Media.Imaging.BitmapFrame]::Create($stream,[Windows.Media.Imaging.BitmapCreateOptions]::None,[Windows.Media.Imaging.BitmapCacheOption]::OnLoad)
        } finally {$stream.Dispose()}
    }
    $slider = $window.FindName('SizeSlider')
    $original = $window.FindName('OriginalPixels')
    $original.IsChecked = $state.DisplayMode -eq 'Original'
    $caption = $window.FindName('SizeText')
    $button = $window.FindName('ApplyButton')
    $restore = $window.FindName('RestoreButton')
    $restore.IsEnabled = $state.Enabled
    $applyText=if ($state.Enabled) {'应用'} else {'启用光标'}
    $button.Content=$applyText
    $window.FindName('ThemeStatus').Text=if ($state.Enabled) {'主题已启用'} else {'主题已关闭'}
    $problem = $window.FindName('Problem')
    $browserAvailable = $false
    foreach ($folderName in 'LIAN-Cursor','LIAN-MOUSE') {
        $stateRoot = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) $folderName
        $browserFolder = Join-Path $stateRoot 'BrowserGrab'
        $browserIndex = Join-Path $stateRoot 'BrowserGrab.files.json'
        if ([IO.File]::Exists($browserIndex) -and [IO.File]::Exists((Join-Path $browserFolder 'manifest.json'))) {
            try {
                $package = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($browserIndex))
                if ($package.Format -cin @('volcano2306.LIAN-Cursor.BrowserGrab/1','volcano2306.LIAN-MOUSE.BrowserGrab/1')) {
                    $browserAvailable=$true
                    break
                }
            } catch {}
        }
    }
    if ($browserAvailable) {
        $window.FindName('BrowserTools').Visibility = 'Visible'
        $window.FindName('OpenBrowserFolder').Add_Click({
            try {
                $open = [Diagnostics.ProcessStartInfo]::new($browserFolder)
                $open.UseShellExecute = $true
                [void][Diagnostics.Process]::Start($open)
            } catch { $problem.Text=$_.Exception.Message; $problem.Visibility='Visible' }
        })
    }
    $slider.Maximum = $sizes.Count - 1
    $slider.Value = [Array]::IndexOf($sizes, [int]$nearest)
    $selectedDefault={
        if ($original.IsChecked) { $state.StandardDefaultSize } else { $defaults[[int]$slider.Value] }
    }
    $showSizes={
        $i=[int]$slider.Value
        $caption.Text = "图案 $($sizes[$i]) · 系统默认 $(& $selectedDefault) 像素"
    }
    & $showSizes
    $slider.Add_ValueChanged($showSizes)
    $original.Add_Checked($showSizes)
    $original.Add_Unchecked($showSizes)
    if ($CheckOnly) {
        [void]$slider.ApplyTemplate()
        $track = $slider.Template.FindName('PART_Track',$slider)
        if (-not $track -or -not $track.Thumb) { throw '光标尺寸滑块模板无效。' }
        [pscustomobject]@{ Title=$window.Title; AvailableSizes=$sizes; Selected=[int]$nearest; DefaultSelected=(& $selectedDefault)
            DisplayMode=$state.DisplayMode; OriginalPixels=[bool]$original.IsChecked; StandardDefaultSize=$state.StandardDefaultSize
            ThumbWidth=$track.Thumb.Width; ThumbHeight=$track.Thumb.Height; Enabled=$state.Enabled; RestoreAvailable=$restore.IsEnabled; BrowserExtensionAvailable=$browserAvailable } | ConvertTo-Json -Compress
        return
    }

    $script:pendingCommand = $null
    $timer = [Windows.Threading.DispatcherTimer]::new()
    $timer.Interval = [TimeSpan]::FromMilliseconds(100)
    $timer.Add_Tick({
        if (-not $script:pendingCommand.Process.HasExited) { return }
        $timer.Stop()
        try {
            $result = Read-CursorResult $script:pendingCommand
            if ($script:pendingCommand.Action -eq 'Restore') {
                if ($result.Enabled) {throw 'Windows 仍在使用 LIAN-Cursor。'}
            } elseif (-not $result.Enabled -or $result.Size -ne $sizes[[int]$slider.Value] -or
                     $result.DisplayMode -ne $script:pendingCommand.DisplayMode -or $result.DefaultSize -ne (& $selectedDefault)) {
                throw 'Windows 返回的光标尺寸与所选项不一致。'
            }
            $script:pendingCommand = $null
            $window.Close()
        } catch {
            $script:pendingCommand = $null
            $problem.Text = $_.Exception.Message
            $problem.Visibility = 'Visible'
            $button.Content = $applyText
            $restore.Content = '恢复原光标'
            $restore.IsEnabled=$state.Enabled
            $button.IsEnabled = $slider.IsEnabled = $original.IsEnabled = $true
        }
    })
    $submit = {
        param($sender,$eventArgs)
        if ($script:pendingCommand) { return }
        try {
            if ($sender -eq $restore) {
                $script:pendingCommand = Start-CursorCommand Restore
                $restore.Content = '恢复中…'
            } else {
                $selection = if ($original.IsChecked) {'Original'} else {'Proportional'}
                $script:pendingCommand = Start-CursorCommand Install $sizes[[int]$slider.Value] $selection
                $button.Content = '应用中…'
            }
            $button.IsEnabled = $restore.IsEnabled = $slider.IsEnabled = $original.IsEnabled = $false
            $problem.Visibility = 'Collapsed'
            $timer.Start()
        } catch { $problem.Text=$_.Exception.Message; $problem.Visibility='Visible' }
    }
    $button.Add_Click($submit)
    $restore.Add_Click($submit)
    $window.Add_ContentRendered({ [void]$slider.Focus() })
    $window.Add_Closing({ param($sender,$e) if ($script:pendingCommand) { $e.Cancel = $true } })
    $window.Add_PreviewKeyDown({
        param($sender,$e)
        if ($e.Key -eq 'Escape' -and -not $script:pendingCommand) { $e.Handled = $true; $window.Close() }
    })
    [void]$window.ShowDialog()
} catch {
    if ($CheckOnly) { [Console]::Error.WriteLine($_.Exception.Message) }
    else { [void][Windows.MessageBox]::Show($_.Exception.Message,'LIAN-Cursor','OK','Error') }
    exit 1
}
