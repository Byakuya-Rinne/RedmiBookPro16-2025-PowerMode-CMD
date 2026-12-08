@echo off
net session >nul 2>&1
if %errorlevel% neq 0 (
    powershell -NoProfile -Command "Start-Process cmd -Verb RunAs -ArgumentList '/c %~f0'"
    exit
)
:menu
cls
set CURNOTE=未知
for /f %%i in ('powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Get-ChargeLimit.ps1"') do set CURCODE=%%i
if "%CURCODE%"=="0" set CURNOTE=100%%（养护关闭）
if "%CURCODE%"=="1" set CURNOTE=80%%
if "%CURCODE%"=="4" set CURNOTE=未知档(勿用)
if "%CURCODE%"=="5" set CURNOTE=70%%
if "%CURCODE%"=="6" set CURNOTE=60%%
if "%CURCODE%"=="7" set CURNOTE=50%%
if "%CURCODE%"=="8" set CURNOTE=40%%
echo ============================================
echo       小米笔记本 养护充电（最大充电电量）
echo ============================================
echo   当前充电上限: %CURNOTE%
echo ============================================
echo     1. 100%%  （关闭养护，充满）
echo     2.  80%%  （推荐）
echo     3.  70%%
echo     4.  60%%
echo     5.  50%%
echo     6.  40%%
echo --------------------------------------------
echo     0. 退出
echo ============================================
set /p choice=请输入编号后回车:
if "%choice%"=="1" goto Off
if "%choice%"=="2" goto P80
if "%choice%"=="3" goto P70
if "%choice%"=="4" goto P60
if "%choice%"=="5" goto P50
if "%choice%"=="6" goto P40
if "%choice%"=="0" exit
goto menu

:Off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Set-ChargeLimit.ps1" Off
goto menu
:P80
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Set-ChargeLimit.ps1" P80
goto menu
:P70
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Set-ChargeLimit.ps1" P70
goto menu
:P60
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Set-ChargeLimit.ps1" P60
goto menu
:P50
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Set-ChargeLimit.ps1" P50
goto menu
:P40
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Set-ChargeLimit.ps1" P40
goto menu
