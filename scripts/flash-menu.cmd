@echo off
rem SlimeVR Tracker quick flash menu (interactive). Chinese UI lives in flash-menu.ps1.
chcp 65001 >nul 2>&1
setlocal
set "PS1=%~dp0flash-menu.ps1"
if not exist "%PS1%" (
    echo [ERROR] flash-menu.ps1 not found next to this script.
    pause
    exit /b 1
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%PS1%" %*
set "RC=%ERRORLEVEL%"
endlocal
exit /b %RC%