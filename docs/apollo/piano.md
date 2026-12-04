# Piano — dopo il Wi-Fi (3 dicembre 2026)

Scritto il giorno in cui Safari ha caricato la prima pagina su apollo (k192). Serve a decidere cosa
fare dopo, in che ordine, e con quale criterio di «fatto».

Stato del Wi-Fi al momento della scrittura: associazione WPA2 a TISCALI, stretta di mano a quattro
vie in kernel, chiave a coppia installata, peer autorizzato, en0 su, DHCP di iOS completo
(192.168.1.253, rotta predefinita), DNS, QUIC verso Apple, Safari che naviga. In k192:
15.609 trame spedite, 19.742 ricevute, 17,7 MB, zero scartate, zero crash.

---

## Parte 1 — Wi-Fi: cosa manca

### 1A. Quel che lo rende inutilizzabile fuori dal banco di prova

Sono quattro cose, e la prima è la più seria.

**1. ~~La passphrase è compilata dentro il kernel.~~ FATTO (1350–1353, k197).** `TISCALI-A14FBF` e la sua chiave stanno nel
sorgente, quindi in ogni immagine che costruiamo. Due conseguenze: il telefono sa agganciare una
rete sola, e **nessuna immagine può essere pubblicata o condivisa**. La riparazione è prendere SSID
e passphrase dalla richiesta di aggancio che arriva da wifid — che li ha già, dal portachiavi di
iOS, quando tocchi una rete e scrivi la password. Il percorso c'è: `sta_join` riceve
`struct redwood_sta_join`; manca portare la passphrase fino a `pbkdf2_sha1` invece della costante.
*Fatto quando*: agganci una rete mai vista scrivendo la password nelle Impostazioni. — **3 dicembre
2026**: TISCALI agganciata con la password digitata nelle Impostazioni, chiave consegnata da wifid
come PMK già derivato, DHCP completo. Il pezzo mancante era `capability` nel risultato di
scansione: senza il bit Privacy, iOS considerava aperta ogni rete e non chiedeva mai la password.

**2. ~~La scansione a caldo.~~ FATTO (1354, k198).** `sta_scan` non faceva niente e `sta_heard`
serviva i risultati della scansione fatta all'avvio. — **3 dicembre 2026**: scansione vera su
richiesta, una ogni venti secondi al massimo; k198 ne ha fatte due da agganciati, 7 e poi 8 reti in
tre secondi, senza che il collegamento se ne accorgesse. La lista è passata da 3 reti a 8.

**3. ~~Aggancio e sgancio su richiesta.~~ FATTO (1354–1355, k198–k199).** `sta_leave` rispondeva
`ENOTSUP`. — **3 dicembre 2026**: `wifi_leave()` smonta l'associazione (deauth, VDEV_DOWN,
VDEV_STOP, PEER_DELETE) e il riaggancio rifà tutto da capo. k198 ha sganciato pulito e riagganciato;
il primo tentativo era fallito per una trama di autenticazione persa a -78 dBm, da cui 1355:
autenticazione e associazione chieste tre volte, e un aggancio a metà smontato e ritentato.

**4. Riconnessione (1354–1356, metà provata).** Tre modi di accorgersene: la trama di
deautenticazione, l'evento 0x6001 (il firmware rinuncia al peer) e il 0xb001 motivo 1 (beacon miss).
Si smonta l'associazione e si avvisa iOS con `redwood_sta_lost`, che fa richiedere la rete a wifid
con la chiave del portachiavi — e quella richiesta torna come un aggancio normale.
iOS però non riaggancia da solo: k199 lo mostra fare trentuno scansioni di fila senza mai chiedere
un aggancio. Da 1356 la rete se la tiene il kernel — un filo di servizio la rimette a posto dopo lo
spegnimento dell'interruttore (sei tentativi) e dopo una caduta (dodici, cioè due minuti), mai dopo
che l'utente ha chiesto di andarsene.
*Fatto quando*: spegni il router, lo riaccendi, e dopo un minuto sei di nuovo online. **k200**: il
riaggancio dopo l'interruttore del Wi-Fi funziona. Resta da provare col router spento davvero.

### 1B. Buchi funzionali

**5. ~~La chiave di gruppo.~~ FATTA (1357–1364, k201–k209).** Non ammazza più il firmware: la causa
era il materiale della chiave letto dal messaggio tre all'offset sbagliato, riparato senza saperlo
dal +384. Con `sweetgtk=25` (chiave messa venticinque secondi dopo l'aggancio, a DHCP finito) k202
ha fatto novanta megabyte in dodici minuti, zero scartate, zero crash, col multicast di casa che
arriva fino a en0. Accesa per difetto da 1364. Il vero ostacolo era l'indice: l'access point alterna la chiave di
gruppo fra 1 e 2, e con l'indice 1 il firmware la archiviava sopra la casella della chiave a
coppia — broadcast e multicast arrivavano, l'unicast no, e la risposta DHCP è unicast. Si rimette
la chiave a coppia subito dopo quella di gruppo e il problema sparisce (k209: indice 1, DHCP in
sessanta millisecondi, 23.409 trame unicast, 9,5 MB, zero scartate). I due campi in fondo al
comando restano a zero: con `is_group_key_id_valid` acceso il firmware muore appena si trasmette
verso un gruppo (k203, k204, k205). Il testo qui sotto è la vecchia diagnosi.
~~Spenta (`sweetgtk=0`) perché ammazza il firmware 7–14 secondi dopo
l'installazione. Senza, non si riceve broadcast né multicast: niente mDNS/Bonjour, niente AirDrop,
niente scoperta AirPlay, niente ARP in broadcast (oggi regge perché il router ci parla in unicast).
Da guardare, in ordine: il contatore di replay del messaggio tre che passiamo a zero; i campi
`is_group_key_id_valid` e `group_key_id` in fondo a `wmi_vdev_install_key_cmd`; l'indirizzo peer
(oggi il BSSID, come fa ath11k); l'ordine rispetto all'autorizzazione del peer.~~

**6. La banda 5 GHz.** Il modo hardware DBS dà a questo vdev solo i 2,4 GHz. Sui 5 GHz la rete
andrebbe parecchie volte più veloce. È un cambio di modo hardware più una riscansione.

**7. `wbm_rel` mai toccato.** L'anello con cui il software restituisce al WBM i descrittori di
collegamento. Non è la causa dei crash (k190 con ottomila descrittori è morto come k189 con mille),
ma ogni trama ne consuma uno e nessuno torna indietro: è un difetto vero che prima o poi si sente.

**8. Duplicati in ricezione.** La guardia di 1349 li rifiuta, ma arrivano ancora (8 volte nel
budget di stampa di k192). Vale la pena capire da dove: probabilmente la coda dell'anello REO letta
due volte.

### 1C. Solidità

**9. Un giro lungo senza `flamereboot`**, per vedere se dopo mezz'ora è ancora in piedi. Finora il
kernel si riavvia da solo entro i quattro minuti.

**10. Risparmio energetico, roaming, controllo del rate.** Oggi la radio sta sempre sveglia e manda
sempre alla stessa velocità.

**11. La potenza del segnale riportata a iOS.** Le tacche nella barra di stato vengono da RSSI che
non riempiamo. Da 1354 il valore si aggiorna a ogni scansione invece di restare quello dell'avvio,
ma resta il valore di una scansione, non la potenza del collegamento momento per momento: quella
va letta dai descrittori di ricezione o chiesta al firmware.

### Ordine proposto per il Wi-Fi

1 (passphrase) → 3 (aggancio/sgancio) → 2 (scansione a caldo) → 4 (riconnessione) → 5 (chiave di
gruppo) → 6 (5 GHz) → il resto.

**Al 4 dicembre 2026, sera**: 1, 2, 3 e 5 sono fatti e provati; del 4 manca la prova col router
spento. Il prossimo è il 6, i 5 GHz — oppure il 9, una corsa lunga, che a questo punto e' la cosa
che dice di piu'. Da capire, fuori lista: perche' senza chiave di gruppo la ricezione adesso non
funziona piu' (k207), quando a k192 funzionava. **Al 3 dicembre 2026 sera**: 1, 2 e 3 sono fatti e provati; del 4 è provata la metà che si può
provare in casa (interruttore del Wi-Fi), e resta la prova col router spento. Il prossimo è il 5,
la chiave di gruppo.

Il motivo: con 1 e 3 il Wi-Fi smette di essere una dimostrazione e diventa una funzione del
telefono, e l'immagine diventa condivisibile. La chiave di gruppo è la cosa più interessante da
capire ma la meno urgente da usare.

---

## Parte 2 — Il resto dell'hardware

Il kernel ha già i driver scritti per il Pixel 4 (`bsd/dev/sweet_*.c`): audio, ADSP, codec,
microfono, aptica, movimento, caricabatterie, termico, torcia, fotocamera, ponte Bluetooth. Per
apollo la domanda non è scriverli da zero ma portarli sull'hardware diverso dello Xiaomi.

In ordine di «quanto si sente la mancanza» contro «quanto costa»:

**A. Bluetooth.** È lo stesso chip QCA6390 che abbiamo appena fatto funzionare, dall'altro lato:
HCI su UART invece che dati su PCIe. C'è già una patch `apollo-bt-enable` e c'è
`sweet_btbridge.c`. È il seguito naturale del lavoro di queste settimane e il più economico.

**B. Audio.** Il buco che si sente di più ogni giorno. ios-topaz ha quattro patch da leggere prima
di scrivere la nostra (ADSP, codec, stream, `/dev/redwood-audio`), e il Pixel 4 ha
`sweet_audio.c` + `sweet_cs35l41.c`. Su apollo il codec e gli amplificatori sono diversi: prima
recon, poi porting.

**C. Sensori di movimento.** Accelerometro e giroscopio: rotazione automatica dello schermo. Piccolo
e molto visibile. `sweet_motion.c` esiste.

**D. Batteria e caricabatterie veri.** Oggi la percentuale non è reale. `sweet_charger.c` esiste.

**E. Fotocamera.** Grande. Dopo le precedenti.

**F. Cellulare.** Il più grande di tutti, e su un telefono portato così forse non ha senso prima di
molto altro.

**Fuori categoria: scrivere la partizione di avvio**, perché iOS parta senza il PC collegato. Non è
hardware ma cambia completamente l'uso quotidiano del telefono. **Richiede il tuo consenso
esplicito** e va fatto solo quando il resto è abbastanza stabile da non doverlo rifare ogni giorno.

---

## Il giro di prova, com'è adesso

Venti secondi di build, circa quattro minuti per giro completo. Guardiano `go/zz-watch.bat` sul PC,
innesco scrivendo `do-build` / `do-run` / `do-pull` nella cartella `go/`.

Attenzione: con traffico vero il log di 4 MB si riempie in due minuti e la parte iniziale viene
sovrascritta. Per i giri lunghi conviene alzare il budget delle stampe per trama o abbassarle.

## Regole che restano

Mai toccare ABL, XBL, modem. Mai ribloccare il bootloader. Niente passi distruttivi senza conferma
esplicita. Backup, dati di recon, file Apple e firmware del telefono fuori da git.
