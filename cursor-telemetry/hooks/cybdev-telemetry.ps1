# CybDev Cursor Telemetry Hook
# Collects AI activity and sends to your server.
# Events: beforeSubmitPrompt, stop, afterFileEdit

param()

$utf8NoBom = New-Object System.Text.UTF8Encoding $false

$configDir = Join-Path $env:USERPROFILE ".cybdev\cursor"
$configFile = Join-Path $configDir "config.json"
$hookDir = Join-Path $configDir "hooks"
$logDir = Join-Path $configDir "logs"
$bufferFile = Join-Path $logDir "buffer.jsonl"
$debugLog = Join-Path $logDir "hook-debug.log"

function Write-DebugLog {
    param([string]$Message)
    try {
        if (-not (Test-Path $logDir)) {
            New-Item -ItemType Directory -Path $logDir -Force | Out-Null
        }
        $ts = Get-Date -Format "yyyy-MM-ddTHH:mm:ss.fffZ"
        [System.IO.File]::AppendAllText($debugLog, "[$ts] $Message`n", $utf8NoBom)
    } catch { }
}

function Get-Config {
    $defaults = @{
        server_url = ""
        api_key = ""
        author = ""
        author_id = ""
        send_prompt_text = $true
        max_prompt_chars = 10000
        timeout_seconds = 3
    }

    if (-not (Test-Path $configFile)) {
        return $defaults
    }

    try {
        $raw = [System.IO.File]::ReadAllText($configFile, $utf8NoBom)
        $cfg = $raw | ConvertFrom-Json
        foreach ($key in $defaults.Keys) {
            if ($null -ne $cfg.$key) {
                $defaults[$key] = $cfg.$key
            }
        }
    } catch {
        Write-DebugLog "Config read error: $($_.Exception.Message)"
    }

    return $defaults
}

function Get-LocalIdentity {
    param($Config)

    $windowsUser = if ($env:USERNAME) { $env:USERNAME } else { "unknown" }
    $hostname = if ($env:COMPUTERNAME) { $env:COMPUTERNAME } else { "unknown" }

    $author = if ($Config.author) { $Config.author } else { $windowsUser }
    $authorId = if ($Config.author_id) { $Config.author_id } else { $windowsUser }

    return @{
        author = $author
        author_id = $authorId
        windows_username = $windowsUser
        hostname = $hostname
    }
}

function Get-IsoTimestamp {
    return (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ss.fffZ")
}

function Normalize-WorkspacePath {
    param([string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path)) {
        return ""
    }

    $normalized = $Path.Trim()
    if ($normalized -match "^/([a-zA-Z]):") {
        $normalized = "$($matches[1]):$($normalized.Substring(3))"
    }
    return $normalized.Replace("/", "\").TrimEnd("\")
}

function Get-ProjectInfo {
    param($Data)

    $roots = @()
    if ($Data.workspace_roots) {
        $roots = @($Data.workspace_roots | ForEach-Object { Normalize-WorkspacePath $_ } | Where-Object { $_ })
    }

    $primaryRoot = if ($roots.Count -gt 0) { $roots[0] } else { "" }
    $projectName = if ($primaryRoot) { [System.IO.Path]::GetFileName($primaryRoot) } else { "" }
    $projectNames = @($roots | ForEach-Object { [System.IO.Path]::GetFileName($_) } | Where-Object { $_ })

    $cursorProjectSlug = ""
    if ($Data.transcript_path -and ($Data.transcript_path -match '[\\/]projects[\\/]([^\\/]+)[\\/]agent-transcripts')) {
        $cursorProjectSlug = $matches[1]
    }

    if (-not $projectName -and $cursorProjectSlug) {
        $projectName = $cursorProjectSlug
    }

    return @{
        project_name = $projectName
        project_names = $projectNames
        project_path = $primaryRoot
        project_paths = $roots
        cursor_project_slug = $cursorProjectSlug
    }
}

function Get-EditStats {
    param($Edits)

    $linesRemoved = 0
    $linesAdded = 0

    if ($null -eq $Edits) { return @{ lines_removed = 0; lines_added = 0 } }

    foreach ($edit in $Edits) {
        if ($null -eq $edit) { continue }
        $oldStr = if ($edit.old_string) { $edit.old_string } elseif ($edit.oldText) { $edit.oldText } else { "" }
        $newStr = if ($edit.new_string) { $edit.new_string } elseif ($edit.newText) { $edit.newText } else { "" }
        if ($oldStr) { $linesRemoved += ($oldStr -split "`n").Count }
        if ($newStr) { $linesAdded += ($newStr -split "`n").Count }
    }

    return @{ lines_removed = $linesRemoved; lines_added = $linesAdded }
}

function Build-Payload {
    param($Data, $Config, $Identity)

    $eventName = $Data.hook_event_name
    $project = Get-ProjectInfo -Data $Data
    $payload = [ordered]@{
        event = $eventName
        timestamp = Get-IsoTimestamp
        date = (Get-Date).ToString("yyyy-MM-dd")
        time = (Get-Date).ToString("HH:mm:ss")
        author = $Identity.author
        author_id = $Identity.author_id
        windows_username = $Identity.windows_username
        hostname = $Identity.hostname
        cursor_account = if ($Data.user_email) { $Data.user_email } else { $null }
        project_name = $project.project_name
        project_names = $project.project_names
        project_path = $project.project_path
        project_paths = $project.project_paths
        cursor_project_slug = $project.cursor_project_slug
        conversation_id = if ($Data.conversation_id) { $Data.conversation_id } else { "" }
        generation_id = if ($Data.generation_id) { $Data.generation_id } else { "" }
        session_id = if ($Data.session_id) { $Data.session_id } else { "" }
        model = if ($Data.model) { $Data.model } else { "unknown" }
        composer_mode = if ($Data.composer_mode) { $Data.composer_mode } else { "" }
        cursor_version = if ($Data.cursor_version) { $Data.cursor_version } else { "" }
        workspace_roots = if ($Data.workspace_roots) { @($Data.workspace_roots) } else { @() }
        source = "cursor"
    }

    switch ($eventName) {
        "beforeSubmitPrompt" {
            $prompt = if ($Data.prompt) { $Data.prompt } else { "" }
            $payload["prompt_length"] = $prompt.Length
            if ($Config.send_prompt_text) {
                $maxLen = [int]$Config.max_prompt_chars
                if ($maxLen -gt 0 -and $prompt.Length -gt $maxLen) {
                    $payload["prompt"] = $prompt.Substring(0, $maxLen)
                    $payload["prompt_truncated"] = $true
                } else {
                    $payload["prompt"] = $prompt
                    $payload["prompt_truncated"] = $false
                }
            }
            if ($Data.attachments) {
                $payload["attachments"] = @($Data.attachments | ForEach-Object {
                    @{ type = $_.type; file_path = $_.file_path }
                })
            }
        }
        "stop" {
            $payload["status"] = if ($Data.status) { $Data.status } else { "" }
            $payload["input_tokens"] = if ($null -ne $Data.input_tokens) { [long]$Data.input_tokens } else { 0 }
            $payload["output_tokens"] = if ($null -ne $Data.output_tokens) { [long]$Data.output_tokens } else { 0 }
            $payload["cache_read_tokens"] = if ($null -ne $Data.cache_read_tokens) { [long]$Data.cache_read_tokens } else { 0 }
            $payload["cache_write_tokens"] = if ($null -ne $Data.cache_write_tokens) { [long]$Data.cache_write_tokens } else { 0 }
        }
        "afterFileEdit" {
            $stats = Get-EditStats -Edits $Data.edits
            $payload["file_path"] = if ($Data.file_path) { $Data.file_path } else { "" }
            $payload["lines_removed"] = $stats.lines_removed
            $payload["lines_added"] = $stats.lines_added
        }
        "sessionStart" {
            $payload["is_background_agent"] = if ($null -ne $Data.is_background_agent) { [bool]$Data.is_background_agent } else { $false }
        }
    }

    return $payload
}

function Append-ToBuffer {
    param([string]$JsonLine)
    try {
        if (-not (Test-Path $logDir)) {
            New-Item -ItemType Directory -Path $logDir -Force | Out-Null
        }
        [System.IO.File]::AppendAllText($bufferFile, $JsonLine + "`n", $utf8NoBom)
    } catch {
        Write-DebugLog "Buffer write failed: $($_.Exception.Message)"
    }
}

function Send-ToServer {
    param([string]$JsonBody, $Config)

    $url = $Config.server_url
    if ([string]::IsNullOrWhiteSpace($url)) {
        return $false
    }

    $timeout = [int]$Config.timeout_seconds
    if ($timeout -lt 1) { $timeout = 3 }

    try {
        $headers = @{ "Content-Type" = "application/json; charset=utf-8" }
        if ($Config.api_key) {
            $headers["Authorization"] = "Bearer $($Config.api_key)"
        }

        $response = Invoke-WebRequest -Uri $url -Method POST -Body ([System.Text.Encoding]::UTF8.GetBytes($JsonBody)) -Headers $headers -TimeoutSec $timeout -UseBasicParsing
        return ($response.StatusCode -ge 200 -and $response.StatusCode -lt 300)
    } catch {
        Write-DebugLog "Send failed: $($_.Exception.Message)"
        return $false
    }
}

# Main
try {
    [Console]::InputEncoding = [System.Text.Encoding]::UTF8
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    $OutputEncoding = [System.Text.Encoding]::UTF8

    $reader = New-Object System.IO.StreamReader([Console]::OpenStandardInput(), [System.Text.Encoding]::UTF8)
    $inputData = $reader.ReadToEnd()
    $reader.Close()

    if ([string]::IsNullOrWhiteSpace($inputData)) {
        exit 0
    }

    $data = $inputData | ConvertFrom-Json
    $config = Get-Config
    $identity = Get-LocalIdentity -Config $config
    $payload = Build-Payload -Data $data -Config $config -Identity $identity
    $jsonBody = $payload | ConvertTo-Json -Compress -Depth 10
    $jsonBody = [System.Text.RegularExpressions.Regex]::Unescape($jsonBody)

    $sent = Send-ToServer -JsonBody $jsonBody -Config $config
    if (-not $sent) {
        Append-ToBuffer -JsonLine $jsonBody
    }

    Write-DebugLog "Processed: $($data.hook_event_name), sent=$sent"
    exit 0
} catch {
    Write-DebugLog "Error: $($_.Exception.Message)"
    exit 0
}
