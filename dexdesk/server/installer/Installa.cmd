@echo off
rem DexDesk Server - doppio clic per installare (chiede i permessi di amministratore)
net session >nul 2>&1
if %errorlevel% neq 0 (
  powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
  exit /b
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0installa.ps1"
pause
