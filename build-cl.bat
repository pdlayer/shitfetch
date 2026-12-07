@echo off
setlocal

set "ROOT=%~dp0"
set "TARGET=x86_64-windows-gnu"
set "OPTIMIZE=ReleaseSafe"

:parse
if "%~1"=="" goto build
if /i "%~1"=="x64"     (set "TARGET=x86_64-windows-gnu"  & shift & goto parse)
if /i "%~1"=="x86"     (set "TARGET=x86-windows-gnu"     & shift & goto parse)
if /i "%~1"=="arm64"   (set "TARGET=aarch64-windows-gnu" & shift & goto parse)
if /i "%~1"=="debug"   (set "OPTIMIZE=Debug"             & shift & goto parse)
if /i "%~1"=="release" (set "OPTIMIZE=ReleaseSafe"       & shift & goto parse)
if /i "%~1"=="clean" goto clean
echo build-cl.bat: unknown argument "%~1" 1>&2
echo usage: build-cl.bat [x64^|x86^|arm64] [release^|debug^|clean] 1>&2
exit /b 2

:clean
if exist "%ROOT%zig-out" rmdir /s /q "%ROOT%zig-out"
if exist "%ROOT%.zig-cache" rmdir /s /q "%ROOT%.zig-cache"
echo build-cl.bat: cleaned zig-out and .zig-cache
exit /b 0

:build
cd /d "%ROOT%"
zig build -Dtarget=%TARGET% -Doptimize=%OPTIMIZE%
if errorlevel 1 (
    echo build-cl.bat: build failed. 1>&2
    exit /b 1
)
echo build-cl.bat: %ROOT%zig-out\bin\shitfetch.exe
exit /b 0
