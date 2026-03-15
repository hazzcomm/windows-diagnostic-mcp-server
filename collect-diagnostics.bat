@echo off
echo Running IT Support Diagnostics...
echo.
powershell.exe -ExecutionPolicy Bypass -File "%~dp0collect-diagnostics.ps1"
echo.
pause
