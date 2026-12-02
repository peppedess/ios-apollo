@echo off
rem La build, staccata dal guardiano. Esiste per una sola ragione: che il
rem guardiano possa lanciarla e tornare subito al suo giro, cosi' la
rem compilazione del prossimo kernel avviene mentre il telefono prova
rem quello di adesso. Scrive ok-build quando ha finito.
set "G=%~dp0"
cd /d "%G%"
del "%G%ok-build" 2>nul
call "%G%1-build.bat"
cd /d "%G%"
echo fine build %date% %time% >> "%G%watch.log"
echo ok> "%G%ok-build"
