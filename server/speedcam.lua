--[[
    Camy - server/speedcam.lua (v1.1.0)
    Autovelox lato server: unisce telecamere config + DB (camy_cameras),
    le sincronizza ai client, valida le violazioni rilevate dal client
    (cooldown per targa/player, plausibilita' velocita', distanza dalla
    camera), le salva su camy_speed_violations (+ foto su camy_photos),
    calcola sanzione/punti stimati, notifica il giocatore
    (camy:client:violationNotify) e l'app telefono Camfy
    (evento interno camy:server:phoneViolation -> server/phone.lua).
    Admin: /camyvelox add|list|remove con ACE Config.Speedcam.aceAdmin.
]]

local RESOURCE = GetCurrentResourceName()
local cfg = Config.Speedcam or {}
local S = CamyServer -- API da server/main.lua

local dbCameras = {}        -- camera da DB (normalizzate)
local lastViolationAt = {}  -- 'identifier|cameraId' e 'plate|cameraId' -> os.time()
local lastGlobalAt = {}     -- identifier -> os.time()

-- ---------------------------------------------------------------------------
-- Telecamere: config + DB
-- ---------------------------------------------------------------------------
local function effectiveLimit(cam)
    if cam.speedLimit then return tonumber(cam.speedLimit) end
    local limits = cfg.zoneLimits or {}
    return tonumber(limits[cam.zone or 'urban']) or 80
end

local function configCameras()
    local out = {}
    for _, raw in ipairs(cfg.cameras or {}) do
        if raw.coords then
            local cam = {
                id = 'cfg:' .. tostring(raw.name or 'camera'),
                name = tostring(raw.name or 'camera'),
                label = raw.label or raw.name,
                coords = { x = raw.coords.x, y = raw.coords.y, z = raw.coords.z },
                zone = raw.zone or 'urban',
                speedLimit = tonumber(raw.speedLimit),
                radius = tonumber(raw.radius) or cfg.defaultRadius or 25.0,
                tolerance = tonumber(raw.tolerance),
                direction = tonumber(raw.direction),
                directionTolerance = tonumber(raw.directionTolerance) or 45.0,
                cooldownSeconds = tonumber(raw.cooldownSeconds),
                enabled = raw.enabled ~= false,
                blipEnabled = raw.blipEnabled ~= false,
                source = 'config',
            }
            cam.limit = effectiveLimit(cam)
            out[#out + 1] = cam
        end
    end
    return out
end

local function allCameras()
    local out = configCameras()
    for _, cam in ipairs(dbCameras) do out[#out + 1] = cam end
    return out
end

local function findCamera(cameraId, cameraName)
    for _, cam in ipairs(allCameras()) do
        if tostring(cam.id) == tostring(cameraId) or cam.name == cameraName then
            return cam
        end
    end
    return nil
end

local function broadcastCameras(target)
    local list = allCameras()
    if target then
        TriggerClientEvent('camy:client:speedcamCameras', target, list)
    else
        TriggerClientEvent('camy:client:speedcamCameras', -1, list)
    end
    return list
end

local function loadDbCameras(done)
    if not S or S.getProvider() == 'none' then
        dbCameras = {}
        if done then done() end
        return
    end
    S.dbQuery(('SELECT id, name, label, pos_x, pos_y, pos_z, zone, speed_limit, '
        .. 'radius, tolerance_kmh, direction, direction_tolerance, cooldown_seconds, '
        .. 'enabled, blip_enabled FROM `%s` WHERE kind = ? ORDER BY id ASC')
        :format(S.tableName('cameras', 'camy_cameras')), { 'speedcam' },
        function(rows)
            dbCameras = {}
            for _, row in ipairs(rows) do
                local cam = {
                    id = tonumber(row.id),
                    name = row.name,
                    label = row.label ~= '' and row.label or row.name,
                    coords = {
                        x = tonumber(row.pos_x), y = tonumber(row.pos_y),
                        z = tonumber(row.pos_z),
                    },
                    zone = row.zone or 'urban',
                    speedLimit = tonumber(row.speed_limit),
                    radius = tonumber(row.radius) or cfg.defaultRadius or 25.0,
                    tolerance = tonumber(row.tolerance_kmh),
                    direction = tonumber(row.direction),
                    directionTolerance = tonumber(row.direction_tolerance) or 45.0,
                    cooldownSeconds = tonumber(row.cooldown_seconds),
                    enabled = tonumber(row.enabled) ~= 0,
                    blipEnabled = tonumber(row.blip_enabled) ~= 0,
                    source = 'database',
                }
                cam.limit = effectiveLimit(cam)
                dbCameras[#dbCameras + 1] = cam
            end
            if done then done() end
        end)
end

CreateThread(function()
    Wait(1200) -- lascia rilevare il DB a server/main.lua
    loadDbCameras(function()
        print(('[%s] Autovelox: %d camera (%d config + %d DB), zone urban=%d highway=%d')
            :format(RESOURCE, #allCameras(), #configCameras(), #dbCameras,
                (cfg.zoneLimits or {}).urban or 80, (cfg.zoneLimits or {}).highway or 120))
        broadcastCameras()
    end)
end)

AddEventHandler('camy:server:databaseReady', function()
    loadDbCameras(function() broadcastCameras() end)
end)

RegisterNetEvent('camy:server:requestSpeedcameras', function()
    broadcastCameras(source)
end)

AddEventHandler('playerJoining', function()
    local src = source
    CreateThread(function()
        Wait(3000)
        if GetPlayerName(src) then broadcastCameras(src) end
    end)
end)

-- ---------------------------------------------------------------------------
-- Sanzione stimata (RP): base + per km/h, punti a scaglioni
-- ---------------------------------------------------------------------------
local function estimateFine(excessKmh)
    local fine = cfg.fine or {}
    local amount = (fine.base or 150) + math.floor(excessKmh) * (fine.perKmhOver or 12)
    if fine.max and amount > fine.max then amount = fine.max end
    local points = 0
    for _, tier in ipairs(fine.pointsTiers or {}) do
        if excessKmh >= (tier.over or 0) and (tier.points or 0) > points then
            points = tier.points
        end
    end
    return amount, points
end

-- ---------------------------------------------------------------------------
-- Violazione rilevata dal client: validazione + salvataggio + notifica
-- ---------------------------------------------------------------------------
RegisterNetEvent('camy:server:speedViolation', function(data)
    local src = source
    if not cfg.enabled or type(data) ~= 'table' then return end

    local speedKmh = tonumber(data.speedKmh) or 0
    local cam = findCamera(data.cameraId, data.cameraName)
    -- Limite autorevole: quello della camera nota, non quello del client.
    local limitKmh = cam and cam.limit or tonumber(data.limitKmh) or 80
    local tolerance = (cam and cam.tolerance) or cfg.toleranceKmh or 5

    -- Validazioni anti-spam / anti-cheat di base
    if speedKmh <= limitKmh + tolerance then return end
    if speedKmh > (cfg.maxPlausibleKmh or 400) then
        print(('[%s] Violazione scartata: velocita implausibile %.0f km/h da %s')
            :format(RESOURCE, speedKmh, GetPlayerName(src) or src))
        return
    end
    local coords = type(data.coords) == 'table' and data.coords or {}
    if cam and tonumber(coords.x) then
        local dx = coords.x - cam.coords.x
        local dy = coords.y - cam.coords.y
        local dz = (coords.z or 0) - cam.coords.z
        local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
        if dist > cam.radius * 2.5 + 60.0 then
            print(('[%s] Violazione scartata: %s troppo lontano dalla camera %s (%.0fm)')
                :format(RESOURCE, GetPlayerName(src) or src, cam.name, dist))
            return
        end
    end

    local identifier = S.playerIdentifier(src)
    local plate = tostring(data.plate or ''):gsub('^%s+', ''):gsub('%s+$', ''):sub(1, 16)
    local cameraKey = cam and tostring(cam.id) or tostring(data.cameraName or '?')
    local cooldown = (cam and cam.cooldownSeconds) or cfg.defaultCooldownSeconds or 60
    local now = os.time()
    if lastGlobalAt[identifier] and now - lastGlobalAt[identifier]
        < (cfg.globalCooldownSeconds or 10) then return end
    if lastViolationAt[identifier .. '|' .. cameraKey]
        and now - lastViolationAt[identifier .. '|' .. cameraKey] < cooldown then return end
    if plate ~= '' and lastViolationAt['plate:' .. plate .. '|' .. cameraKey]
        and now - lastViolationAt['plate:' .. plate .. '|' .. cameraKey] < cooldown then return end
    lastGlobalAt[identifier] = now
    lastViolationAt[identifier .. '|' .. cameraKey] = now
    if plate ~= '' then lastViolationAt['plate:' .. plate .. '|' .. cameraKey] = now end

    local excess = speedKmh - limitKmh
    local fineAmount, points = estimateFine(excess)
    local photoUrl = type(data.photoUrl) == 'string'
        and data.photoUrl:match('^https?://') and data.photoUrl:sub(1, 1024) or nil
    local violation = {
        cameraId = cam and cam.id or data.cameraId,
        cameraName = cam and cam.name or tostring(data.cameraName or ''),
        cameraLabel = cam and cam.label or tostring(data.cameraLabel or ''),
        identifier = identifier,
        playerName = GetPlayerName(src) or '',
        plate = plate,
        vehicleModel = tostring(data.vehicleModel or ''):sub(1, 64),
        vehicleClass = tonumber(data.vehicleClass),
        speedKmh = math.floor(speedKmh * 10 + 0.5) / 10,
        limitKmh = limitKmh,
        excessKmh = math.floor(excess * 10 + 0.5) / 10,
        toleranceKmh = tolerance,
        zone = cam and cam.zone or tostring(data.zone or 'urban'),
        street = tostring(data.street or ''):sub(1, 160),
        coords = {
            x = tonumber(coords.x), y = tonumber(coords.y), z = tonumber(coords.z),
        },
        heading = tonumber(data.heading),
        photoUrl = photoUrl,
        fineAmount = fineAmount,
        points = points,
        status = 'notified',
    }

    local function notifyPlayer(violationId)
        violation.id = violationId
        TriggerClientEvent('camy:client:violationNotify', src, violation)
        if cfg.notifyPhone ~= false then
            -- server/phone.lua ascolta e pusha sull'app Camfy
            TriggerEvent('camy:server:phoneViolation', src, violation)
        end
        -- Hook per sistemi multe esterni (billing, ecc.)
        TriggerEvent('camy:server:violationSaved', src, violation)
        if Config.Server.logUsage then
            print(('[%s] Autovelox %s: %s targa %s a %.0f km/h (limite %d) multa stimata %d$')
                :format(RESOURCE, violation.cameraName, violation.playerName,
                    plate ~= '' and plate or '?', speedKmh, limitKmh, fineAmount))
        end
    end

    if S.getProvider() == 'none' then
        -- Senza DB: notifica comunque, violazione solo in log/audit assente.
        notifyPlayer(nil)
        return
    end

    local dbCameraId = cam and type(cam.id) == 'number' and cam.id or nil
    local function insertViolation(photoId)
        S.dbExecute(([[INSERT INTO `%s`
                (camera_id, camera_name, identifier, player_name, plate,
                 vehicle_model, vehicle_class, speed_kmh, limit_kmh,
                 tolerance_kmh, zone, street, pos_x, pos_y, pos_z, heading,
                 photo_url, photo_id, fine_amount, points, status, notified_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'notified', NOW())]])
            :format(S.tableName('violations', 'camy_speed_violations')), {
            dbCameraId, violation.cameraName:sub(1, 64), identifier,
            violation.playerName:sub(1, 80), plate, violation.vehicleModel,
            violation.vehicleClass, violation.speedKmh, limitKmh, tolerance,
            violation.zone:sub(1, 32), violation.street,
            violation.coords.x, violation.coords.y, violation.coords.z,
            violation.heading, photoUrl, photoId, fineAmount, points,
        }, function(affected)
            -- affected puo' essere il numero di righe o l'insertId a seconda
            -- del provider: la notifica non dipende da questo valore.
            S.audit(src, 'violation.create', 'speed_violation', violation.cameraName, {
                plate = plate, speedKmh = violation.speedKmh,
                limitKmh = limitKmh, fineAmount = fineAmount,
            })
            notifyPlayer(affected)
        end)
    end

    if photoUrl and S.isSchemaV11() then
        -- Foto violazione anche in galleria (source='speedcam')
        S.dbExecute(([[INSERT INTO `%s`
                (identifier, player_name, image_url, coords, rotation,
                 pos_x, pos_y, pos_z, fov, mode, street, zone,
                 framed_type, framed_model, source, camera_id)
            VALUES (?, ?, ?, ?, '', ?, ?, ?, 50, 'speedcam', ?, ?, 'vehicle', ?, 'speedcam', ?)]])
            :format(S.tableName('photos', 'camy_photos')), {
            identifier, violation.playerName:sub(1, 80), photoUrl,
            ('%.2f,%.2f,%.2f'):format(violation.coords.x or 0.0,
                violation.coords.y or 0.0, violation.coords.z or 0.0),
            violation.coords.x, violation.coords.y, violation.coords.z,
            violation.street, violation.zone:sub(1, 64),
            violation.vehicleModel, dbCameraId,
        }, function()
            -- Recupera l'id foto appena inserita (best effort per la FK)
            S.dbQuery(('SELECT id FROM `%s` WHERE identifier = ? AND image_url = ? '
                .. 'ORDER BY id DESC LIMIT 1'):format(S.tableName('photos', 'camy_photos')),
                { identifier, photoUrl }, function(rows)
                    insertViolation(rows[1] and tonumber(rows[1].id) or nil)
                end)
        end)
    else
        insertViolation(nil)
    end
end)

-- Storico violazioni (telefono Camfy / galleria): proprie, o tutte se admin
RegisterNetEvent('camy:server:getViolations', function(limit)
    local src = source
    limit = math.min(tonumber(limit) or 50, 200)
    if S.getProvider() == 'none' then
        TriggerClientEvent('camy:client:violationsData', src, {})
        return
    end
    local admin = S.isAdmin(src)
    local sql = ('SELECT id, camera_name, player_name, plate, vehicle_model, '
        .. 'speed_kmh, limit_kmh, excess_kmh, zone, street, photo_url, '
        .. 'fine_amount, points, status, created_at FROM `%s` %s '
        .. 'ORDER BY id DESC LIMIT ?'):format(
        S.tableName('violations', 'camy_speed_violations'),
        admin and '' or 'WHERE identifier = ?')
    local params = admin and { limit } or { S.playerIdentifier(src), limit }
    S.dbQuery(sql, params, function(rows)
        local out = {}
        for _, row in ipairs(rows) do
            out[#out + 1] = {
                id = tonumber(row.id),
                cameraName = row.camera_name,
                playerName = row.player_name,
                plate = row.plate,
                vehicleModel = row.vehicle_model,
                speedKmh = tonumber(row.speed_kmh),
                limitKmh = tonumber(row.limit_kmh),
                excessKmh = tonumber(row.excess_kmh),
                zone = row.zone,
                street = row.street,
                photoUrl = row.photo_url,
                fineAmount = tonumber(row.fine_amount),
                points = tonumber(row.points),
                status = row.status,
                createdAt = tostring(row.created_at),
            }
        end
        TriggerClientEvent('camy:client:violationsData', src, out)
    end)
end)

-- ---------------------------------------------------------------------------
-- Admin /camyvelox add|list|remove (ACE camy.admin)
-- ---------------------------------------------------------------------------
local function slugify(name)
    name = tostring(name or ''):lower():gsub('[^%w]+', '_'):gsub('^_+', ''):gsub('_+$', '')
    if name == '' then name = 'velox_' .. os.time() end
    return name:sub(1, 64)
end

RegisterNetEvent('camy:server:speedcamAdmin', function(action, payload)
    local src = source
    payload = type(payload) == 'table' and payload or {}
    local ace = cfg.aceAdmin or Config.Photo.aceAdmin or 'camy.admin'
    if not S.hasAce(src, ace) then
        TriggerClientEvent('camy:client:speedcamAdminResult', src, false,
            'speedcam_no_permission', ace)
        return
    end

    if action == 'list' then
        TriggerClientEvent('camy:client:speedcamList', src, allCameras())
        return
    end

    if action == 'add' then
        local coords = type(payload.coords) == 'table' and payload.coords or {}
        if not (tonumber(coords.x) and tonumber(coords.y) and tonumber(coords.z)) then
            TriggerClientEvent('camy:client:speedcamAdminResult', src, false,
                'speedcam_invalid_args')
            return
        end
        local limit = tonumber(payload.speedLimit)
        local zone = 'urban'
        if limit and limit > 100 then zone = 'highway'
        elseif limit and limit <= 50 then zone = 'residential' end
        local name = slugify(payload.name)
        local radius = tonumber(payload.radius) or cfg.defaultRadius or 25.0
        local effective = limit or effectiveLimit({ zone = zone })

        local function done()
            loadDbCameras(function()
                broadcastCameras()
                TriggerClientEvent('camy:client:speedcamAdminResult', src, true,
                    'speedcam_camera_added', name, math.floor(effective), radius)
            end)
        end

        if S.getProvider() == 'none' then
            -- Senza DB: camera solo in memoria fino al riavvio risorsa
            dbCameras[#dbCameras + 1] = {
                id = 'mem:' .. name, name = name, label = name,
                coords = { x = coords.x, y = coords.y, z = coords.z },
                zone = zone, speedLimit = limit, radius = radius,
                direction = tonumber(payload.heading),
                directionTolerance = 45.0, enabled = true,
                blipEnabled = true, source = 'memory', limit = effective,
            }
            broadcastCameras()
            TriggerClientEvent('camy:client:speedcamAdminResult', src, true,
                'speedcam_camera_added', name, math.floor(effective), radius)
            return
        end

        S.dbExecute(([[INSERT INTO `%s`
                (name, label, kind, pos_x, pos_y, pos_z, heading, zone,
                 speed_limit, radius, direction, created_by)
            VALUES (?, ?, 'speedcam', ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON DUPLICATE KEY UPDATE
                pos_x = VALUES(pos_x), pos_y = VALUES(pos_y), pos_z = VALUES(pos_z),
                heading = VALUES(heading), zone = VALUES(zone),
                speed_limit = VALUES(speed_limit), radius = VALUES(radius),
                direction = VALUES(direction), enabled = 1]])
            :format(S.tableName('cameras', 'camy_cameras')), {
            name, name, coords.x, coords.y, coords.z,
            tonumber(payload.heading), zone, limit, radius,
            tonumber(payload.heading), S.playerIdentifier(src),
        }, function()
            S.audit(src, 'speedcam.add', 'camera', name, {
                limit = effective, radius = radius, zone = zone,
            })
            done()
        end)
        return
    end

    if action == 'remove' then
        local target = tostring(payload.target or '')
        local cam = findCamera(tonumber(target) or target, target)
        if not cam then
            TriggerClientEvent('camy:client:speedcamAdminResult', src, false,
                'speedcam_camera_not_found', target)
            return
        end
        if cam.source == 'config' then
            -- Le camera da config si rimuovono da config.lua, non in gioco.
            TriggerClientEvent('camy:client:speedcamAdminResult', src, false,
                'speedcam_camera_not_found', target .. ' (config.lua)')
            return
        end
        local function removed()
            loadDbCameras(function()
                broadcastCameras()
                TriggerClientEvent('camy:client:speedcamAdminResult', src, true,
                    'speedcam_camera_removed', cam.name)
            end)
        end
        if S.getProvider() == 'none' or cam.source == 'memory' then
            for i, c in ipairs(dbCameras) do
                if c.name == cam.name then table.remove(dbCameras, i) break end
            end
            broadcastCameras()
            TriggerClientEvent('camy:client:speedcamAdminResult', src, true,
                'speedcam_camera_removed', cam.name)
            return
        end
        S.dbExecute(('DELETE FROM `%s` WHERE id = ? OR name = ?')
            :format(S.tableName('cameras', 'camy_cameras')),
            { type(cam.id) == 'number' and cam.id or 0, cam.name }, function()
                S.audit(src, 'speedcam.remove', 'camera', cam.name, {})
                removed()
            end)
        return
    end

    TriggerClientEvent('camy:client:speedcamAdminResult', src, false,
        'speedcam_invalid_args')
end)

AddEventHandler('playerDropped', function()
    local identifier = S.playerIdentifier(source)
    lastGlobalAt[identifier] = nil
end)

-- Exports -------------------------------------------------------------------
exports('GetSpeedCameras', function() return allCameras() end)
exports('ReloadSpeedCameras', function()
    loadDbCameras(function() broadcastCameras() end)
end)
