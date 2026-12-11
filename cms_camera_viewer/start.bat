@echo off
chcp 65001 >nul
setlocal

set "ROOT_DIR=%~dp0"
set "BACKEND_DIR=%ROOT_DIR%backend"
set "FRONTEND_DIR=%ROOT_DIR%frontend"
set "PYTHONW=%BACKEND_DIR%\venv\Scripts\pythonw.exe"
set "PYTHON=%BACKEND_DIR%\venv\Scripts\python.exe"
set "RELEASE_EXE=%FRONTEND_DIR%\build\windows\x64\runner\Release\cms_camera_viewer.exe"
set "DEBUG_EXE=%FRONTEND_DIR%\build\windows\x64\runner\Debug\cms_camera_viewer.exe"

if not exist "%PYTHON%" (
    echo [HATA] Python venv bulunamadi. Lutfen once setup.bat calistirin.
    pause
    exit /b 1
)

set "CMS_BACKEND_DIR=%BACKEND_DIR%"

echo [CMS] Yerel servis sistem tepsisinde (tray) baslatiliyor...
if exist "%PYTHONW%" (
    start "" /D "%BACKEND_DIR%" "%PYTHONW%" main.py --quiet-dup
) else (
    start "" /D "%BACKEND_DIR%" /MIN "%PYTHON%" main.py --quiet-dup
)

if /I "%~1"=="--tray-only" (
    echo [CMS] Yalnizca tepsi modunda baslatildi.
    exit /b 0
)

if exist "%RELEASE_EXE%" (
    echo [CMS] Release masaustu uygulamasi aciliyor...
    start "" "%RELEASE_EXE%"
    exit /b 0
)

if exist "%DEBUG_EXE%" (
    echo [CMS] Debug masaustu uygulamasi aciliyor...
    start "" "%DEBUG_EXE%"
    exit /b 0
)

echo [CMS] Derlenmis ikili bulunamadi; flutter run -d windows ile baslatiliyor...
pushd "%FRONTEND_DIR%"
call flutter run -d windows
popd
