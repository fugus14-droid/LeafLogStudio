@echo off
setlocal
pushd "%~dp0" || exit /b 1
set "runner="
set "runner_switch="
if defined VIRTUAL_ENV call :probe "%VIRTUAL_ENV%\Scripts\python.exe"
if not defined runner call :probe "%~dp0.venv_plant312\Scripts\python.exe"
if not defined runner call :probe "%~dp0.venv\Scripts\python.exe"
if not defined runner call :probe "%~dp0venv\Scripts\python.exe"
if not defined runner call :probe python
if not defined runner call :probe py -3.12
if defined runner goto run_app
echo Open your existing 64-bit Python 3.12 server environment in VS Code.
echo Then run: python run_codex.py --current-env
popd
pause
exit /b 1

:probe
"%~1" %~2 -c "import importlib.util as u,struct,sys; sys.exit(0 if sys.version_info[:2] == (3,12) and struct.calcsize('P') == 8 and all(u.find_spec(m) for m in ('tensorflow','ultralytics','fastapi','uvicorn','PIL','multipart','scipy')) else 1)" >nul 2>&1
if errorlevel 1 exit /b 1
set "runner=%~1"
set "runner_switch=%~2"
exit /b 0

:run_app
"%runner%" %runner_switch% run_codex.py --current-env %*
set "app_result=%errorlevel%"
popd
if not "%app_result%"=="0" pause
exit /b %app_result%
