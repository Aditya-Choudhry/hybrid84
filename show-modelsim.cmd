@echo off
setlocal
set "HYBRID84_ROOT=%~dp0"
set "HYBRID84_BATCH=0"
set "view=-gui"
if /i "%~1"=="/batch" (
    set "HYBRID84_BATCH=1"
    set "view=-c"
)
set "sim=C:\intelFPGA\18.1\modelsim_ase\win32aloem\vsim.exe"
if not exist "%sim%" (
    echo ModelSim executable missing at "%sim%"
    exit /b 1
)
set "rundir=%~dp0build\modelsim-mesh-%HYBRID84_BATCH%"
if not exist "%rundir%" mkdir "%rundir%"
pushd "%rundir%" || exit /b 1
"%sim%" %view% -l mesh-transcript.log -do "do [file join $env(HYBRID84_ROOT) tools modelsim_mesh.do]"
set "rc=%errorlevel%"
popd
exit /b %rc%
