# go/ — il banco di prova del Wi-Fi

Questi file stanno sul PC in `Desktop\ios-apollo\go\` e qui dentro solo per
non perderli. `zz-watch.bat` gira in una finestra aperta a mano e aspetta i
file di innesco (`do-build`, `do-run`, `do-pull`, `do-kill`, `do-state`,
`do-stop`), scrivendo `ok-*` quando ha finito ciascuno.

Il giro di una prova e': `do-build`, poi si preleva il kernel e si impacchetta
l'immagine, poi `do-run`, poi si legge `recon\sweetlog-k2.bin`.

## Cosa e' cambiato il 2 dicembre 2026

Il giro era di tre minuti ed era quasi tutto attesa. Due cose:

**La build in parallelo al telefono.** Il guardiano la lanciava e aspettava.
Non tocca il telefono, quindi ora parte staccata (`zb-build.bat`, con
`start /b`) e il guardiano torna subito al suo giro: si compila il kernel
successivo mentre il telefono prova quello di adesso. Settanta secondi.

**Sondare invece di contare.** `bf-run.bat` aspettava centoventi secondi
fissi che il kernel finisse, trenta fissi che il recovery si avviasse, dodici
fissi per il bootloader. Ora sonda `fastboot devices` e `adb devices`. Oltre
ai secondi che recupera subito, e' quel che rende utile abbassare
`flamereboot`: con le attese fisse, un kernel che finisce prima non serviva
a niente.

`GRAZIA` in testa a `bf-run.bat` e' quanto si aspetta prima di cominciare a
sondare. Serve perche' il fastboot di partenza non sia ancora in giro, e va
alzata se il lavoro dentro il kernel si allunga oltre quella soglia.
