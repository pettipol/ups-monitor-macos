# UPS Monitor Mac preview.5 — Manuale utente

Questo manuale descrive i sorgenti pubblici della preview.5, build 4. La [pagina della release](https://github.com/pettipol/ups-monitor-macos/releases/tag/v0.1.0-preview.5) offre l’[archivio dei sorgenti](https://github.com/pettipol/ups-monitor-macos/releases/download/v0.1.0-preview.5/ups-monitor-macos-0.1.0-preview.5-source.tar.gz) e il [file SHA-256](https://github.com/pettipol/ups-monitor-macos/releases/download/v0.1.0-preview.5/ups-monitor-macos-0.1.0-preview.5-source.tar.gz.sha256). L’archivio e il checksum sono stati verificati con un download anonimo. L’archivio contiene sorgenti, non un’app compilata né il runtime del lettore gestito. L’app pubblica da scaricare è la preview.4: [DMG notarizzata arm64](https://github.com/pettipol/ups-monitor-macos/releases/download/v0.1.0-preview.4/UPS-Monitor-0.1.0-preview.4-macOS-arm64.dmg), SHA-256 `7653b139eda51c45d7203ba879fff6fb364ea8f73ce6f1583326bcfcb99a679a`. I miglioramenti del widget della preview.5 sono disponibili nella build locale di sviluppo, che non è un binario pubblico. Vedi [hardware collaudato](COMPATIBILITY.md) e [privacy](PRIVACY_AUDIT.md).

## Novità della preview.5, build 4

La finestra Dettagli aggiunge **App status**, che indica lettore selezionato e
stato della lettura in modalità Apple. In modalità Managed, la sessione mostra
i propri comandi Start/Stop e il proprio stato. I widget piccolo e medio
contengono un collegamento ai dettagli. La preview.4 non include questo percorso.
Nella build locale preview.5 è stato verificato che l’apertura dell’URL porta in
primo piano la finestra esistente. Non è stato dimostrato un normale clic su un
widget desktop non coperto da altre
finestre. Se Apple riporta solo dati di base, il widget spiega dove avviare la
lettura avanzata. Queste modifiche non aggiungono compatibilità hardware.

![Widget medio con un campione Apple sintetico e le indicazioni per le letture avanzate](images/widget-apple-basic-preview5-synthetic.png)

Se hai un pacchetto app/widget compilato e firmato separatamente, per installarlo
apri la DMG nel Finder, copia **UPS Monitor** in Applicazioni, espelli
l’immagine e apri la copia installata. Poi aggiungi **UPS Monitor** da
**Modifica widget** sulla scrivania. La preview.5 è una release pubblica dei
sorgenti, non un’app da scaricare; i miglioramenti del widget sono disponibili
nella build locale di sviluppo.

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

**Vedi la carica e sei campi «Not reported»?** Guarda il nome accanto al modello. **Apple** indica che l’ultimo campione arriva da macOS. In una build che include il lettore gestito fornito separatamente, scegli l’icona sulla barra dei menu → **Open details** → **Managed** → **Start operational session** per richiedere letture avanzate. **11 sec ago** indica l’età calcolata per la voce WidgetKit visualizzata; può restare sullo schermo fino al successivo ridisegno e non è un heartbeat del processo. L’ora **Captured** e la finestra **App status** mostrano rispettivamente l’orario del campione e lo stato della lettura. **On line** descrive la rete elettrica al momento dell’osservazione. Il widget da solo non stabilisce se l’app sia aperta adesso.

Aggiungi **UPS Monitor** al desktop dalla galleria dei widget del Centro
Notifiche di macOS. L’estensione legge lo snapshot condiviso e filtrato dall’app;
non interroga direttamente l’UPS. Il widget piccolo mostra intestazione della
sorgente/provider, **Charge** (carica), barra di carica quando disponibile,
stato online/a batteria/sconosciuto, orario di acquisizione ed età del dato. Il
widget medio aggiunge **Runtime**, **Load**, **Real power**, **Input voltage**,
**Output voltage** e **Apparent power**; mostra anche energia stimata e tempo di
copertura quando disponibili nella sessione gestita. I valori assenti dalla
sorgente restano esplicitamente indisponibili. La provenienza può essere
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

Le sessioni gestite disattivano lo storico standard e gli avvisi. Nell’app
ordinaria, la registrazione è facoltativa tramite **Record history**; disattivarla
ferma nuove registrazioni ma non cancella quelle esistenti. Storico ed
esportazioni restano locali e avviati dall’utente. Vedi [privacy e archiviazione](PRIVACY_AUDIT.md).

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
segnali un problema, indica versione di macOS, build dell’app, vista e passaggi
per riprodurlo.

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
