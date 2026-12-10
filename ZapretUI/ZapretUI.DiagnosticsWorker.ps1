param(
    [Parameter(Mandatory=$true)][string]$ModulePath,
    [Parameter(Mandatory=$true)][string]$Root,
    [Parameter(Mandatory=$true)][ValidateSet('Full','System','Current','Selected','Compare')][string]$Operation,
    [string]$StrategyPath,
    [string[]]$StrategyPaths,
    [Parameter(Mandatory=$true)][object]$Queue,
    [Parameter(Mandatory=$true)][hashtable]$State
)

$ErrorActionPreference = 'Stop'
Import-Module $ModulePath -Force
Initialize-ZapretContext -Root $Root | Out-Null
$script:TargetSnapshot = @(Get-ZapretTestTargets)

function Send-Event {
    param([string]$Kind, [hashtable]$Values)
    $payload = [ordered]@{ Kind = $Kind; Timestamp = Get-Date }
    if ($Values) {
        foreach ($key in $Values.Keys) { $payload[$key] = $Values[$key] }
    }
    $Queue.Enqueue([PSCustomObject]$payload)
}

function Test-Cancelled { return [bool]$State.CancelRequested }

function New-FailedProbeResult {
    param([string]$ProfileName, [object]$Target, [string]$Reason)
    return [PSCustomObject]@{
        Profile = $ProfileName
        Target = [string]$Target.Name
        Host = [string]$Target.Host
        DNS = 'N/A'
        DnsMs = $null
        TCP = 'N/A'
        TcpMs = $null
        HttpTls = 'N/A'
        HttpCode = $null
        HttpMs = $null
        AvgRttMs = $null
        MinRttMs = $null
        MaxRttMs = $null
        LossPercent = 100
        Status = 'FAIL'
        Details = $Reason
    }
}

function Invoke-ParallelProfileChecks {
    param(
        [Parameter(Mandatory=$true)][string]$ProfileName,
        [ValidateSet('Full','Fast','Precision')][string]$Mode = 'Full',
        [string]$ValidationStage = 'Current',
        [int]$Round = 0,
        [double]$StartupMs = 0
    )

    $targets = @($script:TargetSnapshot)
    Send-Event 'Log' @{ Message = "Профиль / режим: $ProfileName. Целей: $($targets.Count). Режим: $Mode." }
    Send-Event 'Status' @{ Message = "${ProfileName}: подготовка $($targets.Count) параллельных проверок..." }

    if ($targets.Count -eq 0) {
        Send-Event 'ProfileCompleted' @{ Profile = $ProfileName; Count = 0 }
        return @()
    }

    $maxThreads = [Math]::Min(6, [Math]::Max(1, $targets.Count))
    $pool = [RunspaceFactory]::CreateRunspacePool(1, $maxThreads)
    $pool.Open()
    $tasks = New-Object 'System.Collections.Generic.List[object]'
    $results = New-Object 'System.Collections.Generic.List[object]'

    $probeCode = @'
param($ModulePath, $Root, $Target, $ProfileName, $Mode)
$ErrorActionPreference = 'Stop'
Import-Module $ModulePath -Force
Initialize-ZapretContext -Root $Root | Out-Null
Invoke-ZapretNetworkProbe -Target $Target -ProfileName $ProfileName -Mode $Mode
'@

    try {
        $index = 0
        foreach ($target in $targets) {
            if (Test-Cancelled) { break }
            $index++
            $ps = [PowerShell]::Create()
            $ps.RunspacePool = $pool
            [void]$ps.AddScript($probeCode)
            [void]$ps.AddArgument($ModulePath)
            [void]$ps.AddArgument($Root)
            [void]$ps.AddArgument($target)
            [void]$ps.AddArgument($ProfileName)
            [void]$ps.AddArgument($Mode)
            $async = $ps.BeginInvoke()
            [void]$tasks.Add([PSCustomObject]@{
                PowerShell = $ps
                Async = $async
                Target = $target
                Index = $index
            })
        }

        while ($tasks.Count -gt 0) {
            if (Test-Cancelled) {
                foreach ($task in @($tasks)) {
                    try { $task.PowerShell.Stop() } catch {}
                    try { $task.PowerShell.Dispose() } catch {}
                }
                $tasks.Clear()
                break
            }

            for ($i = $tasks.Count - 1; $i -ge 0; $i--) {
                $task = $tasks[$i]
                if (-not $task.Async.IsCompleted) { continue }

                $result = $null
                try {
                    $output = @($task.PowerShell.EndInvoke($task.Async))
                    if ($output.Count -gt 0) { $result = $output[0] }
                    if (-not $result) { throw 'Проверка не вернула результат.' }
                } catch {
                    $result = New-FailedProbeResult -ProfileName $ProfileName -Target $task.Target -Reason $_.Exception.Message
                } finally {
                    try { $task.PowerShell.Dispose() } catch {}
                }

                $result | Add-Member -NotePropertyName ValidationStage -NotePropertyValue $ValidationStage -Force
                $result | Add-Member -NotePropertyName Round -NotePropertyValue $Round -Force
                $result | Add-Member -NotePropertyName StartupMs -NotePropertyValue $StartupMs -Force
                [void]$results.Add($result)
                Send-Event 'NetworkResult' @{ Data = $result; Completed = $results.Count; Total = $targets.Count; Stage = $ValidationStage; Round = $Round }
                Send-Event 'Log' @{ Message = "[$ProfileName] $($result.Target): $($result.Status), DNS=$($result.DNS) ($($result.DnsMs) ms), TCP=$($result.TCP) ($($result.TcpMs) ms), HTTP/TLS=$($result.HttpTls) code=$($result.HttpCode) ($($result.HttpMs) ms), RTT=$($result.AvgRttMs) ms, loss=$($result.LossPercent)%" }
                $tasks.RemoveAt($i)
            }

            if ($tasks.Count -gt 0) { Start-Sleep -Milliseconds 70 }
        }
    } finally {
        foreach ($task in @($tasks)) {
            try { $task.PowerShell.Stop() } catch {}
            try { $task.PowerShell.Dispose() } catch {}
        }
        try { $pool.Close() } catch {}
        try { $pool.Dispose() } catch {}
    }

    Send-Event 'ProfileCompleted' @{ Profile = $ProfileName; Count = $results.Count }
    return $results.ToArray()
}

$comparisonSession = $null
$selectedSession = $null
$cancelled = $false
$comparisonResults = New-Object 'System.Collections.Generic.List[object]'

try {
    if (Test-Cancelled) { $cancelled = $true }
    else {
    switch ($Operation) {
        'System' {
            Send-Event 'Status' @{ Message = 'Системная диагностика...' }
            foreach ($item in @(Invoke-ZapretDiagnostics)) {
                if (Test-Cancelled) { $cancelled = $true; break }
                Send-Event 'SystemResult' @{ Data = $item }
            }
            Send-Event 'Tab' @{ Index = 2 }
        }

        'Current' {
            $profile = Get-ZapretActiveProfileName
            [void](Invoke-ParallelProfileChecks -ProfileName $profile -Mode Full)
            $cancelled = Test-Cancelled
            Send-Event 'Tab' @{ Index = 0 }
        }

        'Full' {
            Send-Event 'Status' @{ Message = 'Системная диагностика...' }
            foreach ($item in @(Invoke-ZapretDiagnostics)) {
                if (Test-Cancelled) { $cancelled = $true; break }
                Send-Event 'SystemResult' @{ Data = $item }
            }
            if (-not (Test-Cancelled)) {
                $profile = Get-ZapretActiveProfileName
                [void](Invoke-ParallelProfileChecks -ProfileName $profile -Mode Full)
            }
            $cancelled = Test-Cancelled
            Send-Event 'Tab' @{ Index = 0 }
        }

        'Selected' {
            if (-not $StrategyPath) { throw 'Стратегия для проверки не указана.' }
            $selected = Get-Item -LiteralPath $StrategyPath -ErrorAction Stop
            Send-Event 'Status' @{ Message = "Активация стратегии $($selected.BaseName)..." }
            Send-Event 'Log' @{ Message = "=== СТРАТЕГИЯ: $($selected.BaseName) ===" }
            $selectedSession = Enter-ZapretStrategyTestMode -StrategyPath $selected.FullName
            Send-Event 'Log' @{ Message = 'Временная стратегия активирована.' }
            if (-not (Test-Cancelled)) {
                [void](Invoke-ParallelProfileChecks -ProfileName $selected.BaseName -Mode Full)
            }
            $cancelled = Test-Cancelled
            Send-Event 'Tab' @{ Index = 0 }
        }

        'Compare' {
            $allPaths = @($StrategyPaths | Where-Object { $_ })
            $seenHashes = @{}
            $strategyHashes = @{}
            $uniquePaths = New-Object 'System.Collections.Generic.List[string]'
            foreach ($path in $allPaths) {
                $hash = Get-ZapretStrategyFingerprint -Path $path
                $strategyHashes[[IO.Path]::GetFullPath($path)] = $hash
                $profile = [System.IO.Path]::GetFileNameWithoutExtension($path)
                if ($seenHashes.ContainsKey($hash)) {
                    Send-Event 'StrategyDuplicate' @{ Profile=$profile; DuplicateOf=$seenHashes[$hash]; Hash=$hash }
                    Send-Event 'Log' @{ Message="[$profile] Точный дубль стратегии '$($seenHashes[$hash])'; проверка пропущена. SHA-256=$hash" }
                    continue
                }
                $seenHashes[$hash] = $profile
                [void]$uniquePaths.Add($path)
            }
            $paths = @($uniquePaths.ToArray())
            if ($paths.Count -eq 0) { throw ('Стратегии не найдены по маске: ' + (Get-ZapretStrategySearchDescription)) }

            $finalistCount = [Math]::Max(1, [int](Get-ZapretSetting -Name 'ComparisonFinalists'))
            $precisionRounds = [Math]::Max(1, [int](Get-ZapretSetting -Name 'ComparisonPrecisionRounds'))
            $comparisonSession = New-ZapretStrategyComparisonSession

            Send-Event 'ComparisonPhase' @{ Phase='Fast'; Message="Этап 1/2: быстрый проход по $($paths.Count) уникальным стратегиям." }
            Send-Event 'Log' @{ Message="=== ЭТАП 1: БЫСТРАЯ ПРОВЕРКА $($paths.Count) УНИКАЛЬНЫХ СТРАТЕГИЙ ===" }

            $strategyIndex = 0
            foreach ($path in $paths) {
                if (Test-Cancelled) { $cancelled = $true; break }
                $strategyIndex++
                $strategy = Get-Item -LiteralPath $path -ErrorAction Stop
                Send-Event 'StrategyStart' @{ Profile = $strategy.BaseName; Index = $strategyIndex; Total = $paths.Count; Phase='Fast' }
                Send-Event 'Status' @{ Message = "Быстрая проверка $strategyIndex/$($paths.Count): $($strategy.BaseName)" }
                Send-Event 'Log' @{ Message = "=== БЫСТРО $strategyIndex/$($paths.Count): $($strategy.BaseName) ===" }

                try {
                    if ((Get-ZapretStrategyFingerprint $strategy.FullName) -ne $strategyHashes[$strategy.FullName]) { throw 'BAT изменён во время сравнения; результат не учитывается как успешный.' }
                    $startupWatch = [Diagnostics.Stopwatch]::StartNew()
                    Set-ZapretComparisonStrategy -StrategyPath $strategy.FullName -Session $comparisonSession | Out-Null
                    $startupWatch.Stop()
                    if (-not (Test-Cancelled)) {
                        $profileResults = @(Invoke-ParallelProfileChecks -ProfileName $strategy.BaseName -Mode Fast -ValidationStage 'Fast' -Round 0 -StartupMs $startupWatch.ElapsedMilliseconds)
                        foreach ($result in $profileResults) { [void]$comparisonResults.Add($result) }
                    }
                } catch {
                    $reason = $_.Exception.Message
                    Send-Event 'Log' @{ Message = "[$($strategy.BaseName)] Не удалось запустить стратегию: $reason" }
                    foreach ($target in @($script:TargetSnapshot)) {
                        $failed = New-FailedProbeResult -ProfileName $strategy.BaseName -Target $target -Reason ('Стратегия не запущена: ' + $reason)
                        $failed | Add-Member -NotePropertyName ValidationStage -NotePropertyValue 'Fast' -Force
                        $failed | Add-Member -NotePropertyName Round -NotePropertyValue 0 -Force
                        $failed | Add-Member -NotePropertyName StartupMs -NotePropertyValue $null -Force
                        [void]$comparisonResults.Add($failed)
                        Send-Event 'NetworkResult' @{ Data = $failed; Completed = 0; Total = 0; Stage='Fast'; Round=0 }
                    }
                    Send-Event 'ProfileCompleted' @{ Profile = $strategy.BaseName; Count = 0; Stage='Fast' }
                }
            }

            if (-not (Test-Cancelled)) {
                $preliminary = @(Get-ZapretStrategyAnalytics -Results $comparisonResults.ToArray())
                $finalists = @($preliminary | Select-Object -First ([Math]::Min($finalistCount, $preliminary.Count)))
                if ($finalists.Count -gt 0) {
                    $names = ($finalists | ForEach-Object { $_.Strategy }) -join ', '
                    Send-Event 'ComparisonPhase' @{ Phase='Precision'; Message="Этап 2/2: точная проверка $($finalists.Count) финалистов, повторов: $precisionRounds." }
                    Send-Event 'Log' @{ Message="=== ЭТАП 2: ТОЧНАЯ ПРОВЕРКА. ФИНАЛИСТЫ: $names. ПОВТОРОВ: $precisionRounds ===" }

                    $finalistIndex = 0
                    foreach ($finalist in $finalists) {
                        if (Test-Cancelled) { $cancelled = $true; break }
                        $finalistIndex++
                        $strategy = Find-ZapretStrategyByProfileName -ProfileName ([string]$finalist.Strategy)
                        if (-not $strategy) {
                            Send-Event 'Error' @{ Message="Не найден BAT-файл финалиста: $($finalist.Strategy)" }
                            continue
                        }

                        Send-Event 'StrategyStart' @{ Profile=$strategy.BaseName; Index=$finalistIndex; Total=$finalists.Count; Phase='Precision' }
                        Send-Event 'Status' @{ Message="Точная проверка $finalistIndex/$($finalists.Count): $($strategy.BaseName)" }
                        try {
                            if ((Get-ZapretStrategyFingerprint $strategy.FullName) -ne $strategyHashes[$strategy.FullName]) { throw 'BAT изменён во время сравнения; результат не учитывается как успешный.' }
                            $startupWatch = [Diagnostics.Stopwatch]::StartNew()
                            Set-ZapretComparisonStrategy -StrategyPath $strategy.FullName -Session $comparisonSession | Out-Null
                            $startupWatch.Stop()
                            for ($round = 1; $round -le $precisionRounds; $round++) {
                                if (Test-Cancelled) { $cancelled = $true; break }
                                Send-Event 'Log' @{ Message="[$($strategy.BaseName)] Точный повтор $round/$precisionRounds" }
                                $profileResults = @(Invoke-ParallelProfileChecks -ProfileName $strategy.BaseName -Mode Precision -ValidationStage 'Precision' -Round $round -StartupMs $startupWatch.ElapsedMilliseconds)
                                foreach ($result in $profileResults) { [void]$comparisonResults.Add($result) }
                            }
                        } catch {
                            $reason = $_.Exception.Message
                            Send-Event 'Error' @{ Message="Точная проверка $($strategy.BaseName) не выполнена: $reason" }
                            foreach ($target in @($script:TargetSnapshot)) {
                                $failed = New-FailedProbeResult -ProfileName $strategy.BaseName -Target $target -Reason $reason
                                $failed | Add-Member -NotePropertyName ValidationStage -NotePropertyValue 'Precision'
                                $failed | Add-Member -NotePropertyName Round -NotePropertyValue 0
                                $failed | Add-Member -NotePropertyName StartupMs -NotePropertyValue $null
                                [void]$comparisonResults.Add($failed)
                                Send-Event 'NetworkResult' @{ Data=$failed; Completed=0; Total=0; Stage='Precision'; Round=0 }
                            }
                        }
                    }
                }
            }

            $cancelled = (Test-Cancelled) -or $cancelled
            Send-Event 'Tab' @{ Index = 1 }
        }
    }
    }
} catch {
    Send-Event 'Error' @{ Message = $_.Exception.Message }
} finally {
    if ($selectedSession) {
        try {
            $message = Exit-ZapretStrategyTestMode -Session $selectedSession
            Send-Event 'Log' @{ Message = $message }
        } catch {
            Send-Event 'Error' @{ Message = ('Ошибка восстановления профиля: ' + $_.Exception.Message) }
        }
    }

    if ($comparisonSession) {
        try {
            $message = Restore-ZapretStrategyComparisonSession -Session $comparisonSession
            Send-Event 'Log' @{ Message = $message }
        } catch {
            Send-Event 'Error' @{ Message = ('Ошибка восстановления конфигурации: ' + $_.Exception.Message) }
        }
    }

    Send-Event 'Completed' @{
        Operation = $Operation
        Cancelled = ([bool]$cancelled -or [bool]$State.CancelRequested)
        Message = if ([bool]$cancelled -or [bool]$State.CancelRequested) { 'Проверка остановлена пользователем.' } else { 'Проверка завершена.' }
    }
}
