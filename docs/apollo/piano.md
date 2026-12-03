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

**2. La scansione a caldo.** `sta_scan` non fa niente e `sta_heard` serve i risultati della
scansione fatta all'avvio. Serve una scansione vera su richiesta, sul canale di casa, **senza
perdere il collegamento** (in ath11k: i tempi di riposo minimo/massimo sul canale di casa).
*Fatto quando*: tiri giù la lista nelle Impostazioni e compaiono reti nuove.

**3. Aggancio e sgancio su richiesta.** `sta_leave` risponde `ENOTSUP`; `sta_join` accetta solo la
rete su cui siamo già. Oggi spegnere e riaccendere il Wi-Fi dalle Impostazioni lascia la rete fuori
dalla lista finché non riavvii il kernel.
*Fatto quando*: spegni e riaccendi il Wi-Fi e si riaggancia da solo.

**4. Riconnessione.** Access point che sparisce, telefono fuori portata, risveglio. Oggi non c'è
niente: il collegamento cade e non torna.
*Fatto quando*: spegni il router, lo riaccendi, e dopo un minuto sei di nuovo online.

### 1B. Buchi funzionali

**5. La chiave di gruppo.** Spenta (`sweetgtk=0`) perché ammazza il firmware 7–14 secondi dopo
l'installazione. Senza, non si riceve broadcast né multicast: niente mDNS/Bonjour, niente AirDrop,
niente scoperta AirPlay, niente ARP in broadcast (oggi regge perché il router ci parla in unicast).
Da guardare, in ordine: il contatore di replay del messaggio tre che passiamo a zero; i campi
`is_group_key_id_valid` e `group_key_id` in fondo a `wmi_vdev_install_key_cmd`; l'indirizzo peer
(oggi il BSSID, come fa ath11k); l'ordine rispetto all'autorizzazione del peer.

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
non riempiamo.

### Ordine proposto per il Wi-Fi

1 (passphrase) → 3 (aggancio/sgancio) → 2 (scansione a caldo) → 4 (riconnessione) → 5 (chiave di
gruppo) → 6 (5 GHz) → il resto.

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
