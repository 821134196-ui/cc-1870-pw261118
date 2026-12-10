@echo off
rem Frame scan: self-checking simulation (Icarus Verilog).
rem Run from anywhere; files are resolved relative to this script.
setlocal
set HERE=%~dp0
if exist "%HERE%sim" goto have_sim
mkdir "%HERE%sim"
:have_sim
iverilog -g2012 -o "%HERE%sim\tb_frame_scan.vvp" ^
    "%HERE%rtl\frame_scan.v" "%HERE%tb\tb_frame_scan.v"
if errorlevel 1 exit /b 1
cd /d "%HERE%"
vvp sim\tb_frame_scan.vvp
exit /b %errorlevel%
