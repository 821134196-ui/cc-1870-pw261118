@echo off
rem Frame scan: synthesis + latch check (Yosys).
rem Fails if any latch is inferred or the design does not check cleanly.
setlocal
set HERE=%~dp0
yosys -p "read_verilog %HERE%rtl\frame_scan.v; hierarchy -top frame_scan; proc; opt; check -assert; select -assert-none t:$_DLATCH_* t:$dlatch %%d; synth -top frame_scan; stat"
exit /b %errorlevel%
