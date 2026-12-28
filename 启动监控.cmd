@echo off
setlocal EnableExtensions
set "APP_DIR=%~dp0app"

rem One-time unblock for files downloaded from the internet (Mark-of-the-Web)
if exist "%APP_DIR%\Overlay.ps1:Zone.Identifier" (
    powershell.exe -NoLogo -NoProfile -ExecutionPolicy RemoteSigned -Command "Get-ChildItem -LiteralPath '%APP_DIR%' -Include *.ps1,*.xaml -File | Unblock-File -ErrorAction SilentlyContinue" >nul 2>&1
)

rem Fast path 1: bundled portable Python
if exist "%~dp0python\pythonw.exe" (
    start "" "%~dp0python\pythonw.exe" "%APP_DIR%\watcher.pyw"
    exit /b 0
)

rem Fast path 2: pythonw.exe in PATH (skip Microsoft Store stub)
set "PYTHONW="
for /f "delims=" %%P in ('where pythonw.exe 2^>nul') do (
    echo "%%P" | findstr /I "Microsoft\\WindowsApps" >nul
    if errorlevel 1 (
        if not defined PYTHONW set "PYTHONW=%%P"
    )
)
if defined PYTHONW (
    start "" "%PYTHONW%" "%APP_DIR%\watcher.pyw"
    exit /b 0
)

rem Fallback: universal Python discovery via Start-Monitor.ps1
powershell.exe -NoLogo -NoProfile -ExecutionPolicy RemoteSigned -File "%APP_DIR%\Start-Monitor.ps1"
if errorlevel 1 pause
