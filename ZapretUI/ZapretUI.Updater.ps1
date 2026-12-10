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

$uiDataRoot = Join-Path $(if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } elseif ($env:APPDATA) { $env:APPDATA } else { $env:TEMP }) 'ZapretUI'
$logDirectory = Join-Path $uiDataRoot 'logs'
$updateDirectory = Join-Path $uiDataRoot 'updates'
$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$logPath = Join-Path $logDirectory ("ZapretUI-Update-{0}.log" -f (Get-Date -Format 'yyyy-MM-dd'))
$workDirectory = Join-Path $updateDirectory ("update-$timestamp-" + [guid]::NewGuid().ToString('N').Substring(0,8))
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
    $script:runtimeSnapshot = $null
    $script:runtimeTouched = $false
    $script:updateFileSnapshots = @{}
    $script:updateWrittenHashes = @{}
    $script:absentPreservedFlags = @()
    $script:rollbackFailed = $false
    $script:updateMutex = $null
    $script:ownsUpdateMutex = $false

    function Save-UpdateTargetSnapshot {
        param([string]$Path)
        $fullPath = [IO.Path]::GetFullPath($Path)
        if ($script:updateFileSnapshots.ContainsKey($fullPath)) { return }
        $rootPrefix = [IO.Path]::GetFullPath($Root).TrimEnd('\','/') + [IO.Path]::DirectorySeparatorChar
        if (-not $fullPath.StartsWith($rootPrefix, [StringComparison]::OrdinalIgnoreCase)) { throw "Путь обновления вне корня: $fullPath" }
        if ((Test-Path -LiteralPath $fullPath) -and -not (Test-Path -LiteralPath $fullPath -PathType Leaf)) { throw "Вместо файла найден каталог: $fullPath" }
        $saved = New-ZapretFileSnapshot $fullPath
        $recovery = Join-Path $WorkDirectory 'rollback'
        if ($saved.Exists) {
            $backup = Join-Path (Join-Path $recovery 'files') $fullPath.Substring($rootPrefix.Length)
            Write-ZapretFileBytes -Path $backup -Bytes ([byte[]]$saved.Bytes)
        }
        $script:updateFileSnapshots[$fullPath] = $saved
        $manifest = @($script:updateFileSnapshots.Values | ForEach-Object {
            [PSCustomObject]@{ RelativePath=$_.Path.Substring($rootPrefix.Length); Existed=$_.Exists; SHA256=$_.Fingerprint }
        })
        Write-Utf8Text -Path (Join-Path $recovery 'manifest.json') -Content (ConvertTo-Json -InputObject $manifest -Depth 4)
    }

    function Write-UpdateTargetFile {
        param([string]$Source, [string]$Destination)
        $fullPath = [IO.Path]::GetFullPath($Destination)
        $bytes = [IO.File]::ReadAllBytes($Source)
        $hash = Get-ZapretBytesFingerprint $bytes
        $current = if (Test-Path -LiteralPath $fullPath -PathType Leaf) { Get-ZapretStrategyFingerprint $fullPath } else { $null }
        if ($current -eq $hash) { return }
        Save-UpdateTargetSnapshot $fullPath
        $saved = $script:updateFileSnapshots[$fullPath]
        $expected = if ($script:updateWrittenHashes.ContainsKey($fullPath)) { $script:updateWrittenHashes[$fullPath] } else { $saved.Fingerprint }
        if ($current -ne $expected) { throw "Файл обновления изменён извне: $fullPath" }
        Write-ZapretFileBytes -Path $fullPath -Bytes $bytes -ExpectedFingerprint $expected -CreateOnly:($null -eq $expected)
        $script:updateWrittenHashes[$fullPath] = $hash
    }

    function Restore-UpdateTargetSnapshots {
        $errors = @(Restore-ZapretWrittenFiles -Snapshots @($script:updateFileSnapshots.Values) -Journal $script:updateWrittenHashes)
        if ($errors.Count) { throw ($errors -join '; ') }
    }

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
        param([string]$Url, [string]$Destination, [int]$ReadTimeoutSeconds = 30)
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
            $headerTask = $client.GetAsync($Url, [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead)
            $deadline = [DateTime]::UtcNow.AddSeconds($ReadTimeoutSeconds)
            while (-not $headerTask.Wait(100)) {
                Test-UpdateCancellation
                if ([DateTime]::UtcNow -gt $deadline) { throw 'Тайм-аут ожидания ответа сервера обновлений.' }
            }
            $response = $headerTask.GetAwaiter().GetResult()
            [void]$response.EnsureSuccessStatusCode()
            $total = [int64]0
            if ($response.Content.Headers.ContentLength) { $total = [int64]$response.Content.Headers.ContentLength }
            $State.TotalBytes = $total
            $State.DownloadedBytes = [int64]0

            $inputStream = $response.Content.ReadAsStreamAsync().Result
            $outputStream = [System.IO.File]::Open($Destination, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
            $buffer = New-Object byte[] 65536
            $downloaded = [int64]0
            $lastUiUpdate = [DateTime]::UtcNow

            while ($true) {
                $readTask = $inputStream.ReadAsync($buffer, 0, $buffer.Length)
                $deadline = [DateTime]::UtcNow.AddSeconds($ReadTimeoutSeconds)
                while (-not $readTask.Wait(100)) {
                    Test-UpdateCancellation
                    if ([DateTime]::UtcNow -gt $deadline) { throw 'Тайм-аут загрузки: сервер перестал передавать данные.' }
                }
                $read = $readTask.GetAwaiter().GetResult()
                if ($read -le 0) { break }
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
            $hasBinary = (Test-Path -LiteralPath (Join-Path $candidate 'bin\winws2.exe') -PathType Leaf) -or
                (Test-Path -LiteralPath (Join-Path $candidate 'bin\winws.exe') -PathType Leaf)
            if (Test-Path -LiteralPath (Join-Path $candidate 'bin\winws2.exe')) {
                foreach ($requiredLua in @('blobs.lua','zapret-lib.lua','zapret-antidpi.lua','wssize-compensate.lua','wssize-retry.lua')) {
                    if (-not (Test-Path -LiteralPath (Join-Path $candidate ('lua\' + $requiredLua)) -PathType Leaf)) { $hasBinary = $false }
                }
            }
            $hasVersion = Test-Path -LiteralPath (Join-Path $candidate '.service\version.txt') -PathType Leaf
            $hasService = Test-Path -LiteralPath (Join-Path $candidate 'service.bat') -PathType Leaf
            foreach ($required in @('bin\WinDivert.dll','bin\WinDivert64.sys','lists','utils')) {
                if (-not (Test-Path -LiteralPath (Join-Path $candidate $required))) { $hasBinary = $false }
            }
            if ((Test-Path -LiteralPath (Join-Path $candidate 'bin\winws2.exe')) -and
                -not (Test-Path -LiteralPath (Join-Path $candidate 'bin\cygwin1.dll'))) { $hasBinary = $false }
            if ($hasBinary -and $hasService) { return $candidate }
        }
        throw 'Загруженный архив не похож на релиз zapret-discord-youtube.'
    }

    function Copy-DirectoryContent {
        param([Parameter(Mandatory=$true)][string]$Source, [Parameter(Mandatory=$true)][string]$Destination)
        if (-not (Test-Path -LiteralPath $Destination)) { New-Item -ItemType Directory -Path $Destination -Force | Out-Null }
        $sourceFull = [IO.Path]::GetFullPath($Source).TrimEnd('\','/')
        Get-ChildItem -LiteralPath $Source -File -Recurse -Force | ForEach-Object {
            $target = Join-Path $Destination ($_.FullName.Substring($sourceFull.Length).TrimStart('\','/'))
            Write-UpdateTargetFile -Source $_.FullName -Destination $target
        }
    }

    function Save-PreservedFiles {
        param([Parameter(Mandatory=$true)][string]$ProjectRoot)
        if (-not (Test-Path -LiteralPath $PreserveDirectory)) { New-Item -ItemType Directory -Path $PreserveDirectory -Force | Out-Null }

        $script:absentPreservedFlags = @('utils\game_filter.enabled','utils\youtube_ws.enabled','utils\check_updates.enabled') |
            Where-Object { -not (Test-Path -LiteralPath (Join-Path $ProjectRoot $_)) }
        $relativeFiles = New-Object 'System.Collections.Generic.List[string]'
        foreach ($relative in @('ZapretUI.vbs', 'utils\game_filter.enabled', 'utils\youtube_ws.enabled', 'utils\check_updates.enabled', 'lists\ipset-all.txt', 'lists\ipset-all.txt.backup', 'bin\ACTIVE_DISCORD_UDP.bin', 'bin\ACTIVE_GAME_UDP.bin')) {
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
                    if ($strategyFullPath.StartsWith(([IO.Path]::GetFullPath($ProjectRoot).TrimEnd('\','/') + [IO.Path]::DirectorySeparatorChar), [StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath $strategyFullPath)) {
                        $relativeStrategy = $strategyFullPath.Substring(([IO.Path]::GetFullPath($ProjectRoot)).TrimEnd('\','/').Length).TrimStart('\','/')
                        $target = Join-Path $PreserveDirectory $relativeStrategy
                        New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force | Out-Null
                        Copy-Item -LiteralPath $strategyFullPath -Destination $target -Recurse -Force
                        Write-UpdateLog -Message "Сохранён пользовательский каталог стратегий: $relativeStrategy"
                    }
                }
            } catch { throw "Не удалось сохранить пользовательский каталог стратегий: $($_.Exception.Message)" }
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
            foreach ($relative in $script:absentPreservedFlags) {
                $path = Join-Path $ProjectRoot $relative
                Save-UpdateTargetSnapshot -Path $path
                if (Test-Path -LiteralPath $path) {
                    $current = Get-ZapretStrategyFingerprint $path
                    $expected = if ($script:updateWrittenHashes.ContainsKey($path)) { $script:updateWrittenHashes[$path] } else { $script:updateFileSnapshots[$path].Fingerprint }
                    if ($current -ne $expected) { throw "Флаг изменён извне: $path" }
                    Remove-Item -LiteralPath $path -Force -ErrorAction Stop
                    $script:updateWrittenHashes[$path] = $null
                }
            }
        }
    }

    function Copy-PayloadWithProgress {
        param([string]$Source, [string]$Destination)
        $sourceFull = [IO.Path]::GetFullPath($Source).TrimEnd('\','/')
        $files = @(Get-ChildItem -LiteralPath $Source -File -Recurse -Force -ErrorAction Stop | Where-Object {
            $relative = $_.FullName.Substring($sourceFull.Length).TrimStart('\','/')
            -not ($relative -eq 'ZapretUI.vbs' -or $relative -match '^(?i)ZapretUI[\\/]')
        })

        $count = $files.Count
        $index = 0
        foreach ($file in $files) {
            $index++
            $relative = $file.FullName.Substring($sourceFull.Length).TrimStart('\','/')
            $target = Join-Path $Destination $relative
            $parent = Split-Path -Parent $target
            if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
            Write-UpdateTargetFile -Source $file.FullName -Destination $target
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

        $projectFullPath = [IO.Path]::GetFullPath($ProjectRoot).TrimEnd('\','/')
        $serviceSetting = [string]$settings.ServiceScript
        if ($serviceSetting -and $serviceSetting -ne '.\service.bat' -and $serviceSetting -ne 'service.bat' -and -not [IO.Path]::IsPathRooted($serviceSetting)) {
            $sourceService = Join-Path $PayloadRoot 'service.bat'
            $targetService = [IO.Path]::GetFullPath((Join-Path $ProjectRoot $serviceSetting))
            if ($targetService.StartsWith(($projectFullPath + [IO.Path]::DirectorySeparatorChar), [StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath $sourceService -PathType Leaf)) {
                $targetParent = Split-Path -Parent $targetService
                if (-not (Test-Path -LiteralPath $targetParent)) { New-Item -ItemType Directory -Path $targetParent -Force | Out-Null }
                Write-UpdateTargetFile -Source $sourceService -Destination $targetService
                Write-UpdateLog -Message "Обновлён настроенный ServiceScript: $serviceSetting"
            }
        }

        $strategySetting = [string]$settings.StrategyDirectory
        if ($strategySetting -and $strategySetting -ne '.' -and -not [IO.Path]::IsPathRooted($strategySetting)) {
            $targetStrategyDirectory = [IO.Path]::GetFullPath((Join-Path $ProjectRoot $strategySetting))
            if ($targetStrategyDirectory.StartsWith(($projectFullPath + [IO.Path]::DirectorySeparatorChar), [StringComparison]::OrdinalIgnoreCase)) {
                if (-not (Test-Path -LiteralPath $targetStrategyDirectory)) { New-Item -ItemType Directory -Path $targetStrategyDirectory -Force | Out-Null }
                $officialStrategies = @(Get-ChildItem -LiteralPath $PayloadRoot -File -Filter '*.bat' -ErrorAction SilentlyContinue | Where-Object {
                    $_.Name -ne 'service.bat' -and (Select-String -LiteralPath $_.FullName -Pattern '^\s*(?i)start\s+.*\bwinws2?\.exe' -Quiet -ErrorAction SilentlyContinue)
                })
                foreach ($strategy in $officialStrategies) {
                    $target = Join-Path $targetStrategyDirectory $strategy.Name
                    Write-UpdateTargetFile -Source $strategy.FullName -Destination $target
                }
                if ($officialStrategies.Count -gt 0) {
                    Write-UpdateLog -Message ("Синхронизировано официальных стратегий в {0}: {1}" -f $strategySetting, $officialStrategies.Count)
                }
            }
        }
    }

    function Stop-ZapretRuntime {
        Assert-ZapretServiceOwnership
        $script:runtimeSnapshot = Get-ZapretRuntimeSnapshot
        Write-Utf8Text -Path (Join-Path $WorkDirectory 'runtime-before.json') -Content ($script:runtimeSnapshot | ConvertTo-Json -Depth 5)
        $before = $script:runtimeSnapshot
        $script:runtimeStrategyPath = $null
        if ($before.ServiceKeyPresent -and -not $before.ServiceInstalled) {
            throw 'Служба zapret повреждена. Исправьте или удалите её перед обновлением.'
        }
        if ($before.ServiceInstalled) {
            $strategy = Find-ZapretStrategyByProfileName -ProfileName $before.Strategy
            if (-not $strategy) { throw 'Не найдена стратегия службы. Примените существующую стратегию перед обновлением.' }
            $script:runtimeStrategyPath = $strategy.FullName
        } elseif ($before.WinwsRunning) {
            if (-not $before.ManualStrategyPath) { throw 'Не удалось определить ручную стратегию для восстановления после обновления.' }
            $script:runtimeStrategyPath = $before.ManualStrategyPath
        }
        $script:runtimeTouched = $true
        Stop-ZapretServiceForReconfigure
        # Завершаем оба поколения движка только внутри обновляемого проекта.
        $rootPrefix = [IO.Path]::GetFullPath($Root).TrimEnd('\','/') + [IO.Path]::DirectorySeparatorChar
        Get-CimInstance Win32_Process -Filter "Name='winws.exe' OR Name='winws2.exe'" -ErrorAction Stop | ForEach-Object {
            $path = [string]$_.ExecutablePath
            if ($path -and $path.StartsWith($rootPrefix, [StringComparison]::OrdinalIgnoreCase)) {
                $processId = [int]$_.ProcessId
                Stop-Process -Id $processId -Force -ErrorAction Stop
                Wait-Process -Id $processId -Timeout 10 -ErrorAction SilentlyContinue
            }
        }
    }

    function Start-ZapretRuntimeIfNeeded {
        param([switch]$Rollback)
        if (-not $script:runtimeTouched) { return }
        $before = $script:runtimeSnapshot
        if ($Rollback) { Restore-ZapretRuntimeState $before; return }
        if ($before.ServiceInstalled) {
            # Повторный запуск со старым ImagePath не переносит службу на winws2.
            Set-ZapretServiceStrategy -StrategyPath $script:runtimeStrategyPath -SkipStart:($before.ServiceStatus -eq 'Stopped') | Out-Null
        } elseif ($before.WinwsRunning) {
            Start-ZapretStandalone -StrategyPath $script:runtimeStrategyPath | Out-Null
        }
    }

    try {
        Import-Module (Join-Path $Root 'ZapretUI\ZapretUI.Core.psm1') -Force -DisableNameChecking
        Initialize-ZapretContext -Root $Root | Out-Null
        $Root = [IO.Path]::GetFullPath($Root).TrimEnd('\','/')
        if (-not (Test-Path -LiteralPath $Root -PathType Container)) { throw "Корень проекта не найден: $Root" }
        if (-not (Test-Path -LiteralPath $WorkDirectory)) { New-Item -ItemType Directory -Path $WorkDirectory -Force | Out-Null }
        if (-not (Test-Path -LiteralPath $ExtractDirectory)) { New-Item -ItemType Directory -Path $ExtractDirectory -Force | Out-Null }

        Write-UpdateLog -Message "Запуск обновления. Корень: $Root; ожидаемая версия: $ExpectedVersion"
        Set-UpdateState -Stage 'Ожидание закрытия ZapretUI...' -Detail 'Окно обновления готово. Основной интерфейс завершает работу.' -Percent 3 -CanCancel $true

        if ($UiPid -gt 0) {
            try { Wait-Process -Id $UiPid -Timeout 20 -ErrorAction SilentlyContinue } catch {}
            if (Get-Process -Id $UiPid -ErrorAction SilentlyContinue) { throw 'Основной интерфейс не завершился. Обновление отменено до замены файлов.' }
        }
        Test-UpdateCancellation

        $script:updateMutex = [Threading.Mutex]::new($false, ('Local\ZapretUI-' + (Get-ZapretProjectIdentity)))
        try { $script:ownsUpdateMutex = $script:updateMutex.WaitOne(0) }
        catch [Threading.AbandonedMutexException] { $script:ownsUpdateMutex = $true }
        if (-not $script:ownsUpdateMutex) { throw 'Для этого каталога уже работает ZapretUI или обновление.' }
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
        Download-ReleaseArchive -Url $download.Url -Destination $ArchivePath

        if (-not (Test-Path -LiteralPath $ArchivePath -PathType Leaf) -or (Get-Item -LiteralPath $ArchivePath).Length -lt 1024) {
            throw 'Загруженный архив пуст или повреждён.'
        }
        if ($download.Size -gt 0 -and (Get-Item -LiteralPath $ArchivePath).Length -ne $download.Size) { throw 'Размер архива не совпадает с размером релиза.' }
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
        $installedVersion = (Get-ZapretLocalVersion).Trim() -replace '^[vV]', ''
        if ($installedVersion -ne $latestVersion) {
            throw "После обновления обнаружена версия $installedVersion вместо $latestVersion."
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
            if ($script:runtimeTouched) {
                Stop-ZapretServiceForReconfigure
                Get-CimInstance Win32_Process -Filter "Name='winws.exe' OR Name='winws2.exe'" -ErrorAction Stop | Where-Object {
                    $_.ExecutablePath -and $_.ExecutablePath.StartsWith(($Root.TrimEnd('\','/') + [IO.Path]::DirectorySeparatorChar), [StringComparison]::OrdinalIgnoreCase)
                } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction Stop }
            }
            Restore-UpdateTargetSnapshots
            Start-ZapretRuntimeIfNeeded -Rollback
        } catch {
            $script:rollbackFailed = $true
            $reason += " Откат не завершён: $($_.Exception.Message). Резервные копии: $WorkDirectory"
            Write-UpdateLog -Level 'ERROR' -Message $reason
        }
        $State.Stage = 'Ошибка обновления'
        $State.Detail = $reason
        $State.CanCancel = $false
        $State.Error = $reason
        $State.Completed = $true
    } finally {
        if ($script:ownsUpdateMutex) { $script:updateMutex.ReleaseMutex() }
        if ($script:updateMutex) { $script:updateMutex.Dispose() }
        try {
            if (-not $script:rollbackFailed -and (Test-Path -LiteralPath $WorkDirectory)) {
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
            Start-Process -FilePath (Join-Path $env:SystemRoot 'explorer.exe') -ArgumentList ('/select,"' + $logPath + '"') | Out-Null
        } elseif (Test-Path -LiteralPath $logDirectory -PathType Container) {
            Start-Process -FilePath (Join-Path $env:SystemRoot 'explorer.exe') -ArgumentList ('"' + $logDirectory + '"') | Out-Null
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
