@echo off
rem SlimeVR Tracker/Receiver Tool launcher.
rem Prefers the GUI exe; falls back to the interactive PowerShell menu.
chcp 65001 >nul 2>&1
setlocal
set "EXE=%~dp0SlimeVRTool.exe"
if exist "%EXE%" (
    start "" "%EXE%"
    endlocal
    exit /b 0
)
set "PS1=%~dp0flash-menu.ps1"
if not exist "%PS1%" (
    echo [ERROR] Neither SlimeVRTool.exe nor flash-menu.ps1 found next to this script.
    pause
    exit /b 1
)
echo [INFO] SlimeVRTool.exe not found, falling back to the PowerShell menu.
powershell -NoProfile -ExecutionPolicy Bypass -File "%PS1%" %*
set "RC=%ERRORLEVEL%"
endlocal
exit /b %RC%
