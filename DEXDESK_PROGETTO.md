# DexDesk — riassunto del progetto (per persone e altre IA)

> Questo file va tenuto aggiornato a ogni modifica importante. Chi continua il lavoro
> (Claude, ChatGPT, Antigravity/Gemini o altri) deve leggerlo per primo e aggiornarlo alla fine.

## Cos'è
DexDesk è l'app di controllo remoto personale di **Dex90** (l'utente), open source,
costruita come **fork di RustDesk** (repository `github.com/Dex90/DexDesk`, licenza AGPL-3.0).
Obiettivo: un'unica app (Windows + Android, poi web) per controllare i propri PC da ovunque,
gratis, con server proprio sul mini PC di casa.

L'utente **non programma**: vuole tutto pronto, "un clic", spiegato in italiano semplice.
Vuole ricevere **schermate di anteprima prima** che si costruiscano nuove interfacce.
Tutto deve essere **gratis**. Niente app extra da installare oltre a DexDesk.

## Funzioni richieste (stato)
| Funzione | Stato | Dove |
|---|---|---|
| Nome DexDesk, logo, italiano, qualità alta di default | fatto (in compilazione) | `dexdesk/config.json`, `src/dexdesk.rs`, icone in `res/` e `flutter/android/.../mipmap-*` |
| Trascinare file dal PC sullo schermo remoto (desktop) | scritto, da verificare in build | `flutter/lib/desktop/pages/remote_page.dart` (`_dexDropTarget`), `file_manager_page.dart` (`_dexUploadDroppedFiles`), `utils/multi_window_manager.dart` (`uploadPaths`) |
| Pulsante **Accendi** (Wake on LAN anche da fuori casa) | scritto, da verificare | app: `flutter/lib/dexdesk/wake.dart` + voce menu in `common/widgets/peer_card.dart`; servizio casa: `dexdesk/server/dexwake/` (Go) |
| Modalità **Gioco** stile Moonlight dentro la stessa app Android | scritto, da verificare | `dexdesk/game/embed.sh` (in CI copia Moonlight v12.1 come modulo `:moonlight`), pulsante joystick in `flutter/lib/mobile/pages/home_page.dart`, apertura in `MainActivity.kt` (`dex_open_game`). Sul PC serve **Sunshine** |
| Mouse touch/touchpad, gesti, tastiera speciale | già presenti in RustDesk; Moonlight ha joystick a schermo | — |
| Connessione che resta attiva quando l'app Android va in background | scritto, da verificare | `DexSessionService.kt` (servizio in primo piano + wake lock + Wi-Fi lock, notifica "DexDesk connesso"), avviato/fermato da `mobile/pages/remote_page.dart` via `dex_keep_session` |
| Accesso da web | da fare | RustDesk web client ufficiale NON è open source |
| Server sul mini PC (ID server + relay + Accendi + tunnel) | INSTALLATO sul mini PC "dexia" in `C:\DexDeskServer` (tunnel Cloudflare `dexdesk` id 5c126e55-…, https://dex90desk.dpdns.org/health risponde ok) | `dexdesk/server/dexserver` (Go) + `dexdesk/server/installer` (Installa.cmd/installa.ps1) |

## Decisioni prese con l'utente
- Colori: **verde**, non blu (tema `MyTheme` in `flutter/lib/common.dart`: #16A34A; logo verde in `dexdesk/icon.svg`).
- Modalità Gioco: priorità bassa, l'utente valuta; se non va bene continua a usare i programmi che già usa.
- Indirizzo fisso: **Cloudflare gratis + dominio gratis DigitalPlat**. Dominio registrato: **dex90desk.dpdns.org** (account DigitalPlat verificato con GitHub Dex90, scade 2/12/2027, rinnovo gratis entro 120 giorni dalla scadenza; delega DNS "Configure later" → da puntare ai nameserver Cloudflare). Account Cloudflare creato dall'utente (login Google). NON pagare Cloud Nations/residency su DigitalPlat.
- Base: RustDesk (non scrivere da zero). Una sola app, niente "DexDesk Gioco" separato.
- Server: per ora sul **mini PC di casa sempre acceso** (Oracle Cloud scartato: troppo complicato da registrare).
- Indirizzo fisso: l'utente non vuole link che cambiano (Cloudflare quick tunnel) né app extra (Tailscale).
  Vuole un unico account tipo ngrok. RustDesk supporta il trasporto **WebSocket**
  (`allow-websocket=Y`): con un dominio fa `wss://dominio/ws/id` e `wss://dominio/ws/relay`
  (vedi `libs/hbb_common/src/websocket.rs::check_ws`), quindi tutto può passare da **un solo
  indirizzo HTTPS** con un piccolo proxy sul mini PC. Limite ngrok gratis: 1 GB/mese di traffico.
  Scelta finale in attesa di risposta dell'utente.
- Firma APK: chiave fissa `dexdesk/debug.keystore` (password `android`, alias `androiddebugkey`)
  così gli aggiornamenti si installano sopra senza disinstallare. È pubblica nel repo: accettato per uso personale.
- Package Android: `com.dex90.dexdesk` (namespace Kotlin resta `com.carriez.flutter_hbb`).

## Come si compila (tutto su GitHub, gratis)
- Workflow `.github/workflows/dexdesk.yml` (parte a ogni push su `master` o a mano da Actions).
  Richiama `flutter-build.yml` con `dexdesk-only: true`, che salta macOS/iOS/Linux.
- Risultati nella release GitHub con tag **`dexdesk`** (exe/msi Windows, APK Android).
- Il branch di lavoro è `dexdesk`; `master` = versione che si compila.
- Regole del codice RustDesk: vedi `AGENTS.md` (modifiche minime, `it.rs` non si tocca, niente `flutter_rust_bridge_codegen`).
- Non c'è Flutter/Dart nell'ambiente cloud di Claude: gli errori Dart si vedono solo nella build GitHub.

## Dex Server (mini PC Windows)
- Programma Go in `dexdesk/server/dexserver/` (`GOOS=windows go build`). Avvia e riavvia hbbs/hbbr (rustdesk-server 1.1.16, file `rustdesk-server-windows-x86_64-unsigned.zip`) e `cloudflared`.
- Su `127.0.0.1:8080`: `/ws/id`→hbbs WebSocket :21118, `/ws/relay`→hbbr WebSocket :21119, `/wake` (Accendi), `/` pagina Accendi, `/health`.
- Tunnel Cloudflare con nome `dexdesk` → `https://dex90desk.dpdns.org` → `127.0.0.1:8080`.
- Installazione: cartella `DexDesk-Server` con Installa.cmd (admin) → copia in `C:\DexDeskServer`, `cloudflared tunnel login`, crea tunnel e DNS, attività pianificata "DexDesk Server" (SYSTEM, all'avvio), regole firewall rete privata 21115-21119.
- Chiave pubblica server: `pWcy9Yt96vmj290DalxRnsJJGYPCIo3XPcg1tuLkWCA=` (in `dexdesk/config.json`). La chiave PRIVATA `id_ed25519` NON è nel repository: è solo nel pacchetto dato all'utente e in `C:\DexDeskServer`. Se si perde: nuova coppia con `rustdesk-utils genkeypair`, aggiornare `config.json` e ricompilare l'app.
- App: `allow-websocket=Y`, server/relay `dex90desk.dpdns.org`, `api-server` `https://dex90desk.dpdns.org` (serve per usare wss).
- `dexserver -add "ID|Nome|MAC"` registra un PC; `dexserver -token` mostra il codice Accendi.
- API: `POST /wake?id=<ID>` con `Authorization: Bearer <codice>`; pagina web semplice su `/`.
- Blocca un IP dopo 10 codici sbagliati in 15 minuti.

## Prossimi passi
1. Far provare all'utente APK e exe (trascina file, Accendi, Gioco).
2. Avviare l'installazione del server sul mini PC (cartella Download\DexDesk-Server).
3. Pacchetto mini PC: hbbs/hbbr (rustdesk-server), Dex Wake, proxy unico + tunnel con indirizzo fisso; mettere server e chiave in `dexdesk/config.json`.
4. Installer PC con Sunshine per la modalità Gioco.
5. Accesso web.

## Registro
- 2026-12-02: installazione Windows falliva ("Impossibile trovare C:\Program Files\DexDesk\DexDesk.exe": `install_me` copiava `rustdesk.exe` senza rinominarlo) → aggiunto `rename_exe_cmd` in `install_me` (come già fa l'aggiornamento). Proprietà dell'exe ora "DexDesk" (Cargo.toml, libs/portable/Cargo.toml, Runner.rc).
- 2026-12-02: Dex Server installato sul mini PC ("dexia"), tunnel Cloudflare attivo; codice Accendi salvato sul Desktop del mini PC. Il PC da accendere non è ancora registrato (`dexserver -add`).
- 2026-12-02: APK installato dall'utente (Play Protect blocca l'installazione da file: serve disattivare la scansione o adb). Richiesta: la connessione NON deve chiudersi uscendo dall'app → aggiunto DexSessionService. File della release rinominati `DexDesk-*` (workflow `dexdesk-rinomina.yml`).
- 2026-12-02: terza build (872416f) RIUSCITA: Windows x64/ARM64 e APK aarch64/armv7/x86_64 nella release `dexdesk` (i file si chiamano ancora `rustdesk-1.5.3-*`). Da provare sul telefono e sul PC.
- 2026-12-02: seconda build: Windows OK; Android fermo su `ic_launcher_background` mancante nel modulo Moonlight → `embed.sh` non cancella più le icone di Moonlight (quelle di DexDesk le sostituiscono comunque).
- 2026-12-02: prima build completa: Windows x64/ARM64 OK; Android fallita per conflitto `android:label` col manifest del flavor `nonRoot`/`root` di Moonlight → corretto in `dexdesk/game/embed.sh`. Branch `dexdesk` unito in `master`.
- 2026-12-02: pacchetto server rigenerato con NUOVA chiave (la vecchia privata non si trovava); installer senza domande (PC da accendere: `dexserver -add`).
- 2026-12-02: nameserver Cloudflare (blair/tanner) impostati su DigitalPlat; pacchetto Dex Server per mini PC preparato.
- 2026-12-02: registrato dominio dex90desk.dpdns.org; in corso aggiunta a Cloudflare.
- 2026-12-02: tema e logo verdi; anteprime inviate all'utente prima delle schermate.
- 2026-12-02: creato fork, marchio DexDesk, build GitHub, trascina file, Accendi + Dex Wake, Gioco integrato (Claude).
