--[[
    Camy - Configurazione
    Modifica questi valori per adattare Camy al tuo server.
    Tutti i tasti sono rimappabili dai giocatori in
    Impostazioni > Key Bindings > FiveM.
]]

Config = {}

-- Versione (usata da server/log e dal controllo aggiornamenti opzionale)
Config.Version = '1.0.0'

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
