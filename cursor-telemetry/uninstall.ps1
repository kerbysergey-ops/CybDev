# Uninstall CybDev Cursor Telemetry from this machine.
# Usage: powershell -ExecutionPolicy Bypass -File uninstall.ps1

param([switch]$Silent)

$ErrorActionPreference = "Stop"
$utf8NoBom = New-Object System.Text.UTF8Encoding $false

$targetDir = Join-Path $env:USERPROFILE ".cybdev\cursor"
$targetHook = Join-Path $targetDir "hooks\cybdev-telemetry.ps1"
$cursorHooksFile = Join-Path $env:USERPROFILE ".cursor\hooks.json"
$extensionTarget = Join-Path $env:USERPROFILE ".cursor\extensions\cybdev.cybdev-telemetry-0.1.0"
$taskName = "CybDevTelemetryFlush"

Write-Host "CybDev Cursor Telemetry - Uninstaller" -ForegroundColor Yellow

if (Test-Path $cursorHooksFile) {
    $existing = Get-Content $cursorHooksFile -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($existing.hooks) {
        foreach ($prop in @($existing.hooks.PSObject.Properties)) {
            $eventName = $prop.Name
            $filtered = @($prop.Value | Where-Object { $_.command -notlike "*cybdev-telemetry.ps1*" })
            if ($filtered.Count -eq 0) {
                $existing.hooks.PSObject.Properties.Remove($eventName)
            } else {
                $existing.hooks | Add-Member -NotePropertyName $eventName -NotePropertyValue $filtered -Force
            }
        }
        $json = $existing | ConvertTo-Json -Depth 10
        [System.IO.File]::WriteAllText($cursorHooksFile, $json, $utf8NoBom)
        Write-Host "Removed CybDev hooks from $cursorHooksFile"
    }
}

$task = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
if ($task) {
    Unregister-ScheduledTask -TaskName $taskName -Confirm:$false
    Write-Host "Removed scheduled task: $taskName"
}

if (Test-Path $targetHook) {
    Remove-Item $targetHook -Force
    Write-Host "Removed hook script"
}

if (Test-Path $extensionTarget) {
    Remove-Item $extensionTarget -Recurse -Force
    Write-Host "Removed extension: $extensionTarget"
}

Write-Host "Done. Restart Cursor." -ForegroundColor Green
Write-Host "Config and logs kept at: $targetDir"

if (-not $Silent) {
    Read-Host "Press Enter to exit"
}
