[CmdletBinding()]
param(
    [switch]$Elevated
)

$ErrorActionPreference = 'Stop'
$uiDirectory = $PSScriptRoot
$projectRoot = [System.IO.Path]::GetFullPath((Join-Path $uiDirectory '..'))
$mainScript = Join-Path $uiDirectory 'ZapretUI.ps1'

function Test-LauncherAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal -ArgumentList $identity
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Show-StartupError {
    param([string]$Message)
    try {
        Add-Type -AssemblyName PresentationFramework
        [System.Windows.MessageBox]::Show(
            "Zapret UI не удалось запустить.`n`n$Message",
            'Zapret UI — ошибка запуска',
            [System.Windows.MessageBoxButton]::OK,
            [System.Windows.MessageBoxImage]::Error
        ) | Out-Null
    } catch {
        try {
            Add-Type -AssemblyName System.Windows.Forms
            [System.Windows.Forms.MessageBox]::Show(
                "Zapret UI не удалось запустить.`r`n`r`n$Message",
                'Zapret UI — ошибка запуска',
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Error
            ) | Out-Null
        } catch {}
    }
}

try {
    if (-not (Test-Path -LiteralPath $mainScript -PathType Leaf)) {
        throw "Не найден основной файл: $mainScript"
    }

    if (-not (Test-LauncherAdministrator)) {
        if ($Elevated) {
            throw 'Не удалось получить права администратора.'
        }

        $scriptArg = '"' + $PSCommandPath.Replace('"', '\"') + '"'
        $arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File $scriptArg -Elevated"
        Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -ArgumentList $arguments -Verb RunAs -WindowStyle Hidden -ErrorAction Stop | Out-Null
        exit 0
    }

    Set-Location -LiteralPath $uiDirectory
    & $mainScript -Root $projectRoot
} catch {
    $details = $_.Exception.Message
    if ($_.InvocationInfo -and $_.InvocationInfo.PositionMessage) {
        $details += "`n`n" + $_.InvocationInfo.PositionMessage
    }
    Show-StartupError -Message $details
    exit 1
}
