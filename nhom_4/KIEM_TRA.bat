@echo off
setlocal
cd /d "%~dp0"
where flutter >nul 2>&1
if errorlevel 1 if exist "C:\flutter\bin\flutter.bat" set "PATH=C:\flutter\bin;%PATH%"
call flutter pub get
if errorlevel 1 goto failed
call flutter analyze --no-pub
if errorlevel 1 goto failed
call flutter test --no-pub --concurrency=1 -r expanded
if errorlevel 1 goto failed
echo Kiem tra thanh cong. Khong tao APK.
pause
exit /b 0
:failed
echo Kiem tra chua dat. Xem thong bao phia tren.
pause
exit /b 1
