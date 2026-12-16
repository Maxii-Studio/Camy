--[[
    Camy - server/phone.lua (v1.1.0) - App telefono "Camfy" lato server
    - Push notifica violazione sul telefono del giocatore (adapter
      LB-Phone/qs-smartphone/gksphone/npwd, export protetti da pcall;
      il client riceve anche camy:client:phoneNotify per toast/UI).
    - Dati Camfy: galleria foto + violazioni + conteggi via
      camy:server:phoneGetData -> camy:client:phoneData.

    Notifica LB-Phone lato server (snippet di riferimento):
        exports['lb-phone']:SendNotification(source, {
            app = 'camfy', title = 'Violazione autovelox', content = '...' })
]]

local RESOURCE = GetCurrentResourceName()
local cfg = Config.Phone or {}
local S = CamyServer -- API da server/main.lua

local PROVIDERS = { 'lb-phone', 'qs-smartphone', 'gksphone', 'npwd' }

local function resourceFor(name)
    local resources = cfg.resources or {}
    return resources[name] or name
end

local function detectProvider()
    if cfg.enabled == false or cfg.provider == 'none' then return nil end
    if cfg.provider and cfg.provider ~= 'auto' then
        if GetResourceState(resourceFor(cfg.provider)) == 'started' then
            return cfg.provider
        end
        return nil
    end
    for _, name in ipairs(PROVIDERS) do
        if GetResourceState(resourceFor(name)) == 'started' then
            return name
        end
    end
    return nil
end

-- Push server-side verso il telefono (best effort per provider).
local function pushToPhone(src, title, message, violation)
    if cfg.enabled == false or cfg.notifyViolations == false then return false end
    local provider = detectProvider()
    local delivered = false
    if provider then
        local res = resourceFor(provider)
        local ok = pcall(function()
            if provider == 'lb-phone' then
                exports[res]:SendNotification(src, {
                    app = cfg.appIdentifier or 'camfy',
                    title = title,
                    content = message,
                })
            elseif provider == 'qs-smartphone' then
                TriggerClientEvent('qs-smartphone:client:notify', src, {
                    title = title, text = message,
                    app = cfg.appIdentifier or 'camfy',
                })
            elseif provider == 'gksphone' then
                exports[res]:SendNotification(src, {
                    title = title, message = message,
                    app = cfg.appIdentifier or 'camfy',
                })
            elseif provider == 'npwd' then
                -- npwd: la notifica di sistema e' client-side, la inoltra
                -- client/phone.lua via camy:client:phoneNotify.
                error('npwd client-side')
            end
        end)
        delivered = ok
    end
    -- Sempre anche al client Camy: toast/UI Camfy + fallback provider.
    TriggerClientEvent('camy:client:phoneNotify', src, {
        kind = 'violation',
        provider = provider,
        title = title,
        message = message,
        violation = violation,
    })
    return delivered
end

-- Violazione salvata da server/speedcam.lua -> push Camfy
AddEventHandler('camy:server:phoneViolation', function(src, violation)
    if type(violation) ~= 'table' then return end
    local message = _L('phone_violation_body',
        math.floor((tonumber(violation.speedKmh) or 0) + 0.5),
        math.floor(tonumber(violation.limitKmh) or 0))
    if violation.fineAmount and tonumber(violation.fineAmount) > 0 then
        message = message .. ' ' .. _L('speedcam_fine',
            math.floor(tonumber(violation.fineAmount)))
    end
    pushToPhone(src, _L('phone_violation_title'), message, violation)
end)

-- ---------------------------------------------------------------------------
-- Dati Camfy: foto recenti, violazioni, conteggi
-- ---------------------------------------------------------------------------
RegisterNetEvent('camy:server:phoneGetData', function()
    local src = source
    local identifier = S.playerIdentifier(src)
    local data = {
        appName = cfg.appName or 'Camfy',
        provider = detectProvider(),
        photos = {},
        violations = {},
        counts = { photos = 0, violations = 0, unpaidFines = 0 },
    }
    if S.getProvider() == 'none' then
        TriggerClientEvent('camy:client:phoneData', src, data)
        return
    end

    local pending = 2
    local function done()
        pending = pending - 1
        if pending <= 0 then
            TriggerClientEvent('camy:client:phoneData', src, data)
        end
    end

    local notDeleted = S.isSchemaV11() and 'AND deleted_at IS NULL' or ''
    S.dbQuery(('SELECT id, image_url, street, mode, created_at FROM `%s` '
        .. 'WHERE identifier = ? %s ORDER BY id DESC LIMIT 50')
        :format(S.tableName('photos', 'camy_photos'), notDeleted),
        { identifier }, function(rows)
            for _, row in ipairs(rows) do
                data.photos[#data.photos + 1] = {
                    id = tonumber(row.id),
                    imageUrl = row.image_url,
                    street = row.street,
                    mode = row.mode,
                    createdAt = tostring(row.created_at),
                }
            end
            data.counts.photos = #data.photos
            done()
        end)

    S.dbQuery(('SELECT id, camera_name, plate, vehicle_model, speed_kmh, '
        .. 'limit_kmh, excess_kmh, street, photo_url, fine_amount, points, '
        .. 'status, created_at FROM `%s` WHERE identifier = ? '
        .. 'ORDER BY id DESC LIMIT 50')
        :format(S.tableName('violations', 'camy_speed_violations')),
        { identifier }, function(rows)
            for _, row in ipairs(rows) do
                local fine = tonumber(row.fine_amount) or 0
                data.violations[#data.violations + 1] = {
                    id = tonumber(row.id),
                    cameraName = row.camera_name,
                    plate = row.plate,
                    vehicleModel = row.vehicle_model,
                    speedKmh = tonumber(row.speed_kmh),
                    limitKmh = tonumber(row.limit_kmh),
                    excessKmh = tonumber(row.excess_kmh),
                    street = row.street,
                    photoUrl = row.photo_url,
                    fineAmount = fine,
                    points = tonumber(row.points),
                    status = row.status,
                    createdAt = tostring(row.created_at),
                }
                if row.status == 'pending' or row.status == 'notified' then
                    data.counts.unpaidFines = data.counts.unpaidFines + fine
                end
            end
            data.counts.violations = #data.violations
            done()
        end)
end)

CreateThread(function()
    Wait(1500)
    print(('[%s] Camfy: provider telefono = %s'):format(
        RESOURCE, detectProvider() or 'nessuno (fallback NUI)'))
end)

-- Exports -------------------------------------------------------------------
exports('NotifyPhoneViolation', function(src, violation)
    if type(violation) ~= 'table' then return false end
    local message = _L('phone_violation_body',
        math.floor((tonumber(violation.speedKmh) or 0) + 0.5),
        math.floor(tonumber(violation.limitKmh) or 0))
    return pushToPhone(src, _L('phone_violation_title'), message, violation)
end)
exports('GetPhoneProvider', function() return detectProvider() end)
