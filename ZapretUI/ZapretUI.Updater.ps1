[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$Root,
    [int]$UiPid = 0,
    [string]$CurrentVersion,
    [string]$ExpectedVersion,
    [string]$ReadyEventName
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase

try {
    if (-not ('ZapretUiUpdaterNativeShell' -as [type])) {
        Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class ZapretUiUpdaterNativeShell {
    [DllImport("shell32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);
}
"@
    }
    [void][ZapretUiUpdaterNativeShell]::SetCurrentProcessExplicitAppUserModelID('Flowseal.ZapretUI.Updater')
} catch {}

$uiDataRoot = Join-Path $(if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } elseif ($env:APPDATA) { $env:APPDATA } else { $env:TEMP }) 'ZapretUI'
$logDirectory = Join-Path $uiDataRoot 'logs'
$updateDirectory = Join-Path $uiDataRoot 'updates'
$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$logPath = Join-Path $logDirectory ("ZapretUI-Update-{0}.log" -f (Get-Date -Format 'yyyy-MM-dd'))
$workDirectory = Join-Path $updateDirectory ("update-$timestamp")
$archivePath = Join-Path $workDirectory 'release.zip'
$extractDirectory = Join-Path $workDirectory 'extracted'
$preserveDirectory = Join-Path $workDirectory 'preserved'
$repoApiUrl = 'https://api.github.com/repos/Flowseal/zapret-discord-youtube/releases/latest'

$state = [hashtable]::Synchronized(@{
    Stage = 'Подготовка обновления...'
    Detail = 'Ожидание запуска отдельного процесса обновления.'
    Percent = 0
    DownloadedBytes = [int64]0
    TotalBytes = [int64]0
    CanCancel = $true
    CancelRequested = $false
    Completed = $false
    Success = $false
    Cancelled = $false
    Error = $null
    LatestVersion = $ExpectedVersion
})

[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="ZapretUI" Width="620" Height="365"
        MinWidth="620" MinHeight="365" MaxWidth="620" MaxHeight="365"
        ResizeMode="NoResize" WindowStartupLocation="CenterScreen"
        Background="#0C1014" Foreground="#E7EDF3"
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
        <SolidColorBrush x:Key="CardBrush" Color="#121A22"/>
        <SolidColorBrush x:Key="BorderBrush" Color="#263543"/>
        <SolidColorBrush x:Key="InputBrush" Color="#0C1218"/>
        <SolidColorBrush x:Key="TextBrush" Color="#E7EDF3"/>
        <SolidColorBrush x:Key="MutedBrush" Color="#8D9AA7"/>
        <SolidColorBrush x:Key="SuccessBrush" Color="#2ECF8F"/>
        <SolidColorBrush x:Key="WarningBrush" Color="#F3C969"/>
        <SolidColorBrush x:Key="ErrorBrush" Color="#F2777A"/>

        <Style TargetType="TextBlock">
            <Setter Property="Foreground" Value="{StaticResource TextBrush}"/>
        </Style>

        <Style x:Key="ButtonBase" TargetType="Button">
            <Setter Property="MinHeight" Value="34"/>
            <Setter Property="Padding" Value="14,6"/>
            <Setter Property="Margin" Value="8,0,0,0"/>
            <Setter Property="Foreground" Value="{StaticResource TextBrush}"/>
            <Setter Property="Background" Value="#18232D"/>
            <Setter Property="BorderBrush" Value="#314555"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="ButtonBorder" Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="7" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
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

        <Style x:Key="UpdateProgress" TargetType="ProgressBar">
            <Setter Property="Height" Value="12"/>
            <Setter Property="Minimum" Value="0"/>
            <Setter Property="Maximum" Value="100"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ProgressBar">
                        <Border Background="{StaticResource InputBrush}" BorderBrush="{StaticResource BorderBrush}"
                                BorderThickness="1" CornerRadius="6" ClipToBounds="True">
                            <Grid x:Name="PART_Track" ClipToBounds="True">
                                <Border x:Name="PART_Indicator" HorizontalAlignment="Left"
                                        Background="{StaticResource AccentBrush}" CornerRadius="5"/>
                            </Grid>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>

    <Grid Background="{StaticResource AppBackground}">
        <Grid.RowDefinitions>
            <RowDefinition Height="4"/>
            <RowDefinition Height="*"/>
        </Grid.RowDefinitions>

        <Border Grid.Row="0" Background="{StaticResource AccentBrush}"/>

        <Grid Grid.Row="1" Margin="24,20,24,20">
            <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="18"/>
                <RowDefinition Height="*"/>
                <RowDefinition Height="16"/>
                <RowDefinition Height="Auto"/>
            </Grid.RowDefinitions>

            <StackPanel Grid.Row="0" VerticalAlignment="Center">
                <TextBlock Text="Обновление Zapret" FontSize="19" FontWeight="SemiBold"/>
                <TextBlock x:Name="TxtVersions" Margin="0,5,0,0" Foreground="{StaticResource MutedBrush}"/>
            </StackPanel>

            <Border Grid.Row="2" Background="{StaticResource CardBrush}" BorderBrush="{StaticResource BorderBrush}"
                    BorderThickness="1" CornerRadius="10" Padding="18">
                <Grid>
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="22"/>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>

                    <Grid Grid.Row="0">
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="Auto"/>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="Auto"/>
                        </Grid.ColumnDefinitions>
                        <Ellipse x:Name="StatusDot" Width="9" Height="9" Fill="#65B7FF" Margin="0,1,10,0" VerticalAlignment="Center"/>
                        <TextBlock x:Name="TxtStage" Grid.Column="1" FontSize="14" FontWeight="SemiBold" Text="Подготовка обновления..."/>
                        <TextBlock x:Name="TxtPercent" Grid.Column="2" FontSize="14" FontWeight="SemiBold" Text="0%"/>
                    </Grid>

                    <TextBlock x:Name="TxtDetail" Grid.Row="1" Margin="19,9,0,0" Foreground="{StaticResource MutedBrush}"
                               TextWrapping="Wrap" MaxHeight="48" Text="Ожидание запуска отдельного процесса обновления."/>

                    <ProgressBar x:Name="UpdateProgress" Grid.Row="3" Style="{StaticResource UpdateProgress}" Value="0"/>

                    <TextBlock x:Name="TxtTransfer" Grid.Row="4" Margin="0,11,0,0"
                               Foreground="{StaticResource MutedBrush}" Text=""/>
                </Grid>
            </Border>

            <Grid Grid.Row="4">
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <TextBlock x:Name="TxtFooter" VerticalAlignment="Center" Foreground="{StaticResource MutedBrush}"
                           Text=""/>
                <StackPanel Grid.Column="1" Orientation="Horizontal">
                    <Button x:Name="BtnOpenLog" Content="Открыть журнал" Style="{StaticResource ButtonBase}" Visibility="Collapsed"/>
                    <Button x:Name="BtnCancel" Content="Отмена" Style="{StaticResource ButtonBase}"/>
                    <Button x:Name="BtnClose" Content="Закрыть" Style="{StaticResource PrimaryButton}" Visibility="Collapsed"/>
                </StackPanel>
            </Grid>
        </Grid>
    </Grid>
</Window>
'@

$reader = New-Object System.Xml.XmlNodeReader -ArgumentList $xaml
$window = [Windows.Markup.XamlReader]::Load($reader)

function Find-Control([string]$Name) { $window.FindName($Name) }

$txtVersions = Find-Control 'TxtVersions'
$txtStage = Find-Control 'TxtStage'
$txtDetail = Find-Control 'TxtDetail'
$txtPercent = Find-Control 'TxtPercent'
$txtTransfer = Find-Control 'TxtTransfer'
$txtFooter = Find-Control 'TxtFooter'
$statusDot = Find-Control 'StatusDot'
$progressBar = Find-Control 'UpdateProgress'
$btnCancel = Find-Control 'BtnCancel'
$btnOpenLog = Find-Control 'BtnOpenLog'
$btnClose = Find-Control 'BtnClose'

$currentDisplay = if (($CurrentVersion + '').Trim()) { ($CurrentVersion + '').Trim() } else { 'неизвестно' }
$expectedDisplay = if (($ExpectedVersion + '').Trim()) { ($ExpectedVersion + '').Trim() } else { 'последняя версия' }
$txtVersions.Text = "Текущая версия: $currentDisplay    →    Новая версия: $expectedDisplay"

try {
    $iconPath = Join-Path $PSScriptRoot 'ico\1.ico'
    if (Test-Path -LiteralPath $iconPath -PathType Leaf) {
        $iconBytes = [System.IO.File]::ReadAllBytes($iconPath)
        $iconStream = [System.IO.MemoryStream]::new($iconBytes, $false)
        try {
            $icon = [System.Windows.Media.Imaging.BitmapFrame]::Create(
                $iconStream,
                [System.Windows.Media.Imaging.BitmapCreateOptions]::PreservePixelFormat,
                [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
            )
            $icon.Freeze()
            $window.Icon = $icon
        } finally {
            $iconStream.Dispose()
        }
    }
} catch {}

function Format-ByteSize {
    param([int64]$Bytes)
    if ($Bytes -ge 1GB) { return ('{0:N1} ГБ' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N1} МБ' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:N1} КБ' -f ($Bytes / 1KB)) }
    return "$Bytes Б"
}

function Start-UiAgain {
    try {
        $vbs = Join-Path $Root 'ZapretUI.vbs'
        if (Test-Path -LiteralPath $vbs -PathType Leaf) {
            Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\wscript.exe') -ArgumentList ('"' + $vbs + '"') | Out-Null
        }
    } catch {}
}

$workerScript = {
    param(
        [string]$Root,
        [int]$UiPid,
        [string]$ExpectedVersion,
        [hashtable]$State,
        [string]$LogPath,
        [string]$LogDirectory,
        [string]$WorkDirectory,
        [string]$ArchivePath,
        [string]$ExtractDirectory,
        [string]$PreserveDirectory,
        [string]$RepoApiUrl
    )

    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    $script:serviceWasRunning = $false

    function Set-UpdateState {
        param(
            [string]$Stage,
            [string]$Detail,
            [Nullable[int]]$Percent,
            [Nullable[bool]]$CanCancel
        )
        if ($PSBoundParameters.ContainsKey('Stage')) { $State.Stage = $Stage }
        if ($PSBoundParameters.ContainsKey('Detail')) { $State.Detail = $Detail }
        if ($PSBoundParameters.ContainsKey('Percent')) { $State.Percent = [Math]::Max(0, [Math]::Min(100, [int]$Percent)) }
        if ($PSBoundParameters.ContainsKey('CanCancel')) { $State.CanCancel = [bool]$CanCancel }
    }

    function Write-UpdateLog {
        param([ValidateSet('INFO','WARN','ERROR')][string]$Level = 'INFO', [string]$Message)
        try {
            if (-not (Test-Path -LiteralPath $LogDirectory)) { New-Item -ItemType Directory -Path $LogDirectory -Force | Out-Null }
            $text = (($Message + '') -replace "`r`n", ' ' -replace "`r|`n", ' ').Trim()
            Add-Content -LiteralPath $LogPath -Value ('[{0}] [{1}] [Updater] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'), $Level, $text) -Encoding UTF8
        } catch {}
    }

    function Test-UpdateCancellation {
        if ([bool]$State.CancelRequested -and [bool]$State.CanCancel) {
            throw ([System.OperationCanceledException]::new('Обновление отменено пользователем.'))
        }
    }

    function Get-GitHubHeaders {
        return @{
            Accept = 'application/vnd.github+json'
            'User-Agent' = 'ZapretUI-Updater'
            'X-GitHub-Api-Version' = '2022-11-28'
        }
    }

    function Assert-TrustedDownloadUrl {
        param([Parameter(Mandatory=$true)][string]$Url)
        $uri = [Uri]$Url
        $allowed = @('github.com', 'api.github.com', 'objects.githubusercontent.com')
        if ($uri.Scheme -ne 'https' -or $allowed -notcontains $uri.Host.ToLowerInvariant()) {
            throw "Получен недоверенный адрес загрузки: $Url"
        }
    }

    function Get-LatestRelease {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        return Invoke-RestMethod -Uri $RepoApiUrl -Headers (Get-GitHubHeaders) -UseBasicParsing -TimeoutSec 30
    }

    function Select-ReleaseDownload {
        param([Parameter(Mandatory=$true)]$Release)
        $zipAssets = @($Release.assets | Where-Object { $_.name -match '(?i)\.zip$' })
        $asset = $zipAssets |
            Sort-Object @{ Expression = { if ($_.name -match '(?i)^zapret-discord-youtube[-_].*\.zip$') { 0 } else { 1 } } },
                        @{ Expression = { -[int64]$_.size } } |
            Select-Object -First 1

        if ($asset) {
            return [PSCustomObject]@{
                Url = [string]$asset.browser_download_url
                Name = [string]$asset.name
                Digest = [string]$asset.digest
                Size = [int64]$asset.size
            }
        }

        if (-not $Release.zipball_url) { throw 'В последнем релизе не найден ZIP-архив.' }
        return [PSCustomObject]@{
            Url = [string]$Release.zipball_url
            Name = 'source.zip'
            Digest = $null
            Size = [int64]0
        }
    }

    function Download-ReleaseArchive {
        param([string]$Url, [string]$Destination, [hashtable]$Headers)
        Add-Type -AssemblyName System.Net.Http
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

        $handler = New-Object System.Net.Http.HttpClientHandler
        $handler.AllowAutoRedirect = $true
        $client = [System.Net.Http.HttpClient]::new($handler)
        $client.Timeout = [TimeSpan]::FromMinutes(10)
        $client.DefaultRequestHeaders.UserAgent.ParseAdd('ZapretUI-Updater')
        $client.DefaultRequestHeaders.Accept.ParseAdd('application/octet-stream')

        $response = $null
        $inputStream = $null
        $outputStream = $null
        try {
            $response = $client.GetAsync($Url, [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead).Result
            $response.EnsureSuccessStatusCode()
            $total = [int64]0
            if ($response.Content.Headers.ContentLength) { $total = [int64]$response.Content.Headers.ContentLength }
            $State.TotalBytes = $total
            $State.DownloadedBytes = [int64]0

            $inputStream = $response.Content.ReadAsStreamAsync().Result
            $outputStream = [System.IO.File]::Open($Destination, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
            $buffer = New-Object byte[] 65536
            $downloaded = [int64]0
            $lastUiUpdate = [DateTime]::UtcNow

            while (($read = $inputStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
                Test-UpdateCancellation
                $outputStream.Write($buffer, 0, $read)
                $downloaded += $read
                if ((([DateTime]::UtcNow - $lastUiUpdate).TotalMilliseconds -ge 90) -or ($total -gt 0 -and $downloaded -ge $total)) {
                    $State.DownloadedBytes = $downloaded
                    if ($total -gt 0) {
                        $fraction = [Math]::Min(1.0, $downloaded / [double]$total)
                        $State.Percent = 10 + [int][Math]::Round(50 * $fraction)
                    }
                    $lastUiUpdate = [DateTime]::UtcNow
                }
            }
            $State.DownloadedBytes = $downloaded
            if ($State.TotalBytes -le 0) { $State.TotalBytes = $downloaded }
            $State.Percent = 60
        } finally {
            if ($outputStream) { $outputStream.Dispose() }
            if ($inputStream) { $inputStream.Dispose() }
            if ($response) { $response.Dispose() }
            if ($client) { $client.Dispose() }
            if ($handler) { $handler.Dispose() }
        }
    }

    function Get-FileSha256 {
        param([Parameter(Mandatory=$true)][string]$Path)
        return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
    }

    function Get-ReleasePayloadRoot {
        param([Parameter(Mandatory=$true)][string]$ExtractRoot)
        $candidates = New-Object 'System.Collections.Generic.List[string]'
        [void]$candidates.Add($ExtractRoot)
        Get-ChildItem -LiteralPath $ExtractRoot -Directory -Recurse -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName.Split([IO.Path]::DirectorySeparatorChar).Count -le ($ExtractRoot.Split([IO.Path]::DirectorySeparatorChar).Count + 3) } |
            ForEach-Object { [void]$candidates.Add($_.FullName) }

        foreach ($candidate in $candidates) {
            $hasBinary = Test-Path -LiteralPath (Join-Path $candidate 'bin\winws.exe') -PathType Leaf
            $hasVersion = Test-Path -LiteralPath (Join-Path $candidate '.service\version.txt') -PathType Leaf
            $hasService = Test-Path -LiteralPath (Join-Path $candidate 'service.bat') -PathType Leaf
            if ($hasBinary -and ($hasVersion -or $hasService)) { return $candidate }
        }
        throw 'Загруженный архив не похож на релиз zapret-discord-youtube.'
    }

    function Copy-DirectoryContent {
        param([Parameter(Mandatory=$true)][string]$Source, [Parameter(Mandatory=$true)][string]$Destination)
        if (-not (Test-Path -LiteralPath $Destination)) { New-Item -ItemType Directory -Path $Destination -Force | Out-Null }
        Get-ChildItem -LiteralPath $Source -Force | ForEach-Object {
            Copy-Item -LiteralPath $_.FullName -Destination $Destination -Recurse -Force
        }
    }

    function Save-PreservedFiles {
        param([Parameter(Mandatory=$true)][string]$ProjectRoot)
        if (-not (Test-Path -LiteralPath $PreserveDirectory)) { New-Item -ItemType Directory -Path $PreserveDirectory -Force | Out-Null }

        $relativeFiles = New-Object 'System.Collections.Generic.List[string]'
        foreach ($relative in @('ZapretUI.vbs', 'utils\game_filter.enabled', 'utils\check_updates.enabled', 'bin\ACTIVE_DISCORD_UDP.bin', 'bin\ACTIVE_GAME_UDP.bin')) {
            [void]$relativeFiles.Add($relative)
        }

        $listsDirectory = Join-Path $ProjectRoot 'lists'
        if (Test-Path -LiteralPath $listsDirectory) {
            Get-ChildItem -LiteralPath $listsDirectory -File -Filter '*-user.txt' -ErrorAction SilentlyContinue | ForEach-Object {
                [void]$relativeFiles.Add(('lists\' + $_.Name))
            }
        }

        $settingsPath = Join-Path $ProjectRoot 'ZapretUI\config\settings.psd1'
        if (Test-Path -LiteralPath $settingsPath) {
            try {
                $settings = Import-PowerShellDataFile -Path $settingsPath
                $strategyDirectory = [string]$settings.StrategyDirectory
                if ($strategyDirectory -and $strategyDirectory -ne '.' -and -not [IO.Path]::IsPathRooted($strategyDirectory)) {
                    $strategyFullPath = [IO.Path]::GetFullPath((Join-Path $ProjectRoot $strategyDirectory))
                    if ($strategyFullPath.StartsWith([IO.Path]::GetFullPath($ProjectRoot), [StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath $strategyFullPath)) {
                        $relativeStrategy = $strategyFullPath.Substring(([IO.Path]::GetFullPath($ProjectRoot)).TrimEnd('\').Length).TrimStart('\')
                        $target = Join-Path $PreserveDirectory $relativeStrategy
                        New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force | Out-Null
                        Copy-Item -LiteralPath $strategyFullPath -Destination $target -Recurse -Force
                        Write-UpdateLog -Message "Сохранён пользовательский каталог стратегий: $relativeStrategy"
                    }
                }
            } catch {
                Write-UpdateLog -Level 'WARN' -Message "Не удалось прочитать StrategyDirectory: $($_.Exception.Message)"
            }
        }

        foreach ($relative in ($relativeFiles | Select-Object -Unique)) {
            $source = Join-Path $ProjectRoot $relative
            if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { continue }
            $destination = Join-Path $PreserveDirectory $relative
            $parent = Split-Path -Parent $destination
            if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
            Copy-Item -LiteralPath $source -Destination $destination -Force
        }
    }

    function Restore-PreservedFiles {
        param([Parameter(Mandatory=$true)][string]$ProjectRoot)
        if (Test-Path -LiteralPath $PreserveDirectory) {
            Copy-DirectoryContent -Source $PreserveDirectory -Destination $ProjectRoot
        }
    }

    function Copy-PayloadWithProgress {
        param([string]$Source, [string]$Destination)
        $sourceFull = [IO.Path]::GetFullPath($Source).TrimEnd('\')
        $files = @(Get-ChildItem -LiteralPath $Source -File -Recurse -Force -ErrorAction Stop | Where-Object {
            $relative = $_.FullName.Substring($sourceFull.Length).TrimStart('\')
            -not ($relative -eq 'ZapretUI.vbs' -or $relative.StartsWith('ZapretUI\', [StringComparison]::OrdinalIgnoreCase))
        })

        $count = $files.Count
        $index = 0
        foreach ($file in $files) {
            $index++
            $relative = $file.FullName.Substring($sourceFull.Length).TrimStart('\')
            $target = Join-Path $Destination $relative
            $parent = Split-Path -Parent $target
            if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
            Copy-Item -LiteralPath $file.FullName -Destination $target -Force
            if ($count -gt 0) {
                $State.Percent = 84 + [int][Math]::Round(10 * ($index / [double]$count))
                $State.Detail = "Копирование файлов: $index из $count"
            }
        }
    }

    function Sync-CustomLayoutFromPayload {
        param([string]$ProjectRoot, [string]$PayloadRoot)
        $settingsPath = Join-Path $ProjectRoot 'ZapretUI\config\settings.psd1'
        if (-not (Test-Path -LiteralPath $settingsPath -PathType Leaf)) { return }

        try { $settings = Import-PowerShellDataFile -Path $settingsPath }
        catch {
            Write-UpdateLog -Level 'WARN' -Message "Не удалось синхронизировать пользовательскую структуру: $($_.Exception.Message)"
            return
        }

        $projectFullPath = [IO.Path]::GetFullPath($ProjectRoot).TrimEnd('\')
        $serviceSetting = [string]$settings.ServiceScript
        if ($serviceSetting -and $serviceSetting -ne '.\service.bat' -and $serviceSetting -ne 'service.bat' -and -not [IO.Path]::IsPathRooted($serviceSetting)) {
            $sourceService = Join-Path $PayloadRoot 'service.bat'
            $targetService = [IO.Path]::GetFullPath((Join-Path $ProjectRoot $serviceSetting))
            if ($targetService.StartsWith($projectFullPath, [StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath $sourceService -PathType Leaf)) {
                $targetParent = Split-Path -Parent $targetService
                if (-not (Test-Path -LiteralPath $targetParent)) { New-Item -ItemType Directory -Path $targetParent -Force | Out-Null }
                Copy-Item -LiteralPath $sourceService -Destination $targetService -Force
                Write-UpdateLog -Message "Обновлён настроенный ServiceScript: $serviceSetting"
            }
        }

        $strategySetting = [string]$settings.StrategyDirectory
        if ($strategySetting -and $strategySetting -ne '.' -and -not [IO.Path]::IsPathRooted($strategySetting)) {
            $targetStrategyDirectory = [IO.Path]::GetFullPath((Join-Path $ProjectRoot $strategySetting))
            if ($targetStrategyDirectory.StartsWith($projectFullPath, [StringComparison]::OrdinalIgnoreCase)) {
                if (-not (Test-Path -LiteralPath $targetStrategyDirectory)) { New-Item -ItemType Directory -Path $targetStrategyDirectory -Force | Out-Null }
                $officialStrategies = @(Get-ChildItem -LiteralPath $PayloadRoot -File -Filter '*.bat' -ErrorAction SilentlyContinue | Where-Object {
                    $_.Name -ne 'service.bat' -and (Select-String -LiteralPath $_.FullName -Pattern 'winws\.exe' -Quiet -ErrorAction SilentlyContinue)
                })
                foreach ($strategy in $officialStrategies) {
                    Copy-Item -LiteralPath $strategy.FullName -Destination (Join-Path $targetStrategyDirectory $strategy.Name) -Force
                }
                if ($officialStrategies.Count -gt 0) {
                    Write-UpdateLog -Message ("Синхронизировано официальных стратегий в {0}: {1}" -f $strategySetting, $officialStrategies.Count)
                }
            }
        }
    }

    function Stop-ZapretRuntime {
        $service = Get-Service -Name 'zapret' -ErrorAction SilentlyContinue
        if ($service) {
            $script:serviceWasRunning = ($service.Status -eq 'Running')
            if ($service.Status -ne 'Stopped') {
                Stop-Service -Name 'zapret' -Force -ErrorAction Stop
                $service.WaitForStatus([System.ServiceProcess.ServiceControllerStatus]::Stopped, [TimeSpan]::FromSeconds(20))
            }
        }

        try {
            Get-CimInstance Win32_Process -Filter "Name='winws.exe'" -ErrorAction SilentlyContinue | ForEach-Object {
                $path = [string]$_.ExecutablePath
                if ($path -and $path.StartsWith([IO.Path]::GetFullPath($Root), [StringComparison]::OrdinalIgnoreCase)) {
                    Invoke-CimMethod -InputObject $_ -MethodName Terminate -ErrorAction SilentlyContinue | Out-Null
                }
            }
        } catch {
            Write-UpdateLog -Level 'WARN' -Message "Не удалось проверить ручные процессы winws.exe: $($_.Exception.Message)"
        }
    }

    function Start-ZapretRuntimeIfNeeded {
        if ($script:serviceWasRunning -and (Get-Service -Name 'zapret' -ErrorAction SilentlyContinue)) {
            Start-Service -Name 'zapret' -ErrorAction Stop
            (Get-Service -Name 'zapret').WaitForStatus([System.ServiceProcess.ServiceControllerStatus]::Running, [TimeSpan]::FromSeconds(20))
        }
    }

    try {
        $Root = [IO.Path]::GetFullPath($Root).TrimEnd('\')
        if (-not (Test-Path -LiteralPath $Root -PathType Container)) { throw "Корень проекта не найден: $Root" }
        if (-not (Test-Path -LiteralPath $WorkDirectory)) { New-Item -ItemType Directory -Path $WorkDirectory -Force | Out-Null }
        if (-not (Test-Path -LiteralPath $ExtractDirectory)) { New-Item -ItemType Directory -Path $ExtractDirectory -Force | Out-Null }

        Write-UpdateLog -Message "Запуск обновления. Корень: $Root; ожидаемая версия: $ExpectedVersion"
        Set-UpdateState -Stage 'Ожидание закрытия ZapretUI...' -Detail 'Окно обновления готово. Основной интерфейс завершает работу.' -Percent 3 -CanCancel $true

        if ($UiPid -gt 0) {
            try { Wait-Process -Id $UiPid -Timeout 20 -ErrorAction SilentlyContinue } catch {}
        }
        Test-UpdateCancellation

        Set-UpdateState -Stage 'Получение информации о релизе...' -Detail 'Подключение к официальному репозиторию Flowseal.' -Percent 6 -CanCancel $true
        $release = Get-LatestRelease
        $latestVersion = ([string]$release.tag_name).Trim() -replace '^[vV]', ''
        if (-not $latestVersion) { throw 'GitHub API не вернул номер последнего релиза.' }
        $State.LatestVersion = $latestVersion
        $expectedNormalized = (($ExpectedVersion + '').Trim() -replace '^[vV]', '')
        if ($expectedNormalized -and $latestVersion -ne $expectedNormalized) {
            Write-UpdateLog -Level 'WARN' -Message "Версия релиза изменилась во время обновления: ожидалась $ExpectedVersion, получена $latestVersion"
        }
        Test-UpdateCancellation

        $download = Select-ReleaseDownload -Release $release
        Assert-TrustedDownloadUrl -Url $download.Url
        Set-UpdateState -Stage 'Загрузка обновления...' -Detail $download.Name -Percent 10 -CanCancel $true
        Write-UpdateLog -Message "Загрузка $($download.Name) для версии $latestVersion"
        Download-ReleaseArchive -Url $download.Url -Destination $ArchivePath -Headers (Get-GitHubHeaders)

        if (-not (Test-Path -LiteralPath $ArchivePath -PathType Leaf) -or (Get-Item -LiteralPath $ArchivePath).Length -lt 1024) {
            throw 'Загруженный архив пуст или повреждён.'
        }
        Test-UpdateCancellation

        Set-UpdateState -Stage 'Проверка архива...' -Detail 'Проверка целостности загруженного релиза.' -Percent 64 -CanCancel $true
        if ($download.Digest -match '^sha256:(?<hash>[0-9a-fA-F]{64})$') {
            $actualHash = Get-FileSha256 -Path $ArchivePath
            if ($actualHash -ne $Matches.hash.ToLowerInvariant()) { throw 'SHA-256 загруженного архива не совпадает с digest релиза.' }
            Write-UpdateLog -Message 'SHA-256 архива подтверждён.'
        }
        Test-UpdateCancellation

        Set-UpdateState -Stage 'Распаковка обновления...' -Detail 'Подготовка файлов официального релиза.' -Percent 69 -CanCancel $true
        Expand-Archive -LiteralPath $ArchivePath -DestinationPath $ExtractDirectory -Force
        $payloadRoot = Get-ReleasePayloadRoot -ExtractRoot $ExtractDirectory
        Write-UpdateLog -Message "Корень распакованного релиза: $payloadRoot"
        Test-UpdateCancellation

        Set-UpdateState -Stage 'Сохранение пользовательских файлов...' -Detail 'Временное сохранение списков, настроек и выбранных fake-файлов.' -Percent 76 -CanCancel $true
        Save-PreservedFiles -ProjectRoot $Root
        Test-UpdateCancellation

        Set-UpdateState -Stage 'Остановка zapret...' -Detail 'Подготовка службы и процессов к замене файлов.' -Percent 81 -CanCancel $false
        Stop-ZapretRuntime

        Set-UpdateState -Stage 'Установка обновления...' -Detail 'Копирование файлов официального релиза.' -Percent 84 -CanCancel $false
        Copy-PayloadWithProgress -Source $payloadRoot -Destination $Root

        Set-UpdateState -Stage 'Восстановление настроек...' -Detail 'Возврат пользовательских списков, fake-файлов и структуры каталогов.' -Percent 95 -CanCancel $false
        Restore-PreservedFiles -ProjectRoot $Root
        Sync-CustomLayoutFromPayload -ProjectRoot $Root -PayloadRoot $payloadRoot

        Set-UpdateState -Stage 'Проверка установленной версии...' -Detail 'Контроль результата обновления.' -Percent 97 -CanCancel $false
        $installedVersionPath = Join-Path $Root '.service\version.txt'
        if (Test-Path -LiteralPath $installedVersionPath) {
            $installedVersion = ((Get-Content -LiteralPath $installedVersionPath -TotalCount 1) + '').Trim() -replace '^[vV]', ''
            if ($installedVersion -and $installedVersion -ne $latestVersion) {
                throw "После обновления обнаружена версия $installedVersion вместо $latestVersion."
            }
        }

        Set-UpdateState -Stage 'Запуск службы...' -Detail 'Возврат zapret в прежнее рабочее состояние.' -Percent 99 -CanCancel $false
        Start-ZapretRuntimeIfNeeded

        Write-UpdateLog -Message "Обновление до версии $latestVersion завершено."
        $State.Stage = 'Обновление завершено'
        $State.Detail = "Zapret обновлён до версии $latestVersion."
        $State.Percent = 100
        $State.CanCancel = $false
        $State.Success = $true
        $State.Completed = $true
    } catch [System.OperationCanceledException] {
        Write-UpdateLog -Level 'WARN' -Message 'Обновление отменено пользователем.'
        $State.Stage = 'Обновление отменено'
        $State.Detail = 'Файлы zapret не изменены.'
        $State.CanCancel = $false
        $State.Cancelled = $true
        $State.Completed = $true
    } catch {
        $reason = $_.Exception.Message
        Write-UpdateLog -Level 'ERROR' -Message "Ошибка обновления: $reason"
        try {
            Restore-PreservedFiles -ProjectRoot $Root
        } catch {
            Write-UpdateLog -Level 'WARN' -Message "Не удалось вернуть сохранённые пользовательские файлы: $($_.Exception.Message)"
        }
        try {
            Start-ZapretRuntimeIfNeeded
        } catch {
            Write-UpdateLog -Level 'WARN' -Message "Не удалось вернуть службу в рабочее состояние: $($_.Exception.Message)"
        }
        $State.Stage = 'Ошибка обновления'
        $State.Detail = $reason
        $State.CanCancel = $false
        $State.Error = $reason
        $State.Completed = $true
    } finally {
        try {
            if (Test-Path -LiteralPath $WorkDirectory) {
                Remove-Item -LiteralPath $WorkDirectory -Recurse -Force -ErrorAction SilentlyContinue
            }
        } catch {}
    }
}

$runspace = [runspacefactory]::CreateRunspace()
$runspace.ApartmentState = 'MTA'
$runspace.ThreadOptions = 'ReuseThread'
$runspace.Open()
$workerPowerShell = [powershell]::Create()
$workerPowerShell.Runspace = $runspace
[void]$workerPowerShell.AddScript($workerScript.ToString())
[void]$workerPowerShell.AddArgument($Root)
[void]$workerPowerShell.AddArgument($UiPid)
[void]$workerPowerShell.AddArgument($ExpectedVersion)
[void]$workerPowerShell.AddArgument($state)
[void]$workerPowerShell.AddArgument($logPath)
[void]$workerPowerShell.AddArgument($logDirectory)
[void]$workerPowerShell.AddArgument($workDirectory)
[void]$workerPowerShell.AddArgument($archivePath)
[void]$workerPowerShell.AddArgument($extractDirectory)
[void]$workerPowerShell.AddArgument($preserveDirectory)
[void]$workerPowerShell.AddArgument($repoApiUrl)

$script:workerAsync = $null
$script:workerStarted = $false
$script:allowClose = $false
$script:restartStarted = $false
$script:completedAt = $null

$btnCancel.Add_Click({
    if (-not $state.Completed -and $state.CanCancel) {
        $state.CancelRequested = $true
        $btnCancel.IsEnabled = $false
        $txtFooter.Text = 'Отмена будет выполнена после завершения текущей операции.'
    }
})

$btnOpenLog.Add_Click({
    try {
        if (Test-Path -LiteralPath $logPath -PathType Leaf) {
            Start-Process -FilePath 'explorer.exe' -ArgumentList ('/select,"' + $logPath + '"') | Out-Null
        } elseif (Test-Path -LiteralPath $logDirectory -PathType Container) {
            Start-Process -FilePath 'explorer.exe' -ArgumentList ('"' + $logDirectory + '"') | Out-Null
        }
    } catch {}
})

$btnClose.Add_Click({
    $script:allowClose = $true
    $window.Close()
})

$window.Add_Closing({
    param($sender, $eventArgs)
    if (-not $script:allowClose -and -not $state.Completed) {
        $eventArgs.Cancel = $true
        if ($state.CanCancel) {
            $txtFooter.Text = 'Для выхода используйте кнопку «Отмена».'
        } else {
            $txtFooter.Text = 'Установка уже началась. Дождитесь завершения.'
        }
        return
    }

    if ($state.Completed -and -not $script:restartStarted) {
        $script:restartStarted = $true
        Start-UiAgain
    }
})

$window.Add_ContentRendered({
    if ($script:workerStarted) { return }
    $script:workerStarted = $true

    try {
        if (($ReadyEventName + '').Trim()) {
            $readyEvent = [System.Threading.EventWaitHandle]::OpenExisting($ReadyEventName)
            try { [void]$readyEvent.Set() } finally { $readyEvent.Dispose() }
        }
    } catch {}

    $script:workerAsync = $workerPowerShell.BeginInvoke()
})

$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(120)
$timer.Add_Tick({
    $percent = [Math]::Max(0, [Math]::Min(100, [int]$state.Percent))
    $progressBar.Value = $percent
    $txtPercent.Text = "$percent%"
    $txtStage.Text = [string]$state.Stage
    $txtDetail.Text = [string]$state.Detail

    if ([int64]$state.DownloadedBytes -gt 0) {
        if ([int64]$state.TotalBytes -gt 0) {
            $txtTransfer.Text = ('Загружено: {0} из {1}' -f (Format-ByteSize ([int64]$state.DownloadedBytes)), (Format-ByteSize ([int64]$state.TotalBytes)))
        } else {
            $txtTransfer.Text = ('Загружено: {0}' -f (Format-ByteSize ([int64]$state.DownloadedBytes)))
        }
    } else {
        $txtTransfer.Text = ''
    }

    if (($state.LatestVersion + '').Trim() -and ($state.LatestVersion + '').Trim() -ne $expectedDisplay) {
        $txtVersions.Text = "Текущая версия: $currentDisplay    →    Новая версия: $($state.LatestVersion)"
    }

    $btnCancel.IsEnabled = (-not $state.Completed -and [bool]$state.CanCancel -and -not [bool]$state.CancelRequested)

    if ($state.Completed) {
        $btnCancel.Visibility = 'Collapsed'
        if (-not $script:completedAt) { $script:completedAt = Get-Date }

        if ($state.Success) {
            $statusDot.Fill = $window.Resources['SuccessBrush']
            $txtFooter.Text = 'Готово. Запускается обновлённый ZapretUI.'
            if (((Get-Date) - $script:completedAt).TotalMilliseconds -ge 1200) {
                if (-not $script:restartStarted) {
                    $script:restartStarted = $true
                    Start-UiAgain
                }
                $script:allowClose = $true
                $window.Close()
            }
        } elseif ($state.Cancelled) {
            $statusDot.Fill = $window.Resources['WarningBrush']
            $txtFooter.Text = 'Обновление отменено безопасно.'
            if (((Get-Date) - $script:completedAt).TotalMilliseconds -ge 700) {
                if (-not $script:restartStarted) {
                    $script:restartStarted = $true
                    Start-UiAgain
                }
                $script:allowClose = $true
                $window.Close()
            }
        } else {
            $statusDot.Fill = $window.Resources['ErrorBrush']
            $txtFooter.Text = 'Подробности сохранены в журнале обновления.'
            $btnOpenLog.Visibility = 'Visible'
            $btnClose.Visibility = 'Visible'
        }
    }

    if ($script:workerAsync -and $script:workerAsync.IsCompleted -and -not $state.Completed) {
        $streamErrors = @($workerPowerShell.Streams.Error)
        $state.Stage = 'Ошибка обновления'
        $state.Detail = if ($streamErrors.Count -gt 0) { [string]$streamErrors[0] } else { 'Процесс обновления завершился неожиданно.' }
        $state.Error = $state.Detail
        $state.CanCancel = $false
        $state.Completed = $true
    }
})
$timer.Start()

try {
    [void]$window.ShowDialog()
} finally {
    $timer.Stop()
    try {
        if ($script:workerAsync -and -not $script:workerAsync.IsCompleted) {
            $workerPowerShell.Stop()
        }
    } catch {}
    try { $workerPowerShell.Dispose() } catch {}
    try { $runspace.Close(); $runspace.Dispose() } catch {}
}
