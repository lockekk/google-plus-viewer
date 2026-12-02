@echo off
setlocal enabledelayedexpansion

:: Google+ Archive Viewer Build & Task Runner (Windows). macOS / Linux: run_task.sh.
::
::   run_task.bat            menu
::   run_task.bat <task>     one task, e.g. run_task.bat test, run_task.bat pack

cd /d "%~dp0"

set "INTERACTIVE=1"
if not "%~1"=="" (
    set "INTERACTIVE=0"
    set "choice=%~1"
    call :Dispatch
    exit /b !errorlevel!
)

:Menu
cls
echo ==================================================
echo      Google+ Archive Viewer Build ^& Task Runner
echo ==================================================
echo   1)  Build ^& Run (Release)
echo   1d) Run (Debug, hot reload)
echo   1n) Run the last build (no build)
echo   2)  Clean (flutter clean ^& pub get)
echo   3)  Test (flutter test ^& dart analyze)
echo   4)  Build Windows Release
echo   5)  Windows Pack (portable ZIP, installer when Inno Setup 6 is installed)
echo   q)  Quit
echo.
set /p choice="Select a task (1, 1d, 1n, 2-5 or q): "

call :Dispatch
set "TASK_STATUS=!errorlevel!"
if "!TASK_STATUS!"=="2" exit /b 0
if not "!TASK_STATUS!"=="0" echo Task failed with exit code !TASK_STATUS!.
pause
goto Menu

:Dispatch
if /i "%choice%"=="1" (
    call :RunRelease
    exit /b !errorlevel!
)
if /i "%choice%"=="run" (
    call :RunRelease
    exit /b !errorlevel!
)
if /i "%choice%"=="1d" (
    call :RunDebug
    exit /b !errorlevel!
)
if /i "%choice%"=="debug" (
    call :RunDebug
    exit /b !errorlevel!
)
if /i "%choice%"=="1n" (
    call :RunLastBuild
    exit /b !errorlevel!
)
if /i "%choice%"=="launch" (
    call :RunLastBuild
    exit /b !errorlevel!
)
if /i "%choice%"=="2" (
    call :Clean
    exit /b !errorlevel!
)
if /i "%choice%"=="clean" (
    call :Clean
    exit /b !errorlevel!
)
if /i "%choice%"=="3" (
    call :Test
    exit /b !errorlevel!
)
if /i "%choice%"=="test" (
    call :Test
    exit /b !errorlevel!
)
if /i "%choice%"=="4" (
    call :BuildRelease
    exit /b !errorlevel!
)
if /i "%choice%"=="build" (
    call :BuildRelease
    exit /b !errorlevel!
)
if /i "%choice%"=="5" (
    call :Pack
    exit /b !errorlevel!
)
if /i "%choice%"=="pack" (
    call :Pack
    exit /b !errorlevel!
)
if /i "%choice%"=="package" (
    call :Pack
    exit /b !errorlevel!
)
if /i "%choice%"=="q" exit /b 2
if /i "%choice%"=="quit" exit /b 2
if /i "%choice%"=="exit" exit /b 2

echo Invalid selection: %choice%
exit /b 1

:RunRelease
call :SetupEnv
if errorlevel 1 exit /b 1
echo --- BUILDING ^& RUNNING WINDOWS (RELEASE) ---
call :ResetIconFonts
call flutter run -d windows --release
if errorlevel 1 (
    echo Build or run failed.
    exit /b 1
)
exit /b 0

:RunDebug
call :SetupEnv
if errorlevel 1 exit /b 1
echo --- RUNNING WINDOWS (DEBUG, hot reload with r) ---
call flutter run -d windows
if errorlevel 1 (
    echo Run failed.
    exit /b 1
)
exit /b 0

:RunLastBuild
if not exist "build\windows\x64\runner\Release\google-plus-viewer.exe" (
    echo No release build at build\windows\x64\runner\Release\google-plus-viewer.exe. Build one first ^(1 or 4^).
    exit /b 1
)
echo --- RUNNING THE LAST BUILD (NO BUILD) ---
"build\windows\x64\runner\Release\google-plus-viewer.exe"
exit /b 0

:Clean
echo --- CLEANING PROJECT ---
call flutter clean
if errorlevel 1 exit /b 1
call flutter pub get
if errorlevel 1 exit /b 1
echo Clean complete.
exit /b 0

:Test
echo --- TESTS AND ANALYZER ---
call flutter test
if errorlevel 1 (
    echo Tests failed.
    exit /b 1
)
call dart analyze lib test bin tool
if errorlevel 1 (
    echo Analyzer found problems.
    exit /b 1
)
exit /b 0

:BuildRelease
call :SetupEnv
if errorlevel 1 exit /b 1
echo --- BUILDING WINDOWS (RELEASE) ---
call :ResetIconFonts
call flutter build windows --release
if errorlevel 1 (
    echo Windows release build failed.
    exit /b 1
)
echo Build complete. Output at build\windows\x64\runner\Release\
exit /b 0

:: Clean release build, Visual C++ runtime copied in, portable ZIP and (with
:: Inno Setup 6) an installer in dist\. See windows\packaging\build_windows.ps1.
:Pack
call :SetupEnv
if errorlevel 1 exit /b 1
echo --- WINDOWS PACK (ZIP ^& INSTALLER WHEN AVAILABLE) ---
powershell -NoProfile -ExecutionPolicy Bypass -File "windows\packaging\build_windows.ps1"
if errorlevel 1 (
    echo Packaging failed.
    exit /b 1
)
echo Packages are in dist\
exit /b 0

:: The asset target that tree-shakes icon fonts doesn't notice a Dart-only
:: change, so a newly used icon was left out of the font and drew blank.
:: Dropping its stamp makes every build subset the fonts again.
:ResetIconFonts
if exist ".dart_tool\flutter_build" for /d %%d in (".dart_tool\flutter_build\*") do if exist "%%d\release_bundle_windows-x64_assets.stamp" del /q "%%d\release_bundle_windows-x64_assets.stamp"
exit /b 0

:SetupEnv
where flutter >nul 2>nul
if errorlevel 1 (
    echo Error: flutter not found in PATH.
    exit /b 1
)

where cl >nul 2>nul
if not errorlevel 1 exit /b 0

echo --- INITIALIZING VISUAL STUDIO BUILD ENVIRONMENT ---
set "VS_PATH="
set "VSWHERE=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe"
:: Ask for the MSVC x64 compiler, not a workload, and look at every product.
:: Flutter's own check takes the IDE's NativeDesktop workload or Build
:: Tools' VCTools one, and needs this component with either, so any install
:: `flutter build windows` accepts is found. Without -products *, vswhere
:: skips Build Tools.
if exist "%VSWHERE%" (
    for /f "usebackq tokens=*" %%i in (`"%VSWHERE%" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath`) do (
        set "VS_PATH=%%i"
    )
)

if not defined VS_PATH (
    echo Error: no Visual Studio or Build Tools with the MSVC x64 C++ tools was found.
    echo Install "Desktop development with C++" in Visual Studio, or the C++ build tools workload in Build Tools.
    exit /b 1
)

if not exist "!VS_PATH!\VC\Auxiliary\Build\vcvars64.bat" (
    echo Error: vcvars64.bat not found under !VS_PATH!.
    exit /b 1
)

:: Put vswhere on PATH so VsDevCmd.bat's internal bare "vswhere.exe" lookup
:: resolves; otherwise vcvars64 leaks "'vswhere.exe' is not recognized" to stderr.
set "PATH=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer;%PATH%"
call "!VS_PATH!\VC\Auxiliary\Build\vcvars64.bat" >nul
where cl >nul 2>nul
if errorlevel 1 (
    echo Error: failed to initialize MSVC command-line tools.
    exit /b 1
)
exit /b 0
