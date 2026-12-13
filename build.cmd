@echo off
rem Project Dessert x86: build the USB image on Windows without WSL or Docker (Python 3.8+ from python.org is all it needs).
rem   build.cmd                 menu      build.cmd --standard      build.cmd --looper --data-size 8      build.cmd --help
rem Runs tools\build_windows.py, which does what ./build.sh does on Linux/macOS.
setlocal
cd /d "%~dp0"
where py >nul 2>nul && (py -3 tools\build_windows.py %* & goto :end)
where python >nul 2>nul && (python tools\build_windows.py %* & goto :end)
echo Python 3 is needed: install it from https://www.python.org/downloads/ (tick "Add python.exe to PATH"), then run build.cmd again.
exit /b 1
:end
exit /b %errorlevel%
