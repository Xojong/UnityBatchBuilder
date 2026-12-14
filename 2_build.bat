@echo off
rem Build with settings.json (run 1_setup first). Optional argument: SVN revision to build (default: latest).
rem Keep this file ASCII only. Messages come from tools\Build.ps1 (UTF-8).
setlocal
title Build
set "BB_ROOT=%~dp0"
set "BB_REV=%~1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path $env:BB_ROOT 'tools\Build.ps1'), [Text.Encoding]::UTF8))) $env:BB_REV"
echo.
pause
