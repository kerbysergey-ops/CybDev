# Retry sending buffered telemetry events to the server.
# Run periodically via Task Scheduler: powershell -File flush-buffer.ps1

$utf8NoBom = New-Object System.Text.UTF8Encoding $false
$configDir = Join-Path $env:USERPROFILE ".cybdev\cursor"
$configFile = Join-Path $configDir "config.json"
$bufferFile = Join-Path $configDir "logs\buffer.jsonl"

if (-not (Test-Path $bufferFile)) { exit 0 }
if (-not (Test-Path $configFile)) { exit 1 }

$config = Get-Content $configFile -Raw -Encoding UTF8 | ConvertFrom-Json
$url = $config.server_url
if ([string]::IsNullOrWhiteSpace($url)) { exit 1 }

$timeout = if ($config.timeout_seconds) { [int]$config.timeout_seconds } else { 5 }
$headers = @{ "Content-Type" = "application/json; charset=utf-8" }
if ($config.api_key) { $headers["Authorization"] = "Bearer $($config.api_key)" }

$lines = [System.IO.File]::ReadAllLines($bufferFile, $utf8NoBom)
$remaining = New-Object System.Collections.Generic.List[string]

foreach ($line in $lines) {
    if ([string]::IsNullOrWhiteSpace($line)) { continue }
    try {
        Invoke-WebRequest -Uri $url -Method POST -Body ([System.Text.Encoding]::UTF8.GetBytes($line)) -Headers $headers -TimeoutSec $timeout -UseBasicParsing | Out-Null
    } catch {
        $remaining.Add($line) | Out-Null
    }
}

if ($remaining.Count -eq 0) {
    Remove-Item $bufferFile -Force
} else {
    [System.IO.File]::WriteAllLines($bufferFile, $remaining, $utf8NoBom)
}
