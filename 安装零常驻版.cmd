@echo off
net session >nul 2>&1
if %errorlevel% neq 0 (
    powershell -NoProfile -Command "Start-Process cmd -Verb RunAs -ArgumentList '/c %~f0'"
    exit
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Setup-EventMode.ps1"
echo.
pause
