fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'Camy'
author 'Maxii-Studio'
description 'Camy - modern cinematic camera system for FiveM: freecam, orbit, cinematic paths, drone and follow camera with a modern NUI.'
version '1.0.0'
repository 'https://github.com/Maxii-Studio/Camy'

ui_page 'html/index.html'

files {
    'html/index.html',
    'html/style.css',
    'html/app.js',
}

shared_scripts {
    'config.lua',
}

client_scripts {
    'client/main.lua',
}

server_scripts {
    'server/main.lua',
}

-- Nessuna dipendenza obbligatoria: Camy funziona standalone.
-- Framework (ESX/QBCore) non richiesti; i permessi usano ACE nativo.

-- Dipendenze OPZIONALI (non dichiarate in `dependencies` per non bloccare
-- l'avvio se assenti, rilevate a runtime):
--   screenshot-basic  -> scatto foto /camyphoto
--   oxmysql           -> salvataggio foto su DB (consigliato)
--   mysql-async       -> fallback DB se oxmysql assente
