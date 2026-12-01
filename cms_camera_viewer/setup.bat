@echo off
chcp 65001 >nul
setlocal EnableDelayedExpansion

echo ========================================================
echo   CMS Camera Viewer - Kurulum Betigi (Windows 11)
echo ========================================================
echo.

set "ROOT_DIR=%~dp0"
set "BACKEND_DIR=%ROOT_DIR%backend"
set "FRONTEND_DIR=%ROOT_DIR%frontend"

where python >nul 2>&1
if errorlevel 1 (
    echo [HATA] Python 3.11+ bulunamadi! Lutfen Python yukleyip PATH'e ekleyin.
    pause
    exit /b 1
)

where flutter >nul 2>&1
if errorlevel 1 (
    echo [HATA] Flutter SDK bulunamadi! Lutfen Flutter yukleyip PATH'e ekleyin.
    pause
    exit /b 1
)

echo [1/4] Python sanal ortami (venv) hazirlaniyor...
if not exist "%BACKEND_DIR%\venv\Scripts\python.exe" (
    python -m venv "%BACKEND_DIR%\venv"
    if errorlevel 1 (
        echo [HATA] Python venv olusturulamadi.
        pause
        exit /b 1
    )
)

echo [2/4] Python bagimliliklari yukleniyor...
"%BACKEND_DIR%\venv\Scripts\python.exe" -m pip install --upgrade pip
"%BACKEND_DIR%\venv\Scripts\python.exe" -m pip install -r "%BACKEND_DIR%\requirements.txt"
if errorlevel 1 (
    echo [HATA] pip install sirasinda hata olustu.
    pause
    exit /b 1
)

echo [3/4] Flutter Windows masaustu destegi etkinlestiriliyor...
call flutter config --enable-windows-desktop

echo [4/4] Flutter paketleri indiriliyor (flutter pub get)...
pushd "%FRONTEND_DIR%"
call flutter pub get
set "PUB_ERR=%ERRORLEVEL%"
popd
if not "%PUB_ERR%"=="0" (
    echo [HATA] flutter pub get basarisiz oldu.
    pause
    exit /b 1
)

echo.
echo ========================================================
echo   Kurulum basariyla tamamlandi!
echo   Baslatmak icin start.bat dosyasini calistirin.
echo ========================================================
pause
