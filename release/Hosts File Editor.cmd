@echo off
rem Hosts File Editor - double-click to start it.
rem Each time, this makes (or refreshes) the Hosts File Editor shortcut in this folder and in the Start menu,
rem then starts Hosts File Editor from it. After the first run you can use the shortcut, the Start menu or
rem a pinned taskbar button instead: they start Hosts File Editor without a console window.
rem The execution-policy bypass applies to Hosts File Editor's own run only; no Windows settings are changed.
rem If Hosts File Editor doesn't open, run   "Hosts File Editor.cmd" debug   to start it in this window and see any errors.
setlocal
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if /i "%~1"=="debug" (
    "%PS%" -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0Hosts-File-Editor.ps1"
    pause
    exit /b
)
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0New-HostsFileEditorShortcut.ps1" -Launch
if errorlevel 1 pause
