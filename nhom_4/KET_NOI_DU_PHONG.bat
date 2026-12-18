@echo off
setlocal
set "ADB=%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe"
if not exist "%ADB%" if defined ANDROID_HOME set "ADB=%ANDROID_HOME%\platform-tools\adb.exe"
if not exist "%ADB%" if defined ANDROID_SDK_ROOT set "ADB=%ANDROID_SDK_ROOT%\platform-tools\adb.exe"
if not exist "%ADB%" set "ADB=adb"
echo Chi dung khi da ket noi dung mot dien thoai voi Android Studio cua ban.
echo Giu start_api.bat dang chay. Cong 18080 tren dien thoai se chuyen den 8080 tren PC.
"%ADB%" reverse --no-rebind tcp:18080 tcp:8080
if errorlevel 1 (
  echo Khong them duoc duong truyen. Kiem tra thiet bi hoac ket noi da co.
  "%ADB%" reverse --list
  pause
  exit /b 1
)
echo Thanh cong. Bam bieu tuong dong bo trong ung dung.
echo De ngat rieng ket noi nay, dung adb reverse --remove tcp:18080
pause
exit /b 0
