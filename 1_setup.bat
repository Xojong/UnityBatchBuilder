@echo off
rem Build settings (interactive): original project, build target, build copy (mirror), output folder, name -> settings.json
rem Keep this file ASCII only. Messages come from tools\Setup.ps1 (UTF-8).
setlocal
title Build Setup
set "BB_ROOT=%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path $env:BB_ROOT 'tools\Setup.ps1'), [Text.Encoding]::UTF8)))"
echo.
pause
