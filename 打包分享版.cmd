@echo off
chcp 65001 >nul
setlocal EnableExtensions
powershell.exe -NoLogo -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0app\Build-Release.ps1"
if errorlevel 1 (
    pause
    exit /b 1
)
echo.
pause
