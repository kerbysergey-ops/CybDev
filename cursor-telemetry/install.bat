@echo off
chcp 65001 >nul
title CybDev Cursor Telemetry — Installer
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1"
exit /b %ERRORLEVEL%
