@echo off
chcp 65001 >nul
if not exist "%~dp0tools\ua-me2.ps1" (
  echo Розпакуйте архів повністю й запустіть uninstall.bat з розпакованої папки.
  pause
  exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\ua-me2.ps1" -Action uninstall
if "%errorlevel%"=="1" pause
