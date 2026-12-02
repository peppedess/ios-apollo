@echo off
rem Come la bf-run di prima, ma senza attese fisse: si sonda invece di contare.
rem
rem Le attese fisse erano la meta' del giro. Il kernel si riavvia da solo a
rem flamereboot secondi e ricompare in fastboot: aspettarlo con "ping -n 120"
rem significa aspettare sempre centoventi secondi anche quando ha finito a
rem settanta, e significa che abbassare flamereboot non serve a niente. Qui si
rem sonda "fastboot devices" ogni quattro secondi dopo una grazia iniziale, e
rem lo stesso si fa per il bootloader all'inizio e per adb dopo il recovery.
rem Non resta mai appeso: se il telefono non c'e', lo dice e smette.
setlocal enabledelayedexpansion
cd /d "%~dp0.."
set "PATH=%USERPROFILE%\Desktop\Firmware e ROM\platform-tools;%PATH%"

rem Grazia prima di cominciare a sondare: il kernel non ha finito prima di
rem tanto, e sondare subito rischia di prendere il fastboot di partenza che
rem non se n'e' ancora andato. Alzala se il lavoro nel kernel si allunga.
set GRAZIA=40

rem Un adb impiantato blocca tutto il resto: ammazzalo e riparti pulito.
taskkill /f /im adb.exe >nul 2>&1
taskkill /f /im fastboot.exe >nul 2>&1
ping -n 3 127.0.0.1 >nul
adb start-server >nul 2>&1

set IMG=
for /f "delims=" %%f in ('dir /b /o-d img\apollo-k*.img') do if not defined IMG set "IMG=%%f"
del go\bfrun.done 2>nul
( echo === %date% %time% immagine !IMG! ) > go\bfrun.txt 2>&1

rem stato di partenza: adb, fastboot, o niente
set ST=
for /f "tokens=2" %%s in ('adb devices ^| findstr /r "recovery device$"') do set ST=adb
if not defined ST for /f "delims=" %%d in ('fastboot devices 2^>nul') do set ST=fastboot
( echo stato iniziale: [!ST!] ) >> go\bfrun.txt 2>&1
if "!ST!"=="" (
  echo il telefono non risponde ne' ad adb ne' a fastboot, mi fermo >> go\bfrun.txt
  echo fine> go\bfrun.done
  exit /b 1
)

rem In bootloader, sondando invece di contare dodici secondi.
if "!ST!"=="adb" (
  ( adb reboot bootloader ) >> go\bfrun.txt 2>&1
  set FB=
  for /L %%i in (1,1,20) do (
    if not defined FB (
      ping -n 2 127.0.0.1 >nul
      for /f "delims=" %%d in ('fastboot devices 2^>nul') do set "FB=%%d"
    )
  )
  ( echo === %time% in bootloader: [!FB!] ) >> go\bfrun.txt 2>&1
  if not defined FB (
    echo non e' arrivato in bootloader, mi fermo >> go\bfrun.txt
    echo fine> go\bfrun.done
    exit /b 1
  )
)

( fastboot boot "img\!IMG!" & echo boot rc=!errorlevel! ) >> go\bfrun.txt 2>&1
( echo === %time% avviato, grazia !GRAZIA!s poi sondo ) >> go\bfrun.txt 2>&1
ping -n %GRAZIA% 127.0.0.1 >nul

rem Il kernel si resetta da solo a flamereboot secondi e ricompare in
rem fastboot. Sondaggio ogni quattro secondi, al massimo per sei minuti.
set FB=
for /L %%i in (1,1,90) do (
  if not defined FB (
    for /f "delims=" %%d in ('fastboot devices 2^>nul') do set "FB=%%d"
    if not defined FB ping -n 5 127.0.0.1 >nul
  )
)
( echo === %date% %time% stato fastboot: [!FB!] ) >> go\bfrun.txt 2>&1
if defined FB ( echo lo mando in recovery & fastboot reboot recovery ) >> go\bfrun.txt 2>&1

rem E adb, sondato subito invece che dopo trenta secondi fissi. Il server adb
rem ogni tanto si impianta e "adb devices" non torna piu': ogni dodici giri lo
rem si ammazza e si riparte, e ogni giro si scrive una riga, cosi' da fuori si
rem vede se gira davvero.
( echo === %date% %time% attendo che adb sia autorizzato ) >> go\bfrun.txt 2>&1
set OK=
for /L %%i in (1,1,60) do (
  if not defined OK (
    set /a MOD=%%i %% 12
    if "!MOD!"=="0" (
      taskkill /f /im adb.exe >nul 2>&1
      ping -n 3 127.0.0.1 >nul
      adb start-server >nul 2>&1
    )
    for /f "tokens=2" %%s in ('adb devices ^| findstr /r "recovery device$"') do set "OK=%%s"
    ( echo .   giro %%i adb=[!OK!] !time! ) >> go\bfrun.txt 2>&1
    if not defined OK ping -n 4 127.0.0.1 >nul
  )
)
(
echo === %date% %time% adb: [!OK!]
adb shell "dd if=/dev/block/sda34 bs=4096 skip=59317242 count=1025 of=/tmp/sweetlog.bin && ls -l /tmp/sweetlog.bin"
adb pull /tmp/sweetlog.bin recon\sweetlog-k2.bin
echo rc=!errorlevel!
) >> go\bfrun.txt 2>&1
echo fine> go\bfrun.done
