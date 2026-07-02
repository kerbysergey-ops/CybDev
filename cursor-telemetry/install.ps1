# Install CybDev Cursor Telemetry on this machine.
# Run once per workstation: powershell -ExecutionPolicy Bypass -File install.ps1

$ErrorActionPreference = "Stop"
$utf8NoBom = New-Object System.Text.UTF8Encoding $false

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$sourceHook = Join-Path $scriptDir "hooks\cybdev-telemetry.ps1"
$configExample = Join-Path $scriptDir "config\config.example.json"

$targetDir = Join-Path $env:USERPROFILE ".cybdev\cursor"
$targetHookDir = Join-Path $targetDir "hooks"
$targetHook = Join-Path $targetHookDir "cybdev-telemetry.ps1"
$targetConfig = Join-Path $targetDir "config.json"
$cursorHooksFile = Join-Path $env:USERPROFILE ".cursor\hooks.json"

if (-not (Test-Path $sourceHook)) {
    Write-Error "Hook script not found: $sourceHook"
}

New-Item -ItemType Directory -Path $targetHookDir -Force | Out-Null
Copy-Item -Path $sourceHook -Destination $targetHook -Force

if (-not (Test-Path $targetConfig)) {
    Copy-Item -Path $configExample -Destination $targetConfig -Force
    Write-Host "Created config: $targetConfig"
    Write-Host "Edit server_url and author before use."
} else {
    Write-Host "Config already exists: $targetConfig"
}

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

Write-Host "Installed hook to: $targetHook"
Write-Host "Updated: $cursorHooksFile"
Write-Host "Restart Cursor to apply hooks."
