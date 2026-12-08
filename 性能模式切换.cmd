@echo off
net session >nul 2>&1
if %errorlevel% neq 0 (
    powershell -NoProfile -Command "Start-Process cmd -Verb RunAs -ArgumentList '/c %~f0'"
    exit
)
:menu
cls
set CURNOTE=未知
for /f %%i in ('powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Get-PerfMode.ps1"') do set CURCODE=%%i
if "%CURCODE%"=="4" set CURNOTE=狂暴模式（插电）
if "%CURCODE%"=="9" set CURNOTE=智能模式
if "%CURCODE%"=="2" set CURNOTE=静谧模式
if "%CURCODE%"=="3" set CURNOTE=极速模式（离电）
if "%CURCODE%"=="10" set CURNOTE=省电模式（离电）
echo ============================================
echo         小米笔记本 性能模式切换
echo ============================================
echo   当前模式: %CURNOTE%
echo ============================================
echo   [插电状态]
echo     1. 狂暴模式
echo     2. 智能模式
echo     3. 静谧模式
echo   [离电状态]
echo     4. 极速模式
echo     5. 智能模式
echo     6. 省电模式
echo --------------------------------------------
echo     0. 退出
echo ============================================
set /p choice=请输入编号后回车:
if "%choice%"=="1" goto Furious
if "%choice%"=="2" goto Smart
if "%choice%"=="3" goto Quiet
if "%choice%"=="4" goto Turbo
if "%choice%"=="5" goto Smart
if "%choice%"=="6" goto Saver
if "%choice%"=="0" exit
goto menu

:Furious
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Set-PerfMode.ps1" Furious
goto menu
:Smart
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Set-PerfMode.ps1" Smart
goto menu
:Quiet
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Set-PerfMode.ps1" Quiet
goto menu
:Turbo
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Set-PerfMode.ps1" Turbo
goto menu
:Saver
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Set-PerfMode.ps1" Saver
goto menu
