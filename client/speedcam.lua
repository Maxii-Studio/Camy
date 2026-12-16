--[[
    Camy - client/speedcam.lua (v1.1.0)
    Autovelox integrato: telecamere fisse da config + DB (sincronizzate dal
    server), rilevamento velocita' lato client, flash + foto screenshot-basic
    opzionale, evento server per validazione/salvataggio violazione,
    notifica formale Polizia Stradale (toast NUI type='violation' con
    fallback ox_lib/feed/chat), blip/marker, comandi admin /camyvelox.

    Flusso: client rileva -> (foto) -> camy:server:speedViolation ->
    server valida (cooldown, plausibilita', distanza) e salva su DB ->
    camy:client:violationNotify -> notifica qui + push telefono Camfy.
]]

local RESOURCE = GetCurrentResourceName()
local cfg = Config.Speedcam or {}

local cameras = {}          -- lista normalizzata (config + DB dal server)
local blips = {}            -- cameraId -> blip handle
local lastTriggerAt = {}    -- 'cameraId|plate' -> GetGameTimer()
local lastGlobalTriggerAt = 0
local pendingCapture = false

-- ---------------------------------------------------------------------------
-- Normalizzazione telecamere
-- ---------------------------------------------------------------------------
local function effectiveLimit(cam)
    if cam.speedLimit then return tonumber(cam.speedLimit) end
    local limits = cfg.zoneLimits or {}
    return tonumber(limits[cam.zone or 'urban']) or 80
end

local function normalizeCamera(raw, source)
    if type(raw) ~= 'table' or type(raw.coords) ~= 'table' then return nil end
    local cam = {
        id = raw.id or ('cfg:' .. tostring(raw.name or 'camera')),
        name = tostring(raw.name or raw.id or 'camera'),
        label = raw.label or raw.name or 'Autovelox',
        coords = vector3(tonumber(raw.coords.x) or 0.0,
            tonumber(raw.coords.y) or 0.0, tonumber(raw.coords.z) or 0.0),
        zone = raw.zone or 'urban',
        speedLimit = tonumber(raw.speedLimit),
        radius = tonumber(raw.radius) or cfg.defaultRadius or 25.0,
        tolerance = tonumber(raw.tolerance),
        direction = tonumber(raw.direction),
        directionTolerance = tonumber(raw.directionTolerance) or 45.0,
        cooldownSeconds = tonumber(raw.cooldownSeconds),
        enabled = raw.enabled ~= false,
        blipEnabled = raw.blipEnabled ~= false,
        source = source,
    }
    cam.limit = effectiveLimit(cam)
    return cam
end

local function loadConfigCameras()
    local out = {}
    for _, raw in ipairs(cfg.cameras or {}) do
        local cam = normalizeCamera(raw, 'config')
        if cam then out[#out + 1] = cam end
    end
    return out
end

cameras = loadConfigCameras()

-- ---------------------------------------------------------------------------
-- Blip / marker
-- ---------------------------------------------------------------------------
local function clearBlips()
    for _, blip in pairs(blips) do
        if DoesBlipExist(blip) then RemoveBlip(blip) end
    end
    blips = {}
end

local function refreshBlips()
    clearBlips()
    if not (cfg.blips and cfg.blips.enabled) then return end
    for _, cam in ipairs(cameras) do
        if cam.enabled and cam.blipEnabled then
            local blip = AddBlipForCoord(cam.coords.x, cam.coords.y, cam.coords.z)
            SetBlipSprite(blip, cfg.blips.sprite or 184)
            SetBlipColour(blip, cfg.blips.color or 1)
            SetBlipScale(blip, cfg.blips.scale or 0.8)
            SetBlipAsShortRange(blip, cfg.blips.shortRange ~= false)
            BeginTextCommandSetBlipName('STRING')
            AddTextComponentSubstringPlayerName(
                ('%s (%d km/h)'):format(cfg.blips.label or cam.label, cam.limit))
            EndTextCommandSetBlipName(blip)
            blips[cam.id] = blip
        end
    end
end

CreateThread(function()
    refreshBlips()
    -- Marker 3D opzionali (solo vicino alle camera, per non sprecare frame)
    while true do
        local wait = 500
        if cfg.enabled and cfg.markers and cfg.markers.enabled then
            local pedCoords = GetEntityCoords(PlayerPedId())
            for _, cam in ipairs(cameras) do
                if cam.enabled and #(pedCoords - cam.coords) < (cfg.markers.drawDistance or 60.0) then
                    wait = 0
                    local c = cfg.markers.color or { r = 255, g = 60, b = 60, a = 120 }
                    local size = cfg.markers.size or 1.2
                    DrawMarker(cfg.markers.type or 1,
                        cam.coords.x, cam.coords.y, cam.coords.z - 0.9,
                        0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
                        size, size, size * 0.6,
                        c.r, c.g, c.b, c.a, false, true, 2, false, nil, nil, false)
                end
            end
        end
        Wait(wait)
    end
end)

-- Sincronizzazione dal server (camera DB + config unite lato server).
-- Se il server non risponde restano attive quelle da config locale.
RegisterNetEvent('camy:client:speedcamCameras', function(serverCameras)
    if type(serverCameras) ~= 'table' then return end
    local out = {}
    for _, raw in ipairs(serverCameras) do
        local cam = normalizeCamera(raw, raw.source or 'server')
        if cam then out[#out + 1] = cam end
    end
    if #out > 0 then
        cameras = out
        refreshBlips()
    end
end)

CreateThread(function()
    Wait(2000)
    if cfg.enabled then
        TriggerServerEvent('camy:server:requestSpeedcameras')
    end
end)

-- ---------------------------------------------------------------------------
-- Rilevamento
-- ---------------------------------------------------------------------------
local function headingDiff(a, b)
    return math.abs(((a - b + 540.0) % 360.0) - 180.0)
end

local function isExemptVehicle(vehicle, plate)
    local class = GetVehicleClass(vehicle)
    if cfg.exemptEmergencyVehicles and (class == 18 or class == 19) then
        return true
    end
    for _, exempt in ipairs(cfg.exemptVehicleClasses or {}) do
        if class == exempt then return true end
    end
    for _, prefix in ipairs(cfg.exemptPlatePrefixes or {}) do
        if plate:sub(1, #prefix):upper() == prefix:upper() then return true end
    end
    return false
end

local function sendViolation(cam, vehicle, speedKmh, plate, photoUrl)
    local coords = GetEntityCoords(vehicle)
    local street = CamyClient and CamyClient.streetNameAt(coords) or ''
    TriggerServerEvent('camy:server:speedViolation', {
        cameraId = cam.id,
        cameraName = cam.name,
        cameraLabel = cam.label,
        zone = cam.zone,
        plate = plate,
        vehicleModel = GetDisplayNameFromVehicleModel(GetEntityModel(vehicle)),
        vehicleClass = GetVehicleClass(vehicle),
        speedKmh = speedKmh,
        limitKmh = cam.limit,
        toleranceKmh = cam.tolerance or cfg.toleranceKmh or 5,
        coords = { x = coords.x, y = coords.y, z = coords.z },
        heading = GetEntityHeading(vehicle),
        street = street,
        photoUrl = photoUrl,
    })
    TriggerEvent('camy:client:violationDetected', cam, speedKmh, plate)
end

local function triggerCamera(cam, vehicle, speedKmh, plate)
    local now = GetGameTimer()
    local cooldownMs = (cam.cooldownSeconds or cfg.defaultCooldownSeconds or 60) * 1000
    lastTriggerAt[cam.id .. '|' .. plate] = now
    lastTriggerAt[cam.id .. '|player'] = now
    lastGlobalTriggerAt = now

    local photoCfg = cfg.photo or {}
    if photoCfg.enabled and CamyClient and CamyClient.captureScreenshot
        and not pendingCapture then
        pendingCapture = true
        if photoCfg.flash then
            SendNUIMessage({ action = 'flash' })
        end
        local started = CamyClient.captureScreenshot(function(photoUrl, _err)
            pendingCapture = false
            -- Con o senza foto la violazione parte comunque.
            sendViolation(cam, vehicle, speedKmh, plate, photoUrl)
        end, {
            flash = false, -- flash gia' inviato sopra, subito al rilevamento
            sound = false,
            hidePanel = false,
            delayMs = photoCfg.delayMs or 120,
        })
        if not started then
            pendingCapture = false
            sendViolation(cam, vehicle, speedKmh, plate, nil)
        end
    else
        if photoCfg.flash then
            SendNUIMessage({ action = 'flash' })
        end
        sendViolation(cam, vehicle, speedKmh, plate, nil)
    end
end

CreateThread(function()
    while true do
        local wait = 500
        if cfg.enabled and #cameras > 0 then
            local ped = PlayerPedId()
            local vehicle = GetVehiclePedIsIn(ped, false)
            if vehicle ~= 0 and DoesEntityExist(vehicle) then
                local isDriver = GetPedInVehicleSeat(vehicle, -1) == ped
                if isDriver or not cfg.onlyDriver then
                    local speedKmh = GetEntitySpeed(vehicle) * 3.6
                    local coords = GetEntityCoords(vehicle)
                    local nearest = nil
                    for _, cam in ipairs(cameras) do
                        if cam.enabled then
                            local dist = #(coords - cam.coords)
                            if not nearest or dist < nearest then nearest = dist end
                            local tolerance = cam.tolerance or cfg.toleranceKmh or 5
                            if dist <= cam.radius and speedKmh > cam.limit + tolerance then
                                local directionOk = true
                                if cam.direction then
                                    directionOk = headingDiff(
                                        GetEntityHeading(vehicle), cam.direction)
                                        <= cam.directionTolerance
                                end
                                if directionOk then
                                    local plate = (GetVehicleNumberPlateText(vehicle) or '')
                                        :gsub('^%s+', ''):gsub('%s+$', '')
                                    if not isExemptVehicle(vehicle, plate) then
                                        local now = GetGameTimer()
                                        local cooldownMs = (cam.cooldownSeconds
                                            or cfg.defaultCooldownSeconds or 60) * 1000
                                        local lastPlate = lastTriggerAt[cam.id .. '|' .. plate] or 0
                                        local lastPlayer = lastTriggerAt[cam.id .. '|player'] or 0
                                        local globalOk = now - lastGlobalTriggerAt
                                            >= (cfg.globalCooldownSeconds or 10) * 1000
                                        if globalOk and now - lastPlate >= cooldownMs
                                            and now - lastPlayer >= cooldownMs then
                                            triggerCamera(cam, vehicle, speedKmh, plate)
                                        end
                                    end
                                end
                            end
                        end
                    end
                    -- Frequenza adattiva: vicino a una camera controlla spesso
                    if nearest and nearest < 120.0 then
                        wait = 100
                    elseif nearest and nearest < 400.0 then
                        wait = 250
                    end
                end
            end
        end
        Wait(wait)
    end
end)

-- ---------------------------------------------------------------------------
-- Notifica violazione (confermata dal server)
-- ---------------------------------------------------------------------------
local function violationMessage(data)
    local speed = math.floor((tonumber(data.speedKmh) or 0) + 0.5)
    local limit = math.floor(tonumber(data.limitKmh) or 0)
    local excess = math.max(speed - limit, 0)
    local variant = cfg.messageVariant or 'main'
    if variant == 'random' then
        variant = ({ 'main', 'alt1', 'alt2' })[math.random(1, 3)]
    end
    if variant == 'alt1' then
        return _L('speedcam_violation_alt1', speed, limit, excess)
    elseif variant == 'alt2' then
        return _L('speedcam_violation_alt2', speed, limit)
    end
    return _L('speedcam_violation', speed, limit)
end

RegisterNetEvent('camy:client:violationNotify', function(data)
    if type(data) ~= 'table' then return end
    local message = violationMessage(data)
    local extras = {}
    if data.fineAmount and tonumber(data.fineAmount) > 0 then
        extras[#extras + 1] = _L('speedcam_fine', math.floor(tonumber(data.fineAmount)))
    end
    if data.points and tonumber(data.points) > 0 then
        extras[#extras + 1] = _L('speedcam_points', math.floor(tonumber(data.points)))
    end
    if #extras > 0 then
        message = message .. ' ' .. table.concat(extras, ' - ')
    end
    if Config.Notify and Config.Notify.sound then
        PlaySoundFrontend(-1, Config.Notify.soundName or 'TIMER_STOP',
            Config.Notify.soundSet or 'HUD_MINI_GAME_SOUNDSET', true)
    end
    -- Toast NUI dedicato: action='toast', type='violation' (+ fallback)
    if CamyClient and CamyClient.toast then
        CamyClient.toast('violation', _L('speedcam_title'), message,
            (Config.Notify and Config.Notify.violationDurationMs) or 12000, data)
    else
        SendNUIMessage({
            action = 'toast', type = 'violation',
            title = _L('speedcam_title'), message = message,
            duration = 12000, data = data,
        })
    end
    TriggerEvent('camy:client:violationNotified', data)
end)

-- Risposte admin /camyvelox
RegisterNetEvent('camy:client:speedcamAdminResult', function(ok, messageKey, ...)
    local text = messageKey and _L(messageKey, ...) or ''
    if CamyClient and CamyClient.toast then
        CamyClient.toast(ok and 'success' or 'error', _L('speedcam_title'), text)
    end
    TriggerEvent('chat:addMessage', {
        color = ok and { 120, 255, 140 } or { 255, 90, 90 },
        args = { 'Camy Velox', text },
    })
end)

RegisterNetEvent('camy:client:speedcamList', function(list)
    list = type(list) == 'table' and list or {}
    TriggerEvent('chat:addMessage', {
        color = { 120, 200, 255 },
        args = { 'Camy Velox', _L('speedcam_list_header', #list) },
    })
    if #list == 0 then
        TriggerEvent('chat:addMessage', { args = { 'Camy Velox', _L('speedcam_list_empty') } })
    end
    for _, cam in ipairs(list) do
        TriggerEvent('chat:addMessage', {
            args = { 'Camy Velox', ('[%s] %s - %s %d km/h, r=%.0fm (%.0f, %.0f, %.0f)'):format(
                tostring(cam.id), tostring(cam.label or cam.name),
                _L('speedcam_zone_' .. tostring(cam.zone or 'urban')),
                math.floor(tonumber(cam.limit) or 0),
                tonumber(cam.radius) or 0,
                cam.coords and cam.coords.x or 0,
                cam.coords and cam.coords.y or 0,
                cam.coords and cam.coords.z or 0) },
        })
    end
    SendNUIMessage({ action = 'speedcamList', cameras = list })
end)

-- ---------------------------------------------------------------------------
-- Comando admin /camyvelox add|list|remove (ACE verificato lato server)
--   /camyvelox add [limite] [raggio] [nome...]  camera alla posizione attuale
--   /camyvelox list
--   /camyvelox remove [id|nome]
-- ---------------------------------------------------------------------------
RegisterCommand(Config.Commands.velox or 'camyvelox', function(_, args)
    local sub = args[1] and args[1]:lower() or 'list'
    if sub == 'add' then
        local ped = PlayerPedId()
        local vehicle = GetVehiclePedIsIn(ped, false)
        local entity = vehicle ~= 0 and vehicle or ped
        local coords = GetEntityCoords(entity)
        local limit = tonumber(args[2])
        local radius = tonumber(args[3])
        local nameParts = {}
        for i = 4, #args do nameParts[#nameParts + 1] = args[i] end
        TriggerServerEvent('camy:server:speedcamAdmin', 'add', {
            coords = { x = coords.x, y = coords.y, z = coords.z },
            heading = GetEntityHeading(entity),
            speedLimit = limit,
            radius = radius,
            name = #nameParts > 0 and table.concat(nameParts, '_') or nil,
        })
    elseif sub == 'remove' or sub == 'delete' then
        if not args[2] then
            TriggerEvent('chat:addMessage', { args = { 'Camy Velox', _L('speedcam_invalid_args') } })
            return
        end
        TriggerServerEvent('camy:server:speedcamAdmin', 'remove', { target = args[2] })
    elseif sub == 'list' then
        TriggerServerEvent('camy:server:speedcamAdmin', 'list', {})
    else
        TriggerEvent('chat:addMessage', { args = { 'Camy Velox', _L('speedcam_invalid_args') } })
    end
end, false)

TriggerEvent('chat:addSuggestion', '/' .. (Config.Commands.velox or 'camyvelox'),
    _L('cmd_velox_help'), {
        { name = 'add|list|remove', help = 'add [limite] [raggio] [nome] | list | remove [id|nome]' },
    })

-- Exports -------------------------------------------------------------------
exports('GetSpeedCameras', function()
    local out = {}
    for _, cam in ipairs(cameras) do
        out[#out + 1] = {
            id = cam.id, name = cam.name, label = cam.label, zone = cam.zone,
            limit = cam.limit, radius = cam.radius, source = cam.source,
            coords = { x = cam.coords.x, y = cam.coords.y, z = cam.coords.z },
        }
    end
    return out
end)

AddEventHandler('onResourceStop', function(resourceName)
    if resourceName == RESOURCE then clearBlips() end
end)
