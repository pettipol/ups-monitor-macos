# Guida Italiana

UPS Monitor Mac è un progetto macOS in sviluppo. La modalità ordinaria legge
le sorgenti di alimentazione esposte da macOS; sono disponibili anche
un'anteprima con dati simulati e una candidata di sviluppo che apre una
sessione gestita con un lettore separato. Non sostituisce la protezione di
arresto di macOS.

## Stato e limiti

- Una sola osservazione nativa qualitativa ha restituito stato, carica batteria
  (rapporto) e tensione batteria (V); non ha restituito tensione di rete o
  potenza attiva. Non costituisce qualifica di un modello specifico.
- Le stime energetiche sono calcoli applicativi in Wh da intervalli di potenza
  attiva validi. `Input` usa `inputRealPower`; `UPS` usa `upsRealPower` e non è
  etichettata come misura del lato di uscita: il punto fisico non è qualificato.
  Non sono letture di contatore, dati di
  fatturazione o stime complete dei consumi domestici.
- Nelle prove storiche H09 ed H13 sullo Smart-UPS C 1500 (SMC1500I), il lettore
  ha osservato carica, autonomia stimata, carico, tensioni e frequenze in
  ingresso e in uscita, corrente in uscita, tensione della batteria e
  temperatura. W e VA erano derivati dal carico e dai valori nominali; non è
  stato rilevato un contatore Wh/kWh. H09 e H13 si sono concluse con errori di
  arresto (`guard_error`), quindi quelle sessioni non hanno verificato uno
  Stop regolare.
- La successiva prova terminale H15 ha usato la candidata E117 sullo stesso
  modello. Ha raccolto otto campioni freschi in 35 secondi. Alla richiesta di
  Stop il lettore ha rilasciato le risorse ed è uscito con codice 0.
- Il 30 novembre H16 ha raccolto **722 campioni consecutivi in un’ora**.
  Il widget medio sulla scrivania ha mostrato più letture reali. Allo Stop il
  lettore ha rilasciato la connessione USB ed è uscito con codice 1
  (`guard_error`). L’app ha segnalato **Read failed** e si è chiusa normalmente.
  Il widget ha conservato l’ultima lettura con **Stopped · stale · On line**.
  Per l’uso quotidiano resta da verificare la chiusura regolare del lettore.
- Per vedere i dati della candidata continua sulla scrivania, scegli **UPS Monitor**
  in formato **medio**. Mostra carica, autonomia stimata, carico, W, VA e
  tensioni di ingresso e uscita. I widget con `Synthetic Test` nel nome
  appartengono alle build simulate. [Anteprima grafica con dati simulati](images/widget-medium-named-offscreen.png).

Le informazioni dettagliate sono in
[`COMPATIBILITY.md`](COMPATIBILITY.md), [`APP_HOST.md`](APP_HOST.md) e
[`NATIVE_BASELINE.md`](NATIVE_BASELINE.md).

## Compilazione locale

Per scegliere tra anteprima simulata, app locale con dati Apple e candidata
sperimentale per le letture avanzate, vedi [Quale app aprire](#quale-app-aprire).

La compilazione richiede gli strumenti Apple registrati in
[`DEPENDENCIES.md`](DEPENDENCIES.md). Dalla radice del repository:

```sh
swift test
xcodebuild -project UPSMonitor.xcodeproj -scheme UPSMonitor \
  -configuration Debug -derivedDataPath .build/app build
```

I test sono destinati a fixture sintetiche; non configurare variabili che
puntino a un server NUT installato o a un UPS reale. La suite NUT opzionale usa
solo un bundle esplicitamente fornito e un server loopback sintetico.

## Quale app aprire

Scegli il percorso in base a ciò che vuoi osservare:

1. **Modalità ordinaria Apple.** Apri `UPS Monitor.app` senza argomenti.
   L'app usa il servizio Apple delle sorgenti di alimentazione e non avvia il
   lettore gestito.
2. **Anteprima con dati simulati.** Compila il bundle Debug come descritto in
   [Quickstart](../README.md#quickstart), quindi avvialo con
   `--synthetic-preview`. Questa modalità mostra fixture e non legge hardware.
   Per il widget simulato, scegli **UPS Monitor Synthetic Test**; il widget
   normale è **UPS Monitor**, nel formato medio.
3. **Candidata di sviluppo continua.** Segui la [procedura locale di
   compilazione](REAL_PREVIEW_PACKAGE.md) scegliendo il profilo
   `first-io-v1` e `FIRST_IO_RUNTIME=continuous`, che seleziona il runtime
   continuo senza il limite diagnostico di 90 secondi. Imposta `APP` sul percorso
   del bundle risultante e apri la GUI in modalità gestita con il solo
   argomento `--managed-frozen-operational-session`:

   ```sh
   open "$APP" --args --managed-frozen-operational-session
   ```

   La sessione non parte all'apertura: premi **Start operational session**.
   **Stop session** chiede al lettore di chiudere la sessione e rilasciare la
   connessione; **Quit UPS Monitor** chiude l'app. Ogni processo ammette una
   sola sessione: per iniziarne un'altra, esci normalmente e riapri l'app in
   una nuova istanza. Questa è una candidata locale di sviluppo, non un
   servizio automatico né una release di distribuzione scaricabile.

## Anteprima locale

Il bundle Debug è ad-hoc firmato, non notarizzato e non pronto per la
distribuzione. L'anteprima seguente usa dati fissi, non legge hardware e non
scrive nella cronologia:

```sh
open '.build/app/Build/Products/Debug/UPS Monitor.app' --args --synthetic-preview
```

Non disattivare Gatekeeper o altre protezioni di macOS. Se il sistema blocca
l'avvio o la firma, interrompere la procedura e chiedere una verifica; non
aggirare l'avviso.

## Dati e sicurezza

Valori assenti o non validi non equivalgono a zero. W, VA, Wh e percentuale di
carica sono grandezze distinte. Le stime energia restano in memoria, si
interrompono ai buchi e ai cambi di sorgente e si esportano separatamente dalla
cronologia. L'export non è una misura calibrata.

Nel percorso sperimentale USB la finestra gestita attende Start; l'apertura
ordinaria usa il servizio Apple. Il lettore avanzato richiede un Mac con chip
Apple e macOS 27 o successivo. La prova H12 su E66 si concluse con Quit prima
di Start. Nella successiva prova H13, il lettore produsse otto campioni freschi
sullo SMC1500I; Stop fu richiesto circa 35 secondi dopo il primo campione e la
chiusura terminò con `guard_error`, pur liberando la sessione e i processi.
La successiva H15 su E117 verificò Stop con codice 0 e rilascio delle risorse
solo per quella prova terminale; non qualificò il monitoraggio continuo.
La [scheda del collaudo H16](COMPATIBILITY.md#smc1500i-continuous-app-and-widget)
documenta la prova successiva dell’app continua e del widget sulla scrivania.

L’app chiede a WidgetKit di aggiornare il riquadro alla prima pubblicazione,
al primo campione della sessione e quando pubblica lo stato di arresto.
A stato invariato devono trascorrere
almeno cinque minuti tra richieste ordinarie. Un cambio di stato o sorgente
può anticipare la richiesta dopo 30 secondi. macOS decide quando ridisegnare
il riquadro. E70 mostrava valori simulati. Nella prova H09 il lettore ha
derivato W e VA dal carico e dalle potenze nominali. Tra i dati acquisiti
mancava un contatore Wh/kWh.
