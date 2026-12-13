@echo off
rem ProxSpace2 launcher
rem   ProxSpace2.cmd                  interactive shell, starting in the pm3 workspace
rem   ProxSpace2.cmd -c "commands"    run commands in the current directory
rem   ProxSpace2.cmd script.sh [args] run a script in the current directory
setlocal
set "PS2_ROOT=%~dp0"
set "PS2_ROOT=%PS2_ROOT:~0,-1%"
set "PS2_BASH=%PS2_ROOT%\msys2\usr\bin\bash.exe"

if not exist "%PS2_BASH%" (
    echo ProxSpace2: no msys2 folder next to %~nx0 1>&2
    exit /b 1
)

set "MSYSTEM=UCRT64"
set "MSYS2_PATH_TYPE=minimal"
rem the workspace is HOME; it exists before the first start, so MSYS2's
rem first-start scripts (already run when the bundle was built) are skipped
set "HOME=%PS2_ROOT%\pm3"
if not exist "%HOME%" mkdir "%HOME%"

if "%~1"=="" (
    cd /d "%HOME%"
    "%PS2_BASH%" --login -i
) else (
    set "CHERE_INVOKING=1"
    "%PS2_BASH%" --login %*
)
exit /b %ERRORLEVEL%
