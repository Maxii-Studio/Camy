--[[
    Camy - server/main.lua
    Permessi ACE, log, salvataggio foto su database (oxmysql con fallback
    mysql-async), galleria personale e admin.

    Privacy: le foto vengono salvate solo su azione esplicita del giocatore
    (tasto foto / comando /camyphoto). Nessuno scatto automatico.
    (Eccezione v1.1.0: foto violazione autovelox, vedi server/speedcam.lua.)

    v1.1.0: schema completo (cameras/violations/presets/settings/audit/
    migrations), migrazione colonne foto v1.0.0, preset CRUD sincronizzati,
    settings per giocatore, audit log. Espone il globale CamyServer per
    server/speedcam.lua e server/phone.lua.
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

-- true quando le colonne v1.1.0 di camy_photos esistono (create da noi o
-- gia presenti da sql/camy.sql). Finche' e' false si usa l'INSERT legacy.
local schemaV11 = false

local function tableName(key, fallback)
    local tables = Config.Database and Config.Database.tables
    return (tables and tables[key]) or fallback
end

-- DDL allineata a sql/camy.sql (senza viste/procedure/seed: quelli stanno
-- nel file SQL da importare; qui solo cio' che serve a runtime).
local function schemaStatements()
    local photos = tableName('photos', Config.Database.table or 'camy_photos')
    local cameras = tableName('cameras', 'camy_cameras')
    local violations = tableName('violations', 'camy_speed_violations')
    local presets = tableName('presets', 'camy_presets')
    local settings = tableName('settings', 'camy_settings')
    local audit = tableName('auditLog', 'camy_audit_log')
    local migrations = tableName('migrations', 'camy_migrations')
    return {
        ([[CREATE TABLE IF NOT EXISTS `%s` (
            `version` VARCHAR(20) NOT NULL,
            `name` VARCHAR(120) NOT NULL DEFAULT '',
            `applied_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
            PRIMARY KEY (`version`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]]):format(migrations),
        ([[CREATE TABLE IF NOT EXISTS `%s` (
            `id` INT UNSIGNED NOT NULL AUTO_INCREMENT,
            `name` VARCHAR(64) NOT NULL,
            `label` VARCHAR(120) NOT NULL DEFAULT '',
            `kind` ENUM('speedcam','cctv') NOT NULL DEFAULT 'speedcam',
            `pos_x` DOUBLE NOT NULL, `pos_y` DOUBLE NOT NULL, `pos_z` DOUBLE NOT NULL,
            `heading` FLOAT NULL DEFAULT NULL,
            `zone` VARCHAR(32) NOT NULL DEFAULT 'urban',
            `speed_limit` SMALLINT UNSIGNED NULL DEFAULT NULL,
            `radius` FLOAT NOT NULL DEFAULT 25.0,
            `tolerance_kmh` SMALLINT UNSIGNED NULL DEFAULT NULL,
            `direction` FLOAT NULL DEFAULT NULL,
            `direction_tolerance` FLOAT NOT NULL DEFAULT 45.0,
            `cooldown_seconds` INT UNSIGNED NULL DEFAULT NULL,
            `enabled` TINYINT(1) NOT NULL DEFAULT 1,
            `blip_enabled` TINYINT(1) NOT NULL DEFAULT 1,
            `created_by` VARCHAR(80) NOT NULL DEFAULT '',
            `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
            `updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
            PRIMARY KEY (`id`),
            UNIQUE KEY `uq_camy_cameras_name` (`name`),
            KEY `idx_camy_cameras_enabled_zone` (`enabled`, `zone`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]]):format(cameras),
        ([[CREATE TABLE IF NOT EXISTS `%s` (
            `id` BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
            `identifier` VARCHAR(80) NOT NULL,
            `player_name` VARCHAR(80) NOT NULL DEFAULT '',
            `image_url` VARCHAR(1024) NOT NULL,
            `coords` VARCHAR(128) NOT NULL DEFAULT '',
            `rotation` VARCHAR(128) NOT NULL DEFAULT '',
            `pos_x` DOUBLE NULL DEFAULT NULL, `pos_y` DOUBLE NULL DEFAULT NULL,
            `pos_z` DOUBLE NULL DEFAULT NULL,
            `rot_x` FLOAT NULL DEFAULT NULL, `rot_y` FLOAT NULL DEFAULT NULL,
            `rot_z` FLOAT NULL DEFAULT NULL,
            `fov` FLOAT NOT NULL DEFAULT 50,
            `mode` VARCHAR(32) NOT NULL DEFAULT 'freecam',
            `street` VARCHAR(160) NOT NULL DEFAULT '',
            `zone` VARCHAR(64) NOT NULL DEFAULT '',
            `framed_type` VARCHAR(16) NOT NULL DEFAULT '',
            `framed_model` VARCHAR(64) NOT NULL DEFAULT '',
            `source` ENUM('manual','speedcam','phone') NOT NULL DEFAULT 'manual',
            `camera_id` INT UNSIGNED NULL DEFAULT NULL,
            `is_public` TINYINT(1) NOT NULL DEFAULT 0,
            `deleted_at` TIMESTAMP NULL DEFAULT NULL,
            `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
            `updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
            PRIMARY KEY (`id`),
            KEY `idx_camy_photos_identifier_created` (`identifier`, `created_at`),
            KEY `idx_camy_photos_created` (`created_at`),
            KEY `idx_camy_photos_source` (`source`),
            CONSTRAINT `fk_camy_photos_camera` FOREIGN KEY (`camera_id`)
                REFERENCES `%s` (`id`) ON DELETE SET NULL ON UPDATE CASCADE
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]]):format(photos, cameras),
        ([[CREATE TABLE IF NOT EXISTS `%s` (
            `id` BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
            `camera_id` INT UNSIGNED NULL DEFAULT NULL,
            `camera_name` VARCHAR(64) NOT NULL DEFAULT '',
            `identifier` VARCHAR(80) NOT NULL,
            `player_name` VARCHAR(80) NOT NULL DEFAULT '',
            `plate` VARCHAR(16) NOT NULL DEFAULT '',
            `vehicle_model` VARCHAR(64) NOT NULL DEFAULT '',
            `vehicle_class` TINYINT NULL DEFAULT NULL,
            `speed_kmh` DECIMAL(6,1) NOT NULL,
            `limit_kmh` SMALLINT UNSIGNED NOT NULL,
            `excess_kmh` DECIMAL(6,1) GENERATED ALWAYS AS (`speed_kmh` - `limit_kmh`) STORED,
            `tolerance_kmh` SMALLINT UNSIGNED NOT NULL DEFAULT 0,
            `zone` VARCHAR(32) NOT NULL DEFAULT '',
            `street` VARCHAR(160) NOT NULL DEFAULT '',
            `pos_x` DOUBLE NULL DEFAULT NULL, `pos_y` DOUBLE NULL DEFAULT NULL,
            `pos_z` DOUBLE NULL DEFAULT NULL,
            `heading` FLOAT NULL DEFAULT NULL,
            `photo_url` VARCHAR(1024) NULL DEFAULT NULL,
            `photo_id` BIGINT UNSIGNED NULL DEFAULT NULL,
            `fine_amount` INT UNSIGNED NOT NULL DEFAULT 0,
            `points` TINYINT UNSIGNED NOT NULL DEFAULT 0,
            `status` ENUM('pending','notified','paid','contested','dismissed')
                NOT NULL DEFAULT 'notified',
            `notified_at` TIMESTAMP NULL DEFAULT NULL,
            `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
            `updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
            PRIMARY KEY (`id`),
            KEY `idx_camy_viol_identifier_created` (`identifier`, `created_at`),
            KEY `idx_camy_viol_plate_created` (`plate`, `created_at`),
            KEY `idx_camy_viol_camera_created` (`camera_id`, `created_at`),
            KEY `idx_camy_viol_status_created` (`status`, `created_at`),
            CONSTRAINT `fk_camy_viol_camera` FOREIGN KEY (`camera_id`)
                REFERENCES `%s` (`id`) ON DELETE SET NULL ON UPDATE CASCADE,
            CONSTRAINT `fk_camy_viol_photo` FOREIGN KEY (`photo_id`)
                REFERENCES `%s` (`id`) ON DELETE SET NULL ON UPDATE CASCADE
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]]):format(violations, cameras, photos),
        ([[CREATE TABLE IF NOT EXISTS `%s` (
            `id` BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
            `identifier` VARCHAR(80) NOT NULL,
            `name` VARCHAR(64) NOT NULL,
            `pos_x` DOUBLE NOT NULL, `pos_y` DOUBLE NOT NULL, `pos_z` DOUBLE NOT NULL,
            `rot_x` FLOAT NOT NULL DEFAULT 0, `rot_y` FLOAT NOT NULL DEFAULT 0,
            `rot_z` FLOAT NOT NULL DEFAULT 0,
            `fov` FLOAT NOT NULL DEFAULT 50,
            `mode` VARCHAR(32) NOT NULL DEFAULT 'freecam',
            `is_public` TINYINT(1) NOT NULL DEFAULT 0,
            `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
            `updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
            PRIMARY KEY (`id`),
            UNIQUE KEY `uq_camy_presets_owner_name` (`identifier`, `name`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]]):format(presets),
        ([[CREATE TABLE IF NOT EXISTS `%s` (
            `id` BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
            `scope` ENUM('global','player') NOT NULL DEFAULT 'player',
            `identifier` VARCHAR(80) NOT NULL DEFAULT '',
            `setting_key` VARCHAR(96) NOT NULL,
            `setting_value` JSON NULL,
            `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
            `updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
            PRIMARY KEY (`id`),
            UNIQUE KEY `uq_camy_settings` (`scope`, `identifier`, `setting_key`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]]):format(settings),
        ([[CREATE TABLE IF NOT EXISTS `%s` (
            `id` BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
            `actor_identifier` VARCHAR(80) NOT NULL DEFAULT '',
            `actor_name` VARCHAR(80) NOT NULL DEFAULT '',
            `action` VARCHAR(64) NOT NULL,
            `target_type` VARCHAR(32) NOT NULL DEFAULT '',
            `target_id` VARCHAR(64) NOT NULL DEFAULT '',
            `details` JSON NULL,
            `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
            PRIMARY KEY (`id`),
            KEY `idx_camy_audit_actor_created` (`actor_identifier`, `created_at`),
            KEY `idx_camy_audit_action_created` (`action`, `created_at`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]]):format(audit),
    }
end

-- Colonne da aggiungere a camy_photos v1.0.0 (migrazione in-place).
local PHOTO_V11_COLUMNS = {
    { 'pos_x', 'DOUBLE NULL DEFAULT NULL' }, { 'pos_y', 'DOUBLE NULL DEFAULT NULL' },
    { 'pos_z', 'DOUBLE NULL DEFAULT NULL' }, { 'rot_x', 'FLOAT NULL DEFAULT NULL' },
    { 'rot_y', 'FLOAT NULL DEFAULT NULL' }, { 'rot_z', 'FLOAT NULL DEFAULT NULL' },
    { 'zone', "VARCHAR(64) NOT NULL DEFAULT ''" },
    { 'framed_type', "VARCHAR(16) NOT NULL DEFAULT ''" },
    { 'framed_model', "VARCHAR(64) NOT NULL DEFAULT ''" },
    { 'source', "ENUM('manual','speedcam','phone') NOT NULL DEFAULT 'manual'" },
    { 'camera_id', 'INT UNSIGNED NULL DEFAULT NULL' },
    { 'is_public', 'TINYINT(1) NOT NULL DEFAULT 0' },
    { 'deleted_at', 'TIMESTAMP NULL DEFAULT NULL' },
    { 'updated_at', 'TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP' },
}

local function ensurePhotoColumns(done)
    local photos = tableName('photos', Config.Database.table or 'camy_photos')
    dbQuery(
        'SELECT COLUMN_NAME AS col FROM information_schema.COLUMNS '
        .. 'WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ?', { photos },
        function(rows)
            local existing = {}
            for _, row in ipairs(rows) do existing[row.col] = true end
            local missing = {}
            for _, col in ipairs(PHOTO_V11_COLUMNS) do
                if not existing[col[1]] then missing[#missing + 1] = col end
            end
            if #missing == 0 then
                schemaV11 = true
                if done then done() end
                return
            end
            local remaining = #missing
            for _, col in ipairs(missing) do
                dbExecute(('ALTER TABLE `%s` ADD COLUMN `%s` %s'):format(photos, col[1], col[2]),
                    {}, function()
                        remaining = remaining - 1
                        if remaining <= 0 then
                            schemaV11 = true
                            print(('[%s] Migrazione camy_photos v1.1.0 applicata (%d colonne)')
                                :format(RESOURCE, #missing))
                            if done then done() end
                        end
                    end)
            end
        end)
end

local function ensureTables()
    if dbProvider == 'none' then return end
    if not Config.Database.autoCreateTable then
        -- Schema gestito a mano (sql/camy.sql): rileva solo le colonne v1.1.
        ensurePhotoColumns()
        return
    end
    local statements = schemaStatements()
    local index = 0
    local function nextStatement()
        index = index + 1
        if index > #statements then
            dbExecute(('INSERT IGNORE INTO `%s` (version, name) VALUES (?, ?), (?, ?)')
                :format(tableName('migrations', 'camy_migrations')),
                { '1.0.0', 'camy_photos iniziale', '1.1.0', 'autovelox/preset/settings/audit' },
                function() end)
            ensurePhotoColumns(function()
                print(('[%s] Tabelle Camy pronte (provider: %s, schema v1.1: %s)')
                    :format(RESOURCE, dbProvider, tostring(schemaV11)))
                TriggerEvent('camy:server:databaseReady', dbProvider)
            end)
            return
        end
        dbExecute(statements[index], {}, nextStatement)
    end
    nextStatement()
end

-- Compatibilita nome v1.0.0
local ensureTable = ensureTables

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

-- Audit log (camy_audit_log): mai bloccante, errori ignorati.
local function audit(src, action, targetType, targetId, details)
    if dbProvider == 'none' or Config.Database.auditLog == false then return end
    local ok, encoded = pcall(json.encode, details or {})
    dbExecute(('INSERT INTO `%s` (actor_identifier, actor_name, action, target_type, target_id, details) '
        .. 'VALUES (?, ?, ?, ?, ?, ?)'):format(tableName('auditLog', 'camy_audit_log')), {
        src and playerIdentifier(src) or '',
        src and (GetPlayerName(src) or ''):sub(1, 80) or 'console',
        tostring(action):sub(1, 64),
        tostring(targetType or ''):sub(1, 32),
        tostring(targetId or ''):sub(1, 64),
        ok and encoded or '{}',
    }, function() end)
end

-- API interna condivisa con server/speedcam.lua e server/phone.lua
-- (i file server condividono l'ambiente globale, non i local).
CamyServer = {
    resource = RESOURCE,
    dbQuery = dbQuery,
    dbExecute = dbExecute,
    tableName = tableName,
    playerIdentifier = playerIdentifier,
    hasAce = hasAce,
    canUse = canUse,
    canPhoto = canPhoto,
    isAdmin = isAdmin,
    audit = audit,
    getProvider = function() return dbProvider end,
    isSchemaV11 = function() return schemaV11 end,
}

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
        TriggerClientEvent('camy:client:photoError', src, _L('server_invalid_url'))
        return
    end
    if #imageUrl > 1024 then
        TriggerClientEvent('camy:client:photoError', src, 'URL immagine troppo lungo')
        return
    end
    if not canPhoto(src) then
        TriggerClientEvent('camy:client:photoError', src, _L('server_photo_denied', Config.Photo.acePhoto))
        return
    end
    -- Cooldown anti-spam anche lato server
    local now = os.time()
    if lastPhotoAt[src] and now - lastPhotoAt[src] < (Config.Photo.cooldownSeconds or 0) then
        TriggerClientEvent('camy:client:photoError', src, _L('server_photo_cooldown'))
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
                _L('server_photo_limit', Config.Photo.maxPhotosPerPlayer or 100))
            return
        end
        local framed = type(metadata.framed) == 'table' and metadata.framed or {}
        local coords = type(metadata.coords) == 'table' and metadata.coords or {}
        local rotation = type(metadata.rotation) == 'table' and metadata.rotation or {}
        local sql, params
        if schemaV11 then
            sql = ([[
                INSERT INTO `%s`
                    (identifier, player_name, image_url, coords, rotation,
                     pos_x, pos_y, pos_z, rot_x, rot_y, rot_z,
                     fov, mode, street, zone, framed_type, framed_model, source)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ]]):format(Config.Database.table)
            params = {
                identifier, playerName:sub(1, 80), imageUrl,
                vecToString(metadata.coords), vecToString(metadata.rotation),
                tonumber(coords.x), tonumber(coords.y), tonumber(coords.z),
                tonumber(rotation.x), tonumber(rotation.y), tonumber(rotation.z),
                tonumber(metadata.fov) or 50.0,
                tostring(metadata.mode or 'freecam'):sub(1, 32),
                tostring(metadata.street or ''):sub(1, 160),
                tostring(metadata.zone or ''):sub(1, 64),
                tostring(framed.type or ''):sub(1, 16),
                tostring(framed.model or ''):sub(1, 64),
                metadata.source == 'phone' and 'phone' or 'manual',
            }
        else
            sql = ([[
                INSERT INTO `%s`
                    (identifier, player_name, image_url, coords, rotation, fov, mode, street)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            ]]):format(Config.Database.table)
            params = {
                identifier, playerName:sub(1, 80), imageUrl,
                vecToString(metadata.coords), vecToString(metadata.rotation),
                tonumber(metadata.fov) or 50.0,
                tostring(metadata.mode or 'freecam'):sub(1, 32),
                tostring(metadata.street or ''):sub(1, 160),
            }
        end
        dbExecute(sql, params, function(affected)
            if affected and affected > 0 then
                if Config.Server.logUsage then
                    print(('[%s] Foto salvata: %s @ %s (%s)'):format(
                        RESOURCE, playerName, tostring(metadata.street or '?'), imageUrl))
                end
                TriggerClientEvent('camy:client:photoSaved', src, { image_url = imageUrl, stored = true })
            else
                TriggerClientEvent('camy:client:photoError', src, _L('server_db_failed'))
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
        TriggerClientEvent('camy:client:photoError', src, _L('server_gallery_no_db'))
        TriggerClientEvent('camy:client:galleryData', src, {}, false)
        return
    end
    local admin = isAdmin(src)
    local notDeleted = schemaV11 and 'deleted_at IS NULL' or '1 = 1'
    local sql, params
    if admin then
        sql = ('SELECT id, identifier, player_name, image_url, coords, rotation, fov, mode, street, created_at FROM `%s` WHERE %s ORDER BY id DESC LIMIT 200')
            :format(Config.Database.table, notDeleted)
        params = {}
    else
        sql = ('SELECT id, identifier, player_name, image_url, coords, rotation, fov, mode, street, created_at FROM `%s` WHERE identifier = ? AND %s ORDER BY id DESC LIMIT 200')
            :format(Config.Database.table, notDeleted)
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
    local verb = schemaV11 and 'UPDATE `%s` SET deleted_at = NOW() WHERE id = ?'
        or 'DELETE FROM `%s` WHERE id = ?'
    local sql, params
    if isAdmin(src) then
        sql = verb:format(Config.Database.table)
        params = { id }
    else
        -- Ognuno elimina solo le proprie foto.
        sql = (verb .. ' AND identifier = ?'):format(Config.Database.table)
        params = { id, playerIdentifier(src) }
    end
    dbExecute(sql, params, function(affected)
        if affected and affected > 0 then
            audit(src, 'photo.delete', 'photo', id, { soft = schemaV11 })
            TriggerClientEvent('camy:client:galleryDeleted', src, id)
        else
            TriggerClientEvent('camy:client:photoError', src, 'foto non eliminata (non tua o inesistente)')
        end
    end)
end)

AddEventHandler('playerDropped', function()
    lastPhotoAt[source] = nil
end)


-- ---------------------------------------------------------------------------
-- Preset sincronizzati su DB (camy_presets) - v1.1.0
-- Il KVP client resta la copia offline; qui la copia condivisa tra PC.
-- ---------------------------------------------------------------------------
local function validPresetName(name)
    if type(name) ~= 'string' then return nil end
    name = name:gsub('^%s+', ''):gsub('%s+$', '')
    local maxLen = (Config.Presets and Config.Presets.maxNameLength) or 40
    if name == '' or #name > maxLen then return nil end
    return name
end

local function sendPresets(src)
    if dbProvider == 'none' then
        TriggerClientEvent('camy:client:presetData', src, {})
        return
    end
    dbQuery(('SELECT name, pos_x, pos_y, pos_z, rot_x, rot_y, rot_z, fov, mode '
        .. 'FROM `%s` WHERE identifier = ? ORDER BY name ASC LIMIT ?')
        :format(tableName('presets', 'camy_presets')),
        { playerIdentifier(src), Config.Presets.maxSaved or 32 },
        function(rows)
            local out = {}
            for _, row in ipairs(rows) do
                out[#out + 1] = {
                    name = row.name,
                    coords = { x = tonumber(row.pos_x), y = tonumber(row.pos_y), z = tonumber(row.pos_z) },
                    rotation = { x = tonumber(row.rot_x), y = tonumber(row.rot_y), z = tonumber(row.rot_z) },
                    fov = tonumber(row.fov),
                    mode = row.mode,
                }
            end
            TriggerClientEvent('camy:client:presetData', src, out)
        end)
end
CamyServer.sendPresets = sendPresets

RegisterNetEvent('camy:server:getPresets', function()
    sendPresets(source)
end)

-- action: 'save' | 'rename' | 'delete' (dal CRUD client)
RegisterNetEvent('camy:server:presetSync', function(action, name, payload, newName)
    local src = source
    if dbProvider == 'none' then return end
    name = validPresetName(name)
    if not name then return end
    local identifier = playerIdentifier(src)
    local presetsTable = tableName('presets', 'camy_presets')
    if action == 'delete' then
        dbExecute(('DELETE FROM `%s` WHERE identifier = ? AND name = ?'):format(presetsTable),
            { identifier, name }, function()
                audit(src, 'preset.delete', 'preset', name, {})
            end)
    elseif action == 'save' or action == 'rename' then
        local targetName = name
        if action == 'rename' then
            targetName = validPresetName(newName)
            if not targetName then return end
        end
        payload = type(payload) == 'table' and payload or {}
        local coords = type(payload.coords) == 'table' and payload.coords or {}
        local rotation = type(payload.rotation) == 'table' and payload.rotation or {}
        if not (tonumber(coords.x) and tonumber(coords.y) and tonumber(coords.z)) then return end
        local function upsert()
            dbExecute(([[INSERT INTO `%s`
                    (identifier, name, pos_x, pos_y, pos_z, rot_x, rot_y, rot_z, fov, mode)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON DUPLICATE KEY UPDATE
                    pos_x = VALUES(pos_x), pos_y = VALUES(pos_y), pos_z = VALUES(pos_z),
                    rot_x = VALUES(rot_x), rot_y = VALUES(rot_y), rot_z = VALUES(rot_z),
                    fov = VALUES(fov), mode = VALUES(mode)]]):format(presetsTable), {
                identifier, targetName,
                tonumber(coords.x), tonumber(coords.y), tonumber(coords.z),
                tonumber(rotation.x) or 0.0, tonumber(rotation.y) or 0.0,
                tonumber(rotation.z) or 0.0,
                tonumber(payload.fov) or Config.Optics.defaultFov,
                tostring(payload.mode or 'freecam'):sub(1, 32),
            }, function()
                audit(src, 'preset.' .. action, 'preset', targetName, { from = name })
            end)
        end
        if action == 'rename' and targetName ~= name then
            dbExecute(('DELETE FROM `%s` WHERE identifier = ? AND name = ?'):format(presetsTable),
                { identifier, name }, function() upsert() end)
        else
            -- Limite preset per giocatore anche lato server
            dbQuery(('SELECT COUNT(*) AS total FROM `%s` WHERE identifier = ?'):format(presetsTable),
                { identifier }, function(rows)
                    local total = rows[1] and tonumber(rows[1].total) or 0
                    if total < (Config.Presets.maxSaved or 32) then
                        upsert()
                    else
                        -- Se esiste gia' (update) l'upsert non aumenta il totale:
                        -- verifica esistenza prima di rifiutare.
                        dbQuery(('SELECT id FROM `%s` WHERE identifier = ? AND name = ? LIMIT 1')
                            :format(presetsTable), { identifier, targetName },
                            function(found)
                                if found[1] then upsert() end
                            end)
                    end
                end)
        end
    end
end)

-- ---------------------------------------------------------------------------
-- Settings per giocatore (camy_settings) - v1.1.0
-- ---------------------------------------------------------------------------
RegisterNetEvent('camy:server:getSettings', function()
    local src = source
    if dbProvider == 'none' then
        TriggerClientEvent('camy:client:settingsData', src, {})
        return
    end
    dbQuery(('SELECT setting_key, setting_value FROM `%s` '
        .. 'WHERE (scope = ? AND identifier = ?) OR (scope = ? AND identifier = ?)')
        :format(tableName('settings', 'camy_settings')),
        { 'global', '', 'player', playerIdentifier(src) },
        function(rows)
            local out = {}
            for _, row in ipairs(rows) do
                local ok, decoded = pcall(json.decode, row.setting_value or 'null')
                out[row.setting_key] = ok and decoded or row.setting_value
            end
            TriggerClientEvent('camy:client:settingsData', src, out)
        end)
end)

RegisterNetEvent('camy:server:saveSetting', function(key, value)
    local src = source
    if dbProvider == 'none' or type(key) ~= 'string' or #key > 96 then return end
    local ok, encoded = pcall(json.encode, value)
    if not ok then return end
    dbExecute(([[INSERT INTO `%s` (scope, identifier, setting_key, setting_value)
            VALUES ('player', ?, ?, ?)
            ON DUPLICATE KEY UPDATE setting_value = VALUES(setting_value)]])
        :format(tableName('settings', 'camy_settings')),
        { playerIdentifier(src), key, encoded }, function() end)
end)

-- Exports server --------------------------------------------------------------
exports('GetDatabaseProvider', function() return dbProvider end)
exports('CanUse', function(src) return canUse(src) end)
exports('IsAdmin', function(src) return isAdmin(src) end)
exports('Audit', function(src, action, targetType, targetId, details)
    audit(src, action, targetType, targetId, details)
end)
