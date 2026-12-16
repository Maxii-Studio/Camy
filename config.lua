--[[
    Camy - Configurazione
    Modifica questi valori per adattare Camy al tuo server.
    Tutti i tasti sono rimappabili dai giocatori in
    Impostazioni > Key Bindings > FiveM.
]]

Config = {}

-- Versione (usata da server/log e dal controllo aggiornamenti opzionale)
Config.Version = '1.1.0'

-- ---------------------------------------------------------------------------
-- Permessi
-- ---------------------------------------------------------------------------
-- Se true, solo i giocatori con il permesso ACE "camy.use" possono aprire
-- Camy. Assegnalo in server.cfg, es.:  add_ace group.admin camy.use allow
Config.RequireAce = false
Config.AcePermission = 'camy.use'

-- ---------------------------------------------------------------------------
-- Comandi e tasti
-- ---------------------------------------------------------------------------
Config.Commands = {
    main = 'camy',        -- /camy          apre/chiude il pannello
    freecam = 'freecam',  -- /freecam       freecam libera
    orbit = 'orbit',      -- /orbit         orbit attorno a ped/veicolo
    cinematic = 'cinematic', -- /cinematic  modalita cinematica (path)
    drone = 'drone',      -- /drone         drone con inerzia
    follow = 'follow',    -- /follow        chase camera veicolo
    velox = 'camyvelox',  -- /camyvelox     admin autovelox: add|list|remove
    camfy = 'camfy',      -- /camfy         apre app telefono Camfy
}

-- Tasti di default per RegisterKeyMapping (rimappabili dal giocatore).
-- Nomi tasti FiveM: https://docs.fivem.net/docs/game-references/input-mapper-parameter-ids/keyboard/
Config.Keys = {
    toggle = 'F6',        -- apre/chiude Camy
    focus = 'F7',         -- attiva/disattiva il focus mouse sulla NUI
    addKeyframe = 'K',    -- aggiunge un keyframe alla posizione corrente
    playPath = 'P',       -- play/pausa del path cinematico
}

-- ---------------------------------------------------------------------------
-- Movimento e sensibilita
-- ---------------------------------------------------------------------------
Config.Move = {
    baseSpeed = 8.0,       -- unita/secondo in freecam
    minSpeed = 0.5,
    maxSpeed = 120.0,
    speedStep = 1.25,      -- moltiplicatore rotella mouse
    fastMultiplier = 4.0,  -- Shift
    slowMultiplier = 0.25, -- Alt
    mouseSensitivity = 6.0,
    smoothing = 0.18,      -- 0 = nessuno, 0.95 = molto morbido (lerp)
    collision = false,     -- raycast anti-muro in freecam (approssimato)
    collisionRadius = 0.35,
}

-- Drone: inerzia e tilt
Config.Drone = {
    acceleration = 22.0,
    damping = 1.6,         -- attrito aria (piu alto = si ferma prima)
    maxTilt = 14.0,        -- gradi di roll/pitch visivi
    tiltSmoothing = 0.12,
}

-- Orbit camera
Config.Orbit = {
    defaultDistance = 6.0,
    minDistance = 1.5,
    maxDistance = 60.0,
    zoomStep = 1.15,
    heightOffset = 0.6,
}

-- Follow / chase camera veicolo
Config.Follow = {
    distance = 8.5,
    height = 3.2,
    lag = 0.08,            -- 0 = rigida, valori bassi = piu ritardo morbido
    lookAhead = 4.0,
}

-- ---------------------------------------------------------------------------
-- Ottica ed effetti
-- ---------------------------------------------------------------------------
Config.Optics = {
    defaultFov = 50.0,
    minFov = 10.0,         -- teleobiettivo
    maxFov = 110.0,        -- grandangolo
    fovStep = 2.0,
    dynamicFov = true,     -- FOV che si allarga con la velocita (drone/follow)
    dynamicFovAmount = 8.0,
    shake = 0.0,           -- 0 = nessuno; consigliato 0.05 - 0.35
    dof = false,           -- profondita di campo (dipende da impostazioni grafiche)
    dofFocalLength = 1.2,
    dofNear = 0.5,
    dofFar = 60.0,
    timecycle = nil,       -- es. 'cinema' oppure nil per nessuno
    letterbox = false,     -- bande nere cinematiche via NUI
    crosshair = false,     -- mirino centrale via NUI
}

-- ---------------------------------------------------------------------------
-- Cinematica (path con keyframe)
-- ---------------------------------------------------------------------------
Config.Cinematic = {
    defaultSegmentTime = 4.0, -- secondi tra un keyframe e il successivo
    minSegmentTime = 0.5,
    maxSegmentTime = 60.0,
    loop = false,
    easeInOut = true,         -- easing morbido inizio/fine segmento
    maxKeyframes = 128,
}

-- ---------------------------------------------------------------------------
-- Preset di posizioni (salvati in KVP sul client del giocatore)
-- ---------------------------------------------------------------------------
Config.Presets = {
    maxSaved = 32,
    -- Preset inclusi di fabbrica (coordinate GTA V). I giocatori possono
    -- aggiungerne altri dal pannello; quelli salvati restano sul loro PC.
    defaults = {
        { name = 'Legion Square', coords = vector3(195.0, -933.0, 35.0), rotation = vector3(-12.0, 0.0, 160.0), fov = 50.0 },
        { name = 'Vespucci Beach', coords = vector3(-1450.0, -1070.0, 12.0), rotation = vector3(-6.0, 0.0, 40.0), fov = 55.0 },
        { name = 'Vinewood Sign', coords = vector3(711.0, 1198.0, 348.0), rotation = vector3(-10.0, 0.0, 200.0), fov = 45.0 },
        { name = 'Mount Chiliad', coords = vector3(501.0, 5604.0, 800.0), rotation = vector3(-18.0, 0.0, 180.0), fov = 60.0 },
        { name = 'Los Santos Airport', coords = vector3(-1037.0, -2738.0, 22.0), rotation = vector3(-8.0, 0.0, 330.0), fov = 50.0 },
    },
}

-- ---------------------------------------------------------------------------
-- HUD e interfaccia
-- ---------------------------------------------------------------------------
Config.Hud = {
    showInfo = true,       -- coordinate/velocita/FOV/modalita a schermo
    nuiUpdateMs = 120,     -- frequenza aggiornamento dati verso la NUI
}

-- ---------------------------------------------------------------------------
-- Server
-- ---------------------------------------------------------------------------
Config.Server = {
    logUsage = true,          -- log in console server di aperture/chiusure
    versionCheck = false,     -- controllo aggiornamenti (disattivato)
    versionUrl = '',          -- URL JSON { "version": "x.y.z" } se abilitato
}

-- ---------------------------------------------------------------------------
-- Scatto foto e database
-- ---------------------------------------------------------------------------
-- Privacy: la foto viene scattata e salvata SOLO quando il giocatore preme
-- il tasto foto o usa /camyphoto. Nessuno scatto automatico.
Config.Photo = {
    enabled = true,
    key = 'F8',                 -- tasto scatto (rimappabile)
    command = 'camyphoto',      -- /camyphoto
    galleryCommand = 'camygallery', -- /camygallery
    flash = true,               -- effetto flash NUI allo scatto
    sound = true,               -- suono otturatore (nativo GTA)
    cooldownSeconds = 5,        -- anti-spam tra uno scatto e l'altro
    maxPhotosPerPlayer = 100,   -- oltre, lo scatto viene rifiutato
    quality = 0.92,             -- qualita JPEG screenshot-basic (0.1 - 1.0)
    encoding = 'jpg',           -- 'jpg' | 'png' | 'webp'
    -- Destinazione upload screenshot-basic. Scegli UNA delle due:
    -- 1) webhook Discord: incolla l'URL del webhook del tuo canale.
    uploadWebhook = '',
    -- 2) endpoint HTTP tuo che riceve il file (multipart) e risponde JSON
    --    con l'URL pubblico, es. { "url": "https://..." } oppure
    --    formato Discord { "attachments": [{ "url": "..." }] }.
    uploadEndpoint = '',
    uploadField = 'files[]',    -- nome campo multipart (Discord: files[])
    -- Permessi ACE opzionali: se RequireAce e' true, lo scatto richiede
    -- camy.photo; camy.admin vede/elimina le foto di tutti in galleria.
    acePhoto = 'camy.photo',
    aceAdmin = 'camy.admin',
}

Config.Database = {
    enabled = true,
    provider = 'auto',          -- 'auto' | 'oxmysql' | 'mysql-async' | 'none'
    autoCreateTable = true,     -- crea camy_photos se non esiste
    table = 'camy_photos',
}

-- ---------------------------------------------------------------------------
-- v1.1.0: lingua / locales
-- ---------------------------------------------------------------------------
-- File in locales/: it, en, fr, es, pt, de. Helper globale _L(key, ...)
-- con fallback: lingua scelta -> it -> en -> chiave grezza.
Config.Locale = 'it'

-- ---------------------------------------------------------------------------
-- v1.1.0: gestione telecamera (state machine, transizioni, watchdog)
-- ---------------------------------------------------------------------------
Config.Camera = {
    -- Transizione fluida (blend) tra modalita/preset/teleport, in ms.
    -- 0 = cambio istantaneo (comportamento v1.0.0).
    transitionMs = 650,
    transitionEase = true,       -- easing smoothstep sulla transizione
    -- Salvataggio/ripristino stato: alla chiusura salva modalita, posizione,
    -- rotazione, FOV, velocita, keyframe ecc. in KVP; alla riapertura li
    -- ripristina (solo se restoreLastState = true).
    saveStateOnClose = true,
    restoreLastState = false,    -- true = riapri dove avevi lasciato
    restoreKeyframes = true,     -- ripristina anche i keyframe salvati
    -- Anti-stuck watchdog: se la camera resta attiva senza input oltre
    -- idleSeconds (nelle modalita elencate, non durante play cinematico),
    -- oppure l'handle camera diventa invalido, Camy ripristina la camera
    -- gameplay e avvisa il giocatore. Mai stuck cam.
    watchdog = {
        enabled = true,
        checkMs = 1000,
        idleSeconds = 300,       -- 0 = disattiva il controllo inattivita
        idleModes = { freecam = true, drone = true, cinematic = true },
        maxSessionSeconds = 0,   -- 0 = nessuna durata massima sessione
        notifyOnRestore = true,
    },
    -- Errori nelle update di modalita: pcall + recupero. Dopo questo numero
    -- di errori consecutivi la camera viene chiusa in sicurezza.
    maxConsecutiveErrors = 5,
}

-- Preset: oltre al KVP locale, sincronizzazione opzionale su DB (camy_presets)
-- tramite server. Se il DB non e collegato resta solo il salvataggio locale.
Config.Presets.syncToServer = true
Config.Presets.maxNameLength = 40

-- ---------------------------------------------------------------------------
-- v1.1.0: notifiche avanzate (toast NUI + fallback)
-- ---------------------------------------------------------------------------
-- Il client invia SendNUIMessage({ action='toast', type='violation'|'info'|
-- 'success'|'error', title=..., message=..., duration=ms, data={...} }).
-- Se la UI non gestisce ancora i toast, i fallback sotto garantiscono che il
-- messaggio arrivi comunque al giocatore.
Config.Notify = {
    nuiToast = true,             -- toast NUI (action='toast')
    oxLib = true,                -- se ox_lib e avviato usa exports.ox_lib:notify
    feedFallback = true,         -- notifica feed GTA nativa
    chatFallback = false,        -- messaggio chat (chat:addMessage)
    violationDurationMs = 12000, -- durata toast violazione autovelox
    defaultDurationMs = 5000,
    sound = true,                -- suono opzionale alla violazione
    soundName = 'TIMER_STOP',    -- PlaySoundFrontend(soundName, soundSet)
    soundSet = 'HUD_MINI_GAME_SOUNDSET',
}

-- ---------------------------------------------------------------------------
-- v1.1.0: autovelox integrato (speedcam)
-- ---------------------------------------------------------------------------
-- Rilevamento lato client (GetEntitySpeed * 3.6), validazione e salvataggio
-- lato server su camy_speed_violations. Le telecamere arrivano da questa
-- config (id 'cfg:<nome>') + tabella DB camy_cameras (gestibili in gioco con
-- /camyvelox add|list|remove, ACE camy.admin).
-- Limite effettivo: speedLimit della camera, altrimenti zoneLimits[zone].
Config.Speedcam = {
    enabled = true,
    aceAdmin = 'camy.admin',     -- ACE per /camyvelox add|list|remove
    toleranceKmh = 5,            -- tolleranza oltre il limite (km/h)
    defaultRadius = 25.0,        -- metri, se la camera non lo specifica
    defaultCooldownSeconds = 60, -- per targa+camera (e per player+camera)
    globalCooldownSeconds = 10,  -- minimo tra due violazioni dello stesso player
    maxPlausibleKmh = 400,       -- sopra: dato scartato dal server (anti-cheat base)
    onlyDriver = true,           -- rileva solo chi guida
    exemptEmergencyVehicles = true, -- classi veicolo 18/19 (emergenza/militari)
    exemptVehicleClasses = { 13, 14, 15, 16, 21 }, -- bici, barche, eli, aerei, treni
    exemptPlatePrefixes = {},    -- es. { 'POL', 'EMS' } targhe esenti
    -- Limiti per zona (km/h): urbana 80 e autostrada 120 come da specifica.
    zoneLimits = {
        residential = 50,
        urban = 80,
        rural = 90,
        highway = 120,
    },
    -- Foto violazione con screenshot-basic (se avviato e upload configurato
    -- in Config.Photo). Senza foto la violazione viene comunque salvata.
    photo = {
        enabled = true,
        flash = true,            -- flash NUI (action='flash') allo scatto
        delayMs = 120,           -- attesa prima dello scatto (flash visibile)
    },
    -- Sanzione stimata mostrata in notifica (solo RP, nessun addebito reale:
    -- collega il tuo sistema multe all'evento server camy:server:violationSaved).
    fine = {
        base = 150,              -- $ base
        perKmhOver = 12,         -- $ per km/h di eccesso
        max = 5000,
        pointsTiers = {          -- eccesso minimo -> punti patente stimati
            { over = 60, points = 10 },
            { over = 40, points = 6 },
            { over = 20, points = 3 },
            { over = 10, points = 1 },
            { over = 0,  points = 0 },
        },
    },
    -- Varianti formali del messaggio: 'main' | 'alt1' | 'alt2' | 'random'
    messageVariant = 'main',
    notifyPhone = true,          -- notifica anche sull'app Camfy (telefono)
    -- Segnalazione visiva telecamere
    blips = {
        enabled = true,
        sprite = 184,            -- icona camera
        color = 1,
        scale = 0.8,
        shortRange = true,
        label = 'Autovelox',
    },
    markers = {
        enabled = false,         -- marker 3D sul punto camera (debug/RP)
        type = 1,
        size = 1.2,
        color = { r = 255, g = 60, b = 60, a = 120 },
        drawDistance = 60.0,
    },
    -- Telecamere fisse da config (esempi: adatta coordinate al tuo server).
    -- direction = heading veicoli controllati (gradi, nil = entrambe le
    -- direzioni); directionTolerance = scarto ammesso in gradi.
    cameras = {
        {
            name = 'delperro_freeway_east', label = 'Del Perro Freeway Est',
            coords = vector3(-1285.0, -890.0, 12.0), zone = 'highway',
            radius = 35.0, direction = 90.0, directionTolerance = 45.0,
        },
        {
            name = 'olympic_freeway', label = 'Olympic Freeway',
            coords = vector3(760.0, -640.0, 28.0), zone = 'highway',
            radius = 35.0,
        },
        {
            name = 'vespucci_blvd', label = 'Vespucci Boulevard',
            coords = vector3(-900.0, -1050.0, 6.0), zone = 'urban',
            radius = 25.0,
        },
        {
            name = 'mirror_park_blvd', label = 'Mirror Park Boulevard',
            coords = vector3(1150.0, -450.0, 67.0), zone = 'urban',
            radius = 25.0,
        },
        {
            name = 'great_ocean_hwy', label = 'Great Ocean Highway',
            coords = vector3(-2100.0, 2400.0, 12.0), zone = 'rural',
            radius = 35.0,
        },
        {
            name = 'vinewood_blvd', label = 'Vinewood Boulevard',
            coords = vector3(320.0, 180.0, 103.0), zone = 'urban',
            radius = 25.0, speedLimit = 70, -- limite specifico camera
        },
    },
}

-- ---------------------------------------------------------------------------
-- v1.1.0: app telefono Camfy (LB-Phone / qs-smartphone / gksphone / npwd)
-- ---------------------------------------------------------------------------
-- Adapter in client/phone.lua + server/phone.lua: rileva il provider
-- (provider='auto') e registra l'app con export protetto da pcall; se nessun
-- telefono compatibile e avviato, /camfy apre il pannello NUI Camy (fallback).
--
-- Registrazione app LB-Phone (stringa/snippet di riferimento, da adattare
-- alla versione installata; Camy la esegue gia in client/phone.lua):
--   exports['lb-phone']:AddCustomApp({
--       identifier = 'camfy', name = 'Camfy',
--       description = 'Foto Camy, galleria e violazioni autovelox',
--       developer = 'Maxii-Studio', defaultApp = false,
--       size = 42000, price = 0,
--       ui = GetCurrentResourceName() .. '/html/index.html', -- UI condivisa
--   })
-- Notifica LB-Phone lato server:
--   exports['lb-phone']:SendNotification(source, {
--       app = 'camfy', title = 'Violazione autovelox', content = '...' })
Config.Phone = {
    enabled = true,
    provider = 'auto', -- 'auto'|'lb-phone'|'qs-smartphone'|'gksphone'|'npwd'|'none'
    appName = 'Camfy',
    appIdentifier = 'camfy',
    appDescription = 'Foto Camy, galleria e violazioni autovelox',
    developer = 'Maxii-Studio',
    command = 'camfy',           -- /camfy (anche Config.Commands.camfy)
    notifyViolations = true,     -- push violazione sul telefono
    -- Nomi risorsa per provider (se rinominate sul tuo server, correggi qui)
    resources = {
        ['lb-phone'] = 'lb-phone',
        ['qs-smartphone'] = 'qs-smartphone',
        ['gksphone'] = 'gksphone',
        ['npwd'] = 'npwd',
    },
    lbPhone = {
        size = 42000,            -- KB dichiarati nell'app store LB-Phone
        price = 0,
        defaultApp = false,      -- true = preinstallata per tutti
        -- ui = nil -> '<risorsa Camy>/html/index.html' (pannello condiviso)
        ui = nil,
    },
}

-- Database v1.1.0: tabelle aggiuntive create da sql/camy.sql e, se
-- autoCreateTable = true, anche dal server all'avvio.
Config.Database.tables = {
    photos = 'camy_photos',
    cameras = 'camy_cameras',
    violations = 'camy_speed_violations',
    presets = 'camy_presets',
    settings = 'camy_settings',
    auditLog = 'camy_audit_log',
    migrations = 'camy_migrations',
}
Config.Database.auditLog = true -- registra azioni admin/violazioni/preset

-- ---------------------------------------------------------------------------
-- Helper locales (condiviso client/server): _L('chiave', ...)
-- ---------------------------------------------------------------------------
Locales = Locales or {}
function _L(key, ...)
    local lang = (Config and Config.Locale) or 'it'
    local str = (Locales[lang] and Locales[lang][key])
        or (Locales['it'] and Locales['it'][key])
        or (Locales['en'] and Locales['en'][key])
        or key
    if select('#', ...) > 0 then
        local ok, formatted = pcall(string.format, str, ...)
        if ok then return formatted end
    end
    return str
end
