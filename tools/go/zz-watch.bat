@echo off
rem Guardiano: resta in ascolto e lancia i passi quando trova un file di innesco.
rem I bat chiamati cambiano la directory corrente, percio la si rimette ogni giro.
rem
rem La build gira staccata, in parallelo al telefono. Non lo tocca: aspettarla
rem in fila costava settanta secondi a ogni giro, e il giro era di tre minuti.
rem Chi la lancia non aspetta; zb-build.bat scrive ok-build quando ha finito.
set "G=%~dp0"
cd /d "%G%"
title apollo watcher
echo guardiano avviato %date% %time% > "%G%watch.log"
:loop
cd /d "%G%"
if exist "%G%do-build" (
  del "%G%do-build" "%G%ok-build" 2>nul
  echo === build avviata in parallelo %date% %time% >> "%G%watch.log"
  start "apollo build" /b "%G%zb-build.bat"
)
if exist "%G%do-run" (
  del "%G%do-run" "%G%ok-run" 2>nul
  echo === run %date% %time% >> "%G%watch.log"
  call "%G%bf-run.bat"
  cd /d "%G%"
  echo ok> "%G%ok-run"
)
if exist "%G%do-pull" (
  del "%G%do-pull" "%G%ok-pull" 2>nul
  echo === pull %date% %time% >> "%G%watch.log"
  call "%G%bd-pull.bat"
  cd /d "%G%"
  echo ok> "%G%ok-pull"
)
if exist "%G%do-kill" (
  del "%G%do-kill" "%G%ok-kill" 2>nul
  echo === kill %date% %time% >> "%G%watch.log"
  call "%G%bh-kill.bat"
  cd /d "%G%"
  echo ok> "%G%ok-kill"
)
if exist "%G%do-state" (
  del "%G%do-state" "%G%ok-state" 2>nul
  call "%G%bi-state.bat"
  cd /d "%G%"
  echo ok> "%G%ok-state"
)
if exist "%G%do-stop" (
  del "%G%do-stop" 2>nul
  echo === fermato %date% %time% >> "%G%watch.log"
  exit /b 0
)
ping -n 3 127.0.0.1 >nul
goto loop
