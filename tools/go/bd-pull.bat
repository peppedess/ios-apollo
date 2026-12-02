@echo off
cd /d "%~dp0.."
set "PATH=%USERPROFILE%\Desktop\Firmware e ROM\platform-tools;%PATH%"
del go\bdpull.done 2>nul
(
echo === %date% %time%
adb devices
adb shell "dd if=/dev/block/sda34 bs=4096 skip=59317242 count=1025 of=/tmp/sweetlog.bin && ls -l /tmp/sweetlog.bin"
adb pull /tmp/sweetlog.bin recon\sweetlog-k2.bin
rem L'area di soccorso (shim/ramlog.c): la coda della console del giro
rem precedente, salvata dal boot dello shim successivo. blocks-1025-64-64.
adb shell "dd if=/dev/block/sda34 bs=4096 skip=59317114 count=64 of=/tmp/sweetresc.bin && ls -l /tmp/sweetresc.bin"
adb pull /tmp/sweetresc.bin recon\sweetresc.bin
echo rc=%errorlevel%
) > go\bdpull.txt 2>&1
echo fine> go\bdpull.done
