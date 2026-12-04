
## 1276 — scaricare il log con quattrocento scritture

k121 ha mostrato la forma del problema. A 75.519 il firmware ha spedito **sette
blocchi** del proprio log, undici millisecondi dopo che il primo peer setup gli
aveva consegnato le code di riordino. Quindi lo spedisce. Poi è partito lo
sweep, otto vdev start tutti con stato 5, e dopo non è arrivato più niente: i
record sui rifiuti sono rimasti nel buffer del firmware, perché quel buffer
parte quando è pieno, e otto comandi non riempiono 1,5 KiB.

Rimandare la raffica delle code di riordino non è servito, e adesso si capisce
perché: la prima volta creava stato nuovo e il firmware ci scriveva sopra a
lungo, la seconda era un no-op. Il lavoro deve essere lavoro ogni volta.
Quattrocento `WMI_PDEV_SET_PARAM` che scrivono la larghezza di banda dinamica
al valore che ha già sono innocue, e ognuna è un comando che il firmware legge,
smista e annota. Il buffer si riempie molte volte, e la prima cosa che esce è
quello che il firmware ha scritto mentre rifiutava di avviare il vdev.

Nota di metodo: i sette blocchi di k121 contenevano il racconto del peer setup
e sono stati buttati, perché lo stampatore si arma solo allo sweep. Va bene
così: il budget di otto blocchi va speso su quello che esce **dopo** lo sweep.

## 1277 — svuotare la coda *prima*, non dopo

k122 ha risposto alla domanda su cui tre run si erano arenati: il firmware il
log lo spedisce, e quattrocento scritture innocue gliene fanno spedire tanto —
**centoquindici blocchi**. Ma spedisce prima il blocco **più vecchio**, e
nell'anello c'è un arretrato lungo che parte dall'avvio. Gli otto blocchi che
abbiamo stampato erano record del tempo firmware 0x14a. I vdev start stavano
intorno al blocco centodieci: ricevuti e buttati.

Quindi prima si svuota. Quattrocento scritture **prima** dello sweep, con lo
stampatore ancora disarmato, vuotano l'anello; poi si arma, poi lo sweep, poi
altre quattrocento. Il primo blocco che esce adesso contiene il residuo, gli
otto avvii rifiutati e l'inizio della seconda raffica.

La raffica è diventata `wifi_fwlog_churn()`, e `sweetfwlog` si legge da
`fwlog_wanted()` così lo svuotamento e lo stampatore sono d'accordo su chi sta
ascoltando.

## 1278 — sessantaquattro blocchi, e un nome per il 5

Due risultati da k123.

**Il formato del log del firmware.** Un blocco si apre con dieci parole di
intestazione, la nona è un timestamp assoluto; poi i record, separati dal
marcatore `0x07000000`: timestamp relativo, un header il cui byte basso è il
numero di argomenti per quattro, e gli argomenti. Diversi argomenti sono
**puntatori alle tabelle di stringhe del firmware**, quindi i record si
leggono: il primo risolto dice `WAL_PM_ARB_REQ_ID_WAL_CLIENT`. Il record
`0x11defb08` è "comando WMI ricevuto" e porta l'id: `0x4003` per ogni
scrittura di parametro della raffica, `0x5003` per il vdev start.
Il decodificatore sta in `/tmp/claude-0/fwl.py`.

**Il 5 ha un nome.** Non è l'enum pubblico degli stati di vdev start, che si
ferma a quattro. È `A_STATUS` di Atheros (`athdefs.h`): `-1 = A_ERROR`, che è
quello che tornavano le due prove iniziali senza peer, e **`5 = A_BAD_ADDRESS`,
"address does not match descriptor"**. Con il peer creato il firmware smette di
dare l'errore generico e dice che un indirizzo non torna.

Restava un problema pratico: stampavamo otto blocchi e dopo lo sweep ne
arrivano sessantatré, di cui i primi ventisette sono residuo dello
svuotamento. Ora se ne stampano sessantaquattro.

## 1279 — il MAC si consegna via QMI

Due cose da k124.

**Il firmware non esegue il gestore del vdev start.** Nel suo log, fra
`0x11defb` ("comando WMI ricevuto: 0x5003, 0x9c byte") e `0x11d8fb` ("evento
0x5001 inviato") non c'è **una riga**. Per una scrittura di parametro
(`0x4003`), venti microsecondi dopo parte una scia di record WAL. Qualunque
cosa rifiuti l'avvio lo rifiuta prima che inizi il lavoro radio.

**Il firmware non ha mai saputo il proprio indirizzo.** L'evento READY dice
`MAC 00:00:00:00:00:00` dal primo bring-up. Noi ci giravamo intorno leggendo
`/mnt/vendor/persist/wlan_mac.bin` e mettendo quei sei byte nella vdev create;
al firmware non li ha dati nessuno. Non si fa così: cnss2 manda l'indirizzo
via QMI con `QMI_WLFW_MAC_ADDR_REQ` (0x0033) **prima** del messaggio di modo, e
il firmware lo programma negli slot indirizzo dell'hardware.
`WMI_PDEV_SET_BASE_MACADDR` è l'altra strada e ammazza questo firmware (k112,
assert 630).

Torna tutto con `A_BAD_ADDRESS`: è quello che un vdev start risponde quando
l'indirizzo da attivare non è uno che l'hardware conosce. E il 5 è comparso
solo da quando esiste un peer, cioè dal punto in cui il firmware deve far
combaciare un indirizzo vero con un descrittore vero invece di fermarsi prima
con l'`A_ERROR` generico.

Un TLV opzionale, tipo 0x10, sei byte, come `wlfw_mac_addr_req_msg_v01`.

## 1280 — il 5 era il modo hardware

Il MAC via QMI (1279) funziona — l'evento READY ora dice
`MAC 34:1c:f0:ce:0f:da` invece di tutti zeri — ma il vdev start continuava a
dare 5. Quindi il 5 non era `A_BAD_ADDRESS`.

**`WMI_VDEV_START_RESPONSE_INVALID_BAND = 0x5`**, "band unsupported by current
hw mode in VDEV start". La copia dell'enum in ath11k si ferma a quattro;
l'header del firmware (fw-api) ha un quinto valore.

Torna tutto: rifiutate entrambe le bande, rifiutate identiche per tutte e otto
le varianti, rifiutate **prima** di qualsiasi lavoro radio, e mai spostate da
niente di quello che cambiavamo nel comando — perché il comando non c'entrava.

La causa sta nella INIT, da quando abbiamo decodificato la tabella dei tag. Il
tag `0x203` è `wmi_pdev_set_hw_mode_cmd_fixed_param`, e noi lo accodavamo
**azzerato**: `hw_mode_index = 0`, cioè `WMI_HOST_HW_MODE_SINGLE`. Stavamo
dicendo a una radio a due MAC di girarne una sola, e poi le chiedevamo di
alzare un vdev in 2,4 GHz.

ath11k su un chip `single_pdev_only` — QCA6390 lo è — quel TLV non lo manda:
`ath11k_wmi_cmd_init` mette `hw_mode_id = WMI_HOST_HW_MODE_MAX` e
`init_cmd_send` salta sia il modo hardware sia l'array band-to-mac che lo
segue, lasciando 344 byte di payload invece di 364. Facciamo lo stesso.
`sweethw=<n>` rimette il TLV con quell'indice.

## k126, k127 — cosa hanno detto e cosa resta aperto

**k126** (senza il TLV del modo hardware): la INIT è scesa a 348 byte, il MAC
nell'evento READY è quello giusto, e il vdev start **dà ancora 5**. Quindi
togliere la richiesta di modo singolo non basta: il modo di default del
firmware, qualunque sia, continua a non contenere la banda che chiediamo.

**k127** (patch 1281) sostituisce quattro delle otto varianti di forma — tutte
identiche da sei run — con quattro varianti di **frequenza**: 5180 in VHT20,
5180 in HE20_5G, 5745, e 2412 come controllo. È la domanda che non avevamo mai
fatto davvero: ogni avvio con un peer in piedi è sempre stato sul canale
dell'access point, in 2,4 GHz, e le due prove a 5 GHz di k122 giravano prima
che il peer esistesse, quando ogni risposta era il −1 generico.

Il risultato di k127 non è ancora stato letto: il ponte verso scheggia è
caduto mentre il telefono aspettava l'autorizzazione adb.

Se anche il 5 GHz dà 5, il prossimo passo è `sweethw=1` (DBS) e, se neanche
quello, leggere davvero l'evento `WMI_SERVICE_READY_EXT` (0x4009, 1036 byte,
di cui stampiamo solo i primi 64): lì dentro ci sono `num_hw_modes`, gli
`hw_mode_id` disponibili e la mappa phy→banda, che dicono in modo definitivo
quale modo chiedere.

## 1284 — k128 chiude il caso: il modo hardware è a sola 5 GHz

k128 ha stampato `WMI_SERVICE_READY_EXT` per intero e la tabella non lascia
dubbi. Due modi hardware (tag 0x212, `num_hw_modes = 2`; voci con tag 0x211):

	hw_mode 0  phy_id_map 1  config 0 (single)   phy 0 -> pdev 1, bande 0x2
	hw_mode 1  phy_id_map 3  config 1 (DBS)      phy 0 -> pdev 1, bande 0x2
	                                             phy 1 -> pdev 2, bande 0x1

e le capacità per phy (tag 0x210) dicono il resto: phy 0 ha `1000003c`, cioè
11a/n/ac/ax **senza 11b e senza 11g**, `supported_bands = 2` (solo 5 GHz);
phy 1 ha `1000003b`, cioè 11b/g/n/ac/ax, `supported_bands = 1` (solo 2,4 GHz).

**Il modo 0 è cinque gigahertz e basta**, ed è quello in cui il firmware cade
quando nessuno chiede niente. Tutto lo stato 5 era questo: ogni avvio su 2412
chiedeva a una radio senza phy a 2,4 GHz di accenderne una.

L'altra metà della prova è altrettanto netta. Lo sweep per frequenza (1281) ha
provato 5180, dove il modo 0 **ha** la phy: niente rifiuto. Il firmware
accetta, va a fare lavoro vero, e **va in assert** — `Asserted in 0x154a8dc
s:891`, con SYS_ERR e dump completo. Un problema diverso, e migliore.

La cura è il modo 1, e ath11k lo chiede esattamente dove lo chiediamo noi, in
`ath11k_core_qmi_firmware_ready`, subito dopo l'evento ready e prima della
richiesta di versione HTT:

	if (single_pdev_only && num_rxdma_per_pdev > 1)
		ath11k_wmi_set_hw_mode(ab, WMI_HOST_HW_MODE_DBS);

Un solo TLV da sedici byte, `pdev_id = 0` (tutto il SoC), che è esattamente
quello che la tabella del firmware dice per `0x401e`: `0x203/16` e nient'altro.

Il vecchio knob dentro la INIT si chiama ora `sweetinithw`, così i due non si
pestano; `sweethw=<n>` è il modo chiesto dopo la ready, e 6 vuol dire non
chiederlo.

## 1285 — il vdev è partito

k129. Modo DBS chiesto dopo l'evento ready, e la **prima** variante risponde:

	vdev 0 start response: type 0 status 0 | chain 0x3 smps 3 mac 2 tx 2 rx 2 pwr 20
	VDEV STARTED with [HE20_2G, LDPC, 2 streams]

2412 MHz, entrambe le catene, venti dBm. Tutto quello che da k105 in poi
abbiamo imputato al comando di start era il modo hardware.

Quello che viene dopo è terreno nuovo. Mandiamo il frame di autenticazione e
centosessantaquattro millisecondi dopo il firmware va in fault — stavolta
**senza** la stringa "Asserted in", quindi un'eccezione e non un controllo — e
l'ultimo comando che risulta aver cercato è il nostro, novantasei byte, cioè
il management send. k130 ha ripetuto la prova con tutto il percorso dati
costruito (`sweetdp=4`, anelli LMAC, refill, consegna al firmware) ed è morto
nello stesso punto al millisecondo: gli anelli mancanti non c'entrano.

Due mosse. Tre secondi di silenzio dopo lo start, in cui si polla e non si
manda niente: separano una volta per tutte "è il vdev da solo" da "è il
frame". E gli id dei descrittori di management che ripartono da zero come
l'idr di ath11k invece che da 0x1000: un token che il firmware si limita a
rimandare indietro non costa niente in un senso o nell'altro, ma un token con
cui indicizza una tabella costa tutto, e noi gli passavamo 4097.

## 1286 — il frame di management, come lo manda ath11k

k131 ha inchiodato il fault a quel comando e basta. Tre secondi con il vdev
avviato e niente mandato: il firmware **resta vivo** e consegna beacon per
tutto il tempo (WebCube4-F7A0, Galaxy A56, uno ogni pochi millisecondi), quindi
la radio è davvero sul canale 1 e ascolta. Poi parte il frame di
autenticazione e centosessantatré millisecondi dopo va in fault. Il
descrittore 1 invece di 4097 non ha cambiato niente.

Due differenze da ath11k, entrambe da togliere.

**`chanfreq` non vuol dire "trasmetti qui".** `ath11k_wmi_mgmt_get_freq`
restituisce zero a meno che la radio non sia in un remain-on-channel e il
frame non sia marcato fuori canale; per un'autenticazione normale sul canale
del vdev è sempre zero, e un valore diverso da zero chiede al firmware di
**uscire** dal canale per trasmettere. Noi gli chiedevamo di lasciare 2412 MHz
per andare a 2412 MHz.

**Dopo i byte del frame non va niente.** `ath11k_wmi_mgmt_send` dimensiona il
comando come `sizeof(*cmd) + sizeof(*frame_tlv) + roundup(buf_len, 4)` e si
ferma lì: niente `wmi_tx_send_params`, niente array finale, anche se la
tabella dei comandi del firmware li elenca entrambi. Sono quello che il
comando **può** portare, non quello che deve. E noi mandavamo un
`tx_send_params` azzerato accanto a `tx_params_valid = 0`, che è una
contraddizione.

## 1287 — autenticati

k132. Il frame mandato come lo manda ath11k — `chanfreq = 0`, niente dopo i
byte del frame — e il firmware **non va più in fault**:

	[79.902] sending 30 bytes of management frame on 2412 MHz (desc 1)
	[79.913] ep 1 event 0x7006 tag 0x1a7 len 40        <- completamento TX
	[79.958] AUTH response, algorithm 0 sequence 2 status 0
	[79.958] AUTHENTICATED

Quarantacinque millisecondi fra il nostro frame e la risposta dell'access
point, a -45 dBm. Nei tre secondi precedenti il firmware consegnava beacon di
continuo, quindi la radio trasmette e riceve davvero.

Di conseguenza la richiesta di associazione smette di essere una cosa da
chiedere: `sweetassoc` parte da 1. `sweetassoc=0` ferma ancora dopo
l'autenticazione; per la forma positiva la riga dei boot-args non ha spazio.

## 1288 — associati, e i due comandi che mancavano

k133:

	[79.893] association request, 82 bytes, RSN 22 bytes
	[79.904] ASSOC response, capability 1011 status 0 aid 11
	[79.904] ASSOCIATED, association id 11

Undici millisecondi. Poi, a 83.938, l'access point ci manda via con reason 2
("previous authentication no longer valid"): è quello che fa con una stazione
che si associa e poi non comincia l'handshake.

Quindi i prossimi due comandi, dove li mette ath11k (`ath11k_bss_assoc`,
subito dopo la risposta di associazione): **peer assoc** e **vdev up** con
l'association id e il BSSID. Finché non arrivano, il firmware sa che esiste un
peer ma non conosce né le sue velocità né il suo stato, e il vdev è *started*
ma non *up*: nessun frame dati passa in nessuna direzione, che è esattamente
quanto serve prima di poter cominciare il four-way.

Il parametro fisso è di 248 byte, come dice la tabella del firmware per
`0x6005`. La struct di ath11k ne copre i primi 164 e l'header fw-api altri
dodici (`sta_type`, `bss_max_idle_option`); il resto è capacità più recente di
entrambi, e zero è la risposta giusta. Le due fonti concordano sull'ordine dei
campi in modo indipendente.

Ci siamo associati come 11g puro — la richiesta portava supported rates,
extended rates e l'elemento RSN, nessuna HT capability — e il peer lo
descriviamo allo stesso modo: phymode 11G, un flusso spaziale, dodici
velocità legacy senza il bit di basic rate, nessuna velocità HT, un VHT rate
set azzerato e i quattro array vuoti che la tabella elenca dopo. L'unico flag
che conta è `NEED_PTK_4_WAY`, quello che `ath11k_peer_assoc_h_crypto` mette
quando la rete ha un elemento RSN: dice al firmware di aspettarsi un handshake
prima che quel peer possa portare dati.

## 1289 — leggere gli anelli di ricezione

k134 ha chiuso l'associazione per bene: **peer assoc accettata** (evento
0x6006 undici millisecondi dopo), **vdev up** con association id 11, e il
firmware ancora vivo cinque secondi più tardi, con i beacon che continuavano
ad arrivare. Dalla scansione al vdev up funziona tutto.

E l'access point continua a buttarci fuori dopo quattro secondi con reason 2,
perché il four-way non comincia mai. Non comincia perché il suo primo
messaggio è un **frame dati**, e i frame dati finiscono negli anelli di
destinazione del REO — che costruiamo da k111 e non abbiamo mai letto.

Quindi li leggiamo. La testa di un anello di destinazione la scrive l'hardware
nella parola ombra a `g_rdp_pa + id * 4`, la coda la avanziamo noi a `r2 + 4`.
Ogni voce è di sedici parole; le prime due sono il *buffer address info*: la
bassa è l'indirizzo fisico, l'alta porta i suoi otto bit alti, il manager nei
bit 8..10 e il **cookie** sopra. Quel cookie è l'indice di refill che abbiamo
scritto in `dp_lmac_rings`, quindi il frame sta a
`g_rxbuf_va + cookie * 2048` e si legge direttamente senza tradurre indirizzi.

Per ora riporta soltanto: la voce e una finestra del buffer, sedici volte.
Basta per sapere se l'access point ci sta parlando, e per riconoscere un
frame EAPOL quando lo fa.

## k137 — il percorso di ricezione non parte proprio

Il censimento con gli anelli LMAC dentro dà una risposta sola e molto netta:

	up+0s rx_refill  htt 0  hp 256 tp 0
	up+5s rx_refill  htt 0  hp 256 tp 0

L'anello di refill ha la testa a 256 (centoventotto buffer da due parole) e la
coda **ferma a zero**, cinque secondi dopo che il vdev è up e mentre l'access
point ci sta parlando. Il firmware non prende **nemmeno un buffer**. E tutti e
quindici gli anelli UMAC restano a zero, compresi quello di eccezione e quello
di rilascio: non è che i frame finiscono altrove, è che il percorso di
ricezione non si avvia.

Cosa è già stato verificato e **non** è la causa:

- la testa dell'anello di refill viene scritta (`filled * esz`, in parole);
- i tre `HTT_H2T_MSG_TYPE_SRING_SETUP` partono e sono nella forma giusta:
  `msg_type[7:0]`, `pdev_id[15:8] = mac_id + 1 = 1`, `ring_id[23:16]`,
  `ring_type[31:24]`, con rx_refill id 0 tipo 1, mon_status id 1 tipo 1,
  rxdma_err id 7 tipo 0, e `LOOP_CNT_DIS` sui due software→hardware;
- `info1` porta `ring_size = entries * esz` e `ring_entry_size = esz`;
- per il percorso dati normale ath11k **non** manda
  `RX_RING_SELECTION_CFG`: quello è solo per la modalità monitor.

Le due piste aperte, in ordine:

1. **Il pdev.** In DBS la phy a 2,4 GHz è `phy 1 -> pdev 2`, mentre gli anelli
   li abbiamo consegnati con `pdev_id = 1`, che in quel modo è la phy a 5 GHz.
   Gli anelli potrebbero essere appesi alla radio sbagliata.
2. **MSI e soglie.** Mandiamo `ring_msi_addr`, `msi_data`, `intr_info` e
   `info2` tutti a zero; ath11k li riempie, e la soglia bassa di `info2` è
   come un anello software→hardware chiede altri buffer.

## 1293 — gli anelli di ricezione come li vuole QCA6390

Riempire l'anello di stato del monitor (1292) non è servito: k138 mostra
ancora testa 256 e **coda zero** sull'anello di refill, nessun buffer preso.
Il firmware da quell'anello non li avrebbe presi comunque.

Il perché sta in un commento dentro `ath11k_dp_tx_get_ring_id_type`:

> for QCA6390, host fills rx buffer to fw and fw fills to rxbuf ring for each
> rxdma

Il chip ha `rx_mac_buf_ring = true` — l'avevo annotato come `false`, ed era
sbagliato — e questo cambia tutta la forma della consegna:

- l'anello che riempie l'host **non** è un anello hardware: va consegnato come
  `HTT_HOST1_TO_FW_RXBUF_RING` (id 5), tipo **software→software** (2), con il
  campo pdev al mac id **nudo** (0), non mac id + 1;
- il firmware ne tira fuori i buffer vuoti e li mette lui in **un anello
  hardware per rxdma**: quelli portano `HTT_RXDMA_HOST_BUF_RING` (id 0), tipo
  software→hardware (1), uno per mac, pdev 1 e pdev 2.

Noi consegnavamo l'unico anello pieno come `HTT_RXDMA_HOST_BUF_RING` su
pdev 1, e gli anelli per-rxdma non li creavamo affatto. Il firmware non aveva
da dove prendere buffer né dove mettere i frame: tutto quello che sta a valle
vuoto — anello di eccezione e di rilascio compresi — discende da lì.

Due mac vogliono due di tutto a valle (`num_rxdma_per_pdev = 2`), quindi
l'anello degli errori e quello di stato esistono ora in due copie, pdev 1 e
pdev 2. **Pdev 2 è la phy a 2,4 GHz**, che in DBS è dove vive il nostro vdev.

## 1294 — k139 ha reso la radio sorda, e perché

La forma nuova (1293) ha avuto un effetto netto e inatteso: **zero reti**.

	[76.182] SCAN COMPLETE, 0 networks in 0 frames

k137 ne sentiva sei, k138 tre. Nemmeno un frame di management — l'unica cosa
che non aveva mai smesso di funzionare. E il firmware era vivo tutto il tempo:
evento di start, un evento per canale, completamento, tutti puntuali. Stava
ascoltando e non sentiva niente.

Di tutto quello che k139 ha cambiato, l'anello di stato su **pdev 2** è quello
che può farlo: pdev 2 è il mac a 2,4 GHz, la scansione è a 2,4 GHz, e un
anello di stato consegnato **senza un filtro dietro** è un invito a dirottare
nella via di stato quello che si riceve. ath11k dopo la consegna manda sempre
un `RX_RING_SELECTION_CFG` con un filtro di default; noi quel messaggio non ce
l'abbiamo ancora, quindi la cosa onesta è non offrire affatto quegli anelli.

`sweetmon=1` li rimette, buffer e consegna, quando ci sarà un filtro.

## k140 — il percorso dati si muove, per la prima volta

Tolti gli anelli di stato, la radio torna a sentire (2 reti) e la novità è
questa:

	up+0s rx_refill  htt 5  hp 256 tp 256

**Coda uguale a testa: il firmware si è preso tutti e centoventotto i
buffer.** Da k111 a k139 quella coda era rimasta a zero in ogni singola
prova. La forma giusta della consegna (1293) era quella, e gli anelli di
stato senza filtro (1294) erano il motivo della sordità.

La catena completa regge: `VDEV STARTED`, `AUTHENTICATED`, `ASSOCIATED`
(AID 6), `peer assoc`, `vdev up`. Questa volta l'unica rete decente sentita
era a -82 dBm, quindi l'associazione è andata su una rete lontana.

Cosa manca ancora: negli anelli di destinazione del REO non arriva nulla.
Possibili ragioni, in ordine: nessun frame dati ci viene davvero mandato
(EAPOL perso a -82 dBm); oppure arriva e il REO lo scarta perché il peer non
ha una coda per quel TID a livello dati; oppure va rifornito l'anello di
refill, che adesso è vuoto perché il firmware ha preso tutto.

## 1297, 1298 — era fame di buffer

La scansione sentiva sempre meno reti: sei, tre, zero, due, due, una. Non era
il driver che peggiorava, era la stanza che si riempiva.

k143, con quattrocentottanta buffer invece di centoventotto: **cinque reti**,
sette frame. Il firmware spende un buffer per **ogni** frame che riceve,
compresi i management che poi ci inoltra via WMI. Un anello riempito una volta
sola al setup si svuota in un secondo o due, e da lì in poi la radio è sorda
in tutti i sensi che contano.

Il ciclo giusto restituisce ogni buffer dopo che il frame è stato letto
dall'anello di destinazione. Lì però non arriva ancora niente, quindi per ora
un buffer è perso nel momento in cui lo si consegna, e il sostituto onesto è
una riserva grande consegnata a ondate: duemilaquarantotto buffer, quattro
megabyte, rimpinguati ogni volta che il firmware ne ha presi abbastanza da
lasciare spazio. Il blocco degli anelli passa a otto megabyte.

Un anello sorgente è pieno quando la testa è una voce dietro la coda, quindi
lo spazio è `(coda - testa - esz)` modulo la dimensione in parole.

Da sistemare quando la ricezione darà segni di vita: restituire i buffer letti
invece di consumare la riserva.

## 1301, 1302 — i frame dati arrivano

Due bachi in fila, poi il risultato.

**1301.** Il patch 1299 ha smesso di mappare la riserva di buffer (una
`ml_io_map` grande è ciò che ha ucciso k144 e prima k64), ma la guardia in
`dp_refill` continuava a chiedere l'indirizzo **virtuale**: da lì in poi
usciva alla prima riga, sempre. k146 ha fatto tutto il giro — cinque reti,
associazione, vdev up — con testa 960, coda 960 e zero rifornimenti.

**k147, con la guardia corretta:**

	posted 510 more receive buffers, 1020 of 2048 used
	posted 510 more receive buffers, 1530 of 2048 used
	posted 483 more receive buffers, 2048 of 2048 used
	reo_dst1 +0: d191f800 0020fb00 0a0e1501 00000002 ...

Indirizzo buffer `0xd191f800`, manager 3, **cookie 1055** — un buffer che
abbiamo postato noi, restituito con dentro un frame. **Il percorso dati
funziona.**

**1302.** Il lettore invece no, in due modi. Avanzava la coda in **byte**
mentre l'hardware scrive la testa in **parole**, quindi percorreva quattro
posizioni per ognuna vera e stampava tre descrittori vuoti per ogni buono. E
mostrava i primi 128 byte del buffer, che sono la struttura dell'hardware
(`msdu_end`, `attention`, `msdu_start`, `mpdu_start`, `mpdu_end`, 120 byte di
header status): il frame viene dopo tutto quello, a un offset che cambia da
chip a chip. Invece di calcolarlo, si cerca l'ethertype **0x888e** — che è
come si annuncia il primo messaggio del four-way — e si stampa quello che
c'è intorno.

## k148 — il primo messaggio del four-way, in chiaro

Quattro descrittori su `reo_dst1`, uno al secondo (80.288, 81.308, 82.316,
83.322): è l'access point che ritrasmette il messaggio 1. Dentro il buffer,
all'offset 294:

	08 02 3a 01                          frame control: dati, from DS
	34 1c f0 ce 0f da                    addr1 = noi
	10 13 31 a1 4f bf                    addr2 = l'access point
	10 13 31 a1 4f bf                    addr3
	40 10                                sequenza
	aa aa 03 00 00 00 88 8e              LLC/SNAP + ethertype EAPOL
	02 03 00 5f                          EAPOL v2, tipo Key, 95 byte
	02                                   descrittore RSN
	00 8a                                key info: pairwise + ack = messaggio 1
	00 10                                lunghezza chiave 16
	00 00 00 00 00 00 00 01              replay counter
	aa 18 34 08 b6 a6 a1 71 ...          ANonce (32 byte)

Abbiamo quindi tutto per calcolare la PTK: PMK (già calcolata dalla
passphrase), i due indirizzi, l'ANonce, e un SNonce che generiamo noi.

**Quel che manca è la trasmissione dati.** Il messaggio 2 è un frame dati e
va messo nell'anello TCL — il percorso che non abbiamo ancora costruito. Gli
anelli ci sono (`tcl_data0` id 16, `tcl_status`, `tx_comp0`, `wbm_rel`), tutti
a zero: serve il descrittore `TCL_DATA_CMD`, il campanello, e la lettura dei
completamenti.

Nota pratica: in questa prova ci siamo associati a TISCALI-A14FBF, non
all'hotspot di prova, quindi la PMK calcolata è con la password sbagliata per
quella rete. Per chiudere davvero l'handshake serve la rete giusta.

## 1303 — la trasmissione dati e le quattro vie

Mancava un solo pezzo del percorso: mettere un frame in aria. Tutto il resto
c'era — l'anello `tcl_data0` esiste dalla 1311 dei primi tentativi, le sue
voci sono già inizializzate con il TLV `TCL_DATA_CMD` vuoto che vuole
`ath11k_hal_tx_init_data_ring` — ma nessuno vi aveva mai scritto.

**Il descrittore.** Sette parole dopo il TLV, esattamente come le scrive
`ath11k_hal_tx_cmd_desc_setup`:

	parola 1   indirizzo fisico del buffer, 32 bit bassi
	parola 2   8 bit alti | gestore 3 (SW0) nei bit 8..10 | cookie sopra
	parola 3   tipo buffer | encap native-wifi | nessuna cifratura |
	           ricerca indirizzi di default | ADDRY | metadati TCL in alto
	parola 4   la lunghezza
	parola 5   TID sovrascritto (il dato non-QoS non ha TID: ath11k passa 16
	           in un campo da 4 bit, che fa zero)
	parole 6,7 indice DSCP, indice di ricerca, cache set: zero

Il gestore 3 è quello che fa arrivare il completamento in `tx_comp0` invece
che alla lista del firmware. I metadati TCL (bit 0 tipo, bit 2..9 vdev, bit
10..11 pdev) sono come il firmware capisce di quale vdev si tratta: vdev 0,
pdev 0, con `sweettclpdev` per provare 2 se non basta.

La testa è un registro a `r2 + 0`, la coda torna nell'array ombra come per
tutti gli altri anelli, e sono entrambe contate in parole — la lezione della
1302, che qui era facile sbagliare di nuovo.

Gli otto buffer da mezzo kilobyte stanno dentro il blocco degli anelli, che è
già mappato: niente `ml_io_map` nuove nel momento sbagliato, che è come sono
morti k64 e k146.

**Le quattro vie.** Con il messaggio 1 in mano (ANonce, replay counter) e la
PMK già calcolata dalla passphrase, la PTK esce da `wpa_prf` su
"Pairwise key expansion" con i due indirizzi e i due nonce ordinati — prima
il minore, poi il maggiore, così i due capi calcolano la stessa cosa senza
dover concordare chi è chi. Quarantotto byte: 16 per firmare l'handshake, 16
per la chiave di gruppo, 16 per il traffico.

Il messaggio 2 è un frame dati normale: header 802.11 a tre indirizzi verso
il DS, LLC/SNAP, ethertype 0x888e, e il corpo EAPOL con il nostro nonce,
l'elemento RSN che avevamo messo nella richiesta di associazione, e un MIC
HMAC-SHA1 troncato a 16 byte calcolato con i primi 16 byte della PTK sul
frame EAPOL con il campo MIC azzerato. Il messaggio 4 è lo stesso senza
nonce, senza key data e con il bit secure.

Tutti e quattro i messaggi viaggiano in chiaro — la chiave viene installata
sui due capi solo dopo il quarto — quindi per rispondere non serve che
l'hardware sappia decifrare nulla.

Lo SNonce lo facciamo con quel che c'è: sei letture del contatore di cicli
passate per HMAC-SHA1 con la PMK come chiave. Non è un generatore
crittografico, e quando ci sarà un pool vero va rifatto.

**Il lettore.** La ricerca dell'ethertype EAPOL era dentro il limite dei
dodici frame da stampare, quindi dal tredicesimo in poi non guardavamo più
niente. Ora la ricerca è sempre, le stampe restano limitate, e la mappatura
del buffer viene liberata subito con `ml_io_unmap` invece di accumularsi.

## 1304 — mezza pagina

La 1303 compilava e il primo giro (k149) è arrivato fino in fondo, il secondo
giro della *stessa* immagine è morto a 78,8 s, nella finestra subito dopo che
il vdev è salito. Intermittente, e la ragione è esattamente questo:

	ml_io_unmap(addr, sz) -> pmap_remove(...); kmem_free(kernel_map, addr, sz)

`kmem_free` vuole pagine intere. `io_map` restituisce l'inizio della sua
allocazione **più** lo scostamento del fisico dalla pagina, e i nostri buffer
sono distanti due kilobyte: uno su due sta a metà pagina. Liberare quell'indirizzo
con una lunghezza di 2048 è come restituire mezza pagina presa in prestito da
un'altra parte. Succede solo quando un frame arriva davvero, e in k149 non ne
arrivò nessuno in quella finestra: da qui l'intermittenza.

La correzione è arrotondare: si mappa la pagina (`ba & ~0xfff`, 0x1000), si
legge allo scostamento, e si libera la pagina. Due kilobyte da un confine di
due kilobyte non attraversano mai la pagina, quindi una pagina basta sempre.

**Il riciclo.** La riserva di 2048 buffer era a uso singolo, e in k149 era
esaurita a 72,6 s — prima che la scansione finisse. Ora ogni buffer letto
torna in una lista di liberi da cui `dp_refill` pesca prima di prenderne uno
nuovo. È il ciclo che la 1301 prometteva e non aveva.

**Due guardie.** Un `while (coda != testa)` che avanza di `esz` gira per
sempre se la testa non è un multiplo di `esz`. Non è ancora capitato, ma
costa una variabile e un kernel appeso costa tre minuti.

**I beacon.** Con il vdev su, il firmware inoltra ogni beacon della stanza:
venti al secondo, due righe di log a testa. In k149b hanno riempito il log sei
secondi dopo che il vdev era salito, cioè esattamente dove comincia la parte
che ci interessa. Dal ventunesimo in poi l'annuncio non si stampa più; i frame
si analizzano e le reti si stampano come prima.

## 1305 — le due mappature che non sono una coppia

La 1304 ha allineato alla pagina e non è bastato: k150 è morto allo stesso
punto, un secondo e mezzo dopo che il vdev era salito. La prima riga del log
del giro dopo lo dice senza giri di parole — *"iBoot didn't extract panic log
from previous session crash"* — quindi è un panic, non un blocco.

E in `osfmk/arm/io_map.c` c'è scritto perché:

	kmem_alloc(unmappable ? kernel_map : io_submap, &start, alloc_size,
	    KMA_NOFAIL | KMA_PAGEABLE | (unmappable ? KMA_DATA : KMA_PERMANENT), ...)

`ml_io_map` passa `unmappable = false`: prende dal **io_submap** — trentadue
megabyte che i driver SWEET mappano una volta e non restituiscono mai, come
dice il commento lì sopra — e con **KMA_PERMANENT**. `ml_io_unmap` fa
`kmem_free(kernel_map, ...)`. Mappa sbagliata e allocazione permanente: non
sono una coppia, e passare l'indirizzo dell'una all'altra fa panic.

Quella che si smonta è `ml_io_map_unmappable(pa, size, VM_WIMG_IO)`, che
alloca da `kernel_map` con `KMA_DATA`; il suo opposto è `ml_io_unmap`.

Perché intermittente: il panic scatta solo quando arriva davvero un frame
dati, e in k149 (primo giro della stessa immagine) in quella finestra non ne
arrivò nessuno — il log non ha una sola riga `SWEET RX`.

## 1306 — le finestre, mappate una volta

La 1305 ha accoppiato le funzioni giuste e k151 è morto allo stesso punto. La
ragione è più semplice di quanto cercassi: **in quest'albero `ml_io_unmap` non
la chiama nessuno.** `video_console.c` e `sweet_gpu.c` usano
`ml_io_map_unmappable` e non smontano mai; `io_map.c` dice in testa che i
driver SWEET «mappano con ml_io_map() e non smontano mai». Smontare è un
sentiero mai percorso, e percorrerlo cento volte al secondo lo si paga.

Quindi si fa come `gpu_io`: finestre da due megabyte mappate alla prima
richiesta e tenute. Tre coprono la riserva da quattro megabyte qualunque sia
il suo allineamento, e un buffer a due kilobyte da un confine di due kilobyte
non ne attraversa mai una. Zero lavoro di VM per frame.

**Il controllo sull'ethertype.** `88 8e` può capitare per caso in due
kilobyte di descrittore di ricezione, e seguire una coincidenza dentro
l'handshake significa calcolare una chiave dal rumore. Ora si guarda anche che
trenta byte prima ci sia un frame dati e sei byte prima l'inizio di uno SNAP.

**Il riciclo acceso.** La 1304 ha dato ai buffer la strada del ritorno e ha
lasciato in piedi la guardia in testa a `dp_refill` che tornava subito quando
la riserva era spesa: il riciclo non è mai girato.

## 1306/k152 — il messaggio 2 è andato nell'anello

Niente panic, log fino a 191 s, e la sequenza intera:

	[80.242] ASSOCIATED, association id 17
	[81.252] SWEET WPA: EAPOL in, key info 0x8a pairwise ack
	[81.252] SWEET WPA: pairwise transient key: signing 2a 4d 05 4d, traffic 03 3c 52 47
	[81.252] SWEET WPA: sending EAPOL key info 0x10a, 22 byte di key data, frame 153 byte
	[81.252] SWEET TX: frame 2, 153 byte, slot 1, head 16 tail 8, meta 0x1

La testa del `tcl_data0` avanza di otto parole per volta e **la coda la
segue**: l'hardware legge i nostri descrittori. Il riciclo dei buffer gira
(`rx_refill hp 8 tp 8`). Il kernel è vivo dieci secondi dopo.

Ma l'access point ritrasmette il messaggio 1 quattro volte (replay 01..04) e
non arriva **nessun completamento**: `tx_comp0` a zero, `tcl_status` a zero,
`wbm_rel` a zero, mentre `tcl_data0` è a 32/32. Un frame consumato e mai
completato è andato a un mac che non ascolta.

## 1307 — mac e pdev, quattro tentativi

ath11k mette sempre mac zero nel descrittore, perché con `single_pdev_only`
ha un pdev solo e il modo hardware predefinito del firmware copre entrambe le
bande. Noi non siamo in quella posizione: su questo chip il modo predefinito
è solo 5 GHz, abbiamo chiesto DBS per avere i 2,4 GHz, e in DBS il nostro
vdev sta sulla phy 1, che è il pdev 2.

Quindi mac e pdev del descrittore sono le due cose che più probabilmente
sbagliamo, e l'access point ci dà quattro tentativi prima di buttarci fuori:
una combinazione per ritrasmissione, `sweettclsweep=0` per fermare il giro e
`sweettcllmac`/`sweettclpdev` per fissarli.

## 1308/1309 — otto combinazioni e nessun completamento

k153 ha provato mac e pdev, zero e uno, tutte e quattro: niente. k154 ha
provato i metadati che nominano il peer (il firmware ci dà il suo id
nell'HTT peer map: vdev 0, peer id 2) e gli altri due valori di pdev: niente.
Otto descrittori diversi, tutti consumati dal TCL, nessun completamento in
`tx_comp0`, niente in `tcl_status`, niente in `wbm_rel`.

Il descrittore però è giusto parola per parola — l'ho ricontrollato campo per
campo contro `ath11k_hal_tx_cmd_desc_setup` e le maschere di `hal_desc.h`.

**La crittografia è giusta.** La PMK che il kernel calcola dalla passphrase,
`4c ff c5 c1 14 d3 d9 6a`, coincide byte per byte con
`hashlib.pbkdf2_hmac('sha1', passphrase, ssid, 4096, 32)` calcolata qui
fuori: `hmac_sha1` e `pbkdf2_sha1` nel kernel sono corretti.

Quindi la 1309 fa due cose. Mette i due nonce nel log, così la PTK si può
ricalcolare fuori dal telefono e confrontare. E manda il messaggio 2 **anche
per la via della gestione** — quella con cui sono uscite autenticazione e
associazione — alternata a quella dei dati: se il firmware porta un frame
dati anche per quella strada, si scopre in un giro solo se l'aritmetica delle
chiavi è giusta e se quel che è rotto è soltanto il percorso dati.

## k155 — HANDSHAKE RISPOSTO

	[80.157] SWEET WPA: EAPOL in, key info 0x8a pairwise ack
	[80.157] SWEET WPA: anonce +0: f4 8c 34 4e e4 2a 51 31 aa 45 6e 87 01 96 0b d8
	[80.157] SWEET WPA: snonce +0: 14 7e 40 d8 76 ca 99 c6 9d 56 85 d1 54 54 da 2d
	[80.157] SWEET WPA: sending EAPOL key info 0x10a, 22 byte di key data, 153 byte, management path
	[80.180] SWEET WPA: EAPOL in, key info 0x13ca pairwise mic ack install
	[80.180] SWEET WPA: sending EAPOL key info 0x30a, 0 byte di key data, 131 byte, data path
	[80.180] SWEET WPA: FOUR-WAY HANDSHAKE ANSWERED
	[80.191] SWEET TX: completion +0: d164a078 00000300 00000008 01124801 ...

Ventitré millisecondi tra il nostro messaggio 2 e il messaggio 3
dell'access point, con i bit `install` e `secure` accesi. **L'access point ha
accettato il nostro MIC**: la PTK è giusta, la PMK è giusta, l'ordinamento
degli indirizzi e dei nonce è giusto, il MIC HMAC-SHA1 troncato a sedici byte
è giusto. Tutta l'aritmetica WPA2 in kernel funziona.

Due cose si imparano insieme:

**La via della gestione porta anche un frame dati.** Il messaggio 2 è uscito
con `WMI_MGMT_TX_SEND`, la stessa strada di autenticazione e associazione, e
l'access point l'ha ricevuto. Per ora è la strada che funziona.

**E il percorso dati, questa volta, ha risposto.** Il messaggio 4 è andato
nell'anello TCL e un completamento è tornato in `tx_comp0` (`hp 8`), il primo
da quando l'anello esiste. Perché adesso e non negli otto tentativi
precedenti resta da capire: la differenza visibile è che qui l'handshake è
arrivato *prima* del `peer assoc` e del `vdev up`.

Resta da fare: installare la PTK con `WMI_VDEV_INSTALL_KEY`, autorizzare il
peer, e vedere se l'access point ci tiene associati.

## k160 — IL COLLEGAMENTO FUNZIONA

L'access point ci ha dato un indirizzo. Dal buffer 1057, in chiaro, decifrato
dall'hardware con la PTK che abbiamo calcolato noi:

	08 4a 2c 00                      dati, dal DS, ritrasmesso, protetto
	34 1c f0 ce 0f da                a noi
	10 13 31 a1 4f bf                dall'access point
	10 13 31 a1 4f be                per conto del router
	50 ba                            sequenza
	01 00 00 20 00 00 00 00          intestazione CCMP
	aa aa 03 00 00 00 08 00          SNAP, IPv4
	45 00 01 48 ... 40 11 f2 41      IPv4, 328 byte, UDP
	c0 a8 01 01 -> c0 a8 01 fd       da 192.168.1.1 a 192.168.1.253
	00 43 00 44                      porta 67 -> 68: DHCP dal server al client
	02 01 06 00                      bootp: una RISPOSTA
	... c0 a8 01 fd                  yiaddr: **192.168.1.253**
	... 34 1c f0 ce 0f da            chaddr: il nostro indirizzo

Il percorso completo: il nostro discover esce dall'anello TCL, l'access point
lo conferma, il router risponde, l'hardware decifra con la chiave pairwise e
la trama arriva nel nostro buffer. **La radio funziona come stazione WPA2.**

### Come ci siamo arrivati, in tre errori

**1315 — il vdev prima dell'indirizzo.** `wmi_peer_set_param_cmd` è
`tlv_header, vdev_id, peer_macaddr, param_id, param_value`. Io avevo messo
l'indirizzo per primo, quindi il firmware leggeva come numero di vdev i primi
quattro byte del BSSID, `0xa1311310`, e assertiva. Il disassemblato di
`0x1008758` lo diceva senza ambiguità: un accessore che pretende un indice
non maggiore di diciassette e minore del contatore configurato. Il comando
install key accanto ha la stessa forma ed era scritto giusto — ecco perché
era l'unico dei due a sopravvivere.

**1313 — come l'abbiamo isolato.** Tre cose succedevano nella stessa finestra
di 165 ms: l'install key, l'autorizzazione del peer, e la prima trama cifrata
che l'access point manda appena la chiave è dentro. `sweetpost` le separa:
con 1 (solo chiave) il firmware è rimasto vivo, e il colpevole era scoperto.

**1317 — l'ethertype otto byte più in là.** Una trama protetta porta
l'intestazione CCMP fra l'header 802.11 e lo SNAP, e l'hardware la lascia al
suo posto anche dopo aver decifrato. Leggevo l'ethertype a +30 e trovavo
zero; sta a +38.

### Il giro di prova, oggi

Build 20 s (non 70: quello che misuravo erano le mie attese), guardiano che
la lancia staccata, `bf-run.bat` che sonda invece di contare, e
`sweetpciedelay` da 20 a 4 secondi. Nel kernel il lavoro Wi-Fi comincia a
14 s invece di 37 e l'handshake arriva a 57 invece di 80.

### Da qui

Il prossimo pezzo è `en0`: l'interfaccia di rete in XNU, così il DHCP lo fa
iOS e non il driver a mano. `HANDOFF.md` descrive la strada già percorsa sul
Pixel 4 — patch `0900-en0-Apple80211-for-wifid` da ios-topaz, `ifnet`,
`IO80211Controller` — con la differenza che lì la radio sta in userland
dietro `/dev/wlan` e qui sta nel kernel.

## k161–k164 — en0 c'è, iOS non lo configura

`bsd/dev/apollo_sta.c` (patch 1318) mette l'interfaccia di iOS sopra la radio
che sta nel kernel. Tutto quel che sta sopra era già scritto per il Pixel 4 e
non è stato toccato: `redwood_net.c` fa en0 con la KPI delle interfacce e
parla Ethernet, `redwood_sta.c` è lo strato stazione, `redwood_apple80211.c`
risponde a wifid. La conversione fra Ethernet e 802.11 sta in `apollo_pcie.c`,
accanto agli anelli; la lunghezza della trama ricevuta si legge dal
descrittore, `msdu_start.info1` a +96, bit 13:0.

**Quel che funziona.**

	[58.704] net: en0 attached on qca6390 (a radio), link down
	[58.704] net: the link (qca6390) is up
	[58.704] apollo wifi: en0 and the station are up for iOS
	[61.643] apollo wifi: en0 in, 342 bytes, type 0800
	[69.398] apollo wifi: en0 in, 42 bytes, type 0806
	[147.418] net: so far 0 frames sent, 2 received (384 bytes); dropped: 0 out, 0 in

Le trame salgono: un'offerta DHCP e un ARP sono arrivati dalla radio fino allo
stack di iOS, zero scartate. E wifid è pienamente ingaggiato — legge SSID,
BSSID, canale, stato (4), rete corrente, capacità della scheda, canali
supportati, e poi continua a interrogarli:

	apple80211: wifid gets 103 (CURRENT_NETWORK) ... answered   (19 volte)
	apple80211: wifid gets 19 (POWER) ... answered              (17 volte)

**Quel che non funziona: iOS non trasmette niente.** Zero trame in uscita, mai.
Non è un problema del percorso dati — quello porta e riceve — ma di chi
dovrebbe decidere di usarlo.

Tre tentativi, tutti e tre a vuoto:

- **en0 come Ethernet** (1320): iOS non ha un servizio di rete per
  un'interfaccia cablata su un telefono. Il link sale, un ARP arriva, e
  configd non parte.
- **wifid soddisfatto** (1322): la scansione risponde di sì con i risultati
  del boot, la join accetta la rete su cui già siamo, e all'attacco si
  annunciano accensione e collegamento. wifid interroga tutto e si acquieta,
  ma non consegna.
- **la rete presentata come aperta** (1323, `sweeten0open`): niente elemento
  RSN nei risultati e AUTH_TYPE senza WPA2, perché una rete protetta la cui
  passphrase non è in nessun portachiavi wifid non la configura. Non è
  bastato.

**Dove guardare la prossima volta.** L'ipotesi che resta, e la più promettente,
è che wifid pubblichi a SystemConfiguration soltanto le associazioni che ha
chiesto lui. Oggi gliela troviamo già fatta: en0 nasce associato. Invertire il
flusso — riportare IDLE all'attacco, servire la scansione, e passare a JOINED
solo quando wifid chiede di unirsi — gli darebbe l'associazione come sua. Il
guaio è che wifid chiede di unirsi solo a una rete che conosce, e questo
telefono non ha mai unito nulla dalle Impostazioni: serve il pannello Wi-Fi
funzionante e un tocco, oppure una voce scritta a mano nelle preferenze di
wifid.

## k165–k169 — iOS trasmette

Tre cose, e la terza era quella che contava.

**L'associazione chiesta da wifid** (1324). L'ipotesi di k164 era giusta: wifid
pubblica a SystemConfiguration le associazioni che ha chiesto lui, e la nostra
gliela trovavamo già fatta. Ora la stazione riporta IDLE finché wifid non chiede
di unirsi — la radio è sulla rete tutto il tempo, la richiesta non costa niente
— e `sta_join` accetta se la rete chiesta è quella su cui siamo. Un tocco su
TISCALI nelle Impostazioni e l'associazione diventa sua. `sweeten0idle=0` torna
al comportamento di prima.

**Il thread di ricezione** (1325). `dp_rx_poll` girava solo dentro `wifi_wait`,
durante la sequenza di avvio: dopo i primi settanta secondi nessuno leggeva più
gli anelli, e il collegamento di wifid saliva a 159 s perché nessuno gli portava
le trame. Ora c'è un thread che resta: due millisecondi fra un'occhiata e
l'altra mentre arriva roba, dieci quando è tranquillo.

**Il registro quieto dopo en0** (1326). Questo era il blocco vero.
`MiniIONetworkStackStart()` girava al tempo di `apollo_sta_init()`, cioè a
tredici secondi; l'InterfaceNamer di configd apriva il servizio, scriveva
`*QUIET*` nel registro, e `SCNetworkInterfaceCopyAll()` restituiva la lista
delle interfacce **prima** che en0 esistesse a cinquantotto. Risultato: wifid
trovava en0 per la sua strada, ci parlava, si univa alla rete e girava in
eterno, mentre configd non aveva mai sentito nominare l'interfaccia. Spostata la
chiamata dopo `redwood_net_attach`, il nominatore non può chiedere prima che ci
sia qualcosa da trovare — e iOS ha cominciato a trasmettere.

	[62.242] net: the link (qca6390) is up
	[62.274] apollo wifi: en0 out, 90 bytes, type 86dd to 33:33:00:00:00:16
	[62.276] apollo wifi: en0 out, 342 bytes, type 0800 to ff:ff:ff:ff:ff:ff
	[147.243] net: so far 43 frames sent (6102 bytes), 48 received (8036 bytes); dropped: 0 out, 0 in

Traffico nei due sensi, zero scartate. Le 86dd sono i rapporti del multicast
listener e mDNS di iOS; la 342 in broadcast è il suo DISCOVER del DHCP.

**Il tipo sta nel primo byte** (1328). `(q[1] & 0x0c) == 0x08` invece di
`q[0]`: `fc 0842` non passava il controllo e `084a` passava per caso, così le
offerte DHCP arrivavano al driver a singhiozzo e lì morivano.

## k170–k172 — la chiave di gruppo

La risposta in broadcast che il DHCP di iOS si aspetta è cifrata con la chiave
di gruppo, e quella sta nel messaggio tre della stretta di mano, dentro un KDE
avvolto secondo RFC 3394 con la KEK. Lo scarto usa `aes_decrypt_key128` e
`aes_decrypt_cbc` con IV a zero su un blocco solo — cioè ECB — da
`<libkern/crypto/aes.h>`, che qui è BearSSL (1329).

Due giri a vuoto: «la chiave di gruppo non si è scartata», poi «nessun dato di
chiave dal messaggio tre», con una lunghezza dichiarata di 55824 byte. Il dump
più lungo (1331) ha mostrato perché: **la stessa trama compare due volte nello
stesso buffer**, una prima copia tagliata a centoventi byte col MIC che si
ferma dopo sette, e una copia intera che comincia a +384. Leggere la prima dava
numeri senza senso. 1332 prende la prima copia che sia coerente con sé stessa —
la trama dichiara la propria lunghezza due volte, nel corpo e nel campo dei
dati di chiave, e dove le due non coincidono la copia è monca.

	[57.297] SWEET WPA: message three: body 151, key data 56, room 1632
	[57.297] SWEET WPA: FOUR-WAY HANDSHAKE ANSWERED
	[58.254] SWEET WPA: the group key is 16 bytes, index 1
	[58.254] SWEET WMI: installing the group key 1, 16 bytes

## k173 — l'offerta arriva e iOS la ignora

Rileggendo k171 con calma, **la chiave di gruppo non era il blocco**. Le
offerte arrivavano già prima, e in unicast — cifrate con la chiave a coppia:

	[62.276] apollo wifi: en0 out, 342 bytes, type 0800 to ff:ff:ff:ff:ff:ff
	[62.290] SWEET RX:   IPv4 192.168.1.1 -> 192.168.1.253, UDP 67 -> 68
	[62.290] apollo wifi: en0 in, 342 bytes, type 0800
	[80.855] SWEET NET: configd en0 add address 169.254.13.83

E continua: iOS ritrasmette il DISCOVER a 66.7, 71.1, 79.3, 88.0, 98.7, 104.9,
113.1, 121.8 — gli intervalli dell'arretramento esponenziale — e ogni volta il
router risponde, e ogni volta la risposta entra in en0. Quindi la trama buona
c'è, è intera (342 = 14 + i 328 byte dichiarati dall'intestazione IP), la
conversione da 802.11 a Ethernet è giusta (destinazione da addr1, sorgente da
addr3, SNAP scavalcato, lunghezza dal descrittore) — e il client DHCP di iOS
non la prende.

Due spiegazioni, e 1333 le distingue in un giro:

- **L'identificativo di transazione.** Il driver manda tre DISCOVER suoi dallo
  stesso indirizzo hardware (`sweetdhcp`). Se le offerte che vediamo rispondono
  a quelli, iOS vede risposte con un numero che non è il suo e le butta, come
  deve. 1333 stampa l'identificativo nei due sensi: se quello che esce da en0 e
  quello che entra coincidono, l'ipotesi cade.
- **La consegna a BPF.** IPConfiguration manda e riceve la stretta di mano
  attraverso BPF, non attraverso lo stack IP: finché il contratto non è
  concesso non c'è un indirizzo a cui lo stack possa rispondere, e la
  destinazione IP dell'offerta (192.168.1.253) non è ancora nostra, quindi
  `ip_input` la scarterebbe comunque. `redwood_net_input` chiama `bpf_tap_in`,
  ma `bpf_tap_in` non fa niente se nessun descrittore è attaccato
  all'interfaccia. 1333 registra `set_bpf_tap`, che BPF chiama quando un
  descrittore si attacca e quando se ne stacca: se quella riga non compare mai,
  nessuno sta ascoltando e l'identificativo non c'entra.

## k174–k178 — perché iOS non prende l'indirizzo che gli offrono

Tre scoperte, una dietro l'altra.

**Il cliente DHCP non è in ascolto quando la risposta arriva** (1333). La patch
stampa l'identificativo di transazione nei due sensi e registra `set_bpf_tap`,
che BPF chiama quando un descrittore si attacca all'interfaccia e quando se ne
stacca. k174 dice tutto al millisecondo:

	[62.681] net: en0 BPF tap mode 3: somebody is listening both ways
	[62.681] apollo wifi: en0 out, 342 bytes, type 0800 to ff:ff:ff:ff:ff:ff
	[62.681] net: en0 BPF tap mode 0: somebody is listening no more
	[62.697] net: DHCP in  reply, xid d2459a23, yiaddr 192.168.1.253, flags 0000

IPConfiguration apre un descrittore BPF, ci scrive il discover e lo richiude
nello stesso millisecondo — BPF gli serve per mandare, perché finché il
contratto non è concesso non c'è un indirizzo da cui mandare. Sedici
millisecondi dopo arriva la risposta e non c'è nessuno attaccato a riceverla.
Nemmeno lo stack IP può prenderla: è indirizzata a 192.168.1.253, l'indirizzo
offerto, che non è ancora nostro.

`bpf_attachd` chiama `dlil_set_bpf_tap` solo quando la lista dei descrittori
era vuota, e `BPF_TAP_DISABLE` solo quando si svuota: quelle coppie 3/0 sono
davvero zero → uno → zero. Non c'è nessun ascoltatore stabile.

**Il bit di broadcast in uscita non va** (1334, k175). Un cliente che non sa
ricevere a un indirizzo che non ha ancora alza quel flag e il servitore
risponde a 255.255.255.255. La trama esce con `flags 8000` — e il router smette
di rispondere del tutto, otto richieste in centosettanta secondi. Il sospetto è
la somma di controllo UDP azzerata; 1335 la corregge invece come la RFC 1624
(`HC' = ~(~HC + ~m + m')`) e sposta il rimedio dall'altra parte.

**La risposta resa broadcast all'ingresso** (1335). È quel che fa un relay
DHCP, e qui non costa niente perché la trama è già in mano nostra:
destinazione di collegamento a tutti (così `ether_demux` la marca broadcast),
destinazione IP a 255.255.255.255 (che `ip_input_check_interface` accetta
sempre, in testa), somma IP corretta per le due parole mosse — verificata
contro un ricalcolo completo, danno lo stesso numero — e somma UDP a zero, che
il nostro `udp_input` legge come «non calcolata».

In k177 funziona:

	[70.188] net: DHCP out request, xid 1e737718
	[70.206] net: DHCP in  reply, xid 1e737718, yiaddr 192.168.1.253
	[70.206] net: DHCP in: the answer is made a broadcast (xid 1e737718)

E iOS continua a chiedere. Due sonde in `udp_input` (1337) dicono dove va a
finire, e in k178 la risposta è spiazzante:

	[63.660] udp: a DHCP answer for 255.255.255.255, broadcast 1,
	         mbuf flags 0x100, checksum 0000

La riga «nessuno è legato alla porta 68» non compare. Quindi un socket c'era e
la risposta gli è stata consegnata. **Il cliente l'ha avuta e non l'ha usata.**
Resta da vedere, con `option 53` stampata nei due sensi (1338), se dopo
l'offerta parte una request o un altro discover.

## k176–k181 — la coda di trasmissione si ferma

Scoperta per caso guardando perché il router rispondeva ai DISCOVER del driver
e mai a quelli di iOS: la testa che scriviamo noi avanza, la coda che muove
l'hardware no.

	frame 11, 360 bytes, head  88 tail  80   ← l'ultimo consumato
	frame 40, 360 bytes, head 320 tail  88   ← trenta trame mai spedite

**Primo colpevole: la finestra dei registri senza lucchetto** (1336). Tutto
sopra 0x80000 si raggiunge scrivendo in 0x310c quale finestra l'apertura mostra
e poi toccando BAR + 0x80000 + lo scostamento. Due di queste in volo insieme si
intrecciano: un thread posiziona la finestra, un altro la sposta, e l'accesso
del primo finisce dove ha puntato il secondo. Dacché k165 ha dato alla
ricezione un thread suo, il campanello della trasmissione e la lettura degli
anelli corrono. Con lo spin lock lo stallo passa da undici trame a cinquanta —
la corsa era reale e non era la sola cosa.

**Non è il campanello perduto** (1337). Il thread di ricezione risuona la testa
se la coda è ferma da mezzo secondo. In k178 l'ha risuonata ventiquattro volte
su una coda che non si è mossa di un passo: l'hardware ha il descrittore e non
lo prende.

**Non è la lista dei descrittori di collegamento** (1339, 1340). Il censimento
di tutti gli anelli, preso nell'istante dello stallo, dice:

	tcl_data0   id  16  hp 88  tp 0  shadow 80
	tx_comp0    id 106  hp  0  tp 128 shadow 128
	wbm_rel     id 105  hp  0  tp 0   shadow 0

`wbm_rel` è l'anello attraverso cui il software restituisce al WBM i
descrittori di collegamento, e non è mai stato toccato — il che resta un difetto
vero e da riparare. Ma la misura ha detto di no: con sedicimila descrittori
invece di mille, k180 si è fermato dopo **una** trama invece che dopo undici.
Peggio, non sedici volte meglio.

**Dove resta la caccia.** I completamenti tornano e vengono drenati fino
all'ultima voce; la testa che scriviamo si rilegge dal registro giusta;
l'hardware semplicemente smette di consumare. I punti di arresto — 11, 14, 50,
27, 10, 1 — non seguono il numero di trame né la loro forma, e la trama su cui
si ferma è quasi sempre un DISCOVER da 360 byte diretto a tutti, che è anche
l'unica trama in broadcast che iOS manda. Il prossimo esperimento è lì: una
trama di pari lunghezza verso l'access point invece che verso tutti, e vedere
se la coda continua a correre.

## k182–k192 — il Wi-Fi funziona

Quattro difetti, uno dietro l'altro, e alla fine Safari naviga.

**1. La corsa sulla finestra dei registri** (1336). Tutto sopra 0x80000 si
raggiunge scrivendo in 0x310c quale finestra l'apertura mostra e poi toccando
BAR + 0x80000 + lo scostamento; senza lucchetto, due thread si intrecciano e
l'accesso del primo finisce dove ha puntato il secondo. Dacché k165 ha dato
alla ricezione un thread suo, il campanello della trasmissione e la lettura
degli anelli correvano.

**2. Il mio risuono del campanello** (1337, riparato in 1341). Leggeva la testa
senza il lucchetto di chi manda e riscriveva una testa vecchia: per un anello
sorgente portare indietro l'indice del produttore non è «suona di nuovo», è
«dimentica l'ultima trama». k177, senza risuono, arrivava a 50 trame; k178–k181,
con quello, a 27, 10, 1 e 1.

**3. La chiave di gruppo ammazza il firmware** (1344). Nessun giro prima di
k172 ha mai visto un SYS_ERR; tutti quelli da k172 in poi — il primo che ne
installava una — crashano fra i 7 e i 14 secondi dopo la stretta di mano, otto
volte su dieci. Non è il traffico: k181 è crashato a 64 s con en0 che non aveva
ancora mandato niente. È dietro `sweetgtk` e spenta: costa broadcast e
multicast in ricezione, e l'offerta DHCP arriva in unicast. **Resta da capire**:
il contatore di replay del messaggio tre, che passiamo a zero, e i due campi di
gruppo in fondo alla struttura di installazione.

**4. La trama ricevuta comincia a 384, non a 264** (1345). Questo era il muro.
264 era stato letto da una trama EAPOL il cui ethertype stava a 294, e per tre
settimane ogni trama è stata letta lì. Il dump di un buffer intero (k186) dice
cosa c'è davvero:

	+264: 08 42 ... [CCMP] aa aa 03 ... 45 00 01 48     ← 120 byte, poi finisce
	+384: 08 42 ... aa aa 03 00 00 00 08 00 45 00 01 48 ← la trama vera, intera
	+680: 63 82 53 63 35 01 02 36 04 c0 a8 01 01 ...    ← il cookie e le opzioni

I 120 byte a 264 sono `rx_mpdu_start.hdr_status`, la copia dell'inizio
dell'MPDU che l'hardware mette dentro il descrittore, e in ath11k
`DP_RX_HDR_STATUS_LEN` è 120 esatti. Tutto quel che era strano discende da lì:
le risposte DHCP con la coda piena di zeri (oltre il 120° byte copiavamo gli
avanzi del descrittore e poi i campi `sname` e `file`, vuoti, della seconda
copia), il cookie magico assente a 236, quindi nessun tipo di messaggio, quindi
non un DHCPOFFER e iOS che lo buttava — correttamente. E «il messaggio tre
compare due volte, la prima tagliata a 120 byte» era la stessa cosa vista
dall'altra parte. Anche «il CCMP resta dopo la decifratura» era sbagliato:
resta nella copia dentro il descrittore, non nella trama.

**5. La perdita dei buffer di ricezione** (1346) e **la loro moltiplicazione**
(1349). La lista dei buffer che hanno finito il giro era lunga 256 contro una
riserva di 2048: sotto carico un solo passaggio del lettore ne libera molti di
più, e ogni buffer oltre il tetto veniva letto, consegnato e poi non rimesso.
k188 ha smesso di ricevere al 116° secondo con la trasmissione ancora perfetta.
Ma togliere il tetto ha scoperto quel per cui stava: un buffer può finire in
lista due volte, e due volte in lista vuol dire due volte postato, quattro
volte restituito — k191 si è moltiplicato fino a 283.862 trame «ricevute» e 363
megabyte in 147 secondi, tutti gli stessi pochi buffer (il 1057 letto 488
volte). Ora c'è un byte per buffer che dice chi lo tiene.

**k192**, con tutto questo dentro:

	[235.625] net: so far 15609 frames sent (1.545.973 bytes),
	                      19742 received (17.721.750 bytes); dropped: 0 out, 0 in

Zero scartate, zero crash, zero buffer persi, e google.com e
tgcom24.mediaset.it caricati in Safari con le immagini.

### Cosa manca

- **La chiave di gruppo**, spenta perché ammazza il firmware: senza di lei non
  si riceve broadcast né multicast (quindi niente mDNS, AirDrop, Bonjour).
- **La scansione a caldo e il riaggancio**: `sta_scan` non fa nulla e serve i
  risultati della scansione di avvio, `sta_leave` risponde ENOTSUP. Spegnere e
  riaccendere il Wi-Fi dalle impostazioni lascia la rete fuori dalla lista
  finché non si riavvia il kernel.
- **`wbm_rel` non è mai stato toccato**: l'anello con cui il software
  restituisce al WBM i descrittori di collegamento. Non è la causa dei crash
  (k190 con ottomila descrittori è morto come k189 con mille) ma resta un
  difetto vero.
- **Qualche duplicato in ricezione sopravvive**: la guardia li rifiuta, ma
  arrivano ancora. Vale la pena capire da dove.

## k193–k197 — la passphrase viene da wifid

La rete e la sua passphrase erano compilate dentro il kernel: il telefono
sapeva agganciare una rete sola, e la passphrase stava in ogni immagine che
costruivamo, il che bastava da solo a renderle tutte impubblicabili.

**1350** ha spostato l'aggancio dopo l'avvio. `sweetjoin=2`, ora il difetto:
all'avvio si scansiona e basta, en0 va a iOS subito dopo la scansione senza
nessuna associazione, e il thread del Wi-Fi — l'unico che possa parlare al
firmware — resta a servire le richieste. Quando wifid chiede una rete per nome,
`sta_join` gliela passa con la chiave dell'utente e il thread fa associazione,
stretta di mano e chiavi come sempre. `sweetjoin=1` è il percorso di prima,
intatto. La credenziale wifid l'ha sempre consegnata: `redwood_apple80211.c`
la tirava già fuori dalla richiesta di associazione, come passphrase digitata
(cifrario 10) o come chiave fatta (cifrario 6).

Poi tre giri per capire perché la password non arrivava mai.

**k193**: wifid chiede di agganciare con **una chiave di zero byte e
autenticazione a sistema aperto**, benché gli avessimo consegnato i 22 byte di
RSN della rete in ogni risultato di scansione.

**1351**: rispondere `EAUTH`, che redwood_apple80211.c traduce nel risultato 21
di Apple80211, «invalid PMK». Funziona: iOS mostra «Incorrect password for
TISCALI-A14FBF» e poi il campo della password. Ma al Join la scheda si riapre
con la password ancora dentro, e nel log **non arriva nessuna seconda
associazione**: solo disconnessioni. La passphrase digitata non esce da wifid.

**1352**: `AUTH_TYPE` risposta anche da fermi (prima `ENXIO` finché non
associati). Non basta.

**1353 — la risposta.** Nella struttura del risultato di scansione c'è
`capability`, i due byte del beacon in cui il **bit Privacy** dice se la rete è
protetta. Non è mai stato riempito: zero dalla `memset` in cima, e zero vuol
dire rete aperta. Consegnavamo l'elemento RSN e due byte più avanti, nella
stessa struttura, dicevamo il contrario — e wifid credeva al campo. La scheda
della password lo diceva ad alta voce tutto il tempo, e per tre giri l'abbiamo
letta senza vederla: *«Open networks provide no security and expose all network
traffic.»* Ora `capability` vale ESS più Privacy quando c'è l'RSN.

	[126.055] wifid sets ASSOCIATE (authentication 0x1/0x8, a key of 32 bytes of kind 6)
	[126.055] apollo wifi: wifid asks to join "TISCALI-A14FBF" with a key
	[126.230] SWEET WPA: pairwise master key from wifid: 4c ff c5 c1 ...
	[130.493] SWEET WPA: FOUR-WAY HANDSHAKE ANSWERED
	[136.151] SWEET WIFI: "TISCALI-A14FBF": joined
	[138.913] SWEET NET: configd en0 add address 192.168.1.253
	[138.937] SWEET NET: configd route add 0.0.0.0 gw 192.168.1.1

`0x1/0x8` è WPA2 dove prima c'era `0x1/0`, e «32 byte di tipo 6» è la chiave
già derivata: iOS fa il PBKDF2 dalla password digitata e ci consegna il PMK,
così il kernel non vede mai la passphrase. E nelle Impostazioni ogni rete ha
finalmente il lucchetto.

Da qui il punto 1 del piano è chiuso: **nessun segreto nel sorgente, e il
telefono aggancia qualunque rete** di cui l'utente sappia la password.

## k198–k199 — sganciare, riscansionare a caldo, riagganciare (1354–1355)

I punti 2, 3 e 4 del piano, che sono tre facce della stessa macchina: fino a
qui il kernel sapeva agganciare una rete e basta. `sta_leave` rispondeva
`ENOTSUP` e `sta_scan` serviva la lista dell'avvio, così spegnere il Wi-Fi
dalle Impostazioni era un viaggio di sola andata e la lista delle reti era un
fossile.

**1354.** Una richiesta sola verso il filo che comanda la radio — join, leave,
scan — invece del solo `g_join_want`. `wifi_leave()` smonta l'associazione:
deautenticazione all'access point, `VDEV_DOWN` (0x5006, tag 0x05d),
`VDEV_STOP` (0x5007, 0x05e), `PEER_DELETE` (0x6002, 0x062), e la memoria della
stretta di mano azzerata. L'ordine è quello di ath11k, che su questo chip
ferma il vdev prima di cancellare il peer perché la tabella hardware mette
`vdev_start_delay` per il QCA6390 — lo stesso motivo per cui all'andata il
peer viene creato prima dello start.

Il comando di scansione è separato dal resto dell'avvio (pdev, lista canali,
vdev si fanno una volta), con un limite di una scansione ogni venti secondi:
wifid ne chiede una ogni due secondi col pannello aperto, e una stazione che
lascia il canale di continuo perde il collegamento. Il segnale riportato è
quello della scansione in corso e non più il più forte sentito dall'avvio.

Per accorgersi che il collegamento è finito ci sono tre strade: la trama di
deautenticazione, l'evento **0x6001** (il firmware rinuncia al peer) e il
**0xb001 motivo 1** (beacon miss, cioè il router spento). Gli id degli eventi
seguono lo stesso schema dei comandi — la scansione risponde su 0x3001, i
comandi vanno 0x3001 scan, 0x4003 pdev, 0x5005 vdev, 0x6001 peer, 0x7008
management — quindi 0x6001 nell'altro verso è `PEER_STA_KICKOUT`.

**Cosa ha detto k198.** Funziona quasi tutto, e il «quasi» aveva una coda
velenosa.

	[ 79.6] sgancio: deauth, vdev down, vdev stop, peer delete, off the air
	[ 86.4] riaccensione: scansione vera, 4 reti invece di 3 (una nuova)
	[108.9] riaggancio: una trama di autenticazione a -78 dBm, persa, rinuncia
	[184.2] riaggancio a mano: agganciato in dieci secondi
	[197.1] scansione a caldo da agganciati: 7 reti in 3 s, collegamento intatto
	[231.5] e un'altra: 8 reti, sempre senza cadere

La scansione a caldo da agganciati — il pezzo che temevo — non si sente
nemmeno. Il riaggancio invece è fallito per una trama sola persa: una
management frame è una trasmissione non riscontrata, perderne una è ordinario,
e noi rinunciavamo dopo la prima.

Poi la coda. `g_bss` veniva scritto al momento della richiesta di
associazione, non alla creazione del peer; l'aggancio fallito si è fermato
prima, quindi ha lasciato un peer nel firmware con `g_bss` ancora a zero. Lo
sgancio seguente ha mandato `PEER_DELETE` per `00:00:00:00:00:00` e il peer
vero è rimasto; il riaggancio dopo ha creato **lo stesso indirizzo una seconda
volta**. Da lì la stazione trasmetteva (TCL e tx_comp si muovevano) e non
riceveva più niente: `reo_dst` fermo, i DISCOVER del DHCP in uscita senza una
risposta. Associati, con la chiave installata e il peer autorizzato, e sordi.

**1355.** Quattro riparazioni: autenticazione e associazione chieste tre volte
invece di una, come fa mac80211; `g_bss` scritto alla creazione del peer, così
lo sgancio cancella sempre quello che ha creato; un aggancio che si ferma a
metà viene smontato e ritentato una volta; e il timeout non viene più
convertito in `EAUTH`. Quella conversione serviva quando wifid non ci mandava
mai la chiave e l'unico modo di fargli chiedere la password era dire che era
sbagliata; adesso la radio distingue da sé — `EAUTH` se l'access point ha
cominciato la stretta di mano e si è fermato (chiave sbagliata davvero),
`ETIMEDOUT` se non ha mai risposto — e «Incorrect password» non compare più
per una trama persa.

**1356 — e iOS non si riconnette da solo.** k199 lo dice senza margini: la
radio torna accesa, wifid chiede una scansione, riceve la lista con la rete
dentro, e poi ne chiede un'altra ogni cinque secondi per sempre. Trentuno
scansioni in una corsa, centocinquantasette risultati letti, nessuna richiesta
di aggancio. La passphrase ce l'ha — toccando la rete si aggancia senza
richiederla — quindi non è il portachiavi: è che la decisione non la prende,
quasi certamente perché l'elenco delle reti note è tenuto per interfaccia e la
nostra non la riconosce.

Così la rete se la tiene il kernel, che è quel che fa qualunque supplicant su
un apparecchio vero. Un filo di servizio in `apollo_sta.c` rimette a posto
l'ultima rete che wifid ha agganciato: sei tentativi dopo che l'interruttore
del Wi-Fi è stato spento e riacceso, dodici dopo una caduta del collegamento —
due minuti, il tempo che ci mette un router a riavviarsi — e **mai** dopo che
l'utente ha chiesto di andarsene, perché scegliere un'altra rete e dimenticare
una rete da qui si vedono uguali. La rete da rimettere viene messa da parte in
`sta_power(false)`, prima che la DISASSOCIATE che segue l'interruttore la porti
via.

**k200: il riaggancio automatico funziona.** Spegni il Wi-Fi, lo riaccendi, non
tocchi niente, e la rete torna su.

## k201–k202 — la chiave di gruppo, finalmente (1357)

Il punto 5 del piano, rimasto fermo da k172, si è sciolto in due giri — e non
perché abbiamo capito il firmware, ma perché il +384 aveva già riparato la
causa senza che lo sapessimo.

**k201**, la stessa identica immagine di k200 con `sweetgtk=1` e nessuna riga
di codice cambiata: **nessun SYS_ERR**. Firmware vivo a 95, 118, 143, 178
secondi, dove ogni corsa da k172 in poi moriva fra i sette e i quattordici
secondi dopo l'installazione. Il materiale della chiave lo estraevamo dal
messaggio tre letto all'offset sbagliato: consegnavamo spazzatura al firmware,
e il firmware moriva di quella. Un decimo di secondo dopo l'installazione:

	[90.197] buf 0: 10:13:31:a1:4f:bf -> 01:00:5e:00:00:fb type 0800
	[90.197] IPv4 192.168.1.162 -> 224.0.0.251, UDP 5353 -> 5353
	[90.197]   ... 5f 67 6f 6f 67 6c 65 63 61 73 74  (_googlecast._tcp.local)
	[90.197] apollo wifi: en0 in, 425 bytes

Il multicast della casa — Chromecast e Nest Hub che si annunciano in mDNS —
fino a en0. Era quel che mancava da sempre.

Al suo posto si rompe il DHCP: tredici richieste fuori, zero risposte, dove
k199 prendeva l'indirizzo in un secondo. L'ipotesi: le richieste DHCP vanno
tutte in broadcast, le trame di una stazione vanno cifrate con la chiave a
coppia qualunque sia la destinazione, e se il firmware comincia a usare quella
di gruppo per le nostre il router non le legge e le butta. Il broadcast in
entrata funziona, quello in uscita no.

**1357** fa dire a `sweetgtk` *quando*: 0 mai, 1 subito, qualunque altro numero
sono i secondi da aspettare dopo l'aggancio. La chiave viene messa dal filo che
comanda la radio, nel suo ciclo, non dal percorso dell'aggancio.

**k202, con `sweetgtk=25`:**

	net: so far 41551 frames sent (4636994 bytes), 74762 received (90230863 bytes);
	     dropped: 0 out, 0 in

Quarantunmila trame spedite, settantaquattromila ricevute, **novanta megabyte**,
zero scartate, zero crash, dodici minuti in piedi — contro le 19.742 trame e
17,7 MB di k192, che era il record. Safari naviga con la chiave di gruppo
installata, e in mezzo al traffico si vede arrivare la richiesta DHCP di un
altro apparecchio di casa (`from dc:4f:22:d3:a1:e3`), cioè il broadcast in
entrata che passa davvero.

Resta da provare il broadcast **in uscita** con la chiave installata: la prova
è il «Renew Lease» delle Impostazioni, che manda un DHCP in broadcast mentre la
chiave c'è. Finché non la facciamo, `sweetgtk` resta spenta per difetto.

### k203–k204 — i due campi in fondo, e il muro

`wmi_vdev_install_key_cmd` finisce con `is_group_key_id_valid` e `group_key_id`,
zero da quando il comando è stato scritto. Riempirli cambia tutto, in tutte e
due le direzioni.

**k203** (`is_group_key_id_valid=1`, `group_key_id=`l'indice vero, 2):

	[67.849] net: DHCP out request REQUEST ... to ff:ff:ff:ff:ff:ff
	[67.866] net: DHCP in  reply ACK, yiaddr 192.168.1.253
	[68.119] SWEET MHI: *** SYS_ERR: the QCA6390 firmware crashed ***

Diciassette millisecondi per la risposta, dove k201 con gli stessi campi a zero
ne aveva mandate tredici senza riceverne nessuna. Il broadcast in uscita
dipende da quei campi, non c'è dubbio. E duecentocinquanta millisecondi dopo il
firmware crolla — il primo SYS_ERR da k172.

**k204** (`is_group_key_id_valid=1`, `group_key_id=0`) dice quale dei due:
il flag. Risposta DHCP in ventotto millisecondi, crash trecentosessanta
millisecondi dopo. L'indice non c'entra.

E in tutte e due le corse compare una riga che prima non c'era mai stata:

	[67.234] net: DHCP in request REQUEST, xid 8a1a085f ... from 34:1c:f0:ce:0f:da

È la *nostra* richiesta che ci torna indietro: l'access point rimanda alla rete
le trame indirizzate a un gruppo che gli arrivano da una stazione, cifrate con
la chiave di gruppo. Quindi col flag acceso il nostro broadcast va davvero in
onda — e qualcosa, fra il mandarlo e il riceverne l'eco, ammazza il firmware
entro quattro decimi di secondo.

Dove siamo, in due righe: **con i campi a zero** la radio è solida (k202: 90 MB
in dodici minuti) e riceve multicast e broadcast, ma quel che mandiamo a un
gruppo non arriva all'access point — niente ARP in broadcast, niente Bonjour in
uscita, e il DHCP va fatto prima di installare la chiave (`sweetgtk=25`).
**Con il flag acceso** funziona tutto e il firmware muore. Il prossimo passo è
capire quale delle due cose lo uccide: provare a non trasmettere nulla in
broadcast col flag acceso, e guardare il contatore di replay del messaggio tre,
che continuiamo a passare a zero.

### k203–k209 — l'indice della chiave di gruppo, e la casella calpestata

Dopo k202 restava una cosa sola da capire, e ci sono volute sette corse perché
la domanda era mal posta. La storia, nell'ordine in cui si è chiarita.

**k203–k204.** `is_group_key_id_valid` e `group_key_id`, i due campi in fondo a
`wmi_vdev_install_key_cmd`, zero da sempre. Riempirli fa arrivare la risposta
DHCP in diciassette millisecondi — e ammazza il firmware duecentocinquanta
millisecondi dopo. k204 dice che è il flag e non l'indice: con l'indice a zero
il comportamento è identico. In tutte e due le corse compare una riga mai vista
prima, la nostra richiesta in broadcast che torna indietro riflessa
dall'access point.

**k205.** Col flag acceso e il driver che ingoia tutto ciò che è indirizzato a
un gruppo, il firmware **vive**. Quindi è trasmettere verso un gruppo, col flag
acceso, che lo uccide. Il flag resta fuori.

**k206.** Le stesse identiche impostazioni di k201 — flag spento, chiave
all'aggancio — e tutto funziona: DHCP completo, 11,6 MB, zero scartate. Quindi
k201 era un caso. Conclusione affrettata: «la chiave di gruppo va bene così».

**k207.** 1362 accende la chiave per difetto, ma di interruttori ce n'erano due
e il secondo, dentro `wifi_install_gtk`, era rimasto a zero da k172. La corsa
va senza chiave — e **non riceve niente**: zero trame a en0 in centocinquanta
secondi, con la trasmissione che funziona. (k192 navigava senza chiave, quindi
fra k200 e oggi qualcosa nel percorso di ricezione è cambiato. Annotato, non
spiegato.)

**k208.** Chiave installata davvero, e di nuovo niente DHCP. Qui il log ha dato
la risposta, contando i destinatari delle trame ricevute dopo l'aggancio:

	k208:    12  ff:ff:ff:ff:ff:ff      k206:  11343  34:1c:f0:ce:0f:da
	         10  01:00:5e:00:00:fb               345  ff:ff:ff:ff:ff:ff
	          2  34:1c:f0:ce:0f:da (le due EAPOL, prima della chiave)

Broadcast e multicast arrivano, l'unicast no — e la risposta DHCP è unicast.
A quel punto l'indice della chiave di gruppo allinea tutte le corse senza
eccezioni: **1 in k201, k205 e k208, unicast morto; 2 in k203, k204 e k206,
tutto a posto.** L'access point li alterna a ogni associazione, e noi
credevamo di guardare la fortuna.

**1364, k209.** Le due chiavi vengono installate contro lo stesso peer —
l'indirizzo dell'access point — e a distinguerle restano l'indice e il flag di
gruppo. Se il firmware archivia la chiave di gruppo dell'indice 1 sopra la
casella che usa quella a coppia, rimetterla dopo costa un comando:

	[61.012] the group key is 16 bytes, index 1
	[61.012] installing the group key 1
	[61.341] the pairwise key again, after the group one
	[66.409] net: DHCP in reply ACK, yiaddr 192.168.1.253

Indice 1, la risposta DHCP sessanta millisecondi dopo l'aggancio, 23.409 trame
unicast e 9,5 MB nella corsa lunga, zero scartate, nessun SYS_ERR. **Il punto 5
è chiuso**: chiave di gruppo installata all'aggancio, sempre, qualunque indice
scelga il router.

### Nota di servizio: gli attrezzi rifatti

Il contenitore in cui lavoro è stato sostituito e si è portato via l'albero dei
sorgenti, gli attrezzi per impacchettare le immagini, i firmware del telefono e
il DTB. Ricostruito tutto: l'albero applicando le 521 patch del repo una per
una (`apollo_pcie.c` combacia con l'ultimo stato noto), i firmware di GPU e
Wi-Fi dal PC, il **firmware del touch e il DTB tirati fuori da dentro
apollo-k206.img**, dove stavano già impacchettati. `tools/mkbootimg-mini.py`
rifà l'intestazione Android v2 perché il download di AOSP non passa dal proxy,
e `tools/apollo-k1.sh` non muore più a metà quando gli argomenti passati
coprono tutti i predefiniti. Verifica: l'immagine ricostruita è identica a
k206 byte per byte, salvo i venti byte dell'identificativo SHA1 e la firma AVB,
che il bootloader sbloccato non guarda.
