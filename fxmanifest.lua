fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'Camy'
author 'Maxii-Studio'
description 'Camy - modern cinematic camera system for FiveM: freecam, orbit, cinematic paths, drone, follow camera, speed cameras (autovelox) and Camfy phone app with a modern NUI.'
version '1.1.0'
repository 'https://github.com/Maxii-Studio/Camy'

ui_page 'html/index.html'

files {
    'html/index.html',
    'html/style.css',
    'html/app.js',
}

shared_scripts {
    -- Locales prima di config.lua: _L() (in config) li legge a runtime.
    'locales/it.lua',
    'locales/en.lua',
    'locales/fr.lua',
    'locales/es.lua',
    'locales/pt.lua',
    'locales/de.lua',
    'config.lua',
}

client_scripts {
    'client/main.lua',      -- espone il globale CamyClient per gli altri moduli
    'client/speedcam.lua',  -- autovelox: rilevamento, flash, blip, /camyvelox
    'client/phone.lua',     -- app Camfy: adapter telefoni + fallback NUI
}

server_scripts {
    'server/main.lua',      -- espone il globale CamyServer (DB, permessi, audit)
    'server/speedcam.lua',  -- autovelox: validazione, DB, admin, notifiche
    'server/phone.lua',     -- Camfy server: dati galleria/violazioni, push
}

-- Nessuna dipendenza obbligatoria: Camy funziona standalone.
-- Framework (ESX/QBCore) non richiesti; i permessi usano ACE nativo.
-- Admin autovelox: add_ace group.admin camy.admin allow (in server.cfg).

-- Dipendenze OPZIONALI (non dichiarate in `dependencies` per non bloccare
-- l'avvio se assenti, rilevate a runtime):
--   screenshot-basic  -> scatto foto /camyphoto e foto violazione autovelox
--   oxmysql           -> salvataggio foto/violazioni/preset su DB (consigliato)
--   mysql-async       -> fallback DB se oxmysql assente
--   ox_lib            -> notifiche toast alternative (se Config.Notify.oxLib)
--   lb-phone / qs-smartphone / gksphone / npwd -> app telefono Camfy
