--[[
    Camy - client/phone.lua (v1.1.0) - App telefono "Camfy"
    Adapter multi-telefono: LB-Phone, qs-smartphone, gksphone, npwd.
    Rileva il provider (Config.Phone.provider = 'auto'), registra l'app
    con export protetto da pcall (le firme variano tra versioni: verifica
    quella del tuo telefono), inoltra le notifiche violazione e fornisce
    dati galleria/violazioni alla UI via callback NUI. Senza telefono
    compatibile, /camfy apre il pannello NUI Camy (fallback).

    Registrazione LB-Phone (eseguita qui sotto, snippet di riferimento):
        exports['lb-phone']:AddCustomApp({
            identifier = 'camfy', name = 'Camfy',
            description = 'Foto Camy, galleria e violazioni autovelox',
            developer = 'Maxii-Studio', defaultApp = false,
            size = 42000, price = 0,
            ui = GetCurrentResourceName() .. '/html/index.html',
        })
]]

local RESOURCE = GetCurrentResourceName()
local cfg = Config.Phone or {}

local provider = nil        -- 'lb-phone'|'qs-smartphone'|'gksphone'|'npwd'|nil
local appRegistered = false
local pendingDataCallback = nil -- cb NUI in attesa di camy:client:phoneData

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

-- ---------------------------------------------------------------------------
-- Registrazione app per provider (tutto pcall: mai bloccare Camy)
-- ---------------------------------------------------------------------------
local function registerApp()
    if appRegistered or not provider then return end
    local res = resourceFor(provider)
    local appId = cfg.appIdentifier or 'camfy'
    local appName = cfg.appName or 'Camfy'
    local description = cfg.appDescription or _L('phone_app_description')
    local uiPath = (cfg.lbPhone and cfg.lbPhone.ui)
        or (RESOURCE .. '/html/index.html')
    local ok, err = pcall(function()
        if provider == 'lb-phone' then
            exports[res]:AddCustomApp({
                identifier = appId,
                name = appName,
                description = description,
                developer = cfg.developer or 'Maxii-Studio',
                defaultApp = (cfg.lbPhone and cfg.lbPhone.defaultApp) or false,
                size = (cfg.lbPhone and cfg.lbPhone.size) or 42000,
                price = (cfg.lbPhone and cfg.lbPhone.price) or 0,
                ui = uiPath,
            })
        elseif provider == 'qs-smartphone' then
            -- qs-smartphone: app custom con UI iframe della risorsa
            exports[res]:AddCustomApp({
                app = appId,
                name = appName,
                description = description,
                developer = cfg.developer or 'Maxii-Studio',
                ui = uiPath,
            })
        elseif provider == 'gksphone' then
            exports[res]:AddApplication({
                name = appName,
                identifier = appId,
                description = description,
                ui = uiPath,
            })
        elseif provider == 'npwd' then
            exports[res]:registerPhoneApp({
                id = appId,
                nameLang = appName,
                color = '#ffffff',
                backgroundColor = '#10131a',
                path = uiPath,
                icon = 'camera',
            })
        end
    end)
    appRegistered = ok
    print(('[%s] Camfy: provider=%s app %s%s'):format(RESOURCE, provider,
        ok and 'registrata' or 'NON registrata (export non disponibile?)',
        ok and '' or (' - ' .. tostring(err))))
end

CreateThread(function()
    Wait(1000)
    provider = detectProvider()
    if provider then
        registerApp()
    elseif cfg.enabled ~= false then
        print(('[%s] Camfy: nessun telefono compatibile, fallback pannello NUI')
            :format(RESOURCE))
    end
end)

-- Telefono avviato dopo Camy: ri-rileva e registra.
AddEventHandler('onClientResourceStart', function(resourceName)
    if appRegistered then return end
    for _, name in ipairs(PROVIDERS) do
        if resourceName == resourceFor(name) then
            provider = detectProvider()
            if provider then registerApp() end
            break
        end
    end
end)

-- ---------------------------------------------------------------------------
-- Notifica sul telefono (violazione autovelox e generiche)
-- ---------------------------------------------------------------------------
local function phoneNotify(title, message, data)
    if cfg.enabled == false then return false end
    local delivered = false
    if provider then
        local res = resourceFor(provider)
        local ok = pcall(function()
            if provider == 'lb-phone' then
                exports[res]:SendNotification({
                    app = cfg.appIdentifier or 'camfy',
                    title = title,
                    content = message,
                })
            elseif provider == 'qs-smartphone' then
                TriggerEvent('qs-smartphone:client:notify', {
                    title = title, text = message, app = cfg.appIdentifier or 'camfy',
                })
            elseif provider == 'gksphone' then
                exports[res]:SendNotification({
                    title = title, message = message,
                    app = cfg.appIdentifier or 'camfy',
                })
            elseif provider == 'npwd' then
                exports[res]:createSystemNotification({
                    uniqId = 'camfy:' .. GetGameTimer(),
                    content = title .. ': ' .. message,
                    secondaryTitle = cfg.appName or 'Camfy',
                    keepOpen = false,
                    duration = 8000,
                })
            end
        end)
        delivered = ok
    end
    -- La UI Camfy (telefono o pannello) riceve sempre il messaggio NUI.
    SendNUIMessage({
        action = 'phoneNotify',
        type = (data and data.kind) or 'info',
        provider = provider,
        title = title,
        message = message,
        data = data,
    })
    return delivered
end

-- Push dal server (server/phone.lua) dopo una violazione salvata.
RegisterNetEvent('camy:client:phoneNotify', function(payload)
    if type(payload) ~= 'table' then return end
    local title = payload.title or _L('phone_violation_title')
    local message = payload.message
    if not message and payload.violation then
        local v = payload.violation
        message = _L('phone_violation_body',
            math.floor((tonumber(v.speedKmh) or 0) + 0.5),
            math.floor(tonumber(v.limitKmh) or 0))
    end
    phoneNotify(title, message or '', payload)
end)

-- Anche localmente: se il server non pusha (notifyPhone off), la notifica
-- violazione confermata arriva comunque sul telefono se abilitata qui.
AddEventHandler('camy:client:violationNotified', function(data)
    if cfg.notifyViolations == false then return end
    if Config.Speedcam and Config.Speedcam.notifyPhone == false then
        phoneNotify(_L('phone_violation_title'),
            _L('phone_violation_body',
                math.floor((tonumber(data.speedKmh) or 0) + 0.5),
                math.floor(tonumber(data.limitKmh) or 0)),
            { kind = 'violation', violation = data })
    end
end)

-- ---------------------------------------------------------------------------
-- Apertura Camfy + dati per la UI
-- ---------------------------------------------------------------------------
local function openCamfy()
    if cfg.enabled == false then return false end
    TriggerServerEvent('camy:server:phoneGetData')
    if provider and appRegistered then
        -- L'app e' registrata nel telefono: la UI condivisa riceve i dati
        -- via phoneData; chiediamo anche l'apertura al provider se possibile.
        local res = resourceFor(provider)
        pcall(function()
            if provider == 'lb-phone' then
                exports[res]:OpenApp(cfg.appIdentifier or 'camfy')
            elseif provider == 'npwd' then
                exports[res]:openPhone()
            end
        end)
        SendNUIMessage({
            action = 'phoneOpen', type = 'camfy',
            provider = provider, appName = cfg.appName or 'Camfy',
        })
        return true
    end
    -- Fallback: pannello NUI Camy con vista Camfy
    if CamyClient and CamyClient.toast then
        CamyClient.toast('info', cfg.appName or 'Camfy', _L('phone_open_fallback'))
    end
    SendNUIMessage({
        action = 'phoneOpen', type = 'camfy',
        provider = provider, fallback = true, appName = cfg.appName or 'Camfy',
    })
    if CamyClient and CamyClient.openCamy then
        CamyClient.openCamy('freecam', true)
    end
    return false
end

RegisterCommand(cfg.command or Config.Commands.camfy or 'camfy', function()
    openCamfy()
end, false)
TriggerEvent('chat:addSuggestion',
    '/' .. (cfg.command or Config.Commands.camfy or 'camfy'), _L('cmd_camfy_help'))

-- Dati galleria/violazioni dal server -> UI + eventuale cb NUI in attesa
RegisterNetEvent('camy:client:phoneData', function(data)
    data = type(data) == 'table' and data or {}
    data.provider = provider
    data.appName = cfg.appName or 'Camfy'
    SendNUIMessage({ action = 'phoneData', type = 'camfy', data = data })
    if pendingDataCallback then
        local cb = pendingDataCallback
        pendingDataCallback = nil
        cb({ ok = true, data = data })
    end
end)

-- Callback NUI per la vista Camfy (pannello o UI telefono condivisa)
RegisterNUICallback('phoneGetData', function(_, cb)
    pendingDataCallback = cb
    TriggerServerEvent('camy:server:phoneGetData')
    -- Timeout: la UI non deve restare appesa se il server non risponde
    CreateThread(function()
        Wait(4000)
        if pendingDataCallback == cb then
            pendingDataCallback = nil
            cb({ ok = false, error = 'timeout', data = { photos = {}, violations = {} } })
        end
    end)
end)

RegisterNUICallback('phoneOpenGallery', function(_, cb)
    if CamyClient and CamyClient.openGallery then CamyClient.openGallery() end
    cb('ok')
end)

RegisterNUICallback('phoneGetViolations', function(data, cb)
    TriggerServerEvent('camy:server:getViolations', data and data.limit or 50)
    cb('ok') -- i dati arrivano con SendNUIMessage action='violationsData'
end)

RegisterNetEvent('camy:client:violationsData', function(violations)
    SendNUIMessage({
        action = 'violationsData', type = 'camfy',
        violations = violations or {},
    })
end)

-- Exports -------------------------------------------------------------------
exports('OpenCamfy', function() return openCamfy() end)
exports('GetPhoneProvider', function() return provider end)
exports('PhoneNotify', function(title, message)
    return phoneNotify(title, message, nil)
end)
