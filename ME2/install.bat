@echo off
chcp 65001 >nul
if not exist "%~dp0tools\ua-me2.ps1" (
  echo Розпакуйте архів повністю й запустіть install.bat з розпакованої папки.
  pause
  exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\ua-me2.ps1" -Action install
if "%errorlevel%"=="1" pause
