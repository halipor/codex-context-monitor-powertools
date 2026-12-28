@echo off
chcp 65001 >nul
setlocal EnableExtensions
set "APP_DIR=%~dp0app"
if exist "%APP_DIR%\Overlay.ps1:Zone.Identifier" (
    powershell.exe -NoLogo -NoProfile -ExecutionPolicy RemoteSigned -Command "Get-ChildItem -LiteralPath '%APP_DIR%' -Include *.ps1,*.xaml -File | Unblock-File -ErrorAction SilentlyContinue" >nul 2>&1
)
powershell.exe -NoLogo -NoProfile -ExecutionPolicy RemoteSigned -File "%APP_DIR%\Start-Monitor.ps1" -EnableAutoStart
if errorlevel 1 (
    pause
    exit /b 1
)
timeout /t 2 >nul
