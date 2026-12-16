# 📸 Camy — Telecamera cinematografica moderna per FiveM

**Camy** è uno script di telecamera completamente moderno per FiveM (GTA V):
freecam libera, orbit camera, path cinematici con keyframe, drone con inerzia,
chase camera veicolo, **scatto foto con salvataggio su database e galleria**,
il tutto con un pannello NUI glassmorphism scuro, elegante e intuitivo.

Nessuna dipendenza obbligatoria e nessun framework richiesto (ESX/QBCore non
servono): Camy funziona standalone. Le funzioni foto/DB usano risorse
opzionali rilevate automaticamente a runtime.

![FiveM](https://img.shields.io/badge/FiveM-cerulean-blue)
![Lua](https://img.shields.io/badge/Lua-5.4-2c2d72)
![Version](https://img.shields.io/badge/version-1.0.0-green)
![License](https://img.shields.io/badge/license-MIT-lightgrey)

---

## ✨ Funzionalità

### Modalità camera
| Modalità | Descrizione |
|---|---|
| **Freecam** | Volo libero WASD/QE + mouse, rotella per la velocità, Shift veloce, Alt lento, smoothing, collisione raycast opzionale |
| **Orbit** | Orbita attorno a ped o veicolo con zoom a rotella |
| **Cinematic** | Path con keyframe, interpolazione **Catmull-Rom** morbida, play/pausa/stop, velocità, loop, easing |
| **Drone** | Inerzia fisica, attrito aria, tilt visivo su strafe/spinta, FOV dinamico |
| **Follow** | Chase camera veicolo con lag morbido e look-ahead |

### Effetti e ottica
- FOV regolabile 10–110 (teleobiettivo ↔ grandangolo) + FOV dinamico con la velocità
- Shake camera, profondità di campo (DOF), timecycle opzionale
- **Letterbox cinematografico** e mirino centrale via NUI
- HUD con coordinate, velocità, FOV e modalità
- Preset di posizioni salvati sul client (KVP), con 5 preset inclusi

### 📸 Scatto foto + Database + Galleria
- Tasto **F8** o comando `/camyphoto`: flash NUI, suono otturatore, pannello nascosto durante lo scatto per una foto pulita
- Screenshot tramite **screenshot-basic** (opzionale) con upload su **webhook Discord** o endpoint HTTP tuo
- Metadati salvati: identifier, nome giocatore, coordinate e rotazione camera, FOV, modalità, **strada/zona** (`GetStreetNameAtCoord`), timestamp
- Salvataggio su **MySQL** tramite **oxmysql** (consigliato) con fallback **mysql-async**, tabella `camy_photos` creata automaticamente
- **Galleria** `/camygallery`: griglia foto dal DB, anteprima grande, eliminazione delle proprie foto
- Anti-spam: cooldown configurabile e limite massimo foto per giocatore
- Permessi ACE: `camy.photo` per scattare, `camy.admin` per vedere/eliminare tutte le foto

### Sicurezza
- Alla chiusura, alla morte del ped o allo stop della risorsa la camera
  gameplay viene **sempre ripristinata**: niente stuck cam
- Controlli di gioco disattivati mentre la camera è attiva (niente spari accidentali)

---

## 🚀 Installazione

### Base (solo camera)
1. Copia la cartella `Camy` in `resources/`
2. Aggiungi in `server.cfg`:
   ```cfg
   ensure Camy
   ```
3. Riavvia il server o fai `refresh` + `ensure Camy` dalla console

### Foto + Database (opzionale ma consigliato)
1. Installa [screenshot-basic](https://github.com/citizenfx/screenshot-basic)
   e [oxmysql](https://github.com/overextended/oxmysql) (oppure mysql-async)
2. Configura la stringa MySQL in `server.cfg` come da documentazione oxmysql:
   ```cfg
   set mysql_connection_string "mysql://utente:password@localhost/nome_database?charset=utf8mb4"
   ```
3. Ordine di avvio in `server.cfg`:
   ```cfg
   ensure oxmysql
   ensure screenshot-basic
   ensure Camy
   ```
4. Tabella: viene creata automaticamente (`Config.Database.autoCreateTable = true`),
   oppure importa manualmente [`sql/camy.sql`](sql/camy.sql)
5. Configura la destinazione upload in `config.lua` (vedi sotto)

### Configurazione upload foto
In `config.lua`, sezione `Config.Photo`, scegli **una** destinazione:

**Opzione A — Webhook Discord** (più semplice):
```lua
uploadWebhook = 'https://discord.com/api/webhooks/XXXX/YYYY',
uploadEndpoint = '',
```

**Opzione B — Endpoint HTTP tuo** che riceve il file multipart e risponde
JSON con l'URL pubblico (`{ "url": "https://..." }` oppure formato Discord
`{ "attachments": [{ "url": "..." }] }`):
```lua
uploadWebhook = '',
uploadEndpoint = 'https://tuosito.it/upload',
uploadField = 'files[]',
```

> ⚠️ **Privacy:** le foto vengono scattate e salvate **solo** quando il
> giocatore preme il tasto foto o usa `/camyphoto`. Nessuno scatto automatico,
> nessuna cattura nascosta. L'URL dell'immagine e i metadati (posizione,
> strada, nome) finiscono nel tuo DB e sull'host di upload configurato:
> informa i giocatori secondo le regole del tuo server.

---

## 🎮 Comandi e tasti

| Comando / Tasto | Azione |
|---|---|
| `/camy` · **F6** | Apri/chiudi pannello Camy |
| `/freecam` | Freecam libera |
| `/orbit` | Orbit camera |
| `/cinematic` | Modalità cinematica (path) |
| `/drone` | Drone con inerzia |
| `/follow` | Chase camera veicolo |
| `/camyphoto` · **F8** | 📸 Scatta foto e salva su DB |
| `/camygallery` | 🖼 Apri galleria foto |
| **F7** | Focus mouse pannello on/off |
| **K** | Aggiungi keyframe alla posizione corrente |
| **P** | Play/pausa path cinematico |
| WASD + Space/Ctrl | Movimento · mouse per guardare |
| Rotella mouse | Velocità (freecam/drone) o zoom (orbit) |
| Shift / Alt | Veloce / lento |

Tutti i tasti sono rimappabili in *Impostazioni → Key Bindings → FiveM*.

---

## 🔐 Permessi ACE (opzionali)

Di default tutti possono usare Camy (`Config.RequireAce = false`).
Per limitarlo, imposta `Config.RequireAce = true` e in `server.cfg`:

```cfg
add_ace group.admin camy.use allow
add_ace group.admin camy.photo allow
add_ace group.admin camy.admin allow
add_principal identifier.license:xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx group.admin
```

| Permesso | Effetto |
|---|---|
| `camy.use` | Aprire la telecamera |
| `camy.photo` | Scattare foto (se `RequireAce = true`) |
| `camy.admin` | Galleria completa: vedere ed eliminare le foto di tutti |

---

## ⚙️ Configurazione

Tutto in [`config.lua`](config.lua), commentato in italiano:

- `Config.Move` — velocità, sensibilità mouse, smoothing, collisione
- `Config.Drone` / `Config.Orbit` / `Config.Follow` — parametri modalità
- `Config.Optics` — FOV, shake, DOF, timecycle, letterbox, mirino
- `Config.Cinematic` — durata segmenti, loop, max keyframe
- `Config.Presets` — preset inclusi e limite salvati
- `Config.Photo` — tasto, cooldown, max foto, qualità, webhook/endpoint
- `Config.Database` — provider (`auto`/`oxmysql`/`mysql-async`/`none`), tabella

---

## 🧩 Exports ed eventi per altre risorse

```lua
-- Apri Camy in una modalità
exports['Camy']:Open('cinematic')
exports['Camy']:Close()
exports['Camy']:SetMode('drone')
print(exports['Camy']:IsActive(), exports['Camy']:GetMode())

-- Path cinematico da script
exports['Camy']:TeleportCamera(vector3(195.0, -933.0, 35.0), vector3(-12.0, 0.0, 160.0), 50.0)
exports['Camy']:AddKeyframe()
-- ... sposta la camera e aggiungi altri keyframe ...
exports['Camy']:PlayPath()

-- Foto e galleria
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
```

Eventi per aprire/chiudere da server:

```lua
TriggerClientEvent('camy:client:open', source, 'orbit')
TriggerClientEvent('camy:client:close', source)
```

---

## 🗄️ Schema database

Tabella `camy_photos` (vedi [`sql/camy.sql`](sql/camy.sql)):

| Colonna | Tipo | Descrizione |
|---|---|---|
| `id` | INT PK | ID foto |
| `identifier` | VARCHAR(80) | License identifier del giocatore |
| `player_name` | VARCHAR(80) | Nome in gioco |
| `image_url` | VARCHAR(1024) | URL pubblico dell'immagine |
| `coords` | VARCHAR(128) | `x,y,z` della camera |
| `rotation` | VARCHAR(128) | `pitch,roll,yaw` |
| `fov` | FLOAT | Campo visivo allo scatto |
| `mode` | VARCHAR(32) | Modalità camera |
| `street` | VARCHAR(160) | Strada/zona |
| `created_at` | TIMESTAMP | Data/ora salvataggio |

---

## ❓ FAQ

**La foto non si scatta.**
Controlla che `screenshot-basic` sia avviato e che in `config.lua` ci sia
`uploadWebhook` oppure `uploadEndpoint`. In console server Camy avvisa se
screenshot-basic manca.

**La galleria è vuota / dice "nessun database".**
Serve oxmysql (o mysql-async) avviato **prima** di Camy e con stringa MySQL
valida. Provider rilevato mostrato in console all'avvio.

**Il DOF non si vede.**
La profondità di campo dipende dalle impostazioni grafiche del giocatore
(post-processing). È un limite del motore, non un bug di Camy.

**La collisione freecam è imprecisa.**
Il raycast è approssimato (singolo raggio): serve a non attraversare i muri
più evidenti, non è una collisione fisica completa. Disattivabile in config/pannello.

**Posso usarlo senza ESX/QBCore?**
Sì, Camy è standalone. I permessi usano ACE nativo.

**Le foto dove finiscono?**
Sull'host configurato (webhook Discord o tuo endpoint); nel DB salviamo solo
URL e metadati, non il file binario.

---

## 🗺️ Roadmap

- [ ] Anteprima path con linea 3D dei keyframe
- [ ] Salvataggio/caricamento path cinematici completi (KVP/DB)
- [ ] Galleria pubblica condivisa e foto preferite
- [ ] Focus DOF automatico sull'entità inquadrata
- [ ] Integrazione opzionale con framework per permessi job/gruppo

---

## 📄 Licenza

MIT © Maxii-Studio — vedi [LICENSE](LICENSE).
