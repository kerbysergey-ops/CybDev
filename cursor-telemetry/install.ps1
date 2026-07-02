# CybDev Cursor Telemetry — interactive installer
# Usage:
#   Double-click install.bat
#   powershell -ExecutionPolicy Bypass -File install.ps1
#   powershell -ExecutionPolicy Bypass -File install.ps1 -ServerUrl "http://host:8765/api/telemetry" -ApiKey "key" -Author "Иван"

param(
    [string]$ServerUrl = "",
    [string]$ApiKey = "",
    [string]$Author = "",
    [string]$AuthorId = "",
    [switch]$Silent,
    [switch]$SkipServerTest
)

$ErrorActionPreference = "Stop"
$utf8NoBom = New-Object System.Text.UTF8Encoding $false

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$sourceHook = Join-Path $scriptDir "hooks\cybdev-telemetry.ps1"
$sourceExtension = Join-Path $scriptDir "extension"
$flushScript = Join-Path $scriptDir "flush-buffer.ps1"
$configExample = Join-Path $scriptDir "config\config.example.json"

$targetDir = Join-Path $env:USERPROFILE ".cybdev\cursor"
$targetHookDir = Join-Path $targetDir "hooks"
$targetHook = Join-Path $targetHookDir "cybdev-telemetry.ps1"
$targetFlush = Join-Path $targetDir "flush-buffer.ps1"
$targetConfig = Join-Path $targetDir "config.json"
$cursorHooksFile = Join-Path $env:USERPROFILE ".cursor\hooks.json"
$extensionTarget = Join-Path $env:USERPROFILE ".cursor\extensions\cybdev.cybdev-telemetry-0.1.0"
$taskName = "CybDevTelemetryFlush"

function Write-Step([string]$Text) {
    Write-Host ""
    Write-Host "==> $Text" -ForegroundColor Cyan
}

function Read-InputWithDefault {
    param([string]$Prompt, [string]$Default = "")
    if ($Default) {
        $value = Read-Host "$Prompt [$Default]"
        if ([string]::IsNullOrWhiteSpace($value)) { return $Default }
        return $value.Trim()
    }
    return (Read-Host $Prompt).Trim()
}

function Test-ServerReachable {
    param([string]$Url, [string]$Key)

    if ([string]::IsNullOrWhiteSpace($Url)) { return $false }

    try {
        $healthUrl = $Url -replace '/api/telemetry$', '/health'
        $headers = @{}
        if ($Key) { $headers["Authorization"] = "Bearer $Key" }
        $resp = Invoke-WebRequest -Uri $healthUrl -Headers $headers -TimeoutSec 5 -UseBasicParsing
        return ($resp.StatusCode -eq 200)
    } catch {
        return $false
    }
}

function Save-Config {
    param([hashtable]$Settings)

    $config = [ordered]@{
        server_url = $Settings.ServerUrl
        api_key = $Settings.ApiKey
        author = $Settings.Author
        author_id = $Settings.AuthorId
        send_prompt_text = $true
        max_prompt_chars = 10000
        timeout_seconds = 3
    }

    $json = $config | ConvertTo-Json -Depth 5
    [System.IO.File]::WriteAllText($targetConfig, $json, $utf8NoBom)
}

function Install-Hooks {
    $hookCommand = "powershell -NoProfile -ExecutionPolicy Bypass -File `"$targetHook`""

    $cybdevHooks = @{
        sessionStart = @(@{ command = $hookCommand })
        beforeSubmitPrompt = @(@{ command = $hookCommand })
        afterFileEdit = @(@{ command = $hookCommand })
        stop = @(@{ command = $hookCommand })
    }

    if (Test-Path $cursorHooksFile) {
        $existing = Get-Content $cursorHooksFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if (-not $existing.version) { $existing | Add-Member -NotePropertyName version -NotePropertyValue 1 -Force }
        if (-not $existing.hooks) { $existing | Add-Member -NotePropertyName hooks -NotePropertyValue ([PSCustomObject]@{}) -Force }

        foreach ($event in $cybdevHooks.Keys) {
            $entries = @()
            if ($existing.hooks.$event) {
                $entries = @($existing.hooks.$event | Where-Object {
                    $_.command -notlike "*cybdev-telemetry.ps1*"
                })
            }
            $entries += $cybdevHooks[$event]
            $existing.hooks | Add-Member -NotePropertyName $event -NotePropertyValue $entries -Force
        }

        $json = $existing | ConvertTo-Json -Depth 10
        [System.IO.File]::WriteAllText($cursorHooksFile, $json, $utf8NoBom)
    } else {
        $newHooks = [ordered]@{
            version = 1
            hooks = $cybdevHooks
        }
        $json = $newHooks | ConvertTo-Json -Depth 10
        [System.IO.File]::WriteAllText($cursorHooksFile, $json, $utf8NoBom)
    }
}

function Register-FlushTask {
    if (-not (Test-Path $targetFlush)) { return }

    $existing = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
    if ($existing) {
        Unregister-ScheduledTask -TaskName $taskName -Confirm:$false
    }

    $action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$targetFlush`""
    $trigger = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(2) -RepetitionInterval (New-TimeSpan -Minutes 5) -RepetitionDuration ([TimeSpan]::MaxValue)
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
    $principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive -RunLevel Limited

    Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Settings $settings -Principal $principal -Description "CybDev: retry sending buffered Cursor telemetry" | Out-Null
}

function Install-Extension {
    if (-not (Test-Path $sourceExtension)) {
        Write-Host "  Extension source not found, skipping."
        return
    }

    if (Test-Path $extensionTarget) {
        Remove-Item $extensionTarget -Recurse -Force
    }
    New-Item -ItemType Directory -Path $extensionTarget -Force | Out-Null
    Copy-Item -Path (Join-Path $sourceExtension "*") -Destination $extensionTarget -Recurse -Force
    Write-Host "  Extension: $extensionTarget"
}

# --- Main ---

Clear-Host
Write-Host "========================================" -ForegroundColor Green
Write-Host "  CybDev Cursor Telemetry - Installer" -ForegroundColor Green
Write-Host "========================================" -ForegroundColor Green
Write-Host "Computer: $env:COMPUTERNAME"
Write-Host "User:     $env:USERNAME"

if (-not (Test-Path $sourceHook)) {
    Write-Error "Hook script not found: $sourceHook"
}

$defaultAuthor = $env:USERNAME
$defaultAuthorId = $env:USERNAME

if (-not $Silent) {
    Write-Step "Configuration"
    Write-Host "Enter connection settings for the telemetry server."
    Write-Host "Press Enter to keep the default value shown in [brackets]."

    if (-not $ServerUrl) {
        $ServerUrl = Read-InputWithDefault -Prompt "Server URL" -Default "http://192.168.1.100:8765/api/telemetry"
    }
    if (-not $ApiKey) {
        $ApiKey = Read-Host "API key (from server .env CYBDEV_API_KEY)"
    }
    if (-not $Author) {
        $Author = Read-InputWithDefault -Prompt "Your name (author)" -Default $defaultAuthor
    }
    if (-not $AuthorId) {
        $AuthorId = Read-InputWithDefault -Prompt "Author ID (login)" -Default $defaultAuthorId
    }
} else {
    if (-not $Author) { $Author = $defaultAuthor }
    if (-not $AuthorId) { $AuthorId = $defaultAuthorId }
}

if ([string]::IsNullOrWhiteSpace($ServerUrl)) {
    Write-Error "Server URL is required."
}

Write-Step "Installing files"
New-Item -ItemType Directory -Path $targetHookDir -Force | Out-Null
Copy-Item -Path $sourceHook -Destination $targetHook -Force
if (Test-Path $flushScript) {
    Copy-Item -Path $flushScript -Destination $targetFlush -Force
}
Write-Host "  Hook:   $targetHook"
Write-Host "  Config: $targetConfig"

Save-Config -Settings @{
    ServerUrl = $ServerUrl
    ApiKey = $ApiKey
    Author = $Author
    AuthorId = $AuthorId
}

Write-Step "Registering Cursor hooks"
Install-Hooks
Write-Host "  Updated: $cursorHooksFile"

Write-Step "Installing status bar extension"
Install-Extension

Write-Step "Scheduling buffer retry (every 5 min)"
try {
    Register-FlushTask
    Write-Host "  Task registered: $taskName"
} catch {
    Write-Host "  Warning: could not create scheduled task: $($_.Exception.Message)" -ForegroundColor Yellow
}

if (-not $SkipServerTest) {
    Write-Step "Testing server connection"
    if (Test-ServerReachable -Url $ServerUrl -Key $ApiKey) {
        Write-Host "  Server is reachable." -ForegroundColor Green
    } else {
        Write-Host "  Server not reachable now - events will be buffered locally." -ForegroundColor Yellow
    }
}

Write-Host ""
Write-Host "========================================" -ForegroundColor Green
Write-Host "  Installation complete!" -ForegroundColor Green
Write-Host "========================================" -ForegroundColor Green
Write-Host ""
Write-Host "  Author:  $Author ($AuthorId)"
Write-Host "  Server:  $ServerUrl"
Write-Host "  Config:  $targetConfig"
Write-Host ""
Write-Host "  >> Restart Cursor to activate hooks and status bar <<" -ForegroundColor Yellow
Write-Host ""

if (-not $Silent) {
    Read-Host "Press Enter to exit"
}
