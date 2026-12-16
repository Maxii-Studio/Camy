# Camy — telecamera, foto e autovelox per FiveM

Camy è una risorsa FiveM che mette insieme tre cose che di solito si
installano separate: una telecamera libera per foto e video (freecam,
orbit, path cinematici, drone, chase camera), lo scatto foto con
salvataggio su database e galleria in game, e dalla versione 1.1.0 un
sistema di autovelox con limiti configurabili, scatto automatico al
passaggio, registrazione della violazione su database e notifica al
guidatore in stile Polizia Stradale.

Non richiede ESX, QBCore o altri framework: gira standalone e i permessi
usano gli ACE nativi di FiveM. Le parti che toccano foto e database usano
risorse opzionali (`screenshot-basic`, `oxmysql`) rilevate a runtime: se
mancano, la telecamera continua a funzionare e in console trovi scritto
cosa è stato disattivato e perché.

![FiveM](https://img.shields.io/badge/FiveM-cerulean-blue)
![Lua](https://img.shields.io/badge/Lua-5.4-2c2d72)
![Version](https://img.shields.io/badge/version-1.1.0-green)
![License](https://img.shields.io/badge/license-MIT-lightgrey)

## Novità della 1.1.0

- **Autovelox integrato.** Postazioni fisse definite in `config.lua` con
  coordinate, raggio di rilevamento e limite (di serie 80 km/h in città e
  120 km/h sulle strade extraurbane/autostrade, ma ogni postazione ha il
  suo). Al passaggio sopra il limite Camy scatta la foto, legge la targa,
  salva la violazione su database e mostra al guidatore la notifica con
  velocità rilevata, limite, eccesso, targa, strada e testo formale.
- **Pannello di stato telecamere.** Nel pannello Camy c'è la lista delle
  postazioni configurate: nome, zona/strada, stato attivo o spento e
  cartello del limite, con il conteggio delle postazioni attive.
- **Galleria a due tab.** La galleria ora separa **Foto** e
  **Violazioni**; nella seconda trovi le tue violazioni (o tutte, se sei
  admin) con foto, targa, velocità, limite ed eccesso.
- **Preset gestibili dalla NUI.** Oltre a creare e caricare un preset,
  ora puoi rinominarlo ed eliminarlo direttamente dal pannello. I preset
  possono stare su database invece che solo sul client, così te li
  ritrovi anche cambiando PC.
- **App telefono Camfy.** Galleria e violazioni consultabili dal
  telefono in game: supporto a LB-Phone, qs-smartphone, gksphone e
  NPWD, con stringa di registrazione configurabile (vedi la sezione
  dedicata più sotto).
- **Gestione telecamera più robusta.** Transizioni fluide tra modalità,
  preset e teleport (`Config.Camera.transitionMs`), salvataggio dello
  stato alla chiusura e watchdog anti-stuck: se la camera resta attiva
  senza input oltre la soglia, o il suo handle diventa invalido, Camy
  ripristina la camera gameplay e avvisa il giocatore.
- **Sei lingue.** Italiano, inglese, francese, spagnolo, portoghese e
  tedesco, con selettore di lingua nel pannello: la scelta del giocatore
  viene ricordata, la lingua di default del server si imposta in config.
- **Database più completo.** Oltre a `camy_photos` ci sono tabelle per
  postazioni, violazioni, preset, impostazioni per giocatore e log di
  audit, più alcune viste già pronte per statistiche e controlli admin.

Chi aggiorna dalla 1.0.0 non deve rifare l'installazione: vedi
[Aggiornare dalla 1.0.0](#aggiornare-dalla-100).

## Requisiti

| Componente | Serve per | Obbligatorio |
|---|---|---|
| FiveM server (build recente, `cerulean`) | tutto | sì |
| [screenshot-basic](https://github.com/citizenfx/screenshot-basic) | scatto foto e foto autovelox | per foto/autovelox |
| [oxmysql](https://github.com/overextended/oxmysql) | salvataggio su MySQL/MariaDB | per foto/DB/autovelox |
| mysql-async | alternativa a oxmysql se lo usi già | no |
| Un telefono in game (LB-Phone, qs-smartphone, gksphone, NPWD) | app Camfy | no |

Senza screenshot-basic e oxmysql Camy resta una telecamera completa:
pannello, modalità, keyframe e preset locali funzionano lo stesso. Le
funzioni che richiedono la risorsa mancante vengono disattivate con un
avviso in console server, non con un errore a schermo per i giocatori.

## Installazione

1. Copia la cartella `Camy` in `resources/` (il nome della cartella è
   anche il nome della risorsa: se la rinomini, aggiorna `ensure` ed
   eventuali `exports['Camy']` nelle altre risorse).
2. Se vuoi foto e autovelox, installa `screenshot-basic` e `oxmysql` e
   imposta la stringa di connessione MySQL come da documentazione
   oxmysql.
3. Aggiungi le righe qui sotto al `server.cfg`, **rispettando l'ordine**:
   oxmysql e screenshot-basic devono partire prima di Camy, altrimenti
   Camy li rileva come assenti.
4. Riavvia il server, oppure dalla console: `refresh` e poi
   `ensure Camy`.
5. Apri `config.lua` e imposta almeno la destinazione di upload delle
   foto (webhook Discord o endpoint tuo) e, se usi gli autovelox, le
   postazioni. Senza destinazione di upload gli scatti vengono rifiutati
   con un messaggio chiaro in console.

Esempio completo di `server.cfg` (adatta utente, password e nome del
database):

```cfg
# --- Database (oxmysql) ---
set mysql_connection_string "mysql://camy_user:password@localhost/fivem?charset=utf8mb4"

# --- Risorse, in quest'ordine ---
ensure oxmysql
ensure screenshot-basic
ensure Camy

# --- Permessi ACE (opzionali, vedi sezione Permessi) ---
add_ace group.admin camy.use allow
add_ace group.admin camy.photo allow
add_ace group.admin camy.admin allow
add_principal identifier.license:xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx group.admin
```

Le tabelle vengono create da Camy al primo avvio se
`Config.Database.autoCreateTable = true` (default). Se preferisci
gestire lo schema a mano, importa [`sql/camy.sql`](sql/camy.sql) nel tuo
database e imposta `autoCreateTable = false`: le `CREATE TABLE` sono
`IF NOT EXISTS`, quindi importarlo due volte non rompe niente.

### Dove finiscono le foto

In `config.lua`, sezione `Config.Photo`, scegli **una** destinazione:

**Opzione A — webhook Discord.** È la via più rapida: crei un canale
privato, ci colleghi un webhook e incolli l'URL. Le immagini finiscono
come allegati nel canale e nel database salviamo l'URL dell'allegato.

```lua
uploadWebhook = 'https://discord.com/api/webhooks/XXXX/YYYY',
uploadEndpoint = '',
```

Tieni il canale privato: chi ha accesso al canale vede tutte le foto e
tutte le foto autovelox. E ricorda che gli URL degli allegati Discord
non sono eterni: se Discord li invalida, in galleria restano le schede
con i metadati ma l'immagine non si carica più. Per un server che tiene
alle foto a lungo, l'opzione B è più sana.

**Opzione B — endpoint HTTP tuo.** Un tuo script (PHP, Node, quello che
hai) riceve il file in multipart e risponde JSON con l'URL pubblico,
in uno di questi due formati: `{ "url": "https://..." }` oppure quello
Discord `{ "attachments": [{ "url": "..." }] }`.

```lua
uploadWebhook = '',
uploadEndpoint = 'https://tuosito.it/camy/upload',
uploadField = 'files[]',   -- nome del campo multipart
```

L'endpoint deve accettare POST multipart senza login interattivo: se lo
proteggi, fallo con un token nell'URL o con un controllo sull'IP, perché
Camy non gestisce sessioni. Nel database non salviamo mai il file
binario, solo URL e metadati.

## La telecamera

| Modalità | Come si comporta |
|---|---|
| **Freecam** | Volo libero con WASD/QE e mouse. Rotella per la velocità, Shift per andare forte, Alt per i movimenti fini, smoothing regolabile, collisione raycast opzionale per non attraversare i muri più evidenti. |
| **Orbit** | Orbita attorno al ped o al veicolo, zoom con la rotella. Utile per inquadrare un'auto o un personaggio senza perdere il centro. |
| **Cinematic** | Aggiungi keyframe con `K`, poi Play: la camera segue un path con interpolazione Catmull-Rom, durata per segmento e velocità di riproduzione regolabili, loop ed easing opzionali. |
| **Drone** | Come la freecam ma con inerzia: accelerazione, attrito dell'aria e tilt visivo quando straffi o spingi. Il FOV si allarga con la velocità, se lo lasci attivo. |
| **Follow** | Chase camera del veicolo con lag morbido e look-ahead. |

Ottica ed effetti dal pannello o da config: FOV 10–110 (dal
teleobiettivo al grandangolo), FOV dinamico con la velocità, shake,
profondità di campo, timecycle opzionale, letterbox cinematografico e
mirino centrale disegnati via NUI, HUD con coordinate/velocità/FOV.

Due comportamenti che vale la pena conoscere:

- Alla chiusura, alla morte del ped o allo stop della risorsa la camera
  gameplay viene sempre ripristinata. Se un giocatore resta con la
  camera "incastrata", è un bug: segnalalo con i passi per riprodurlo.
- Mentre la camera è attiva i controlli di gioco sono disattivati
  (niente spari o pugni accidentali mentre inquadri).

### Comandi e tasti

| Comando / tasto | Azione |
|---|---|
| `/camy` · **F6** | Apri/chiudi il pannello |
| `/freecam` | Freecam libera |
| `/orbit` | Orbit camera |
| `/cinematic` | Modalità cinematica (path) |
| `/drone` | Drone con inerzia |
| `/follow` | Chase camera veicolo |
| `/camyphoto` · **F8** | Scatta la foto e salvala su database |
| `/camygallery` | Apri la galleria (tab Foto e Violazioni) |
| `/camfy` | Apri l'app telefono Camfy (o il pannello, se nessun telefono è attivo) |
| **F7** | Focus mouse sul pannello on/off |
| **K** | Aggiungi un keyframe alla posizione corrente |
| **P** | Play/pausa del path cinematico |
| WASD + Space/Ctrl | Movimento; mouse per guardare |
| Rotella | Velocità (freecam/drone) o zoom (orbit) |
| Shift / Alt | Veloce / lento |

I nomi dei comandi e i tasti di default stanno in `config.lua`
(`Config.Commands`, `Config.Keys`, `Config.Photo.key`) e i tasti sono
rimappabili da ogni giocatore in *Impostazioni → Key Bindings → FiveM*.

### Foto e galleria

Con **F8** o `/camyphoto` Camy nasconde il pannello, fa il flash,
riproduce il suono dell'otturatore e scatta tramite screenshot-basic.
Insieme all'immagine salva: identifier e nome del giocatore, coordinate
e rotazione della camera, FOV, modalità, strada/zona
(`GetStreetNameAtCoord`) e timestamp. Ci sono un cooldown anti-spam e un
limite massimo di foto per giocatore, entrambi in config: oltre il
limite lo scatto viene rifiutato, non cancelliamo foto vecchie di
nascosto.

La galleria (`/camygallery`) mostra le tue foto in griglia, con
anteprima a schermo intero al click ed eliminazione delle proprie
foto. Chi ha il permesso `camy.admin` vede ed elimina le foto di tutti.
Dalla 1.1.0 la galleria ha due tab: **Foto** e **Violazioni**, con il
conteggio su ciascuna.

### Preset posizioni

Dal pannello salvi la posizione corrente con un nome, ci torni con un
click, la rinomini con l'icona a matita e la elimini con la ✕. Di serie
ci sono cinque preset (Legion Square, Vespucci Beach, Vinewood Sign,
Mount Chiliad, Los Santos Airport) che puoi cambiare in
`Config.Presets.defaults`.

I preset restano salvati sul PC del giocatore (KVP, come nella 1.0.0) e,
se `Config.Presets.syncToServer = true` e il database è collegato,
vengono anche sincronizzati in `camy_presets`, legati all'identifier:
così te li ritrovi cambiando PC. Senza database continua a funzionare
tutto in locale, semplicemente i preset non seguono il giocatore.

## Autovelox

Le postazioni si definiscono in `config.lua`, sezione
`Config.Speedcam`, e possono anche essere aggiunte in gioco dagli admin
(vedi Comandi admin): quelle da config e quelle da database
(`camy_cameras`) vengono unite a runtime. Ogni postazione ha un nome,
un'etichetta mostrata ai giocatori, le coordinate del punto di
rilevamento, il raggio entro cui scatta e la zona, da cui deriva il
limite se non ne imposti uno specifico:

| Zona | Limite di default |
|---|---|
| `residential` | 50 km/h |
| `urban` | 80 km/h |
| `rural` | 90 km/h |
| `highway` | 120 km/h |

I limiti per zona stanno in `Config.Speedcam.zoneLimits`; una
postazione può sovrascriverli con `speedLimit`. Quando un veicolo
attraversa il raggio sopra il limite più la tolleranza, Camy:

1. scatta la foto del veicolo tramite screenshot-basic (se attivo e
   con upload configurato; senza foto la violazione viene comunque
   salvata);
2. legge targa, velocità, strada e nome del guidatore;
3. salva la violazione in `camy_speed_violations`, collegata alla
   postazione e all'URL della foto;
4. mostra al guidatore la notifica Polizia Stradale con velocità
   rilevata, cartello del limite, eccesso in km/h, targa, strada, testo
   formale e sanzione stimata. La notifica ha una barra di countdown,
   si chiude con la ✕ o da sola allo scadere, e si mette in pausa se ci
   passi sopra il mouse. Se arrivano due violazioni di fila, la seconda
   aspetta in coda invece di sovrascrivere la prima. Se
   `Config.Speedcam.notifyPhone = true`, la segnalazione arriva anche
   sull'app Camfy.

Estratto della configurazione di serie (in `config.lua` trovi tutte le
opzioni, comprese esenzioni per veicoli di emergenza e classi veicolo
escluse, blip sulla mappa e marker 3D opzionali):

```lua
Config.Speedcam = {
    enabled = true,
    aceAdmin = 'camy.admin',     -- ACE per /camyvelox add|list|remove
    toleranceKmh = 5,            -- tolleranza oltre il limite (km/h)
    defaultRadius = 25.0,        -- metri, se la camera non lo specifica
    defaultCooldownSeconds = 60, -- per targa+camera (e per player+camera)
    globalCooldownSeconds = 10,  -- minimo tra due violazioni dello stesso player
    onlyDriver = true,           -- rileva solo chi guida
    exemptEmergencyVehicles = true,
    zoneLimits = {
        residential = 50,
        urban = 80,
        rural = 90,
        highway = 120,
    },
    cameras = {
        {
            name = 'delperro_freeway_east', label = 'Del Perro Freeway Est',
            coords = vector3(-1285.0, -890.0, 12.0), zone = 'highway',
            radius = 35.0, direction = 90.0, directionTolerance = 45.0,
        },
        {
            name = 'vespucci_blvd', label = 'Vespucci Boulevard',
            coords = vector3(-900.0, -1050.0, 6.0), zone = 'urban',
            radius = 25.0,
        },
        {
            name = 'vinewood_blvd', label = 'Vinewood Boulevard',
            coords = vector3(320.0, 180.0, 103.0), zone = 'urban',
            radius = 25.0, speedLimit = 70, -- limite specifico camera
        },
        -- ... altre postazioni di esempio in config.lua
    },
}
```

Il campo `direction` (heading dei veicoli controllati, in gradi) serve
sulle strade a doppia carreggiata: senza, la postazione rileva entrambi
i sensi di marcia; con `direction` e `directionTolerance` solo quello
indicato. La sanzione mostrata in notifica è una stima a fini RP
(`Config.Speedcam.fine`: base più importo per km/h di eccesso, punti
patente a scaglioni): Camy non addebita niente, per le multe vere
collega il tuo sistema all'evento server
`camy:server:violationSaved`.

Le coordinate qui sopra sono punti di partenza sensati, non postazioni
già tarate sulla tua mappa: vai sul posto con `/camy`, leggi le
coordinate nel pannello stando sulla corsia che vuoi controllare e
aggiorna `coords` e `radius` di conseguenza. Un raggio troppo grande su
una strada a doppia carreggiata rileva anche chi va nell'altro senso o
sulla parallela; un raggio troppo piccolo con veicoli molto veloci può
essere attraversato tra un controllo e l'altro. In città 15–20 metri
sono un buon punto di partenza, in autostrada 25–30.

Altre cose da sapere prima di accenderli:

- **Tolleranza.** Con `toleranceKmh = 5` e limite 80, il primo scatto
  parte a 86 km/h rilevati. L'eccesso mostrato e salvato è calcolato
  rispetto al limite, non alla tolleranza.
- **Cooldown.** Senza cooldown, un veicolo che resta nel raggio (o due
  postazioni vicine) genera una raffica di violazioni identiche. Il
  cooldown è per veicolo/postazione: 30 secondi sono ragionevoli.
- **Chi viene sanzionato.** La violazione è intestata al guidatore al
  momento dello scatto, con la targa del veicolo. Se il tuo server
  distingue proprietario e guidatore, quel controllo va fatto a valle
  sui dati salvati: Camy registra i fatti, non decide le responsabilità.
- **Passeggeri e veicoli senza guidatore** non generano violazioni.
- **Privacy.** A differenza della foto manuale, qui lo scatto è
  automatico. Dillo ai giocatori nelle regole del server: dove sono le
  postazioni (o almeno che esistono), cosa viene salvato e per quanto
  tempo tenete foto e violazioni. Nella sezione database trovi una
  query di pulizia per la retention.

Lo stato delle postazioni si vede nel pannello Camy (sezione
*Telecamere e autovelox*): pallino verde se attiva, cartello con il
limite, zona e strada. È una vista di sola lettura per i giocatori;
accendere, spegnere e ricaricare le postazioni è roba da admin, vedi
sotto.

### Comandi admin

| Comando | Permesso | Cosa fa |
|---|---|---|
| `/camyvelox list` | `camy.admin` | Elenca le postazioni (config + database) con zona, limite e stato |
| `/camyvelox add <nome> <zona> [limite]` | `camy.admin` | Crea una postazione alla tua posizione attuale e la salva in `camy_cameras` |
| `/camyvelox remove <nome>` | `camy.admin` | Rimuove una postazione da database |

Le postazioni definite in `config.lua` non si rimuovono da comando: per
quelle si modifica il file e si riavvia la risorsa, così la config resta
la fonte di verità per le postazioni fisse. Le azioni admin vengono
scritte in `camy_audit_log` (se `Config.Database.auditLog = true`), con
chi le ha fatte e quando. Chi ha `camy.admin` vede inoltre in galleria
foto e violazioni di tutti i giocatori.

## App telefono Camfy

Camfy è l'app compagna di Camy per il telefono in game: dalle sue
schermate il giocatore sfoglia le proprie foto, controlla le violazioni
a suo carico (foto, targa, velocità, limite, stato) e vede lo stato
delle postazioni autovelox. Non scatta foto e non apre la telecamera:
per quello resta il pannello Camy.

L'attivazione è in `config.lua`:

```lua
Config.Phone = {
    enabled = true,
    provider = 'auto', -- 'auto'|'lb-phone'|'qs-smartphone'|'gksphone'|'npwd'|'none'
    appName = 'Camfy',
    appIdentifier = 'camfy',
    appDescription = 'Foto Camy, galleria e violazioni autovelox',
    developer = 'Maxii-Studio',
    command = 'camfy',           -- /camfy
    notifyViolations = true,     -- push violazione sul telefono
    lbPhone = {
        size = 42000,            -- KB dichiarati nell'app store LB-Phone
        price = 0,
        defaultApp = false,      -- true = preinstallata per tutti
        ui = nil,                -- nil = interfaccia condivisa di Camy
    },
}
```

Se nessun telefono compatibile è avviato, `/camfy` apre il pannello NUI
di Camy come ripiego: il comando non resta mai senza risposta. Se hai
rinominato le risorse telefono sul tuo server, correggi i nomi in
`Config.Phone.resources`.

Con `provider = 'auto'` Camy cerca le risorse telefono note in ordine
(LB-Phone, qs-smartphone, gksphone, NPWD) e registra Camfy sulla prima
che trova avviata. Se ne hai più d'una installate — capita nei server
che migrano da un telefono all'altro — imposta il provider a mano,
altrimenti l'app finisce sul telefono sbagliato e sembra "non
installata".

### LB-Phone

Con LB-Phone la registrazione avviene tramite l'export `AddCustomApp`.
Camy la fa da sola all'avvio (adapter in `client/phone.lua`, export
protetto da `pcall`); se preferisci registrare l'app da una tua risorsa
(per esempio perché gestisci tutte le app custom in un unico posto),
l'equivalente è:

```lua
-- Esempio: registrazione manuale di Camfy su LB-Phone.
-- Controlla i campi sulla documentazione della versione che hai
-- installata: tra una major e l'altra qualche campo è cambiato nome.
exports['lb-phone']:AddCustomApp({
    identifier = 'camfy',
    name = 'Camfy',
    description = 'Foto e violazioni Camy',
    developer = 'Maxii-Studio',
    defaultApp = false,   -- true = presente di serie su ogni telefono
    size = 42000,         -- KB dichiarati, mostrati nello store
    price = 0,
    ui = GetCurrentResourceName() .. '/html/index.html', -- UI condivisa
})
```

Se registri a mano, imposta `Config.Phone.provider = 'none'` per non
farla registrare due volte: un identificativo duplicato su LB-Phone di
solito si traduce in un'app che non si apre o in un errore in console
del telefono, non di Camy.

### Alternative

| Telefono | Come si registra Camfy | Note |
|---|---|---|
| **LB-Phone** | Export `AddCustomApp` (sopra), automatico o manuale | `defaultApp = false` la mette nello store: i giocatori devono installarla. Se la vuoi già presente, metti `true`. |
| **qs-smartphone** | Registrazione app custom del telefono, stessi campi di `Config.Phone` | L'icona va dichiarata tra i file della risorsa telefono o servita via URL, a seconda della versione. |
| **gksphone** | App custom con interfaccia servita dalla risorsa Camy | Controlla che il nome risorsa nella stringa di registrazione corrisponda alla cartella reale. |
| **NPWD** | App registrata nella configurazione NPWD (`apps` / export dedicato a seconda della versione) | NPWD è open source e le API delle app sono cambiate nel tempo: verifica sulla tua build prima di dare per scontato che basti `provider = 'auto'`. |

In tutti i casi l'interfaccia di Camfy è servita dalla risorsa Camy e i
dati arrivano dagli stessi eventi della galleria: se la galleria in
game funziona e l'app è vuota, il problema è quasi sempre la
registrazione sul telefono, non il database.

## Lingue

| Codice | Lingua | Note |
|---|---|---|
| `it` | Italiano | Lingua di default e di ripiego |
| `en` | English | |
| `fr` | Français | |
| `es` | Español | |
| `pt` | Português | |
| `de` | Deutsch | |

La lingua di default del server si imposta con `Config.Locale = 'it'`
in `config.lua`. Ogni giocatore può cambiarla dal selettore in alto nel
pannello Camy: la scelta viene salvata nelle sue impostazioni
(`camy_settings`) e ricaricata al login successivo. Coprono pannello,
galleria, tab violazioni, stato autovelox e notifica Polizia Stradale,
testo formale compreso; se il server manda un testo di violazione
personalizzato (`message`), viene mostrato quello così com'è, nella
lingua in cui lo hai scritto tu.

Se una stringa manca in una lingua, si ripiega sull'italiano (poi
sull'inglese lato Lua) invece di mostrare la chiave grezza. Le
traduzioni lato Lua stanno in `locales/it.lua`, `en.lua`, `fr.lua`,
`es.lua`, `pt.lua`, `de.lua` e si usano con l'helper `_L('chiave')`;
quelle della NUI stanno in `html/app.js` (oggetto `I18N`). Per
aggiungere una settima lingua servono: il file in `locales/`, la voce
in `I18N` e nella lista `LOCALES` di `app.js`, un `<option>` nel
selettore in `html/index.html` e la riga in `fxmanifest.lua`.

## Permessi ACE

Di default tutti possono usare la telecamera e scattare foto
(`Config.RequireAce = false`). Gli autovelox e i comandi admin sono
invece sempre protetti, perché toccano dati di altri giocatori.

Per limitare Camy a un gruppo, imposta `Config.RequireAce = true` e
assegna i permessi in `server.cfg`:

```cfg
add_ace group.admin camy.use allow
add_ace group.admin camy.photo allow
add_ace group.admin camy.admin allow
add_principal identifier.license:xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx group.admin
```

| Permesso | Effetto |
|---|---|
| `camy.use` | Aprire la telecamera (solo se `RequireAce = true`) |
| `camy.photo` | Scattare foto (solo se `RequireAce = true`) |
| `camy.admin` | Galleria completa (foto e violazioni di tutti) e gestione postazioni autovelox con `/camyvelox` |

Un assetto che funziona in pratica: `camy.use` e `camy.photo` a tutti o
al gruppo dei giocatori fidati, `camy.admin` allo staff. Se nel tuo
server le postazioni le gestisce la stradale, assegna `camy.admin` al
job polizia dalla tua risorsa framework: Camy controlla solo l'ACE, non
sa cosa sia un job.

## Configurazione

Tutto sta in [`config.lua`](config.lua), commentato in italiano.
Le sezioni, in ordine:

- `Config.RequireAce`, `Config.AcePermission` — accesso alla telecamera
- `Config.Locale` — lingua di default (`it`, `en`, `fr`, `es`, `pt`, `de`)
- `Config.Commands`, `Config.Keys` — nomi comandi e tasti di default
- `Config.Move` — velocità, sensibilità mouse, smoothing, collisione
- `Config.Drone` / `Config.Orbit` / `Config.Follow` — parametri delle modalità
- `Config.Optics` — FOV, shake, DOF, timecycle, letterbox, mirino
- `Config.Cinematic` — durata segmenti, loop, massimo keyframe
- `Config.Camera` — transizioni, salvataggio stato, watchdog anti-stuck
- `Config.Presets` — preset inclusi, limite salvati, sincronizzazione su database
- `Config.Hud` — HUD informativo e frequenza di aggiornamento NUI
- `Config.Photo` — tasto, cooldown, limite foto, qualità, webhook/endpoint
- `Config.Notify` — toast NUI e ripieghi (ox_lib, feed GTA, chat), durata e suono violazione
- `Config.Speedcam` — autovelox: tolleranza, cooldown, limiti per zona, esenzioni, sanzione stimata, postazioni
- `Config.Phone` — app Camfy: provider, identificativo app, comando, opzioni LB-Phone
- `Config.Database` — provider (`auto`/`oxmysql`/`mysql-async`/`none`),
  creazione automatica delle tabelle, prefisso/nomi tabella
- `Config.Server` — log in console e controllo aggiornamenti opzionale

Dopo aver modificato `config.lua` serve `ensure Camy`. I giocatori già
in game vedono le nuove postazioni al successivo aggiornamento del
pannello; chi ha la galleria aperta deve riaprirla.

## Database

Schema completo in [`sql/camy.sql`](sql/camy.sql). In sintesi:

| Tabella | Contenuto |
|---|---|
| `camy_photos` | Foto manuali, autovelox e da telefono: identifier, nome, URL immagine, coordinate/rotazione camera, FOV, modalità, strada, timestamp |
| `camy_cameras` | Postazioni autovelox create in gioco (quelle da `config.lua` non stanno qui: vengono unite a runtime) |
| `camy_speed_violations` | Violazioni: postazione, identifier e nome del guidatore, targa, velocità, limite, eccesso, strada, URL foto, stato, timestamp |
| `camy_presets` | Preset posizioni sincronizzati per giocatore |
| `camy_settings` | Impostazioni globali e per giocatore (lingua, preferenze pannello) in JSON |
| `camy_audit_log` | Registro azioni: admin, violazioni, preset — chi, cosa, quando |
| `camy_migrations` | Versioni dello schema applicate, per gli aggiornamenti futuri |

Viste già pronte, utili per controlli rapidi e per collegare strumenti
esterni senza scrivere join ogni volta:

| Vista | Cosa restituisce |
|---|---|
| `camy_recent_violations` | Ultime violazioni con nome postazione e zona, già ordinate |
| `camy_violation_stats_by_camera` | Per postazione: violazioni totali, velocità media e massima, ultimo scatto |
| `camy_violation_stats_by_player` | Per giocatore: violazioni, eccesso massimo, ultima violazione |
| `camy_photo_stats` | Foto per giocatore e per modalità |

Esempi pratici. Le dieci postazioni che scattano di più:

```sql
SELECT * FROM camy_violation_stats_by_camera ORDER BY violations_total DESC LIMIT 10;
```

Pulizia retention: violazioni più vecchie di 90 giorni (adatta i giorni
alla policy del tuo server, e ricordati che questo cancella le righe,
non le immagini sull'host di upload):

```sql
DELETE FROM camy_speed_violations WHERE created_at < NOW() - INTERVAL 90 DAY;
```

Due note operative: gli identifier salvati sono le license FiveM, quindi
le query "per giocatore" restano valide anche se il giocatore cambia
nome in game; e se sposti il database o cambi prefisso tabelle in
config, le viste vanno ricreate, perché puntano ai nomi di tabella
originali.

## Exports ed eventi

Per altre risorse (menu, job, telefono, MDT):

```lua
-- Telecamera
exports['Camy']:Open('cinematic')        -- modalità: freecam/orbit/cinematic/drone/follow
exports['Camy']:Close()
exports['Camy']:SetMode('drone')
print(exports['Camy']:IsActive(), exports['Camy']:GetMode())

-- Path cinematico da script
exports['Camy']:TeleportCamera(vector3(195.0, -933.0, 35.0), vector3(-12.0, 0.0, 160.0), 50.0)
exports['Camy']:AddKeyframe()
-- ... sposta la camera e aggiungi altri keyframe ...
exports['Camy']:PlayPath()

-- Foto, galleria, violazioni
exports['Camy']:TakePhoto()
exports['Camy']:OpenGallery()

-- Stato completo
local state = exports['Camy']:GetState()
print(state.mode, state.coords, state.fov, state.keyframes)
```

Eventi client ascoltabili:

```lua
AddEventHandler('camy:client:opened', function(mode) end)
AddEventHandler('camy:client:closed', function() end)
AddEventHandler('camy:client:modeChanged', function(mode) end)
AddEventHandler('camy:client:pathFinished', function() end)
AddEventHandler('camy:client:photoTaken', function(imageUrl, metadata) end)
AddEventHandler('camy:client:photoFailed', function(reason) end)
-- 1.1.0: violazione autovelox appena registrata a carico del giocatore
AddEventHandler('camy:client:violation', function(violation)
    -- violation = { speed, limit, excess, plate, street, imageUrl, cameraId }
end)
```

Sul server, `camy:server:violationSaved` viene emesso a ogni violazione
salvata, con i dati completi: è il punto di aggancio pensato per multe,
MDT o notifiche al job polizia nelle tue risorse, senza dover leggere
il database in polling. Sempre lato server ci sono gli export
`GetDatabaseProvider()` (provider rilevato: `oxmysql`, `mysql-async` o
`none`) e `CanUse(source)` (controllo permessi ACE).

Aprire e chiudere la camera di un giocatore dal server:

```lua
TriggerClientEvent('camy:client:open', source, 'orbit')
TriggerClientEvent('camy:client:close', source)
```

## Aggiornare dalla 1.0.0

1. Fai una copia di backup della cartella `Camy` e del tuo
   `config.lua` attuale.
2. Sostituisci i file della risorsa con quelli della 1.1.0 e riporta
   le tue impostazioni nel nuovo `config.lua`: le sezioni della 1.0.0
   ci sono tutte, si aggiungono `Config.Locale`, `Config.Speedcam` e
   `Config.Phone`. Se incolli il vecchio config sopra il nuovo, gli
   autovelox restano spenti perché manca la sezione: è il comportamento
   voluto, non un errore.
3. Le nuove tabelle e viste vengono create al primo avvio se
   `autoCreateTable = true`; la tabella `camy_photos` esistente non
   viene toccata e le foto vecchie restano in galleria.
4. I preset salvati in KVP continuano a funzionare come prima; con la
   sincronizzazione attiva vengono copiati su database man mano che li
   usi o li modifichi.
5. `ensure Camy` e controlla la console: Camy stampa versione,
   provider database rilevato, postazioni caricate e provider telefono
   scelto. Se qualcosa manca, lo scrive lì.

## Domande frequenti

**La foto non si scatta.**
Controlla in quest'ordine: `screenshot-basic` avviato prima di Camy;
`uploadWebhook` o `uploadEndpoint` compilato in `config.lua`; cooldown
non ancora scaduto o limite foto per giocatore raggiunto. In console
server Camy scrive il motivo del rifiuto, non devi indovinarlo.

**La galleria è vuota o dice che manca il database.**
Serve oxmysql (o mysql-async) avviato **prima** di Camy e con stringa
MySQL valida. Il provider rilevato è stampato in console all'avvio: se
leggi `provider: none`, Camy non ha trovato nessun database.

**L'autovelox scatta a tutti, anche a chi va piano.**
Quasi sempre è il raggio che copre una strada parallela o la
carreggiata opposta, oppure la tolleranza impostata a zero con limiti
bassi. Restringi il raggio, sposta il punto di rilevamento sulla corsia
giusta e lascia qualche km/h di tolleranza. Se scatta a veicolo fermo,
controlla che le coordinate non siano finite sopra un parcheggio o uno
spawn.

**L'autovelox non scatta mai.**
`Config.Speedcam.enabled = false`,
screenshot-basic assente con `savePhoto = true` (in quel caso la
violazione viene comunque registrata senza foto, e la console lo
segnala), oppure raggio troppo piccolo per la velocità di passaggio.
Nel pannello, sezione *Telecamere e autovelox*, vedi subito se la
postazione risulta attiva e con che limite.

**La notifica di violazione è arrivata ma la targa è vuota.**
Succede con veicoli senza targa leggibile o modelli con targa non
standard. La violazione viene salvata lo stesso con velocità, strada e
foto: la targa si recupera dall'immagine, se serve.

**L'app Camfy non compare sul telefono.**
Verifica che il telefono parta prima di Camy, che
`Config.Phone.provider` punti al telefono giusto (con più telefoni
installati, `auto` ne sceglie uno solo) e che i nomi in
`Config.Phone.resources` corrispondano alle cartelle reali. Su LB-Phone con
`defaultApp = false` l'app va installata dallo store del telefono: non
è un errore, è il comportamento di default.

**Ho cambiato lingua ma alcune scritte restano in italiano.**
Le stringhe del pannello sono tradotte tutte; restano in italiano i
testi che hai scritto tu (nome delle postazioni, messaggio formale
personalizzato) e le eventuali chiavi mancanti, che ripiegano
sull'italiano per scelta. Se trovi una chiave non tradotta che non è
tua, segnalala: è una svista nostra.

**Il DOF non si vede.**
La profondità di campo dipende dalle impostazioni grafiche del
giocatore (post-processing). È un limite del motore, non un bug di
Camy: con post-processing basso o disattivato l'effetto sparisce.

**La collisione freecam è imprecisa.**
Il raycast è approssimato (singolo raggio): serve a non attraversare i
muri più evidenti, non è una collisione fisica completa. Se ti dà
fastidio, disattivala da config o dal pannello.

**Posso usarlo senza ESX/QBCore?**
Sì, Camy è standalone. I permessi usano gli ACE nativi; framework e job
servono solo se vuoi agganciare multe o gestione postazioni ai tuoi
sistemi, e per quello ci sono eventi ed export.

**Le foto e le violazioni dove finiscono, e per quanto?**
Le immagini sull'host configurato (webhook Discord o tuo endpoint), i
metadati nel tuo database. La retention la decidi tu: nella sezione
database c'è la query di pulizia. Se usi un webhook Discord, ricorda
che cancellare la riga dal database non cancella l'allegato dal canale.

**Quanto pesa sulle prestazioni?**
La telecamera gira sul client di chi la usa. Gli autovelox controllano
i veicoli vicino alle postazioni a intervalli, non ogni frame su tutta
la mappa: con le postazioni di serie il costo è trascurabile, con
centinaia di postazioni conviene tenere i raggi sensati e non
sovrapposti. La NUI si aggiorna alla frequenza di
`Config.Hud.nuiUpdateMs` solo a pannello aperto.

## Roadmap

Idee già ragionate, in ordine di probabilità. Non sono promesse con
data: se una ti serve davvero, apri una issue e racconta il caso d'uso,
che è il modo più rapido per farla salire in lista.

### v1.2 — Controllo del territorio

- **ANPR / lettura targhe in tempo reale.** Le postazioni esistenti
  leggono anche i veicoli che passano sotto il limite e segnalano
  targhe ricercate o veicoli rubati al job polizia, con lista targhe
  gestita da comando e da database. Stessa infrastruttura autovelox,
  secondo tipo di controllo.
- **Zone a traffico limitato (ZTL).** Aree con orari e permessi di
  accesso (residenti, job, whitelist per targa): chi entra senza
  permesso genera una violazione come per gli autovelox, con la stessa
  notifica e lo stesso salvataggio.
- **Anteprima del path cinematico** con linea 3D dei keyframe e
  salvataggio/caricamento dei path completi, non solo delle posizioni
  singole.
- **Foto preferite e galleria pubblica** opzionale, con moderazione
  admin prima della pubblicazione.

### v1.3 — Strumenti per lo staff

- **Dashboard web** (sola lettura o con login staff) su foto,
  violazioni e statistiche postazioni, appoggiata alle viste SQL già
  presenti: niente nuovo schema, solo una faccia sopra i dati.
- **Integrazione MDT polizia.** Le violazioni compaiono nel terminale
  del job polizia (export/eventi verso gli MDT più diffusi), con foto
  allegata e stato della pratica (aperta, pagata, contestata).
- **Focus DOF automatico** sull'entità inquadrata e preset di
  ottica salvabili insieme alla posizione.

### v2.0 — Sanzioni e integrazioni

- **Multe automatiche opzionali** per ESX e QBCore: alla violazione
  corrisponde una multa con importo calcolato sull'eccesso, pagamento
  in game o tramite app telefono, maggiorazioni per ritardo. Resta
  opzionale e disattivata di default: Camy continua a funzionare senza
  framework per chi non la vuole.
- **API HTTP in lettura** (con token) per statistiche e violazioni,
  pensata per siti del server e bot Discord.
- **Postazioni mobili** (autovelox su veicolo polizia parcheggiato) e
  tutor di tratta con velocità media tra due postazioni.

## Struttura della risorsa

```
Camy/
├── fxmanifest.lua
├── config.lua            -- tutta la configurazione
├── locales/              -- it, en, fr, es, pt, de (helper _L)
├── client/
│   ├── main.lua          -- telecamera, scatti, NUI, preset
│   ├── speedcam.lua      -- autovelox: rilevamento, flash, blip, /camyvelox
│   └── phone.lua         -- app Camfy: adapter telefoni + ripiego NUI
├── server/
│   ├── main.lua          -- database, permessi, galleria, audit
│   ├── speedcam.lua      -- autovelox: validazione, salvataggio, admin
│   └── phone.lua         -- Camfy: dati galleria/violazioni, notifiche push
├── html/
│   ├── index.html        -- pannello, galleria, notifica violazione
│   ├── style.css
│   └── app.js            -- logica NUI e traduzioni interfaccia
├── sql/camy.sql          -- schema completo (tabelle e viste)
└── README.md
```

## Licenza

MIT © Maxii-Studio — vedi [LICENSE](LICENSE). Se pubblichi una versione
modificata, lascia il riferimento all'autore originale: è l'unica cosa
che la licenza chiede, oltre a non dare garanzie a nome nostro.
