@echo off
setlocal
rem Let Windows PowerShell 5.1 load its own built-in modules.
set "PSModulePath="
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0Windows-Setup.ps1"
set "setupExit=%ERRORLEVEL%"
if not "%setupExit%"=="0" echo RoutePilot setup failed. See the error above and INSTALLATION.md.
pause
exit /b %setupExit%
