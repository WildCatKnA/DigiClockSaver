@echo off
rem Build the native no-LCL Win32 screensaver (.scr) on Windows.
cd /d "%~dp0"
fpc -Mobjfpc -O2 -Sh -WG -Fi.. -odigiClockSaver.scr digiClockSaver_native.lpr
if errorlevel 1 exit /b 1
echo Built: digiClockSaver.scr
