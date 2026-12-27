@echo off
setlocal
set "ADB=C:\platform-tools\adb.exe"
if not exist "%ADB%" (
  echo Android platform-tools not found at C:\platform-tools.
  goto failure
)
"%ADB%" -d shell -n getprop ro.product.model | "%SystemRoot%\System32\findstr.exe" /X /C:"RMX3888" >nul
if errorlevel 1 (
  echo Connect one GT5 Pro by USB, unlock it and authorize this PC for ADB.
  goto failure
)
echo Starting Ubuntu on your GT5 Pro. Type exit to leave.
"%ADB%" -d shell -tt "su -c '/system/bin/sh /data/adb/gt5pro-ubuntu/ubuntu.sh'"
if errorlevel 1 (
  echo Unable to enter Ubuntu, or the shell returned a nonzero exit code.
  echo Check KernelSU authorization for Shell, UID 2000.
  goto failure
)
exit /b 0
:failure
pause
exit /b 1
