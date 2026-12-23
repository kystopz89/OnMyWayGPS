@echo off
rem Double-click to build the walk grid with roads (gen_navgrid.py). Extra options can be typed after the name in a Command Prompt,
rem for example:  Run-NavGrid.bat --check-only
setlocal
cd /d "%~dp0"
if not exist out mkdir out

call :findpy
if defined PY goto run

echo Python 3 is not installed on this PC (the "python" command Windows has is only a
echo shortcut to the Microsoft Store). The probe needs Python 3. It's free and safe to install.
echo.
where winget >nul 2>nul
if errorlevel 1 goto manual
choice /c YN /m "Install Python 3.12 now with winget (Windows' own installer)"
if errorlevel 2 goto manual
winget install --id Python.Python.3.12 -e --source winget --accept-package-agreements --accept-source-agreements
rem (a new install isn't on this window's PATH yet: look where winget puts it)
for /d %%D in ("%LOCALAPPDATA%\Programs\Python\Python3*") do if exist "%%D\python.exe" set "PY="%%D\python.exe""
if defined PY goto run
call :findpy
if defined PY goto run
echo.
echo Python was installed, but this window can't see it yet. Close this window and double-click
echo Run-NavGrid.bat again.
goto end

:manual
echo To install it yourself:
echo   1. Go to https://www.python.org/downloads/ and download Python 3.
echo   2. In the installer, tick "Add python.exe to PATH", then Install Now.
echo   3. Double-click Run-NavGrid.bat again.
echo Python 3 is not installed on this PC.> out\gen_navgrid_output.txt
goto end

:run
%PY% gen_navgrid.py %*
echo.
echo Done. The output is in "%~dp0out".
goto end

rem Sets PY to a Python 3 that really runs (not the Microsoft Store shortcut).
:findpy
set "PY="
py -3 -c "import sys" >nul 2>nul && (set "PY=py -3" & exit /b)
python -c "import sys; sys.exit(0 if sys.version_info[0]==3 else 1)" >nul 2>nul && (set "PY=python" & exit /b)
exit /b

:end
echo.
pause
