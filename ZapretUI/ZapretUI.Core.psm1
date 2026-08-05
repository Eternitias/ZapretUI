Set-StrictMode -Version 2.0

$script:ZapretRoot = $null
$script:Utf8NoBom = New-Object System.Text.UTF8Encoding -ArgumentList $false
$script:HostsBeginMarker = '# BEGIN zapret-discord-youtube managed hosts'
$script:HostsEndMarker = '# END zapret-discord-youtube managed hosts'

# Maintainer-facing settings. Keep operational paths in one place instead of
# scattering them through the UI and diagnostics code.
$script:ZapretSettings = [ordered]@{
    ServiceScript = 'bin\service.bat'
    StrategyDirectory = '.\strategy'
    StrategyPattern = '*.bat'
    StrategySearchRecurse = $false
    ComparisonFinalists = 5
    ComparisonPrecisionRounds = 2
    LogRetentionDays = 30
    MaxLogSizeMB = 5
}

$script:ZapretSettingsPath = Join-Path $PSScriptRoot 'config\settings.psd1'
if (Test-Path -LiteralPath $script:ZapretSettingsPath) {
    try {
        $loadedSettings = Import-PowerShellDataFile -Path $script:ZapretSettingsPath
        foreach ($key in @($script:ZapretSettings.Keys)) {
            $hasKey = $false
            if ($loadedSettings -is [hashtable]) {
                $hasKey = $loadedSettings.ContainsKey($key)
            } elseif ($loadedSettings -is [System.Collections.IDictionary]) {
                $hasKey = $loadedSettings.Contains($key)
            }
            if ($hasKey) {
                $script:ZapretSettings[$key] = $loadedSettings[$key]
            }
        }
    } catch {
        throw "Не удалось загрузить конфигурацию ZapretUI: $($script:ZapretSettingsPath). $($_.Exception.Message)"
    }
}

function Get-ZapretSetting {
    param([Parameter(Mandatory=$true)][string]$Name)
    if (-not $script:ZapretSettings.Contains($Name)) { throw "Неизвестная настройка ZapretUI: $Name" }
    return $script:ZapretSettings[$Name]
}



$script:ZapretLogMaintenanceDone = $false

function Get-ZapretUiDataRoot {
    $base = if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } elseif ($env:APPDATA) { $env:APPDATA } else { $env:TEMP }
    return Join-Path $base 'ZapretUI'
}

function Get-ZapretUiLogDirectory {
    return Join-Path (Get-ZapretUiDataRoot) 'logs'
}

function Get-ZapretUiBackupDirectory {
    $path = Join-Path (Get-ZapretUiDataRoot) 'backups'
    if (-not (Test-Path -LiteralPath $path)) {
        New-Item -ItemType Directory -Path $path -Force | Out-Null
    }
    return $path
}

function Get-ZapretUiInternalDataDirectory {
    $path = Join-Path (Get-ZapretUiDataRoot) 'data'
    if (-not (Test-Path -LiteralPath $path)) {
        New-Item -ItemType Directory -Path $path -Force | Out-Null
    }
    return $path
}

function Get-ZapretManualSessionPath {
    return Join-Path (Get-ZapretUiInternalDataDirectory) 'manual-session.json'
}

function Remove-ZapretManualSession {
    Remove-Item -LiteralPath (Get-ZapretManualSessionPath) -Force -ErrorAction SilentlyContinue
}

function Set-ZapretManualSession {
    param(
        [Parameter(Mandatory=$true)][System.Diagnostics.Process]$Process,
        [Parameter(Mandatory=$true)][string]$StrategyPath
    )

    $startedAtUtc = $null
    try { $startedAtUtc = $Process.StartTime.ToUniversalTime().ToString('o') } catch {}

    $session = [ordered]@{
        ProcessId = [int]$Process.Id
        ProcessStartedAtUtc = $startedAtUtc
        Strategy = [System.IO.Path]::GetFileNameWithoutExtension($StrategyPath)
        StrategyPath = [System.IO.Path]::GetFullPath($StrategyPath)
        RecordedAtUtc = [DateTime]::UtcNow.ToString('o')
    }

    $session | ConvertTo-Json | Set-Content -LiteralPath (Get-ZapretManualSessionPath) -Encoding UTF8
}

function Get-ZapretManualSession {
    param([object[]]$Processes)

    $processList = @($Processes | Where-Object { $null -ne $_ })
    if ($processList.Count -eq 0) {
        Remove-ZapretManualSession
        return $null
    }

    $path = Get-ZapretManualSessionPath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }

    try {
        $session = Get-Content -LiteralPath $path -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        $recordedProcessId = [int]$session.ProcessId
        $process = @($processList | Where-Object { [int]$_.Id -eq $recordedProcessId } | Select-Object -First 1)
        if ($process.Count -eq 0) {
            Remove-ZapretManualSession
            return $null
        }

        if ($session.ProcessStartedAtUtc) {
            try {
                $recordedStart = [DateTime]::Parse([string]$session.ProcessStartedAtUtc).ToUniversalTime()
                $actualStart = $process[0].StartTime.ToUniversalTime()
                if ([Math]::Abs(($actualStart - $recordedStart).TotalSeconds) -gt 2) {
                    Remove-ZapretManualSession
                    return $null
                }
            } catch {
                Remove-ZapretManualSession
                return $null
            }
        }

        if ([string]::IsNullOrWhiteSpace([string]$session.Strategy)) { return $null }
        return $session
    } catch {
        Remove-ZapretManualSession
        return $null
    }
}

function ConvertTo-ZapretComparableArguments {
    param([AllowEmptyString()][string]$Text)
    if ($null -eq $Text) { return '' }
    return ([regex]::Replace($Text, '\s+', ' ')).Trim()
}

function Get-ZapretProcessCommandLine {
    param([Parameter(Mandatory=$true)][int]$ProcessId)

    try {
        $item = Get-CimInstance -ClassName Win32_Process -Filter ("ProcessId = $ProcessId") -ErrorAction Stop
        if ($item) { return [string]$item.CommandLine }
    } catch {}

    try {
        $item = Get-WmiObject -Class Win32_Process -Filter ("ProcessId = $ProcessId") -ErrorAction Stop
        if ($item) { return [string]$item.CommandLine }
    } catch {}

    return $null
}

function Find-ZapretManualStrategyByProcess {
    param([object[]]$Processes)

    foreach ($process in @($Processes | Where-Object { $null -ne $_ })) {
        $commandLine = Get-ZapretProcessCommandLine -ProcessId ([int]$process.Id)
        if ([string]::IsNullOrWhiteSpace($commandLine)) { continue }

        $match = [regex]::Match($commandLine, '(?is)\bwinws(?:\.exe)?"?\s+(?<args>.*)$')
        if (-not $match.Success) { continue }
        $actualArguments = ConvertTo-ZapretComparableArguments -Text $match.Groups['args'].Value

        foreach ($strategy in @(Get-ZapretStrategies)) {
            try {
                $expectedArguments = ConvertTo-ZapretComparableArguments -Text (Get-StrategyArgumentText -Path $strategy.FullName -Expand)
                if ([string]::Equals($actualArguments, $expectedArguments, [System.StringComparison]::Ordinal)) {
                    try { Set-ZapretManualSession -Process $process -StrategyPath $strategy.FullName } catch {}
                    return $strategy
                }
            } catch {}
        }
    }

    return $null
}

function Get-ZapretManualStrategyInfo {
    param([object[]]$Processes)

    $session = Get-ZapretManualSession -Processes $Processes
    if ($session) {
        return [PSCustomObject]@{
            Name = [string]$session.Strategy
            Path = [string]$session.StrategyPath
            Source = 'Session'
        }
    }

    $matched = Find-ZapretManualStrategyByProcess -Processes $Processes
    if ($matched) {
        return [PSCustomObject]@{
            Name = [string]$matched.BaseName
            Path = [string]$matched.FullName
            Source = 'CommandLine'
        }
    }

    return $null
}

function Move-LegacyZapretUiStorage {
    if (-not $script:ZapretRoot) { return }

    $mappings = @(
        [PSCustomObject]@{ Source = Join-Path $script:ZapretRoot '.ui-backups'; Destination = Get-ZapretUiBackupDirectory },
        [PSCustomObject]@{ Source = Join-Path $script:ZapretRoot '.ui-data'; Destination = Get-ZapretUiInternalDataDirectory }
    )

    foreach ($mapping in $mappings) {
        if (-not (Test-Path -LiteralPath $mapping.Source)) { continue }
        try {
            Get-ChildItem -LiteralPath $mapping.Source -Force -ErrorAction Stop | ForEach-Object {
                $target = Join-Path $mapping.Destination $_.Name
                Move-Item -LiteralPath $_.FullName -Destination $target -Force -ErrorAction Stop
            }
            Remove-Item -LiteralPath $mapping.Source -Recurse -Force -ErrorAction Stop
            Write-ZapretUiLog -Category 'Storage' -Message "Перенесено устаревшее хранилище $($mapping.Source) в $($mapping.Destination)" | Out-Null
        } catch {
            Write-ZapretUiLog -Level 'WARN' -Category 'Storage' -Message "Не удалось полностью перенести $($mapping.Source): $($_.Exception.Message)" | Out-Null
        }
    }
}

function Invoke-ZapretLogMaintenance {
    $directory = Get-ZapretUiLogDirectory
    if (-not (Test-Path -LiteralPath $directory)) {
        New-Item -ItemType Directory -Path $directory -Force | Out-Null
    }

    $retentionDays = [Math]::Max(1, [int](Get-ZapretSetting -Name 'LogRetentionDays'))
    $maxBytes = [Math]::Max(1, [int](Get-ZapretSetting -Name 'MaxLogSizeMB')) * 1MB
    $cutoff = (Get-Date).AddDays(-$retentionDays)

    Get-ChildItem -LiteralPath $directory -Filter '*.log' -File -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -lt $cutoff } |
        Remove-Item -Force -ErrorAction SilentlyContinue

    $current = Join-Path $directory ('ZapretUI-{0}.log' -f (Get-Date -Format 'yyyy-MM-dd'))
    if ((Test-Path -LiteralPath $current) -and (Get-Item -LiteralPath $current).Length -ge $maxBytes) {
        $archive = Join-Path $directory ('ZapretUI-{0}-{1}.log' -f (Get-Date -Format 'yyyy-MM-dd'), (Get-Date -Format 'HHmmss'))
        Move-Item -LiteralPath $current -Destination $archive -Force -ErrorAction SilentlyContinue
    }
    return $directory
}

function Write-ZapretUiLog {
    param(
        [ValidateSet('DEBUG','INFO','WARN','ERROR')][string]$Level = 'INFO',
        [string]$Category = 'General',
        [Parameter(Mandatory=$true)][AllowEmptyString()][string]$Message
    )

    try {
        if (-not $script:ZapretLogMaintenanceDone) {
            [void](Invoke-ZapretLogMaintenance)
            $script:ZapretLogMaintenanceDone = $true
        }
        $directory = Get-ZapretUiLogDirectory
        if (-not (Test-Path -LiteralPath $directory)) { New-Item -ItemType Directory -Path $directory -Force | Out-Null }
        $path = Join-Path $directory ('ZapretUI-{0}.log' -f (Get-Date -Format 'yyyy-MM-dd'))
        $singleLine = (($Message + '') -replace "`r`n", ' ' -replace "`r|`n", ' ').Trim()
        $line = '[{0}] [{1}] [{2}] {3}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'), $Level, $Category, $singleLine
        for ($attempt = 0; $attempt -lt 3; $attempt++) {
            try {
                Add-Content -LiteralPath $path -Value $line -Encoding UTF8 -ErrorAction Stop
                break
            } catch {
                if ($attempt -ge 2) { break }
                Start-Sleep -Milliseconds 40
            }
        }
        return $path
    } catch { return $null }
}

function Open-ZapretUiLogDirectory {
    $directory = Invoke-ZapretLogMaintenance
    Start-Process explorer.exe -ArgumentList ('"' + $directory + '"') | Out-Null
}

function Get-ZapretStrategyDirectory {
    $configured = [string](Get-ZapretSetting -Name 'StrategyDirectory')
    if ([string]::IsNullOrWhiteSpace($configured) -or $configured -eq '.') { return Get-ZapretRoot }
    if ([System.IO.Path]::IsPathRooted($configured)) { return [System.IO.Path]::GetFullPath($configured) }
    return [System.IO.Path]::GetFullPath((Join-Path (Get-ZapretRoot) $configured))
}

function Get-ZapretStrategySearchDescription {
    $directory = [string](Get-ZapretSetting -Name 'StrategyDirectory')
    $pattern = [string](Get-ZapretSetting -Name 'StrategyPattern')
    return "$directory\$pattern"
}

function Resolve-ZapretServiceScriptPath {
    [CmdletBinding()]
    param([string]$Root = $(Get-ZapretRoot))
    $configured = [string](Get-ZapretSetting -Name 'ServiceScript')
    if ([string]::IsNullOrWhiteSpace($configured)) { $configured = 'service.bat' }
    $candidates = @()
    if ([System.IO.Path]::IsPathRooted($configured)) { $candidates += [System.IO.Path]::GetFullPath($configured) }
    else {
        $candidates += [System.IO.Path]::GetFullPath((Join-Path $Root $configured))
        $strategyConfigured = [string](Get-ZapretSetting -Name 'StrategyDirectory')
        if ($strategyConfigured -and $strategyConfigured -ne '.') {
            $strategyDirectory = if ([System.IO.Path]::IsPathRooted($strategyConfigured)) { [System.IO.Path]::GetFullPath($strategyConfigured) } else { [System.IO.Path]::GetFullPath((Join-Path $Root $strategyConfigured)) }
            $candidates += Join-Path $strategyDirectory ([System.IO.Path]::GetFileName($configured))
        }
    }
    foreach ($candidate in ($candidates | Select-Object -Unique)) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
    }
    throw "Не найден service.bat. Проверены пути: $($candidates -join '; ')"
}

function Resolve-ZapretRoot {
    [CmdletBinding()]
    param([string]$Hint)

    $candidates = New-Object 'System.Collections.Generic.List[string]'
    if ($Hint) { [void]$candidates.Add([System.IO.Path]::GetFullPath($Hint)) }
    if ($PSScriptRoot) {
        [void]$candidates.Add([System.IO.Path]::GetFullPath($PSScriptRoot))
        [void]$candidates.Add([System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..')))
    }

    foreach ($candidate in ($candidates | Select-Object -Unique)) {
        if (-not $candidate) { continue }
        $required = @('lists', 'utils', 'bin')
        $ok = $true
        foreach ($item in $required) {
            if (-not (Test-Path -LiteralPath (Join-Path $candidate $item))) { $ok = $false; break }
        }
        if ($ok) {
            try { [void](Resolve-ZapretServiceScriptPath -Root $candidate) } catch { $ok = $false }
        }
        if ($ok) { return $candidate.TrimEnd('\') }
    }

    if ($Hint) { return [System.IO.Path]::GetFullPath($Hint).TrimEnd('\\') }
    return [System.IO.Path]::GetFullPath($PSScriptRoot).TrimEnd('\\')
}

function Initialize-ZapretContext {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string]$Root)

    $script:ZapretRoot = (Resolve-ZapretRoot -Hint $Root)
    Move-LegacyZapretUiStorage
    return $script:ZapretRoot
}

function Get-ZapretRoot {
    if (-not $script:ZapretRoot) { throw 'Zapret context is not initialized.' }
    return $script:ZapretRoot
}

function Get-ZapretPath {
    param([Parameter(Mandatory=$true)][string]$ChildPath)
    return Join-Path (Get-ZapretRoot) $ChildPath
}

function Test-ZapretLayout {
    $required = @('bin\winws.exe', 'lists', 'utils')
    $missing = @()
    foreach ($item in $required) {
        if (-not (Test-Path -LiteralPath (Get-ZapretPath $item))) { $missing += $item }
    }
    try { [void](Resolve-ZapretServiceScriptPath) } catch { $missing += 'bin\service.bat (путь ServiceScript)' }
    return $missing
}

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal -ArgumentList $identity
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Write-Utf8Text {
    param(
        [Parameter(Mandatory=$true)][string]$Path,
        [AllowEmptyString()][string]$Content
    )
    $parent = Split-Path -Parent $Path
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    [System.IO.File]::WriteAllText($Path, $Content, $script:Utf8NoBom)
}

function Get-ZapretStrategyFingerprint {
    param([Parameter(Mandatory=$true)][string]$Path)
    $hash = (Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash
    return $hash.ToUpperInvariant()
}

function Test-ZapretStrategyFile {
    param([Parameter(Mandatory=$true)][string]$Path)

    try {
        if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
            return [PSCustomObject]@{ Valid=$false; Reason='Файл не найден.' }
        }

        # ASCII-маркеры одинаково читаются в UTF-8, ANSI и OEM. Поэтому имя,
        # язык комментариев и кодировка BAT не влияют на распознавание.
        $bytes = [System.IO.File]::ReadAllBytes($Path)
        $text = [System.Text.Encoding]::UTF8.GetString($bytes)
        $hasWinws = $text -match '(?i)\bwinws(?:\.exe)?\b'

        if (-not $hasWinws) {
            return [PSCustomObject]@{
                Valid = $false
                Reason = 'Не найдена команда запуска winws.exe.'
            }
        }

        return [PSCustomObject]@{ Valid=$true; Reason='' }
    } catch {
        return [PSCustomObject]@{ Valid=$false; Reason=$_.Exception.Message }
    }
}

function Get-ZapretStrategies {
    $directory = Get-ZapretStrategyDirectory
    $pattern = [string](Get-ZapretSetting -Name 'StrategyPattern')
    $serviceScriptName = [System.IO.Path]::GetFileName([string](Get-ZapretSetting -Name 'ServiceScript'))
    $recurse = [bool](Get-ZapretSetting -Name 'StrategySearchRecurse')

    if (-not (Test-Path -LiteralPath $directory -PathType Container)) { return @() }

    $parameters = @{
        LiteralPath = $directory
        Filter = $pattern
        File = $true
        ErrorAction = 'SilentlyContinue'
    }
    if ($recurse) { $parameters.Recurse = $true }

    $files = @(Get-ChildItem @parameters |
        Where-Object { $_.Name -ne $serviceScriptName } |
        Sort-Object @{ Expression = { [regex]::Replace($_.Name, '(\d+)', { param($m) $m.Value.PadLeft(8, '0') }) } })

    $strategies = New-Object 'System.Collections.Generic.List[object]'
    $hashOwners = @{}

    foreach ($file in $files) {
        $validation = Test-ZapretStrategyFile -Path $file.FullName
        if (-not $validation.Valid) {
            Write-ZapretUiLog -Level 'WARN' -Category 'Strategies' -Message "BAT пропущен: $($file.Name). $($validation.Reason)" | Out-Null
            continue
        }

        try {
            $hash = Get-ZapretStrategyFingerprint -Path $file.FullName
        } catch {
            Write-ZapretUiLog -Level 'WARN' -Category 'Strategies' -Message "Не удалось вычислить SHA-256 для $($file.Name): $($_.Exception.Message)" | Out-Null
            continue
        }

        $duplicateOf = $null
        if ($hashOwners.ContainsKey($hash)) {
            $duplicateOf = [string]$hashOwners[$hash]
        } else {
            $hashOwners[$hash] = $file.Name
        }

        [void]$strategies.Add([PSCustomObject]@{
            Name = $file.Name
            BaseName = $file.BaseName
            FullName = $file.FullName
            DirectoryName = $file.DirectoryName
            StrategyHash = $hash
            IsDuplicate = [bool]$duplicateOf
            DuplicateOf = $duplicateOf
            # В ComboBox показывается только понятное имя стратегии без расширения и служебных пометок.
            # Информация о дублях остаётся в свойствах объекта и журнале диагностики.
            DisplayName = $file.BaseName
        })
    }

    return $strategies.ToArray()
}

function Get-GameFilterMode {
    $path = Get-ZapretPath 'utils\game_filter.enabled'
    if (-not (Test-Path -LiteralPath $path)) { return 'disabled' }
    $value = ((Get-Content -LiteralPath $path -ErrorAction SilentlyContinue | Select-Object -First 1) + '').Trim().ToLowerInvariant()
    switch ($value) {
        'all' { return 'all' }
        'tcp' { return 'tcp' }
        'udp' { return 'udp' }
        default { return 'udp' }
    }
}

function Set-GameFilterMode {
    param([ValidateSet('disabled','all','tcp','udp')][string]$Mode)
    $path = Get-ZapretPath 'utils\game_filter.enabled'
    if ($Mode -eq 'disabled') {
        Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
    } else {
        Write-Utf8Text -Path $path -Content $Mode
    }
}

function Get-GameFilterDisplayName {
    switch (Get-GameFilterMode) {
        'disabled' { return 'disabled' }
        'all' { return 'TCP+UDP' }
        'tcp' { return 'TCP' }
        'udp' { return 'UDP' }
        default { return 'unknown' }
    }
}

function Get-GameFilterVariables {
    $mode = Get-GameFilterMode
    $result = [ordered]@{ GameFilter = '12'; GameFilterTCP = '12'; GameFilterUDP = '12' }
    switch ($mode) {
        'all' {
            $result.GameFilter = '1024-65535'
            $result.GameFilterTCP = '1024-65535'
            $result.GameFilterUDP = '1024-65535'
        }
        'tcp' {
            $result.GameFilter = '1024-65535'
            $result.GameFilterTCP = '1024-65535'
        }
        'udp' {
            $result.GameFilter = '1024-65535'
            $result.GameFilterUDP = '1024-65535'
        }
    }
    return $result
}

function Get-IpsetMode {
    $path = Get-ZapretPath 'lists\ipset-all.txt'
    if (-not (Test-Path -LiteralPath $path)) { return 'none' }
    $lines = @(Get-Content -LiteralPath $path -ErrorAction SilentlyContinue)
    if ($lines.Count -eq 0 -or (($lines -join '').Trim().Length -eq 0)) { return 'any' }
    if ($lines | Select-String -SimpleMatch '203.0.113.113/32' -Quiet) { return 'none' }
    return 'loaded'
}

function Test-IpsetLoadedContent {
    param([Parameter(Mandatory=$true)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    $lines = @([System.IO.File]::ReadAllLines($Path) | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -ne '203.0.113.113/32' })
    return ($lines.Count -gt 0)
}

function Restore-IpsetLoadedContent {
    param([Parameter(Mandatory=$true)][string]$Destination)

    $backup = "$Destination.backup"
    $snapshot = Join-Path (Get-ZapretUiInternalDataDirectory) 'ipset-upstream.snapshot.txt'

    foreach ($candidate in @($backup, $snapshot)) {
        if (Test-IpsetLoadedContent -Path $candidate) {
            Copy-Item -LiteralPath $candidate -Destination $Destination -Force
            return $candidate
        }
    }

    $url = 'https://raw.githubusercontent.com/Flowseal/zapret-discord-youtube/refs/heads/main/.service/ipset-service.txt'
    $temp = "$Destination.loaded.download"
    try {
        Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 20 -OutFile $temp
        if (-not (Test-IpsetLoadedContent -Path $temp)) {
            throw 'Скачанный IPSet не содержит пригодных записей.'
        }
        Copy-Item -LiteralPath $temp -Destination $Destination -Force
        Write-Utf8Text -Path $snapshot -Content ([System.IO.File]::ReadAllText($temp))
        Copy-Item -LiteralPath $Destination -Destination $backup -Force
        return $url
    } finally {
        Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
    }
}

function Set-IpsetMode {
    param([ValidateSet('loaded','none','any')][string]$Mode)

    $list = Get-ZapretPath 'lists\ipset-all.txt'
    $backup = "$list.backup"
    $current = Get-IpsetMode

    if ($current -eq 'loaded' -and (Test-IpsetLoadedContent -Path $list)) {
        Copy-Item -LiteralPath $list -Destination $backup -Force
    }

    switch ($Mode) {
        'loaded' {
            if ($current -ne 'loaded') {
                $null = Restore-IpsetLoadedContent -Destination $list
            }
        }
        'none' { Write-Utf8Text -Path $list -Content "203.0.113.113/32`r`n" }
        'any' { Write-Utf8Text -Path $list -Content '' }
    }

    $actual = Get-IpsetMode
    if ($actual -ne $Mode) {
        throw "Не удалось применить IPSet Filter '$Mode'. Фактический режим: '$actual'."
    }
}

function Get-UpdateCheckEnabled {
    return Test-Path -LiteralPath (Get-ZapretPath 'utils\check_updates.enabled')
}

function Set-UpdateCheckEnabled {
    param([bool]$Enabled)
    $path = Get-ZapretPath 'utils\check_updates.enabled'
    if ($Enabled) { Write-Utf8Text -Path $path -Content 'ENABLED' }
    else { Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue }
}

function Get-StrategyCommandBlock {
    param([Parameter(Mandatory=$true)][string]$Path)

    $lines = [System.IO.File]::ReadAllLines($Path)
    $start = -1
    for ($i = 0; $i -lt $lines.Length; $i++) {
        if ($lines[$i] -match '(?i)winws\.exe') { $start = $i; break }
    }
    if ($start -lt 0) { throw "В стратегии не найдена команда winws.exe: $Path" }

    $end = $start
    while ($end -lt ($lines.Length - 1) -and $lines[$end] -match '\^\s*$') { $end++ }

    return [PSCustomObject]@{
        Lines = $lines
        Start = $start
        End = $end
        Block = @($lines[$start..$end])
    }
}

function Get-StrategyArgumentText {
    param(
        [Parameter(Mandatory=$true)][string]$Path,
        [switch]$Expand
    )

    $info = Get-StrategyCommandBlock -Path $Path
    $parts = New-Object 'System.Collections.Generic.List[string]'
    for ($i = 0; $i -lt $info.Block.Count; $i++) {
        $line = $info.Block[$i]
        if ($i -eq 0) {
            $index = $line.ToLowerInvariant().IndexOf('winws.exe')
            if ($index -lt 0) { throw 'Некорректная строка запуска winws.exe.' }
            $line = $line.Substring($index + 'winws.exe'.Length).Trim()
            if ($line.StartsWith('"')) { $line = $line.Substring(1).Trim() }
        }
        $line = [regex]::Replace($line, '\s*\^\s*$', '').Trim()
        if ($line) { [void]$parts.Add($line) }
    }

    # Сохраняем исходные переносы строк командного блока. Ранее строки
    # склеивались пробелами, из-за чего редактор показывал весь BAT одной
    # монострокой и затруднял чтение длинных стратегий.
    $argsText = ($parts -join [Environment]::NewLine).Trim()
    if (-not $Expand) { return $argsText }

    $root = Get-ZapretRoot
    $bin = (Join-Path $root 'bin') + '\'
    $lists = (Join-Path $root 'lists') + '\'
    $vars = Get-GameFilterVariables

    $argsText = $argsText.Replace('%BIN%', $bin)
    $argsText = $argsText.Replace('%LISTS%', $lists)
    $argsText = $argsText.Replace('%~dp0', $root + '\')
    $argsText = $argsText.Replace('%GameFilterTCP%', $vars.GameFilterTCP)
    $argsText = $argsText.Replace('%GameFilterUDP%', $vars.GameFilterUDP)
    $argsText = $argsText.Replace('%GameFilter%', $vars.GameFilter)

    # В BAT символ ! экранируется как ^!, потому что service.bat использует
    # delayed expansion. При прямом запуске через ProcessStartInfo/cлужбу cmd.exe
    # не участвует, поэтому caret должен быть удалён. Это критично для
    # general (FAKE TLS AUTO)* с аргументом --dpi-desync-fake-tls=^!.
    $argsText = $argsText.Replace('^!', '!')
    return $argsText
}

function Backup-ZapretFile {
    param([Parameter(Mandatory=$true)][string]$Path)
    $backupDir = Get-ZapretUiBackupDirectory
    if (-not (Test-Path -LiteralPath $backupDir)) { New-Item -ItemType Directory -Path $backupDir -Force | Out-Null }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $name = [System.IO.Path]::GetFileName($Path)
    $destination = Join-Path $backupDir "$name.$stamp.bak"
    Copy-Item -LiteralPath $Path -Destination $destination -Force
    return $destination
}

function Get-StrategyFileLinesWithArguments {
    param(
        [Parameter(Mandatory=$true)][string]$Path,
        [Parameter(Mandatory=$true)][AllowEmptyString()][string]$Arguments
    )

    $info = Get-StrategyCommandBlock -Path $Path
    $firstLine = $info.Lines[$info.Start]
    $index = $firstLine.ToLowerInvariant().IndexOf('winws.exe')
    $prefix = $firstLine.Substring(0, $index + 'winws.exe'.Length)
    $after = $firstLine.Substring($index + 'winws.exe'.Length)
    if ($after.TrimStart().StartsWith('"')) { $prefix += '"' }
    $prefix = $prefix.TrimEnd() + ' '

    $sourceLines = @(
        (($Arguments -replace "`r", '') -split "`n") |
            ForEach-Object {
                $line = [regex]::Replace([string]$_, '\s*\^\s*$', '').Trim()
                if ($line) { $line }
            }
    )
    if ($sourceLines.Count -eq 0) { throw 'Аргументы стратегии не могут быть пустыми.' }

    # Совместимость со старым однострочным редактором: если пользователь
    # оставил всё в одной строке, разделяем блоки по --new. Для многострочного
    # текста сохраняем выбранное пользователем разбиение строк.
    $logicalLines = New-Object 'System.Collections.Generic.List[string]'
    if ($sourceLines.Count -eq 1) {
        $segments = [regex]::Split([string]$sourceLines[0], '\s+--new\s+')
        for ($i = 0; $i -lt $segments.Count; $i++) {
            $segment = $segments[$i].Trim()
            if (-not $segment) { continue }
            if ($i -gt 0) { $segment = '--new ' + $segment }
            [void]$logicalLines.Add($segment)
        }
    } else {
        foreach ($sourceLine in $sourceLines) { [void]$logicalLines.Add([string]$sourceLine) }
    }
    if ($logicalLines.Count -eq 0) { throw 'Аргументы стратегии не могут быть пустыми.' }

    # Если в редактор случайно вставили полную команду запуска, не дублируем
    # префикс start/winws.exe при записи.
    $firstArgumentLine = [string]$logicalLines[0]
    $winwsIndex = $firstArgumentLine.ToLowerInvariant().IndexOf('winws.exe')
    if ($winwsIndex -ge 0) {
        $firstArgumentLine = $firstArgumentLine.Substring($winwsIndex + 'winws.exe'.Length).Trim()
        if ($firstArgumentLine.StartsWith('"')) { $firstArgumentLine = $firstArgumentLine.Substring(1).Trim() }
        $logicalLines[0] = $firstArgumentLine
    }

    $newBlock = New-Object 'System.Collections.Generic.List[string]'
    for ($i = 0; $i -lt $logicalLines.Count; $i++) {
        $segment = [string]$logicalLines[$i]
        $line = if ($i -eq 0) { $prefix + $segment } else { $segment }
        if ($i -lt ($logicalLines.Count - 1)) { $line += ' ^' }
        [void]$newBlock.Add($line)
    }

    $output = New-Object 'System.Collections.Generic.List[string]'
    if ($info.Start -gt 0) {
        foreach ($line in $info.Lines[0..($info.Start - 1)]) { [void]$output.Add($line) }
    }
    foreach ($line in $newBlock) { [void]$output.Add($line) }
    if ($info.End -lt ($info.Lines.Length - 1)) {
        foreach ($line in $info.Lines[($info.End + 1)..($info.Lines.Length - 1)]) { [void]$output.Add($line) }
    }

    return $output.ToArray()
}

function Get-StrategyCandidateFingerprint {
    param(
        [Parameter(Mandatory=$true)][string]$Path,
        [Parameter(Mandatory=$true)][AllowEmptyString()][string]$Arguments
    )

    $lines = @(Get-StrategyFileLinesWithArguments -Path $Path -Arguments $Arguments)
    $content = ($lines -join [Environment]::NewLine) + [Environment]::NewLine
    $bytes = $script:Utf8NoBom.GetBytes($content)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        return ([System.BitConverter]::ToString($sha.ComputeHash($bytes))).Replace('-', '').ToUpperInvariant()
    } finally {
        $sha.Dispose()
    }
}

function New-ZapretStrategyFromTemplate {
    param(
        [Parameter(Mandatory=$true)][string]$TemplatePath,
        [Parameter(Mandatory=$true)][string]$DestinationPath,
        [Parameter(Mandatory=$true)][AllowEmptyString()][string]$Arguments
    )

    if (Test-Path -LiteralPath $DestinationPath) { throw "Файл уже существует: $DestinationPath" }
    $directory = Split-Path -Parent $DestinationPath
    if (-not (Test-Path -LiteralPath $directory -PathType Container)) {
        New-Item -ItemType Directory -Path $directory -Force | Out-Null
    }
    $lines = @(Get-StrategyFileLinesWithArguments -Path $TemplatePath -Arguments $Arguments)
    [System.IO.File]::WriteAllLines($DestinationPath, $lines, $script:Utf8NoBom)
    return Get-Item -LiteralPath $DestinationPath
}

function Set-StrategyArgumentText {
    param(
        [Parameter(Mandatory=$true)][string]$Path,
        [Parameter(Mandatory=$true)][AllowEmptyString()][string]$Arguments
    )

    $output = @(Get-StrategyFileLinesWithArguments -Path $Path -Arguments $Arguments)
    $backup = Backup-ZapretFile -Path $Path
    [System.IO.File]::WriteAllLines($Path, $output, $script:Utf8NoBom)
    return $backup
}

function Get-ZapretServiceState {
    $serviceKeyPath = 'HKLM:\System\CurrentControlSet\Services\zapret'
    $service = Get-Service -Name 'zapret' -ErrorAction SilentlyContinue
    $winDivert = Get-Service -Name 'WinDivert' -ErrorAction SilentlyContinue
    $process = @(Get-Process -Name 'winws' -ErrorAction SilentlyContinue)
    $serviceKey = $null
    try { $serviceKey = Get-ItemProperty -LiteralPath $serviceKeyPath -ErrorAction Stop } catch {}

    $strategy = $null
    $imagePath = $null
    $serviceKeyPresent = [bool]$serviceKey
    $serviceConfigured = $false
    if ($serviceKey) {
        try { $strategy = [string]$serviceKey.'zapret-discord-youtube' } catch {}
        try { $imagePath = [string]$serviceKey.ImagePath } catch {}
        $serviceConfigured = [bool]($imagePath -and $serviceKey.PSObject.Properties['Type'] -and $serviceKey.PSObject.Properties['Start'])
    }

    $installed = [bool]($service -and $serviceConfigured)
    $status = if ($installed) {
        $service.Status.ToString()
    } elseif ($serviceKeyPresent) {
        'Broken'
    } else {
        'NotInstalled'
    }

    $manualStrategy = $null
    if ($process.Count -gt 0 -and -not $serviceKeyPresent) {
        $manualStrategy = Get-ZapretManualStrategyInfo -Processes $process
    } elseif ($process.Count -eq 0) {
        Remove-ZapretManualSession
    }

    return [PSCustomObject]@{
        ServiceInstalled = $installed
        ServiceKeyPresent = $serviceKeyPresent
        ServiceConfigured = $serviceConfigured
        ServiceStatus = $status
        WinDivertStatus = if ($winDivert) { $winDivert.Status.ToString() } else { 'NotInstalled' }
        WinwsRunning = [bool]($process.Count -gt 0)
        Strategy = $strategy
        ManualStrategy = if ($manualStrategy) { [string]$manualStrategy.Name } else { $null }
        ManualStrategyPath = if ($manualStrategy) { [string]$manualStrategy.Path } else { $null }
        ImagePath = $imagePath
    }
}

function Enable-TcpTimestamps {
    $null = Start-Process -FilePath 'netsh.exe' -ArgumentList @('interface','tcp','set','global','timestamps=enabled') -WindowStyle Hidden -Wait -PassThru
}

function Invoke-ScCommand {
    param(
        [Parameter(Mandatory=$true)][string]$Arguments,
        [switch]$IgnoreExitCode
    )

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = (Join-Path $env:SystemRoot 'System32\sc.exe')
    $psi.Arguments = $Arguments
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true

    $process = [System.Diagnostics.Process]::Start($psi)
    $stdout = $process.StandardOutput.ReadToEnd()
    $stderr = $process.StandardError.ReadToEnd()
    $process.WaitForExit()

    if (-not $IgnoreExitCode -and $process.ExitCode -ne 0) {
        $details = (($stdout + "`r`n" + $stderr).Trim())
        if (-not $details) { $details = "sc.exe завершился с кодом $($process.ExitCode)." }
        throw $details
    }

    return [PSCustomObject]@{
        ExitCode = $process.ExitCode
        Output = (($stdout + "`r`n" + $stderr).Trim())
    }
}

function Remove-ZapretServices {
    foreach ($name in @('zapret','WinDivert','WinDivert14')) {
        Invoke-ScCommand -Arguments ('stop "' + $name + '"') -IgnoreExitCode | Out-Null
        Invoke-ScCommand -Arguments ('delete "' + $name + '"') -IgnoreExitCode | Out-Null
    }

    Get-Process -Name 'winws' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Remove-ZapretManualSession

    $zapretKey = 'HKLM:\System\CurrentControlSet\Services\zapret'
    for ($i = 0; $i -lt 50; $i++) {
        $registered = Get-Service -Name 'zapret' -ErrorAction SilentlyContinue
        if (-not $registered -and -not (Test-Path -LiteralPath $zapretKey)) { break }
        Start-Sleep -Milliseconds 200
    }

    # Старый тестовый UI мог оставить пустую ветку реестра, а SCM иногда держит
    # удалённую службу в состоянии marked for deletion несколько сотен миллисекунд.
    if (-not (Get-Service -Name 'zapret' -ErrorAction SilentlyContinue) -and (Test-Path -LiteralPath $zapretKey)) {
        Remove-Item -LiteralPath $zapretKey -Recurse -Force -ErrorAction SilentlyContinue
    }

    if (Get-Service -Name 'zapret' -ErrorAction SilentlyContinue) {
        throw 'Служба zapret ещё помечена на удаление. Закройте другие окна управления службами и повторите операцию.'
    }
}

function ConvertTo-ZapretServiceArguments {
    param([Parameter(Mandatory=$true)][string]$Arguments)

    # Сохраняем совместимость с уже работающими профилями UI. Значения после
    # первого "=" переводятся в отдельный аргумент; внутренние host=... не меняются.
    return [regex]::Replace($Arguments, '(?<!\S)(--[^\s=]+)=', '$1 ')
}

function Get-ZapretServiceDefinition {
    param([Parameter(Mandatory=$true)][string]$StrategyPath)

    $winws = Get-ZapretPath 'bin\winws.exe'
    if (-not (Test-Path -LiteralPath $winws)) { throw "Не найден $winws" }
    if (-not (Test-Path -LiteralPath $StrategyPath)) { throw "Не найдена стратегия: $StrategyPath" }

    $rawArgs = Get-StrategyArgumentText -Path $StrategyPath -Expand
    $serviceArgs = ConvertTo-ZapretServiceArguments -Arguments $rawArgs
    $binaryPath = '"' + $winws + '"   ' + $serviceArgs

    return [PSCustomObject]@{
        Winws = $winws
        RawArguments = $rawArgs
        ServiceArguments = $serviceArgs
        BinaryPath = $binaryPath
        EscapedBinaryPath = $binaryPath.Replace('"', '\"')
        StrategyName = [System.IO.Path]::GetFileNameWithoutExtension($StrategyPath)
        StrategyPath = $StrategyPath
    }
}

function Wait-ZapretServiceStatus {
    param(
        [Parameter(Mandatory=$true)][ValidateSet('Running','Stopped')][string]$Status,
        [int]$TimeoutSeconds = 18
    )

    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    do {
        $service = Get-Service -Name 'zapret' -ErrorAction SilentlyContinue
        if (-not $service) { return ($Status -eq 'Stopped') }
        $service.Refresh()
        if ($service.Status.ToString() -eq $Status) { return $true }
        Start-Sleep -Milliseconds 250
    } while ((Get-Date) -lt $deadline)

    return $false
}

function Get-ZapretServiceFailureDetails {
    try {
        $events = @(Get-WinEvent -FilterHashtable @{
            LogName = 'System'
            ProviderName = 'Service Control Manager'
            StartTime = (Get-Date).AddMinutes(-3)
        } -ErrorAction Stop | Where-Object { $_.Message -match '(?i)\bzapret\b' } | Select-Object -First 3)
        if ($events.Count -gt 0) {
            return (($events | ForEach-Object { ($_.Message -replace '\s+', ' ').Trim() }) -join ' | ')
        }
    } catch {}
    return $null
}

function Stop-ZapretServiceForReconfigure {
    $service = Get-Service -Name 'zapret' -ErrorAction SilentlyContinue
    if (-not $service) { return }

    if ($service.Status.ToString() -ne 'Stopped') {
        Invoke-ScCommand -Arguments 'stop zapret' -IgnoreExitCode | Out-Null
        if (-not (Wait-ZapretServiceStatus -Status Stopped -TimeoutSeconds 15)) {
            throw 'Служба zapret не остановилась вовремя перед сменой стратегии.'
        }
    }

    # winws может завершаться на несколько сотен миллисекунд позже статуса SCM.
    $deadline = (Get-Date).AddSeconds(5)
    while ((Get-Process -Name 'winws' -ErrorAction SilentlyContinue) -and (Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 150
    }
}

function Set-ZapretServiceMarker {
    param([Parameter(Mandatory=$true)][string]$StrategyName)
    $serviceKeyPath = 'HKLM:\System\CurrentControlSet\Services\zapret'
    if (-not (Test-Path -LiteralPath $serviceKeyPath)) { throw 'SCM не создал ветку службы zapret.' }
    New-ItemProperty -LiteralPath $serviceKeyPath -Name 'zapret-discord-youtube' -PropertyType String -Value $StrategyName -Force | Out-Null
}

function Start-ZapretConfiguredService {
    param(
        [Parameter(Mandatory=$true)][string]$StrategyName,
        [int]$TimeoutSeconds = 18,
        [int]$StabilizationMs = 700
    )

    $startResult = Invoke-ScCommand -Arguments 'start zapret' -IgnoreExitCode
    $running = Wait-ZapretServiceStatus -Status Running -TimeoutSeconds $TimeoutSeconds
    if ($running) {
        Start-Sleep -Milliseconds $StabilizationMs
        $verify = Get-ZapretServiceState
        $running = ($verify.ServiceStatus -eq 'Running' -and $verify.WinwsRunning)
    }
    if (-not $running) {
        $state = Get-ZapretServiceState
        $details = Get-ZapretServiceFailureDetails
        $message = "Служба настроена для стратегии «$StrategyName», но не удержалась в Running. Текущий статус: $($state.ServiceStatus)."
        if ($startResult.Output) { $message += " sc.exe: $($startResult.Output)" }
        if ($details) { $message += " Системный журнал: $details" }
        throw $message
    }
}

function New-ZapretServiceFromStrategy {
    param(
        [Parameter(Mandatory=$true)][string]$StrategyPath,
        [int]$StartTimeoutSeconds = 18,
        [int]$StabilizationMs = 700
    )

    $definition = Get-ZapretServiceDefinition -StrategyPath $StrategyPath
    $createArguments = 'create zapret binPath= "' + $definition.EscapedBinaryPath + '" DisplayName= "zapret" start= auto'
    Invoke-ScCommand -Arguments $createArguments | Out-Null
    Invoke-ScCommand -Arguments 'description zapret "Zapret DPI bypass software"' | Out-Null
    Set-ZapretServiceMarker -StrategyName $definition.StrategyName
    Start-ZapretConfiguredService -StrategyName $definition.StrategyName -TimeoutSeconds $StartTimeoutSeconds -StabilizationMs $StabilizationMs
    return $definition.StrategyName
}

function Set-ZapretServiceStrategy {
    param(
        [Parameter(Mandatory=$true)][string]$StrategyPath,
        [switch]$CreateIfMissing,
        [int]$StartTimeoutSeconds = 18,
        [int]$StabilizationMs = 700
    )

    $definition = Get-ZapretServiceDefinition -StrategyPath $StrategyPath
    $service = Get-Service -Name 'zapret' -ErrorAction SilentlyContinue
    if (-not $service) {
        if (-not $CreateIfMissing) { throw 'Служба zapret не установлена.' }
        return New-ZapretServiceFromStrategy -StrategyPath $StrategyPath -StartTimeoutSeconds $StartTimeoutSeconds -StabilizationMs $StabilizationMs
    }

    Stop-ZapretServiceForReconfigure
    $configArguments = 'config zapret binPath= "' + $definition.EscapedBinaryPath + '" start= auto'
    Invoke-ScCommand -Arguments $configArguments | Out-Null
    Invoke-ScCommand -Arguments 'description zapret "Zapret DPI bypass software"' -IgnoreExitCode | Out-Null
    Set-ZapretServiceMarker -StrategyName $definition.StrategyName
    Start-ZapretConfiguredService -StrategyName $definition.StrategyName -TimeoutSeconds $StartTimeoutSeconds -StabilizationMs $StabilizationMs
    return $definition.StrategyName
}

function Install-ZapretService {
    param([Parameter(Mandatory=$true)][string]$StrategyPath)

    if (-not (Test-IsAdministrator)) { throw 'Для установки службы требуются права администратора.' }
    Remove-ZapretServices
    Enable-TcpTimestamps
    return New-ZapretServiceFromStrategy -StrategyPath $StrategyPath
}

function Restart-ZapretService {
    $state = Get-ZapretServiceState
    if (-not $state.ServiceInstalled) { throw 'Служба zapret не установлена или повреждена.' }
    Restart-Service -Name 'zapret' -Force -ErrorAction Stop
    if (-not (Wait-ZapretServiceStatus -Status Running -TimeoutSeconds 18)) {
        throw 'Служба zapret не перешла в Running после перезапуска.'
    }
}

function Start-ZapretStandalone {
    param([Parameter(Mandatory=$true)][string]$StrategyPath)

    $state = Get-ZapretServiceState
    if ($state.ServiceKeyPresent) {
        throw 'Сначала удалите или переустановите службу zapret: ручной запуск конфликтует с её записью.'
    }

    Get-Process -Name 'winws' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Remove-ZapretManualSession
    Enable-TcpTimestamps
    $winws = Get-ZapretPath 'bin\winws.exe'
    $args = Get-StrategyArgumentText -Path $StrategyPath -Expand
    $process = Start-Process -FilePath $winws -ArgumentList $args -WorkingDirectory (Split-Path -Parent $winws) -WindowStyle Hidden -PassThru
    Set-ZapretManualSession -Process $process -StrategyPath $StrategyPath
    return $process
}

function Stop-ZapretStandalone {
    Get-Process -Name 'winws' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Remove-ZapretManualSession
}

function Restart-ActiveZapret {
    param([string]$PreferredStrategyPath)

    $state = Get-ZapretServiceState
    if ($state.ServiceInstalled) {
        Restart-ZapretService
        return 'Служба zapret автоматически перезапущена.'
    }

    if ($state.WinwsRunning) {
        if (-not $PreferredStrategyPath) { throw 'Не удалось определить стратегию для перезапуска ручного режима.' }
        Stop-ZapretStandalone
        Start-Sleep -Milliseconds 300
        Start-ZapretStandalone -StrategyPath $PreferredStrategyPath | Out-Null
        return 'Ручной режим автоматически перезапущен.'
    }

    return 'zapret сейчас не запущен. Изменение сохранено без автоматического перезапуска.'
}

function Get-FakeFiles {
    $bin = Get-ZapretPath 'bin'
    return @(Get-ChildItem -LiteralPath $bin -Filter '*.bin' -File -ErrorAction SilentlyContinue |
        Where-Object { $_.BaseName -notlike 'ACTIVE_*' } | Sort-Object Name)
}

function Get-ActiveFakeName {
    param([ValidateSet('discord','game')][string]$Type)
    $activeName = if ($Type -eq 'discord') { 'ACTIVE_DISCORD_UDP.bin' } else { 'ACTIVE_GAME_UDP.bin' }
    $active = Get-ZapretPath (Join-Path 'bin' $activeName)
    if (-not (Test-Path -LiteralPath $active)) { return '(не найден)' }
    $activeHash = (Get-FileHash -LiteralPath $active -Algorithm SHA256).Hash
    foreach ($file in Get-FakeFiles) {
        if ((Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash -eq $activeHash) { return $file.BaseName }
    }
    return '(пользовательский)'
}

function Set-ActiveFake {
    param(
        [ValidateSet('discord','game')][string]$Type,
        [Parameter(Mandatory=$true)][string]$SourcePath
    )
    $activeName = if ($Type -eq 'discord') { 'ACTIVE_DISCORD_UDP.bin' } else { 'ACTIVE_GAME_UDP.bin' }
    $destination = Get-ZapretPath (Join-Path 'bin' $activeName)
    if (Test-Path -LiteralPath $destination) { Backup-ZapretFile -Path $destination | Out-Null }
    Copy-Item -LiteralPath $SourcePath -Destination $destination -Force
}

function Test-ZapretFileContentEqual {
    param(
        [Parameter(Mandatory=$true)][string]$FirstPath,
        [Parameter(Mandatory=$true)][string]$SecondPath
    )
    if (-not (Test-Path -LiteralPath $FirstPath -PathType Leaf)) { return $false }
    if (-not (Test-Path -LiteralPath $SecondPath -PathType Leaf)) { return $false }
    return ((Get-ZapretStrategyFingerprint -Path $FirstPath) -eq (Get-ZapretStrategyFingerprint -Path $SecondPath))
}

function New-ZapretFileSnapshot {
    param([Parameter(Mandatory=$true)][string]$Path)
    $exists = Test-Path -LiteralPath $Path -PathType Leaf
    return [PSCustomObject]@{
        Path = $Path
        Exists = $exists
        Bytes = if ($exists) { [System.IO.File]::ReadAllBytes($Path) } else { $null }
    }
}

function Restore-ZapretFileSnapshot {
    param([Parameter(Mandatory=$true)]$Snapshot)
    if ($Snapshot.Exists) {
        $parent = Split-Path -Parent $Snapshot.Path
        if ($parent -and -not (Test-Path -LiteralPath $parent)) {
            New-Item -ItemType Directory -Path $parent -Force | Out-Null
        }
        [System.IO.File]::WriteAllBytes($Snapshot.Path, [byte[]]$Snapshot.Bytes)
    } else {
        Remove-Item -LiteralPath $Snapshot.Path -Force -ErrorAction SilentlyContinue
    }
}

function Apply-ZapretSettingsTransaction {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][ValidateSet('disabled','all','tcp','udp')][string]$GameFilterMode,
        [Parameter(Mandatory=$true)][ValidateSet('loaded','none','any')][string]$IpsetMode,
        [string]$DiscordFakePath,
        [string]$GameFakePath,
        [string]$PreferredStrategyPath
    )

    $gameModePath = Get-ZapretPath 'utils\game_filter.enabled'
    $ipsetPath = Get-ZapretPath 'lists\ipset-all.txt'
    $ipsetBackupPath = "$ipsetPath.backup"
    $ipsetSnapshotPath = Join-Path (Get-ZapretUiInternalDataDirectory) 'ipset-upstream.snapshot.txt'
    $discordActivePath = Get-ZapretPath 'bin\ACTIVE_DISCORD_UDP.bin'
    $gameActivePath = Get-ZapretPath 'bin\ACTIVE_GAME_UDP.bin'

    foreach ($candidate in @($DiscordFakePath, $GameFakePath)) {
        if ($candidate -and -not (Test-Path -LiteralPath $candidate -PathType Leaf)) {
            throw "Не найден выбранный fake-файл: $candidate"
        }
    }

    $changes = New-Object 'System.Collections.Generic.List[string]'
    if ((Get-GameFilterMode) -ne $GameFilterMode) { [void]$changes.Add('Game Filter') }
    if ((Get-IpsetMode) -ne $IpsetMode) { [void]$changes.Add('IPSet Filter') }
    if ($DiscordFakePath -and -not (Test-ZapretFileContentEqual -FirstPath $DiscordFakePath -SecondPath $discordActivePath)) { [void]$changes.Add('Discord fake') }
    if ($GameFakePath -and -not (Test-ZapretFileContentEqual -FirstPath $GameFakePath -SecondPath $gameActivePath)) { [void]$changes.Add('Game Filter fake') }

    if ($changes.Count -eq 0) {
        return [PSCustomObject]@{ Changed=$false; ChangedItems=@(); RestartMessage='Изменений нет.'; RolledBack=$false }
    }

    $snapshots = @(
        New-ZapretFileSnapshot -Path $gameModePath
        New-ZapretFileSnapshot -Path $ipsetPath
        New-ZapretFileSnapshot -Path $ipsetBackupPath
        New-ZapretFileSnapshot -Path $ipsetSnapshotPath
        New-ZapretFileSnapshot -Path $discordActivePath
        New-ZapretFileSnapshot -Path $gameActivePath
    )

    Write-ZapretUiLog -Category 'Settings' -Message ("Транзакционное применение: " + ($changes -join ', ')) | Out-Null
    try {
        if ($changes -contains 'Game Filter') { Set-GameFilterMode -Mode $GameFilterMode }
        if ($changes -contains 'IPSet Filter') { Set-IpsetMode -Mode $IpsetMode }
        if ($changes -contains 'Discord fake') { Set-ActiveFake -Type discord -SourcePath $DiscordFakePath }
        if ($changes -contains 'Game Filter fake') { Set-ActiveFake -Type game -SourcePath $GameFakePath }

        if ((Get-GameFilterMode) -ne $GameFilterMode) { throw 'Проверка Game Filter после записи не пройдена.' }
        if ((Get-IpsetMode) -ne $IpsetMode) { throw 'Проверка IPSet Filter после записи не пройдена.' }
        if ($DiscordFakePath -and -not (Test-ZapretFileContentEqual -FirstPath $DiscordFakePath -SecondPath $discordActivePath)) { throw 'Проверка Discord fake после копирования не пройдена.' }
        if ($GameFakePath -and -not (Test-ZapretFileContentEqual -FirstPath $GameFakePath -SecondPath $gameActivePath)) { throw 'Проверка Game Filter fake после копирования не пройдена.' }

        $restartMessage = Restart-ActiveZapret -PreferredStrategyPath $PreferredStrategyPath
        Write-ZapretUiLog -Category 'Settings' -Message ("Изменения применены: " + ($changes -join ', ') + ". $restartMessage") | Out-Null
        return [PSCustomObject]@{
            Changed = $true
            ChangedItems = $changes.ToArray()
            RestartMessage = $restartMessage
            RolledBack = $false
        }
    } catch {
        $reason = $_.Exception.Message
        $rollbackErrors = New-Object 'System.Collections.Generic.List[string]'
        foreach ($snapshot in $snapshots) {
            try { Restore-ZapretFileSnapshot -Snapshot $snapshot }
            catch { [void]$rollbackErrors.Add("$($snapshot.Path): $($_.Exception.Message)") }
        }

        try { [void](Restart-ActiveZapret -PreferredStrategyPath $PreferredStrategyPath) }
        catch { [void]$rollbackErrors.Add("перезапуск после отката: $($_.Exception.Message)") }

        $rollbackText = if ($rollbackErrors.Count -eq 0) { 'Исходные файлы восстановлены.' } else { 'Откат выполнен не полностью: ' + ($rollbackErrors -join '; ') }
        Write-ZapretUiLog -Level 'ERROR' -Category 'Settings' -Message "Ошибка применения: $reason. $rollbackText" | Out-Null
        throw "Не удалось применить изменения: $reason $rollbackText"
    }
}

function Initialize-ZapretUserLists {
    $defaults = [ordered]@{
        'ipset-exclude-user.txt' = "203.0.113.113/32`r`n"
        'list-general-user.txt' = "# Never leave this file empty`r`ndomain.example.abc`r`n"
        'list-exclude-user.txt' = "domain.example.abc`r`n"
    }

    foreach ($entry in $defaults.GetEnumerator()) {
        $path = Get-ZapretPath (Join-Path 'lists' $entry.Key)
        if (-not (Test-Path -LiteralPath $path)) {
            Write-Utf8Text -Path $path -Content $entry.Value
        }
    }
}

function Get-EditableLists {
    Initialize-ZapretUserLists

    # Пользовательские списки и ipset-all.txt, который проект обновляет из GitHub,
    # но который также допускается дополнять собственными IP и подсетями.
    $names = @(
        'list-general-user.txt',
        'list-exclude-user.txt',
        'ipset-all.txt',
        'ipset-exclude-user.txt'
    )

    $result = @()
    foreach ($name in $names) {
        $path = Get-ZapretPath (Join-Path 'lists' $name)
        if (Test-Path -LiteralPath $path) {
            $result += Get-Item -LiteralPath $path
        }
    }
    return $result
}

function Get-ZapretListDescription {
    param([Parameter(Mandatory=$true)][string]$Name)
    switch ($Name) {
        'list-general-user.txt' { return 'Домены для обхода. Поддомены учитываются автоматически.' }
        'list-exclude-user.txt' { return 'Домены-исключения. Полезно, когда сеть присутствует в ipset-all.txt, но конкретный домен фильтровать не нужно.' }
        'ipset-all.txt' { return 'IP-адреса и подсети, к которым применяется фильтрация IPSet. Файл обновляется из репозитория, но может содержать собственные дополнения.' }
        'ipset-exclude-user.txt' { return 'IP-адреса и подсети, исключённые из фильтрации.' }
        default { return 'Текстовый список проекта zapret.' }
    }
}

function Read-ZapretList {
    param([Parameter(Mandatory=$true)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return '' }
    return [System.IO.File]::ReadAllText($Path)
}

function Save-ZapretList {
    param(
        [Parameter(Mandatory=$true)][string]$Path,
        [AllowEmptyString()][string]$Content
    )
    if (Test-Path -LiteralPath $Path) { Backup-ZapretFile -Path $Path | Out-Null }
    Write-Utf8Text -Path $Path -Content $Content
}

function Update-ZapretIpset {
    $url = 'https://raw.githubusercontent.com/Flowseal/zapret-discord-youtube/refs/heads/main/.service/ipset-service.txt'
    $destination = Get-ZapretPath 'lists\ipset-all.txt'
    $snapshot = Join-Path (Get-ZapretUiInternalDataDirectory) 'ipset-upstream.snapshot.txt'
    $temp = "$destination.download"

    Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 20 -OutFile $temp
    if ((Get-Item -LiteralPath $temp).Length -lt 10) { throw 'Скачанный IPSet выглядит пустым.' }

    $newUpstream = @([System.IO.File]::ReadAllLines($temp) | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $reference = if (Test-Path -LiteralPath $snapshot) {
        @([System.IO.File]::ReadAllLines($snapshot) | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    } else {
        $newUpstream
    }

    $referenceSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($line in $reference) { [void]$referenceSet.Add($line) }

    $custom = New-Object 'System.Collections.Generic.List[string]'
    if (Test-Path -LiteralPath $destination) {
        foreach ($line in [System.IO.File]::ReadAllLines($destination)) {
            $trimmed = $line.Trim()
            if (-not $trimmed) { continue }
            if (-not $referenceSet.Contains($trimmed)) { [void]$custom.Add($trimmed) }
        }
        Copy-Item -LiteralPath $destination -Destination "$destination.backup" -Force
        Backup-ZapretFile -Path $destination | Out-Null
    }

    $combined = New-Object 'System.Collections.Generic.List[string]'
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($line in $newUpstream) {
        if ($seen.Add($line)) { [void]$combined.Add($line) }
    }
    if ($custom.Count -gt 0) {
        [void]$combined.Add('')
        [void]$combined.Add('# Custom entries preserved by Zapret UI')
        foreach ($line in $custom) {
            if ($seen.Add($line)) { [void]$combined.Add($line) }
        }
    }

    [System.IO.File]::WriteAllLines($destination, $combined.ToArray(), $script:Utf8NoBom)
    Write-Utf8Text -Path $snapshot -Content (($newUpstream -join "`r`n") + "`r`n")
    Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue

    return [PSCustomObject]@{
        Lines = $combined.Count
        UpstreamLines = $newUpstream.Count
        PreservedCustomLines = $custom.Count
        Path = $destination
    }
}

function Get-ZapretLocalVersion {
    $versionPath = Get-ZapretPath '.service\version.txt'
    if (Test-Path -LiteralPath $versionPath) {
        $v = ((Get-Content -LiteralPath $versionPath -ErrorAction SilentlyContinue | Select-Object -First 1) + '').Trim()
        if ($v) { return $v }
    }

    $serviceBat = Resolve-ZapretServiceScriptPath
    $first = Get-Content -LiteralPath $serviceBat -TotalCount 20 | Select-String -Pattern 'LOCAL_VERSION=([^"\s]+)' | Select-Object -First 1
    if ($first -and $first.Matches.Count -gt 0) { return $first.Matches[0].Groups[1].Value }
    return 'unknown'
}

function Get-ZapretLatestReleaseInfo {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $url = 'https://api.github.com/repos/Flowseal/zapret-discord-youtube/releases/latest'
    $headers = @{
        Accept = 'application/vnd.github+json'
        'User-Agent' = 'ZapretUI'
        'X-GitHub-Api-Version' = '2022-11-28'
    }
    $release = Invoke-RestMethod -Uri $url -Headers $headers -UseBasicParsing -TimeoutSec 15
    $version = ([string]$release.tag_name).Trim() -replace '^[vV]', ''
    if (-not $version) { throw 'GitHub API не вернул номер последнего релиза.' }
    return [PSCustomObject]@{
        Version = $version
        Tag = [string]$release.tag_name
        ReleaseUrl = [string]$release.html_url
        PublishedAt = $release.published_at
    }
}

function Get-ZapretLatestVersion {
    try { return (Get-ZapretLatestReleaseInfo).Version }
    catch {
        $url = 'https://raw.githubusercontent.com/Flowseal/zapret-discord-youtube/main/.service/version.txt'
        return ((Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 10).Content + '').Trim() -replace '^[vV]', ''
    }
}

function Compare-ZapretVersion {
    param([string]$Left, [string]$Right)
    $leftValue = (($Left + '').Trim() -replace '^[vV]', '').ToLowerInvariant()
    $rightValue = (($Right + '').Trim() -replace '^[vV]', '').ToLowerInvariant()
    if ($leftValue -eq $rightValue) { return 0 }

    $pattern = '^(?<core>\d+(?:\.\d+)*)(?<suffix>[a-z].*)?$'
    $leftMatch = [regex]::Match($leftValue, $pattern)
    $rightMatch = [regex]::Match($rightValue, $pattern)
    if ($leftMatch.Success -and $rightMatch.Success) {
        $leftParts = @($leftMatch.Groups['core'].Value.Split('.') | ForEach-Object { [int]$_ })
        $rightParts = @($rightMatch.Groups['core'].Value.Split('.') | ForEach-Object { [int]$_ })
        $count = [Math]::Max($leftParts.Count, $rightParts.Count)
        for ($index = 0; $index -lt $count; $index++) {
            $leftPart = if ($index -lt $leftParts.Count) { $leftParts[$index] } else { 0 }
            $rightPart = if ($index -lt $rightParts.Count) { $rightParts[$index] } else { 0 }
            if ($leftPart -lt $rightPart) { return -1 }
            if ($leftPart -gt $rightPart) { return 1 }
        }
        $leftSuffix = $leftMatch.Groups['suffix'].Value
        $rightSuffix = $rightMatch.Groups['suffix'].Value
        if ($leftSuffix -eq $rightSuffix) { return 0 }
        if (-not $leftSuffix) { return -1 }
        if (-not $rightSuffix) { return 1 }
        return [Math]::Sign([string]::CompareOrdinal($leftSuffix, $rightSuffix))
    }

    return [Math]::Sign([string]::CompareOrdinal($leftValue, $rightValue))
}

function Get-ZapretVersionStatus {
    $local = Get-ZapretLocalVersion
    $latest = $null
    $releaseUrl = $null
    try {
        $release = Get-ZapretLatestReleaseInfo
        $latest = $release.Version
        $releaseUrl = $release.ReleaseUrl
    } catch {
        try { $latest = Get-ZapretLatestVersion } catch { $latest = $null }
    }
    $comparison = if ($latest) { Compare-ZapretVersion -Left $local -Right $latest } else { 0 }
    [PSCustomObject]@{
        Local = $local
        Latest = $latest
        ReleaseUrl = $releaseUrl
        UpToDate = [bool]($latest -and ($comparison -eq 0))
        UpdateAvailable = [bool]($latest -and ($comparison -lt 0))
        LocalIsNewer = [bool]($latest -and ($comparison -gt 0))
    }
}

function Get-ZapretHostsPath {
    return Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
}

function Get-ZapretRepositoryHostsLines {
    $url = 'https://raw.githubusercontent.com/Flowseal/zapret-discord-youtube/refs/heads/main/.service/hosts'
    $response = Invoke-WebRequest -Uri ($url + '?t=' + [Guid]::NewGuid().ToString('N')) -UseBasicParsing -TimeoutSec 20
    $lines = @(($response.Content -split "`r?`n") | ForEach-Object { $_.TrimEnd() } | Where-Object { $_.Trim() })
    if ($lines.Count -eq 0) { throw 'Получен пустой файл hosts из репозитория.' }
    return $lines
}

function Backup-ZapretHostsFile {
    $hosts = Get-ZapretHostsPath
    if (-not (Test-Path -LiteralPath $hosts)) { return $null }
    $backupDir = Get-ZapretUiBackupDirectory
    if (-not (Test-Path -LiteralPath $backupDir)) { New-Item -ItemType Directory -Path $backupDir -Force | Out-Null }
    $backup = Join-Path $backupDir ("hosts.{0}.bak" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    Copy-Item -LiteralPath $hosts -Destination $backup -Force
    return $backup
}

function Remove-ZapretHostsEntries {
    param(
        [AllowEmptyCollection()][AllowEmptyString()][string[]]$CurrentLines = @(),
        [AllowEmptyCollection()][AllowEmptyString()][string[]]$RepositoryLines = @()
    )

    $repoSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($line in $RepositoryLines) {
        $trimmed = ($line + '').Trim()
        if ($trimmed) { [void]$repoSet.Add($trimmed) }
    }

    $output = New-Object 'System.Collections.Generic.List[string]'
    $insideManagedBlock = $false
    $removed = 0
    foreach ($line in $CurrentLines) {
        $trimmed = ($line + '').Trim()
        if ($trimmed -eq $script:HostsBeginMarker) {
            $insideManagedBlock = $true
            $removed++
            continue
        }
        if ($insideManagedBlock) {
            $removed++
            if ($trimmed -eq $script:HostsEndMarker) { $insideManagedBlock = $false }
            continue
        }
        if ($trimmed -and $repoSet.Contains($trimmed)) {
            $removed++
            continue
        }
        [void]$output.Add($line)
    }

    while ($output.Count -gt 0 -and -not ($output[$output.Count - 1] + '').Trim()) {
        $output.RemoveAt($output.Count - 1)
    }

    return [PSCustomObject]@{ Lines = $output.ToArray(); Removed = $removed }
}

function Flush-ZapretDnsCache {
    $null = Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\ipconfig.exe') -ArgumentList '/flushdns' -WindowStyle Hidden -Wait -PassThru
}

function Update-ZapretHostsFile {
    if (-not (Test-IsAdministrator)) { throw 'Для изменения hosts требуются права администратора.' }
    $hosts = Get-ZapretHostsPath
    $hostsDirectory = Split-Path -Parent $hosts
    if (-not (Test-Path -LiteralPath $hostsDirectory)) {
        New-Item -ItemType Directory -Path $hostsDirectory -Force | Out-Null
    }

    $repoLines = @(Get-ZapretRepositoryHostsLines)
    $hostsExisted = Test-Path -LiteralPath $hosts
    $currentLines = if ($hostsExisted) { [System.IO.File]::ReadAllLines($hosts) } else { @() }
    $cleaned = Remove-ZapretHostsEntries -CurrentLines $currentLines -RepositoryLines $repoLines
    $backup = if ($hostsExisted) { Backup-ZapretHostsFile } else { $null }

    $output = New-Object 'System.Collections.Generic.List[string]'
    foreach ($line in $cleaned.Lines) { [void]$output.Add($line) }
    if ($output.Count -gt 0) { [void]$output.Add('') }
    [void]$output.Add($script:HostsBeginMarker)
    foreach ($line in $repoLines) { [void]$output.Add($line) }
    [void]$output.Add($script:HostsEndMarker)
    [void]$output.Add('')

    [System.IO.File]::WriteAllLines($hosts, $output.ToArray(), $script:Utf8NoBom)
    Flush-ZapretDnsCache

    return [PSCustomObject]@{
        HostsPath = $hosts
        BackupPath = $backup
        AddedLines = $repoLines.Count
        RemovedOldLines = $cleaned.Removed
        CreatedNewFile = -not $hostsExisted
    }
}

function Reset-ZapretHostsFile {
    if (-not (Test-IsAdministrator)) { throw 'Для изменения hosts требуются права администратора.' }
    $hosts = Get-ZapretHostsPath
    if (-not (Test-Path -LiteralPath $hosts)) {
        return [PSCustomObject]@{
            HostsPath = $hosts
            BackupPath = $null
            RemovedLines = 0
            FileWasMissing = $true
        }
    }

    $repoLines = @()
    try { $repoLines = @(Get-ZapretRepositoryHostsLines) } catch {}
    $currentLines = @([System.IO.File]::ReadAllLines($hosts))
    $cleaned = Remove-ZapretHostsEntries -CurrentLines $currentLines -RepositoryLines $repoLines
    $backup = Backup-ZapretHostsFile

    $output = New-Object 'System.Collections.Generic.List[string]'
    foreach ($line in $cleaned.Lines) { [void]$output.Add($line) }
    if ($output.Count -gt 0) { [void]$output.Add('') }
    [System.IO.File]::WriteAllLines($hosts, $output.ToArray(), $script:Utf8NoBom)
    Flush-ZapretDnsCache

    return [PSCustomObject]@{
        HostsPath = $hosts
        BackupPath = $backup
        RemovedLines = $cleaned.Removed
        FileWasMissing = $false
    }
}

function Prepare-ZapretHostsUpdate {
    # Оставлено для обратной совместимости с предыдущими UI-билдами.
    $repoLines = @(Get-ZapretRepositoryHostsLines)
    $hosts = Get-ZapretHostsPath
    $hostText = if (Test-Path -LiteralPath $hosts) { [System.IO.File]::ReadAllText($hosts) } else { '' }
    return [PSCustomObject]@{
        NeedsUpdate = -not ($hostText.Contains($repoLines[0]) -and $hostText.Contains($repoLines[$repoLines.Count - 1]))
        DownloadedPath = $null
        HostsPath = $hosts
    }
}

function Invoke-ZapretDiagnostics {
    $items = New-Object 'System.Collections.Generic.List[object]'
    function Add-ItemResult([string]$Check, [string]$Status, [string]$Details) {
        [void]$items.Add([PSCustomObject]@{ Check = $Check; Status = $Status; Details = $Details })
    }

    Add-ItemResult 'Права администратора' $(if (Test-IsAdministrator) { 'OK' } else { 'ERROR' }) $(if (Test-IsAdministrator) { 'Получены' } else { 'Требуется запуск от администратора' })

    $root = Get-ZapretRoot
    $pathProblem = [bool]($root -match '[^\x00-\x7F]' -or $root -match '[&()\[\]{}!^=;,+`~]')
    Add-ItemResult 'Путь к проекту' $(if ($pathProblem) { 'WARN' } else { 'OK' }) $(if ($pathProblem) { 'В пути обнаружены кириллица или специальные символы; upstream рекомендует простой путь.' } else { $root })

    $bfe = Get-Service -Name 'BFE' -ErrorAction SilentlyContinue
    Add-ItemResult 'Base Filtering Engine' $(if ($bfe -and $bfe.Status -eq 'Running') { 'OK' } else { 'ERROR' }) $(if ($bfe) { $bfe.Status.ToString() } else { 'Служба не найдена' })

    $timestampsOutput = ''
    try { $timestampsOutput = (& netsh.exe interface tcp show global 2>$null | Out-String) } catch {}
    $timestampsEnabled = [bool]($timestampsOutput -match '(?im)timestamps.*enabled|метк.*включ')
    Add-ItemResult 'TCP timestamps' $(if ($timestampsEnabled) { 'OK' } else { 'WARN' }) $(if ($timestampsEnabled) { 'Включены' } else { 'Не удалось подтвердить включённое состояние' })

    $winws = Get-ZapretPath 'bin\winws.exe'
    Add-ItemResult 'winws' $(if (Test-Path -LiteralPath $winws) { 'OK' } else { 'ERROR' }) $winws

    $drivers = @(Get-ChildItem -LiteralPath (Get-ZapretPath 'bin') -Filter '*.sys' -File -ErrorAction SilentlyContinue)
    Add-ItemResult 'WinDivert driver' $(if ($drivers.Count -gt 0) { 'OK' } else { 'ERROR' }) $(if ($drivers.Count -gt 0) { ($drivers.Name -join ', ') } else { 'Файл *.sys не найден' })

    $curl = Get-Command 'curl.exe' -ErrorAction SilentlyContinue
    Add-ItemResult 'curl.exe' $(if ($curl) { 'OK' } else { 'WARN' }) $(if ($curl) { $curl.Source } else { 'Не найден; часть официальных тестов использует curl' })

    $proxyEnabled = 0
    $proxyServer = ''
    try {
        $proxy = Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction Stop
        $proxyEnabled = [int]$proxy.ProxyEnable
        $proxyServer = [string]$proxy.ProxyServer
    } catch {}
    Add-ItemResult 'Системный прокси' $(if ($proxyEnabled -eq 1) { 'WARN' } else { 'OK' }) $(if ($proxyEnabled -eq 1) { $proxyServer } else { 'Выключен' })

    $allServices = @(Get-Service -ErrorAction SilentlyContinue)
    $conflictNames = @('GoodbyeDPI','discordfix_zapret','winws1','winws2')
    $conflicts = @($conflictNames | Where-Object { Get-Service -Name $_ -ErrorAction SilentlyContinue })
    Add-ItemResult 'Конфликтующие обходы' $(if ($conflicts.Count -gt 0) { 'ERROR' } else { 'OK' }) $(if ($conflicts.Count -gt 0) { $conflicts -join ', ' } else { 'Не обнаружены' })

    $adguard = Get-Process -Name 'AdguardSvc' -ErrorAction SilentlyContinue
    Add-ItemResult 'AdGuard' $(if ($adguard) { 'WARN' } else { 'OK' }) $(if ($adguard) { 'AdguardSvc.exe запущен и может конфликтовать с Discord' } else { 'Не обнаружен' })

    $killer = @($allServices | Where-Object { $_.Name -match 'Killer' -or $_.DisplayName -match 'Killer' })
    Add-ItemResult 'Killer services' $(if ($killer.Count -gt 0) { 'ERROR' } else { 'OK' }) $(if ($killer.Count -gt 0) { ($killer.Name -join ', ') } else { 'Не обнаружены' })

    $intelConnectivity = @($allServices | Where-Object { ($_.Name + ' ' + $_.DisplayName) -match 'Intel.*Connectivity.*Network' })
    Add-ItemResult 'Intel Connectivity Network' $(if ($intelConnectivity.Count -gt 0) { 'ERROR' } else { 'OK' }) $(if ($intelConnectivity.Count -gt 0) { ($intelConnectivity.Name -join ', ') } else { 'Не обнаружена' })

    $checkPoint = @($allServices | Where-Object { $_.Name -match 'TracSrvWrapper|EPWD' -or $_.DisplayName -match 'Check Point' })
    Add-ItemResult 'Check Point' $(if ($checkPoint.Count -gt 0) { 'ERROR' } else { 'OK' }) $(if ($checkPoint.Count -gt 0) { ($checkPoint.Name -join ', ') } else { 'Не обнаружен' })

    $smartByte = @($allServices | Where-Object { $_.Name -match 'SmartByte' -or $_.DisplayName -match 'SmartByte' })
    Add-ItemResult 'SmartByte' $(if ($smartByte.Count -gt 0) { 'ERROR' } else { 'OK' }) $(if ($smartByte.Count -gt 0) { ($smartByte.Name -join ', ') } else { 'Не обнаружен' })

    $vpnServices = @($allServices | Where-Object { $_.Name -match 'VPN' -or $_.DisplayName -match 'VPN' })
    Add-ItemResult 'VPN-службы' $(if ($vpnServices.Count -gt 0) { 'WARN' } else { 'OK' }) $(if ($vpnServices.Count -gt 0) { ($vpnServices.Name -join ', ') } else { 'Не обнаружены' })

    $dohCount = 0
    try {
        $dohRoot = 'HKLM:\System\CurrentControlSet\Services\Dnscache\InterfaceSpecificParameters'
        if (Test-Path -LiteralPath $dohRoot) {
            $dohCount = @(
                Get-ChildItem -LiteralPath $dohRoot -Recurse -ErrorAction SilentlyContinue |
                ForEach-Object { Get-ItemProperty -LiteralPath $_.PSPath -ErrorAction SilentlyContinue } |
                Where-Object { $_.DohFlags -gt 0 }
            ).Count
        }
    } catch {}
    Add-ItemResult 'Secure DNS / DoH' $(if ($dohCount -gt 0) { 'OK' } else { 'WARN' }) $(if ($dohCount -gt 0) { "Настроенных интерфейсов: $dohCount" } else { 'DoH в Windows не обнаружен; дополнительно проверьте Secure DNS в браузере' })

    $hosts = Get-ZapretHostsPath
    $yt = $false
    if (Test-Path -LiteralPath $hosts) {
        $yt = [bool](Select-String -LiteralPath $hosts -Pattern 'youtube\.com|youtu\.be' -Quiet -ErrorAction SilentlyContinue)
    }
    Add-ItemResult 'YouTube в hosts' $(if ($yt) { 'WARN' } else { 'OK' }) $(if ($yt) { 'Найдены записи youtube.com / youtu.be, они могут влиять на диагностику' } else { 'Не найдены' })

    $state = Get-ZapretServiceState
    $winDivert = Get-Service -Name 'WinDivert' -ErrorAction SilentlyContinue
    $orphanWinDivert = [bool]($winDivert -and $winDivert.Status.ToString() -in @('Running','StopPending') -and -not $state.WinwsRunning)
    Add-ItemResult 'WinDivert без winws' $(if ($orphanWinDivert) { 'WARN' } else { 'OK' }) $(if ($orphanWinDivert) { "WinDivert: $($winDivert.Status), winws не запущен" } else { 'Конфликтное состояние не обнаружено' })

    $serviceStatusText = switch ($state.ServiceStatus) {
        'NotInstalled' { 'Не установлена' }
        default { [string]$state.ServiceStatus }
    }
    Add-ItemResult 'Служба zapret' $(if ($state.ServiceStatus -eq 'Running') { 'OK' } elseif ($state.ServiceInstalled) { 'WARN' } elseif ($state.ServiceKeyPresent) { 'ERROR' } else { 'INFO' }) ($serviceStatusText + $(if ($state.Strategy) { "; $($state.Strategy)" } else { '' }))
    Add-ItemResult 'Процесс winws' $(if ($state.WinwsRunning) { 'OK' } else { 'INFO' }) $(if ($state.WinwsRunning) { 'Запущен' } else { 'Не запущен' })

    return $items.ToArray()
}

function Clear-DiscordCaches {
    $targets = @(
        [PSCustomObject]@{ Process = 'Discord'; Name = 'Discord'; Path = (Join-Path $env:APPDATA 'discord') },
        [PSCustomObject]@{ Process = 'DiscordPTB'; Name = 'Discord PTB'; Path = (Join-Path $env:APPDATA 'discordptb') }
    )
    $results = @()
    foreach ($target in $targets) {
        if (-not (Test-Path -LiteralPath $target.Path)) {
            $results += [PSCustomObject]@{ Application=$target.Name; Status='INFO'; Details='Каталог не найден' }
            continue
        }
        Get-Process -Name $target.Process -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        $removed = @()
        $failed = @()
        foreach ($folder in @('Cache','Code Cache','GPUCache')) {
            $path = Join-Path $target.Path $folder
            if (Test-Path -LiteralPath $path) {
                try { Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction Stop; $removed += $folder }
                catch { $failed += $folder }
            }
        }
        $status = if ($failed.Count -gt 0) { 'WARN' } else { 'OK' }
        $details = 'Удалено: ' + $(if ($removed.Count -gt 0) { $removed -join ', ' } else { 'ничего' })
        if ($failed.Count -gt 0) { $details += '; ошибки: ' + ($failed -join ', ') }
        $results += [PSCustomObject]@{ Application=$target.Name; Status=$status; Details=$details }
    }
    return $results
}

function Invoke-ZapretTests {
    $targets = @(
        [PSCustomObject]@{ Name='Discord'; Type='Web'; Value='https://discord.com' },
        [PSCustomObject]@{ Name='Discord Gateway'; Type='Web'; Value='https://gateway.discord.gg' },
        [PSCustomObject]@{ Name='YouTube'; Type='Web'; Value='https://www.youtube.com' },
        [PSCustomObject]@{ Name='Google Video'; Type='Web'; Value='https://redirector.googlevideo.com' },
        [PSCustomObject]@{ Name='Cloudflare DNS'; Type='Ping'; Value='1.1.1.1' },
        [PSCustomObject]@{ Name='Google DNS'; Type='Ping'; Value='8.8.8.8' }
    )
    $results = @()
    foreach ($target in $targets) {
        $watch = [Diagnostics.Stopwatch]::StartNew()
        try {
            if ($target.Type -eq 'Ping') {
                $ok = Test-Connection -ComputerName $target.Value -Count 1 -Quiet -ErrorAction Stop
                $code = if ($ok) { 'Reply' } else { 'No reply' }
                $status = if ($ok) { 'OK' } else { 'FAIL' }
            } else {
                $response = Invoke-WebRequest -Uri $target.Value -Method Get -UseBasicParsing -TimeoutSec 10 -MaximumRedirection 5
                $code = [string]$response.StatusCode
                $status = if ($response.StatusCode -ge 200 -and $response.StatusCode -lt 500) { 'OK' } else { 'FAIL' }
            }
        } catch {
            $status = 'FAIL'
            $code = $_.Exception.Message
        }
        $watch.Stop()
        $results += [PSCustomObject]@{ Target=$target.Name; Status=$status; Result=$code; TimeMs=$watch.ElapsedMilliseconds }
    }
    return $results
}


function Get-ZapretActiveProfileName {
    $state = Get-ZapretServiceState
    if ($state.ServiceInstalled -and $state.ServiceStatus -eq 'Running' -and $state.Strategy) { return [string]$state.Strategy }
    if ($state.ServiceInstalled -and $state.ServiceStatus -eq 'Running') { return 'Активная служба zapret (стратегия не определена)' }
    if ($state.ServiceInstalled -and $state.Strategy) { return "Базовый режим; служба «$($state.Strategy)» остановлена" }
    if ($state.ServiceInstalled) { return 'Базовый режим; служба zapret остановлена' }
    if ($state.ServiceKeyPresent) { return 'Базовый режим; служба zapret повреждена' }
    if ($state.WinwsRunning -and $state.ManualStrategy) { return "Ручной запуск winws: $($state.ManualStrategy)" }
    if ($state.WinwsRunning) { return 'Ручной запуск winws (стратегия не определена)' }
    return 'Базовый zapret'
}

function Get-ZapretTestTargets {
    $path = Get-ZapretPath 'utils\targets.txt'
    $items = New-Object 'System.Collections.Generic.List[object]'

    if (Test-Path -LiteralPath $path) {
        foreach ($line in Get-Content -LiteralPath $path -ErrorAction SilentlyContinue) {
            $trimmed = ($line + '').Trim()
            if (-not $trimmed -or $trimmed.StartsWith('#') -or $trimmed.StartsWith('::')) { continue }

            $match = [regex]::Match($trimmed, '^([A-Za-z0-9_.-]+)\s*=\s*["'']([^"'']+)["'']')
            if (-not $match.Success) { continue }

            $name = $match.Groups[1].Value
            $value = $match.Groups[2].Value.Trim()
            if ($value.StartsWith('PING:', [StringComparison]::OrdinalIgnoreCase)) {
                $hostName = $value.Substring(5).Trim()
                if ($hostName) {
                    [void]$items.Add([PSCustomObject]@{
                        Name = $name
                        Type = 'Ping'
                        Value = $hostName
                        Host = $hostName
                        Port = $null
                        Scheme = 'icmp'
                    })
                }
                continue
            }

            if ($value -notmatch '^[a-zA-Z][a-zA-Z0-9+.-]*://') { $value = 'https://' + $value }
            try {
                $uri = [Uri]$value
                $port = if ($uri.IsDefaultPort) { if ($uri.Scheme -eq 'http') { 80 } else { 443 } } else { $uri.Port }
                [void]$items.Add([PSCustomObject]@{
                    Name = $name
                    Type = 'Web'
                    Value = $uri.AbsoluteUri
                    Host = $uri.DnsSafeHost
                    Port = $port
                    Scheme = $uri.Scheme
                })
            } catch {}
        }
    }

    if ($items.Count -eq 0) {
        foreach ($fallback in @(
            [PSCustomObject]@{ Name='Discord'; Type='Web'; Value='https://discord.com'; Host='discord.com'; Port=443; Scheme='https' },
            [PSCustomObject]@{ Name='DiscordGateway'; Type='Web'; Value='https://gateway.discord.gg'; Host='gateway.discord.gg'; Port=443; Scheme='https' },
            [PSCustomObject]@{ Name='YouTube'; Type='Web'; Value='https://www.youtube.com'; Host='www.youtube.com'; Port=443; Scheme='https' },
            [PSCustomObject]@{ Name='GoogleVideo'; Type='Web'; Value='https://redirector.googlevideo.com'; Host='redirector.googlevideo.com'; Port=443; Scheme='https' },
            [PSCustomObject]@{ Name='CloudflareDNS'; Type='Ping'; Value='1.1.1.1'; Host='1.1.1.1'; Port=$null; Scheme='icmp' },
            [PSCustomObject]@{ Name='GoogleDNS'; Type='Ping'; Value='8.8.8.8'; Host='8.8.8.8'; Port=$null; Scheme='icmp' }
        )) { [void]$items.Add($fallback) }
    }

    return $items.ToArray()
}

function Invoke-TcpConnectProbe {
    param(
        [Parameter(Mandatory=$true)][string]$HostName,
        [Parameter(Mandatory=$true)][int]$Port,
        [int]$TimeoutMs = 2500
    )

    $client = New-Object System.Net.Sockets.TcpClient
    $watch = [Diagnostics.Stopwatch]::StartNew()
    try {
        $async = $client.BeginConnect($HostName, $Port, $null, $null)
        if (-not $async.AsyncWaitHandle.WaitOne($TimeoutMs, $false)) {
            throw "timeout ${TimeoutMs}ms"
        }
        $client.EndConnect($async)
        $watch.Stop()
        return [PSCustomObject]@{ Success=$true; TimeMs=$watch.ElapsedMilliseconds; Details='connected' }
    } catch {
        $watch.Stop()
        return [PSCustomObject]@{ Success=$false; TimeMs=$watch.ElapsedMilliseconds; Details=$_.Exception.Message }
    } finally {
        $client.Close()
    }
}

function Invoke-PingProbe {
    param(
        [Parameter(Mandatory=$true)][string]$HostName,
        [int]$Count = 3,
        [int]$TimeoutMs = 1800
    )

    $latencies = New-Object 'System.Collections.Generic.List[double]'
    $errors = New-Object 'System.Collections.Generic.List[string]'
    $ping = New-Object System.Net.NetworkInformation.Ping
    try {
        for ($i = 0; $i -lt $Count; $i++) {
            try {
                $reply = $ping.Send($HostName, $TimeoutMs)
                if ($reply.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
                    [void]$latencies.Add([double]$reply.RoundtripTime)
                } else {
                    [void]$errors.Add($reply.Status.ToString())
                }
            } catch {
                [void]$errors.Add($_.Exception.Message)
            }
        }
    } finally {
        $ping.Dispose()
    }

    $received = $latencies.Count
    $loss = [math]::Round((($Count - $received) / [double]$Count) * 100, 0)
    $avg = if ($received -gt 0) { [math]::Round(($latencies | Measure-Object -Average).Average, 1) } else { $null }
    $min = if ($received -gt 0) { [math]::Round(($latencies | Measure-Object -Minimum).Minimum, 1) } else { $null }
    $max = if ($received -gt 0) { [math]::Round(($latencies | Measure-Object -Maximum).Maximum, 1) } else { $null }

    return [PSCustomObject]@{
        Success = ($received -gt 0)
        AverageMs = $avg
        MinimumMs = $min
        MaximumMs = $max
        LossPercent = $loss
        Sent = $Count
        Received = $received
        Details = if ($errors.Count -gt 0) { ($errors | Select-Object -Unique) -join '; ' } else { 'reply' }
    }
}

function Invoke-DnsProbe {
    param(
        [Parameter(Mandatory=$true)][string]$HostName,
        [int]$TimeoutMs = 2500
    )

    $watch = [Diagnostics.Stopwatch]::StartNew()
    $async = $null
    try {
        $async = [System.Net.Dns]::BeginGetHostAddresses($HostName, $null, $null)
        if (-not $async.AsyncWaitHandle.WaitOne($TimeoutMs, $false)) {
            $watch.Stop()
            return [PSCustomObject]@{ Success=$false; TimeMs=$watch.ElapsedMilliseconds; Details="timeout ${TimeoutMs}ms"; Addresses=@() }
        }
        $addresses = @([System.Net.Dns]::EndGetHostAddresses($async))
        $watch.Stop()
        return [PSCustomObject]@{
            Success = ($addresses.Count -gt 0)
            TimeMs = $watch.ElapsedMilliseconds
            Details = (($addresses | Select-Object -First 3 | ForEach-Object { $_.IPAddressToString }) -join ', ')
            Addresses = $addresses
        }
    } catch {
        $watch.Stop()
        return [PSCustomObject]@{ Success=$false; TimeMs=$watch.ElapsedMilliseconds; Details=$_.Exception.Message; Addresses=@() }
    } finally {
        try { if ($async -and $async.AsyncWaitHandle) { $async.AsyncWaitHandle.Close() } } catch {}
    }
}

function Invoke-HttpHeaderProbe {
    param(
        [Parameter(Mandatory=$true)][string]$Uri,
        [int]$TimeoutMs = 5500
    )

    $watch = [Diagnostics.Stopwatch]::StartNew()
    $response = $null
    try {
        $request = [System.Net.HttpWebRequest]::Create($Uri)
        $request.Method = 'HEAD'
        $request.Timeout = $TimeoutMs
        $request.ReadWriteTimeout = $TimeoutMs
        $request.AllowAutoRedirect = $true
        $request.KeepAlive = $false
        $request.UserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) ZapretUI'
        $response = [System.Net.HttpWebResponse]$request.GetResponse()
        $watch.Stop()
        $code = [int]$response.StatusCode
        return [PSCustomObject]@{
            Success = ($code -ge 200 -and $code -lt 500)
            TimeMs = $watch.ElapsedMilliseconds
            Code = [string]$code
            Details = [string]$response.StatusDescription
        }
    } catch [System.Net.WebException] {
        $watch.Stop()
        try {
            if ($_.Exception.Response) {
                $response = [System.Net.HttpWebResponse]$_.Exception.Response
                $code = [int]$response.StatusCode
                return [PSCustomObject]@{
                    Success = ($code -ge 200 -and $code -lt 500)
                    TimeMs = $watch.ElapsedMilliseconds
                    Code = [string]$code
                    Details = [string]$response.StatusDescription
                }
            }
        } catch {}
        return [PSCustomObject]@{ Success=$false; TimeMs=$watch.ElapsedMilliseconds; Code=''; Details=$_.Exception.Message }
    } catch {
        $watch.Stop()
        return [PSCustomObject]@{ Success=$false; TimeMs=$watch.ElapsedMilliseconds; Code=''; Details=$_.Exception.Message }
    } finally {
        try { if ($response) { $response.Close() } } catch {}
    }
}

function Invoke-ZapretNetworkProbe {
    param(
        [Parameter(Mandatory=$true)][object]$Target,
        [Parameter(Mandatory=$true)][string]$ProfileName,
        [ValidateSet('Full','Fast','Precision')][string]$Mode = 'Full'
    )

    $fast = ($Mode -eq 'Fast')
    $precision = ($Mode -eq 'Precision')
    $dnsTimeout = if ($fast) { 1200 } elseif ($precision) { 1800 } else { 2500 }
    $tcpTimeout = if ($fast) { 1100 } elseif ($precision) { 1600 } else { 2200 }
    $httpTimeout = if ($fast) { 2800 } elseif ($precision) { 4000 } else { 5500 }
    $pingCount = if ($fast) { 1 } elseif ($precision) { 2 } else { 3 }
    $pingTimeout = if ($fast) { 750 } elseif ($precision) { 1000 } else { 1300 }

    $dns = Invoke-DnsProbe -HostName ([string]$Target.Host) -TimeoutMs $dnsTimeout
    $dnsStatus = if ($dns.Success) { 'OK' } else { 'FAIL' }
    $dnsMs = $dns.TimeMs
    $dnsDetails = $dns.Details

    $tcpStatus = 'N/A'
    $tcpMs = $null
    $tcpDetails = ''
    $httpStatus = 'N/A'
    $httpCode = ''
    $httpMs = $null
    $httpDetails = ''

    $ping = $null
    if ([string]$Target.Type -eq 'Ping' -or -not $fast) {
        $ping = Invoke-PingProbe -HostName ([string]$Target.Host) -Count $pingCount -TimeoutMs $pingTimeout
    }

    if ([string]$Target.Type -eq 'Web') {
        if ($fast -and -not $dns.Success) {
            $tcpStatus = 'FAIL'
            $httpStatus = 'FAIL'
            $tcpDetails = 'skipped: DNS failed in fast mode'
            $httpDetails = 'skipped: DNS failed in fast mode'
        } else {
            $tcp = Invoke-TcpConnectProbe -HostName ([string]$Target.Host) -Port ([int]$Target.Port) -TimeoutMs $tcpTimeout
            $tcpStatus = if ($tcp.Success) { 'OK' } else { 'FAIL' }
            $tcpMs = $tcp.TimeMs
            $tcpDetails = $tcp.Details

            if ($fast -and -not $tcp.Success) {
                $httpStatus = 'FAIL'
                $httpDetails = 'skipped: TCP failed in fast mode'
            } else {
                $http = Invoke-HttpHeaderProbe -Uri ([string]$Target.Value) -TimeoutMs $httpTimeout
                $httpStatus = if ($http.Success) { 'OK' } else { 'FAIL' }
                $httpCode = $http.Code
                $httpMs = $http.TimeMs
                $httpDetails = $http.Details
            }
        }
    }

    if ([string]$Target.Type -eq 'Ping') {
        $overall = if ($ping.Success) { 'OK' } else { 'FAIL' }
    } else {
        $overall = if ($dnsStatus -eq 'OK' -and $tcpStatus -eq 'OK' -and $httpStatus -eq 'OK') { 'OK' }
                   elseif ($tcpStatus -eq 'OK' -or $httpStatus -eq 'OK') { 'PARTIAL' }
                   else { 'FAIL' }
    }

    $avgRtt = $null
    $minRtt = $null
    $maxRtt = $null
    $loss = $null
    $pingDetails = ''
    if ($ping) {
        $avgRtt = $ping.AverageMs
        $minRtt = $ping.MinimumMs
        $maxRtt = $ping.MaximumMs
        $loss = $ping.LossPercent
        $pingDetails = $ping.Details
    } elseif ($null -ne $tcpMs) {
        # В быстром сравнении ICMP для web-целей не выполняется. В качестве
        # приближённой задержки используется время TCP connect.
        $avgRtt = $tcpMs
        $minRtt = $tcpMs
        $maxRtt = $tcpMs
    }

    $detailsParts = New-Object 'System.Collections.Generic.List[string]'
    if ($dnsDetails) { [void]$detailsParts.Add("DNS: $dnsDetails") }
    if ($tcpDetails -and $tcpStatus -ne 'N/A') { [void]$detailsParts.Add("TCP: $tcpDetails") }
    if ($httpDetails -and $httpStatus -ne 'N/A') { [void]$detailsParts.Add("HTTP/TLS: $httpDetails") }
    if ($pingDetails) { [void]$detailsParts.Add("ICMP: $pingDetails") }
    if ($fast -and [string]$Target.Type -eq 'Web') { [void]$detailsParts.Add('fast mode: RTT по TCP connect') }

    return [PSCustomObject]@{
        Profile = $ProfileName
        Target = [string]$Target.Name
        Host = [string]$Target.Host
        DNS = $dnsStatus
        DnsMs = $dnsMs
        TCP = $tcpStatus
        TcpMs = $tcpMs
        HttpTls = $httpStatus
        HttpCode = $httpCode
        HttpMs = $httpMs
        AvgRttMs = $avgRtt
        MinRttMs = $minRtt
        MaxRttMs = $maxRtt
        LossPercent = $loss
        Status = $overall
        Details = $detailsParts -join ' | '
    }
}

function Find-ZapretStrategyByProfileName {
    param([string]$ProfileName)
    if (-not $ProfileName) { return $null }
    return Get-ZapretStrategies | Where-Object {
        $_.BaseName -eq $ProfileName -or $_.Name -eq $ProfileName -or $_.Name -eq ($ProfileName + '.bat')
    } | Select-Object -First 1
}

function Enter-ZapretStrategyTestMode {
    param([Parameter(Mandatory=$true)][string]$StrategyPath)

    $selected = Get-Item -LiteralPath $StrategyPath -ErrorAction Stop
    $before = Get-ZapretServiceState
    if ($before.WinwsRunning -and -not $before.ServiceInstalled) {
        throw 'Обнаружен ручной запуск winws. Остановите его перед временной проверкой другой стратегии, чтобы не потерять исходную командную строку.'
    }

    $beforeStrategyPath = $null
    if ($before.ServiceInstalled -and $before.Strategy) {
        $beforeStrategy = Find-ZapretStrategyByProfileName -ProfileName ([string]$before.Strategy)
        if ($beforeStrategy) { $beforeStrategyPath = $beforeStrategy.FullName }
    }

    $selectedProfile = $selected.BaseName
    $changed = -not ($before.ServiceInstalled -and $before.Strategy -eq $selectedProfile -and $before.ServiceStatus -eq 'Running')
    if ($changed) {
        try {
            if (-not $before.ServiceInstalled) {
                # Очистка выполняется один раз перед созданием временной службы.
                Remove-ZapretServices
                Enable-TcpTimestamps
            }
            Set-ZapretServiceStrategy -StrategyPath $selected.FullName -CreateIfMissing | Out-Null
            Start-Sleep -Milliseconds 900
        } catch {
            $activationError = $_.Exception.Message
            try {
                if ($before.ServiceInstalled -and $beforeStrategyPath) {
                    Set-ZapretServiceStrategy -StrategyPath $beforeStrategyPath -CreateIfMissing | Out-Null
                    if ($before.ServiceStatus -ne 'Running') {
                        Stop-ZapretServiceForReconfigure
                    }
                } elseif (-not $before.ServiceInstalled) {
                    Remove-ZapretServices
                }
            } catch {}
            throw "Не удалось активировать тестовый профиль. Исходная конфигурация восстановлена при возможности. Причина: $activationError"
        }
    }

    return [PSCustomObject]@{
        SelectedProfile = $selectedProfile
        SelectedStrategyPath = $selected.FullName
        Changed = $changed
        BeforeServiceInstalled = $before.ServiceInstalled
        BeforeServiceStatus = $before.ServiceStatus
        BeforeStrategy = $before.Strategy
        BeforeStrategyPath = $beforeStrategyPath
    }
}

function Exit-ZapretStrategyTestMode {
    param([Parameter(Mandatory=$true)][object]$Session)

    if (-not $Session.Changed) { return 'Профиль уже был активен, восстановление не требовалось.' }

    if ($Session.BeforeServiceInstalled) {
        if (-not $Session.BeforeStrategyPath) {
            throw 'Тест завершён, но предыдущая BAT-стратегия службы не найдена. Выберите нужную стратегию и установите её вручную.'
        }
        Set-ZapretServiceStrategy -StrategyPath ([string]$Session.BeforeStrategyPath) -CreateIfMissing | Out-Null
        if ($Session.BeforeServiceStatus -ne 'Running') {
            Stop-ZapretServiceForReconfigure
        }
        return "Восстановлен профиль: $($Session.BeforeStrategy)"
    }

    Remove-ZapretServices
    return 'Временная служба удалена; исходно zapret не был установлен.'
}

function New-ZapretStrategyComparisonSession {
    $before = Get-ZapretServiceState
    if ($before.WinwsRunning -and -not $before.ServiceInstalled) {
        throw 'Обнаружен ручной запуск winws. Остановите его перед сравнением стратегий, чтобы UI мог безопасно восстановить исходное состояние.'
    }

    $beforeStrategyPath = $null
    if ($before.ServiceInstalled -and $before.Strategy) {
        $strategy = Find-ZapretStrategyByProfileName -ProfileName ([string]$before.Strategy)
        if ($strategy) { $beforeStrategyPath = $strategy.FullName }
    }

    if (-not $before.ServiceInstalled) {
        # Временная служба создаётся один раз при первой стратегии, а не заново
        # для каждого профиля. Здесь удаляются только возможные старые хвосты.
        Remove-ZapretServices
        Enable-TcpTimestamps
    }

    return [PSCustomObject]@{
        BeforeServiceInstalled = $before.ServiceInstalled
        BeforeServiceStatus = $before.ServiceStatus
        BeforeStrategy = $before.Strategy
        BeforeStrategyPath = $beforeStrategyPath
        TemporaryService = -not $before.ServiceInstalled
        ServiceCreated = $false
    }
}

function Set-ZapretComparisonStrategy {
    param(
        [Parameter(Mandatory=$true)][string]$StrategyPath,
        [object]$Session
    )

    # SCM-объект zapret создаётся максимум один раз. Между профилями меняется
    # только ImagePath через `sc config`, затем служба запускается снова.
    $name = Set-ZapretServiceStrategy -StrategyPath $StrategyPath -CreateIfMissing -StartTimeoutSeconds 8 -StabilizationMs 300
    if ($Session) { $Session.ServiceCreated = $true }
    Start-Sleep -Milliseconds 150
    return $name
}

function Restore-ZapretStrategyComparisonSession {
    param([Parameter(Mandatory=$true)][object]$Session)

    if ($Session.BeforeServiceInstalled) {
        if (-not $Session.BeforeStrategyPath) {
            throw 'Исходная служба была установлена, но её BAT-стратегия не найдена. Восстановите нужную службу вручную.'
        }
        Set-ZapretServiceStrategy -StrategyPath ([string]$Session.BeforeStrategyPath) -CreateIfMissing | Out-Null
        if ($Session.BeforeServiceStatus -ne 'Running') {
            Stop-ZapretServiceForReconfigure
        }
        return "Восстановлена исходная стратегия: $($Session.BeforeStrategy)"
    }

    if ($Session.ServiceCreated -or (Get-Service -Name 'zapret' -ErrorAction SilentlyContinue)) {
        Remove-ZapretServices
    }
    return 'Временная служба удалена один раз после завершения всех проверок.'
}

function Get-ZapretStrategyAnalytics {
    param([Parameter(Mandatory=$true)][object[]]$Results)

    $analytics = New-Object 'System.Collections.Generic.List[object]'
    foreach ($group in ($Results | Group-Object Profile)) {
        $allItems = @($group.Group)
        $precisionItems = @($allItems | Where-Object { $_.PSObject.Properties['ValidationStage'] -and $_.ValidationStage -eq 'Precision' })
        $items = if ($precisionItems.Count -gt 0) { $precisionItems } else { $allItems }
        if ($items.Count -eq 0) { continue }

        $ok = @($items | Where-Object Status -eq 'OK').Count
        $partial = @($items | Where-Object Status -eq 'PARTIAL').Count
        $fail = @($items | Where-Object Status -eq 'FAIL').Count
        $total = [Math]::Max(1, $items.Count)
        $availability = [math]::Round((($ok + ($partial * 0.5)) / [double]$total) * 100, 1)

        $rttValues = @($items | Where-Object { $null -ne $_.AvgRttMs } | ForEach-Object { [double]$_.AvgRttMs })
        $lossValues = @($items | Where-Object { $null -ne $_.LossPercent } | ForEach-Object { [double]$_.LossPercent })
        $startupValues = @($allItems | Where-Object { $_.PSObject.Properties['StartupMs'] -and $null -ne $_.StartupMs } | ForEach-Object { [double]$_.StartupMs } | Select-Object -Unique)
        $avgRtt = if ($rttValues.Count -gt 0) { [math]::Round(($rttValues | Measure-Object -Average).Average, 1) } else { $null }
        $avgLoss = if ($lossValues.Count -gt 0) { [math]::Round(($lossValues | Measure-Object -Average).Average, 1) } else { 100 }
        $startupMs = if ($startupValues.Count -gt 0) { [math]::Round(($startupValues | Measure-Object -Average).Average, 0) } else { $null }

        $stabilityParts = New-Object 'System.Collections.Generic.List[double]'
        foreach ($targetGroup in ($items | Group-Object Target)) {
            $statuses = @($targetGroup.Group | ForEach-Object { [string]$_.Status })
            if ($statuses.Count -le 1) { [void]$stabilityParts.Add(50); continue }
            $largest = @($statuses | Group-Object | Sort-Object Count -Descending | Select-Object -First 1)[0].Count
            [void]$stabilityParts.Add(($largest / [double]$statuses.Count) * 100)
        }
        $stability = if ($stabilityParts.Count -gt 0) { [math]::Round(($stabilityParts | Measure-Object -Average).Average, 1) } else { 0 }

        function Get-CriticalAvailability([object[]]$Source, [string]$Pattern) {
            $critical = @($Source | Where-Object { ([string]$_.Target) -match $Pattern -or ([string]$_.Host) -match $Pattern })
            if ($critical.Count -eq 0) { return $null }
            $criticalOk = @($critical | Where-Object Status -eq 'OK').Count
            $criticalPartial = @($critical | Where-Object Status -eq 'PARTIAL').Count
            return [math]::Round((($criticalOk + ($criticalPartial * 0.5)) / [double]$critical.Count) * 100, 0)
        }

        $discord = Get-CriticalAvailability -Source $items -Pattern 'discord|gateway'
        $youtube = Get-CriticalAvailability -Source $items -Pattern 'youtube|googlevideo|youtu'
        $criticalValues = @(@($discord, $youtube) | Where-Object { $null -ne $_ })
        $criticalScore = if ($criticalValues.Count -gt 0) { ($criticalValues | Measure-Object -Average).Average } else { $availability }

        $lossScore = [math]::Max(0, 100 - $avgLoss)
        $latencyScore = if ($null -ne $avgRtt) { [math]::Max(0, 100 - [math]::Min(100, $avgRtt / 2)) } else { 0 }
        $startupScore = if ($null -ne $startupMs) { [math]::Max(0, 100 - [math]::Min(100, $startupMs / 50)) } else { 50 }
        $score = [math]::Round(($availability * 0.45) + ($stability * 0.20) + ($criticalScore * 0.15) + ($lossScore * 0.10) + ($latencyScore * 0.07) + ($startupScore * 0.03), 1)

        [void]$analytics.Add([PSCustomObject]@{
            Strategy = $group.Name
            Stage = if ($precisionItems.Count -gt 0) { 'Точная' } else { 'Быстрая' }
            Probes = $items.Count
            OK = $ok
            Partial = $partial
            Fail = $fail
            SuccessPercent = $availability
            StabilityPercent = $stability
            DiscordPercent = $discord
            YouTubePercent = $youtube
            AvgRttMs = $avgRtt
            AvgLossPercent = $avgLoss
            StartupMs = $startupMs
            Score = $score
        })
    }

    return @($analytics.ToArray() | Sort-Object @{Expression='Score';Descending=$true}, @{Expression='SuccessPercent';Descending=$true}, @{Expression='StabilityPercent';Descending=$true}, @{Expression='Fail';Descending=$false}, @{Expression='AvgRttMs';Descending=$false})
}

function Apply-ZapretStrategyWithRollback {
    param([Parameter(Mandatory=$true)][string]$StrategyPath)

    $selected = Get-Item -LiteralPath $StrategyPath -ErrorAction Stop
    $before = Get-ZapretServiceState
    $beforeStrategyPath = $null
    if ($before.ServiceInstalled -and $before.Strategy) {
        $old = Find-ZapretStrategyByProfileName -ProfileName ([string]$before.Strategy)
        if ($old) { $beforeStrategyPath = $old.FullName }
    }

    Write-ZapretUiLog -Category 'Service' -Message "Применение лучшей стратегии: $($selected.BaseName). Предыдущая: $($before.Strategy)" | Out-Null
    try {
        Set-ZapretServiceStrategy -StrategyPath $selected.FullName -CreateIfMissing | Out-Null
        return [PSCustomObject]@{ Success=$true; Strategy=$selected.BaseName; RolledBack=$false; Message="Стратегия $($selected.BaseName) применена как служба." }
    } catch {
        $reason = $_.Exception.Message
        $rollbackMessage = ''
        try {
            if ($before.ServiceInstalled -and $beforeStrategyPath) {
                Set-ZapretServiceStrategy -StrategyPath $beforeStrategyPath -CreateIfMissing | Out-Null
                if ($before.ServiceStatus -ne 'Running') { Stop-ZapretServiceForReconfigure }
                $rollbackMessage = " Восстановлена стратегия $($before.Strategy)."
            } elseif (-not $before.ServiceInstalled) {
                Remove-ZapretServices
                $rollbackMessage = ' Временная служба удалена.'
            }
        } catch {
            $rollbackMessage = ' Автоматический откат не удался: ' + $_.Exception.Message
        }
        Write-ZapretUiLog -Level 'ERROR' -Category 'Service' -Message "Не удалось применить $($selected.BaseName): $reason.$rollbackMessage" | Out-Null
        throw "Не удалось применить стратегию $($selected.BaseName): $reason.$rollbackMessage"
    }
}

Set-Alias Invoke-ZapretQuickTests Invoke-ZapretTests

Export-ModuleMember -Function * -Alias *
