[CmdletBinding()]
param([string]$Root = '')

$ErrorActionPreference = 'Stop'
$script:UiVersion = '2.0.0'
$script:RepoUrl = 'https://github.com/Flowseal/zapret-discord-youtube'

function Get-LaunchRoot {
    if ($Root) { return $Root }
    return (Join-Path $PSScriptRoot '..')
}

function Start-ElevatedHidden {
    param([string]$TargetRoot)
    $scriptArg = '"' + $PSCommandPath.Replace('"', '\"') + '"'
    $rootArg = '"' + $TargetRoot.Replace('"', '\"') + '"'
    $arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File $scriptArg -Root $rootArg"
    Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -ArgumentList $arguments -Verb RunAs -WindowStyle Hidden | Out-Null
}

Import-Module (Join-Path $PSScriptRoot 'ZapretUI.Core.psm1') -Force
Initialize-ZapretContext -Root (Get-LaunchRoot) | Out-Null

if (-not (Test-IsAdministrator)) {
    Start-ElevatedHidden -TargetRoot (Get-LaunchRoot)
    exit
}

$script:InstanceMutex = [Threading.Mutex]::new($false, ('Local\ZapretUI-' + (Get-ZapretProjectIdentity)))
$script:OwnsInstanceMutex = $false
try { $script:OwnsInstanceMutex = $script:InstanceMutex.WaitOne(0) }
catch [Threading.AbandonedMutexException] { $script:OwnsInstanceMutex = $true }
if (-not $script:OwnsInstanceMutex) {
    Add-Type -AssemblyName PresentationFramework
    [Windows.MessageBox]::Show('ZapretUI для этого каталога уже запущен.', 'ZapretUI') | Out-Null
    $script:InstanceMutex.Dispose()
    return
}

$missing = @(Test-ZapretLayout)
if ($missing.Count -gt 0) {
    Add-Type -AssemblyName PresentationFramework
    [System.Windows.MessageBox]::Show(
        "Папка ZapretUI должна находиться внутри корня zapret-discord-youtube.`n`nПроверенный корень: $(Get-ZapretRoot)`n`nНе найдены:`n- " + ($missing -join "`n- "),
        'Zapret UI',
        [System.Windows.MessageBoxButton]::OK,
        [System.Windows.MessageBoxImage]::Error
    ) | Out-Null
    exit 2
}

Write-ZapretUiLog -Category 'Application' -Message ("Запуск ZapretUI $script:UiVersion. Корень: $(Get-ZapretRoot)") | Out-Null
[void](Invoke-ZapretLogMaintenance)

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml, Microsoft.VisualBasic

[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Zapret UI" Width="1240" Height="840" MinWidth="1040" MinHeight="680"
        WindowStartupLocation="CenterScreen" Background="#0C1014" Foreground="#E7EDF3"
        FontFamily="JetBrains Mono, Consolas, Segoe UI" FontSize="12">
    <Window.Resources>
        <LinearGradientBrush x:Key="AppBackground" StartPoint="0,0" EndPoint="1,1">
            <GradientStop Color="#0B0F13" Offset="0"/>
            <GradientStop Color="#101820" Offset="0.62"/>
            <GradientStop Color="#17212B" Offset="1"/>
        </LinearGradientBrush>
        <LinearGradientBrush x:Key="AccentBrush" StartPoint="0,0" EndPoint="1,0">
            <GradientStop Color="#075985" Offset="0"/>
            <GradientStop Color="#0891B2" Offset="1"/>
        </LinearGradientBrush>
        <LinearGradientBrush x:Key="UpdateBrush" StartPoint="0,0" EndPoint="1,0">
            <GradientStop Color="#FFAB01" Offset="0"/>
            <GradientStop Color="#FDC700" Offset="0.62"/>
            <GradientStop Color="#FEFB41" Offset="1"/>
        </LinearGradientBrush>
        <SolidColorBrush x:Key="SidebarBrush" Color="#0D1319"/>
        <SolidColorBrush x:Key="CardBrush" Color="#121A22"/>
        <SolidColorBrush x:Key="CardAltBrush" Color="#151F29"/>
        <SolidColorBrush x:Key="BorderBrush" Color="#263543"/>
        <SolidColorBrush x:Key="InputBrush" Color="#0C1218"/>
        <SolidColorBrush x:Key="TextBrush" Color="#E7EDF3"/>
        <SolidColorBrush x:Key="MutedBrush" Color="#8D9AA7"/>
        <SolidColorBrush x:Key="SuccessBrush" Color="#2ECF8F"/>
        <SolidColorBrush x:Key="WarningBrush" Color="#F3C969"/>
        <SolidColorBrush x:Key="ErrorBrush" Color="#F2777A"/>
        <SolidColorBrush x:Key="InfoBrush" Color="#65B7FF"/>

        <SolidColorBrush x:Key="{x:Static SystemColors.ControlBrushKey}" Color="#101820"/>

        <Style x:Key="UiScrollPageButton" TargetType="RepeatButton">
            <Setter Property="Focusable" Value="False"/>
            <Setter Property="IsTabStop" Value="False"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="RepeatButton">
                        <Border Background="Transparent"/>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="UiScrollThumb" TargetType="Thumb">
            <Setter Property="Background" Value="#4B7189"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Thumb">
                        <Border x:Name="ScrollThumb" Background="{TemplateBinding Background}" CornerRadius="4" Margin="2"/>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="ScrollThumb" Property="Background" Value="#0891B2"/>
                            </Trigger>
                            <Trigger Property="IsDragging" Value="True">
                                <Setter TargetName="ScrollThumb" Property="Background" Value="#22C7E8"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="ScrollBar">
            <Setter Property="OverridesDefaultStyle" Value="True"/>
            <Setter Property="SnapsToDevicePixels" Value="True"/>
            <Setter Property="Focusable" Value="False"/>
            <Setter Property="Width" Value="12"/>
            <Setter Property="Height" Value="Auto"/>
            <Setter Property="Background" Value="#101820"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ScrollBar">
                        <Border x:Name="ScrollRail" Background="{TemplateBinding Background}" CornerRadius="6">
                            <Track x:Name="PART_Track" Orientation="{TemplateBinding Orientation}"
                                   Minimum="{TemplateBinding Minimum}" Maximum="{TemplateBinding Maximum}"
                                   Value="{Binding Value, RelativeSource={RelativeSource TemplatedParent}, Mode=TwoWay}"
                                   ViewportSize="{TemplateBinding ViewportSize}" IsDirectionReversed="True">
                                <Track.DecreaseRepeatButton>
                                    <RepeatButton x:Name="ScrollPageBefore" Style="{StaticResource UiScrollPageButton}" Command="{x:Static ScrollBar.PageUpCommand}"/>
                                </Track.DecreaseRepeatButton>
                                <Track.Thumb>
                                    <Thumb Style="{StaticResource UiScrollThumb}"/>
                                </Track.Thumb>
                                <Track.IncreaseRepeatButton>
                                    <RepeatButton x:Name="ScrollPageAfter" Style="{StaticResource UiScrollPageButton}" Command="{x:Static ScrollBar.PageDownCommand}"/>
                                </Track.IncreaseRepeatButton>
                            </Track>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="Orientation" Value="Horizontal">
                                <Setter TargetName="PART_Track" Property="IsDirectionReversed" Value="False"/>
                                <Setter TargetName="ScrollPageBefore" Property="Command" Value="{x:Static ScrollBar.PageLeftCommand}"/>
                                <Setter TargetName="ScrollPageAfter" Property="Command" Value="{x:Static ScrollBar.PageRightCommand}"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="ScrollRail" Property="Opacity" Value="0.35"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
            <Style.Triggers>
                <Trigger Property="Orientation" Value="Horizontal">
                    <Setter Property="Width" Value="Auto"/>
                    <Setter Property="Height" Value="12"/>
                </Trigger>
            </Style.Triggers>
        </Style>

        <Style TargetType="TextBlock">
            <Setter Property="Foreground" Value="{StaticResource TextBrush}"/>
        </Style>

        <Style x:Key="Card" TargetType="Border">
            <Setter Property="Background" Value="{StaticResource CardBrush}"/>
            <Setter Property="BorderBrush" Value="{StaticResource BorderBrush}"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="CornerRadius" Value="10"/>
            <Setter Property="Padding" Value="16"/>
            <Setter Property="Margin" Value="0,0,0,12"/>
        </Style>

        <Style x:Key="SmallCard" TargetType="Border" BasedOn="{StaticResource Card}">
            <Setter Property="Padding" Value="14"/>
            <Setter Property="Margin" Value="0,0,10,0"/>
        </Style>

        <Style x:Key="ButtonBase" TargetType="Button">
            <Setter Property="MinHeight" Value="34"/>
            <Setter Property="Padding" Value="12,6"/>
            <Setter Property="Margin" Value="0,0,8,8"/>
            <Setter Property="Foreground" Value="{StaticResource TextBrush}"/>
            <Setter Property="Background" Value="#18232D"/>
            <Setter Property="BorderBrush" Value="#314555"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="HorizontalContentAlignment" Value="Center"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="ButtonBorder" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="7" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}"
                                              VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="ButtonBorder" Property="Background" Value="{StaticResource AccentBrush}"/>
                                <Setter TargetName="ButtonBorder" Property="BorderBrush" Value="#22C7E8"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="ButtonBorder" Property="Opacity" Value="0.82"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="ButtonBorder" Property="Opacity" Value="0.42"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="PrimaryButton" TargetType="Button" BasedOn="{StaticResource ButtonBase}">
            <Setter Property="Background" Value="{StaticResource AccentBrush}"/>
            <Setter Property="BorderBrush" Value="#22C7E8"/>
        </Style>

        <Style x:Key="DangerButton" TargetType="Button" BasedOn="{StaticResource ButtonBase}">
            <Setter Property="Background" Value="#352027"/>
            <Setter Property="BorderBrush" Value="#71404B"/>
        </Style>

        <Style x:Key="EditorSaveButton" TargetType="Button" BasedOn="{StaticResource PrimaryButton}">
            <Style.Triggers>
                <Trigger Property="IsEnabled" Value="False">
                    <Setter Property="Background" Value="#202A33"/>
                    <Setter Property="BorderBrush" Value="#35414C"/>
                    <Setter Property="Foreground" Value="{StaticResource MutedBrush}"/>
                    <Setter Property="Opacity" Value="1"/>
                </Trigger>
            </Style.Triggers>
        </Style>

        <Style x:Key="NavButton" TargetType="Button" BasedOn="{StaticResource ButtonBase}">
            <Setter Property="Height" Value="40"/>
            <Setter Property="Margin" Value="8,2"/>
            <Setter Property="Padding" Value="12,6"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="BorderBrush" Value="Transparent"/>
            <Setter Property="HorizontalContentAlignment" Value="Left"/>
        </Style>

        <Style x:Key="NavIcon" TargetType="TextBlock">
            <Setter Property="FontFamily" Value="Segoe MDL2 Assets"/>
            <Setter Property="FontSize" Value="15"/>
            <Setter Property="Width" Value="28"/>
            <Setter Property="Foreground" Value="#7DD8ED"/>
            <Setter Property="VerticalAlignment" Value="Center"/>
        </Style>

        <Style x:Key="InfoIcon" TargetType="TextBlock">
            <Setter Property="FontFamily" Value="Segoe UI Symbol"/>
            <Setter Property="FontSize" Value="14"/>
            <Setter Property="Foreground" Value="#7DD8ED"/>
            <Setter Property="Margin" Value="7,0,0,0"/>
            <Setter Property="VerticalAlignment" Value="Center"/>
            <Setter Property="Cursor" Value="Help"/>
        </Style>

        <Style TargetType="ToolTip">
            <Setter Property="Background" Value="#111922"/>
            <Setter Property="Foreground" Value="{StaticResource TextBrush}"/>
            <Setter Property="BorderBrush" Value="#315166"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="12,10"/>
            <Setter Property="MaxWidth" Value="440"/>
            <Setter Property="FontFamily" Value="JetBrains Mono, Consolas, Segoe UI"/>
            <Setter Property="FontSize" Value="11"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ToolTip">
                        <Border Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="8"
                                Padding="{TemplateBinding Padding}">
                            <Border.Effect>
                                <DropShadowEffect Color="#000000" BlurRadius="14" ShadowDepth="3" Opacity="0.55"/>
                            </Border.Effect>
                            <ContentPresenter TextElement.Foreground="{StaticResource TextBrush}"/>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <DataTemplate x:Key="StrategyNameTemplate">
            <TextBlock Text="{Binding DisplayName}" TextTrimming="CharacterEllipsis"/>
        </DataTemplate>

        <Style TargetType="ComboBox">
            <Setter Property="MinHeight" Value="36"/>
            <Setter Property="Padding" Value="10,5"/>
            <Setter Property="Foreground" Value="{StaticResource TextBrush}"/>
            <Setter Property="Background" Value="{StaticResource InputBrush}"/>
            <Setter Property="BorderBrush" Value="#314555"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ComboBox">
                        <Grid>
                            <Border x:Name="OuterBorder" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                                    BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="7"/>
                            <ContentPresenter Margin="10,0,34,0" VerticalAlignment="Center" HorizontalAlignment="Left"
                                              Content="{TemplateBinding SelectionBoxItem}" ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}"
                                              ContentStringFormat="{TemplateBinding SelectionBoxItemStringFormat}" IsHitTestVisible="False"/>
                            <ToggleButton x:Name="ToggleButton" Focusable="False" ClickMode="Press" IsChecked="{Binding IsDropDownOpen, RelativeSource={RelativeSource TemplatedParent}, Mode=TwoWay}"
                                          Background="Transparent" BorderThickness="0">
                                <ToggleButton.Template>
                                    <ControlTemplate TargetType="ToggleButton">
                                        <Grid Background="Transparent">
                                            <Path Data="M 0 0 L 5 5 L 10 0 Z" Fill="#8D9AA7" Width="10" Height="5" Stretch="Fill" HorizontalAlignment="Right" Margin="0,0,12,0"/>
                                        </Grid>
                                    </ControlTemplate>
                                </ToggleButton.Template>
                            </ToggleButton>
                            <Popup x:Name="Popup" Placement="Bottom" IsOpen="{TemplateBinding IsDropDownOpen}" AllowsTransparency="True" PopupAnimation="Fade" Focusable="False">
                                <Border Background="#111922" BorderBrush="#314555" BorderThickness="1" CornerRadius="7" MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}" MaxHeight="300" Margin="0,3,0,0">
                                    <ScrollViewer Margin="2" SnapsToDevicePixels="True" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
                                        <StackPanel IsItemsHost="True" KeyboardNavigation.DirectionalNavigation="Contained"/>
                                    </ScrollViewer>
                                </Border>
                            </Popup>
                        </Grid>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="OuterBorder" Property="BorderBrush" Value="#22C7E8"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter Property="Opacity" Value="0.45"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="ComboBoxItem">
            <Setter Property="Foreground" Value="{StaticResource TextBrush}"/>
            <Setter Property="Background" Value="#111922"/>
            <Setter Property="Padding" Value="10,7"/>
            <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
            <Style.Triggers>
                <Trigger Property="IsHighlighted" Value="True">
                    <Setter Property="Background" Value="#163449"/>
                </Trigger>
                <Trigger Property="IsSelected" Value="True">
                    <Setter Property="Background" Value="#0E526C"/>
                </Trigger>
            </Style.Triggers>
        </Style>

        <Style TargetType="TextBox">
            <Setter Property="Foreground" Value="{StaticResource TextBrush}"/>
            <Setter Property="Background" Value="{StaticResource InputBrush}"/>
            <Setter Property="BorderBrush" Value="#314555"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="CaretBrush" Value="{StaticResource TextBrush}"/>
            <Setter Property="Padding" Value="10"/>
        </Style>

        <Style x:Key="Switch" TargetType="CheckBox">
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="CheckBox">
                        <StackPanel Orientation="Horizontal">
                            <Border x:Name="Track" Width="42" Height="22" CornerRadius="11" Background="#26323D" BorderBrush="#3A4A58" BorderThickness="1">
                                <Grid>
                                    <Ellipse x:Name="Thumb" Width="16" Height="16" Fill="#D7E0E8" HorizontalAlignment="Left" Margin="3,2,0,2"/>
                                </Grid>
                            </Border>
                            <ContentPresenter Margin="9,0,0,0" VerticalAlignment="Center"/>
                        </StackPanel>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="Track" Property="Background" Value="#087B92"/>
                                <Setter TargetName="Track" Property="BorderBrush" Value="#22C7E8"/>
                                <Setter TargetName="Thumb" Property="HorizontalAlignment" Value="Right"/>
                                <Setter TargetName="Thumb" Property="Margin" Value="0,2,3,2"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="DataGrid">
            <Setter Property="Background" Value="{StaticResource InputBrush}"/>
            <Setter Property="Foreground" Value="{StaticResource TextBrush}"/>
            <Setter Property="BorderBrush" Value="{StaticResource BorderBrush}"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="GridLinesVisibility" Value="Horizontal"/>
            <Setter Property="HorizontalGridLinesBrush" Value="#22303B"/>
            <Setter Property="RowBackground" Value="#0E151C"/>
            <Setter Property="AlternatingRowBackground" Value="#111A22"/>
            <Setter Property="HeadersVisibility" Value="Column"/>
            <Setter Property="CanUserAddRows" Value="False"/>
            <Setter Property="CanUserDeleteRows" Value="False"/>
            <Setter Property="CanUserResizeRows" Value="False"/>
            <Setter Property="SelectionMode" Value="Single"/>
            <Setter Property="SelectionUnit" Value="FullRow"/>
            <Setter Property="IsReadOnly" Value="True"/>
            <Setter Property="AutoGenerateColumns" Value="False"/>
        </Style>

        <Style TargetType="DataGridColumnHeader">
            <Setter Property="Background" Value="#15212B"/>
            <Setter Property="Foreground" Value="#A9BAC7"/>
            <Setter Property="BorderBrush" Value="#263543"/>
            <Setter Property="BorderThickness" Value="0,0,1,1"/>
            <Setter Property="Padding" Value="8,7"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
        </Style>

        <Style TargetType="DataGridCell">
            <Setter Property="Foreground" Value="{StaticResource TextBrush}"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Padding" Value="7,5"/>
        </Style>

        <Style TargetType="DataGridRow">
            <Setter Property="MinHeight" Value="31"/>
            <Style.Triggers>
                <Trigger Property="IsSelected" Value="True">
                    <Setter Property="Background" Value="#15394A"/>
                </Trigger>
            </Style.Triggers>
        </Style>

        <Style x:Key="DiagnosticStatusText" TargetType="TextBlock">
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Foreground" Value="{StaticResource MutedBrush}"/>
            <Style.Triggers>
                <DataTrigger Binding="{Binding Status}" Value="OK">
                    <Setter Property="Foreground" Value="{StaticResource SuccessBrush}"/>
                </DataTrigger>
                <DataTrigger Binding="{Binding Status}" Value="PARTIAL">
                    <Setter Property="Foreground" Value="{StaticResource WarningBrush}"/>
                </DataTrigger>
                <DataTrigger Binding="{Binding Status}" Value="WARN">
                    <Setter Property="Foreground" Value="{StaticResource WarningBrush}"/>
                </DataTrigger>
                <DataTrigger Binding="{Binding Status}" Value="FAIL">
                    <Setter Property="Foreground" Value="{StaticResource ErrorBrush}"/>
                </DataTrigger>
                <DataTrigger Binding="{Binding Status}" Value="ERROR">
                    <Setter Property="Foreground" Value="{StaticResource ErrorBrush}"/>
                </DataTrigger>
                <DataTrigger Binding="{Binding Status}" Value="INFO">
                    <Setter Property="Foreground" Value="{StaticResource InfoBrush}"/>
                </DataTrigger>
            </Style.Triggers>
        </Style>

        <Style x:Key="DiagnosticDetailsText" TargetType="TextBlock">
            <Setter Property="TextWrapping" Value="Wrap"/>
            <Setter Property="Foreground" Value="{StaticResource TextBrush}"/>
            <Style.Triggers>
                <DataTrigger Binding="{Binding Status}" Value="OK">
                    <Setter Property="Foreground" Value="{StaticResource SuccessBrush}"/>
                </DataTrigger>
                <DataTrigger Binding="{Binding Status}" Value="WARN">
                    <Setter Property="Foreground" Value="{StaticResource WarningBrush}"/>
                </DataTrigger>
                <DataTrigger Binding="{Binding Status}" Value="ERROR">
                    <Setter Property="Foreground" Value="{StaticResource ErrorBrush}"/>
                </DataTrigger>
                <DataTrigger Binding="{Binding Status}" Value="INFO">
                    <Setter Property="Foreground" Value="{StaticResource InfoBrush}"/>
                </DataTrigger>
            </Style.Triggers>
        </Style>

        <Style TargetType="TabItem">
            <Setter Property="Foreground" Value="{StaticResource MutedBrush}"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Padding" Value="12,7"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="TabItem">
                        <Border x:Name="TabBorder" Background="{TemplateBinding Background}" CornerRadius="6" Padding="{TemplateBinding Padding}" Margin="0,0,6,0">
                            <ContentPresenter ContentSource="Header" HorizontalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsSelected" Value="True">
                                <Setter Property="Foreground" Value="{StaticResource TextBrush}"/>
                                <Setter TargetName="TabBorder" Property="Background" Value="#173446"/>
                            </Trigger>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="TabBorder" Property="Background" Value="#142A37"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>

    <Grid Name="RootGrid" Background="{StaticResource AppBackground}">
        <Grid.ColumnDefinitions>
            <ColumnDefinition Width="220"/>
            <ColumnDefinition Width="*"/>
        </Grid.ColumnDefinitions>
        <Grid.RowDefinitions>
            <RowDefinition Height="*"/>
            <RowDefinition Height="30"/>
        </Grid.RowDefinitions>

        <Border Grid.Column="0" Grid.RowSpan="2" Background="{StaticResource SidebarBrush}" BorderBrush="#22303B" BorderThickness="0,0,1,0">
            <Grid>
                <Grid.RowDefinitions>
                    <RowDefinition Height="78"/>
                    <RowDefinition Height="*"/>
                    <RowDefinition Height="Auto"/>
                </Grid.RowDefinitions>
                <StackPanel Margin="18,18,12,8">
                    <TextBlock Text="ZAPRET" FontSize="21" FontWeight="Bold"/>
                    <TextBlock Text="control panel" Foreground="{StaticResource MutedBrush}" FontSize="11" Margin="0,2,0,0"/>
                </StackPanel>

                <StackPanel Grid.Row="1" Margin="0,5,0,8">
                    <Button Name="NavStatus" Tag="0" Style="{StaticResource NavButton}">
                        <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource NavIcon}" Text="&#xE9D9;"/><TextBlock Text="Статус" VerticalAlignment="Center"/></StackPanel>
                    </Button>
                    <Button Name="NavSettings" Tag="1" Style="{StaticResource NavButton}">
                        <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource NavIcon}" Text="&#xE713;"/><TextBlock Text="Настройки" VerticalAlignment="Center"/></StackPanel>
                    </Button>
                    <Button Name="NavLists" Tag="2" Style="{StaticResource NavButton}">
                        <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource NavIcon}" Text="&#xE8FD;"/><TextBlock Text="Списки" VerticalAlignment="Center"/></StackPanel>
                    </Button>
                    <Button Name="NavStrategy" Tag="3" Style="{StaticResource NavButton}">
                        <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource NavIcon}" Text="&#xE943;"/><TextBlock Text="Стратегии" VerticalAlignment="Center"/></StackPanel>
                    </Button>
                    <Button Name="NavTools" Tag="4" Style="{StaticResource NavButton}">
                        <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource NavIcon}" Text="&#xE90F;"/><TextBlock Text="Диагностика" VerticalAlignment="Center"/></StackPanel>
                    </Button>
                    <Button Name="NavUpdates" Tag="5" Style="{StaticResource NavButton}" Margin="8,18,8,2">
                        <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource NavIcon}" Text="&#xE896;"/><TextBlock Text="Обновления" VerticalAlignment="Center"/></StackPanel>
                    </Button>
                </StackPanel>

                <Button Name="BtnVersion" Grid.Row="2" Height="48" Margin="12" Style="{StaticResource ButtonBase}" Background="#151E27" BorderBrush="#2E3C49">
                    <StackPanel Orientation="Horizontal" HorizontalAlignment="Center">
                        <Viewbox Width="20" Height="20" Margin="0,0,9,0">
                            <Path Name="GithubLogo" Fill="#E7EDF3" Data="M12 .297C5.37.297 0 5.67 0 12.297c0 5.303 3.438 9.8 8.205 11.385.6.113.82-.258.82-.577 0-.285-.01-1.04-.015-2.04-3.338.724-4.042-1.61-4.042-1.61C4.422 18.07 3.633 17.7 3.633 17.7c-1.087-.744.084-.729.084-.729 1.205.084 1.838 1.236 1.838 1.236 1.07 1.835 2.809 1.305 3.495.998.108-.776.418-1.305.762-1.605-2.665-.3-5.466-1.332-5.466-5.93 0-1.31.467-2.38 1.235-3.22-.135-.303-.54-1.523.105-3.176 0 0 1.005-.322 3.3 1.23a11.5 11.5 0 0 1 3-.405c1.02.005 2.04.138 3 .405 2.28-1.552 3.285-1.23 3.285-1.23.645 1.653.24 2.873.12 3.176.765.84 1.23 1.91 1.23 3.22 0 4.61-2.805 5.625-5.475 5.92.42.36.81 1.096.81 2.22 0 1.606-.015 2.896-.015 3.286 0 .315.21.69.825.57C20.565 22.092 24 17.592 24 12.297 24 5.67 18.627.297 12 .297z"/>
                        </Viewbox>
                        <TextBlock Name="TxtVersionButton" Text="v..." FontWeight="SemiBold" VerticalAlignment="Center"/>
                    </StackPanel>
                </Button>
            </Grid>
        </Border>

        <TabControl Name="MainTabs" Grid.Column="1" Grid.Row="0" Background="Transparent" BorderThickness="0">
            <TabControl.Resources>
                <Style x:Key="HiddenTabItem" TargetType="TabItem"><Setter Property="Visibility" Value="Collapsed"/></Style>
            </TabControl.Resources>

            <TabItem Header="Статус" Style="{StaticResource HiddenTabItem}">
                <ScrollViewer VerticalScrollBarVisibility="Auto">
                    <StackPanel Margin="24,20,24,20">
                        <TextBlock Text="Статус" FontSize="24" FontWeight="Bold" Margin="0,0,0,16"/>

                        <UniformGrid Columns="3" Margin="0,0,0,12">
                            <Border Style="{StaticResource SmallCard}">
                                <StackPanel><TextBlock Text="Служба" Foreground="{StaticResource MutedBrush}"/><StackPanel Orientation="Horizontal" Margin="0,8,0,0"><Ellipse Name="DotService" Width="8" Height="8" Fill="{StaticResource MutedBrush}" Margin="0,0,8,0"/><TextBlock Name="TxtServiceStatus" Text="..." FontSize="15" FontWeight="SemiBold"/></StackPanel></StackPanel>
                            </Border>
                            <Border Style="{StaticResource SmallCard}">
                                <StackPanel><TextBlock Text="winws / winws2" Foreground="{StaticResource MutedBrush}"/><StackPanel Orientation="Horizontal" Margin="0,8,0,0"><Ellipse Name="DotProcess" Width="8" Height="8" Fill="{StaticResource MutedBrush}" Margin="0,0,8,0"/><TextBlock Name="TxtProcessStatus" Text="..." FontSize="15" FontWeight="SemiBold"/></StackPanel></StackPanel>
                            </Border>
                            <Border Style="{StaticResource Card}" Margin="0">
                                <StackPanel>
                                    <TextBlock Text="Стратегия" Foreground="{StaticResource MutedBrush}"/>
                                    <Grid Margin="0,8,0,0">
                                        <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                                        <Ellipse Name="DotStrategy" Width="8" Height="8" Fill="{StaticResource MutedBrush}" Margin="0,0,8,0" VerticalAlignment="Center"/>
                                        <TextBlock Grid.Column="1" Name="TxtStrategyStatus" Text="..." FontSize="13" FontWeight="SemiBold" TextTrimming="CharacterEllipsis" ToolTip="{Binding Text, RelativeSource={RelativeSource Self}}"/>
                                    </Grid>
                                </StackPanel>
                            </Border>
                        </UniformGrid>

                        <Border Style="{StaticResource Card}">
                            <Grid>
                                <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                                <StackPanel Margin="0,0,14,0">
                                    <TextBlock Text="SERVICE" FontSize="15" FontWeight="SemiBold"/>
                                    <TextBlock Text="Выберите стратегию для установки или управления службой." Foreground="{StaticResource MutedBrush}" Margin="0,3,0,10"/>
                                    <ComboBox Name="CmbStrategies" ItemTemplate="{StaticResource StrategyNameTemplate}" TextSearch.TextPath="DisplayName" Width="330" HorizontalAlignment="Left"/>
                                </StackPanel>
                                <WrapPanel Grid.Column="1" VerticalAlignment="Bottom" MaxWidth="440">
                                    <Button Name="BtnInstall" Style="{StaticResource PrimaryButton}" Content="Установить"/>
                                    <Button Name="BtnRestart" Style="{StaticResource ButtonBase}" Content="Перезапустить"/>
                                    <Button Name="BtnRemove" Style="{StaticResource DangerButton}" Content="Удалить"/>
                                </WrapPanel>
                            </Grid>
                        </Border>

                        <Border Style="{StaticResource Card}">
                            <StackPanel>
                                <TextBlock Text="Применённые режимы" FontSize="15" FontWeight="SemiBold"/>
                                <WrapPanel Margin="0,10,0,0">
                                    <Border Background="#102A30" BorderBrush="#1F6573" BorderThickness="1" CornerRadius="7" Padding="10,7" Margin="0,0,8,8"><StackPanel><TextBlock Text="GAME FILTER" Foreground="{StaticResource MutedBrush}" FontSize="10"/><TextBlock Name="TxtStatusGameFilter" Text="..." FontWeight="SemiBold" Margin="0,2,0,0"/></StackPanel></Border>
                                    <Border Background="#102A30" BorderBrush="#1F6573" BorderThickness="1" CornerRadius="7" Padding="10,7" Margin="0,0,8,8"><StackPanel><TextBlock Text="IPSET FILTER" Foreground="{StaticResource MutedBrush}" FontSize="10"/><TextBlock Name="TxtStatusIpset" Text="..." FontWeight="SemiBold" Margin="0,2,0,0"/></StackPanel></Border>
                                    <Border Background="#102A30" BorderBrush="#1F6573" BorderThickness="1" CornerRadius="7" Padding="10,7" Margin="0,0,8,8"><StackPanel><TextBlock Text="AUTO UPDATE" Foreground="{StaticResource MutedBrush}" FontSize="10"/><TextBlock Name="TxtStatusUpdateCheck" Text="..." FontWeight="SemiBold" Margin="0,2,0,0"/></StackPanel></Border>
                                    <Border Background="#102A30" BorderBrush="#1F6573" BorderThickness="1" CornerRadius="7" Padding="10,7" Margin="0,0,8,8"><StackPanel><TextBlock Text="DISCORD FAKE" Foreground="{StaticResource MutedBrush}" FontSize="10"/><TextBlock Name="TxtStatusDiscordFake" Text="..." FontWeight="SemiBold" Margin="0,2,0,0"/></StackPanel></Border>
                                    <Border Background="#102A30" BorderBrush="#1F6573" BorderThickness="1" CornerRadius="7" Padding="10,7" Margin="0,0,8,8"><StackPanel><TextBlock Text="GAME FAKE" Foreground="{StaticResource MutedBrush}" FontSize="10"/><TextBlock Name="TxtStatusGameFake" Text="..." FontWeight="SemiBold" Margin="0,2,0,0"/></StackPanel></Border>
                                </WrapPanel>
                            </StackPanel>
                        </Border>

                        <Border Style="{StaticResource Card}">
                            <Grid>
                                <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                                <StackPanel>
                                    <TextBlock Text="Ручной запуск" FontSize="15" FontWeight="SemiBold"/>
                                    <TextBlock Name="TxtManualDescription" Text="Запуск выбранной стратегии без установки службы." Foreground="{StaticResource MutedBrush}" Margin="0,3,0,0" TextWrapping="Wrap"/>
                                </StackPanel>
                                <WrapPanel Grid.Column="1" VerticalAlignment="Center">
                                    <Button Name="BtnStartStandalone" Style="{StaticResource ButtonBase}" Content="Запустить"/>
                                    <Button Name="BtnStopStandalone" Style="{StaticResource ButtonBase}" Content="Остановить"/>
                                </WrapPanel>
                            </Grid>
                        </Border>

                        <Grid>
                            <Button Name="BtnRefresh" Style="{StaticResource ButtonBase}" Content="Обновить" HorizontalAlignment="Right" Margin="0,0,0,0"/>
                        </Grid>
                    </StackPanel>
                </ScrollViewer>
            </TabItem>

            <TabItem Header="Настройки" Style="{StaticResource HiddenTabItem}">
                <ScrollViewer VerticalScrollBarVisibility="Auto">
                    <StackPanel Margin="24,20,24,20">
                        <TextBlock Text="Настройки" FontSize="24" FontWeight="Bold" Margin="0,0,0,16"/>

                        <Border Style="{StaticResource Card}">
                            <Grid><Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="260"/></Grid.ColumnDefinitions>
                                <StackPanel Margin="0,0,20,0" VerticalAlignment="Center">
                                    <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                        <TextBlock Text="Game Filter" FontSize="15" FontWeight="SemiBold" VerticalAlignment="Center"/>
                                        <TextBlock Style="{StaticResource InfoIcon}" Text="🛈" Tag="Режим предназначен для игр и других сервисов, использующих TCP и UDP на портах выше 1023.&#10;&#10;disabled — игровые порты отключены.&#10;TCP + UDP — включены оба протокола.&#10;TCP — включён только TCP.&#10;UDP — включён только UDP.&#10;&#10;Выберите нужный режим и нажмите «Применить изменения». Все выбранные параметры будут записаны одной операцией, после чего активная стратегия перезапустится один раз."/>
                                    </StackPanel>
                                </StackPanel>
                                <ComboBox Name="CmbGameFilter" Grid.Column="1" SelectedValuePath="Tag" VerticalAlignment="Center"><ComboBoxItem Tag="disabled">disabled</ComboBoxItem><ComboBoxItem Tag="all">TCP + UDP</ComboBoxItem><ComboBoxItem Tag="tcp">TCP</ComboBoxItem><ComboBoxItem Tag="udp">UDP</ComboBoxItem></ComboBox>
                            </Grid>
                        </Border>

                        <Border Style="{StaticResource Card}">
                            <StackPanel>
                                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                    <TextBlock Text="Порты Game Filter" FontSize="15" FontWeight="SemiBold"/>
                                    <TextBlock Style="{StaticResource InfoIcon}" Text="🛈" Tag="Задаёт порты, для которых Game Filter применяет выбранную стратегию к игровому и другому трафику. Диапазоны TCP и UDP настраиваются отдельно.&#10;&#10;По умолчанию: 1024-65535. Можно указать порты и диапазоны через запятую, например 443,1024-1934,1936-65535. Допустимы значения от 1 до 65535.&#10;&#10;Используются только диапазоны протоколов, включённых в Game Filter. При disabled значения сохраняются для последующего включения.&#10;&#10;Нажмите «Применить изменения», чтобы записать настройки и перезапустить активную стратегию."/>
                                </StackPanel>
                                <Grid Margin="0,12,0,0"><Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
                                    <StackPanel Margin="0,0,10,0"><TextBlock Text="TCP" Margin="0,0,0,6"/><TextBox Name="TxtGameTCPRange" Text="1024-65535" MaxLength="512"/></StackPanel>
                                    <StackPanel Grid.Column="1" Margin="10,0,0,0"><TextBlock Text="UDP" Margin="0,0,0,6"/><TextBox Name="TxtGameUDPRange" Text="1024-65535" MaxLength="512"/></StackPanel>
                                </Grid>
                            </StackPanel>
                        </Border>

                        <Border Style="{StaticResource Card}">
                            <Grid><Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="260"/></Grid.ColumnDefinitions>
                                <StackPanel Margin="0,0,20,0" VerticalAlignment="Center">
                                    <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                        <TextBlock Text="YouTube WS" FontSize="15" FontWeight="SemiBold"/>
                                        <TextBlock Style="{StaticResource InfoIcon}" Text="🛈" Tag="Дополнительная обработка TCP-соединений к googlevideo.com — серверам, с которых YouTube загружает видео. Использует настройку TCP-окна и обработку начала TLS-соединения.&#10;&#10;disabled — дополнительная обработка выключена.&#10;ws-disorder — разделение и изменение порядка фрагментов ClientHello; штатный режим при отсутствии настройки.&#10;ws-disorder2 — другой набор точек разделения.&#10;ws-fake — добавление fake-пакета вместе с разделением и изменением порядка фрагментов.&#10;&#10;Если видео не загружается или зависает, можно попробовать другой режим. Нажмите «Применить изменения» для перезапуска активной стратегии."/>
                                    </StackPanel>
                                </StackPanel>
                                <ComboBox Name="CmbYoutubeWS" Grid.Column="1" SelectedValuePath="Tag" VerticalAlignment="Center"><ComboBoxItem Tag="disabled">disabled</ComboBoxItem><ComboBoxItem Tag="ws-fake">ws-fake</ComboBoxItem><ComboBoxItem Tag="ws-disorder">ws-disorder</ComboBoxItem><ComboBoxItem Tag="ws-disorder2">ws-disorder2</ComboBoxItem></ComboBox>
                            </Grid>
                        </Border>

                        <Border Style="{StaticResource Card}">
                            <Grid><Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="260"/></Grid.ColumnDefinitions>
                                <StackPanel Margin="0,0,20,0" VerticalAlignment="Center">
                                    <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                        <TextBlock Text="IPSet Filter" FontSize="15" FontWeight="SemiBold" VerticalAlignment="Center"/>
                                        <TextBlock Style="{StaticResource InfoIcon}" Text="🛈" Tag="Режим управляет фильтрацией IP-адресов и подсетей из файла ipset-all.txt.&#10;&#10;none — IPSet-фильтрация отключена.&#10;loaded — фильтруются адреса из списка.&#10;any — фильтруется любой IP-адрес.&#10;&#10;Режим any предназначен прежде всего для тестирования и может затронуть обычные сайты. После выбора нажмите «Применить изменения»."/>
                                    </StackPanel>
                                </StackPanel>
                                <ComboBox Name="CmbIpsetMode" Grid.Column="1" SelectedValuePath="Tag" VerticalAlignment="Center"><ComboBoxItem Tag="loaded">loaded</ComboBoxItem><ComboBoxItem Tag="none">none</ComboBoxItem><ComboBoxItem Tag="any">any</ComboBoxItem></ComboBox>
                            </Grid>
                        </Border>

                        <Border Style="{StaticResource Card}">
                            <Grid><Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="190"/></Grid.ColumnDefinitions>
                                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                    <TextBlock Text="Auto-Update Check" FontSize="15" FontWeight="SemiBold" VerticalAlignment="Center"/>
                                    <TextBlock Style="{StaticResource InfoIcon}" Text="🛈" Tag="Автоматически проверяет наличие новых релизов zapret-discord-youtube при запуске интерфейса.&#10;&#10;Обновление устанавливается только после подтверждения пользователя."/>
                                </StackPanel>
                                <CheckBox Name="ChkUpdateCheck" Grid.Column="1" Style="{StaticResource Switch}" VerticalAlignment="Center" HorizontalAlignment="Right"/>
                            </Grid>
                        </Border>

                        <Border Style="{StaticResource Card}">
                            <StackPanel>
                                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                    <TextBlock Text="Replace active fakes" FontSize="15" FontWeight="SemiBold" VerticalAlignment="Center"/>
                                    <TextBlock Style="{StaticResource InfoIcon}" Text="🛈" Tag="Заменяет используемый fake-файл на другой файл из папки bin.&#10;&#10;Fake-файл содержит данные, которые движок zapret отправляет при обработке трафика, чтобы затруднить распознавание соединения системой DPI.&#10;&#10;Выберите варианты для Discord и Game Filter, затем нажмите общую кнопку «Применить изменения». Можно изменить один параметр или несколько сразу. Изменение действует для последующих запусков стратегии.&#10;&#10;Если голосовые каналы, игра или нужный сервис по-прежнему не работают, появляются обрывы либо результат диагностики не улучшился, попробуйте другой fake-файл или верните предыдущий вариант."/>
                                </StackPanel>
                                <Grid Margin="0,12,0,0"><Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
                                    <StackPanel Margin="0,0,10,0"><TextBlock Text="Discord" Margin="0,0,0,6"/><ComboBox Name="CmbDiscordFake" DisplayMemberPath="Name"/></StackPanel>
                                    <StackPanel Grid.Column="1" Margin="10,0,0,0"><TextBlock Text="Game Filter" Margin="0,0,0,6"/><ComboBox Name="CmbGameFake" DisplayMemberPath="Name"/></StackPanel>
                                </Grid>
                            </StackPanel>
                        </Border>

                        <Grid Margin="0,2,0,0">
                            <Button Name="BtnApplySettings" Style="{StaticResource PrimaryButton}" Content="Применить изменения" HorizontalAlignment="Right" IsEnabled="False"/>
                        </Grid>
                    </StackPanel>
                </ScrollViewer>
            </TabItem>

            <TabItem Header="Списки" Style="{StaticResource HiddenTabItem}">
                <Grid Margin="24,20,24,20">
                    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
                    <StackPanel Grid.Row="0">
                        <TextBlock Text="Списки" FontSize="24" FontWeight="Bold" Margin="0,0,0,14"/>
                    </StackPanel>
                    <Grid Grid.Row="1" Margin="0,0,0,10">
                        <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                        <ComboBox Name="CmbListFiles"/>
                        <TextBlock Name="TxtListInfo" Grid.Column="1" Style="{StaticResource InfoIcon}" Text="🛈" Margin="10,0,4,0" Tag="Выберите список, чтобы увидеть описание."/>
                    </Grid>
                    <TextBox Name="TxtListEditor" Grid.Row="2" AcceptsReturn="True" AcceptsTab="True" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto" FontSize="11.5"/>
                    <WrapPanel Grid.Row="3" Margin="0,10,0,0"><Button Name="BtnSaveList" Style="{StaticResource PrimaryButton}" Content="Сохранить"/><Button Name="BtnReloadList" Style="{StaticResource ButtonBase}" Content="Перечитать"/><Button Name="BtnOpenListsFolder" Style="{StaticResource ButtonBase}" Content="Открыть папку"/></WrapPanel>
                </Grid>
            </TabItem>

            <TabItem Header="Стратегии" Style="{StaticResource HiddenTabItem}">
                <Grid Margin="24,20,24,20">
                    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
                    <StackPanel Grid.Row="0"><TextBlock Text="Стратегии" FontSize="24" FontWeight="Bold" Margin="0,0,0,14"/></StackPanel>
                    <ComboBox Name="CmbEditorStrategy" Grid.Row="1" ItemTemplate="{StaticResource StrategyNameTemplate}" TextSearch.TextPath="DisplayName" Margin="0,0,0,10"/>
                    <TextBox Name="TxtStrategyArgs" Grid.Row="2" AcceptsReturn="True" AcceptsTab="True" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto" FontFamily="Consolas" FontSize="11.5" TextWrapping="NoWrap" SpellCheck.IsEnabled="False"/>
                    <Grid Grid.Row="3" Visibility="Collapsed">
                        <TextBlock Name="TxtStrategyValidationStatus"/>
                        <TextBlock Name="TxtStrategyCaretStatus"/>
                    </Grid>
                    <Grid Grid.Row="4" Margin="0,10,0,0">
                        <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                        <StackPanel Grid.Column="0" Orientation="Horizontal">
                            <Button Name="BtnSaveStrategy" Style="{StaticResource EditorSaveButton}" Content="Записать изменения" IsEnabled="False"/>
                            <Button Name="BtnReloadStrategy" Style="{StaticResource ButtonBase}" Content="Отменить изменения" IsEnabled="False"/>
                            <Button Name="BtnSaveStrategyAs" Style="{StaticResource ButtonBase}" Content="Сохранить как новую" IsEnabled="False"/>
                        </StackPanel>
                        <Button Name="BtnOpenBackups" Grid.Column="2" Style="{StaticResource ButtonBase}" Content="Резервные копии" HorizontalAlignment="Right"/>
                    </Grid>
                </Grid>
            </TabItem>

            <TabItem Header="Диагностика" Style="{StaticResource HiddenTabItem}">
                <Grid Margin="24,20,24,20">
                    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="112"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
                    <StackPanel Grid.Row="0"><TextBlock Text="Диагностика" FontSize="24" FontWeight="Bold" Margin="0,0,0,14"/></StackPanel>

                    <Border Grid.Row="1" Style="{StaticResource Card}">
                        <Grid>
                            <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
                            <TextBlock Name="TxtCheckedProfile" Visibility="Collapsed" Text="..."/>

                            <Grid Grid.Row="0" Margin="0,0,0,12">
                                <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
                                <StackPanel Grid.Column="0" Orientation="Horizontal" Margin="0,0,12,0" VerticalAlignment="Center">
                                    <Button Name="BtnFullDiagnostics" Style="{StaticResource PrimaryButton}" Content="Полная диагностика"/>
                                    <TextBlock Style="{StaticResource InfoIcon}" Text="🛈" Tag="Запускает системную диагностику.&#10;&#10;После неё выполняется сетевая диагностика текущего режима.&#10;&#10;Все стратегии эта кнопка не перебирает."/>
                                </StackPanel>
                                <StackPanel Grid.Column="1" Orientation="Horizontal" Margin="0,0,12,0" VerticalAlignment="Center">
                                    <Button Name="BtnCurrentTests" Style="{StaticResource ButtonBase}" Content="Сетевая диагностика"/>
                                    <TextBlock Style="{StaticResource InfoIcon}" Text="🛈" Tag="Проверяет цели из utils\targets.txt без переключения стратегии.&#10;&#10;Измеряются DNS, TCP, HTTP/TLS, задержка и потери.&#10;&#10;Если zapret не запущен, проверяется обычное соединение без обхода."/>
                                </StackPanel>
                                <StackPanel Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center">
                                    <Button Name="BtnSystemChecks" Style="{StaticResource ButtonBase}" Content="Системная диагностика"/>
                                    <TextBlock Style="{StaticResource InfoIcon}" Text="🛈" Tag="Проверяет окружение Windows и компоненты zapret.&#10;&#10;Включает права администратора, BFE, TCP timestamps, winws, WinDivert, curl, прокси, VPN, Secure DNS, hosts и конфликтующие программы.&#10;&#10;Сетевые цели при этом не тестируются."/>
                                </StackPanel>
                            </Grid>

                            <Grid Grid.Row="1">
                                <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                                <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
                                <TextBlock Grid.Row="0" Text="Стратегия для проверки" Foreground="{StaticResource MutedBrush}" Margin="0,0,0,5"/>
                                <ComboBox Name="CmbTestStrategy" Grid.Row="1" ItemTemplate="{StaticResource StrategyNameTemplate}" TextSearch.TextPath="DisplayName" Margin="0,0,12,0"/>
                                <StackPanel Grid.Row="1" Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center"><Button Name="BtnSelectedTests" Style="{StaticResource ButtonBase}" Content="Проверить" Height="36" Margin="0,0,8,0"/><TextBlock Style="{StaticResource InfoIcon}" Text="🛈" Tag="Временно применяет выбранную BAT-стратегию.&#10;&#10;Затем проверяет сетевые цели и собирает показатели задержки и доступности.&#10;&#10;После завершения исходная конфигурация восстанавливается."/></StackPanel>
                                <StackPanel Grid.Row="1" Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center" Margin="8,0,0,0"><Button Name="BtnCompareStrategies" Style="{StaticResource ButtonBase}" Content="Проверить все стратегии" Height="36" Margin="0,0,8,0"/><TextBlock Style="{StaticResource InfoIcon}" Text="🛈" Tag="Сначала быстро проверяет все обнаруженные BAT-стратегии.&#10;&#10;Затем несколько раз перепроверяет лучшие профили с более точными таймаутами и измерениями.&#10;&#10;Рейтинг учитывает доступность, стабильность, Discord, YouTube, задержку, потери и время запуска. Проверку можно остановить."/></StackPanel>
                            </Grid>
                        </Grid>
                    </Border>

                    <TabControl Name="DiagnosticTabs" Grid.Row="2" Background="Transparent" BorderThickness="0">
                        <TabItem Header="Доступ и задержки">
                            <Grid Margin="0,8,0,0">
                                <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
                                <TextBlock Name="TxtDiagnosticSummary" Grid.Row="0" Text="Результаты ещё не запускались." Foreground="{StaticResource MutedBrush}" Margin="2,0,0,8"/>
                                <DataGrid Name="GridNetworkResults" Grid.Row="1">
                                    <DataGrid.Columns>
                                        <DataGridTextColumn Header="Стратегия / режим" Binding="{Binding Profile}" Width="210"/>
                                        <DataGridTextColumn Header="Цель" Binding="{Binding Target}" Width="130"/>
                                        <DataGridTextColumn Header="Хост" Binding="{Binding Host}" Width="*" MinWidth="150"/>
                                        <DataGridTextColumn Header="DNS" Binding="{Binding DNS}" Width="55"/>
                                        <DataGridTextColumn Header="TCP" Binding="{Binding TCP}" Width="55"/>
                                        <DataGridTextColumn Header="HTTP/TLS" Binding="{Binding HttpTls}" Width="78"/>
                                        <DataGridTextColumn Header="Код" Binding="{Binding HttpCode}" Width="48"/>
                                        <DataGridTextColumn Header="RTT avg" Binding="{Binding AvgRttMs}" Width="66"/>
                                        <DataGridTextColumn Header="Loss %" Binding="{Binding LossPercent}" Width="58"/>
                                        <DataGridTextColumn Header="Статус" Binding="{Binding Status}" Width="74" ElementStyle="{StaticResource DiagnosticStatusText}"/>
                                    </DataGrid.Columns>
                                </DataGrid>
                            </Grid>
                        </TabItem>
                        <TabItem Header="Рейтинг стратегий">
                            <Grid Margin="0,8,0,0">
                                <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
                                <TextBlock Name="TxtBestStrategy" Grid.Row="0" Text="Для рейтинга запустите проверку всех стратегий." Foreground="{StaticResource MutedBrush}" Margin="2,0,0,8" TextWrapping="Wrap"/>
                                <DataGrid Name="GridStrategyRanking" Grid.Row="1" HorizontalScrollBarVisibility="Auto">
                                    <DataGrid.Columns>
                                        <DataGridTextColumn Header="#" Binding="{Binding Rank}" Width="38"/>
                                        <DataGridTextColumn Header="Стратегия" Binding="{Binding Strategy}" Width="230"/>
                                        <DataGridTextColumn Header="Этап" Binding="{Binding Stage}" Width="68"/>
                                        <DataGridTextColumn Header="Успех %" Binding="{Binding SuccessPercent}" Width="70"/>
                                        <DataGridTextColumn Header="Стабильность %" Binding="{Binding StabilityPercent}" Width="100"/>
                                        <DataGridTextColumn Header="OK" Binding="{Binding OK}" Width="42"/>
                                        <DataGridTextColumn Header="PARTIAL" Binding="{Binding Partial}" Width="60"/>
                                        <DataGridTextColumn Header="FAIL" Binding="{Binding Fail}" Width="45"/>
                                        <DataGridTextColumn Header="RTT" Binding="{Binding AvgRttMs}" Width="58"/>
                                        <DataGridTextColumn Header="Потери %" Binding="{Binding AvgLossPercent}" Width="68"/>
                                        <DataGridTextColumn Header="Запуск ms" Binding="{Binding StartupMs}" Width="76"/>
                                        <DataGridTextColumn Header="Оценка" Binding="{Binding Score}" Width="64"/>
                                    </DataGrid.Columns>
                                </DataGrid>
                                <Button Name="BtnApplyBestStrategy" Grid.Row="2" Margin="0,10,0,0" Style="{StaticResource PrimaryButton}" Content="Применить лучшую стратегию" HorizontalAlignment="Left" IsEnabled="False"/>
                            </Grid>
                        </TabItem>
                        <TabItem Header="Системная диагностика">
                            <Grid Margin="0,8,0,0">
                                <DataGrid Name="GridSystemResults">
                                    <DataGrid.Columns>
                                        <DataGridTextColumn Header="Проверка" Binding="{Binding Check}" Width="220"/>
                                        <DataGridTextColumn Header="Статус" Binding="{Binding Status}" Width="80" ElementStyle="{StaticResource DiagnosticStatusText}"/>
                                        <DataGridTextColumn Header="Подробности" Binding="{Binding Details}" Width="*" ElementStyle="{StaticResource DiagnosticDetailsText}"/>
                                    </DataGrid.Columns>
                                </DataGrid>
                            </Grid>
                        </TabItem>
                    </TabControl>

                    <TextBox Name="TxtDiagnosticLog" Grid.Row="3" Margin="0,10,0,0" IsReadOnly="True" AcceptsReturn="True" VerticalScrollBarVisibility="Auto" FontSize="10.5" TextWrapping="Wrap"/>
                    <Grid Grid.Row="4" Margin="0,10,0,0">
                        <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                        <Button Name="BtnStopDiagnostics" Grid.Column="0" Style="{StaticResource DangerButton}" Content="Остановить" HorizontalAlignment="Left" IsEnabled="False"/>
                        <Button Name="BtnOpenLogs" Grid.Column="1" Margin="8,0,0,8" Style="{StaticResource ButtonBase}" Content="Открыть логи" HorizontalAlignment="Left"/>
                        <Button Name="BtnClearResults" Grid.Column="3" Style="{StaticResource ButtonBase}" Content="Очистить" HorizontalAlignment="Right"/>
                    </Grid>
                </Grid>
            </TabItem>

            <TabItem Header="Обновления" Style="{StaticResource HiddenTabItem}">
                <Grid Margin="24,20,24,20">
                    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
                    <StackPanel Grid.Row="0"><TextBlock Text="Обновления" FontSize="24" FontWeight="Bold" Margin="0,0,0,14"/></StackPanel>
                    <DockPanel Grid.Row="1" Margin="0,0,0,8" LastChildFill="True">
                        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="16,0,0,0">
                            <Button Name="BtnCheckUiVersion" Style="{StaticResource ButtonBase}" Content="Версия UI"/>
                            <Button Name="BtnCheckVersion" Style="{StaticResource ButtonBase}" Content="Версия ZAPRET" Margin="0,0,0,8"/>
                        </StackPanel>
                        <WrapPanel>
                            <Button Name="BtnUpdateIpset" Style="{StaticResource PrimaryButton}" Content="Обновить IPSet List"/>
                            <Button Name="BtnHostsUpdate" Style="{StaticResource ButtonBase}" Content="Обновить Hosts File"/>
                            <Button Name="BtnHostsReset" Style="{StaticResource ButtonBase}" Content="Сбросить Hosts File"/>
                        </WrapPanel>
                    </DockPanel>
                    <TextBox Name="TxtUpdateOutput" Grid.Row="2" IsReadOnly="True" AcceptsReturn="True" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto" FontSize="11.5"/>
                </Grid>
            </TabItem>
        </TabControl>

        <Canvas Name="InfoOverlay" Grid.ColumnSpan="2" Grid.RowSpan="2" IsHitTestVisible="False" ClipToBounds="True" Panel.ZIndex="1000">
            <Border Name="InfoPopup" Width="390" Visibility="Collapsed" Opacity="0"
                    Background="#111922" BorderBrush="#315166" BorderThickness="1"
                    CornerRadius="9" Padding="13,11">
                <Border.Effect>
                    <DropShadowEffect Color="#000000" BlurRadius="14" ShadowDepth="3" Opacity="0.55"/>
                </Border.Effect>
                <TextBlock Name="TxtInfoPopup" Foreground="{StaticResource TextBrush}" FontSize="11"
                           TextWrapping="Wrap" LineHeight="18"/>
            </Border>
        </Canvas>

        <Border Grid.Column="1" Grid.Row="1" Background="#0D1319" BorderBrush="#22303B" BorderThickness="0,1,0,0">
            <Grid Margin="12,0"><Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions><TextBlock Name="TxtStatusBar" VerticalAlignment="Center" Foreground="{StaticResource MutedBrush}" FontSize="10.5" Text="Готово"/><ProgressBar Name="BusyBar" Grid.Column="1" Width="120" Height="3" IsIndeterminate="True" Visibility="Collapsed" VerticalAlignment="Center"/></Grid>
        </Border>
    </Grid>
</Window>
'@

$reader = New-Object System.Xml.XmlNodeReader -ArgumentList $xaml
$window = [Windows.Markup.XamlReader]::Load($reader)

# Увеличенный начальный размер ограничен доступной областью экрана.
$workArea = [System.Windows.SystemParameters]::WorkArea
$window.MinWidth = [Math]::Min($window.MinWidth, $workArea.Width)
$window.MinHeight = [Math]::Min($window.MinHeight, $workArea.Height)
$window.Width = [Math]::Min($window.Width, $workArea.Width)
$window.Height = [Math]::Min($window.Height, $workArea.Height)

function Find-Control([string]$Name) { $window.FindName($Name) }
function Get-Brush([string]$Name) { $window.Resources[$Name] }

$mainTabs = Find-Control 'MainTabs'
$statusBar = Find-Control 'TxtStatusBar'
$busyBar = Find-Control 'BusyBar'
$cmbStrategies = Find-Control 'CmbStrategies'
$cmbEditorStrategy = Find-Control 'CmbEditorStrategy'
$cmbTestStrategy = Find-Control 'CmbTestStrategy'
$cmbGameFilter = Find-Control 'CmbGameFilter'
$txtGameTCPRange = Find-Control 'TxtGameTCPRange'
$txtGameUDPRange = Find-Control 'TxtGameUDPRange'
$cmbYoutubeWS = Find-Control 'CmbYoutubeWS'
$cmbIpsetMode = Find-Control 'CmbIpsetMode'
$chkUpdateCheck = Find-Control 'ChkUpdateCheck'
$cmbDiscordFake = Find-Control 'CmbDiscordFake'
$cmbGameFake = Find-Control 'CmbGameFake'
$btnApplySettings = Find-Control 'BtnApplySettings'
$cmbListFiles = Find-Control 'CmbListFiles'
$txtListEditor = Find-Control 'TxtListEditor'
$txtStrategyArgs = Find-Control 'TxtStrategyArgs'
$btnSaveStrategy = Find-Control 'BtnSaveStrategy'
$btnReloadStrategy = Find-Control 'BtnReloadStrategy'
$btnSaveStrategyAs = Find-Control 'BtnSaveStrategyAs'
$txtStrategyValidationStatus = Find-Control 'TxtStrategyValidationStatus'
$txtStrategyCaretStatus = Find-Control 'TxtStrategyCaretStatus'
$txtUpdateOutput = Find-Control 'TxtUpdateOutput'
$txtDiagnosticLog = Find-Control 'TxtDiagnosticLog'
$gridNetwork = Find-Control 'GridNetworkResults'
$gridSystem = Find-Control 'GridSystemResults'
$gridRanking = Find-Control 'GridStrategyRanking'
$diagnosticTabs = Find-Control 'DiagnosticTabs'
$txtBestStrategy = Find-Control 'TxtBestStrategy'
$txtListInfo = Find-Control 'TxtListInfo'
$btnInstall = Find-Control 'BtnInstall'
$btnRestart = Find-Control 'BtnRestart'
$btnRemove = Find-Control 'BtnRemove'
$btnStartManual = Find-Control 'BtnStartStandalone'
$btnStopManual = Find-Control 'BtnStopStandalone'
$btnStopDiagnostics = Find-Control 'BtnStopDiagnostics'
$btnApplyBestStrategy = Find-Control 'BtnApplyBestStrategy'
$btnOpenLogs = Find-Control 'BtnOpenLogs'
$txtManualDescription = Find-Control 'TxtManualDescription'
$rootGrid = Find-Control 'RootGrid'
$infoOverlay = Find-Control 'InfoOverlay'
$infoPopup = Find-Control 'InfoPopup'
$txtInfoPopup = Find-Control 'TxtInfoPopup'
$script:VersionStatus = $null
$script:RefreshingControls = $false
$script:VersionWorker = $null
$script:UiActionInProgress = $false
$script:CloseAfterDiagnostics = $false
$script:SettingsSnapshot = @()
$script:ListFingerprint = $null
$script:ListOriginalText = ''
$script:ListLoadedPath = $null
$script:ListLoadedName = $null
$script:ListSelectionGuard = $false
$script:StrategyEditorFingerprint = $null
$script:SettingsDirty = $false
$script:StrategyEditorLoading = $false
$script:StrategyEditorOriginalText = ''
$script:StrategyEditorSelectedItem = $null
$script:StrategySelectionGuard = $false
$script:StrategyFindText = ''
$script:ListLookup = @{}
$script:BestStrategyName = $null
$script:BestStrategyPath = $null
$script:CurrentZapretState = $null
$script:ActiveGameFilterMode = $null
$script:ActiveGameTCPRange = '1024-65535'
$script:ActiveGameUDPRange = '1024-65535'
$script:ActiveYoutubeWSMode = $null
$script:ActiveIpsetMode = $null
$script:ActiveUpdateCheckEnabled = $false
$script:ActiveDiscordFakeName = $null
$script:ActiveGameFakeName = $null
$script:ActiveDiscordFakeFingerprint = $null
$script:ActiveGameFakeFingerprint = $null
$script:FakeFingerprintByPath = @{}

$stateBase = if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } elseif ($env:APPDATA) { $env:APPDATA } else { $env:TEMP }
$stateRoot = Join-Path $stateBase 'ZapretUI'
$configPath = Join-Path $stateRoot 'ui-state.json'
$legacyConfigPath = Join-Path $PSScriptRoot 'config\zapret-ui.json'
$script:Preferences = [ordered]@{ LastStrategy=''; LastList='' }
$stateReadPath = if (Test-Path -LiteralPath $configPath) { $configPath } elseif (Test-Path -LiteralPath $legacyConfigPath) { $legacyConfigPath } else { $null }
if ($stateReadPath) {
    try {
        $loaded = Get-Content -LiteralPath $stateReadPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($loaded.LastStrategy) { $script:Preferences.LastStrategy = [string]$loaded.LastStrategy }
        if ($loaded.LastList) { $script:Preferences.LastList = [string]$loaded.LastList }
    } catch {}
}

function Save-Preferences {
    if (-not (Test-Path -LiteralPath $stateRoot)) { New-Item -ItemType Directory -Path $stateRoot -Force | Out-Null }
    Write-Utf8Text -Path $configPath -Content ($script:Preferences | ConvertTo-Json)
}

function Pump-Ui {
    [System.Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke([action]{}, [System.Windows.Threading.DispatcherPriority]::Background)
}

$script:InfoPopupTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:InfoPopupTimer.Interval = [TimeSpan]::FromMilliseconds(70)
$script:PendingInfoSource = $null
$script:RegisteredInfoIcons = @{}

function Format-InfoPopupText([string]$Text) {
    if ([string]::IsNullOrWhiteSpace($Text)) { return '' }
    $normalized = ($Text -replace "`r`n", "`n" -replace "`r", "`n").Trim()
    if ($normalized -notmatch "`n") {
        $normalized = [regex]::Replace($normalized, '(?<=[.!?])\s+', "`r`n`r`n")
    } else {
        $normalized = $normalized -replace "`n", "`r`n"
    }
    return $normalized
}

function Hide-InfoPopup {
    $script:InfoPopupTimer.Stop()
    $script:PendingInfoSource = $null
    $infoPopup.Visibility = 'Collapsed'
    $infoPopup.Opacity = 0
}

function Show-InfoPopup([System.Windows.FrameworkElement]$Source) {
    if (-not $Source -or [string]::IsNullOrWhiteSpace([string]$Source.Tag)) { return }

    $txtInfoPopup.Text = Format-InfoPopupText ([string]$Source.Tag)
    $infoPopup.Visibility = 'Visible'
    $infoPopup.Opacity = 0
    $measureSize = New-Object System.Windows.Size -ArgumentList 390, ([double]::PositiveInfinity)
    $infoPopup.Measure($measureSize)
    $size = $infoPopup.DesiredSize
    $point = [System.Windows.Input.Mouse]::GetPosition($rootGrid)

    $left = $point.X + 14
    $top = $point.Y + 16
    $maxLeft = [Math]::Max(8, $rootGrid.ActualWidth - $size.Width - 8)
    $maxTop = [Math]::Max(8, $rootGrid.ActualHeight - $size.Height - 8)

    if ($left -gt $maxLeft) { $left = [Math]::Max(8, $point.X - $size.Width - 14) }
    if ($top -gt $maxTop) { $top = [Math]::Max(8, $point.Y - $size.Height - 12) }

    $left = [Math]::Min([Math]::Max(8, $left), $maxLeft)
    $top = [Math]::Min([Math]::Max(8, $top), $maxTop)
    [System.Windows.Controls.Canvas]::SetLeft($infoPopup, $left)
    [System.Windows.Controls.Canvas]::SetTop($infoPopup, $top)
    $infoPopup.Opacity = 1
}

$script:InfoPopupTimer.Add_Tick({
    $script:InfoPopupTimer.Stop()
    if ($script:PendingInfoSource -and $script:PendingInfoSource.IsMouseOver) {
        Show-InfoPopup -Source $script:PendingInfoSource
    }
})

function Register-InfoIcons([System.Windows.DependencyObject]$Parent) {
    if (-not $Parent) { return }
    $count = [System.Windows.Media.VisualTreeHelper]::GetChildrenCount($Parent)
    for ($i = 0; $i -lt $count; $i++) {
        $child = [System.Windows.Media.VisualTreeHelper]::GetChild($Parent, $i)
        if ($child -is [System.Windows.Controls.TextBlock] -and $child.Text -eq '🛈') {
            $key = [System.Runtime.CompilerServices.RuntimeHelpers]::GetHashCode($child)
            if (-not $script:RegisteredInfoIcons.ContainsKey($key)) {
                $script:RegisteredInfoIcons[$key] = $true
                $child.Add_MouseEnter({
                    param($sender, $eventArgs)
                    $script:InfoPopupTimer.Stop()
                    $script:PendingInfoSource = $sender
                    $script:InfoPopupTimer.Start()
                })
                $child.Add_MouseLeave({ param($sender, $eventArgs) Hide-InfoPopup })
            }
        }
        Register-InfoIcons -Parent $child
    }
}

function Set-Status([string]$Message, [bool]$Busy=$false) {
    $statusBar.Text = $Message
    $busyBar.Visibility = if ($Busy) { 'Visible' } else { 'Collapsed' }
    $window.Cursor = if ($Busy) { [System.Windows.Input.Cursors]::Wait } else { [System.Windows.Input.Cursors]::Arrow }
}

function Show-Error([string]$Title, [string]$Message) {
    [System.Windows.MessageBox]::Show($window, $Message, $Title, [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Error) | Out-Null
}

function Show-Info([string]$Title, [string]$Message) {
    [System.Windows.MessageBox]::Show($window, $Message, $Title, [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Information) | Out-Null
}

function Invoke-UiAction([string]$Message, [scriptblock]$Action) {
    if ($script:DiagnosticWorker -or $script:UiActionInProgress) {
        Show-Info 'Операция выполняется' 'Дождитесь завершения текущей операции или остановите диагностику.'
        return
    }
    $script:UiActionInProgress = $true
    Write-ZapretUiLog -Category 'UI' -Message ("Начало операции: $Message") | Out-Null
    try {
        Set-Status $Message $true
        & $Action
        Set-Status 'Готово' $false
        Write-ZapretUiLog -Category 'UI' -Message ("Операция завершена: $Message") | Out-Null
    } catch {
        Write-ZapretUiLog -Level 'ERROR' -Category 'UI' -Message ("Ошибка операции '$Message': $($_.Exception.Message)") | Out-Null
        Show-Error 'Ошибка' $_.Exception.Message
        Set-Status ('Ошибка: ' + $_.Exception.Message) $false
    } finally { $script:UiActionInProgress = $false }
}

function Get-SelectedStrategy([System.Windows.Controls.ComboBox]$Combo) {
    if (-not $Combo.SelectedItem) { throw 'Выберите стратегию.' }
    $Combo.SelectedItem
}

function Select-ComboItemByName([System.Windows.Controls.ComboBox]$Combo, [string]$Name) {
    if (-not $Name) { return }
    foreach ($item in $Combo.Items) { if ($item.Name -eq $Name) { $Combo.SelectedItem = $item; break } }
}

function Get-PreferredStrategyPath {
    if ($cmbStrategies.SelectedItem) { return $cmbStrategies.SelectedItem.FullName }
    $null
}

function Refresh-Strategies {
    $selectedName = if ($cmbStrategies.SelectedItem) { $cmbStrategies.SelectedItem.Name } elseif ($script:StrategyEditorSelectedItem) { $script:StrategyEditorSelectedItem.Name } else { $script:Preferences.LastStrategy }
    $strategies = @(Get-ZapretStrategies)
    $script:StrategySelectionGuard = $true
    try {
        $cmbStrategies.ItemsSource = $strategies
        $cmbEditorStrategy.ItemsSource = $strategies
        $cmbTestStrategy.ItemsSource = $strategies
        Select-ComboItemByName $cmbStrategies $selectedName
        Select-ComboItemByName $cmbEditorStrategy $selectedName
        Select-ComboItemByName $cmbTestStrategy $selectedName
        foreach ($combo in @($cmbStrategies,$cmbEditorStrategy,$cmbTestStrategy)) {
            if (-not $combo.SelectedItem -and $strategies.Count -gt 0) { $combo.SelectedIndex = 0 }
        }
        $script:StrategyEditorSelectedItem = $cmbEditorStrategy.SelectedItem
    } finally {
        $script:StrategySelectionGuard = $false
    }
}

function Refresh-Lists {
    $selectedName = if ($cmbListFiles.SelectedItem) { [string]$cmbListFiles.SelectedItem } else { $script:Preferences.LastList }
    $lists = @(Get-EditableLists)
    $script:ListLookup = @{}
    foreach ($file in $lists) { $script:ListLookup[$file.Name] = $file.FullName }

    $names = @($lists | ForEach-Object { $_.Name })
    $cmbListFiles.ItemsSource = $names
    if ($selectedName -and $names -contains $selectedName) {
        $cmbListFiles.SelectedItem = $selectedName
    } elseif ($names.Count -gt 0) {
        $cmbListFiles.SelectedIndex = 0
    }
}

function Select-FakeByBaseName([System.Windows.Controls.ComboBox]$Combo, [string]$BaseName) {
    if (-not $BaseName) { return }
    foreach ($item in $Combo.Items) {
        if ($item.BaseName -eq $BaseName) { $Combo.SelectedItem = $item; return }
    }
}

function Get-CachedFakeFingerprint {
    param([Parameter(Mandatory=$true)][string]$Path)

    try {
        $key = [System.IO.Path]::GetFullPath($Path)
        if ($script:FakeFingerprintByPath.ContainsKey($key)) {
            return [string]$script:FakeFingerprintByPath[$key]
        }

        if (-not (Test-Path -LiteralPath $key -PathType Leaf)) { return $null }
        $fingerprint = Get-ZapretStrategyFingerprint -Path $key
        $script:FakeFingerprintByPath[$key] = $fingerprint
        return $fingerprint
    } catch {
        return $null
    }
}

function Get-ActiveFakeInfo {
    param(
        [Parameter(Mandatory=$true)][ValidateSet('discord','game')][string]$Type,
        [Parameter(Mandatory=$true)][object[]]$Files
    )

    $activeName = if ($Type -eq 'discord') { 'ACTIVE_DISCORD_UDP.bin' } else { 'ACTIVE_GAME_UDP.bin' }
    $activePath = Get-ZapretPath (Join-Path 'bin' $activeName)
    $fingerprint = Get-CachedFakeFingerprint -Path $activePath

    if (-not $fingerprint) {
        return [PSCustomObject]@{
            Name = '(не найден)'
            Fingerprint = $null
        }
    }

    $matchedName = $null
    foreach ($file in $Files) {
        $candidateFingerprint = Get-CachedFakeFingerprint -Path $file.FullName
        if ($candidateFingerprint -and [string]::Equals($candidateFingerprint, $fingerprint, [System.StringComparison]::OrdinalIgnoreCase)) {
            $matchedName = [string]$file.BaseName
            break
        }
    }

    return [PSCustomObject]@{
        Name = if ($matchedName) { $matchedName } else { '(пользовательский)' }
        Fingerprint = $fingerprint
    }
}

function Refresh-Fakes {
    $selectedDiscord = if ($cmbDiscordFake.SelectedItem) { $cmbDiscordFake.SelectedItem.BaseName } else { $null }
    $selectedGame = if ($cmbGameFake.SelectedItem) { $cmbGameFake.SelectedItem.BaseName } else { $null }
    $files = @(Get-FakeFiles)

    # Отпечатки вычисляются один раз при полном обновлении состояния.
    # При обычном выборе UI сравнивает кэш, а не хеширует BIN-файлы заново.
    $script:FakeFingerprintByPath = @{}
    foreach ($file in $files) {
        [void](Get-CachedFakeFingerprint -Path $file.FullName)
    }

    $discordInfo = Get-ActiveFakeInfo -Type discord -Files $files
    $gameInfo = Get-ActiveFakeInfo -Type game -Files $files
    $script:ActiveDiscordFakeName = [string]$discordInfo.Name
    $script:ActiveGameFakeName = [string]$gameInfo.Name
    $script:ActiveDiscordFakeFingerprint = $discordInfo.Fingerprint
    $script:ActiveGameFakeFingerprint = $gameInfo.Fingerprint

    $cmbDiscordFake.ItemsSource = $files
    $cmbGameFake.ItemsSource = $files

    Select-FakeByBaseName $cmbDiscordFake $(if ($selectedDiscord) { $selectedDiscord } else { $script:ActiveDiscordFakeName })
    Select-FakeByBaseName $cmbGameFake $(if ($selectedGame) { $selectedGame } else { $script:ActiveGameFakeName })
    if (-not $cmbDiscordFake.SelectedItem -and $files.Count -gt 0) { $cmbDiscordFake.SelectedIndex = 0 }
    if (-not $cmbGameFake.SelectedItem -and $files.Count -gt 0) { $cmbGameFake.SelectedIndex = 0 }

    (Find-Control 'TxtStatusDiscordFake').Text = $script:ActiveDiscordFakeName
    (Find-Control 'TxtStatusGameFake').Text = $script:ActiveGameFakeName
}

function Set-Dot([string]$Name, [string]$Kind) {
    $dot = Find-Control $Name
    $dot.Fill = switch ($Kind) { 'success' { Get-Brush 'SuccessBrush' } 'warning' { Get-Brush 'WarningBrush' } 'error' { Get-Brush 'ErrorBrush' } default { Get-Brush 'MutedBrush' } }
}

function Set-StateButton {
    param(
        [Parameter(Mandatory=$true)][System.Windows.Controls.Button]$Button,
        [Parameter(Mandatory=$true)][string]$Text,
        [ValidateSet('normal','primary','success','warning','danger')][string]$Kind = 'normal',
        [bool]$Interactive = $true
    )

    $Button.Content = $Text
    $Button.IsEnabled = $true
    $Button.IsHitTestVisible = $Interactive
    $Button.Focusable = $Interactive
    $Button.Opacity = 1

    switch ($Kind) {
        'success' {
            $Button.Background = New-Object Windows.Media.SolidColorBrush ([Windows.Media.Color]::FromRgb(24, 112, 75))
            $Button.BorderBrush = Get-Brush 'SuccessBrush'
        }
        'warning' {
            $Button.Background = New-Object Windows.Media.SolidColorBrush ([Windows.Media.Color]::FromRgb(91, 68, 20))
            $Button.BorderBrush = Get-Brush 'WarningBrush'
        }
        'danger' {
            $Button.Background = New-Object Windows.Media.SolidColorBrush ([Windows.Media.Color]::FromRgb(82, 31, 38))
            $Button.BorderBrush = Get-Brush 'ErrorBrush'
        }
        'primary' {
            $Button.Background = Get-Brush 'AccentBrush'
            $Button.BorderBrush = New-Object Windows.Media.SolidColorBrush ([Windows.Media.Color]::FromRgb(34,199,232))
        }
        default {
            $Button.Background = New-Object Windows.Media.SolidColorBrush ([Windows.Media.Color]::FromRgb(24,35,45))
            $Button.BorderBrush = New-Object Windows.Media.SolidColorBrush ([Windows.Media.Color]::FromRgb(49,69,85))
        }
    }
}


function Update-StrategySelectionUi {
    param([object]$State = $script:CurrentZapretState)

    if (-not $State) { return }

    $manualRunning = [bool](
        $State.WinwsRunning -and
        -not $State.ServiceInstalled -and
        -not $State.ServiceKeyPresent
    )

    $btnRestart.IsEnabled = $State.ServiceInstalled
    if (
        $State.ServiceInstalled -and
        $cmbStrategies.SelectedItem -and
        -not [string]::Equals(
            [string]$State.Strategy,
            [string]$cmbStrategies.SelectedItem.BaseName,
            [System.StringComparison]::OrdinalIgnoreCase
        )
    ) {
        $btnRestart.Content = 'Применить и перезапустить'
    } else {
        $btnRestart.Content = 'Перезапустить'
    }

    if ($State.ServiceKeyPresent) {
        Set-StateButton -Button $btnStartManual -Text 'Недоступно' -Kind normal -Interactive $false
        $btnStartManual.IsEnabled = $false
        Set-StateButton -Button $btnStopManual -Text 'Остановить' -Kind danger -Interactive $false
        $btnStopManual.IsEnabled = $false
    } elseif ($manualRunning) {
        Set-StateButton -Button $btnStartManual -Text 'Запущено' -Kind success -Interactive $false
        $manualStrategyChanged = [bool](
            $cmbStrategies.SelectedItem -and
            $State.ManualStrategy -and
            -not [string]::Equals(
                [string]$State.ManualStrategy,
                [string]$cmbStrategies.SelectedItem.BaseName,
                [System.StringComparison]::OrdinalIgnoreCase
            )
        )
        if ($manualStrategyChanged) {
            Set-StateButton -Button $btnStopManual -Text 'Применить и перезапустить' -Kind warning -Interactive $true
        } else {
            Set-StateButton -Button $btnStopManual -Text 'Остановить' -Kind danger -Interactive $true
        }
    } else {
        Set-StateButton -Button $btnStartManual -Text 'Запустить' -Kind normal -Interactive $true
        Set-StateButton -Button $btnStopManual -Text 'Остановить' -Kind danger -Interactive $false
        $btnStopManual.IsEnabled = $false
    }
}

function Refresh-ManualDescription {
    $name = if ($cmbStrategies.SelectedItem) { $cmbStrategies.SelectedItem.BaseName } else { 'не выбрана' }
    $txtManualDescription.Text = "Запуск выбранной стратегии «$name» без установки службы."
}

function Refresh-State {
    $state = Get-ZapretServiceState
    $script:CurrentZapretState = $state
    $manualRunning = [bool]($state.WinwsRunning -and -not $state.ServiceInstalled -and -not $state.ServiceKeyPresent)

    $serviceLabel = switch ($state.ServiceStatus) {
        'Running' { 'Running' }
        'Stopped' { 'Stopped' }
        'Broken' { 'Повреждена' }
        default { 'Не установлена' }
    }
    if (-not $state.ServiceOwned) { $serviceLabel = 'Другой каталог' }
    (Find-Control 'TxtServiceStatus').Text = $serviceLabel
    (Find-Control 'TxtProcessStatus').Text = if ($state.WinwsRunning) { 'Running' } else { 'Stopped' }

    $strategyLabel = if ($state.Strategy) {
        $state.Strategy
    } elseif ($manualRunning -and $state.ManualStrategy) {
        $state.ManualStrategy
    } elseif ($manualRunning) {
        'Не определена (ручной режим)'
    } else {
        'Не установлена'
    }
    (Find-Control 'TxtStrategyStatus').Text = $strategyLabel

    $strategyDotKind = if ($state.Strategy -or ($manualRunning -and $state.ManualStrategy)) {
        'success'
    } elseif ($manualRunning -or $state.ServiceKeyPresent) {
        'warning'
    } else {
        'error'
    }

    Set-Dot 'DotService' $(if ($state.ServiceStatus -eq 'Running') { 'success' } elseif ($state.ServiceInstalled) { 'warning' } else { 'error' })
    Set-Dot 'DotProcess' $(if ($state.WinwsRunning) { 'success' } else { 'warning' })
    Set-Dot 'DotStrategy' $strategyDotKind

    if ($state.ServiceInstalled) {
        Set-StateButton -Button $btnInstall -Text 'Установлена' -Kind success -Interactive $false
    } elseif ($state.ServiceKeyPresent) {
        Set-StateButton -Button $btnInstall -Text 'Переустановить' -Kind warning -Interactive $true
    } else {
        Set-StateButton -Button $btnInstall -Text 'Установить' -Kind primary -Interactive $true
    }

    $btnRemove.IsEnabled = $state.ServiceKeyPresent
    Update-StrategySelectionUi -State $state
    if (-not $state.ServiceOwned) {
        foreach ($control in @($btnInstall,$btnRemove,$btnRestart,$btnStartManual,$btnStopManual)) { $control.IsEnabled = $false }
    }

    # Потенциально тяжёлые настройки читаются один раз при полном обновлении.
    # Обычный выбор в ComboBox использует кэш и не блокирует поток интерфейса.
    $gameSettings = Get-GameFilterSettings
    $script:ActiveGameFilterMode = $gameSettings.Mode
    $script:ActiveGameTCPRange = $gameSettings.TCP
    $script:ActiveGameUDPRange = $gameSettings.UDP
    $script:ActiveYoutubeWSMode = Get-YoutubeWSMode
    $hasV2 = Test-Path -LiteralPath (Get-ZapretPath 'bin\winws2.exe')
    $txtGameTCPRange.IsEnabled = $hasV2
    $txtGameUDPRange.IsEnabled = $hasV2
    $cmbYoutubeWS.IsEnabled = $hasV2
    $script:ActiveIpsetMode = Get-IpsetMode
    $script:ActiveUpdateCheckEnabled = [bool](Get-UpdateCheckEnabled)

    $script:RefreshingControls = $true
    try {
        if (-not $script:SettingsDirty) {
            $cmbGameFilter.SelectedValue = $script:ActiveGameFilterMode
            $txtGameTCPRange.Text = $script:ActiveGameTCPRange
            $txtGameUDPRange.Text = $script:ActiveGameUDPRange
            $cmbYoutubeWS.SelectedValue = $script:ActiveYoutubeWSMode
            $cmbIpsetMode.SelectedValue = $script:ActiveIpsetMode
        }
        $chkUpdateCheck.IsChecked = $script:ActiveUpdateCheckEnabled
        Refresh-Fakes
    } finally {
        $script:RefreshingControls = $false
    }

    (Find-Control 'TxtStatusGameFilter').Text = switch ($script:ActiveGameFilterMode) {
        'all' { 'TCP+UDP' }
        'tcp' { 'TCP' }
        'udp' { 'UDP' }
        default { 'disabled' }
    }
    (Find-Control 'TxtStatusIpset').Text = $script:ActiveIpsetMode
    (Find-Control 'TxtStatusUpdateCheck').Text = if ($script:ActiveUpdateCheckEnabled) { 'enabled' } else { 'disabled' }
    (Find-Control 'TxtCheckedProfile').Text = Get-ZapretActiveProfileName
    if (-not $script:SettingsDirty) { $script:SettingsSnapshot = @(Get-ZapretSettingsSnapshot) }
    Refresh-ManualDescription
}

function Start-ZapretAutomaticUpdate {
    if ((Get-ListEditorIsDirty) -or (Get-StrategyEditorIsDirty)) { throw 'Сохраните или отмените изменения в редакторах перед обновлением.' }
    if (-not $script:VersionStatus -or -not $script:VersionStatus.UpdateAvailable) {
        throw 'Доступное обновление не найдено.'
    }

    $updater = Join-Path $PSScriptRoot 'ZapretUI.Updater.ps1'
    if (-not (Test-Path -LiteralPath $updater -PathType Leaf)) {
        throw "Не найден модуль автоматического обновления: $updater"
    }

    $root = Get-ZapretRoot
    $readyEventName = 'Local\ZapretUI.UpdaterReady.' + $PID + '.' + ([Guid]::NewGuid().ToString('N'))
    $readyEvent = [System.Threading.EventWaitHandle]::new(
        $false,
        [System.Threading.EventResetMode]::ManualReset,
        $readyEventName
    )

    try {
        $arguments = @(
            '-NoProfile',
            '-ExecutionPolicy', 'Bypass',
            '-WindowStyle', 'Hidden',
            '-STA',
            '-File', ('"' + $updater + '"'),
            '-Root', ('"' + $root + '"'),
            '-UiPid', $PID,
            '-CurrentVersion', ('"' + [string]$script:VersionStatus.Local + '"'),
            '-ExpectedVersion', ('"' + [string]$script:VersionStatus.Latest + '"'),
            '-ReadyEventName', ('"' + $readyEventName + '"')
        ) -join ' '

        Write-ZapretUiLog -Category 'Update' -Message ("Запущено автоматическое обновление zapret: $($script:VersionStatus.Local) -> $($script:VersionStatus.Latest)") | Out-Null
        $process = Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -ArgumentList $arguments -WindowStyle Hidden -PassThru -ErrorAction Stop

        # Основное окно закрывается только после появления отдельного окна обновления.
        if (-not $readyEvent.WaitOne([TimeSpan]::FromSeconds(12))) {
            if ($process.HasExited) {
                throw "Процесс обновления завершился до открытия окна прогресса. Код: $($process.ExitCode)"
            }
            try { Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue } catch {}
            throw 'Окно прогресса обновления не открылось за отведённое время.'
        }

        $window.Close()
    } finally {
        $readyEvent.Dispose()
    }
}

function Stop-VersionStatusCheck {
    if (-not $script:VersionWorker) { return }
    $worker = $script:VersionWorker
    $script:VersionWorker = $null
    $worker.Timer.Stop()
    try { $worker.PowerShell.Stop() } catch {}
    $worker.PowerShell.Dispose()
}

function Start-VersionStatusCheck {
    if ($script:VersionWorker) { return }
    $ps = [PowerShell]::Create()
    [void]$ps.AddScript({
        param($ModulePath,$Root)
        $ErrorActionPreference='Stop'
        Import-Module $ModulePath -Force -DisableNameChecking
        Initialize-ZapretContext -Root $Root | Out-Null
        Get-ZapretVersionStatus
    }).AddArgument((Join-Path $PSScriptRoot 'ZapretUI.Core.psm1')).AddArgument((Get-ZapretRoot))
    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(150)
    $timer.Add_Tick({
        $worker = $script:VersionWorker
        if (-not $worker -or -not $worker.Async.IsCompleted) { return }
        $worker.Timer.Stop()
        $script:VersionWorker = $null
        try {
            $result = @($worker.PowerShell.EndInvoke($worker.Async))
            if ($result.Count -gt 0) { $script:VersionStatus = $result[-1]; Set-VersionStatusView }
        } catch { Write-ZapretUiLog -Level 'WARN' -Category 'Version' -Message $_.Exception.Message | Out-Null }
        finally { $worker.PowerShell.Dispose() }
    })
    try {
        $script:VersionWorker = [PSCustomObject]@{PowerShell=$ps;Timer=$timer;Async=$ps.BeginInvoke()}
        $timer.Start()
    } catch { $timer.Stop(); $ps.Dispose(); $script:VersionWorker=$null; throw }
}

function Refresh-VersionStatus {
    param([switch]$LocalOnly)
    Stop-VersionStatusCheck
    $script:VersionStatus = [PSCustomObject]@{Local=Get-ZapretLocalVersion;Latest=$null;ReleaseUrl=$null;UpToDate=$false;UpdateAvailable=$false;LocalIsNewer=$false}
    if (-not $LocalOnly) {
        try { $script:VersionStatus = Get-ZapretVersionStatus } catch {}
    }
    Set-VersionStatusView
}

function Set-VersionStatusView {
    $button = Find-Control 'BtnVersion'
    $label = Find-Control 'TxtVersionButton'
    $logo = Find-Control 'GithubLogo'
    if ($script:VersionStatus.UpdateAvailable) {
        $label.Text = "$($script:VersionStatus.Local) → $($script:VersionStatus.Latest)"
        $button.Background = Get-Brush 'UpdateBrush'
        $button.BorderBrush = Get-Brush 'WarningBrush'
        $button.Foreground = [Windows.Media.Brushes]::Black
        $logo.Fill = [Windows.Media.Brushes]::Black
    } else {
        $label.Text = "v$($script:VersionStatus.Local)"
        $button.Background = New-Object Windows.Media.SolidColorBrush ([Windows.Media.Color]::FromRgb(21,30,39))
        $button.BorderBrush = New-Object Windows.Media.SolidColorBrush ([Windows.Media.Color]::FromRgb(46,60,73))
        $button.Foreground = Get-Brush 'TextBrush'
        $logo.Fill = Get-Brush 'TextBrush'
    }
}

function Get-SelectedListPath {
    if (-not $cmbListFiles.SelectedItem) { throw 'Выберите TXT-файл.' }
    $name = [string]$cmbListFiles.SelectedItem
    if (-not $script:ListLookup.ContainsKey($name)) { throw "Список не найден: $name" }
    return [string]$script:ListLookup[$name]
}

function Refresh-ListInfo {
    if (-not $cmbListFiles.SelectedItem) {
        $txtListInfo.Tag = 'Выберите список, чтобы увидеть описание.'
        return
    }
    $name = [string]$cmbListFiles.SelectedItem
    $txtListInfo.Tag = Get-ZapretListDescription -Name $name
}

function Get-ListEditorIsDirty {
    return [bool]($script:ListLoadedPath -and -not [string]::Equals([string]$txtListEditor.Text, [string]$script:ListOriginalText, [StringComparison]::Ordinal))
}

function Save-CurrentList {
    if (-not $script:ListLoadedPath) { throw 'Список не загружен.' }
    Save-ZapretList -Path $script:ListLoadedPath -Content $txtListEditor.Text -ExpectedFingerprint $script:ListFingerprint
    $script:ListFingerprint = Get-ZapretBytesFingerprint ([Text.UTF8Encoding]::new($false).GetBytes([string]$txtListEditor.Text))
    $script:ListOriginalText = [string]$txtListEditor.Text
}

function Confirm-ListEditorChanges {
    if (-not (Get-ListEditorIsDirty)) { return $true }
    $answer = [Windows.MessageBox]::Show($window, 'Сохранить изменения в текущем списке?', 'Несохранённые изменения', [Windows.MessageBoxButton]::YesNoCancel, [Windows.MessageBoxImage]::Question)
    if ($answer -eq [Windows.MessageBoxResult]::Cancel) { return $false }
    if ($answer -eq [Windows.MessageBoxResult]::Yes) {
        try { Save-CurrentList } catch { Show-Error 'Список не сохранён' $_.Exception.Message; return $false }
    }
    return $true
}

function Load-SelectedList {
    param([switch]$Force)
    if ($cmbListFiles.SelectedItem) {
        if (-not $Force -and $cmbListFiles.SelectedItem -eq $script:ListLoadedName -and (Get-ListEditorIsDirty)) { return }
        $name = [string]$cmbListFiles.SelectedItem
        $loadedList = Read-ZapretTextSnapshot -Path (Get-SelectedListPath)
        $txtListEditor.Text = $loadedList.Content
        $script:ListFingerprint = $loadedList.Fingerprint
        $script:ListOriginalText = $loadedList.Content
        $script:ListLoadedPath = Get-SelectedListPath
        $script:ListLoadedName = $name
        $script:Preferences.LastList = $name
        Refresh-ListInfo
        Save-Preferences
    }
}

function Get-StrategyEditorIsDirty {
    $hasSelection = ($null -ne $cmbEditorStrategy.SelectedItem)
    return [bool]($hasSelection -and (-not [string]::Equals(
        [string]$txtStrategyArgs.Text,
        [string]$script:StrategyEditorOriginalText,
        [System.StringComparison]::Ordinal
    )))
}

function Set-StrategyValidationMessage {
    param(
        [Parameter(Mandatory=$true)][string]$Text,
        [ValidateSet('muted','success','warning','error')][string]$Kind = 'muted'
    )
    $txtStrategyValidationStatus.Text = $Text
    $txtStrategyValidationStatus.Foreground = switch ($Kind) {
        'success' { Get-Brush 'SuccessBrush' }
        'warning' { Get-Brush 'WarningBrush' }
        'error' { Get-Brush 'ErrorBrush' }
        default { Get-Brush 'MutedBrush' }
    }
}

function Update-StrategyEditorCaretStatus {
    $text = [string]$txtStrategyArgs.Text
    $caret = [Math]::Max(0, [Math]::Min([int]$txtStrategyArgs.CaretIndex, $text.Length))
    $before = if ($caret -gt 0) { $text.Substring(0, $caret) } else { '' }
    $line = ([regex]::Matches($before, "`n")).Count + 1
    $lastBreak = $before.LastIndexOf("`n")
    $column = if ($lastBreak -ge 0) { $caret - $lastBreak } else { $caret + 1 }
    $selection = if ($txtStrategyArgs.SelectionLength -gt 0) { " | Выделено: $($txtStrategyArgs.SelectionLength)" } else { '' }
    $txtStrategyCaretStatus.Text = "Строка $line, столбец $column$selection"
}

function Update-StrategyEditorState {
    if ($script:StrategyEditorLoading) { return }
    $hasSelection = ($null -ne $cmbEditorStrategy.SelectedItem)
    $isDirty = Get-StrategyEditorIsDirty
    $hasContent = -not [string]::IsNullOrWhiteSpace([string]$txtStrategyArgs.Text)
    $btnSaveStrategy.IsEnabled = [bool]$isDirty
    $btnReloadStrategy.IsEnabled = [bool]$isDirty
    $btnSaveStrategyAs.IsEnabled = [bool]($hasSelection -and $hasContent)
    $txtStrategyArgs.BorderBrush = if ($isDirty) { Get-Brush 'WarningBrush' } else { Get-Brush 'BorderBrush' }
    if ($isDirty) {
        Set-StrategyValidationMessage -Text 'Изменено. Проверка будет выполнена перед записью.' -Kind warning
    } elseif ($hasSelection) {
        Set-StrategyValidationMessage -Text 'Без изменений.' -Kind muted
    } else {
        Set-StrategyValidationMessage -Text 'Выберите стратегию.' -Kind muted
    }
}

function Load-SelectedStrategyArgs {
    param([int]$CaretIndex = -1)
    $script:StrategyEditorLoading = $true
    try {
        $content = ''
        if ($cmbEditorStrategy.SelectedItem) {
            $script:StrategyEditorFingerprint = Get-ZapretStrategyFingerprint $cmbEditorStrategy.SelectedItem.FullName
            $content = [string](Get-StrategyArgumentText -Path $cmbEditorStrategy.SelectedItem.FullName)
            if ((Get-ZapretStrategyFingerprint $cmbEditorStrategy.SelectedItem.FullName) -ne $script:StrategyEditorFingerprint) { throw 'BAT изменён во время чтения. Повторите открытие.' }
        }
        $txtStrategyArgs.Text = $content
        $script:StrategyEditorOriginalText = $content
        if ($CaretIndex -ge 0) {
            $txtStrategyArgs.CaretIndex = [Math]::Min($CaretIndex, $content.Length)
        } else {
            $txtStrategyArgs.CaretIndex = 0
        }
    } finally {
        $script:StrategyEditorLoading = $false
    }
    Update-StrategyEditorState
}

function Test-StrategyEditorContent {
    param(
        [Parameter(Mandatory=$true)][object]$StrategyItem,
        [Parameter(Mandatory=$true)][AllowEmptyString()][string]$Content,
        [string]$ExcludePath = ''
    )

    $errors = New-Object 'System.Collections.Generic.List[string]'
    $warnings = New-Object 'System.Collections.Generic.List[string]'
    $missingFiles = New-Object 'System.Collections.Generic.List[string]'
    $candidateHash = $null
    $duplicateOf = $null

    if ([string]::IsNullOrWhiteSpace($Content)) {
        [void]$errors.Add('Аргументы стратегии не могут быть пустыми.')
    }

    $quoteCount = ([regex]::Matches($Content, '(?<!\^)"')).Count
    if (($quoteCount % 2) -ne 0) {
        [void]$errors.Add('Обнаружено нечётное количество кавычек. Проверьте значения аргументов.')
    }

    if ($Content -and $Content -notmatch '(?i)--[a-z0-9-]+') {
        [void]$warnings.Add('В тексте не найдены аргументы вида --parameter.')
    }
    if ($Content -match '(?<!\^)[&|<>]') {
        [void]$warnings.Add('Обнаружены командные операторы &, |, < или >. Убедитесь, что они добавлены намеренно.')
    }

    $allowedVariables = @('BIN','LISTS','LUA','GameFilter','GameFilterTCP','GameFilterUDP','YoutubeWSOptions','YoutubeWSProfile')
    foreach ($variable in [regex]::Matches($Content, '%([A-Za-z_][A-Za-z0-9_]*)%')) {
        if ($variable.Groups[1].Value -notin $allowedVariables) {
            [void]$errors.Add("Неизвестная BAT-переменная: $($variable.Value)")
        }
    }
    $seenPaths = @{}
    $referencePatterns = @(
        [PSCustomObject]@{ Pattern='(?i)"%BIN%[\\/]?(?<path>[^"]+)"|%BIN%[\\/]?(?<path>[^"\s\^]+)'; Base=(Get-ZapretPath 'bin') },
        [PSCustomObject]@{ Pattern='(?i)"%LUA%[\\/]?(?<path>[^"]+)"|%LUA%[\\/]?(?<path>[^"\s\^]+)'; Base=(Get-ZapretPath 'lua') },
        [PSCustomObject]@{ Pattern='(?i)"%LISTS%[\\/]?(?<path>[^"]+)"|%LISTS%[\\/]?(?<path>[^"\s\^]+)'; Base=(Get-ZapretPath 'lists') },
        [PSCustomObject]@{ Pattern='(?i)"%~dp0(?<path>(?:bin|lists|lua)[\\/][^"]+)"|%~dp0(?<path>(?:bin|lists|lua)[\\/][^"\s\^]+)'; Base=(Get-ZapretRoot) }
    )
    foreach ($entry in $referencePatterns) {
        foreach ($match in [regex]::Matches($Content, $entry.Pattern)) {
            $relative = [string]$match.Groups['path'].Value
            $relative = ($relative -replace '^["@]+', '') -replace '[,;]+$', ''
            if (-not $relative) { continue }
            try {
                $candidate = [System.IO.Path]::GetFullPath((Join-Path $entry.Base $relative))
            } catch {
                [void]$warnings.Add("Не удалось проверить ссылку на файл: $relative")
                continue
            }
            if ($seenPaths.ContainsKey($candidate)) { continue }
            $seenPaths[$candidate] = $true
            if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) {
                [void]$missingFiles.Add($candidate)
            }
        }
    }
    foreach ($missing in $missingFiles) {
        [void]$errors.Add("Не найден связанный файл: $missing")
    }

    if ($errors.Count -eq 0) {
        try {
            $candidateHash = Get-StrategyCandidateFingerprint -Path $StrategyItem.FullName -Arguments $Content
            foreach ($strategy in @(Get-ZapretStrategies)) {
                if ($ExcludePath -and [string]::Equals([string]$strategy.FullName, $ExcludePath, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
                if ($strategy.StrategyHash -eq $candidateHash) {
                    $duplicateOf = [string]$strategy.Name
                    [void]$warnings.Add("После записи стратегия будет точной копией файла «$duplicateOf».")
                    break
                }
            }
        } catch {
            [void]$errors.Add("Не удалось сформировать BAT для проверки: $($_.Exception.Message)")
        }
    }

    return [PSCustomObject]@{
        Valid = ($errors.Count -eq 0)
        Errors = $errors.ToArray()
        Warnings = $warnings.ToArray()
        MissingFiles = $missingFiles.ToArray()
        CandidateHash = $candidateHash
        DuplicateOf = $duplicateOf
    }
}

function Confirm-StrategyValidation {
    param([Parameter(Mandatory=$true)][object]$Validation)
    if (-not $Validation.Valid) {
        Set-StrategyValidationMessage -Text 'Проверка не пройдена.' -Kind error
        Show-Error 'Проверка стратегии' ("Исправьте ошибки перед записью:`n`n• " + ($Validation.Errors -join "`n• "))
        return $false
    }
    if (@($Validation.Warnings).Count -gt 0) {
        Set-StrategyValidationMessage -Text "Проверка завершена с предупреждениями: $(@($Validation.Warnings).Count)." -Kind warning
        $answer = [System.Windows.MessageBox]::Show(
            $window,
            "Обнаружены предупреждения:`n`n• " + ($Validation.Warnings -join "`n• ") + "`n`nПродолжить?",
            'Проверка стратегии',
            [System.Windows.MessageBoxButton]::YesNo,
            [System.Windows.MessageBoxImage]::Warning
        )
        return ($answer -eq [System.Windows.MessageBoxResult]::Yes)
    }
    Set-StrategyValidationMessage -Text 'Проверка пройдена.' -Kind success
    return $true
}

function Save-StrategyEditorChanges {
    param(
        [Parameter(Mandatory=$true)][object]$StrategyItem,
        [bool]$AskConfirmation = $true,
        [bool]$ShowSuccess = $true
    )

    if ($script:DiagnosticWorker) { Show-Info 'Диагностика' 'Дождитесь завершения проверки перед записью BAT.'; return $false }
    $content = [string]$txtStrategyArgs.Text
    $validation = Test-StrategyEditorContent -StrategyItem $StrategyItem -Content $content -ExcludePath ([string]$StrategyItem.FullName)
    if (-not (Confirm-StrategyValidation -Validation $validation)) { return $false }

    if ($AskConfirmation) {
        $answer = [System.Windows.MessageBox]::Show(
            $window,
            "Записать изменения в $($StrategyItem.Name)?`nБудет создана резервная копия.",
            'Изменение BAT',
            [System.Windows.MessageBoxButton]::YesNo,
            [System.Windows.MessageBoxImage]::Warning
        )
        if ($answer -ne [System.Windows.MessageBoxResult]::Yes) { return $false }
    }

    try {
        Set-Status 'Запись стратегии...' $true
        $backup = Set-StrategyArgumentText -Path $StrategyItem.FullName -Arguments $content -ExpectedFingerprint $script:StrategyEditorFingerprint
        $script:StrategyEditorFingerprint = $validation.CandidateHash
        Write-ZapretUiLog -Category 'Strategies' -Message "Стратегия изменена: $($StrategyItem.FullName). Backup: $backup" | Out-Null
        if ($cmbEditorStrategy.SelectedItem -and [string]::Equals([string]$cmbEditorStrategy.SelectedItem.FullName, [string]$StrategyItem.FullName, [System.StringComparison]::OrdinalIgnoreCase)) {
            $script:StrategyEditorOriginalText = $content
            Update-StrategyEditorState
        }
        Set-StrategyValidationMessage -Text 'Проверка пройдена. Изменения записаны.' -Kind success
        Set-Status 'Готово' $false
        if ($ShowSuccess) { Show-Info 'Сохранено' "Резервная копия:`n$backup" }
        return $true
    } catch {
        Write-ZapretUiLog -Level 'ERROR' -Category 'Strategies' -Message "Ошибка записи стратегии $($StrategyItem.FullName): $($_.Exception.Message)" | Out-Null
        Set-StrategyValidationMessage -Text 'Ошибка записи стратегии.' -Kind error
        Show-Error 'Стратегия' $_.Exception.Message
        Set-Status ('Ошибка: ' + $_.Exception.Message) $false
        return $false
    }
}

function Save-StrategyEditorAsNew {
    if ($script:DiagnosticWorker) { Show-Info 'Диагностика' 'Дождитесь завершения проверки перед записью BAT.'; return $false }
    if (-not $cmbEditorStrategy.SelectedItem) { Show-Error 'Стратегия' 'Выберите BAT-файл.'; return }
    $source = $cmbEditorStrategy.SelectedItem
    $defaultName = "$($source.BaseName) - copy.bat"
    $name = [Microsoft.VisualBasic.Interaction]::InputBox(
        'Введите имя новой стратегии. Файл будет создан рядом с выбранной стратегией.',
        'Сохранить как новую',
        $defaultName
    ).Trim()
    if (-not $name) { return }
    if (-not $name.EndsWith('.bat', [System.StringComparison]::OrdinalIgnoreCase)) { $name += '.bat' }
    if ([System.IO.Path]::GetFileName($name) -ne $name -or $name.IndexOfAny([System.IO.Path]::GetInvalidFileNameChars()) -ge 0) {
        Show-Error 'Сохранить как новую' 'Укажите только допустимое имя BAT-файла без пути.'
        return
    }
    $reserved = @('CON','PRN','AUX','NUL','COM1','COM2','COM3','COM4','COM5','COM6','COM7','COM8','COM9','LPT1','LPT2','LPT3','LPT4','LPT5','LPT6','LPT7','LPT8','LPT9')
    if ($reserved -contains [System.IO.Path]::GetFileNameWithoutExtension($name).ToUpperInvariant()) {
        Show-Error 'Сохранить как новую' 'Это имя зарезервировано Windows.'
        return
    }

    $destination = Join-Path $source.DirectoryName $name
    if (Test-Path -LiteralPath $destination) {
        Show-Error 'Сохранить как новую' "Файл уже существует:`n$destination"
        return
    }

    $content = [string]$txtStrategyArgs.Text
    $validation = Test-StrategyEditorContent -StrategyItem $source -Content $content
    if (-not (Confirm-StrategyValidation -Validation $validation)) { return }
    $answer = [System.Windows.MessageBox]::Show(
        $window,
        "Создать новую стратегию «$name»?",
        'Сохранить как новую',
        [System.Windows.MessageBoxButton]::YesNo,
        [System.Windows.MessageBoxImage]::Question
    )
    if ($answer -ne [System.Windows.MessageBoxResult]::Yes) { return }

    try {
        Set-Status 'Создание новой стратегии...' $true
        [void](New-ZapretStrategyFromTemplate -TemplatePath $source.FullName -DestinationPath $destination -Arguments $content)
        Write-ZapretUiLog -Category 'Strategies' -Message "Создана новая стратегия: $destination" | Out-Null
        $script:StrategyEditorOriginalText = $content
        Refresh-Strategies
        Select-ComboItemByName $cmbStrategies $name
        Select-ComboItemByName $cmbEditorStrategy $name
        Select-ComboItemByName $cmbTestStrategy $name
        Set-StrategyValidationMessage -Text 'Новая стратегия создана и выбрана.' -Kind success
        Set-Status 'Готово' $false
        Show-Info 'Стратегия создана' $destination
    } catch {
        Write-ZapretUiLog -Level 'ERROR' -Category 'Strategies' -Message ("Ошибка создания стратегии {0}: {1}" -f $destination, $_.Exception.Message) | Out-Null
        Show-Error 'Сохранить как новую' $_.Exception.Message
        Set-Status ('Ошибка: ' + $_.Exception.Message) $false
    }
}

function Find-InStrategyEditor {
    $query = [Microsoft.VisualBasic.Interaction]::InputBox(
        'Введите текст для поиска. Повторное нажатие Ctrl+F ищет следующее совпадение.',
        'Поиск в стратегии',
        $script:StrategyFindText
    )
    if ([string]::IsNullOrEmpty($query)) { return }
    $script:StrategyFindText = $query
    $text = [string]$txtStrategyArgs.Text
    $start = [Math]::Min($text.Length, $txtStrategyArgs.SelectionStart + $txtStrategyArgs.SelectionLength)
    $index = $text.IndexOf($query, $start, [System.StringComparison]::OrdinalIgnoreCase)
    if ($index -lt 0 -and $start -gt 0) {
        $index = $text.IndexOf($query, 0, [System.StringComparison]::OrdinalIgnoreCase)
    }
    if ($index -lt 0) {
        Set-StrategyValidationMessage -Text "Текст «$query» не найден." -Kind warning
        return
    }
    $txtStrategyArgs.Focus() | Out-Null
    $txtStrategyArgs.Select($index, $query.Length)
    $txtStrategyArgs.ScrollToLine(([regex]::Matches($text.Substring(0, $index), "`n")).Count)
    Update-StrategyEditorCaretStatus
}

function Append-DiagnosticLog([string]$Message) {
    $line = "[$(Get-Date -Format 'HH:mm:ss')] $Message"
    if ($txtDiagnosticLog.Text) { $txtDiagnosticLog.AppendText("`r`n$line") } else { $txtDiagnosticLog.Text = $line }
    $txtDiagnosticLog.ScrollToEnd()
    Write-ZapretUiLog -Category 'Diagnostics' -Message $Message | Out-Null
}

function Set-NetworkResults([object[]]$Results) { $gridNetwork.ItemsSource = $Results }
function Set-SystemResults([object[]]$Results) { $gridSystem.ItemsSource = $Results }
function Set-StrategyRanking([object[]]$Results) { $gridRanking.ItemsSource = $Results }





function Update-StrategyRanking([object[]]$Results) {
    $analytics = @(Get-ZapretStrategyAnalytics -Results $Results)
    $ranked = New-Object 'System.Collections.Generic.List[object]'
    $rank = 0
    foreach ($item in $analytics) {
        $rank++
        [void]$ranked.Add([PSCustomObject]@{
            Rank = $rank
            Strategy = $item.Strategy
            Stage = $item.Stage
            SuccessPercent = $item.SuccessPercent
            StabilityPercent = $item.StabilityPercent
            DiscordPercent = $item.DiscordPercent
            YouTubePercent = $item.YouTubePercent
            OK = $item.OK
            Partial = $item.Partial
            Fail = $item.Fail
            AvgRttMs = $item.AvgRttMs
            AvgLossPercent = $item.AvgLossPercent
            StartupMs = $item.StartupMs
            Score = $item.Score
        })
    }
    Set-StrategyRanking $ranked.ToArray()
    $script:BestStrategyName = $null
    $script:BestStrategyPath = $null
    $btnApplyBestStrategy.IsEnabled = $false

    if ($ranked.Count -gt 0 -and ($ranked[0].OK + $ranked[0].Partial) -gt 0) {
        $best = $ranked[0]
        $strategyFile = Find-ZapretStrategyByProfileName -ProfileName ([string]$best.Strategy)
        if ($strategyFile) {
            $script:BestStrategyName = [string]$best.Strategy
            $script:BestStrategyPath = $strategyFile.FullName
            $btnApplyBestStrategy.IsEnabled = (-not $script:DiagnosticWorker)
        }
        $discordText = if ($null -ne $best.DiscordPercent) { "$($best.DiscordPercent)%" } else { 'n/a' }
        $youtubeText = if ($null -ne $best.YouTubePercent) { "$($best.YouTubePercent)%" } else { 'n/a' }
        $txtBestStrategy.Text = "Лучшая: $($best.Strategy)   •   оценка: $($best.Score)/100   •   успех: $($best.SuccessPercent)%   •   стабильность: $($best.StabilityPercent)%   •   Discord: $discordText   •   YouTube: $youtubeText"
        $txtBestStrategy.Foreground = Get-Brush 'SuccessBrush'
    } else {
        $txtBestStrategy.Text = 'Нет стратегии с подтверждённой доступностью. Применение недоступно.'
        $txtBestStrategy.Foreground = Get-Brush 'MutedBrush'
    }
    return $ranked.ToArray()
}



function Test-SelectedFakeChanged {
    param(
        [Parameter(Mandatory=$true)][System.Windows.Controls.ComboBox]$Combo,
        [Parameter(Mandatory=$true)][ValidateSet('discord','game')][string]$Type
    )

    if (-not $Combo.SelectedItem) { return $false }

    $selectedFingerprint = Get-CachedFakeFingerprint -Path $Combo.SelectedItem.FullName
    $activeFingerprint = if ($Type -eq 'discord') {
        $script:ActiveDiscordFakeFingerprint
    } else {
        $script:ActiveGameFakeFingerprint
    }

    if (-not $selectedFingerprint -or -not $activeFingerprint) { return $true }
    return -not [string]::Equals(
        [string]$selectedFingerprint,
        [string]$activeFingerprint,
        [System.StringComparison]::OrdinalIgnoreCase
    )
}

function Get-PendingSettingChanges {
    $changes = New-Object 'System.Collections.Generic.List[string]'

    if (
        $cmbGameFilter.SelectedValue -and
        ([string]$cmbGameFilter.SelectedValue -ne [string]$script:ActiveGameFilterMode)
    ) {
        [void]$changes.Add('Game Filter')
    }

    if ($txtGameTCPRange.Text.Replace(' ', '') -ne $script:ActiveGameTCPRange -or
        $txtGameUDPRange.Text.Replace(' ', '') -ne $script:ActiveGameUDPRange) {
        [void]$changes.Add('Порты Game Filter')
    }
    if ($cmbYoutubeWS.SelectedValue -and $cmbYoutubeWS.SelectedValue -ne $script:ActiveYoutubeWSMode) {
        [void]$changes.Add('YouTube WS')
    }

    if (
        $cmbIpsetMode.SelectedValue -and
        ([string]$cmbIpsetMode.SelectedValue -ne [string]$script:ActiveIpsetMode)
    ) {
        [void]$changes.Add('IPSet Filter')
    }

    if (Test-SelectedFakeChanged -Combo $cmbDiscordFake -Type discord) {
        [void]$changes.Add('Discord fake')
    }
    if (Test-SelectedFakeChanged -Combo $cmbGameFake -Type game) {
        [void]$changes.Add('Game Filter fake')
    }

    return $changes.ToArray()
}

function Update-SettingsApplyState {
    if ($script:RefreshingControls) { return }
    try {
        $changes = @(Get-PendingSettingChanges)
        $script:SettingsDirty = ($changes.Count -gt 0)
        $btnApplySettings.IsEnabled = $script:SettingsDirty
    } catch {
        $script:SettingsDirty = $false
        $btnApplySettings.IsEnabled = $false
        Write-ZapretUiLog -Level 'ERROR' -Category 'Settings' -Message ("Ошибка проверки изменений: $($_.Exception.Message)") | Out-Null
    }
}

function Reset-PendingSettings {
    if (-not $script:SettingsDirty) { return }

    $script:RefreshingControls = $true
    try {
        $cmbGameFilter.SelectedValue = $script:ActiveGameFilterMode
        $txtGameTCPRange.Text = $script:ActiveGameTCPRange
        $txtGameUDPRange.Text = $script:ActiveGameUDPRange
        $cmbYoutubeWS.SelectedValue = $script:ActiveYoutubeWSMode
        $cmbIpsetMode.SelectedValue = $script:ActiveIpsetMode

        $cmbDiscordFake.SelectedItem = $null
        $cmbGameFake.SelectedItem = $null
        Select-FakeByBaseName $cmbDiscordFake $script:ActiveDiscordFakeName
        Select-FakeByBaseName $cmbGameFake $script:ActiveGameFakeName
    } finally {
        $script:RefreshingControls = $false
    }

    $script:SettingsDirty = $false
    $btnApplySettings.IsEnabled = $false
    Write-ZapretUiLog -Category 'Settings' -Message 'Неприменённые изменения отменены при переходе в другой раздел.' | Out-Null
}


$script:DiagnosticWorker = $null

function Set-DiagnosticActionState([bool]$Idle) {
    foreach ($name in @('NavStatus','NavSettings','NavLists','NavStrategy','NavUpdates','BtnVersion')) {
        (Find-Control $name).IsEnabled = $Idle
    }
    foreach ($name in @('BtnFullDiagnostics','BtnCurrentTests','BtnSystemChecks','BtnSelectedTests','BtnCompareStrategies')) {
        $control = Find-Control $name
        if ($control) { $control.IsEnabled = $Idle }
    }
    $btnStopDiagnostics.IsEnabled = -not $Idle
    $btnStopDiagnostics.Content = 'Остановить'
    (Find-Control 'BtnClearResults').IsEnabled = $Idle
    $btnOpenLogs.IsEnabled = $true
    if (-not $Idle) { $btnApplyBestStrategy.IsEnabled = $false }
}

function Complete-DiagnosticWorker {
    if (-not $script:DiagnosticWorker) { return }
    $worker = $script:DiagnosticWorker
    try { $worker.Timer.Stop() } catch {}

    try {
        if ($worker.Async -and $worker.Async.IsCompleted) {
            [void]$worker.PowerShell.EndInvoke($worker.Async)
        }
    } catch {
        [void]$worker.Errors.Add($_.Exception.Message)
        Append-DiagnosticLog ('Ошибка фонового процесса: ' + $_.Exception.Message)
    }

    foreach ($errorRecord in $worker.PowerShell.Streams.Error) { [void]$worker.Errors.Add([string]$errorRecord) }
    try { $worker.PowerShell.Dispose() } catch {}
    try { $worker.Runspace.Close() } catch {}
    try { $worker.Runspace.Dispose() } catch {}

    $network = $worker.NetworkResults.ToArray()
    if ($network.Count -gt 0 -and $worker.Operation -in @('Compare','Selected')) {
        $ranking = @(Update-StrategyRanking -Results $network)
        if ($worker.Operation -eq 'Compare') {
            $profiles = @($network | Select-Object -ExpandProperty Profile -Unique)
            if ($ranking.Count -gt 0) {
                $prefix = if ($worker.CompletionEvent -and $worker.CompletionEvent.Cancelled) { 'Проверка остановлена.' } else { 'Сравнение завершено.' }
                $duplicateText = if ($worker.DuplicateStrategies.Count -gt 0) { " Пропущено дублей: $($worker.DuplicateStrategies.Count)." } else { '' }
                (Find-Control 'TxtDiagnosticSummary').Text = "$prefix Проверено уникальных стратегий: $($profiles.Count).$duplicateText Лучшая: $($ranking[0].Strategy)."
                Append-DiagnosticLog "ЛУЧШАЯ СТРАТЕГИЯ: $($ranking[0].Strategy)"
            }
        }
    }

    $cancelled = [bool]($worker.CompletionEvent -and $worker.CompletionEvent.Cancelled)
    if ($cancelled) {
        Set-Status 'Проверка остановлена' $false
        Append-DiagnosticLog 'Операция остановлена пользователем. Исходная конфигурация восстановлена при возможности.'
    } elseif ($worker.Errors.Count -gt 0) {
        Set-Status 'Проверка завершена с ошибками' $false
    } else {
        Set-Status 'Проверка завершена' $false
    }

    Set-DiagnosticActionState $true
    try { Refresh-State } catch {}
    $script:DiagnosticWorker = $null
    $btnApplyBestStrategy.IsEnabled = ([bool]$script:BestStrategyPath -and -not $cancelled -and $worker.Errors.Count -eq 0)
    if ($script:CloseAfterDiagnostics) {
        $script:CloseAfterDiagnostics = $false
        if ($worker.Errors.Count -gt 0) { Show-Error 'Завершение диагностики' ($worker.Errors -join "`n") }
        else { $window.Close() }
    }
}

function Process-DiagnosticWorkerEvents {
    if (-not $script:DiagnosticWorker) { return }
    $worker = $script:DiagnosticWorker
    $networkDirty = $false
    $systemDirty = $false
    $eventItem = $null

    while ($worker.Queue.TryDequeue([ref]$eventItem)) {
        switch ([string]$eventItem.Kind) {
            'Status' { Set-Status ([string]$eventItem.Message) $true }
            'Log' { Append-DiagnosticLog ([string]$eventItem.Message) }
            'NetworkResult' {
                [void]$worker.NetworkResults.Add($eventItem.Data)
                $networkDirty = $true
                if ([int]$eventItem.Total -gt 0) {
                    Set-Status ("$($eventItem.Data.Profile): $($eventItem.Completed)/$($eventItem.Total) целей") $true
                }
            }
            'SystemResult' {
                [void]$worker.SystemResults.Add($eventItem.Data)
                $systemDirty = $true
            }
            'ComparisonPhase' {
                (Find-Control 'TxtDiagnosticSummary').Text = [string]$eventItem.Message
                Append-DiagnosticLog ([string]$eventItem.Message)
            }
            'StrategyStart' {
                (Find-Control 'TxtCheckedProfile').Text = "Сравнение [$($eventItem.Index)/$($eventItem.Total)]: $($eventItem.Profile)"
            }
            'StrategyDuplicate' {
                [void]$worker.DuplicateStrategies.Add([string]$eventItem.Profile)
                $message = "ДУБЛЬ: $($eventItem.Profile) совпадает с $($eventItem.DuplicateOf); проверка пропущена."
                Append-DiagnosticLog $message
                (Find-Control 'TxtCheckedProfile').Text = $message
            }
            'ProfileCompleted' {
                $current = $worker.NetworkResults.ToArray()
                if ($current.Count -gt 0) {
                    $profileItems = @($current | Where-Object { $_.Profile -eq [string]$eventItem.Profile })
                    $ok = @($profileItems | Where-Object Status -eq 'OK').Count
                    $partial = @($profileItems | Where-Object Status -eq 'PARTIAL').Count
                    $fail = @($profileItems | Where-Object Status -eq 'FAIL').Count
                    (Find-Control 'TxtDiagnosticSummary').Text = "Стратегия / режим: $($eventItem.Profile)   •   OK: $ok   •   частично: $partial   •   ошибок: $fail"
                    if ($worker.Operation -eq 'Compare') { [void](Update-StrategyRanking -Results $current) }
                }
            }
            'Tab' { $diagnosticTabs.SelectedIndex = [int]$eventItem.Index }
            'Error' {
                [void]$worker.Errors.Add([string]$eventItem.Message)
                Append-DiagnosticLog ('Ошибка: ' + [string]$eventItem.Message)
            }
            'Completed' { $worker.CompletionEvent = $eventItem }
        }
        $eventItem = $null
    }

    if ($networkDirty) { Set-NetworkResults $worker.NetworkResults.ToArray() }
    if ($systemDirty) { Set-SystemResults $worker.SystemResults.ToArray() }

    if ($worker.Async.IsCompleted) {
        if (-not $worker.CompletionEvent) {
            $worker.CompletionEvent = [PSCustomObject]@{ Cancelled = [bool]$worker.State.CancelRequested }
        }
        Complete-DiagnosticWorker
    }
}

function Start-DiagnosticWorker {
    param(
        [Parameter(Mandatory=$true)][ValidateSet('Full','System','Current','Selected','Compare')][string]$Operation,
        [string]$StrategyPath,
        [string[]]$StrategyPaths
    )

    if ($script:DiagnosticWorker -or $script:UiActionInProgress) {
        Show-Info 'Диагностика' 'Другая проверка уже выполняется.'
        return
    }

    $txtDiagnosticLog.Clear()
    Set-NetworkResults @()
    Set-SystemResults @()
    Set-StrategyRanking @()
    $script:BestStrategyName = $null
    $script:BestStrategyPath = $null
    $btnApplyBestStrategy.IsEnabled = $false
    $txtBestStrategy.Text = if ($Operation -eq 'Compare') { 'Сравнение выполняется...' } else { 'Для рейтинга запустите проверку всех стратегий.' }
    $txtBestStrategy.Foreground = Get-Brush 'MutedBrush'
    (Find-Control 'TxtDiagnosticSummary').Text = 'Подготовка проверки...'

    $queue = New-Object 'System.Collections.Concurrent.ConcurrentQueue[object]'
    $state = [hashtable]::Synchronized(@{ CancelRequested = $false })
    $runspace = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
    $runspace.ApartmentState = 'MTA'
    $runspace.ThreadOptions = 'ReuseThread'
    $runspace.Open()

    $powerShell = [PowerShell]::Create()
    $powerShell.Runspace = $runspace
    $workerPath = Join-Path $PSScriptRoot 'ZapretUI.DiagnosticsWorker.ps1'
    [void]$powerShell.AddCommand($workerPath)
    [void]$powerShell.AddParameter('ModulePath', (Join-Path $PSScriptRoot 'ZapretUI.Core.psm1'))
    [void]$powerShell.AddParameter('Root', (Get-ZapretRoot))
    [void]$powerShell.AddParameter('Operation', $Operation)
    if ($StrategyPath) { [void]$powerShell.AddParameter('StrategyPath', $StrategyPath) }
    if ($StrategyPaths) { [void]$powerShell.AddParameter('StrategyPaths', $StrategyPaths) }
    [void]$powerShell.AddParameter('Queue', $queue)
    [void]$powerShell.AddParameter('State', $state)

    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(90)
    $timer.Add_Tick({ Process-DiagnosticWorkerEvents })

    $script:DiagnosticWorker = [PSCustomObject]@{
        Operation = $Operation
        Queue = $queue
        State = $state
        Runspace = $runspace
        PowerShell = $powerShell
        Async = $null
        Timer = $timer
        NetworkResults = (New-Object 'System.Collections.Generic.List[object]')
        SystemResults = (New-Object 'System.Collections.Generic.List[object]')
        DuplicateStrategies = (New-Object 'System.Collections.Generic.List[string]')
        Errors = (New-Object 'System.Collections.Generic.List[string]')
        CompletionEvent = $null
    }

    Set-DiagnosticActionState $false
    Set-Status 'Запуск фоновой диагностики...' $true
    Append-DiagnosticLog "Фоновая операция: $Operation. Интерфейс остаётся доступным."

    try {
        $script:DiagnosticWorker.Async = $powerShell.BeginInvoke()
        $timer.Start()
    } catch {
        Append-DiagnosticLog ('Не удалось запустить фоновую проверку: ' + $_.Exception.Message)
        try { $powerShell.Dispose() } catch {}
        try { $runspace.Dispose() } catch {}
        $script:DiagnosticWorker = $null
        Set-DiagnosticActionState $true
        Set-Status 'Ошибка запуска диагностики' $false
        Show-Error 'Диагностика' $_.Exception.Message
    }
}

function Stop-DiagnosticWorker {
    if (-not $script:DiagnosticWorker) { return }
    $script:DiagnosticWorker.State.CancelRequested = $true
    $btnStopDiagnostics.IsEnabled = $false
    $btnStopDiagnostics.Content = 'Останавливается...'
    Set-Status 'Остановка проверки и восстановление конфигурации...' $true
    Append-DiagnosticLog 'Запрошена остановка. Текущие сетевые операции будут прерваны, затем конфигурация будет восстановлена.'
}

$navButtons = @('NavStatus','NavSettings','NavLists','NavStrategy','NavTools','NavUpdates')
foreach ($name in $navButtons) {
    $button = Find-Control $name
    $button.Add_Click({
        Hide-InfoPopup
        $targetIndex = [int]$this.Tag
        if ($mainTabs.SelectedIndex -eq 1 -and $targetIndex -ne 1) {
            Reset-PendingSettings
        }
        $mainTabs.SelectedIndex = $targetIndex
        Pump-Ui
        Register-InfoIcons -Parent $rootGrid
        foreach ($n in $navButtons) { $b=Find-Control $n; $b.Background=[Windows.Media.Brushes]::Transparent; $b.BorderBrush=[Windows.Media.Brushes]::Transparent }
        $this.Background = New-Object Windows.Media.SolidColorBrush ([Windows.Media.Color]::FromRgb(20,48,62))
        $this.BorderBrush = New-Object Windows.Media.SolidColorBrush ([Windows.Media.Color]::FromRgb(31,101,115))
    })
}

$cmbStrategies.Add_SelectionChanged({
    if ($script:StrategySelectionGuard -or -not $cmbStrategies.SelectedItem) { return }
    $requestedName = [string]$cmbStrategies.SelectedItem.Name
    Select-ComboItemByName $cmbEditorStrategy $requestedName
    if (-not $cmbEditorStrategy.SelectedItem -or $cmbEditorStrategy.SelectedItem.Name -ne $requestedName) { return }
    $script:StrategySelectionGuard = $true
    try { Select-ComboItemByName $cmbTestStrategy $requestedName }
    finally { $script:StrategySelectionGuard = $false }
    $script:Preferences.LastStrategy = $requestedName
    Save-Preferences
    Refresh-ManualDescription
    Update-StrategySelectionUi
})
$cmbEditorStrategy.Add_SelectionChanged({
    if ($script:StrategySelectionGuard) { return }
    $newItem = $cmbEditorStrategy.SelectedItem
    $previousItem = $script:StrategyEditorSelectedItem

    if ($previousItem -and $newItem -and $previousItem.Name -ne $newItem.Name -and (Get-StrategyEditorIsDirty)) {
        $answer = [System.Windows.MessageBox]::Show(
            $window,
            "В стратегии «$($previousItem.BaseName)» есть несохранённые изменения.`n`nДа — записать изменения и перейти.`nНет — перейти без сохранения.`nОтмена — остаться в текущей стратегии.",
            'Несохранённые изменения',
            [System.Windows.MessageBoxButton]::YesNoCancel,
            [System.Windows.MessageBoxImage]::Warning
        )
        $allowSwitch = $false
        if ($answer -eq [System.Windows.MessageBoxResult]::Yes) {
            $allowSwitch = Save-StrategyEditorChanges -StrategyItem $previousItem -AskConfirmation $false -ShowSuccess $false
        } elseif ($answer -eq [System.Windows.MessageBoxResult]::No) {
            $allowSwitch = $true
        }
        if (-not $allowSwitch) {
            $script:StrategySelectionGuard = $true
            try {
                Select-ComboItemByName $cmbEditorStrategy $previousItem.Name
                Select-ComboItemByName $cmbStrategies $previousItem.Name
                Select-ComboItemByName $cmbTestStrategy $previousItem.Name
            } finally { $script:StrategySelectionGuard = $false }
            $script:Preferences.LastStrategy = $previousItem.Name
            Save-Preferences
            $cmbEditorStrategy.IsDropDownOpen = $false
            return
        }
    }

    $script:StrategyEditorSelectedItem = $newItem
    if ($newItem) {
        $script:StrategySelectionGuard = $true
        try {
            Select-ComboItemByName $cmbStrategies $newItem.Name
            Select-ComboItemByName $cmbTestStrategy $newItem.Name
        } finally { $script:StrategySelectionGuard = $false }
        $script:Preferences.LastStrategy = $newItem.Name
        Save-Preferences
        Refresh-ManualDescription
        Update-StrategySelectionUi
    }
    Load-SelectedStrategyArgs
})
$cmbTestStrategy.Add_SelectionChanged({
    if ($script:StrategySelectionGuard -or -not $cmbTestStrategy.SelectedItem) { return }
    $requestedName = [string]$cmbTestStrategy.SelectedItem.Name
    Select-ComboItemByName $cmbEditorStrategy $requestedName
    if (-not $cmbEditorStrategy.SelectedItem -or $cmbEditorStrategy.SelectedItem.Name -ne $requestedName) { return }
    $script:StrategySelectionGuard = $true
    try { Select-ComboItemByName $cmbStrategies $requestedName }
    finally { $script:StrategySelectionGuard = $false }
    $script:Preferences.LastStrategy = $requestedName
    Save-Preferences
    Refresh-ManualDescription
    Update-StrategySelectionUi
})
$cmbListFiles.Add_SelectionChanged({
    if ($script:ListSelectionGuard -or -not $cmbListFiles.SelectedItem) { return }
    if ($cmbListFiles.SelectedItem -ne $script:ListLoadedName -and -not (Confirm-ListEditorChanges)) {
        $script:ListSelectionGuard = $true
        try { $cmbListFiles.SelectedItem = $script:ListLoadedName } finally { $script:ListSelectionGuard = $false }
        return
    }
    Load-SelectedList
    Refresh-ListInfo
})
$txtStrategyArgs.Add_TextChanged({ Update-StrategyEditorState })
$txtStrategyArgs.Add_PreviewKeyDown({
    $eventArgs = $args[1]
    if (([System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Control) -ne 0) {
        if ($eventArgs.Key -eq [System.Windows.Input.Key]::S) {
            $eventArgs.Handled = $true
            if ($btnSaveStrategy.IsEnabled -and $cmbEditorStrategy.SelectedItem) { [void](Save-StrategyEditorChanges -StrategyItem $cmbEditorStrategy.SelectedItem) }
        } elseif ($eventArgs.Key -eq [System.Windows.Input.Key]::F) {
            $eventArgs.Handled = $true
            Find-InStrategyEditor
        }
    }
})

(Find-Control 'BtnInstall').Add_Click({ Invoke-UiAction 'Установка службы...' { $s=Get-SelectedStrategy $cmbStrategies; Install-ZapretService -StrategyPath $s.FullName | Out-Null; Refresh-State } })
(Find-Control 'BtnRestart').Add_Click({
    Invoke-UiAction 'Применение стратегии и перезапуск службы...' {
        $state = Get-ZapretServiceState
        if (-not $state.ServiceInstalled) { throw 'Служба zapret не установлена или повреждена.' }
        $selected = Get-SelectedStrategy $cmbStrategies
        Set-ZapretServiceStrategy -StrategyPath $selected.FullName | Out-Null
        Refresh-State
    }
})
(Find-Control 'BtnRemove').Add_Click({
    $a=[System.Windows.MessageBox]::Show($window,'Удалить службы zapret / WinDivert и остановить winws / winws2?','Подтверждение',[System.Windows.MessageBoxButton]::YesNo,[System.Windows.MessageBoxImage]::Warning)
    if ($a -eq [System.Windows.MessageBoxResult]::Yes) { Invoke-UiAction 'Удаление служб...' { Remove-ZapretServices; Refresh-State } }
})
(Find-Control 'BtnRefresh').Add_Click({ Invoke-UiAction 'Обновление статуса...' { Refresh-Strategies; Refresh-State; Refresh-VersionStatus } })
(Find-Control 'BtnStartStandalone').Add_Click({ Invoke-UiAction 'Ручной запуск...' { $s=Get-SelectedStrategy $cmbStrategies; Set-ZapretStandaloneStrategy -StrategyPath $s.FullName | Out-Null; Start-Sleep -Milliseconds 350; Refresh-State } })
(Find-Control 'BtnStopStandalone').Add_Click({
    $state = Get-ZapretServiceState
    $selected = Get-SelectedStrategy $cmbStrategies
    $manualRunning = [bool]($state.WinwsRunning -and -not $state.ServiceInstalled -and -not $state.ServiceKeyPresent)
    $strategyChanged = [bool](
        $manualRunning -and
        $state.ManualStrategy -and
        -not [string]::Equals(
            [string]$state.ManualStrategy,
            [string]$selected.BaseName,
            [System.StringComparison]::OrdinalIgnoreCase
        )
    )

    if ($strategyChanged) {
        Invoke-UiAction 'Применение стратегии и перезапуск ручного режима...' {
            Set-ZapretStandaloneStrategy -StrategyPath $selected.FullName | Out-Null
            Start-Sleep -Milliseconds 350
            $updatedState = Get-ZapretServiceState
            if (-not $updatedState.WinwsRunning) { throw 'winws / winws2 не запустился после применения стратегии.' }
            Refresh-State
        }
    } else {
        Invoke-UiAction 'Остановка winws / winws2...' { Stop-ZapretStandalone; Refresh-State }
    }
})

# Game Filter, IPSet Filter и fake-файлы только помечаются как изменённые.
# Применение выполняется одной транзакцией и вызывает один перезапуск.
foreach ($combo in @($cmbGameFilter, $cmbYoutubeWS, $cmbIpsetMode, $cmbDiscordFake, $cmbGameFake)) {
    $combo.Add_SelectionChanged({
        if (-not $script:RefreshingControls) { Update-SettingsApplyState }
    })
}

foreach ($textBox in @($txtGameTCPRange, $txtGameUDPRange)) {
    $textBox.Add_TextChanged({
        if (-not $script:RefreshingControls) { Update-SettingsApplyState }
    })
}

$chkUpdateCheck.Add_Click({
    if ($script:RefreshingControls) { return }
    $previousValue = $script:ActiveUpdateCheckEnabled
    try {
        $newValue = [bool]$chkUpdateCheck.IsChecked
        Set-UpdateCheckEnabled -Enabled $newValue
        $script:ActiveUpdateCheckEnabled = $newValue
        (Find-Control 'TxtStatusUpdateCheck').Text = if ($newValue) { 'enabled' } else { 'disabled' }
        Write-ZapretUiLog -Category 'Settings' -Message ("Auto-Update Check: $newValue") | Out-Null
        Set-Status 'Настройка сохранена' $false
    } catch {
        $script:ActiveUpdateCheckEnabled = $previousValue
        $script:RefreshingControls = $true
        try { $chkUpdateCheck.IsChecked = $previousValue }
        finally { $script:RefreshingControls = $false }
        Write-ZapretUiLog -Level 'ERROR' -Category 'Settings' -Message ("Ошибка Auto-Update Check: $($_.Exception.Message)") | Out-Null
        Show-Error 'Auto-Update Check' $_.Exception.Message
    }
})

$btnApplySettings.Add_Click({
    $gameMode = if ($cmbGameFilter.SelectedValue) { [string]$cmbGameFilter.SelectedValue } else { Get-GameFilterMode }
    $ipsetMode = if ($cmbIpsetMode.SelectedValue) { [string]$cmbIpsetMode.SelectedValue } else { Get-IpsetMode }
    $discordPath = if ($cmbDiscordFake.SelectedItem) { [string]$cmbDiscordFake.SelectedItem.FullName } else { $null }
    $gamePath = if ($cmbGameFake.SelectedItem) { [string]$cmbGameFake.SelectedItem.FullName } else { $null }
    $preferred = Get-PreferredStrategyPath
    $result = $null

    Invoke-UiAction 'Применение изменений...' {
        Assert-ZapretSettingsSnapshot -Snapshot $script:SettingsSnapshot
        $result = Apply-ZapretSettingsTransaction -GameFilterMode $gameMode -IpsetMode $ipsetMode -DiscordFakePath $discordPath -GameFakePath $gamePath -GameTCPRange $txtGameTCPRange.Text -GameUDPRange $txtGameUDPRange.Text -YoutubeWSMode ([string]$cmbYoutubeWS.SelectedValue) -PreferredStrategyPath $preferred
        $script:SettingsDirty = $false
        Refresh-State
        if ($result.Changed) {
            Show-Info 'Изменения применены' (($result.ChangedItems -join ', ') + ".`n`n" + $result.RestartMessage)
        }
    }
    Update-SettingsApplyState
})

(Find-Control 'BtnSaveList').Add_Click({ Invoke-UiAction 'Сохранение списка...' { Save-CurrentList } })
(Find-Control 'BtnReloadList').Add_Click({ if (Confirm-ListEditorChanges) { Load-SelectedList -Force; Set-Status 'Файл перечитан' $false } })
(Find-Control 'BtnOpenListsFolder').Add_Click({ Start-Process (Join-Path $env:SystemRoot 'explorer.exe') -ArgumentList ('"'+(Get-ZapretPath 'lists')+'"') })

$btnSaveStrategy.Add_Click({
    if (-not $cmbEditorStrategy.SelectedItem) { Show-Error 'Стратегия' 'Выберите BAT-файл.'; return }
    if (-not $btnSaveStrategy.IsEnabled) { return }
    [void](Save-StrategyEditorChanges -StrategyItem $cmbEditorStrategy.SelectedItem)
})
$btnReloadStrategy.Add_Click({
    $caret = $txtStrategyArgs.CaretIndex
    Load-SelectedStrategyArgs -CaretIndex $caret
    Set-Status 'Изменения отменены' $false
})
$btnSaveStrategyAs.Add_Click({ Save-StrategyEditorAsNew })
(Find-Control 'BtnOpenBackups').Add_Click({ $p=Get-ZapretUiBackupDirectory; Start-Process (Join-Path $env:SystemRoot 'explorer.exe') -ArgumentList ('"'+$p+'"') })

(Find-Control 'BtnFullDiagnostics').Add_Click({
    Start-DiagnosticWorker -Operation Full
})

(Find-Control 'BtnSystemChecks').Add_Click({
    Start-DiagnosticWorker -Operation System
})

(Find-Control 'BtnCurrentTests').Add_Click({
    Start-DiagnosticWorker -Operation Current
})

(Find-Control 'BtnSelectedTests').Add_Click({
    if (-not $cmbTestStrategy.SelectedItem) { Show-Error 'Проверка стратегии' 'Выберите стратегию.'; return }
    $selected = $cmbTestStrategy.SelectedItem
    $answer = [System.Windows.MessageBox]::Show(
        $window,
        "Стратегия «$($selected.BaseName)» будет временно применена на время теста.`n`nПроверка выполняется в фоне, её можно остановить. После завершения исходная конфигурация будет восстановлена. Продолжить?",
        'Проверка стратегии',
        [System.Windows.MessageBoxButton]::YesNo,
        [System.Windows.MessageBoxImage]::Warning
    )
    if ($answer -eq [System.Windows.MessageBoxResult]::Yes) {
        Start-DiagnosticWorker -Operation Selected -StrategyPath $selected.FullName
    }
})

(Find-Control 'BtnCompareStrategies').Add_Click({
    $strategies = @(Get-ZapretStrategies)
    if ($strategies.Count -eq 0) { Show-Error 'Сравнение стратегий' ('Стратегии не найдены по маске: ' + (Get-ZapretStrategySearchDescription)); return }
    $uniqueCount = @($strategies | Where-Object { -not $_.IsDuplicate }).Count
    $duplicateCount = @($strategies | Where-Object { $_.IsDuplicate }).Count
    $answer = [System.Windows.MessageBox]::Show(
        $window,
        "Найдено BAT-стратегий: $($strategies.Count). Уникальных: $uniqueCount. Точных дублей: $duplicateCount.`n`nДубли будут отмечены в журнале и пропущены. Сначала уникальные стратегии проверяются в быстром режиме, затем лучшие профили проходят повторную точную проверку. Служба создаётся один раз, а между профилями меняется только её конфигурация.`n`nИнтерфейс останется доступным, проверку можно остановить. Продолжить?",
        'Проверка всех стратегий',
        [System.Windows.MessageBoxButton]::YesNo,
        [System.Windows.MessageBoxImage]::Warning
    )
    if ($answer -eq [System.Windows.MessageBoxResult]::Yes) {
        Start-DiagnosticWorker -Operation Compare -StrategyPaths @($strategies.FullName)
    }
})

$btnApplyBestStrategy.Add_Click({
    if (-not $script:BestStrategyPath -or -not (Test-Path -LiteralPath $script:BestStrategyPath)) {
        Show-Error 'Лучшая стратегия' 'Сначала выполните проверку всех стратегий.'
        return
    }
    $state = Get-ZapretServiceState
    $current = if ($state.Strategy) { [string]$state.Strategy } else { 'Не установлена' }
    $answer = [System.Windows.MessageBox]::Show(
        $window,
        "Применить лучшую стратегию «$($script:BestStrategyName)» как службу?`n`nТекущая стратегия: $current`n`nЕсли запуск новой стратегии завершится ошибкой, UI попытается восстановить прежнюю конфигурацию.",
        'Применить лучшую стратегию',
        [System.Windows.MessageBoxButton]::YesNo,
        [System.Windows.MessageBoxImage]::Question
    )
    if ($answer -eq [System.Windows.MessageBoxResult]::Yes) {
        Invoke-UiAction 'Применение лучшей стратегии...' {
            $result = Apply-ZapretStrategyWithRollback -StrategyPath $script:BestStrategyPath
            Refresh-Strategies
            $installedState = Get-ZapretServiceState
            if ($installedState.Strategy) {
                foreach ($combo in @($cmbStrategies, $cmbEditorStrategy, $cmbTestStrategy)) {
                    foreach ($item in $combo.Items) {
                        if ($item.BaseName -eq $installedState.Strategy) { $combo.SelectedItem = $item; break }
                    }
                }
                if ($cmbStrategies.SelectedItem) {
                    $script:Preferences.LastStrategy = $cmbStrategies.SelectedItem.Name
                    Save-Preferences
                }
            }
            Refresh-State
            Show-Info 'Стратегия применена' $result.Message
        }
    }
})

$btnOpenLogs.Add_Click({
    try { Open-ZapretUiLogDirectory } catch { Show-Error 'Журнал операций' $_.Exception.Message }
})

$btnStopDiagnostics.Add_Click({ Stop-DiagnosticWorker })

(Find-Control 'BtnClearResults').Add_Click({ if($script:DiagnosticWorker){return};Set-NetworkResults @();Set-SystemResults @();Set-StrategyRanking @();$txtDiagnosticLog.Clear();(Find-Control 'TxtDiagnosticSummary').Text='Результаты очищены.';$txtBestStrategy.Text='Для рейтинга запустите проверку всех стратегий.';$script:BestStrategyName=$null;$script:BestStrategyPath=$null;$btnApplyBestStrategy.IsEnabled=$false;$txtBestStrategy.Foreground=Get-Brush 'MutedBrush';Set-Status 'Очищено' $false })

(Find-Control 'BtnUpdateIpset').Add_Click({ Invoke-UiAction 'Обновление IPSet...' { $r=Update-ZapretIpset;Refresh-State;Refresh-Lists;$txtUpdateOutput.Text="IPSet обновлён.`r`nСтрок из репозитория: $($r.UpstreamLines)`r`nСохранено пользовательских строк: $($r.PreservedCustomLines)`r`nИтоговых строк: $($r.Lines)`r`nФайл: $($r.Path)" } })
(Find-Control 'BtnHostsUpdate').Add_Click({
    $answer = [System.Windows.MessageBox]::Show(
        $window,
        'Записи zapret из репозитория будут автоматически обновлены в системном hosts. Остальные строки будут сохранены, перед изменением создастся резервная копия. Если hosts отсутствует, UI создаст его. Продолжить?',
        'Обновление Hosts File',
        [System.Windows.MessageBoxButton]::YesNo,
        [System.Windows.MessageBoxImage]::Information
    )
    if ($answer -eq [System.Windows.MessageBoxResult]::Yes) {
        Invoke-UiAction 'Обновление Hosts File...' {
            $result = Update-ZapretHostsFile
            $backupText = if ($result.BackupPath) { $result.BackupPath } else { 'не создавалась: исходный hosts отсутствовал' }
            $fileState = if ($result.CreatedNewFile) { 'создан заново' } else { 'обновлён' }
            $txtUpdateOutput.Text = "Hosts File $fileState автоматически.`r`nДобавлено строк: $($result.AddedLines)`r`nУдалено старых управляемых строк: $($result.RemovedOldLines)`r`nФайл: $($result.HostsPath)`r`nРезервная копия: $backupText`r`nDNS-кэш очищен."
        }
    }
})

(Find-Control 'BtnHostsReset').Add_Click({
    $answer = [System.Windows.MessageBox]::Show(
        $window,
        'Удалить из системного hosts записи, добавленные Zapret UI и совпадающие с текущим списком проекта? Остальные пользовательские строки будут сохранены.',
        'Сброс Hosts File',
        [System.Windows.MessageBoxButton]::YesNo,
        [System.Windows.MessageBoxImage]::Warning
    )
    if ($answer -eq [System.Windows.MessageBoxResult]::Yes) {
        Invoke-UiAction 'Сброс Hosts File...' {
            $result = Reset-ZapretHostsFile
            if ($result.FileWasMissing) {
                $txtUpdateOutput.Text = "Сброс не требовался: системный Hosts File отсутствует.`r`nПуть: $($result.HostsPath)"
            } else {
                $txtUpdateOutput.Text = "Hosts File очищен от записей zapret.`r`nУдалено строк: $($result.RemovedLines)`r`nФайл: $($result.HostsPath)`r`nРезервная копия: $($result.BackupPath)`r`nDNS-кэш очищен."
            }
        }
    }
})
(Find-Control 'BtnCheckUiVersion').Add_Click({
    Invoke-UiAction 'Проверка версии UI...' {
        $result = Get-ZapretUiVersionStatus -LocalVersion $script:UiVersion
        $latestText = if ($result.Latest) { $result.Latest } else { 'не получена' }
        $message = if ($result.UpdateAvailable) { 'Доступно обновление ZapretUI.' }
            elseif ($result.UpToDate) { 'Версия UI актуальна.' }
            elseif ($result.LocalIsNewer) { 'Установленная версия UI новее опубликованной в репозитории.' }
            else { "Не удалось проверить обновления UI.`r`n$($result.Error)" }
        $txtUpdateOutput.Text = "ZapretUI`r`nЛокальная версия UI: $($result.Local)`r`nВерсия UI в репозитории: $latestText`r`n`r`n$message"
    }
})

(Find-Control 'BtnCheckVersion').Add_Click({
    Invoke-UiAction 'Проверка версии ZAPRET...' {
        Refresh-VersionStatus
        $latestText = if ($script:VersionStatus.Latest) { $script:VersionStatus.Latest } else { 'не получена' }
        $message = if ($script:VersionStatus.UpdateAvailable) { 'Доступно обновление ZAPRET.' }
            elseif ($script:VersionStatus.UpToDate) { 'Версия ZAPRET актуальна.' }
            elseif ($script:VersionStatus.LocalIsNewer) { 'Установленная версия ZAPRET новее опубликованной.' }
            else { 'Не удалось получить удалённую версию ZAPRET.' }
        $txtUpdateOutput.Text = "ZAPRET`r`nЛокальная версия ZAPRET: $($script:VersionStatus.Local)`r`nВерсия ZAPRET в репозитории: $latestText`r`n`r`n$message"
    }
})

(Find-Control 'BtnVersion').Add_Click({
    if ($script:VersionStatus -and $script:VersionStatus.UpdateAvailable) {
        $message = "Доступно обновление zapret:`n`n$($script:VersionStatus.Local)  →  $($script:VersionStatus.Latest)`n`nПользовательские *-user.txt, активные fake-файлы, настройки и отдельный каталог стратегий будут временно сохранены.`n`nУстановить обновление?"
        $answer = [System.Windows.MessageBox]::Show($window, $message, 'Обновление zapret', [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Question)
        if ($answer -eq [System.Windows.MessageBoxResult]::Yes) {
            try { Start-ZapretAutomaticUpdate }
            catch {
                Write-ZapretUiLog -Level 'ERROR' -Category 'Update' -Message ("Не удалось запустить обновление: $($_.Exception.Message)") | Out-Null
                Show-Error 'Обновление zapret' $_.Exception.Message
            }
        }
    } else {
        Start-Process $script:RepoUrl
    }
})

Refresh-Strategies
Refresh-Lists
Refresh-State
Update-SettingsApplyState
Refresh-VersionStatus -LocalOnly
Load-SelectedList
Load-SelectedStrategyArgs
$mainTabs.SelectedIndex=0
$initial=Find-Control 'NavStatus';$initial.Background=New-Object Windows.Media.SolidColorBrush ([Windows.Media.Color]::FromRgb(20,48,62));$initial.BorderBrush=New-Object Windows.Media.SolidColorBrush ([Windows.Media.Color]::FromRgb(31,101,115))
$window.Add_Loaded({ Register-InfoIcons -Parent $rootGrid; if (Get-UpdateCheckEnabled) { Start-VersionStatusCheck } })
$window.Add_Deactivated({ Hide-InfoPopup })
$window.Add_Closing({
    param($sender, $eventArgs)
    if ($script:DiagnosticWorker) {
        $eventArgs.Cancel = $true
        $script:CloseAfterDiagnostics = $true
        Stop-DiagnosticWorker
    } elseif ($script:UiActionInProgress) {
        $eventArgs.Cancel = $true
    } else {
        if (Get-StrategyEditorIsDirty) {
            $answer = [Windows.MessageBox]::Show($window, 'Сохранить изменения стратегии перед закрытием?', 'Несохранённые изменения', [Windows.MessageBoxButton]::YesNoCancel, [Windows.MessageBoxImage]::Question)
            if ($answer -eq [Windows.MessageBoxResult]::Cancel) { $eventArgs.Cancel=$true; return }
            if ($answer -eq [Windows.MessageBoxResult]::Yes -and -not (Save-StrategyEditorChanges -StrategyItem $cmbEditorStrategy.SelectedItem -AskConfirmation $false -ShowSuccess $false)) { $eventArgs.Cancel=$true; return }
        }
        if (-not (Confirm-ListEditorChanges)) { $eventArgs.Cancel=$true }
    }
})
$window.Add_Closed({ Stop-VersionStatusCheck; Write-ZapretUiLog -Category 'Application' -Message 'Закрытие ZapretUI' | Out-Null; Hide-InfoPopup; Save-Preferences })
try { [void]$window.ShowDialog() }
finally {
    if ($script:OwnsInstanceMutex) { $script:InstanceMutex.ReleaseMutex() }
    $script:InstanceMutex.Dispose()
}
