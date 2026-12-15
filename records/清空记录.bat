@echo off
chcp 65001 >nul
cd /d "%~dp0"
echo.
echo 清空对局记录（请先关闭游戏！）
echo.
choice /c YN /m "确认清空"
if errorlevel 2 goto :eof
rem 保留表头，让「记录对局」保持开启
> runs.tsv echo RA1	1	0
echo window.ICONS = {};> records.js
echo window.RECORDS = [];>> records.js
echo.
echo 已清空。下次进入游戏会从零开始记录。
pause
