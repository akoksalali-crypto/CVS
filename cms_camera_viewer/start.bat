@echo off
chcp 65001 >nul
setlocal

set "ROOT_DIR=%~dp0"
set "BACKEND_DIR=%ROOT_DIR%backend"
set "FRONTEND_DIR=%ROOT_DIR%frontend"
set "RELEASE_EXE=%FRONTEND_DIR%\build\windows\x64\runner\Release\cms_camera_viewer.exe"
set "DEBUG_EXE=%FRONTEND_DIR%\build\windows\x64\runner\Debug\cms_camera_viewer.exe"

if not exist "%BACKEND_DIR%\venv\Scripts\python.exe" (
    echo [HATA] Python venv bulunamadi. Lutfen once setup.bat calistirin.
    pause
    exit /b 1
)

set "CMS_BACKEND_DIR=%BACKEND_DIR%"

if exist "%RELEASE_EXE%" (
    echo [CMS] Release masaustu uygulamasi baslatiliyor...
    start "" "%RELEASE_EXE%"
    exit /b 0
)

if exist "%DEBUG_EXE%" (
    echo [CMS] Debug masaustu uygulamasi baslatiliyor...
    start "" "%DEBUG_EXE%"
    exit /b 0
)

echo [CMS] Derlenmis ikili bulunamadi; flutter run -d windows ile baslatiliyor...
pushd "%FRONTEND_DIR%"
call flutter run -d windows
popd
