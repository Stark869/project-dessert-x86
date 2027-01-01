# The window of build.cmd on Windows: the same builder (tools\build_windows.py) with the look of the USB stick's installer.
# build.cmd starts it when it is given no options; build.cmd --text is the version without a window.
#   build_window.ps1                        the window
#   build_window.ps1 -Render NAME -Out PNG  one screen as a picture, without a window (tools/test_build_window.sh): choose, python, plan,
#                                           steps, done, failed
#   build_window.ps1 -Drive -Out TXT        the real window, out of sight, that presses its own main button until the end (the same test)
# It needs what every Windows 10 and 11 has (Windows PowerShell 5.1 and WPF). It changes nothing by itself: all work is done by build.cmd,
# whose output goes to build\build-log.txt; this file only reads that. Exit code 3: no window possible, build.cmd goes on as text.
param([string]$Render = '', [string]$Out = '', [switch]$Drive, [switch]$Looper)
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
try { Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase } catch { exit 3 }

[xml]$Xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Project Dessert x86" Width="1100" Height="710" MinWidth="820" MinHeight="600" Background="#10161F" Foreground="#E6ECF4"
        WindowStartupLocation="CenterScreen" FontFamily="Segoe UI" FontSize="15" UseLayoutRounding="True">
  <Window.Resources>
    <Style x:Key="Focus"><Setter Property="Control.Template"><Setter.Value><ControlTemplate>
      <Rectangle Margin="-3" RadiusX="33" RadiusY="33" Stroke="#F0C98A" StrokeThickness="2"/></ControlTemplate></Setter.Value></Setter></Style>
    <Style x:Key="Card" TargetType="RadioButton">
      <Setter Property="Margin" Value="0,0,0,8"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Foreground" Value="#E6ECF4"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <Border x:Name="b" CornerRadius="32" Padding="30,11,30,13" Background="#01000000"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#182231"/></Trigger>
          <Trigger Property="IsChecked" Value="True"><Setter TargetName="b" Property="Background" Value="#A6C8F5"/><Setter Property="Foreground" Value="#0C2340"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Main" TargetType="Button">
      <Setter Property="Background" Value="#A6C8F5"/><Setter Property="Foreground" Value="#0C2340"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Cursor" Value="Hand"/><Setter Property="Margin" Value="0,0,12,0"/><Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="b" CornerRadius="22" Padding="26,10,26,12" Background="{TemplateBinding Background}"><ContentPresenter HorizontalAlignment="Center"/></Border>
        <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.88"/></Trigger></ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Second" TargetType="Button" BasedOn="{StaticResource Main}"><Setter Property="Background" Value="#182231"/><Setter Property="Foreground" Value="#E6ECF4"/></Style>
  </Window.Resources>
  <Grid>
    <Image x:Name="Back" Stretch="UniformToFill" HorizontalAlignment="Right" VerticalAlignment="Center"/>
    <Grid Margin="64,64,0,34">
      <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
      <StackPanel MaxWidth="600" HorizontalAlignment="Left">
        <TextBlock FontSize="36" FontWeight="Bold" TextWrapping="Wrap"><Run x:Name="Title"/><Run Text=" "/><Run x:Name="Accent" Foreground="#A6C8F5"/></TextBlock>
        <TextBlock x:Name="Sub" FontSize="16" Foreground="#A1AEBF" TextWrapping="Wrap" Margin="0,4,0,0"/>
      </StackPanel>
      <ScrollViewer Grid.Row="1" Margin="0,22,0,16" Width="560" HorizontalAlignment="Left" VerticalScrollBarVisibility="Auto" Focusable="False">
        <Grid Margin="0,0,12,0">
          <StackPanel x:Name="ChooseView">
            <RadioButton x:Name="Standard" Style="{StaticResource Card}" IsChecked="True" AutomationProperties.Name="USB installer: try Dessert from the stick or install it">
              <StackPanel><TextBlock Text="USB installer" FontSize="18" FontWeight="Bold"/><TextBlock Text="Try Dessert from the stick, or install it. The right one for most people" FontSize="13.5" Opacity="0.8" TextWrapping="Wrap"/></StackPanel></RadioButton>
            <RadioButton x:Name="Looper" Style="{StaticResource Card}" AutomationProperties.Name="Android that lives on the stick">
              <StackPanel><TextBlock Text="Android that lives on the stick" FontSize="18" FontWeight="Bold"/><TextBlock Text="Apps and files stay on it; the laptop's disk is not touched" FontSize="13.5" Opacity="0.8" TextWrapping="Wrap"/></StackPanel></RadioButton>
            <StackPanel x:Name="SizeRow" Orientation="Horizontal" Margin="30,6,0,6" Visibility="Collapsed">
              <TextBlock Text="Space for apps and files" VerticalAlignment="Center" Foreground="#A1AEBF"/>
              <TextBox x:Name="Size" Text="8" Width="56" Margin="12,0,8,0" Padding="8,5" Background="#182231" Foreground="#E6ECF4" CaretBrush="#E6ECF4" BorderBrush="#3A4A60" MaxLength="3" AutomationProperties.Name="Size in GB"/>
              <TextBlock Text="GB (it grows to fill the stick)" VerticalAlignment="Center" Foreground="#A1AEBF"/></StackPanel>
          </StackPanel>
          <StackPanel x:Name="TextView" Visibility="Collapsed"/>
          <StackPanel x:Name="StepsView" Visibility="Collapsed"/>
        </Grid>
      </ScrollViewer>
      <StackPanel Grid.Row="2" HorizontalAlignment="Left">
        <TextBlock x:Name="Problem" Foreground="#E8838A" TextWrapping="Wrap" MaxWidth="560" Margin="0,0,0,12" Visibility="Collapsed"/>
        <StackPanel Orientation="Horizontal"><Button x:Name="Go" Style="{StaticResource Main}" IsDefault="True"/><Button x:Name="Other" Style="{StaticResource Second}"/><Button x:Name="Log" Style="{StaticResource Second}" Content="Show the log"/></StackPanel>
        <TextBlock x:Name="Foot" Foreground="#A1AEBF" FontSize="13" Margin="0,16,0,0" TextWrapping="Wrap" MaxWidth="560" HorizontalAlignment="Left"/>
      </StackPanel>
    </Grid>
  </Grid>
</Window>
'@
try { $Win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $Xaml)) } catch { exit 3 }
$ui = @{}
$Xaml.SelectNodes('//*[@*[local-name()="Name" and namespace-uri()="http://schemas.microsoft.com/winfx/2006/xaml"]]') | ForEach-Object {
  $n = $_.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml'); $o = $Win.FindName($n); if ($o) { $ui[$n] = $o } }
$pic = New-Object Windows.Media.Imaging.BitmapImage
$pic.BeginInit(); $pic.CacheOption = 'OnLoad'; $pic.UriSource = New-Object Uri (Join-Path $PSScriptRoot 'build_window.png'); $pic.EndInit()
$ui.Back.Source = $pic

function Brush($c) { New-Object Windows.Media.SolidColorBrush ([Windows.Media.ColorConverter]::ConvertFromString($c)) }
function Line($text, $size = 15, $colour = '#E6ECF4', $top = 0) {
  $t = New-Object Windows.Controls.TextBlock
  $t.Text = $text; $t.FontSize = $size; $t.Foreground = Brush $colour; $t.TextWrapping = 'Wrap'; $t.Margin = "0,$top,0,0"; $t }

$S = @{ Screen = ''; Proc = $null; What = ''; Log = Join-Path $Root 'build\build-log.txt'; Pos = 0L; Tail = ''; Step = 0; Pct = -1; Detail = ''; Image = ''; Need = @(); Warn = ''; Began = Get-Date }
# What build_windows.py announces -> the step it belongs to
$Steps = @(
  @{ Name = "Google's system image"; At = '^== 1/4' }, @{ Name = 'Drivers and firmware'; At = '^== [23]/4' },
  @{ Name = 'Putting the system together'; At = '^== (4/4|super\.img|assembling)' }, @{ Name = 'Writing the image file'; At = '^== writing' })

function Show-Screen($name, $title, $accent, $sub, $go, $other, $foot) {
  $S.Screen = $name
  $ui.Title.Text = $title; $ui.Accent.Text = $accent; $ui.Sub.Text = $sub; $ui.Foot.Text = $foot
  $ui.ChooseView.Visibility = @('Collapsed', 'Visible')[[int]($name -eq 'choose')]
  $ui.StepsView.Visibility = @('Collapsed', 'Visible')[[int]($name -eq 'steps')]
  $ui.TextView.Visibility = @('Collapsed', 'Visible')[[int]($name -notin 'choose', 'steps')]
  $ui.Go.Visibility = @('Collapsed', 'Visible')[[int][bool]$go]; $ui.Go.Content = $go
  $ui.Other.Visibility = @('Collapsed', 'Visible')[[int][bool]$other]; $ui.Other.Content = $other
  $ui.Log.Visibility = @('Collapsed', 'Visible')[[int]($name -in 'steps', 'failed')]
  $ui.Problem.Visibility = 'Collapsed'
  $ui.TextView.Children.Clear()
}
function Add-Text($items) { foreach ($i in $items) { [void]$ui.TextView.Children.Add($i) } }

function Show-Choose {
  Show-Screen 'choose' 'Build your' 'Dessert stick' 'What should the USB stick be?' 'Next' '' 'Nothing is downloaded yet. The next screen says what is needed.'
}
function Show-Python {
  Show-Screen 'python' 'One thing is' 'missing' 'This PC has no Python yet. The builder is written in it.' 'Install Python' 'Back' 'Or install it yourself from python.org (tick "Add python.exe to PATH") and open build.cmd again.'
  Add-Text (Line 'Python from python.org, about 30 MB' 17), (Line 'Only for your Windows user: no administrator rights. Its signature is checked before it runs, and nothing else on this PC changes.' 14 '#A1AEBF' 4)
}
function Show-Plan {
  $sub = if ($S.Need.Count) { 'This will be downloaded. What is already here is kept.' } else { 'Everything is already downloaded.' }
  Show-Screen 'plan' 'Ready to' 'build' $sub 'Build' 'Back' 'This takes a while: mostly the download, then about 10 minutes of work. You can go on using the PC.'
  foreach ($n in $S.Need) {
    $head, $rest = $n -split ' \(|: ', 2
    if ($rest -notmatch '\(') { $rest = $rest -replace '\)$', '' }
    Add-Text (Line $head 15 '#E6ECF4' 0)
    if ($rest) { Add-Text (Line $rest 12.5 '#A1AEBF' 0) }
    $ui.TextView.Children[$ui.TextView.Children.Count - 1].Margin = '0,0,0,9'
  }
  if ($S.Warn) { $ui.Problem.Text = $S.Warn.Substring(0, 1).ToUpper() + $S.Warn.Substring(1); $ui.Problem.Visibility = 'Visible' }
}
function Show-Steps {
  Show-Screen 'steps' 'Building your' 'Dessert stick' 'You can go on using the PC. Keep it awake.' '' 'Stop' ''
  Update-Steps
}
function Update-Steps {
  $v = $ui.StepsView.Children; $v.Clear()
  for ($i = 0; $i -lt $Steps.Count; $i++) {
    if ($i -lt $S.Step) { [void]$v.Add((Line ([char]0x2713 + '  ' + $Steps[$i].Name) 16 '#A6C8F5' 9)) }
    elseif ($i -gt $S.Step) { [void]$v.Add((Line $Steps[$i].Name 16 '#6F7D90' 9)) }
    else {
      [void]$v.Add((Line $Steps[$i].Name 21 '#E6ECF4' 9))
      $bar = New-Object Windows.Controls.ProgressBar
      $bar.Height = 8; $bar.Margin = '0,9,0,5'; $bar.BorderThickness = '0'; $bar.Background = Brush '#232C38'
      $bar.Foreground = Brush '#A6C8F5'; $bar.Maximum = 100
      if ($S.Pct -ge 0) { $bar.Value = $S.Pct } else { $bar.IsIndeterminate = $true }
      [void]$v.Add($bar)
      $d = Line $S.Detail 13 '#F0C98A'; $d.TextWrapping = 'NoWrap'; $d.TextTrimming = 'CharacterEllipsis'; $d.Margin = '0,0,0,10'
      [void]$v.Add($d)
    }
  }
}
function Show-Done {
  Show-Screen 'done' 'Your image is' 'ready' $S.Image 'Open the folder' 'Get Rufus' 'With Secure Boot on, read docs\secure-boot.md for the first start.'
  Add-Text (Line '1.  Write it to a USB stick with Rufus' 17), (Line 'If Rufus asks, choose "DD Image mode". This erases the stick.' 14 '#F0C98A' 2),
    (Line '2.  Start the laptop from the stick' 17 '#E6ECF4' 16), (Line 'Usually F12, F9 or Esc right after switching on.' 14 '#A1AEBF' 2)
}
function Show-Failed($why) {
  Show-Screen 'failed' 'That did not' 'work' 'Nothing is lost: what was downloaded is kept, and the next try goes on from there.' 'Try again' 'Close' ''
  Add-Text (Line $why 15 '#E8838A')
}

# ---- the builder, as a program of its own; its output goes to a file that is read here
function Start-Work($what, $arguments) {
  New-Item -ItemType Directory -Force (Join-Path $Root 'build') | Out-Null
  [IO.File]::WriteAllText($S.Log, '')
  $S.What = $what; $S.Pos = 0L; $S.Tail = ''; $S.Warn = ''; $S.Lines = New-Object Collections.Generic.List[string]
  $p = New-Object Diagnostics.ProcessStartInfo 'cmd.exe', ('/d /s /c ""{0}" {1} > "{2}" 2>&1"' -f (Join-Path $Root 'build.cmd'), $arguments, $S.Log)
  $p.UseShellExecute = $false; $p.CreateNoWindow = $true; $p.WorkingDirectory = $Root
  $p.EnvironmentVariables['PYTHONUNBUFFERED'] = '1'; $p.EnvironmentVariables['PYTHONIOENCODING'] = 'utf-8'; $p.EnvironmentVariables['DESSERT_BUILD_WINDOW'] = '1'
  $S.Proc = [Diagnostics.Process]::Start($p)
}
function Stop-Work { if ($S.Proc -and -not $S.Proc.HasExited) { & taskkill.exe /T /F /PID $S.Proc.Id 2>&1 | Out-Null }; $S.Proc = $null }
function Read-Log {
  try { $f = New-Object IO.FileStream $S.Log, 'Open', 'Read', 'ReadWrite' } catch { return }
  try {
    [void]$f.Seek($S.Pos, 'Begin'); $b = New-Object byte[] ($f.Length - $S.Pos); $n = $f.Read($b, 0, $b.Length); $S.Pos += $n
  } finally { $f.Close() }
  if ($n -le 0) { return }
  $parts = ($S.Tail + [Text.Encoding]::UTF8.GetString($b, 0, $n)) -split "`r`n|`n|`r"
  $S.Tail = $parts[-1]
  foreach ($l in $parts[0..($parts.Count - 1)]) { if ($l.Trim()) { Read-Line $l } }
}
function Read-Line($l) {
  if ($l -match '^== ') {
    for ($i = $S.Step; $i -lt $Steps.Count; $i++) { if ($l -match $Steps[$i].At) { $S.Step = $i } }
    $S.Pct = -1; $S.Detail = ''
  } elseif ($l -match '(\d{1,3})\s?%') { $S.Pct = [Math]::Min(100, [int]$Matches[1]); $S.Detail = $l.Trim()
  } elseif ($l -match '^Done: (.+) \([\d.]+ GB\)') { $S.Image = $Matches[1] }
  if ($l -notmatch '\d\s?%') { $S.Lines.Add($l) }
}
function End-Work($code) {
  $what = $S.What; $S.Proc = $null
  $err = @($S.Lines | Where-Object { $_ -match '^ERROR: ' })[-1] -replace '^ERROR: ', ''
  if ($what -eq 'has-python') { if ($code) { Show-Python } else { Start-Plan }; return }
  if ($code) { if (-not $err) { $err = (@($S.Lines)[-3..-1] -join "`n").Trim() }; if (-not $err) { $err = "The builder ended with code $code." }; Show-Failed $err; return }
  switch ($what) {
    'setup-python' { Start-Plan }
    'plan' {
      $S.Need = @($S.Lines | Where-Object { $_ -match '^  - ' } | ForEach-Object { $_.Substring(4) })
      $S.Warn = (@($S.Lines | Where-Object { $_ -match '^WARNING: ' })[0] -replace '^WARNING: ', ''); Show-Plan }
    'build' { Show-Done }
  }
}
function Get-Kind { if ($ui.Looper.IsChecked) { '--looper --data-size {0}' -f [int]$ui.Size.Text } else { '--standard' } }
function Show-Wait($sub) { Show-Screen 'wait' 'One' 'moment' $sub '' '' '' }
function Start-Plan { Show-Wait 'Looking at what is already here...'; Start-Work 'plan' ((Get-Kind) + ' --dry-run') }

$ui.Looper.Add_Checked({ $ui.SizeRow.Visibility = 'Visible' }); $ui.Standard.Add_Checked({ $ui.SizeRow.Visibility = 'Collapsed' })
$ui.Go.Add_Click({
  switch ($S.Screen) {
    { $_ -in 'choose', 'failed' } {
      if ($ui.Looper.IsChecked -and ($ui.Size.Text -notmatch '^\d{1,3}$' -or [int]$ui.Size.Text -lt 1)) { $ui.Problem.Text = 'The size is a number of GB, 1 or more.'; $ui.Problem.Visibility = 'Visible'; return }
      Show-Wait 'Looking for Python...'; Start-Work 'has-python' '--has-python' }
    'python' { Show-Wait 'Installing Python. A small window of its installer opens; this takes about a minute.'; Start-Work 'setup-python' '--setup-python' }
    'plan' { $S.Step = 0; $S.Pct = -1; $S.Detail = ''; $S.Image = ''; Show-Steps; Start-Work 'build' ((Get-Kind) + ' --yes') }
    'done' { Start-Process explorer.exe ('/select,"{0}"' -f $S.Image) }
  } })
$ui.Other.Add_Click({
  switch ($S.Screen) {
    { $_ -in 'python', 'plan' } { Show-Choose }
    'steps' { if ([Windows.MessageBox]::Show($Win, 'Stop building? What was downloaded is kept.', 'Project Dessert x86', 'YesNo', 'Question') -eq 'Yes') { Stop-Work; Show-Choose } }
    'done' { Start-Process 'https://rufus.ie' }
    'failed' { $Win.Close() }
  } })
$ui.Log.Add_Click({ if (Test-Path $S.Log) { Start-Process notepad.exe ('"{0}"' -f $S.Log) } })
$Win.Add_Closing({ param($w, $e)
  if ($S.Screen -eq 'steps' -and $S.Proc) {
    if ([Windows.MessageBox]::Show($Win, 'Stop building and close? What was downloaded is kept.', 'Project Dessert x86', 'YesNo', 'Question') -ne 'Yes') { $e.Cancel = $true; return } }
  Stop-Work })

if ($Render) {
  $S.Need = @("Google's recovery image: https://dl.google.com/device/recovery/recovery.zip (7.7 GB, from dl.google.com)", 'busybox-static from Debian (package index ~10 MB + ~1 MB, from deb.debian.org)', "modules-k143.tar.gz (14 MB, from this project's GitHub release)")
  $S.Step = 1; $S.Pct = 42; $S.Detail = 'firmware.tar.gz: 42% 37 MB, 11.3 MB/s'; $S.Image = 'C:\project-dessert-x86\dist\Dessert86-20270101.img'
  switch ($Render) { 'choose' { Show-Choose } 'looper' { Show-Choose; $ui.Looper.IsChecked = $true } 'python' { Show-Python } 'plan' { $S.Warn = 'only 21 GB free here; about 35 GB are needed.'; Show-Plan } 'steps' { Show-Steps } 'done' { Show-Done } 'failed' { Show-Failed 'download failed: the connection was closed' } default { exit 2 } }
  $c = $Win.Content; $Win.Content = $null
  $box = New-Object Windows.Controls.Border; $box.Background = $Win.Background; $box.Child = $c
  [Windows.Documents.TextElement]::SetForeground($box, $Win.Foreground); [Windows.Documents.TextElement]::SetFontFamily($box, $Win.FontFamily); [Windows.Documents.TextElement]::SetFontSize($box, 15.0)
  $size = New-Object Windows.Size 1084, 671; $box.Measure($size); $box.Arrange((New-Object Windows.Rect $size)); $box.UpdateLayout()
  $r = New-Object Windows.Media.Imaging.RenderTargetBitmap 1084, 671, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32); $r.Render($box)
  $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($r))
  $f = [IO.File]::Create($Out); $enc.Save($f); $f.Close(); exit 0
}

$clock = New-Object Windows.Threading.DispatcherTimer
$clock.Interval = [TimeSpan]::FromMilliseconds(300)
$clock.Add_Tick({
  if (-not $S.Proc) { return }
  $over = $S.Proc.HasExited; $was = "$($S.Step) $($S.Pct) $($S.Detail)"
  Read-Log
  if ($over) { $code = $S.Proc.ExitCode; if ($S.Tail.Trim()) { Read-Line $S.Tail; $S.Tail = '' }; End-Work $code }
  elseif ($S.Screen -eq 'steps' -and $was -ne "$($S.Step) $($S.Pct) $($S.Detail)") { Update-Steps } })
Show-Choose
if ($Drive) {
  $Win.WindowStartupLocation = 'Manual'; $Win.Left = -4000; $Win.ShowInTaskbar = $false; $Win.ShowActivated = $false; $ui.Looper.IsChecked = [bool]$Looper
  $S.Seen = @(); $S.Turns = 0
  $driver = New-Object Windows.Threading.DispatcherTimer; $driver.Interval = [TimeSpan]::FromMilliseconds(250)
  $driver.Add_Tick({
    $now = '{0}|{1}|{2}' -f $S.Screen, $S.Step, $S.Pct; if ($S.Seen[-1] -ne $now) { $S.Seen += $now }
    if ($S.Screen -in 'done', 'failed' -or ++$S.Turns -gt 160) {
      $t = @($ui.TextView.Children | ForEach-Object { $_.Text }) -join ' / '
      [IO.File]::WriteAllLines($Out, [string[]]($S.Seen + "end|$($S.Screen)|$($S.Image)|$($S.Need.Count)|$t")); $driver.Stop(); $Win.Close()
    } elseif ($S.Screen -in 'choose', 'python', 'plan') { $ui.Go.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) } })
  $driver.Start()
}
# After a double-click on build.cmd its console is only in the way; it comes back before build.cmd goes on. In a terminal nothing is hidden.
$con = $null
if ($env:DESSERT_HIDE_CONSOLE) {
  try {
    $con = Add-Type -PassThru -Name Con -Namespace Dessert -MemberDefinition '[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow(); [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int how);'
    [void]$con::ShowWindow($con::GetConsoleWindow(), 0)
  } catch { $con = $null }
}
$clock.Start()
try { [void]$Win.ShowDialog() } finally { if ($con) { [void]$con::ShowWindow($con::GetConsoleWindow(), 5) } }
exit 0
