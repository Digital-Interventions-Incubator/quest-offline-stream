@echo off
setlocal EnableDelayedExpansion
title Quest 3 Own-Network Setup (one-time, per headset reboot)
echo ------------------------------------------------------
echo  QUESTNET SETUP - the PC creates its own Wi-Fi network
echo  (use this when the normal Wi-Fi does not let the PC
echo  and the headset see each other, e.g. eduroam)
echo ------------------------------------------------------
echo  1. Connect the Quest to this PC with the USB-C cable.
echo  2. Put the headset on and accept "Always allow USB
echo     debugging from this computer" if it asks.
echo  3. When this script says so, join the network named
echo     in questnet.txt on the headset (accept "no internet").
echo  4. Leave the cable plugged in until this script says so.
echo ------------------------------------------------------
pause

:: Config file: create with defaults on first run so the user
:: can edit SSID and PASS before or after this first run.
if not exist "%~dp0questnet.txt" (
    > "%~dp0questnet.txt" (
        echo SSID=questnet
        echo PASS=stream1234
    )
    echo Created questnet.txt with defaults. You can edit the
    echo SSID and PASS lines any time - after editing, run
    echo this setup again. Continuing with the defaults now.
    echo.
)

set "SSID="
set "PASS="
for /f "usebackq tokens=1,* delims==" %%a in ("%~dp0questnet.txt") do (
    if /i "%%a"=="SSID" set "SSID=%%b"
    if /i "%%a"=="PASS" set "PASS=%%b"
)
if not defined SSID goto config_error
if not defined PASS goto config_error
:: WPA2 passphrases need at least 8 characters - the radio
:: silently rejects shorter ones, so fail early here.
if "!PASS:~7,1!"=="" (
    echo ERROR: PASS in questnet.txt is shorter than 8 characters.
    echo WPA2 needs at least 8. Edit the file and run setup again.
    pause
    exit /b 1
)
:: A % in the password would be expanded by this script, so reject it.
if not "!PASS:%%=!"=="!PASS!" (
    echo ERROR: PASS in questnet.txt cannot contain the %% character.
    echo Edit the file and run setup again.
    pause
    exit /b 1
)

if not exist "%~dp0adb.exe" (
    echo ERROR: adb.exe not found next to this script.
    echo Put this file inside your unzipped scrcpy folder ^(e.g. C:\scrcpy^).
    pause
    exit /b 1
)
where powershell >nul 2>&1
if errorlevel 1 (
    echo ERROR: powershell.exe not found ^(built into Windows 10/11^).
    pause
    exit /b 1
)

:: Soft check only: netsh wording varies per adapter and language,
:: so the publisher start below is the real test.
netsh wlan show drivers 2>nul | findstr /i /c:"Wi-Fi Direct" >nul
if errorlevel 1 (
    echo NOTE: This Wi-Fi adapter may not support Wi-Fi Direct.
    echo Continuing anyway - the next step is the real test.
)

:: Clear stale markers from a previous run.
del "%~dp0questnet-status.tmp" "%~dp0questnet-pid.tmp" "%~dp0questnet-stop.tmp" >nul 2>&1

echo Creating the network "!SSID!"...
start "questnet publisher" /min powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0questnet.ps1" -Ssid "!SSID!" -Pass "!PASS!"

set "PUBOK="
for /l %%i in (1,1,15) do (
    if not defined PUBOK (
        timeout /t 1 /nobreak >nul
        findstr /c:"started" "%~dp0questnet-status.tmp" >nul 2>&1 && set "PUBOK=1"
    )
)
if not defined PUBOK (
    echo ERROR: The PC's Wi-Fi radio refused to create the network. It said:
    type "%~dp0questnet-status.tmp" 2>nul
    echo Common causes: the adapter cannot do Wi-Fi Direct legacy AP,
    echo company policy blocks it, or the Wi-Fi radio is switched off.
    echo stop>"%~dp0questnet-stop.tmp"
    timeout /t 3 /nobreak >nul
    if exist "%~dp0questnet-pid.tmp" for /f %%p in ('type "%~dp0questnet-pid.tmp"') do taskkill /pid %%p /f >nul 2>&1
    del "%~dp0questnet-status.tmp" "%~dp0questnet-pid.tmp" "%~dp0questnet-stop.tmp" >nul 2>&1
    pause
    exit /b 1
)

echo Network "!SSID!" is on. Join it on the headset now:
echo   Settings ^> Wi-Fi ^> !SSID!  -  accept "no internet, keep anyway".
pause

:: Clear stale wireless entries (e.g. an old IP stuck "offline")
"%~dp0adb.exe" disconnect >nul 2>&1

:: Pick the USB headset serial (adb gets confused by multiple devices,
:: e.g. a stale Wi-Fi entry, so every command must be targeted with -s).
"%~dp0adb.exe" devices 2>nul | findstr /v /c:":5555" > "%~dp0devices.tmp"
set "SERIAL="
for /f "usebackq tokens=1,2" %%a in ("%~dp0devices.tmp") do (
    if "%%b"=="device" set "SERIAL=%%a"
)
del "%~dp0devices.tmp" >nul 2>&1

if not defined SERIAL (
    echo ERROR: No headset detected over USB.
    echo Check the cable, then unlock the headset and accept the
    echo "USB debugging" dialog. Current adb devices:
    "%~dp0adb.exe" devices
    goto cleanup_fail
)

"%~dp0adb.exe" -s %SERIAL% get-state >nul 2>&1
if errorlevel 1 (
    echo ERROR: Headset %SERIAL% is not ready. Check the cable and
    echo accept the "USB debugging" dialog in the headset.
    goto cleanup_fail
)

echo Switching the headset to wireless mode (port 5555)...
"%~dp0adb.exe" -s %SERIAL% tcpip 5555

echo Detecting the Quest's IP on the "!SSID!" network...
:: The PC's own network hands out 192.168.137.x addresses; look for
:: the headset's address in that range first. This works even when
:: the headset kept a second connection to another Wi-Fi.
"%~dp0adb.exe" -s %SERIAL% shell ip -4 addr show > "%~dp0addr.tmp" 2>nul
set "IP="
for /f "tokens=2" %%a in ('findstr /c:"inet 192.168.137." "%~dp0addr.tmp"') do (
    if not defined IP for /f "tokens=1 delims=/" %%b in ("%%a") do set "IP=%%b"
)
del "%~dp0addr.tmp" >nul 2>&1

if not defined IP (
    :: Fallback: default-route source address (old setup-stream.bat trick).
    "%~dp0adb.exe" -s %SERIAL% shell ip route > "%~dp0route.tmp" 2>nul
    for /f "usebackq tokens=9" %%a in ("%~dp0route.tmp") do if not defined IP set "IP=%%a"
    del "%~dp0route.tmp" >nul 2>&1
)

if not defined IP (
    echo Could not detect the IP automatically.
    set /p "IP=Type the headset's IP from Headset Settings ^> Wi-Fi ^> !SSID!: "
)
if not defined IP (
    echo ERROR: No IP given.
    goto cleanup_fail
)

> "%~dp0quest-ip.txt" echo %IP%
echo Saved IP: %IP%

"%~dp0adb.exe" connect %IP%:5555 | findstr /c:"connected" >nul
if errorlevel 1 (
    echo WARNING: adb could not connect yet. The headset may still be
    echo joining "!SSID!". Wait a few seconds and double-click
    echo queststream.bat - it retries on its own. If that fails,
    echo run this setup again.
) else (
    echo Connection verified.
)
echo.
echo DONE. You can unplug the USB cable now.
echo The "!SSID!" network stays on until a stream window closes
echo or the PC restarts. Double-click "queststream.bat" to stream.
pause
goto :eof

:config_error
echo ERROR: questnet.txt must contain SSID=... and PASS=... lines.
pause
exit /b 1

:cleanup_fail
:: Shut the network back down so the SSID does not linger.
echo stop>"%~dp0questnet-stop.tmp"
timeout /t 3 /nobreak >nul
if exist "%~dp0questnet-pid.tmp" for /f %%p in ('type "%~dp0questnet-pid.tmp"') do taskkill /pid %%p /f >nul 2>&1
del "%~dp0questnet-status.tmp" "%~dp0questnet-pid.tmp" "%~dp0questnet-stop.tmp" >nul 2>&1
pause
exit /b 1
