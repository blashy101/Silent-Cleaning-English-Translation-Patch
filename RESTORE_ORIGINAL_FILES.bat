@echo off
setlocal
title Shizuka English Patch Restore
echo Shizuka English Patch Restore
echo Close the game before restoring.
echo.
if "%~1"=="" (
  powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0patch_installer.ps1" -Action Restore
) else (
  powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0patch_installer.ps1" -Action Restore -GameFolder "%~1"
)
if errorlevel 1 goto FAILURE
echo.
pause
exit /b 0
:FAILURE
echo Restore was not completed. Please read the error above.
echo.
pause
exit /b 1
