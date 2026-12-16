--[[
    Camy - server/main.lua
    Permessi ACE, log, salvataggio foto su database (oxmysql con fallback
    mysql-async), galleria personale e admin.

    Privacy: le foto vengono salvate solo su azione esplicita del giocatore
    (tasto foto / comando /camyphoto). Nessuno scatto automatico.
]]

local RESOURCE = GetCurrentResourceName()

-- ---------------------------------------------------------------------------
-- Database: provider opzionale oxmysql -> mysql-async -> nessuno
-- ---------------------------------------------------------------------------
local dbProvider = 'none'

local function detectDatabase()
    if not Config.Database.enabled or Config.Database.provider == 'none' then
        dbProvider = 'none'
        return dbProvider
    end
    local wanted = Config.Database.provider
    if (wanted == 'auto' or wanted == 'oxmysql')
        and GetResourceState('oxmysql') == 'started' then
        dbProvider = 'oxmysql'
    elseif (wanted == 'auto' or wanted == 'mysql-async')
        and GetResourceState('mysql-async') == 'started' then
        dbProvider = 'mysql-async'
    else
        dbProvider = 'none'
    end
    return dbProvider
end

-- Query unificata: cb(rows) con rows tabella (vuota in caso di errore).
local function dbQuery(sql, params, cb)
    cb = cb or function() end
    if dbProvider == 'oxmysql' then
        exports.oxmysql:query(sql, params or {}, function(rows)
            cb(rows or {})
        end)
    elseif dbProvider == 'mysql-async' then
        exports['mysql-async']:mysql_fetch_all(sql, params or {}, function(rows)
            cb(rows or {})
        end)
    else
        cb({})
    end
end

local function dbExecute(sql, params, cb)
    cb = cb or function() end
    if dbProvider == 'oxmysql' then
        exports.oxmysql:execute(sql, params or {}, function(affected)
            cb(affected or 0)
        end)
    elseif dbProvider == 'mysql-async' then
        exports['mysql-async']:mysql_execute(sql, params or {}, function(affected)
            cb(affected or 0)
        end)
    else
        cb(0)
    end
end

local function ensureTable()
    if dbProvider == 'none' or not Config.Database.autoCreateTable then return end
    local sql = ([[
        CREATE TABLE IF NOT EXISTS `%s` (
            `id` INT UNSIGNED NOT NULL AUTO_INCREMENT,
            `identifier` VARCHAR(80) NOT NULL,
            `player_name` VARCHAR(80) NOT NULL DEFAULT '',
            `image_url` VARCHAR(1024) NOT NULL,
            `coords` VARCHAR(128) NOT NULL DEFAULT '',
            `rotation` VARCHAR(128) NOT NULL DEFAULT '',
            `fov` FLOAT NOT NULL DEFAULT 50,
            `mode` VARCHAR(32) NOT NULL DEFAULT 'freecam',
            `street` VARCHAR(160) NOT NULL DEFAULT '',
            `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
            PRIMARY KEY (`id`),
            KEY `idx_identifier` (`identifier`),
            KEY `idx_created_at` (`created_at`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
    ]]):format(Config.Database.table)
    dbExecute(sql, {}, function()
        print(('[%s] Tabella %s pronta (provider: %s)'):format(RESOURCE, Config.Database.table, dbProvider))
    end)
end

-- ---------------------------------------------------------------------------
-- Identificatori e permessi
-- ---------------------------------------------------------------------------
local function playerIdentifier(src)
    for _, id in ipairs(GetPlayerIdentifiers(src)) do
        if id:sub(1, 8) == 'license:' then return id end
    end
    local ids = GetPlayerIdentifiers(src)
    return ids[1] or ('unknown:' .. tostring(src))
end

local function hasAce(src, permission)
    if not permission or permission == '' then return true end
    return IsPlayerAceAllowed(src, permission)
end

local function canUse(src)
    if not Config.RequireAce then return true end
    return hasAce(src, Config.AcePermission)
end

local function canPhoto(src)
    if not Config.RequireAce then return true end
    return hasAce(src, Config.Photo.acePhoto) or hasAce(src, Config.AcePermission)
end

local function isAdmin(src)
    return hasAce(src, Config.Photo.aceAdmin)
end

-- Anti-spam server-side per gli scatti
local lastPhotoAt = {}

-- ---------------------------------------------------------------------------
-- Avvio
-- ---------------------------------------------------------------------------
CreateThread(function()
    Wait(500) -- lascia avviare oxmysql/mysql-async se presenti
    detectDatabase()
    print(('[%s] Camy v%s avviato | DB: %s | ACE richiesto: %s'):format(
        RESOURCE, Config.Version, dbProvider, tostring(Config.RequireAce)))
    if Config.Photo.enabled and GetResourceState('screenshot-basic') ~= 'started' then
        print(('[%s] ATTENZIONE: screenshot-basic non avviato, /%s non funzionera finche non lo installi.')
            :format(RESOURCE, Config.Photo.command))
    end
    ensureTable()

    if Config.Server.versionCheck and Config.Server.versionUrl ~= '' then
        PerformHttpRequest(Config.Server.versionUrl, function(status, body)
            if status == 200 and body then
                local ok, data = pcall(json.decode, body)
                if ok and data and data.version and data.version ~= Config.Version then
                    print(('[%s] Nuova versione disponibile: %s (attuale %s)')
                        :format(RESOURCE, data.version, Config.Version))
                end
            end
        end, 'GET')
    end
end)

-- Se oxmysql parte dopo Camy, ri-rileva il provider.
AddEventHandler('onResourceStart', function(resourceName)
    if resourceName == 'oxmysql' or resourceName == 'mysql-async' then
        local before = dbProvider
        detectDatabase()
        if dbProvider ~= before and dbProvider ~= 'none' then
            print(('[%s] Database collegato: %s'):format(RESOURCE, dbProvider))
            ensureTable()
        end
    end
end)

-- ---------------------------------------------------------------------------
-- Permessi e log
-- ---------------------------------------------------------------------------
RegisterNetEvent('camy:server:checkPermission', function()
    local src = source
    TriggerClientEvent('camy:client:permissionResult', src, canUse(src))
end)

RegisterNetEvent('camy:server:log', function(action)
    local src = source
    if not Config.Server.logUsage then return end
    if type(action) ~= 'string' then return end
    action = action:sub(1, 40)
    print(('[%s] %s (%s) -> %s'):format(RESOURCE, GetPlayerName(src) or '?', playerIdentifier(src), action))
end)

-- ---------------------------------------------------------------------------
-- Salvataggio foto
-- ---------------------------------------------------------------------------
local function vecToString(v)
    if type(v) ~= 'table' then return '' end
    return ('%.2f,%.2f,%.2f'):format(tonumber(v.x) or 0.0, tonumber(v.y) or 0.0, tonumber(v.z) or 0.0)
end

RegisterNetEvent('camy:server:savePhoto', function(imageUrl, metadata)
    local src = source
    if type(imageUrl) ~= 'string' or not imageUrl:match('^https?://') then
        TriggerClientEvent('camy:client:photoError', src, 'URL immagine non valido')
        return
    end
    if #imageUrl > 1024 then
        TriggerClientEvent('camy:client:photoError', src, 'URL immagine troppo lungo')
        return
    end
    if not canPhoto(src) then
        TriggerClientEvent('camy:client:photoError', src, 'permesso foto negato (ACE ' .. Config.Photo.acePhoto .. ')')
        return
    end
    -- Cooldown anti-spam anche lato server
    local now = os.time()
    if lastPhotoAt[src] and now - lastPhotoAt[src] < (Config.Photo.cooldownSeconds or 0) then
        TriggerClientEvent('camy:client:photoError', src, 'cooldown scatto attivo')
        return
    end
    lastPhotoAt[src] = now

    metadata = type(metadata) == 'table' and metadata or {}
    local identifier = playerIdentifier(src)
    local playerName = GetPlayerName(src) or ''

    if dbProvider == 'none' then
        -- Senza DB la foto resta sull'host di upload; avvisiamo il giocatore.
        if Config.Server.logUsage then
            print(('[%s] Foto di %s (nessun DB): %s'):format(RESOURCE, playerName, imageUrl))
        end
        TriggerClientEvent('camy:client:photoSaved', src, { image_url = imageUrl, stored = false })
        return
    end

    local countSql = ('SELECT COUNT(*) AS total FROM `%s` WHERE identifier = ?'):format(Config.Database.table)
    dbQuery(countSql, { identifier }, function(rows)
        local total = rows[1] and tonumber(rows[1].total) or 0
        if total >= (Config.Photo.maxPhotosPerPlayer or 100) and not isAdmin(src) then
            TriggerClientEvent('camy:client:photoError', src,
                'limite foto raggiunto (' .. tostring(Config.Photo.maxPhotosPerPlayer) .. '), elimina qualche foto dalla galleria')
            return
        end
        local sql = ([[
            INSERT INTO `%s`
                (identifier, player_name, image_url, coords, rotation, fov, mode, street)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ]]):format(Config.Database.table)
        dbExecute(sql, {
            identifier,
            playerName:sub(1, 80),
            imageUrl,
            vecToString(metadata.coords),
            vecToString(metadata.rotation),
            tonumber(metadata.fov) or 50.0,
            tostring(metadata.mode or 'freecam'):sub(1, 32),
            tostring(metadata.street or ''):sub(1, 160),
        }, function(affected)
            if affected and affected > 0 then
                if Config.Server.logUsage then
                    print(('[%s] Foto salvata: %s @ %s (%s)'):format(
                        RESOURCE, playerName, tostring(metadata.street or '?'), imageUrl))
                end
                TriggerClientEvent('camy:client:photoSaved', src, { image_url = imageUrl, stored = true })
            else
                TriggerClientEvent('camy:client:photoError', src, 'salvataggio DB fallito')
            end
        end)
    end)
end)

-- ---------------------------------------------------------------------------
-- Galleria
-- ---------------------------------------------------------------------------
RegisterNetEvent('camy:server:getGallery', function()
    local src = source
    if dbProvider == 'none' then
        TriggerClientEvent('camy:client:photoError', src, 'galleria non disponibile: nessun database collegato')
        TriggerClientEvent('camy:client:galleryData', src, {}, false)
        return
    end
    local admin = isAdmin(src)
    local sql, params
    if admin then
        sql = ('SELECT id, identifier, player_name, image_url, coords, rotation, fov, mode, street, created_at FROM `%s` ORDER BY id DESC LIMIT 200')
            :format(Config.Database.table)
        params = {}
    else
        sql = ('SELECT id, identifier, player_name, image_url, coords, rotation, fov, mode, street, created_at FROM `%s` WHERE identifier = ? ORDER BY id DESC LIMIT 200')
            :format(Config.Database.table)
        params = { playerIdentifier(src) }
    end
    dbQuery(sql, params, function(rows)
        local photos = {}
        for _, row in ipairs(rows) do
            photos[#photos + 1] = {
                id = tonumber(row.id),
                playerName = row.player_name,
                imageUrl = row.image_url,
                coords = row.coords,
                rotation = row.rotation,
                fov = tonumber(row.fov),
                mode = row.mode,
                street = row.street,
                createdAt = tostring(row.created_at),
                mine = row.identifier == playerIdentifier(src),
            }
        end
        TriggerClientEvent('camy:client:galleryData', src, photos, admin)
    end)
end)

RegisterNetEvent('camy:server:deletePhoto', function(id)
    local src = source
    id = tonumber(id)
    if not id or dbProvider == 'none' then return end
    local sql, params
    if isAdmin(src) then
        sql = ('DELETE FROM `%s` WHERE id = ?'):format(Config.Database.table)
        params = { id }
    else
        -- Ognuno elimina solo le proprie foto.
        sql = ('DELETE FROM `%s` WHERE id = ? AND identifier = ?'):format(Config.Database.table)
        params = { id, playerIdentifier(src) }
    end
    dbExecute(sql, params, function(affected)
        if affected and affected > 0 then
            TriggerClientEvent('camy:client:galleryDeleted', src, id)
        else
            TriggerClientEvent('camy:client:photoError', src, 'foto non eliminata (non tua o inesistente)')
        end
    end)
end)

AddEventHandler('playerDropped', function()
    lastPhotoAt[source] = nil
end)

-- Exports server --------------------------------------------------------------
exports('GetDatabaseProvider', function() return dbProvider end)
exports('CanUse', function(src) return canUse(src) end)
