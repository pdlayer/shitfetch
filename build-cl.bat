@echo off
rem ---------------------------------------------------------------------------
rem build-cl.bat - build shitfetch with the Microsoft C/C++ compiler (cl.exe).
rem
rem   build-cl.bat                 release build, x64
rem   build-cl.bat debug           debug build (/Od /Zi, keeps the .pdb)
rem   build-cl.bat x86|arm64       32-bit x86 / ARM64 target
rem   build-cl.bat clean           remove the build directory
rem
rem Deliberately does NOT use vcvarsall.bat / vsdevcmd.bat: they query the
rem registry, never report failure through errorlevel, and swallow their own
rem diagnostics. Visual Studio is found with vswhere.exe, then the newest MSVC
rem toolset and the newest Windows SDK are picked straight off the disk, and
rem cl.exe is addressed by full path. Works from cmd, PowerShell or Explorer
rem with no developer prompt. Result: build\shitfetch.exe.
rem ---------------------------------------------------------------------------
setlocal

set "ROOT=%~dp0"
set "ARCH=x64"
set "CONFIG=release"

:parse
if "%~1"=="" goto parsed
if /i "%~1"=="x64"     (set "ARCH=x64"     & shift & goto parse)
if /i "%~1"=="x86"     (set "ARCH=x86"     & shift & goto parse)
if /i "%~1"=="arm64"   (set "ARCH=arm64"   & shift & goto parse)
if /i "%~1"=="debug"   (set "CONFIG=debug" & shift & goto parse)
if /i "%~1"=="release" (set "CONFIG=release" & shift & goto parse)
if /i "%~1"=="clean" goto clean
echo build-cl.bat: unknown argument "%~1" 1>&2
echo usage: build-cl.bat [x64^|x86^|arm64] [release^|debug^|clean] 1>&2
exit /b 2

:clean
if exist "%ROOT%build" rmdir /s /q "%ROOT%build"
echo build-cl.bat: removed %ROOT%build
exit /b 0

:parsed
rem --- locate Visual Studio -------------------------------------------------
set "VSWHERE=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe"
if not exist "%VSWHERE%" set "VSWHERE=%ProgramFiles%\Microsoft Visual Studio\Installer\vswhere.exe"

set "VSROOT="
if exist "%VSWHERE%" (
    for /f "usebackq delims=" %%i in (`"%VSWHERE%" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath 2^>nul`) do set "VSROOT=%%i"
)
if defined VSROOT goto have_vs
echo build-cl.bat: no Visual Studio with the C++ workload found. 1>&2
exit /b 1

:have_vs
rem --- newest MSVC toolset --------------------------------------------------
set "TOOLS=%VSROOT%\VC\Tools\MSVC"
set "MSVCVER="
for /f "delims=" %%d in ('dir /b /ad /o-n "%TOOLS%" 2^>nul') do if not defined MSVCVER set "MSVCVER=%%d"
if defined MSVCVER goto have_toolset
echo build-cl.bat: no MSVC toolset under %TOOLS% 1>&2
exit /b 1

:have_toolset
rem --- newest Windows SDK ---------------------------------------------------
set "KITS=%ProgramFiles(x86)%\Windows Kits\10"
set "SDKVER="
for /f "delims=" %%d in ('dir /b /ad /o-n "%KITS%\Include" 2^>nul') do if not defined SDKVER set "SDKVER=%%d"
if defined SDKVER goto have_sdk
echo build-cl.bat: no Windows SDK under %KITS%\Include 1>&2
exit /b 1

:have_sdk
set "TOOLSET=%TOOLS%\%MSVCVER%"
set "CL_EXE=%TOOLSET%\bin\Hostx64\%ARCH%\cl.exe"
if exist "%CL_EXE%" goto have_cl
echo build-cl.bat: %CL_EXE% not found 1>&2
exit /b 1

:have_cl
echo build-cl.bat: MSVC %MSVCVER%, SDK %SDKVER%, target %ARCH% %CONFIG%

rem --- flags ----------------------------------------------------------------
rem /utf-8 is mandatory: the built-in logos carry non-ASCII glyphs and MSVC
rem would otherwise decode the sources as ANSI and mangle them.
set "COMMON=/nologo /std:c11 /W3 /utf-8 /D_CRT_SECURE_NO_WARNINGS /D_CRT_NONSTDC_NO_WARNINGS"
set "OPTFLAGS=/O2 /DNDEBUG"
if /i "%CONFIG%"=="debug" set "OPTFLAGS=/Od /Zi /D_DEBUG"

set INCS="/I%TOOLSET%\include" "/I%KITS%\Include\%SDKVER%\ucrt" "/I%KITS%\Include\%SDKVER%\um" "/I%KITS%\Include\%SDKVER%\shared"
set LIBDIRS="/LIBPATH:%TOOLSET%\lib\%ARCH%" "/LIBPATH:%KITS%\Lib\%SDKVER%\ucrt\%ARCH%" "/LIBPATH:%KITS%\Lib\%SDKVER%\um\%ARCH%"
set "LINKFLAGS=/link %LIBDIRS% user32.lib iphlpapi.lib advapi32.lib ws2_32.lib"
if /i "%CONFIG%"=="debug" set "LINKFLAGS=%LINKFLAGS% /DEBUG"

set "SRCS=..\sf.c ..\sfdetect.c ..\sfdetectpkgs.c ..\sfdetectrpm.c ..\sfdetectgpu.c"
set "SRCS=%SRCS% ..\sfdetectdisk.c ..\sfdetectdisplay.c ..\sflogo.c ..\sfrender.c"
set "SRCS=%SRCS% ..\sfconfig.c ..\sfutil.c ..\sfansi.c ..\sfcolor.c ..\sfspin.c"

if not exist "%ROOT%build" mkdir "%ROOT%build"
cd /d "%ROOT%build"
if errorlevel 1 (
    echo build-cl.bat: cannot enter %ROOT%build 1>&2
    exit /b 1
)

"%CL_EXE%" %COMMON% %OPTFLAGS% /Fe:shitfetch.exe %INCS% %SRCS% %LINKFLAGS%
if errorlevel 1 (
    echo build-cl.bat: build failed. 1>&2
    exit /b 1
)

echo build-cl.bat: %ROOT%build\shitfetch.exe
exit /b 0
