<#
.SYNOPSIS
    Hosts File Editor - View and edit the Windows hosts file safely: switch entries on and off, block sites, backups.

.DESCRIPTION
    PowerShell/WPF tool for editing the Windows hosts file.

    Project layout (house style):
        <project>\Source\               the git repo (this script is in Source\src\)
        <project>\Source\assets\        icon (.ico) and logo (.png)
        <project>\Builds\               "Hosts File Editor v<version>\" release folders, their zips and
                                        "Hosts File Editor.lnk", made by Build.cmd (no exe)
    Settings and data: %APPDATA%\Hosts File Editor

.NOTES
    Author:    Jason Rhodes
    Copyright: (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
    Version:   see $script:AppVersion below and CHANGELOG.md
    Runs in Windows PowerShell 5.1 on an STA thread (WPF needs it).
#>

#Requires -Version 5.1

$ErrorActionPreference = 'Stop'

# The version lives here and in CHANGELOG.md; Build.cmd stops if they disagree.
# Two-digit minor: 1.00, 1.01 ... 1.10. The release folder is "Hosts File Editor v<version>".
$script:AppName     = 'Hosts File Editor'
$script:AppVersion  = '1.08'
$script:Description = 'PowerShell/WPF tool for editing the Windows hosts file'
$script:Copyright   = 'Copyright (c) 2026 Jason Rhodes'
$script:RepoUrl     = 'https://github.com/jason4bury/Hosts-File-Editor'
$script:IsPrivate   = $false   # private tools keep their data in <project>\Data, inside the vault
$script:AppId       = 'jason4bury.Hosts-File-Editor'   # taskbar ID; the shortcut made by New-HostsFileEditorShortcut.ps1 uses the same one

# ---------------------------------------------------------------------------
#  Where is everything? No exe: this script runs from Source\src\ (while
#  developing) or from a release folder, Builds\Hosts File Editor v<version>\ (or
#  wherever the release zip was unpacked), with assets\ beside it.
# ---------------------------------------------------------------------------
# WPF needs an STA thread. Started any other way, restart in Windows PowerShell with -STA.
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
    return
}

# One taskbar button with the tool's own icon (not PowerShell's), and pinning it pins the tool.
try {
    Add-Type -Namespace 'HomeTool' -Name 'Shell' -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);'
    [void][HomeTool.Shell]::SetCurrentProcessExplicitAppUserModelID($script:AppId)
} catch { Write-Verbose "No taskbar ID: $($_.Exception.Message)" }

$script:ProgramDir = Split-Path -Parent $PSCommandPath
$script:AssetsDir  = @((Join-Path $script:ProgramDir 'assets'), (Join-Path (Split-Path -Parent $script:ProgramDir) 'assets')) |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $script:AssetsDir) { $script:AssetsDir = Join-Path $script:ProgramDir 'assets' }

function Get-DataDir {
    <# Public tools: %APPDATA%\<App Name>. Private tools: <project>\Data, beside Source\ and
       Builds\, so nothing is written to the unencrypted drive. Never inside Source\ (keeps
       personal data out of git) or a release folder (each version has its own, so data kept
       there would be left behind by the next version). #>
    if (-not $script:IsPrivate) { return (Join-Path $env:APPDATA $script:AppName) }
    $up = Split-Path -Parent $script:ProgramDir
    # Source\src\<script> or Builds\<App> v<x.yy>\<script>: <project> is two levels up.
    if (@('Source', 'Builds') -contains (Split-Path -Leaf $up)) { return (Join-Path (Split-Path -Parent $up) 'Data') }
    return (Join-Path $script:ProgramDir 'Data')   # an unpacked release zip somewhere else
}
$script:DataDir      = Get-DataDir
$script:SettingsPath = Join-Path $script:DataDir 'settings.json'
$script:LogPath      = Join-Path $script:DataDir "$($script:AppName).log"
if (-not (Test-Path -LiteralPath $script:DataDir)) { New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null }


Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, Microsoft.VisualBasic

# ---------------------------------------------------------------------------
#  Home Tools folder picker (shared helper, v1.00)
#
#  Windows' own Explorer-style "Select Folder" box (IFileOpenDialog with
#  FOS_PICKFOLDERS) in place of the old "Browse For Folder" tree.
#
#  HomeTools.FolderDialog has the same members as
#  System.Windows.Forms.FolderBrowserDialog, so a tool swaps
#      New-Object System.Windows.Forms.FolderBrowserDialog
#  for
#      New-Object HomeTools.FolderDialog
#  and keeps the rest of its code (Description, SelectedPath, ShowDialog,
#  Dispose, the "-eq 'OK'" checks).
#
#  - Description becomes the box's title; SelectedPath is where it opens
#    (or the nearest folder above it that still exists).
#  - ShowDialog() / ShowDialog($owner): $owner can be a WinForms form, a WPF
#    window, a window handle or nothing (then the active window owns it).
#  - Returns [System.Windows.Forms.DialogResult] OK / Cancel when WinForms is
#    loaded, or the text 'OK' / 'Cancel' when it isn't (compares the same).
#  - No generic collections, so it compiles in Windows PowerShell 5.1 and
#    PowerShell 7 alike.
#
#  Canonical copy: E:\Created\_shared\Folder-Picker\Folder-Picker.ps1.
#  Tools are single-file builds, so each tool carries its own copy of this block.
# ---------------------------------------------------------------------------
if (-not ('HomeTools.FolderDialog' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
namespace HomeTools {
    [ComImport, Guid("DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7")] internal class FileOpenDialogCom { }
    [ComImport, Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IShellItem {
        void BindToHandler(IntPtr pbc, ref Guid bhid, ref Guid riid, out IntPtr ppv);
        void GetParent(out IShellItem ppsi);
        void GetDisplayName(uint sigdnName, [MarshalAs(UnmanagedType.LPWStr)] out string ppszName);
        void GetAttributes(uint sfgaoMask, out uint psfgaoAttribs);
        void Compare(IShellItem psi, uint hint, out int piOrder);
    }
    [ComImport, Guid("42f85136-db7e-439c-85f1-e4075d135fc8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IFileOpenDialog {
        [PreserveSig] int Show(IntPtr parent);
        void SetFileTypes(uint cFileTypes, IntPtr rgFilterSpec);
        void SetFileTypeIndex(uint iFileType);
        void GetFileTypeIndex(out uint piFileType);
        void Advise(IntPtr pfde, out uint pdwCookie);
        void Unadvise(uint dwCookie);
        void SetOptions(uint fos);
        void GetOptions(out uint pfos);
        void SetDefaultFolder(IShellItem psi);
        void SetFolder(IShellItem psi);
        void GetFolder(out IShellItem ppsi);
        void GetCurrentSelection(out IShellItem ppsi);
        void SetFileName([MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetFileName([MarshalAs(UnmanagedType.LPWStr)] out string pszName);
        void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string pszTitle);
        void SetOkButtonLabel([MarshalAs(UnmanagedType.LPWStr)] string pszText);
        void SetFileNameLabel([MarshalAs(UnmanagedType.LPWStr)] string pszLabel);
        void GetResult(out IShellItem ppsi);
    }
    public class FolderDialog : IDisposable {
        [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
        private static extern void SHCreateItemFromParsingName(string pszPath, IntPtr pbc, ref Guid riid, out IShellItem ppv);
        [DllImport("user32.dll")] private static extern IntPtr GetActiveWindow();

        public string Description = "";
        public string SelectedPath = "";
        public string InitialDirectory = "";
        public string OkButtonLabel = "";
        public bool ShowNewFolderButton = true;      // kept for FolderBrowserDialog code; the new box always has New folder
        public bool UseDescriptionForTitle = true;
        public bool AutoUpgradeEnabled = true;      // kept for FolderBrowserDialog code; always the new box
        public object RootFolder;                    // kept for FolderBrowserDialog code; not used
        public object Tag;

        public object ShowDialog() { return ShowDialog(null); }

        public object ShowDialog(object owner) {
            IFileOpenDialog dlg = (IFileOpenDialog)new FileOpenDialogCom();
            try {
                uint options;
                dlg.GetOptions(out options);
                dlg.SetOptions(options | 0x20 | 0x40 | 0x800);   // pick folders, file system only, must exist
                if (!string.IsNullOrEmpty(Description)) { dlg.SetTitle(Description.Replace("\r", " ").Replace("\n", " ")); }
                if (!string.IsNullOrEmpty(OkButtonLabel)) { dlg.SetOkButtonLabel(OkButtonLabel); }
                string start = NearestFolder(string.IsNullOrEmpty(SelectedPath) ? InitialDirectory : SelectedPath);
                if (start != null) {
                    try { Guid g = typeof(IShellItem).GUID; IShellItem item; SHCreateItemFromParsingName(start, IntPtr.Zero, ref g, out item); dlg.SetFolder(item); }
                    catch (Exception) { }
                }
                if (dlg.Show(OwnerHandle(owner)) != 0) { return Result("Cancel"); }
                IShellItem result;
                dlg.GetResult(out result);
                string path;
                result.GetDisplayName(0x80058000, out path);   // SIGDN_FILESYSPATH
                SelectedPath = path;
                return Result("OK");
            } finally { Marshal.ReleaseComObject(dlg); }
        }

        public void Reset() { Description = ""; SelectedPath = ""; InitialDirectory = ""; OkButtonLabel = ""; }
        public void Dispose() { }

        private static string NearestFolder(string path) {
            try {
                string p = string.IsNullOrEmpty(path) ? null : path.Trim().Trim('"');
                while (!string.IsNullOrEmpty(p)) {
                    if (Directory.Exists(p)) { return p; }
                    p = Path.GetDirectoryName(p);
                }
            } catch (Exception) { }
            return null;
        }

        private static IntPtr OwnerHandle(object owner) {
            try {
                if (owner is IntPtr) { return (IntPtr)owner; }
                if (owner != null) {
                    PropertyInfo h = owner.GetType().GetProperty("Handle");
                    if (h != null && h.PropertyType == typeof(IntPtr)) { return (IntPtr)h.GetValue(owner, null); }
                    Type helper = FindType("System.Windows.Interop.WindowInteropHelper");   // WPF window
                    if (helper != null) {
                        object w = Activator.CreateInstance(helper, new object[] { owner });
                        return (IntPtr)helper.GetProperty("Handle").GetValue(w, null);
                    }
                }
            } catch (Exception) { }
            return GetActiveWindow();
        }

        private static object Result(string name) {
            Type t = FindType("System.Windows.Forms.DialogResult");
            if (t != null) { return Enum.Parse(t, name); }
            return name;
        }

        private static Type FindType(string fullName) {
            foreach (Assembly a in AppDomain.CurrentDomain.GetAssemblies()) {
                Type t = a.GetType(fullName, false);
                if (t != null) { return t; }
            }
            return null;
        }
    }
}
'@
}


# ---------------------------------------------------------------------------
#  Small helpers
# ---------------------------------------------------------------------------
function Write-AppLog {
    param([string]$Message)
    try { Add-Content -LiteralPath $script:LogPath -Value ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8 }
    catch { Write-Verbose "Couldn't write the log: $($_.Exception.Message)" }
}

function Get-AssetImage {
    <# A frozen BitmapImage for a WPF Image or window Icon, or $null if the asset is missing. #>
    param([string]$Name)
    $path = Join-Path $script:AssetsDir $Name
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    if ($Name -like '*.ico') { return [Windows.Media.Imaging.BitmapFrame]::Create((New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))), 'None', 'OnLoad') }   # every size of the .ico, so the taskbar and title bar get a sharp, full-size icon
    $img = New-Object Windows.Media.Imaging.BitmapImage
    $img.BeginInit()
    $img.StreamSource = New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))
    $img.CacheOption = 'OnLoad'
    $img.EndInit(); $img.Freeze()
    return $img
}

function Get-AppSetting {
    <# Settings from settings.json in the data folder, with the defaults for anything unset. #>
    $s = [ordered]@{
        Look = 'Light'
        BackupFolder = ''        # where backups go (the data folder's Backups until chosen)
    }
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) { if ($s.Contains($p.Name)) { $s[$p.Name] = [string]$p.Value } }
        } catch { Write-AppLog "settings.json couldn't be read: $($_.Exception.Message)" }
    }
    return $s
}

function Save-AppSetting {
    try { [pscustomobject]$script:Settings | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8 }
    catch { Write-AppLog "settings.json couldn't be saved: $($_.Exception.Message)" }
}

# ---------------------------------------------------------------------------
#  Look: Light, Dark or System (follow Windows). Used from the next start.
# ---------------------------------------------------------------------------
$script:Settings = Get-AppSetting
function Test-DarkLook {
    switch ($script:Settings.Look) {
        'Dark' { return $true }
        'System' {
            try { return ([int](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0) }
            catch { return $false }  # no Windows look setting saved: use the light look
        }
        default { return $false }
    }
}
$script:Dark = Test-DarkLook
$script:Palette = if ($script:Dark) {
    @{ Page = '#111619'; Card = '#182024'; Line = '#2A363C'; ScrollThumb = '#2A363C'; Ink = '#E4ECEF'; Soft = '#97A7AE'; Accent = '#3B8FD1'; AccentInk = '#FFFFFF'
       Field = '#0F1416'; Hover = '#202B30'; Select = '#1D3A52'; Good = '#4CC38A'; Warn = '#E8A93E'; Bad = '#F07178'; Gold = '#F2B33D'; Band = '#151C1F' }
} else {
    @{ Page = '#F3F6F8'; Card = '#FFFFFF'; Line = '#D7DFE4'; ScrollThumb = '#818D95'; Ink = '#1A2329'; Soft = '#56656E'; Accent = '#1F68A8'; AccentInk = '#FFFFFF'
       Field = '#FFFFFF'; Hover = '#ECF3F8'; Select = '#D6E6F4'; Good = '#1E8A57'; Warn = '#9A5B00'; Bad = '#B3261E'; Gold = '#B7791F'; Band = '#E9EFF3' }
}
$script:BrushConv = New-Object Windows.Media.BrushConverter
function Get-Brush([string]$Key) { return $script:BrushConv.ConvertFromString($script:Palette[$Key]) }

function Set-TitleBar([Windows.Window]$Window) {
    <# A dark title bar in the dark look (Windows 10 20H1 and later; older Windows ignores it). #>
    if (-not $script:Dark) { return }
    try {
        if (-not ('HfeDwm' -as [type])) { Add-Type -Namespace '' -Name 'HfeDwm' -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);' }
        $h = (New-Object Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
        $on = 1; [void][HfeDwm]::DwmSetWindowAttribute($h, 20, [ref]$on, 4)
    } catch { Write-Verbose 'no dark title bar' }
}

function Expand-Xaml([string]$Xaml) {
    <# Puts the look's colours into a window's XAML ({Page}, {Ink} ...). #>
    foreach ($k in $script:Palette.Keys) { $Xaml = $Xaml.Replace("{$k}", $script:Palette[$k]) }
    return $Xaml
}

function New-XamlWindow {
    param([Parameter(Mandatory)][string]$Xaml, [Windows.Window]$Owner)
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml](Expand-Xaml $Xaml))))
    if ($Owner) { $w.Owner = $Owner; $w.Icon = $Owner.Icon }
    $w.Add_SourceInitialized({ Set-TitleBar $this })
    return $w
}

# Shared styles: rounded buttons (normal and accent), slim scroll bars, text boxes, tick boxes,
# drop-down lists and list rows.
$script:Styles = @'
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="Padding" Value="14,6"/><Setter Property="Margin" Value="0,0,8,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Select}"/><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Accent" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="{Accent}"/><Setter Property="Foreground" Value="{AccentInk}"/><Setter Property="BorderBrush" Value="{Accent}"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderThickness="0" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.88"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Opacity" Value="0.7"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Small" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="9,4"/><Setter Property="Margin" Value="0,0,6,0"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="Icon" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="8,5"/><Setter Property="Margin" Value="0,0,4,0"/><Setter Property="FontFamily" Value="Segoe MDL2 Assets"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="BuThumb" TargetType="Thumb">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
        <Border x:Name="T" CornerRadius="4" Background="{ScrollThumb}"/>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="T" Property="Background" Value="{Soft}"/></Trigger>
          <Trigger Property="IsDragging" Value="True"><Setter TargetName="T" Property="Background" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BuPage" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Background" Value="Transparent"/>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Vertical">
          <Setter Property="Width" Value="12"/><Setter Property="MinWidth" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="True" Width="6" HorizontalAlignment="Center" Margin="0,3">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Width" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Height" Value="12"/><Setter Property="MinHeight" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" Height="6" VerticalAlignment="Center" Margin="3,0">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageLeftCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageRightCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Height" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="{Field}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="CaretBrush" Value="{Ink}"/><Setter Property="Padding" Value="8,0"/><Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,8,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Box" Width="18" Height="18" CornerRadius="4" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <TextBlock x:Name="Tick" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="{AccentInk}" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Box" Property="Background" Value="{Accent}"/><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="Tick" Property="Visibility" Value="Visible"/>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ComboToggle" TargetType="ToggleButton">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToggleButton">
        <Border x:Name="B" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6">
          <TextBlock Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="{Soft}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,12,0"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Height" Value="32"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Margin" Value="0,4,0,0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox">
        <Grid>
          <ToggleButton Style="{StaticResource ComboToggle}" Focusable="False" ClickMode="Press"
                        IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"/>
          <ContentPresenter Content="{TemplateBinding SelectionBoxItem}" Margin="10,0,32,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          <Popup IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
            <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4" Margin="0,4,0,0"
                    MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
              <ScrollViewer MaxHeight="360" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
            </Border>
          </Popup>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="4"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Padding" Value="0"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Foreground" Value="{Ink}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="6" Margin="0,0,0,2"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ContextMenu">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ContextMenu">
        <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4"><StackPanel IsItemsHost="True"/></Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="MenuItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="MenuItem">
        <Border x:Name="B" Background="Transparent" Padding="12,7" CornerRadius="4"><ContentPresenter ContentSource="Header"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Head" TargetType="TextBlock">
      <Setter Property="FontSize" Value="15"/><Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style x:Key="Label" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{Soft}"/><Setter Property="Margin" Value="0,10,0,4"/>
    </Style>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="8"/>
    </Style>
    <!-- The date calendar, in the app's own look (Windows' one stays light in the dark look) -->
    <Style x:Key="CalNav" TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Focusable" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="Transparent" CornerRadius="4" Padding="8,5"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.4"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalDay" TargetType="CalendarDayButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarDayButton">
        <Border x:Name="B" Background="Transparent" BorderBrush="Transparent" BorderThickness="1" CornerRadius="4" Margin="1" MinWidth="32" MinHeight="30">
          <TextBlock x:Name="T" Text="{TemplateBinding Content}" Foreground="{Ink}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsInactive" Value="True"><Setter TargetName="T" Property="Foreground" Value="{Soft}"/><Setter TargetName="T" Property="Opacity" Value="0.55"/></Trigger>
          <Trigger Property="IsToday" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Accent}"/><Setter TargetName="T" Property="Foreground" Value="{AccentInk}"/><Setter TargetName="T" Property="Opacity" Value="1"/></Trigger>
          <Trigger Property="IsBlackedOut" Value="True"><Setter TargetName="T" Property="Opacity" Value="0.3"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalMonth" TargetType="CalendarButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarButton">
        <Border x:Name="B" Background="Transparent" CornerRadius="4" Margin="2" MinWidth="54" MinHeight="44">
          <TextBlock x:Name="T" Text="{TemplateBinding Content}" Foreground="{Ink}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsInactive" Value="True"><Setter TargetName="T" Property="Foreground" Value="{Soft}"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="HasSelectedDays" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalItem" TargetType="CalendarItem">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarItem">
        <ControlTemplate.Resources>
          <DataTemplate x:Key="{x:Static CalendarItem.DayTitleTemplateResourceKey}">
            <TextBlock Text="{Binding}" Foreground="{Soft}" FontSize="12" HorizontalAlignment="Center" Margin="0,4,0,4"/>
          </DataTemplate>
        </ControlTemplate.Resources>
        <Grid x:Name="PART_Root">
          <StackPanel>
            <DockPanel Margin="0,0,0,4">
              <Button x:Name="PART_PreviousButton" DockPanel.Dock="Left" Style="{StaticResource CalNav}" Content="&#xE76B;" FontFamily="Segoe MDL2 Assets" FontSize="11"/>
              <Button x:Name="PART_NextButton" DockPanel.Dock="Right" Style="{StaticResource CalNav}" Content="&#xE76C;" FontFamily="Segoe MDL2 Assets" FontSize="11"/>
              <Button x:Name="PART_HeaderButton" Style="{StaticResource CalNav}" FontWeight="SemiBold"/>
            </DockPanel>
            <Grid>
            <Grid x:Name="PART_MonthView" Visibility="Visible">
              <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
              <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
            </Grid>
            <Grid x:Name="PART_YearView" Visibility="Hidden">
              <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
              <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
            </Grid>
            </Grid>
          </StackPanel>
          <Rectangle x:Name="PART_DisabledVisual" Visibility="Collapsed"/>
        </Grid>
        <ControlTemplate.Triggers>
          <DataTrigger Binding="{Binding DisplayMode, RelativeSource={RelativeSource FindAncestor, AncestorType={x:Type Calendar}}}" Value="Year">
            <Setter TargetName="PART_MonthView" Property="Visibility" Value="Collapsed"/><Setter TargetName="PART_YearView" Property="Visibility" Value="Visible"/>
          </DataTrigger>
          <DataTrigger Binding="{Binding DisplayMode, RelativeSource={RelativeSource FindAncestor, AncestorType={x:Type Calendar}}}" Value="Decade">
            <Setter TargetName="PART_MonthView" Property="Visibility" Value="Collapsed"/><Setter TargetName="PART_YearView" Property="Visibility" Value="Visible"/>
          </DataTrigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="Calendar">
      <Setter Property="CalendarItemStyle" Value="{StaticResource CalItem}"/>
      <Setter Property="CalendarDayButtonStyle" Value="{StaticResource CalDay}"/>
      <Setter Property="CalendarButtonStyle" Value="{StaticResource CalMonth}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Calendar">
        <StackPanel x:Name="PART_Root" Margin="4"><CalendarItem x:Name="PART_CalendarItem" Style="{TemplateBinding CalendarItemStyle}"/></StackPanel>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
'@

#region MESSAGES
# ---------------------------------------------------------------------------
#  Messages and questions in the app's own look (not Windows' grey MessageBox)
# ---------------------------------------------------------------------------
$script:MessageXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="Height" Width="500" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock x:Name="MsgText" TextWrapping="Wrap" LineHeight="21"/>
    <TextBox x:Name="MsgInput" Height="34" Margin="0,12,0,0" Visibility="Collapsed"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="MsgYes" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
      <Button x:Name="MsgNo" MinWidth="84" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Show-AppMessage {
    <# A message, or a question (with -NoText: $true for the first button). #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$YesText = 'OK', [string]$NoText,
          [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText
    if ($NoText) { $no.Content = $NoText } else { $no.Visibility = 'Collapsed'; $yes.Margin = '0'; $yes.IsCancel = $true }
    $script:MsgAnswer = $false
    $yes.Add_Click({ $script:MsgAnswer = $true; $w.Close() })
    $no.Add_Click({ $w.Close() })
    [void]$w.ShowDialog()
    return $script:MsgAnswer
}

function Read-AppText {
    <# Asks for a line of text. Returns it, or $null when cancelled. #>
    param([string]$Text, [string]$Title = $script:AppName, [string]$Value = '', [string]$YesText = 'OK', [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $box = $w.FindName('MsgInput'); $box.Visibility = 'Visible'; $box.Text = $Value
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText; $no.Content = 'Cancel'
    $script:MsgAnswer = $null
    $yes.Add_Click({ $script:MsgAnswer = $box.Text; $w.Close() })
    $no.Add_Click({ $w.Close() })
    $w.Add_ContentRendered({ $box.Focus(); $box.SelectAll() })
    [void]$w.ShowDialog()
    return $script:MsgAnswer
}
#endregion MESSAGES

#region ABOUT-BOX
# ---------------------------------------------------------------------------
#  About box (house style): logo, name, version, the one-line description,
#  the copyright and MIT licence, the repo link and where settings live.
# ---------------------------------------------------------------------------
$script:AboutXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="WidthAndHeight" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="13" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22" MaxWidth="440">
    <StackPanel Orientation="Horizontal">
      <Image x:Name="AboutLogo" Width="64" Height="64" Margin="0,0,16,0" RenderOptions.BitmapScalingMode="HighQuality"/>
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="AboutName" FontSize="20" FontWeight="SemiBold"/>
        <TextBlock x:Name="AboutVersion" Foreground="{Soft}"/>
      </StackPanel>
    </StackPanel>
    <TextBlock x:Name="AboutDescription" TextWrapping="Wrap" Margin="0,14,0,0"/>
    <TextBlock x:Name="AboutData" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0"><Hyperlink x:Name="AboutRepo" Foreground="{Accent}"><Run x:Name="AboutRepoText"/></Hyperlink></TextBlock>
    <TextBlock x:Name="AboutCopyright" Margin="0,4,0,0" Foreground="{Soft}"/>
    <Button x:Name="AboutClose" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,16,0,0" IsDefault="True" IsCancel="True"/>
  </StackPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Show-About {
    param([Windows.Window]$Owner)
    $w = New-XamlWindow $script:AboutXaml $Owner
    $w.Title = "About $script:AppName"
    $w.FindName('AboutLogo').Source       = Get-AssetImage 'Hosts-File-Editor.png'
    $w.FindName('AboutName').Text         = $script:AppName
    $w.FindName('AboutVersion').Text      = "Version $script:AppVersion"
    $w.FindName('AboutDescription').Text  = $script:Description
    $w.FindName('AboutData').Text         = "Settings and data: $script:DataDir"
    $w.FindName('AboutRepoText').Text     = $script:RepoUrl
    $w.FindName('AboutRepo').NavigateUri  = [Uri]$script:RepoUrl
    $w.FindName('AboutRepo').Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
    $w.FindName('AboutCopyright').Text    = "$script:Copyright  ·  MIT licence"
    $w.FindName('AboutClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}
#endregion ABOUT-BOX

# ---------------------------------------------------------------------------
#  Help
# ---------------------------------------------------------------------------
$script:HelpText = @'
=== Getting started
## What it does
Hosts File Editor shows the Windows hosts file as a list you can work with, instead of a text file you have to open in Notepad as administrator.
The hosts file tells Windows where to find a site name before it asks the internet: a line such as "192.168.1.20  nas" lets you use the name nas for a box on your own network, and "0.0.0.0  ads.example.com" stops that site loading at all.
## Entries
Each entry is an address (an IP address) and the site names that go to it, with an optional note. The tick box switches an entry on or off: an entry that's off stays in the file with a # in front, so Windows ignores it until you switch it back on.
- Add entry makes a new one. Edit (or double-click) changes one, and Remove takes away the ones you've picked.
- In the entry window, Block (0.0.0.0) fills in the address that stops a site loading, and This PC (127.0.0.1) fills in the address of this PC.
- Find shows only the entries with all the words you type. Clear (or Esc) empties it.
- Block sites... adds several sites at once, each sent to 0.0.0.0 so it can't load (with the www. version as well, if you like). Type or paste the sites one to a line; whole web addresses are fine, the site name is taken from them.
## As text
The As text tab shows the whole file, comments and all, for editing by hand. Lines starting with # are notes (or entries that are switched off). Changes made there show in the list when you go back to Entries, and the other way round.

=== Checking
## Problems
- Entries that Windows can't use are marked in red: an address that isn't an IP address, or a name with spaces or other characters a site name can't have.
- A name that's on two entries that are both switched on is marked in amber: Windows uses the first one, so the other does nothing.
- Also marked in amber: entries that look like a harmful program's work. Those send a well-known site (Google, Microsoft, PayPal, a bank-style site and so on) to an address other than its own, which is how fake copies of sites are made, or block Windows Update or a security company's site, so the PC can't get updates or help. If you didn't add one of those, remove it, and run a virus scan.
## Check entries
Check entries looks at whether each switched-on entry should still be there. A bar shows how far it has got, results appear beside each entry as they come in, and Stop ends it early:
- An address on your own network (192.168..., 10..., 172.16-31...) is pinged. "Answers on the network" (green) means the device is there; "No answer" (amber) means it's switched off, or the entry is left over from a device you no longer have.
- A site on the internet is looked up the normal way, without the hosts file. "The internet says ..." (amber) means the site now lives somewhere else, so the entry may be out of date. "Same as the internet" means the entry does nothing new and could go.
- An entry that belongs to a program is matched with Windows' list of installed programs. Programs often add entries (Docker adds its own names, and some block their makers' sites); a note above them such as "# Added by Docker Desktop" or a site such as adobe.com shows which program. "For Docker (installed)" (green) means it's still needed; "which isn't installed: still needed?" (amber) means the program has gone, so the entry is probably left over.
Blocks (0.0.0.0) aren't pinged or looked up: they're meant to send a site nowhere. They are matched with programs, though.

=== Saving and backups
## Saving
Nothing changes in Windows until you press Save. Changing the hosts file needs administrator rights, so Windows asks for permission each time. Before saving, a copy of the file as it was is kept on the Backups tab, then the DNS cache is cleared so the change is used straight away (a browser that's open may need closing and opening again).
- Undo changes goes back to the file as it is now, throwing away changes that aren't saved.
- Read again reads the hosts file again, after another program has changed it.
Some security programs (Windows Security among them) don't let the hosts file send Microsoft's own sites elsewhere, and undo it: that's them, not this app.
## Backups
Every save keeps the file as it was before.
- Pick a backup to see it; Use this backup puts it in the editor, and Save makes it the hosts file again.
- Windows' original puts in the short file a new Windows starts with.
- Open folder shows the backups in File Explorer, and Delete backup sends the picked one to the Recycle Bin.
- The last 50 backups are kept.
## Where backups are kept
Backups are kept on this PC at first. Change... (under Backups) moves them somewhere that survives a fresh Windows, such as another drive, a NAS or a USB stick; it offers to move the backups already kept too. If that folder can't be reached when you save (a NAS that's off), the backup is kept on this PC instead and you're told.

=== More
## Look
The Look button switches between Light, Dark and the same as Windows, from the next start.
'@

function Show-Help {
    <# Help, one page per topic (buttons along the top). -Topic opens a page, such as More. #>
    param([string]$Topic = 'Getting started', $Owner = $script:Window)
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1100" Height="880" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14.5" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="24,18,24,16">
    <WrapPanel x:Name="HelpTabs" DockPanel.Dock="Top" Margin="0,0,0,14"/>
    <Button x:Name="HelpClose" DockPanel.Dock="Bottom" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,14,0,0" IsCancel="True" IsDefault="True"/>
    <Border BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="0,10,0,0">
      <ScrollViewer x:Name="HelpScroll" VerticalScrollBarVisibility="Auto"><StackPanel x:Name="HelpHost" Margin="0,0,14,0" MaxWidth="880" HorizontalAlignment="Left"/></ScrollViewer>
    </Border>
  </DockPanel>
</Window>
'@.Replace('STYLES', $script:Styles)
    $w = New-XamlWindow $x $Owner
    $w.Title = "$script:AppName Help"
    $pages = [ordered]@{}
    $name = ''
    foreach ($line in ($script:HelpText -split "`r?`n")) {
        if ($line -match '^=== (.+)$') { $name = $Matches[1]; $pages[$name] = New-Object System.Collections.Generic.List[string]; continue }
        if ($name) { $pages[$name].Add($line) }
    }
    $state = @{ Window = $w; Pages = $pages; Host = $w.FindName('HelpHost'); Scroll = $w.FindName('HelpScroll'); Tabs = $w.FindName('HelpTabs'); Buttons = @{} }
    $state.Show = {
        param($st, [string]$Page)
        $hostPanel = $st.Host
        $hostPanel.Children.Clear()
        foreach ($k in $st.Buttons.Keys) {
            $b = $st.Buttons[$k]
            if ($k -eq $Page) { $b.Style = $st.Window.FindResource('Accent') } else { $b.ClearValue([Windows.FrameworkElement]::StyleProperty) }
        }
        $title = New-Object Windows.Controls.TextBlock
        $title.Text = $Page; $title.FontSize = 22; $title.FontWeight = 'SemiBold'; $title.Margin = '0,0,0,4'
        [void]$hostPanel.Children.Add($title)
        foreach ($line in $st.Pages[$Page]) {
            if (-not $line.Trim()) { continue }
            $tb = New-Object Windows.Controls.TextBlock
            $tb.TextWrapping = 'Wrap'; $tb.LineHeight = 22
            if ($line -match '^## (.+)$') {
                $tb.Text = $Matches[1]; $tb.FontWeight = 'SemiBold'; $tb.FontSize = 16; $tb.Foreground = Get-Brush 'Accent'; $tb.Margin = '0,16,0,6'
                [void]$hostPanel.Children.Add($tb); continue
            }
            $mark = ''
            if ($line -match '^(\d+)\. (.+)$') { $mark = "$($Matches[1])."; $line = $Matches[2] }
            elseif ($line -match '^- (.+)$') { $mark = [string][char]0x2022; $line = $Matches[1] }
            if ($mark) {
                $row = New-Object Windows.Controls.DockPanel
                $row.Margin = '6,2,0,4'
                $m = New-Object Windows.Controls.TextBlock
                $m.Text = $mark; $m.Width = 26; $m.Foreground = Get-Brush 'Accent'; $m.FontWeight = 'SemiBold'; $m.LineHeight = 22
                [Windows.Controls.DockPanel]::SetDock($m, 'Left')
                $tb.Text = $line
                [void]$row.Children.Add($m); [void]$row.Children.Add($tb)
                [void]$hostPanel.Children.Add($row); continue
            }
            $tb.Text = $line; $tb.Margin = '0,0,0,6'
            [void]$hostPanel.Children.Add($tb)
        }
        $st.Scroll.ScrollToTop()
    }
    foreach ($p in $pages.Keys) {
        $b = New-Object Windows.Controls.Button
        $b.Content = $p; $b.Margin = '0,0,8,8'; $b.MinWidth = 90; $b.Tag = @{ St = $state; Page = $p }
        $b.Add_Click({ & $this.Tag.St.Show $this.Tag.St $this.Tag.Page })
        $state.Buttons[$p] = $b
        [void]$state.Tabs.Children.Add($b)
    }
    if (-not $pages.Contains($Topic)) { $Topic = @($pages.Keys)[0] }
    & $state.Show $state $Topic
    $w.FindName('HelpClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}

#region CORE
# ---------------------------------------------------------------------------
#  Reading, checking and writing hosts file lines (C#, so the list is quick
#  and every row updates itself when it changes)
# ---------------------------------------------------------------------------
if (-not ('HfeCore.Hosts' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Linq;
using System.Net;
using System.Text;
using System.Text.RegularExpressions;

namespace HfeCore {

public class HostLine : INotifyPropertyChanged {
    public event PropertyChangedEventHandler PropertyChanged;
    void Raise(string n) { PropertyChangedEventHandler h = PropertyChanged; if (h != null) h(this, new PropertyChangedEventArgs(n)); }

    bool enabled; string ip, names, comment, problem; object problemBrush; int number;
    /// <summary>The line as it was read; written back as it was while the entry isn't changed.</summary>
    public string Raw { get; set; }
    public bool IsEntry { get; set; }
    public bool Changed { get; set; }
    public int Number { get { return number; } set { number = value; Raise("Number"); Raise("LineText"); } }
    public string LineText { get { return "line " + number; } }
    public bool Enabled { get { return enabled; } set { if (value == enabled) return; enabled = value; Changed = true; Raise("Enabled"); } }
    public string Ip { get { return ip ?? ""; } set { ip = (value ?? "").Trim(); Changed = true; Raise("Ip"); } }
    public string Names { get { return names ?? ""; } set { names = Regex.Replace((value ?? "").Trim(), @"\s+", " "); Changed = true; Raise("Names"); } }
    public string Comment { get { return comment ?? ""; } set { comment = (value ?? "").Trim(); Changed = true; Raise("Comment"); Raise("HasComment"); } }
    public bool HasComment { get { return !string.IsNullOrEmpty(comment); } }
    public string Problem { get { return problem ?? ""; } set { problem = value; Raise("Problem"); } }
    /// <summary>"Bad" (unusable), "Warn" (does nothing), "Odd" (looks like a harmful program's work) or null.</summary>
    public string ProblemTone { get; set; }
    public object ProblemBrush { get { return problemBrush; } set { problemBrush = value; Raise("ProblemBrush"); } }
    string checkText; object checkBrush;
    /// <summary>What Check entries found (the device answered, the internet's address ...).</summary>
    public string CheckText { get { return checkText ?? ""; } set { checkText = value; Raise("CheckText"); } }
    public object CheckBrush { get { return checkBrush; } set { checkBrush = value; Raise("CheckBrush"); } }

    public string[] NameList { get { return Names.Split(new[] { ' ' }, StringSplitOptions.RemoveEmptyEntries); } }

    public static HostLine NewEntry(string ip, string names, string comment, bool on) {
        HostLine l = new HostLine { IsEntry = true };
        l.enabled = on; l.ip = (ip ?? "").Trim(); l.names = Regex.Replace((names ?? "").Trim(), @"\s+", " "); l.comment = (comment ?? "").Trim();
        l.Changed = true;
        return l;
    }

    /// <summary>The line as it goes in the file.</summary>
    public string Text {
        get {
            if (!IsEntry || (!Changed && Raw != null)) return Raw ?? "";
            string s = (enabled ? "" : "# ") + Ip.PadRight(Math.Max(16, Ip.Length + 1)) + " " + Names;
            if (HasComment) s += "    # " + Comment;
            return s;
        }
    }
}

public static class Hosts {
    static readonly Regex Label = new Regex(@"^[A-Za-z0-9_]([A-Za-z0-9_\-]{0,61}[A-Za-z0-9_])?$");

    /// <summary>A real IP address (IPv4 with all four parts, or IPv6).</summary>
    public static bool IsIp(string s) {
        IPAddress a;
        if (string.IsNullOrEmpty(s) || !IPAddress.TryParse(s, out a)) return false;
        if (a.AddressFamily == System.Net.Sockets.AddressFamily.InterNetwork) return Regex.IsMatch(s, @"^\d{1,3}(\.\d{1,3}){3}$");
        return s.Contains(":");
    }

    /// <summary>A name that could be a site or PC name: letters, digits, hyphens (and underscores), in parts split by dots.</summary>
    public static bool IsHostName(string s) {
        if (string.IsNullOrEmpty(s) || s.Length > 253 || IsIp(s)) return false;
        string t = s.EndsWith(".") ? s.Substring(0, s.Length - 1) : s;
        if (t.Length == 0) return false;
        foreach (string part in t.Split('.')) if (!Label.IsMatch(part)) return false;
        return true;
    }

    /// <summary>An entry from a line, or null when the line is a note or blank. A line starting with # is a switched-off
    /// entry only when what follows is an IP address and real names (so ordinary notes stay notes).</summary>
    public static HostLine ParseLine(string raw) {
        string t = (raw ?? "").Trim();
        if (t.Length == 0) return null;
        bool on = !t.StartsWith("#");
        string body = on ? t : t.TrimStart('#').Trim();
        string comment = "";
        int hash = body.IndexOf('#');
        if (hash >= 0) { comment = body.Substring(hash + 1).Trim(); body = body.Substring(0, hash).Trim(); }
        string[] tokens = body.Split(new[] { ' ', '\t' }, StringSplitOptions.RemoveEmptyEntries);
        if (tokens.Length == 0) return null;
        if (!on) {
            if (tokens.Length < 2 || !IsIp(tokens[0])) return null;
            for (int i = 1; i < tokens.Length; i++) if (!IsHostName(tokens[i])) return null;
            // Windows' own examples ("102.54.94.97  rhino.acme.com", and the localhost lines it says DNS handles) are notes, not entries.
            if (tokens.Skip(1).Any(n => n.EndsWith("acme.com", StringComparison.OrdinalIgnoreCase) || n.Equals("localhost", StringComparison.OrdinalIgnoreCase))) return null;
        }
        HostLine l = HostLine.NewEntry(tokens[0], string.Join(" ", tokens.Skip(1)), comment, on);
        l.Raw = raw; l.Changed = false;
        return l;
    }

    public static List<HostLine> Parse(string text) {
        List<HostLine> list = new List<HostLine>();
        string[] lines = Regex.Split(text ?? "", "\r?\n");
        for (int i = 0; i < lines.Length; i++) {
            HostLine l = ParseLine(lines[i]) ?? new HostLine { Raw = lines[i] };
            list.Add(l);
        }
        Number(list);
        return list;
    }

    public static void Number(IList<HostLine> lines) { for (int i = 0; i < lines.Count; i++) lines[i].Number = i + 1; }

    public static string Render(IEnumerable<HostLine> lines, string newLine) {
        return string.Join(newLine, lines.Select(l => l.Text));
    }

    // Sites that harmful programs like to send elsewhere (to a fake copy) or block (so updates and security help can't arrive).
    static readonly string[] Updates = { "windowsupdate.com", "update.microsoft.com", "windowsupdate.microsoft.com", "download.microsoft.com",
        "eset.com", "avast.com", "avg.com", "norton.com", "mcafee.com", "kaspersky.com", "malwarebytes.com", "bitdefender.com", "sophos.com",
        "trendmicro.com", "f-secure.com", "virustotal.com", "wdcp.microsoft.com", "smartscreen.microsoft.com" };
    static readonly string[] WellKnown = { "google.com", "google.co.uk", "googleapis.com", "gstatic.com", "youtube.com", "microsoft.com", "live.com",
        "microsoftonline.com", "office.com", "outlook.com", "bing.com", "apple.com", "icloud.com", "facebook.com", "instagram.com", "whatsapp.com",
        "amazon.com", "amazon.co.uk", "paypal.com", "ebay.com", "ebay.co.uk", "netflix.com", "twitter.com", "x.com", "github.com", "dropbox.com",
        "yahoo.com", "steampowered.com", "steamcommunity.com", "discord.com", "openai.com", "anthropic.com", "claude.ai" };

    static string Match(string name, string[] list) {
        foreach (string d in list) if (name.Equals(d, StringComparison.OrdinalIgnoreCase) || name.EndsWith("." + d, StringComparison.OrdinalIgnoreCase)) return d;
        return null;
    }

    public static bool IsBlock(string ip) { return ip == "0.0.0.0" || ip == "127.0.0.1" || ip == "::" || ip == "::1" || ip.StartsWith("127."); }

    /// <summary>Why an entry looks like something a harmful program would add, or null.</summary>
    public static string Suspicious(string ip, string[] names) {
        bool block = IsBlock(ip);
        foreach (string n in names) {
            string u = Match(n, Updates);
            if (u != null) return block ? "Blocks " + n + ": updates or security help can't reach this PC" : "Sends " + n + " somewhere else: check you added it";
            if (!block && Match(n, WellKnown) != null) return "Sends " + n + " somewhere else, not to its real address: check you added it";
        }
        return null;
    }

    /// <summary>A home-network address (where a device should answer a ping).</summary>
    public static bool IsLocal(string ip) {
        IPAddress a;
        if (!IPAddress.TryParse(ip ?? "", out a)) return false;
        byte[] b = a.GetAddressBytes();
        if (b.Length == 4) return b[0] == 10 || (b[0] == 192 && b[1] == 168) || (b[0] == 172 && b[1] >= 16 && b[1] <= 31) || (b[0] == 169 && b[1] == 254);
        return a.IsIPv6LinkLocal || a.IsIPv6SiteLocal || (b[0] & 0xFE) == 0xFC;
    }

    /// <summary>Marks what Windows can't use (Bad), names already sent somewhere by an earlier entry, and entries that
    /// look like a harmful program's work (Warn).</summary>
    public static int Check(IList<HostLine> lines) {
        Dictionary<string, int> first = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
        int bad = 0;
        foreach (HostLine l in lines) {
            if (!l.IsEntry) continue;
            string p = null, tone = null;
            string[] names = l.NameList;
            if (!IsIp(l.Ip)) { p = "\"" + l.Ip + "\" isn't an IP address"; tone = "Bad"; }
            else if (names.Length == 0) { p = "No site name"; tone = "Bad"; }
            else {
                string wrong = names.FirstOrDefault(n => !IsHostName(n));
                if (wrong != null) { p = "\"" + wrong + "\" can't be a site name"; tone = "Bad"; }
            }
            if (p == null && l.Enabled) {
                foreach (string n in names) {
                    int at;
                    if (first.TryGetValue(n, out at)) { p = n + " is also on line " + at + " (that one is used)"; tone = "Warn"; break; }
                }
            }
            if (p == null && l.Enabled) {
                string why = Suspicious(l.Ip, names);
                if (why != null) { p = why; tone = "Odd"; }
            }
            if (l.Enabled && tone != "Bad") foreach (string n in names) if (!first.ContainsKey(n)) first[n] = l.Number;
            if (tone == "Bad") bad++;
            l.ProblemTone = tone;
            l.Problem = p;
        }
        return bad;
    }

    /// <summary>The site name in what someone typed or pasted: "https://www.example.com/page?x" gives "www.example.com".</summary>
    public static string SiteFrom(string s) {
        string t = (s ?? "").Trim().Trim('"', '\'', ',', ';');
        t = Regex.Replace(t, @"^[a-zA-Z][a-zA-Z0-9+.\-]*://", "");
        t = Regex.Replace(t, @"^[^@/]*@", "");
        int cut = t.IndexOfAny(new[] { '/', '?', '#', ':' });
        if (cut >= 0) t = t.Substring(0, cut);
        t = t.Trim('.').ToLowerInvariant();
        return IsHostName(t) ? t : null;
    }

    /// <summary>The hosts file a new Windows starts with.</summary>
    public static string WindowsOriginal(string newLine) {
        string[] l = {
            "# Copyright (c) 1993-2009 Microsoft Corp.",
            "#",
            "# This is a sample HOSTS file used by Microsoft TCP/IP for Windows.",
            "#",
            "# This file contains the mappings of IP addresses to host names. Each",
            "# entry should be kept on an individual line. The IP address should",
            "# be placed in the first column followed by the corresponding host name.",
            "# The IP address and the host name should be separated by at least one",
            "# space.",
            "#",
            "# Additionally, comments (such as these) may be inserted on individual",
            "# lines or following the machine name denoted by a '#' symbol.",
            "#",
            "# For example:",
            "#",
            "#      102.54.94.97     rhino.acme.com          # source server",
            "#       38.25.63.10     x.acme.com              # x client host",
            "",
            "# localhost name resolution is handled within DNS itself.",
            "#\t127.0.0.1       localhost",
            "#\t::1             localhost",
            ""
        };
        return string.Join(newLine, l);
    }
}
}
'@
}
#endregion CORE

#region HOSTS
# ---------------------------------------------------------------------------
#  The hosts file: reading, saving (with one permission prompt) and backups
# ---------------------------------------------------------------------------
# HOSTS_FILE_EDITOR_PATH points the app at another file (for trying it out safely).
$script:HostsPath = if ($env:HOSTS_FILE_EDITOR_PATH) { $env:HOSTS_FILE_EDITOR_PATH } else { Join-Path $env:SystemRoot 'System32\drivers\etc\hosts' }
$script:DefaultBackupDir = Join-Path $script:DataDir 'Backups'
$script:BackupDir = if ($script:Settings.BackupFolder) { $script:Settings.BackupFolder } else { $script:DefaultBackupDir }
$script:Lines = New-Object 'System.Collections.ObjectModel.ObservableCollection[HfeCore.HostLine]'
$script:DiskText = ''
$script:NewLine = "`r`n"
$script:DiskTime = [datetime]::MinValue
$script:RawMode = $false
$script:Job = $null

function Get-Normal([string]$Text) { return ($Text -replace "`r`n", "`n") }

function Read-HostsFile {
    <# Reads the hosts file into the list. #>
    $text = ''
    if (Test-Path -LiteralPath $script:HostsPath) {
        $text = [IO.File]::ReadAllText($script:HostsPath, [Text.Encoding]::Default)
        $script:DiskTime = (Get-Item -LiteralPath $script:HostsPath).LastWriteTimeUtc
    }
    $script:DiskText = $text
    $script:NewLine = if ($text -match "`r`n" -or -not $text) { "`r`n" } else { "`n" }
    Set-LinesFromText $text
    if ($script:RawMode) { $script:UI.TxtRaw.Text = $text }
}

function Set-LinesFromText([string]$Text) {
    $script:Lines.Clear()
    foreach ($l in [HfeCore.Hosts]::Parse($Text)) { $script:Lines.Add($l) }
    Update-Checks
}

function Get-CurrentText {
    if ($script:RawMode) { return $script:UI.TxtRaw.Text }
    return [HfeCore.Hosts]::Render($script:Lines, $script:NewLine)
}

function Update-Checks {
    [HfeCore.Hosts]::Number($script:Lines)
    [void][HfeCore.Hosts]::Check($script:Lines)
    foreach ($l in $script:Lines) { if ($l.IsEntry) { $l.ProblemBrush = if ($l.ProblemTone -eq 'Odd') { Get-Brush 'Warn' } elseif ($l.ProblemTone) { Get-Brush $l.ProblemTone } else { $null } } }
    if ($script:View) { $script:View.Refresh() }
    Update-State
}

function Update-State {
    <# The summary line, the window title and the Save and Undo buttons. #>
    $ui = $script:UI
    if (-not $ui) { return }
    $script:Dirty = (Get-Normal (Get-CurrentText)) -ne (Get-Normal $script:DiskText)
    $entries = @($script:Lines | Where-Object { $_.IsEntry })
    $on = @($entries | Where-Object { $_.Enabled }).Count
    $bad = @($entries | Where-Object { $_.ProblemTone -eq 'Bad' }).Count
    $warn = @($entries | Where-Object { $_.ProblemTone -eq 'Warn' }).Count
    $parts = @("$($entries.Count) entr$(if ($entries.Count -eq 1) { 'y' } else { 'ies' }), $on switched on")
    if ($bad) { $parts += "$bad Windows can't use" }
    if ($warn) { $parts += "$warn doing nothing (name used earlier)" }
    $odd = @($entries | Where-Object { $_.ProblemTone -eq 'Odd' }).Count
    if ($odd) { $parts += "$odd to look at (could be a harmful program's)" }
    $ui.TxtSummary.Text = ($parts -join '  ·  ')
    $ui.TxtSummary.Foreground = Get-Brush $(if ($bad) { 'Bad' } elseif ($warn -or $odd) { 'Warn' } else { 'Soft' })
    $ui.TxtSaved.Text = if ($script:Dirty) { 'Changes not saved yet' } else { 'Saved' }
    $ui.TxtSaved.Foreground = Get-Brush $(if ($script:Dirty) { 'Warn' } else { 'Good' })
    $ui.BtnSave.IsEnabled = $script:Dirty -and -not $script:Job
    $ui.BtnUndo.IsEnabled = $script:Dirty -and -not $script:Job
    $script:Window.Title = "$(if ($script:Dirty) { '* ' })$script:AppName v$script:AppVersion"
    $sel = @($ui.LstEntries.SelectedItems).Count
    $ui.BtnEdit.IsEnabled = $sel -eq 1
    $ui.BtnRemove.IsEnabled = $sel -gt 0
}

function Save-Backup {
    <# Keeps a copy of the hosts file as it is now. Returns its path, or $null when there's no file. #>
    if (-not (Test-Path -LiteralPath $script:HostsPath)) { return $null }
    $name = "hosts {0}.txt" -f (Get-Date).ToString('yyyy-MM-dd HH.mm.ss')
    try {
        New-Item -ItemType Directory -Path $script:BackupDir -Force -ErrorAction Stop | Out-Null
        $path = Join-Path $script:BackupDir $name
        Copy-Item -LiteralPath $script:HostsPath -Destination $path -Force -ErrorAction Stop
    } catch {
        # The chosen folder can't be reached (a NAS that's off, a USB stick that's out): kept on this PC instead, for now.
        Write-AppLog "Backup folder $script:BackupDir couldn't be used: $($_.Exception.Message)"
        New-Item -ItemType Directory -Path $script:DefaultBackupDir -Force | Out-Null
        $path = Join-Path $script:DefaultBackupDir $name
        Copy-Item -LiteralPath $script:HostsPath -Destination $path -Force
        [void](Show-AppMessage "The backups folder $script:BackupDir can't be reached, so this backup was kept on this PC instead:`n`n$script:DefaultBackupDir")
        return $path
    }
    # Only the newest 50 are kept.
    Get-ChildItem -LiteralPath $script:BackupDir -Filter 'hosts *.txt' | Sort-Object Name -Descending | Select-Object -Skip 50 |
        ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue }
    return $path
}

function Save-Hosts {
    $text = Get-CurrentText
    if ($script:RawMode) { Set-LinesFromText $text }
    $bad = @($script:Lines | Where-Object { $_.ProblemTone -eq 'Bad' }).Count
    if ($bad -and -not (Show-AppMessage "$bad entr$(if ($bad -eq 1) { 'y has a problem' } else { 'ies have problems' }) Windows can't use (marked in red). Windows skips those lines.`n`nSave anyway?" 'Save' 'Save' 'Cancel')) { return }
    # Someone else changed the file since it was read?
    if ((Test-Path -LiteralPath $script:HostsPath) -and (Get-Item -LiteralPath $script:HostsPath).LastWriteTimeUtc -ne $script:DiskTime) {
        if (-not (Show-AppMessage 'The hosts file has been changed by something else since it was opened here. Save over it with what you have here?' 'Save' 'Save over it' 'Cancel')) { return }
    }
    $backup = Save-Backup
    $bytes = (New-Object Text.UTF8Encoding $false).GetBytes($text)
    # Straight in when the file can be written (as administrator); otherwise Windows asks for permission.
    try {
        [IO.File]::WriteAllBytes($script:HostsPath, $bytes)
        Complete-Save ([pscustomobject]@{ Ok = $true; Text = ''; Flushed = (Clear-DnsCacheHere) }) $backup
        return
    } catch [UnauthorizedAccessException] { Write-Verbose 'needs administrator rights' }
      catch [IO.IOException] { Write-Verbose "in use: $($_.Exception.Message)" }
    Start-ElevatedSave $bytes $backup
}

function Clear-DnsCacheHere {
    try { $null = & ipconfig.exe /flushdns 2>&1; return ($LASTEXITCODE -eq 0) } catch { Write-AppLog "Couldn't clear the DNS cache: $($_.Exception.Message)"; return $false }
}

function Start-ElevatedSave([byte[]]$Bytes, [string]$Backup) {
    $id = [Guid]::NewGuid().ToString('N').Substring(0, 8)
    $dir = Join-Path ([IO.Path]::GetTempPath()) "HostsFileEditor-$id"
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $newFile = Join-Path $dir 'hosts.new'
    $resultFile = Join-Path $dir 'result.json'
    [IO.File]::WriteAllBytes($newFile, $Bytes)
    $q = { param($s) $s.Replace("'", "''") }
    # Writing into the existing file keeps its permissions; then the DNS cache is cleared.
    $worker = @"
`$r = [ordered]@{ Ok = `$false; Text = ''; Flushed = `$false }
try {
    `$dest = '$(& $q $script:HostsPath)'
    if (Test-Path -LiteralPath `$dest) { `$f = Get-Item -LiteralPath `$dest -Force; if (`$f.IsReadOnly) { `$f.IsReadOnly = `$false } }
    [IO.File]::WriteAllBytes(`$dest, [IO.File]::ReadAllBytes('$(& $q $newFile)'))
    `$r.Ok = `$true
} catch { `$r.Text = `$_.Exception.Message }
try { `$null = & ipconfig.exe /flushdns 2>&1; `$r.Flushed = (`$LASTEXITCODE -eq 0) } catch { `$r.Flushed = `$false }
[pscustomobject]`$r | ConvertTo-Json | Set-Content -LiteralPath '$(& $q $resultFile)' -Encoding UTF8
"@
    $workerFile = Join-Path $dir 'worker.ps1'
    Set-Content -LiteralPath $workerFile -Value $worker -Encoding UTF8
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    try {
        $proc = Start-Process -FilePath $ps -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', "`"$workerFile`"" -Verb RunAs -WindowStyle Hidden -PassThru
    } catch {
        Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
        Set-Status 'Not saved: Windows'' permission was not given. Your changes are still here.' 'Warn'
        return
    }
    $script:Job = @{ Proc = $proc; Dir = $dir; Result = $resultFile; Backup = $Backup }
    Set-Busy $true
    $script:JobTimer.Start()
}

function Update-Job {
    $j = $script:Job
    if (-not $j -or -not $j.Proc.HasExited) { return }
    $script:JobTimer.Stop()
    $script:Job = $null
    Set-Busy $false
    $r = $null
    if (Test-Path -LiteralPath $j.Result) { try { $r = Get-Content -LiteralPath $j.Result -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $r = $null } }
    Remove-Item -LiteralPath $j.Dir -Recurse -Force -ErrorAction SilentlyContinue
    if (-not $r) { $r = [pscustomobject]@{ Ok = $false; Text = 'The save stopped before it finished.'; Flushed = $false } }
    Invoke-Safely { Complete-Save $r $j.Backup }
}

function Set-Busy([bool]$On) {
    $ui = $script:UI
    $ui.Progress.Visibility = if ($On) { 'Visible' } else { 'Hidden' }
    $ui.Progress.IsIndeterminate = $On
    if ($On) { Set-Status 'Saving: Windows asks for permission to change the hosts file...' }
    Update-State
}

function Complete-Save($Result, [string]$Backup) {
    if (-not $Result.Ok) {
        Write-AppLog "Save failed: $($Result.Text)"
        [void](Show-AppMessage "The hosts file wasn't saved:`n`n$($Result.Text)`n`nYour changes are still here. If a security program is guarding the hosts file, it may have to allow the change.")
        Set-Status 'Not saved. Your changes are still here.' 'Bad'
        return
    }
    $wanted = Get-Normal (Get-CurrentText)
    Read-HostsFile
    Update-Checks
    $now = Get-Normal $script:DiskText
    Write-AppLog "Saved the hosts file ($(@($script:Lines | Where-Object { $_.IsEntry }).Count) entries); backup $Backup"
    if ($now -ne $wanted) {
        [void](Show-AppMessage 'The hosts file was saved, but it now holds something different from what was saved: a security program may have changed it back. What it holds now is shown.')
        Set-Status 'Saved, but the file was changed again straight afterwards.' 'Warn'
        return
    }
    Set-Status ("Saved." + $(if ($Result.Flushed) { ' The DNS cache was cleared, so the change is used now.' } else { ' Windows uses it for new look-ups (the DNS cache couldn''t be cleared).' }) + ' The file as it was is on the Backups tab.') 'Good'
}

function Undo-Changes {
    if ($script:Dirty -and -not (Show-AppMessage 'Throw away the changes that aren''t saved, and go back to the hosts file as it is?' 'Undo changes' 'Undo changes' 'Keep them')) { return }
    Read-HostsFile
    Set-Status 'Back to the hosts file as it is.'
}
#endregion HOSTS

#region EDITING
# ---------------------------------------------------------------------------
#  Adding, changing, removing and blocking
# ---------------------------------------------------------------------------
function Show-EntryEditor {
    <# Adds an entry ($Entry = $null) or changes one. #>
    param([HfeCore.HostLine]$Entry)
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="Height" Width="560" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock x:Name="EdHead" Style="{StaticResource Head}" FontSize="17"/>
    <TextBlock Text="Site names (one or more, with spaces between)" Style="{StaticResource Label}"/>
    <TextBox x:Name="EdNames" Height="34" FontFamily="Consolas"/>
    <TextBlock Text="Send them to this IP address" Style="{StaticResource Label}"/>
    <DockPanel>
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" Margin="8,0,0,0">
        <Button x:Name="EdBlock" Content="Block (0.0.0.0)" Style="{StaticResource Small}" ToolTip="Nowhere: the site can't load"/>
        <Button x:Name="EdLocal" Content="This PC (127.0.0.1)" Style="{StaticResource Small}" Margin="0"/>
      </StackPanel>
      <TextBox x:Name="EdIp" Height="34" FontFamily="Consolas"/>
    </DockPanel>
    <TextBlock Text="Note (optional)" Style="{StaticResource Label}"/>
    <TextBox x:Name="EdComment" Height="34"/>
    <CheckBox x:Name="EdOn" Content="Switched on" Margin="0,14,0,0"/>
    <TextBlock x:Name="EdErr" Foreground="{Bad}" TextWrapping="Wrap" Margin="0,10,0,0"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,14,0,0">
      <Button x:Name="EdOk" Style="{StaticResource Accent}" MinWidth="96" IsDefault="True"/>
      <Button x:Name="EdCancel" Content="Cancel" MinWidth="84" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@.Replace('STYLES', $script:Styles)
    $w = New-XamlWindow $x $script:Window
    $w.Title = if ($Entry) { 'Edit entry' } else { 'Add entry' }
    $names = $w.FindName('EdNames'); $ip = $w.FindName('EdIp'); $note = $w.FindName('EdComment'); $on = $w.FindName('EdOn'); $err = $w.FindName('EdErr')
    $w.FindName('EdHead').Text = $w.Title
    $w.FindName('EdOk').Content = if ($Entry) { 'Save' } else { 'Add' }
    if ($Entry) { $names.Text = $Entry.Names; $ip.Text = $Entry.Ip; $note.Text = $Entry.Comment; $on.IsChecked = $Entry.Enabled }
    else { $ip.Text = '0.0.0.0'; $on.IsChecked = $true }
    $w.FindName('EdBlock').Add_Click({ $ip.Text = '0.0.0.0' })
    $w.FindName('EdLocal').Add_Click({ $ip.Text = '127.0.0.1' })
    $script:EdDone = $false
    $w.FindName('EdOk').Add_Click({
        $list = @($names.Text -split '[\s,;]+' | Where-Object { $_ } | ForEach-Object { $s = [HfeCore.Hosts]::SiteFrom($_); if ($s) { $s } else { $_ } })
        if (-not $list.Count) { $err.Text = 'Type at least one site name.'; return }
        $wrong = @($list | Where-Object { -not [HfeCore.Hosts]::IsHostName($_) })
        if ($wrong.Count) { $err.Text = """$($wrong[0])"" can't be a site name: use letters, digits, hyphens and dots."; return }
        if (-not [HfeCore.Hosts]::IsIp($ip.Text.Trim())) { $err.Text = 'That isn''t an IP address (such as 192.168.1.20, or 0.0.0.0 to block).'; return }
        $script:EdNames = $list -join ' '; $script:EdDone = $true; $w.Close()
    })
    $w.FindName('EdCancel').Add_Click({ $w.Close() })
    $w.Add_ContentRendered({ $names.Focus() | Out-Null })
    [void]$w.ShowDialog()
    if (-not $script:EdDone) { return }
    if ($Entry) {
        $Entry.Names = $script:EdNames; $Entry.Ip = $ip.Text; $Entry.Comment = $note.Text; $Entry.Enabled = [bool]$on.IsChecked
        Set-Status 'Entry changed. Press Save to use it.'
    } else {
        $new = [HfeCore.HostLine]::NewEntry($ip.Text, $script:EdNames, $note.Text, [bool]$on.IsChecked)
        Add-Entries @($new)
        $script:UI.LstEntries.SelectedItem = $new
        $script:UI.LstEntries.ScrollIntoView($new)
        Set-Status 'Entry added. Press Save to use it.'
    }
    Update-Checks
}

function Add-Entries($New) {
    <# New entries go at the end of the file (before any blank lines there). #>
    $at = $script:Lines.Count
    while ($at -gt 0 -and -not $script:Lines[$at - 1].IsEntry -and -not ($script:Lines[$at - 1].Raw).Trim()) { $at-- }
    foreach ($e in @($New)) { $script:Lines.Insert($at, $e); $at++ }
    # Keep the file ending with a new line.
    if (-not $script:Lines.Count -or $script:Lines[$script:Lines.Count - 1].IsEntry -or ($script:Lines[$script:Lines.Count - 1].Raw).Trim()) {
        $script:Lines.Add((New-Object HfeCore.HostLine -Property @{ Raw = '' }))
    }
}

function Remove-Entries {
    $sel = @($script:UI.LstEntries.SelectedItems)
    if (-not $sel.Count) { return }
    $question = 'Remove ' + $(if ($sel.Count -eq 1) { "the entry for $($sel[0].Names)" } else { "these $($sel.Count) entries" }) +
        '? (Nothing changes in Windows until you press Save. To keep an entry for later, untick it instead.)'
    if (-not (Show-AppMessage $question 'Remove' 'Remove' 'Cancel')) { return }
    foreach ($e in $sel) { [void]$script:Lines.Remove($e) }
    Update-Checks
    Set-Status "$($sel.Count) removed. Press Save to use the change."
}

function Show-BlockSites {
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="560" Height="520" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="22,18,22,16">
    <TextBlock DockPanel.Dock="Top" Text="Block sites" Style="{StaticResource Head}" FontSize="17"/>
    <TextBlock DockPanel.Dock="Top" Foreground="{Soft}" TextWrapping="Wrap" Margin="0,6,0,10" Text="Type or paste the sites, one to a line (whole web addresses are fine). Each is sent to 0.0.0.0, so it can't load on this PC."/>
    <StackPanel DockPanel.Dock="Bottom">
      <CheckBox x:Name="BkWww" Content="Block the www. version of each site too (or the one without www.)" IsChecked="True"/>
      <TextBlock Text="Note on these entries" Style="{StaticResource Label}"/>
      <TextBox x:Name="BkNote" Height="34"/>
      <TextBlock x:Name="BkFound" Foreground="{Soft}" Margin="0,10,0,0"/>
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,12,0,0">
        <Button x:Name="BkGo" Content="Block" Style="{StaticResource Accent}" MinWidth="96" IsEnabled="False"/>
        <Button x:Name="BkCancel" Content="Cancel" MinWidth="84" Margin="0" IsCancel="True"/>
      </StackPanel>
    </StackPanel>
    <TextBox x:Name="BkText" AcceptsReturn="True" VerticalContentAlignment="Top" Padding="8,6" FontFamily="Consolas"
             VerticalScrollBarVisibility="Auto" TextWrapping="NoWrap"/>
  </DockPanel>
</Window>
'@.Replace('STYLES', $script:Styles)
    $w = New-XamlWindow $x $script:Window
    $w.Title = 'Block sites'
    $box = $w.FindName('BkText'); $www = $w.FindName('BkWww'); $found = $w.FindName('BkFound'); $go = $w.FindName('BkGo'); $note = $w.FindName('BkNote')
    $note.Text = 'Blocked'
    $script:BkSites = @()
    $count = {
        $sites = New-Object Collections.Generic.List[string]
        foreach ($t in ($box.Text -split '[\s,;]+')) {
            $s = [HfeCore.Hosts]::SiteFrom($t)
            if (-not $s -or -not $s.Contains('.')) { continue }   # a site has a dot in it (so ordinary words are skipped)
            if (-not $sites.Contains($s)) { $sites.Add($s) }
            if ($www.IsChecked) {
                # The other version too: www.site for site, and site for www.site.
                $v = if ($s.StartsWith('www.')) { $s.Substring(4) } else { "www.$s" }
                if ($v.Contains('.') -and -not $sites.Contains($v)) { $sites.Add($v) }
            }
        }
        $script:BkSites = @($sites)
        $found.Text = if ($sites.Count) { "$($sites.Count) site name$(if ($sites.Count -ne 1) { 's' }) to block" } else { 'No site names found yet.' }
        $go.IsEnabled = $sites.Count -gt 0
    }
    $box.Add_TextChanged($count); $www.Add_Click($count)
    & $count
    $script:BkGo = $false
    $go.Add_Click({ $script:BkGo = $true; $w.Close() })
    $w.FindName('BkCancel').Add_Click({ $w.Close() })
    $w.Add_ContentRendered({ $box.Focus() | Out-Null })
    [void]$w.ShowDialog()
    if (-not $script:BkGo) { return }
    # Names already blocked (switched on and sent to 0.0.0.0 or 127.0.0.1) aren't added again; a switched-off one is switched back on.
    $have = @{}
    foreach ($l in $script:Lines) { if ($l.IsEntry -and $l.Ip -in '0.0.0.0', '127.0.0.1', '::', '::1') { foreach ($n in $l.NameList) { if (-not $have.ContainsKey($n.ToLowerInvariant())) { $have[$n.ToLowerInvariant()] = $l } } } }
    $new = @(); $again = 0; $already = 0
    foreach ($s in $script:BkSites) {
        $e = $have[$s]
        if ($e) { if (-not $e.Enabled) { $e.Enabled = $true; $again++ } else { $already++ }; continue }
        $new += [HfeCore.HostLine]::NewEntry('0.0.0.0', $s, $note.Text, $true)
    }
    if ($new.Count) { Add-Entries $new; $script:UI.LstEntries.ScrollIntoView($new[-1]) }
    Update-Checks
    $parts = @("$($new.Count) site name$(if ($new.Count -ne 1) { 's' }) added")
    if ($again) { $parts += "$again switched back on" }
    if ($already) { $parts += "$already already blocked" }
    Set-Status (($parts -join ', ') + '. Press Save to use them.') 'Good'
}
#endregion EDITING

#region CHECKING
# ---------------------------------------------------------------------------
#  Check entries: is each device on the network still there, and does each
#  site still live at the address given? (In the background; the window stays usable.)
# ---------------------------------------------------------------------------
# Sites whose entries are usually put there by a program (blocks for licence checks, names for a program's own use).
$script:KnownSoftware = [ordered]@{
    'docker.internal' = 'Docker'; 'docker.com' = 'Docker'; 'adobe.com' = 'Adobe'; 'adobe.io' = 'Adobe'; 'adobelogin.com' = 'Adobe'; 'vmware.com' = 'VMware'
    'autodesk.com' = 'Autodesk'; 'jetbrains.com' = 'JetBrains'; 'corel.com' = 'Corel'; 'sketchup.com' = 'SketchUp'; 'nero.com' = 'Nero'
    'techsmith.com' = 'TechSmith'; 'macromedia.com' = 'Adobe'; 'spotify.com' = 'Spotify'; 'steampowered.com' = 'Steam'; 'ea.com' = 'EA'
    'ubisoft.com' = 'Ubisoft'; 'parallels.com' = 'Parallels'; 'virtualbox.org' = 'VirtualBox'
    'internetdownloadmanager.com' = 'Internet Download Manager'; 'tonec.com' = 'Internet Download Manager'; 'avid.com' = 'Avid'; 'native-instruments.com' = 'Native Instruments'
    'cyberlink.com' = 'CyberLink'; 'wondershare.com' = 'Wondershare'; 'teamviewer.com' = 'TeamViewer'; 'anydesk.com' = 'AnyDesk'; 'kubernetes' = 'Docker'
}

function Get-InstalledSoftware {
    <# Names and makers of installed programs, from Windows' list of programs (Apps > Installed apps). #>
    $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    $list = New-Object Collections.Generic.List[string]
    foreach ($k in $keys) {
        foreach ($p in @(Get-ItemProperty -Path $k -ErrorAction SilentlyContinue)) {
            if ($p.DisplayName) { $list.Add(("$($p.DisplayName) $($p.Publisher)").ToLowerInvariant()) }
        }
    }
    return , $list
}

function Get-EntryOwner {
    <# The program an entry is for, from a note above it ("# Added by Docker Desktop"), its own note, or a known site. #>
    param([HfeCore.HostLine]$Line, [string]$Section)
    foreach ($text in $Section, $Line.Comment) {
        if ($text -and $text -match '(?i)(?:added|made|written|created) by\s+(.+?)\s*$') { return $Matches[1].Trim(' ', '.', '#') }
    }
    foreach ($n in $Line.NameList) {
        foreach ($k in $script:KnownSoftware.Keys) { if ($n -eq $k -or $n.EndsWith(".$k") -or ($k -notmatch '\.' -and $n -match "(^|\.)$k(\.|$)")) { return $script:KnownSoftware[$k] } }
    }
    return $null
}

function Test-Installed([string]$Owner, $Installed) {
    <# Is a program with this name installed? Matched on its first real word ("Docker Desktop" -> docker). #>
    $word = @($Owner.ToLowerInvariant() -split '[^a-z0-9]+' | Where-Object { $_.Length -ge 2 -and $_ -notin 'the', 'inc', 'ltd', 'corp', 'software', 'desktop' })[0]
    if (-not $word) { return $true }   # can't tell: don't claim it's gone
    foreach ($s in $Installed) { if ($s -match "\b$([regex]::Escape($word))\b") { return $true } }
    return $false
}

function Get-SoftwareChecks {
    <# For each switched-on entry that belongs to a program: whether that program is still installed. #>
    $installed = Get-InstalledSoftware
    $result = @{}
    $section = $null
    foreach ($l in $script:Lines) {
        if (-not $l.IsEntry) {
            $raw = "$($l.Raw)".Trim()
            if (-not $raw -or $raw -match '(?i)^#\s*end( of)?( section)?') { $section = $null }
            elseif ($raw -match '(?i)(added|made|written|created) by\s') { $section = $raw.TrimStart('#').Trim() }
            continue
        }
        if (-not $l.Enabled -or $l.ProblemTone -eq 'Bad') { continue }
        $owner = Get-EntryOwner $l $section
        if (-not $owner) { continue }
        $result[$l] = [pscustomobject]@{ Owner = $owner; Installed = (Test-Installed $owner $installed) }
    }
    return $result
}

function Set-SoftwareCheck([HfeCore.HostLine]$Line, $Soft) {
    if ($Soft.Installed) { $Line.CheckText = "For $($Soft.Owner) (installed)"; $Line.CheckBrush = Get-Brush 'Good' }
    else { $Line.CheckText = "For $($Soft.Owner), which isn't installed: still needed?"; $Line.CheckBrush = Get-Brush 'Warn' }
}

function Start-EntryCheck {
    if ($script:CheckJob) { return }
    foreach ($l in $script:Lines) { if ($l.IsEntry) { $l.CheckText = ''; $l.CheckBrush = $null } }
    # Programs first (quick): entries for a program that's gone are marked whatever the network says.
    $script:SoftChecks = Get-SoftwareChecks
    foreach ($l in @($script:SoftChecks.Keys)) { Set-SoftwareCheck $l $script:SoftChecks[$l] }
    $todo = @($script:Lines | Where-Object { $_.IsEntry -and $_.Enabled -and $_.ProblemTone -ne 'Bad' -and -not [HfeCore.Hosts]::IsBlock($_.Ip) -and -not $script:SoftChecks.ContainsKey($_) })
    if (-not $todo.Count) { Complete-EntryCheck @() @(); return }
    foreach ($l in $todo) { $l.CheckText = 'checking...'; $l.CheckBrush = Get-Brush 'Soft' }
    $items = @($todo | ForEach-Object { [pscustomobject]@{ Ip = $_.Ip; Name = $_.NameList[0]; Local = [HfeCore.Hosts]::IsLocal($_.Ip) } })
    # The check runs in the background and hands each result over as it goes, for the progress bar.
    $sync = [hashtable]::Synchronized(@{ Current = ''; Results = [Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList)) })
    $ps = [PowerShell]::Create()
    [void]$ps.AddScript({
        param($Items, $Sync)
        foreach ($it in $Items) {
            $Sync.Current = $it.Name
            $r = if ($it.Local) {
                $ok = $false
                try { $ping = New-Object Net.NetworkInformation.Ping; foreach ($try in 1..2) { if ($ping.Send($it.Ip, 900).Status -eq 'Success') { $ok = $true; break } } } catch { $ok = $false }
                [pscustomobject]@{ Ip = $it.Ip; Kind = 'Local'; Ok = $ok; Real = '' }
            } else {
                # What the internet's DNS says, without this PC's hosts file.
                $real = @()
                try { $real = @(Resolve-DnsName -Name $it.Name -Type $(if ($it.Ip.Contains('.')) { 'A' } else { 'AAAA' }) -DnsOnly -NoHostsFile -QuickTimeout -ErrorAction Stop | Where-Object { $_.IPAddress } | ForEach-Object { $_.IPAddress }) } catch { $real = @() }
                [pscustomobject]@{ Ip = $it.Ip; Kind = 'Internet'; Ok = ($real -contains $it.Ip); Real = ($real | Select-Object -First 2) -join ', ' }
            }
            [void]$Sync.Results.Add($r)
        }
    }).AddArgument($items).AddArgument($sync)
    $script:CheckJob = @{ PS = $ps; Async = $ps.BeginInvoke(); Lines = $todo; Sync = $sync; Shown = 0 }
    $ui = $script:UI
    $ui.BtnCheck.IsEnabled = $false
    $ui.CheckBar.Maximum = $todo.Count; $ui.CheckBar.Value = 0
    $ui.CheckLabel.Text = "Checking $($todo.Count) entr$(if ($todo.Count -eq 1) { 'y' } else { 'ies' })..."
    $ui.CheckPanel.Visibility = 'Visible'
    Set-Status 'Checking: results appear beside each entry as they come in.'
    $script:CheckTimer.Start()
}

function Update-EntryCheck {
    <# Puts in the results that have come in, moves the progress bar on, and finishes when all are done. #>
    $j = $script:CheckJob
    if (-not $j) { return }
    $ui = $script:UI
    $got = $j.Sync.Results.Count
    while ($j.Shown -lt $got) { Set-NetCheck $j.Lines[$j.Shown] $j.Sync.Results[$j.Shown]; $j.Shown++ }
    $ui.CheckBar.Value = $got
    if ($got -lt $j.Lines.Count) { $ui.CheckLabel.Text = "Checking $($got + 1) of $($j.Lines.Count): $($j.Sync.Current)" }
    if (-not $j.Async.IsCompleted) { return }
    $script:CheckTimer.Stop()
    $script:CheckJob = $null
    $ui.BtnCheck.IsEnabled = $true
    $ui.CheckPanel.Visibility = 'Collapsed'
    try { [void]$j.PS.EndInvoke($j.Async) } catch { if (-not $j.Stopped) { Write-AppLog "Check entries: $($_.Exception.Message)" } } finally { $j.PS.Dispose() }
    Complete-EntryCheck $j.Lines @($j.Sync.Results) ([bool]$j.Stopped)
}

function Stop-EntryCheck {
    $j = $script:CheckJob
    if (-not $j) { return }
    $j.Stopped = $true
    $script:UI.CheckLabel.Text = 'Stopping...'
    try { [void]$j.PS.BeginStop($null, $null) } catch { Write-Verbose 'already stopped' }
}

function Set-NetCheck([HfeCore.HostLine]$Line, $Result) {
    if ($Result.Kind -eq 'Local') {
        if ($Result.Ok) { $Line.CheckText = 'Answers on the network'; $Line.CheckBrush = Get-Brush 'Good' }
        else { $Line.CheckText = 'No answer: switched off, or no longer there?'; $Line.CheckBrush = Get-Brush 'Warn' }
    } elseif (-not $Result.Real) {
        $Line.CheckText = 'Not known on the internet (fine for your own names)'; $Line.CheckBrush = Get-Brush 'Soft'
    } elseif ($Result.Ok) {
        $Line.CheckText = 'Same as the internet: not needed?'; $Line.CheckBrush = Get-Brush 'Soft'
    } else {
        $Line.CheckText = "The internet says $($Result.Real)"; $Line.CheckBrush = Get-Brush 'Warn'
    }
}

function Complete-EntryCheck($Lines, $Results, [bool]$Stopped) {
    $gone = 0; $moved = 0
    $Lines = @($Lines); $Results = @($Results)
    for ($i = 0; $i -lt $Lines.Count; $i++) {
        $l = $Lines[$i]
        if ($i -ge $Results.Count) { $l.CheckText = ''; continue }   # not reached before Stop
        $r = $Results[$i]
        Set-NetCheck $l $r
        if ($r.Kind -eq 'Local' -and -not $r.Ok) { $gone++ }
        elseif ($r.Kind -ne 'Local' -and $r.Real -and -not $r.Ok) { $moved++ }
    }
    $parts = @()
    $noSoft = @($script:SoftChecks.Values | Where-Object { -not $_.Installed }).Count
    if ($noSoft) { $parts += "$noSoft entr$(if ($noSoft -eq 1) { 'y is' } else { 'ies are' }) for programs that aren't installed" }
    if ($gone) { $parts += "$gone device$(if ($gone -ne 1) { 's' }) didn't answer" }
    if ($moved) { $parts += "$moved site$(if ($moved -ne 1) { 's' }) sent somewhere other than the internet's address" }
    $head = if ($Stopped) { "Stopped after $($Results.Count) of $($Lines.Count)" } else { 'Checked' }
    Set-Status $(if ($parts.Count) { "$($head): " + ($parts -join ', ') + '. Remove or untick any that shouldn''t be there.' } else { "$($head): nothing looks out of date." }) $(if ($parts.Count) { 'Warn' } else { 'Good' })
}
#endregion CHECKING

#region BACKUPS
function Show-Backups {
    $ui = $script:UI
    $items = @()
    if (Test-Path -LiteralPath $script:BackupDir) {
        foreach ($f in (Get-ChildItem -LiteralPath $script:BackupDir -Filter 'hosts *.txt' | Sort-Object Name -Descending)) {
            $when = $f.LastWriteTime
            if ($f.BaseName -match '^hosts (\d{4}-\d{2}-\d{2}) (\d{2})\.(\d{2})\.(\d{2})$') { $when = [datetime]::ParseExact("$($Matches[1]) $($Matches[2]):$($Matches[3]):$($Matches[4])", 'yyyy-MM-dd HH:mm:ss', $null) }
            $text = try { [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::Default) } catch { '' }
            $n = @([HfeCore.Hosts]::Parse($text) | Where-Object { $_.IsEntry }).Count
            $items += [pscustomobject]@{ Name = $when.ToString('dddd d MMMM yyyy, HH:mm'); Info = "$n entr$(if ($n -eq 1) { 'y' } else { 'ies' })  ·  as it was before saving"; Path = $f.FullName; Text = $text }
        }
    }
    $ui.TxtBackupDir.Text = $script:BackupDir
    $ui.TxtBackupDir.ToolTip = $script:BackupDir
    $ui.TxtNoBackups.Text = if (Test-Path -LiteralPath $script:BackupDir) { 'No backups yet. One is kept each time you save.' } else { "No backups here yet. One is kept in this folder each time you save.$(if ($script:Settings.BackupFolder) { ' (If it''s on a NAS or USB stick, check it''s switched on or plugged in.)' })" }
    $ui.LstBackups.ItemsSource = $items
    $ui.TxtNoBackups.Visibility = if ($items.Count) { 'Collapsed' } else { 'Visible' }
    if ($items.Count) { $ui.LstBackups.SelectedIndex = 0 } else { Show-Backup $null }
}

function Show-Backup($Item) {
    $ui = $script:UI
    $ui.TxtBackup.Text = if ($Item) { $Item.Text } else { '' }
    $ui.BtnUseBackup.IsEnabled = [bool]$Item
    $ui.BtnDeleteBackup.IsEnabled = [bool]$Item
}

function Use-Text([string]$Text, [string]$What) {
    <# Puts a backup (or Windows' original) in the editor; it's used when saved. #>
    if ($script:RawMode) { $script:UI.TxtRaw.Text = $Text } else { Set-LinesFromText $Text }
    $script:UI.TabEntries.IsChecked = $true
    Update-Checks
    Set-Status "$What is in the editor now. Press Save to make it the hosts file, or Undo changes." 'Good'
}

function Remove-BackupFile {
    $b = $script:UI.LstBackups.SelectedItem
    if (-not $b) { return }
    if (-not (Show-AppMessage "Delete the backup from $($b.Name)? It goes to the Recycle Bin." 'Delete backup' 'Delete' 'Cancel')) { return }
    [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($b.Path, 'OnlyErrorDialogs', 'SendToRecycleBin')
    Show-Backups
    Set-Status 'Backup sent to the Recycle Bin.'
}
function Set-BackupFolder {
    <# Chooses where backups are kept, and offers to move the ones already kept there. #>
    $dlg = New-Object HomeTools.FolderDialog
    $dlg.Description = 'Choose where to keep backups of the hosts file. Somewhere that survives a fresh Windows is best: another drive, a NAS or a USB stick.'
    $dlg.ShowNewFolderButton = $true
    if (Test-Path -LiteralPath $script:BackupDir) { $dlg.SelectedPath = $script:BackupDir }
    if ($dlg.ShowDialog() -ne 'OK') { return }
    $new = $dlg.SelectedPath
    if ($new -eq $script:BackupDir) { return }
    $old = @()
    if (Test-Path -LiteralPath $script:BackupDir) { $old = @(Get-ChildItem -LiteralPath $script:BackupDir -Filter 'hosts *.txt' -ErrorAction SilentlyContinue) }
    $moved = 0
    if ($old.Count -and (Show-AppMessage "Move the $($old.Count) backup$(if ($old.Count -ne 1) { 's' }) already kept to the new folder?`n`n$new" 'Backups folder' 'Move them' 'Leave them')) {
        foreach ($f in $old) {
            try { Move-Item -LiteralPath $f.FullName -Destination (Join-Path $new $f.Name) -Force -ErrorAction Stop; $moved++ }
            catch { Write-AppLog "Couldn't move $($f.Name): $($_.Exception.Message)" }
        }
    }
    $script:BackupDir = $new
    $script:Settings.BackupFolder = if ($new -eq $script:DefaultBackupDir) { '' } else { $new }
    Save-AppSetting
    Write-AppLog "Backups folder is now $new ($moved moved)"
    Show-Backups
    Set-Status ("Backups are kept in $new from now on." + $(if ($moved) { " $moved moved there." } else { '' })) 'Good'
}
#endregion BACKUPS

# ---------------------------------------------------------------------------
#  Main window
# ---------------------------------------------------------------------------
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1180" Height="760" MinWidth="880" MinHeight="540" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="14" Background="{Page}" Foreground="{Ink}">
  <Window.Resources>
STYLES
    <Style x:Key="Tab" TargetType="RadioButton">
      <Setter Property="Foreground" Value="{Soft}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Margin" Value="0,0,24,0"/><Setter Property="FontSize" Value="15"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <StackPanel Background="Transparent">
          <ContentPresenter Margin="2,0,2,8"/>
          <Border x:Name="U" Height="3" CornerRadius="2" Background="Transparent"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="{Ink}"/></Trigger>
          <Trigger Property="IsChecked" Value="True"><Setter Property="Foreground" Value="{Ink}"/><Setter Property="FontWeight" Value="SemiBold"/><Setter TargetName="U" Property="Background" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
  </Window.Resources>
  <DockPanel x:Name="Root">
    <Border DockPanel.Dock="Top" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,0,0,1" Padding="18,12,18,0">
      <DockPanel>
        <DockPanel DockPanel.Dock="Top" Margin="0,0,0,12">
          <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
            <TextBlock x:Name="TxtSaved" VerticalAlignment="Center" FontWeight="SemiBold" Margin="0,0,14,0"/>
            <Button x:Name="BtnUndo" Content="Undo changes"/>
            <Button x:Name="BtnSave" Style="{StaticResource Accent}" Margin="0" ToolTip="Windows asks for permission, a backup is kept, and the DNS cache is cleared">
              <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE74E;" FontFamily="Segoe MDL2 Assets" VerticalAlignment="Center" Margin="0,0,8,0"/><TextBlock Text="Save"/></StackPanel>
            </Button>
          </StackPanel>
          <StackPanel Orientation="Horizontal">
            <Image x:Name="ImgLogo" Width="34" Height="34" Margin="0,0,12,0" RenderOptions.BitmapScalingMode="HighQuality"/>
            <StackPanel VerticalAlignment="Center">
              <TextBlock Text="Hosts File Editor" FontSize="20" FontWeight="SemiBold"/>
              <TextBlock x:Name="TxtPath" Foreground="{Soft}" FontSize="12" TextTrimming="CharacterEllipsis"/>
            </StackPanel>
          </StackPanel>
        </DockPanel>
        <StackPanel Orientation="Horizontal">
          <RadioButton x:Name="TabEntries" Style="{StaticResource Tab}" GroupName="T" Content="Entries" IsChecked="True"/>
          <RadioButton x:Name="TabText" Style="{StaticResource Tab}" GroupName="T" Content="As text"/>
          <RadioButton x:Name="TabBackups" Style="{StaticResource Tab}" GroupName="T" Content="Backups"/>
        </StackPanel>
      </DockPanel>
    </Border>
    <Border DockPanel.Dock="Bottom" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="18,10">
      <DockPanel VerticalAlignment="Center">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnLook" Style="{StaticResource Small}"/>
          <Button x:Name="BtnHelp" Content="Help" Style="{StaticResource Small}"/>
          <Button x:Name="BtnAbout" Content="About" Style="{StaticResource Small}" Margin="0"/>
        </StackPanel>
        <TextBlock x:Name="TxtStatus" VerticalAlignment="Center" TextWrapping="Wrap" Foreground="{Soft}" Margin="0,0,16,0"/>
      </DockPanel>
    </Border>
    <ProgressBar x:Name="Progress" DockPanel.Dock="Bottom" Height="3" Foreground="{Accent}" Background="{Line}" BorderThickness="0" Visibility="Hidden"/>
    <Grid Margin="16,14,16,14">
      <!-- Entries -->
      <DockPanel x:Name="PageEntries">
        <DockPanel DockPanel.Dock="Top" Margin="0,0,0,10">
          <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
            <Button x:Name="BtnAdd" Content="Add entry" Style="{StaticResource Small}"/>
            <Button x:Name="BtnBlock" Content="Block sites..." Style="{StaticResource Small}"/>
            <Button x:Name="BtnEdit" Content="Edit" Style="{StaticResource Small}"/>
            <Button x:Name="BtnRemove" Content="Remove" Style="{StaticResource Small}"/>
            <Button x:Name="BtnCheck" Content="Check entries" Style="{StaticResource Small}" ToolTip="Ping the devices on your network and ask the internet for each site's real address"/>
            <Button x:Name="BtnReload" Content="Read again" Style="{StaticResource Small}" Margin="0" ToolTip="Read the hosts file again (after something else changed it)"/>
          </StackPanel>
          <StackPanel Orientation="Horizontal" HorizontalAlignment="Left" VerticalAlignment="Center">
            <Grid Width="260">
              <TextBox x:Name="TxtFind" Height="32" ToolTip="Show only entries with these words (site, address or note)"/>
              <StackPanel x:Name="TxtFindHint" Orientation="Horizontal" Margin="11,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False">
                <TextBlock Text="&#xE721;" FontFamily="Segoe MDL2 Assets" FontSize="12" Foreground="{Soft}" VerticalAlignment="Center" Margin="0,1,8,0"/>
                <TextBlock Text="Find an entry" Foreground="{Soft}" VerticalAlignment="Center"/>
              </StackPanel>
            </Grid>
            <Button x:Name="BtnClearFind" Content="Clear" Style="{StaticResource Small}" Height="32" Margin="8,0,0,0" IsEnabled="False" ToolTip="Empty the Find box"/>
          </StackPanel>
        </DockPanel>
        <TextBlock x:Name="TxtSummary" DockPanel.Dock="Top" TextWrapping="Wrap" Margin="2,0,0,8"/>
        <Border x:Name="CheckPanel" DockPanel.Dock="Top" Style="{StaticResource Card}" Padding="14,10" Margin="0,0,0,10" Visibility="Collapsed">
          <DockPanel>
            <Button x:Name="BtnStopCheck" DockPanel.Dock="Right" Content="Stop" Style="{StaticResource Small}" Margin="14,0,0,0" VerticalAlignment="Center"/>
            <StackPanel VerticalAlignment="Center">
              <TextBlock x:Name="CheckLabel" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
              <ProgressBar x:Name="CheckBar" Height="8" Margin="0,8,0,0" Foreground="{Accent}" Background="{Band}" BorderThickness="0"/>
            </StackPanel>
          </DockPanel>
        </Border>
        <Border Style="{StaticResource Card}" Padding="6">
          <Grid>
            <TextBlock x:Name="TxtNoEntries" Text="No entries yet. Add entry or Block sites... makes one." Foreground="{Soft}" Margin="10,8" Visibility="Collapsed"/>
            <ListBox x:Name="LstEntries" BorderThickness="0" Background="Transparent" SelectionMode="Extended" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
              <ListBox.ItemTemplate><DataTemplate>
                <DockPanel x:Name="Row">
                  <CheckBox DockPanel.Dock="Left" IsChecked="{Binding Enabled}" VerticalAlignment="Top" Margin="0,2,12,0" ToolTip="On: Windows uses it. Off: kept in the file, but ignored."/>
                  <TextBlock x:Name="IpText" DockPanel.Dock="Left" Text="{Binding Ip}" FontFamily="Consolas" FontSize="14" Width="180" VerticalAlignment="Top" Margin="0,2,10,0" TextTrimming="CharacterEllipsis"/>
                  <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Top" Margin="12,3,4,0">
                    <TextBlock x:Name="ProblemText" Text="{Binding Problem}" Foreground="{Binding ProblemBrush}" FontSize="12" FontWeight="SemiBold" Margin="0,0,12,0"/>
                    <TextBlock Text="{Binding CheckText}" Foreground="{Binding CheckBrush}" FontSize="12" Margin="0,0,12,0"/>
                    <TextBlock Text="{Binding LineText}" Foreground="{Soft}" FontSize="11" VerticalAlignment="Center" ToolTip="Where it is in the file (see As text)"/>
                  </StackPanel>
                  <StackPanel x:Name="NameStack">
                    <TextBlock Text="{Binding Names}" FontWeight="SemiBold" TextWrapping="Wrap"/>
                    <TextBlock x:Name="NoteText" Text="{Binding Comment}" Foreground="{Soft}" FontSize="12" TextTrimming="CharacterEllipsis" Margin="0,2,0,0"/>
                  </StackPanel>
                </DockPanel>
                <DataTemplate.Triggers>
                  <DataTrigger Binding="{Binding HasComment}" Value="False"><Setter TargetName="NoteText" Property="Visibility" Value="Collapsed"/></DataTrigger>
                  <DataTrigger Binding="{Binding Enabled}" Value="False">
                    <Setter TargetName="IpText" Property="Opacity" Value="0.5"/><Setter TargetName="NameStack" Property="Opacity" Value="0.5"/>
                  </DataTrigger>
                </DataTemplate.Triggers>
              </DataTemplate></ListBox.ItemTemplate>
            </ListBox>
          </Grid>
        </Border>
      </DockPanel>

      <!-- As text -->
      <DockPanel x:Name="PageText" Visibility="Collapsed">
        <TextBlock DockPanel.Dock="Top" Foreground="{Soft}" TextWrapping="Wrap" Margin="2,0,0,8"
                   Text="The whole hosts file. Each entry is an IP address, then its site names; lines starting with # are notes, or entries that are switched off."/>
        <Border Style="{StaticResource Card}" Padding="2">
          <TextBox x:Name="TxtRaw" AcceptsReturn="True" AcceptsTab="True" FontFamily="Consolas" FontSize="14" BorderThickness="0" Padding="10,8"
                   VerticalContentAlignment="Top" TextWrapping="NoWrap" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto"/>
        </Border>
      </DockPanel>

      <!-- Backups -->
      <Grid x:Name="PageBackups" Visibility="Collapsed">
        <Grid.ColumnDefinitions><ColumnDefinition Width="340"/><ColumnDefinition Width="14"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
        <Border Style="{StaticResource Card}">
          <DockPanel Margin="12">
            <TextBlock DockPanel.Dock="Top" Text="Backups" Style="{StaticResource Head}" Margin="4,2,0,2"/>
            <TextBlock DockPanel.Dock="Top" Text="The hosts file as it was before each save." Foreground="{Soft}" FontSize="12" TextWrapping="Wrap" Margin="4,0,0,6"/>
            <DockPanel DockPanel.Dock="Top" Margin="4,0,0,10">
              <Button x:Name="BtnChangeBackupDir" DockPanel.Dock="Right" Content="Change..." Style="{StaticResource Small}" Margin="8,0,0,0" ToolTip="Keep backups somewhere that survives a fresh Windows, such as another drive or a NAS"/>
              <TextBlock x:Name="TxtBackupDir" Foreground="{Soft}" FontSize="12" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
            </DockPanel>
            <WrapPanel DockPanel.Dock="Bottom" Margin="0,8,0,0">
              <Button x:Name="BtnOriginal" Content="Windows' original" Style="{StaticResource Small}" Margin="0,0,6,6" ToolTip="The short hosts file a new Windows starts with"/>
              <Button x:Name="BtnBackupFolder" Content="Open folder" Style="{StaticResource Small}" Margin="0,0,6,6"/>
              <Button x:Name="BtnDeleteBackup" Content="Delete backup" Style="{StaticResource Small}" Margin="0,0,0,6"/>
            </WrapPanel>
            <Grid>
              <TextBlock x:Name="TxtNoBackups" Text="No backups yet. One is kept each time you save." Foreground="{Soft}" TextWrapping="Wrap" Margin="6,8"/>
              <ListBox x:Name="LstBackups" BorderThickness="0" Background="Transparent" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
                <ListBox.ItemTemplate><DataTemplate>
                  <StackPanel>
                    <TextBlock Text="{Binding Name}" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                    <TextBlock Text="{Binding Info}" Foreground="{Soft}" FontSize="12" TextTrimming="CharacterEllipsis" Margin="0,2,0,0"/>
                  </StackPanel>
                </DataTemplate></ListBox.ItemTemplate>
              </ListBox>
            </Grid>
          </DockPanel>
        </Border>
        <DockPanel Grid.Column="2">
          <DockPanel DockPanel.Dock="Top" Margin="0,0,0,10">
            <Button x:Name="BtnUseBackup" DockPanel.Dock="Right" Content="Use this backup" Style="{StaticResource Accent}" Margin="6,0,0,0" ToolTip="Puts it in the editor; Save makes it the hosts file"/>
            <TextBlock Text="What the backup holds" Foreground="{Soft}" VerticalAlignment="Center"/>
          </DockPanel>
          <Border Style="{StaticResource Card}" Padding="2">
            <TextBox x:Name="TxtBackup" IsReadOnly="True" FontFamily="Consolas" FontSize="13" BorderThickness="0" Padding="10,8" VerticalContentAlignment="Top"
                     TextWrapping="NoWrap" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto"/>
          </Border>
        </DockPanel>
      </Grid>
    </Grid>
  </DockPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Set-Status([string]$Text, [string]$Tone = 'Soft') {
    $ui = $script:UI
    if (-not $ui) { return }
    $ui.TxtStatus.Text = $Text
    $ui.TxtStatus.Foreground = Get-Brush $Tone
}

function Invoke-Safely([scriptblock]$Action) {
    try { & $Action }
    catch {
        Write-AppLog "Error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
        [void](Show-AppMessage "Something went wrong:`n`n$($_.Exception.Message)")
    }
}

function Show-Page([string]$Name) {
    <# Moves between Entries, As text and Backups, carrying text edits across. #>
    $ui = $script:UI
    if ($script:RawMode -and $Name -ne 'Text') { Set-LinesFromText $ui.TxtRaw.Text }
    $wasRaw = $script:RawMode
    $script:RawMode = $Name -eq 'Text'
    if ($script:RawMode -and -not $wasRaw) { $script:Loading = $true; $ui.TxtRaw.Text = [HfeCore.Hosts]::Render($script:Lines, $script:NewLine); $script:Loading = $false }
    $ui.PageEntries.Visibility = if ($Name -eq 'Entries') { 'Visible' } else { 'Collapsed' }
    $ui.PageText.Visibility = if ($Name -eq 'Text') { 'Visible' } else { 'Collapsed' }
    $ui.PageBackups.Visibility = if ($Name -eq 'Backups') { 'Visible' } else { 'Collapsed' }
    if ($Name -eq 'Backups') { Show-Backups }
    Update-State
}

# ---------------------------------------------------------------------------
#  Start
# ---------------------------------------------------------------------------
try {
    $window = New-XamlWindow $mainXaml
    $script:Window = $window
    $window.Title = "$script:AppName v$script:AppVersion"
    $area = [Windows.SystemParameters]::WorkArea
    $window.Width  = [Math]::Min($area.Width, [Math]::Max(1180, $area.Width * 0.65))
    $window.Height = [Math]::Min($area.Height, [Math]::Max(760, $area.Height * 0.8))
    $zoom = [Math]::Max(1.0, [Math]::Min(1.3, $area.Width / 1900.0))
    if ($zoom -gt 1.01) { $window.FindName('Root').LayoutTransform = New-Object Windows.Media.ScaleTransform $zoom, $zoom }
    $icon = Get-AssetImage 'Hosts-File-Editor.ico'
    if ($icon) { $window.Icon = $icon }
    $ui = @{}
    foreach ($n in 'ImgLogo', 'TxtPath', 'TxtSaved', 'BtnUndo', 'BtnSave', 'TabEntries', 'TabText', 'TabBackups', 'BtnLook', 'BtnHelp', 'BtnAbout', 'TxtStatus', 'Progress',
                   'PageEntries', 'BtnAdd', 'BtnBlock', 'BtnEdit', 'BtnRemove', 'BtnCheck', 'BtnReload', 'CheckPanel', 'CheckLabel', 'CheckBar', 'BtnStopCheck', 'TxtFind', 'TxtFindHint', 'BtnClearFind', 'TxtSummary', 'TxtNoEntries', 'LstEntries',
                   'PageText', 'TxtRaw', 'PageBackups', 'BtnOriginal', 'BtnBackupFolder', 'BtnChangeBackupDir', 'TxtBackupDir', 'BtnDeleteBackup', 'TxtNoBackups', 'LstBackups', 'BtnUseBackup', 'TxtBackup') { $ui[$n] = $window.FindName($n) }
    $script:UI = $ui
    $ui.ImgLogo.Source = Get-AssetImage 'Hosts-File-Editor.png'
    $ui.TxtPath.Text = $script:HostsPath

    $script:JobTimer = New-Object Windows.Threading.DispatcherTimer
    $script:JobTimer.Interval = [TimeSpan]::FromMilliseconds(400)
    $script:JobTimer.Add_Tick({ Update-Job })
    $script:CheckTimer = New-Object Windows.Threading.DispatcherTimer
    $script:CheckTimer.Interval = [TimeSpan]::FromMilliseconds(300)
    $script:CheckTimer.Add_Tick({ Invoke-Safely { Update-EntryCheck } })

    # The list shows entries only (notes and blank lines stay in the file), filtered by Find.
    $ui.LstEntries.ItemsSource = $script:Lines
    $script:View = [Windows.Data.CollectionViewSource]::GetDefaultView($script:Lines)
    $script:View.Filter = [Predicate[object]]{
        param($l)
        if (-not $l.IsEntry) { return $false }
        $q = $script:UI.TxtFind.Text.Trim().ToLowerInvariant()
        if (-not $q) { return $true }
        $all = "$($l.Ip) $($l.Names) $($l.Comment)".ToLowerInvariant()
        foreach ($w in ($q -split '\s+')) { if (-not $all.Contains($w)) { return $false } }
        return $true
    }
    $script:Lines.Add_CollectionChanged({ $script:UI.TxtNoEntries.Visibility = if (@($script:Lines | Where-Object { $_.IsEntry }).Count) { 'Collapsed' } else { 'Visible' } })

    $ui.TabEntries.Add_Checked({ if ($script:UI) { Invoke-Safely { Show-Page 'Entries' } } })
    $ui.TabText.Add_Checked({ if ($script:UI) { Invoke-Safely { Show-Page 'Text' } } })
    $ui.TabBackups.Add_Checked({ if ($script:UI) { Invoke-Safely { Show-Page 'Backups' } } })

    $setLook = { $ui.BtnLook.Content = switch ($script:Settings.Look) { 'Dark' { 'Look: Dark' } 'System' { 'Look: Auto' } default { 'Look: Light' } } }
    & $setLook
    $ui.BtnLook.ToolTip = 'Light, dark, or the same as Windows. Used the next time the app starts.'
    $ui.BtnLook.Add_Click({
        $script:Settings.Look = switch ($script:Settings.Look) { 'Light' { 'Dark' } 'Dark' { 'System' } default { 'Light' } }
        Save-AppSetting; & $setLook
        Set-Status 'Look saved. It is used the next time the app starts.'
    })
    $ui.BtnHelp.Add_Click({ Show-Help })
    $ui.BtnAbout.Add_Click({ Show-About -Owner $window })

    $ui.BtnSave.Add_Click({ Invoke-Safely { Save-Hosts } })
    $ui.BtnUndo.Add_Click({ Invoke-Safely { Undo-Changes } })
    $ui.TxtFind.Add_TextChanged({ $ui.TxtFindHint.Visibility = if ($ui.TxtFind.Text) { 'Collapsed' } else { 'Visible' }; $ui.BtnClearFind.IsEnabled = [bool]$ui.TxtFind.Text; $script:View.Refresh() })
    $ui.BtnClearFind.Add_Click({ $ui.TxtFind.Clear(); [void]$ui.TxtFind.Focus() })
    $ui.TxtFind.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'Escape' -and $ui.TxtFind.Text) { $e.Handled = $true; $ui.TxtFind.Clear() } })
    $ui.BtnAdd.Add_Click({ Invoke-Safely { Show-EntryEditor } })
    $ui.BtnBlock.Add_Click({ Invoke-Safely { Show-BlockSites } })
    $ui.BtnEdit.Add_Click({ Invoke-Safely { if ($ui.LstEntries.SelectedItem) { Show-EntryEditor $ui.LstEntries.SelectedItem } } })
    $ui.BtnRemove.Add_Click({ Invoke-Safely { Remove-Entries } })
    $ui.BtnCheck.Add_Click({ Invoke-Safely { Start-EntryCheck } })
    $ui.BtnStopCheck.Add_Click({ Stop-EntryCheck })
    $ui.BtnReload.Add_Click({ Invoke-Safely { if ($script:Dirty) { Undo-Changes } else { Read-HostsFile; Set-Status 'The hosts file was read again.' } } })
    $ui.LstEntries.Add_SelectionChanged({ Update-State })
    $ui.LstEntries.Add_MouseDoubleClick({ param($s, $e)
        if ($e.OriginalSource -is [Windows.FrameworkElement] -and $e.OriginalSource.DataContext -is [HfeCore.HostLine]) { Invoke-Safely { Show-EntryEditor $e.OriginalSource.DataContext } } })
    $ui.LstEntries.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Delete') { Invoke-Safely { Remove-Entries } } })
    # Switching an entry on or off changes the file (and may change which entries are doing nothing).
    $window.AddHandler([Windows.Controls.Primitives.ToggleButton]::ClickEvent, [Windows.RoutedEventHandler]{ param($s, $e)
        if ($e.OriginalSource -is [Windows.Controls.CheckBox] -and $e.OriginalSource.DataContext -is [HfeCore.HostLine]) { Update-Checks } })
    $ui.TxtRaw.Add_TextChanged({ if (-not $script:Loading) { Update-State } })

    $ui.LstBackups.Add_SelectionChanged({ Show-Backup $ui.LstBackups.SelectedItem })
    $ui.BtnUseBackup.Add_Click({ Invoke-Safely { $b = $ui.LstBackups.SelectedItem; if ($b) { Use-Text $b.Text "The backup from $($b.Name)" } } })
    $ui.BtnOriginal.Add_Click({ Invoke-Safely { if (Show-AppMessage "Put Windows' original hosts file in the editor? It has no entries, only Microsoft's notes. Nothing changes until you press Save." "Windows' original" 'Put it in' 'Cancel') { Use-Text ([HfeCore.Hosts]::WindowsOriginal($script:NewLine)) "Windows' original hosts file" } } })
    $ui.BtnBackupFolder.Add_Click({ New-Item -ItemType Directory -Path $script:BackupDir -Force | Out-Null; Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$script:BackupDir`"" })
    $ui.BtnDeleteBackup.Add_Click({ Invoke-Safely { Remove-BackupFile } })
    $ui.BtnChangeBackupDir.Add_Click({ Invoke-Safely { Set-BackupFolder } })

    # Back to the window after changing the file somewhere else: read it again (unless there are changes here).
    $window.Add_Activated({
        if ($script:Job -or $script:Dirty -or -not (Test-Path -LiteralPath $script:HostsPath)) { return }
        if ((Get-Item -LiteralPath $script:HostsPath).LastWriteTimeUtc -ne $script:DiskTime) { Invoke-Safely { Read-HostsFile; Set-Status 'The hosts file was changed somewhere else, so it was read again.' } }
    })
    $window.Add_ContentRendered({
        Invoke-Safely {
            if (-not (Test-Path -LiteralPath $script:HostsPath)) {
                Set-Status "There's no hosts file yet at $script:HostsPath. Entries you add are saved to a new one." 'Warn'
            }
            Read-HostsFile
            if (Test-Path -LiteralPath $script:HostsPath) { Set-Status 'Tick or untick entries to switch them on or off, then Save. Nothing changes in Windows until you save.' }
        }
    })
    $window.Add_Closing({ param($s, $e)
        if ($script:Job) { $e.Cancel = -not (Show-AppMessage 'The save is still going on. Close anyway?' 'Close' 'Close' 'Keep open'); return }
        if ($script:Dirty) { $e.Cancel = -not (Show-AppMessage 'Your changes to the hosts file aren''t saved. Close without saving them?' 'Close' 'Close without saving' 'Keep open') }
    })
    Write-AppLog "Started v$script:AppVersion from $script:ProgramDir"
    [void]$window.ShowDialog()
} catch {
    $inner = $_.Exception.InnerException
    $where = if ($inner -and $inner.ErrorRecord) { $inner.ErrorRecord.InvocationInfo.PositionMessage + ' ' + $inner.ErrorRecord.ScriptStackTrace } else { $_.InvocationInfo.PositionMessage }
    Write-AppLog "Error: $($_.Exception.Message) $where"
    [void][Windows.MessageBox]::Show("$script:AppName couldn't start:`n`n$($_.Exception.Message)`n`nDetails are in $script:LogPath", $script:AppName, 'OK', 'Error')
    exit 1
}
