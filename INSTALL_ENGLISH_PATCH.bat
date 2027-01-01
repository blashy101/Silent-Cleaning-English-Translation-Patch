@echo off
setlocal
title Shizuka English Patch Installer
echo Shizuka English Patch Installer
echo Close the game before installing.
echo.
if "%~1"=="" (
  powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0patch_installer.ps1" -Action Install
) else (
  powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0patch_installer.ps1" -Action Install -GameFolder "%~1"
)
if errorlevel 1 goto FAILURE
echo.
pause
exit /b 0
:FAILURE
echo Installation was not completed. Please read the error above.
echo.
pause
exit /b 1
