@echo off
setlocal
pushd "%~dp0" || exit /b 1
wsl.exe -d Ubuntu-24.04 -- python3 tools/test_rtl.py
if errorlevel 1 goto finish
wsl.exe -d Ubuntu-24.04 -- python3 tools/test_simt.py
if errorlevel 1 goto finish
wsl.exe -d Ubuntu-24.04 -- python3 tools/bench.py
if errorlevel 1 goto finish
wsl.exe -d Ubuntu-24.04 -- python3 tools/test_mx.py
:finish
set "test_status=%errorlevel%"
popd
pause
exit /b %test_status%
