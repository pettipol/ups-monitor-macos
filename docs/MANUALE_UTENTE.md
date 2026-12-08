# UPS Monitor Mac preview.7 — Manuale utente

Questo manuale descrive la preview.7, build 6. La precedente app notarizzata era la preview.6, build 5. [Versioni, sorgenti e checksum](https://github.com/pettipol/ups-monitor-macos/releases).

Scarica l’immagine arm64 notarizzata e con ticket: [UPS-Monitor-0.1.0-preview.7-macOS-arm64.dmg](https://github.com/pettipol/ups-monitor-macos/releases/download/v0.1.0-preview.7/UPS-Monitor-0.1.0-preview.7-macOS-arm64.dmg). Verifica lo SHA-256 con il [file checksum pubblicato accanto alla DMG](https://github.com/pettipol/ups-monitor-macos/releases/download/v0.1.0-preview.7/UPS-Monitor-0.1.0-preview.7-macOS-arm64.dmg.sha256) e consulta la [release preview.7](https://github.com/pettipol/ups-monitor-macos/releases/tag/v0.1.0-preview.7) per le note.

Dopo aver aperto l’app installata, scegli l’icona sulla barra dei menu → **Open details** e controlla **App status**. **Apple** indica il percorso nativo delle sorgenti di alimentazione macOS. **Managed** è un lettore separato e resta inattivo finché non scegli **Start operational session**; le letture avanzate richiedono quell’avvio esplicito. La preview.6 comunica al widget un errore terminale del lettore gestito. Il campione conservato resta riferito all’orario mostrato. La regressione dello stato di errore è stata simulata e non provata su hardware reale.

## Novità della preview.7

La build 6 può mostrare la tensione della batteria Apple in una cella libera del widget medio. Aggiunge anche la registrazione facoltativa delle letture Managed nei grafici dello storico locale. Lo storico è stato verificato con casi sintetici e replay offline di quattro campioni reali SMC1500I acquisiti sulla preview.6, inclusi riapertura di SQLite, grafici ed esportazioni. Non è una nuova sessione USB della preview.7. La sessione fisica descritta qui sotto resta una prova della preview.6 build 5 e del suo lettore. Consulta i [collaudi hardware](COMPATIBILITY.md) e le [informazioni sulla privacy](PRIVACY_AUDIT.md).

Una sessione breve separata sulla DMG notarizzata preview.6 build 5 ha usato
un SMC1500I alimentato dalla rete: quattro campioni hanno superato la
validazione. Dopo Stop, il lettore Managed incluso nel bundle è terminato
normalmente e ha rilasciato USB. L’app ha riportato carica,
autonomia stimata, tensioni, frequenze, corrente in uscita, temperatura e
carico; W e VA erano derivati e Wh stimati sul tempo coperto. Non sono state
provate l’alimentazione a batteria né la precisione rispetto a un contatore. In
build 5 le letture Managed non venivano salvate nei grafici. Questa prova
fisica non verifica il nuovo percorso dei grafici nella preview.7. Consulta il
[riscontro circoscritto](COMPATIBILITY.md#preview6-notarized-dmg-short-smc1500i-session).

## Installare app e widget

Apri la DMG della preview.7 nel Finder, trascina **UPS Monitor** in Applicazioni,
espelli l’immagine e apri la copia installata. Fai clic con il tasto destro su
un punto vuoto della scrivania, scegli **Modifica widget**, cerca **UPS Monitor**
e aggiungi il formato medio per vedere tensioni, carico e potenza. La DMG
pubblica include il lettore USB avanzato, che richiede un Mac con chip Apple e
macOS 27 o successivo.

![Widget medio con un campione Apple sintetico e le indicazioni per le letture avanzate](images/widget-apple-basic-preview5-synthetic.png)

Per vedere tutte le misure scegli **Open details** dall’icona nella barra
dei menu. Aprire Dettagli conserva lo stato del lettore.

![Anteprima sintetica del widget medio: Wh stimate e copertura](images/managed-energy-widget-synthetic.png)

L’immagine usa dati sintetici. Mostra impaginazione ed etichette, non misure in
tempo reale né il widget attualmente installato. Altre [immagini sintetiche](SCREENSHOTS.md).

## Primo avvio e monitoraggio ordinario

Apri da Finder o Applicazioni l’app locale **UPS Monitor**. L’avvio ordinario
seleziona il lettore delle sorgenti di alimentazione Apple e osserva le sorgenti
esposte da macOS. Seleziona un UPS dal popover nella barra dei menu; scegli
**Open details** per aprire la finestra completa. Stato e orario **Captured** si
riferiscono all’ultima osservazione della sorgente selezionata. Il popover
contiene **Quit UPS Monitor**.

Chiudere la finestra Dettagli lascia attiva l’app nella barra dei menu. Per
terminare il monitoraggio e uscire dall’app, apri l’icona nella barra dei menu e
scegli **Quit UPS Monitor**. Se è attiva una sessione Managed, attendi la
conferma della pulizia prima di avviarne un’altra.

L’interfaccia Apple fornisce solo le metriche disponibili per quel dispositivo.
Nel percorso Apple sono stati osservati carica e tensione della batteria;
autonomia, carico, tensioni AC in ingresso/uscita, corrente, temperatura e
potenza possono mancare. I valori assenti compaiono come **Not reported** o con
un’altra etichetta esplicita, mai come zero. Una metrica assente non significa
carico o energia pari a zero.

## Avviare la lettura avanzata

Nell’app con lettore incluso seleziona **Managed** nella finestra dei dettagli. Lo stato resta
**idle** finché non scegli esplicitamente **Start operational session**. La
raccolta inizia solo dopo quel clic. Per terminarla, scegli **Stop session**.
Stop chiede al lettore di concludere e rilasciare la connessione; non invia
comandi di controllo all’UPS. Attendi la conferma di pulizia prima di ripartire:
un nuovo Start crea una nuova sessione. Scegli **Apple** per tornare alla vista
delle sorgenti native di macOS.

Se compare **Managed reader unavailable**, nell’app mancano l’helper ammesso o
il pin di rilascio richiesto. Una normale build dal sorgente non fornisce questo
lettore. La selezione di Managed non dimostra che la raccolta sia iniziata. Il
percorso USB gestito è sperimentale e dispone solo di evidenze circoscritte a un
APC Smart-UPS C 1500 (SMC1500I); non è qualificato per l’uso quotidiano,
continuativo o con altri UPS. Vedi [prove registrate](COMPATIBILITY.md#smc1500i-continuous-app-and-widget).

## Lettura del widget

**Vedi la carica e vari campi «Not reported»?** Guarda il nome accanto al modello. **Apple** indica che l’ultimo campione arriva da macOS. Il widget medio può mostrare la tensione della batteria Apple quando è disponibile. Se usi la DMG pubblica della preview.7, scegli l’icona sulla barra dei menu → **Open details** → **Managed** → **Start operational session** per richiedere letture avanzate. **11 sec ago** indica l’età del campione quando WidgetKit lo ha visualizzato. Questa indicazione può restare ferma fino al prossimo aggiornamento del widget. L’ora **Captured** e la finestra **App status** mostrano rispettivamente l’orario del campione e lo stato della lettura. **On line** descrive la rete elettrica al momento dell’osservazione. Il widget da solo non stabilisce se l’app sia aperta adesso.

Aggiungi **UPS Monitor** al desktop dalla galleria dei widget del Centro
Notifiche di macOS. L’estensione legge lo snapshot condiviso e filtrato dall’app;
non interroga direttamente l’UPS. Il widget piccolo mostra intestazione della
sorgente/provider, **Charge** (carica), barra di carica quando disponibile,
stato online/a batteria/sconosciuto, orario di acquisizione ed età del dato. Il
widget medio aggiunge **Runtime**, **Load**, **Real power**, **Input voltage**,
**Output voltage** e **Apparent power**; può mostrare anche **Battery voltage**
quando Apple la riporta. Energia stimata e tempo di copertura compaiono quando
disponibili nella sessione gestita. I valori assenti dalla sorgente restano
esplicitamente indisponibili. La provenienza può essere
**driver-derived**: nel lettore gestito, W e VA sono ricavati da frazioni di
carico e potenze nominali, non misurati da un contatore energetico.

Il widget medio installato sul desktop è stato osservato durante una prova
locale circoscritta; le immagini pubbliche sono sintetiche e le anteprime
offscreen non provano l’installazione tramite WidgetKit. L’aggiornamento di
WidgetKit segue tempi indipendenti dal polling dell’app: dopo un refresh il
widget può mostrare brevemente un’acquisizione precedente.

Dopo Stop, il widget può conservare l’ultimo snapshot e mostrare
**Stopped · stale · On line**. Significa che la raccolta è terminata, il dato è
vecchio e l’ultimo campione salvato indicava alimentazione di rete. Non significa
che il monitoraggio sia ancora attivo e lo stato salvato non certifica quello
attuale dell’UPS. **Read failed** indica un errore distinto di acquisizione
nell’app. Senza snapshot il widget può mostrare **Monitoring stopped**,
**Read failed**, **No UPS detected** oppure **Widget data unavailable**.

Nelle preview.4 e .5, dopo un errore del lettore gestito, il widget può mostrare
**Stopped** anche se l’app indica **Read failed**. Apri l’app per verificare
come si è conclusa la sessione. Le misure conservate si riferiscono all’orario
indicato nel widget. La preview.6 comunica al widget anche l’esito finale del lettore.

## Energia e storico

In una sessione gestita idonea, l’app integra le osservazioni accettate di
potenza attiva in **Wh stimati**. La copertura è il tempo tra osservazioni
accettate; gli intervalli mancanti non aggiungono energia né tempo coperto. Se
disponibili, il widget medio mostra stima e copertura. Stop conserva la stima
della sessione terminata; una nuova sessione riparte da una nuova stima. Non è
una misura da contatore, una bolletta, il consumo completo della casa o una
prova di funzionamento continuo. I canali Input e UPS sono distinti; **UPS** non
indica una misura fisica sul lato uscita. Se manca la potenza o la copertura è
insufficiente, compare **Energy not available**, non `0 Wh`. Dettagli:
[contratto della vista energia](ENERGY_UI.md).

**Record history** è disattivato all’avvio. Attivalo in Dettagli per salvare
localmente i campioni. Puoi registrare letture Apple e NUT esterne; la preview.7
registra anche le misure Managed mentre la sessione è attiva. Se attivi la
registrazione durante una sessione, può essere salvato anche il campione
corrente. Scegli il pulsante con l’orologio (**Browse stored history**), una
sessione, un intervallo e una grandezza per vedere i grafici. Lo storico resta
disponibile dopo Stop e le sessioni rimangono separate. I campioni ripetuti sono
deduplicati; gli intervalli mancanti appaiono come interruzioni, non come valori
zero. Disattivare la registrazione conserva sul Mac i campioni già salvati.

Esporta lo storico in JSON o CSV. Il JSON conserva il marcatore esplicito degli
intervalli mancanti; il CSV include valori, qualità e provenienza. Le
esportazioni possono contenere orari e identificatori correlabili alle sessioni.
I controlli dei grafici e delle esportazioni preview.7 hanno usato casi sintetici
e replay offline di quattro campioni reali SMC1500I acquisiti sulla preview.6.
Non riportiamo i valori dei campioni. Il replay non è una nuova prova USB .7 né
una prova fisica dello storico Managed. Vedi [privacy e archiviazione](PRIVACY_AUDIT.md).

## Compatibilità, privacy e accessibilità

L’app ordinaria usa l’API delle sorgenti di alimentazione Apple. Il lettore USB
sperimentale è separato e richiede un avvio esplicito. La prova di una build e
di un dispositivo non qualifica altri Mac, UPS, driver, monitoraggio prolungato
o distribuzione. Il target UI dichiarato è macOS 14+, ma questo non prova che
ogni lettore funzioni su quella versione minima; il lettore gestito registrato
richiede macOS 27+ e arm64. L’esecuzione su Intel non è qualificata. Consulta la
[tabella di compatibilità](COMPATIBILITY.md) prima di fare affidamento su una
modalità.

Non serve un account o servizio cloud. Lo storico è disattivato all’avvio e,
quando abilitato, viene salvato in locale. Un App Group configurato condivide
uno snapshot selezionato con il widget anche quando lo storico è spento. Non
condividere l’account macOS con persone che non dovrebbero vedere quei dati. Le
esportazioni create dall’utente possono contenere orari e identificatori
correlabili alla sessione. Cancellare righe non garantisce la rimozione fisica
da backup o snapshot del filesystem.

L’app espone etichette per la carica e le metriche del widget; le righe energia
hanno una descrizione accessibile combinata. VoiceOver, testo ingrandito e tutti
i controlli interattivi non sono stati qualificati in modo completo. Quando
segnali un problema, apri un’issue nel [tracker pubblico](https://github.com/pettipol/ups-monitor-macos/issues)
e indica versione di macOS, build dell’app, vista e passaggi per riprodurlo.
Non pubblicare numeri di serie o log di sistema completi.

## Risoluzione dei problemi

| Messaggio | Cosa controllare |
|---|---|
| **Not reported** | La sorgente selezionata non fornisce quella metrica. Lasciala come dato sconosciuto; non dedurre zero. |
| **Stale capture** o orario vecchio | Verifica che l’app sia aperta e la sorgente selezionata disponibile. WidgetKit aggiorna secondo i propri tempi. |
| **Stopped · stale** | La sessione gestita è terminata. Riparti solo dopo la conferma di pulizia. |
| **Read failed** | La raccolta è fallita. Non considerare attuale l’ultimo campione; torna in modalità Apple oppure chiudi normalmente e consulta i limiti registrati. |
| **Managed reader unavailable** | In questo pacchetto mancano helper ammesso o pin di rilascio; usa la modalità Apple. |
| **Widget data unavailable** | Apri l’app e attendi la successiva pubblicazione; verifica che questa build installata includa widget e configurazione di condivisione corrispondenti. |
| Nessuna lettura compatibile | Verifica che macOS riconosca l’UPS. Il solo sorgente pubblico non installa un driver USB e non qualifica un dispositivo. |

Per sicurezza, v1 è in sola lettura: non offre comandi di spegnimento, test,
calibrazione, cicalino o configurazione dell’UPS. Non installare o attivare
daemon o driver come scorciatoia diagnostica. Consulta [ambito del progetto](../README.md)
e [controlli di rilascio](RELEASE_CHECKLIST.md).
