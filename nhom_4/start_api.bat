@echo off
setlocal
cd /d "%~dp0"
where flutter >nul 2>&1
if errorlevel 1 if exist "C:\flutter\bin\flutter.bat" set "PATH=C:\flutter\bin;%PATH%"
if not exist ".dart_tool\package_config.json" (
  echo Chuan bi thu vien cho lan dau...
  call flutter pub get
  if errorlevel 1 goto failed
)
echo Nhom 4 - Wi-Fi tu dong. Khong can sua IP.
call dart api\bin\server.dart
if errorlevel 1 goto failed
exit /b 0
:failed
echo Kiem tra Flutter, hoac dong cua so server cu neu cong da duoc dung.
pause
exit /b 1
