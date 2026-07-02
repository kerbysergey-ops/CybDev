@echo off
chcp 65001 >nul
title CybDev Cursor Telemetry — Silent Install
cd /d "%~dp0"

if "%~4"=="" (
    echo Usage: install-silent.bat SERVER_URL API_KEY "Author Name" author_id
    echo Example: install-silent.bat http://192.168.1.100:8765/api/telemetry mykey "Иван Петров" ivan.p
    exit /b 1
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" -Silent -ServerUrl "%~1" -ApiKey "%~2" -Author "%~3" -AuthorId "%~4"
exit /b %ERRORLEVEL%
