@echo off
rem Project Dessert x86: build the USB image on Windows. Python 3.8+ is all it needs; when it is missing, this offers to
rem download and install it (python.org's installer, signature checked, for this user only: no administrator rights).
rem   build.cmd                 menu      build.cmd --standard      build.cmd --looper --data-size 8      build.cmd --help
rem   build.cmd --text          the menu without the window
rem With no options it opens a window (tools\build_window.ps1); that calls this file again with options.
rem Runs tools\build_windows.py, which does what ./build.sh does on Linux/macOS.
setlocal
cd /d "%~dp0"
set "PYVER=3.14.6"
rem Started by a double-click in Explorer: keep the window open at the end, so the messages can be read.
set "PAUSE_AT_END="
echo %cmdcmdline% | find /i "%~nx0" >nul && set "PAUSE_AT_END=1"

if defined DESSERT_BUILD_WINDOW set "PAUSE_AT_END="

if "%~1"=="--has-python" call :find_python & goto :has_python
if "%~1"=="--setup-python" goto :setup_python
if not "%~1"=="" goto :text
if defined PAUSE_AT_END set "DESSERT_HIDE_CONSOLE=1"
powershell -NoProfile -ExecutionPolicy Bypass -STA -File tools\build_window.ps1
rem 3: no window here (an old or cut-down Windows). Anything else that is not 0 went wrong before a window was there.
if errorlevel 1 goto :text
exit /b 0

:text
call :find_python
if defined PY goto :run

echo.
echo  Project Dessert x86 needs Python 3 to build the USB image, and this PC does not have it yet.
echo.
echo  I can download and install it for you:
echo    - Python %PYVER% from python.org (about 30 MB)
echo    - only for your Windows user: no administrator rights needed
echo    - it does not change anything else on this PC
echo.
choice /c YN /m " Download and install Python now"
if errorlevel 2 goto :manual
call :install_python || goto :manual
call :find_python
if defined PY (
  echo.
  echo  Python is ready. Starting the Project Dessert x86 build...
  echo.
  goto :run
)
echo.
echo  Python was installed, but this window cannot see it yet.
echo  Close this window and run build.cmd again.
goto :fail

:manual
echo.
echo  No problem. To install Python yourself:
echo    1. Open https://www.python.org/downloads/ and download Python 3.
echo    2. In the installer, tick "Add python.exe to PATH", then click "Install Now".
echo    3. Run build.cmd again.
goto :fail

:run
%PY% tools\build_windows.py %*
set "RC=%errorlevel%"
goto :end

:fail
set "RC=1"
:end
if defined PAUSE_AT_END (
  echo.
  pause
)
exit /b %RC%


:has_python
if defined PY exit /b 0
exit /b 1

:setup_python
call :install_python || exit /b 1
call :find_python
if defined PY exit /b 0
echo ERROR: Python was installed, but it cannot be found yet. Close this window and open build.cmd again.
exit /b 1


:find_python
rem Sets PY to a Python 3.8+ that really runs: the launcher, python on PATH, or a per-user install this window's PATH does not
rem know yet (right after :install_python). The Microsoft Store's "python" alias only prints a message and fails, so it is skipped.
set "PY="
call :try_python py -3 && exit /b 0
call :try_python python && exit /b 0
call :try_python "%LOCALAPPDATA%\Programs\Python\Launcher\py.exe" -3 && exit /b 0
for /d %%d in ("%LOCALAPPDATA%\Programs\Python\Python3*") do call :try_python "%%d\python.exe" && exit /b 0
exit /b 1

:try_python
%* -c "import sys; sys.exit(0 if sys.version_info >= (3, 8) else 1)" >nul 2>nul || exit /b 1
set PY=%*
exit /b 0


:install_python
set "PYEXE=%TEMP%\dessert86-python-%PYVER%-amd64.exe"
set "PYURL=https://www.python.org/ftp/python/%PYVER%/python-%PYVER%-amd64.exe"
echo.
echo  Downloading Python %PYVER% from python.org...
del "%PYEXE%" >nul 2>nul
where curl >nul 2>nul
if not errorlevel 1 (
  curl -fL --progress-bar -o "%PYEXE%" "%PYURL%"
) else (
  powershell -NoProfile -ExecutionPolicy Bypass -Command "$ProgressPreference='SilentlyContinue'; Invoke-WebRequest -UseBasicParsing -Uri $env:PYURL -OutFile $env:PYEXE"
)
if not exist "%PYEXE%" (
  echo.
  echo  The download did not work. Check the internet connection and try again.
  exit /b 1
)
rem Only run an installer signed by the Python Software Foundation (Windows checks the signature).
powershell -NoProfile -ExecutionPolicy Bypass -Command "$s = Get-AuthenticodeSignature -LiteralPath $env:PYEXE; if ($s.Status -ne 'Valid' -or $s.SignerCertificate.Subject -notmatch 'Python Software Foundation') { exit 1 }"
if errorlevel 1 (
  echo.
  echo  The downloaded file is not signed by the Python Software Foundation, so it was deleted and not run.
  del "%PYEXE%" >nul 2>nul
  exit /b 1
)
echo  Installing Python %PYVER% (a small progress window opens; this takes about a minute)...
"%PYEXE%" /passive InstallAllUsers=0 InstallLauncherAllUsers=0 Include_launcher=1 PrependPath=1 Include_test=0 Include_doc=0
set "INSTALL_RC=%errorlevel%"
del "%PYEXE%" >nul 2>nul
if not "%INSTALL_RC%"=="0" (
  echo.
  echo  The Python installer stopped with code %INSTALL_RC%.
  exit /b 1
)
exit /b 0
