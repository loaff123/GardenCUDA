@echo off
setlocal
cd /d "%~dp0"
if not exist ".venv\Scripts\python.exe" (
  py -3.11 -m venv --without-pip --system-site-packages .venv || exit /b 1
)
".venv\Scripts\python.exe" -B -X utf8 -u benchmark.py %*
exit /b %errorlevel%
