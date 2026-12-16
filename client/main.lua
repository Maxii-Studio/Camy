--[[
    Camy - client/main.lua
    Sistema telecamera moderno per FiveM.

    Modalita: freecam, orbit, cinematic (path keyframe), drone, follow.
    Sicurezza: alla chiusura, alla morte del ped o allo stop della risorsa
    la camera gameplay viene sempre ripristinata (niente stuck cam).

    v1.1.0: state machine (idle/opening/active/transition/closing/error),
    transizioni fluide blend tra modalita/preset, salvataggio/ripristino
    stato in KVP, anti-stuck watchdog, preset CRUD (KVP + sync DB via
    server), notifiche toast NUI con fallback, gestione errori con pcall.
    Espone il globale CamyClient per client/speedcam.lua e client/phone.lua.
]]

local RESOURCE = GetCurrentResourceName()

-- ---------------------------------------------------------------------------
-- Stato
-- ---------------------------------------------------------------------------
local state = {
    active = false,          -- camera script attiva
    panelOpen = false,       -- pannello NUI visibile
    nuiFocus = false,        -- mouse sulla NUI
    mode = 'freecam',
    cam = nil,
    pos = vector3(0.0, 0.0, 0.0),
    rot = vector3(0.0, 0.0, 0.0), -- pitch, roll, yaw (gradi)
    speed = Config.Move.baseSpeed,
    fov = Config.Optics.defaultFov,
    smoothing = Config.Move.smoothing,
    letterbox = Config.Optics.letterbox,
    crosshair = Config.Optics.crosshair,
    permission = not Config.RequireAce,
    -- orbit
    orbitDistance = Config.Orbit.defaultDistance,
    orbitYaw = 0.0,
    orbitPitch = 15.0,
    -- drone
    velocity = vector3(0.0, 0.0, 0.0),
    tiltRoll = 0.0,
    tiltPitch = 0.0,
    -- cinematic
    keyframes = {},
    playing = false,
    playTime = 0.0,
    playSpeed = 1.0,
    loop = Config.Cinematic.loop,
    segmentTime = Config.Cinematic.defaultSegmentTime,
    -- follow
    followPos = nil,
    -- foto
    lastPhotoAt = 0,
    galleryOpen = false,
    -- v1.1.0 state machine: idle|opening|active|transition|closing|error
    phase = 'idle',
    prevMode = nil,
    openedAt = 0,            -- GetGameTimer() all'apertura (watchdog)
    lastInputAt = 0,         -- ultimo input giocatore (watchdog anti-stuck)
    consecutiveErrors = 0,   -- errori update consecutivi (recupero pcall)
    -- transizione blend: da snapshot iniziale alla posa calcolata dalla
    -- modalita corrente; state.pos/rot/fov restano la posa "logica",
    -- display* e' cio' che viene renderizzato durante il blend.
    transition = nil,        -- { startedAt, durationMs, fromPos, fromRot, fromFov }
    displayPos = nil,
    displayRot = nil,
    displayFov = nil,
}

local presets = {} -- nome -> { coords, rotation, fov }

-- ---------------------------------------------------------------------------
-- Utilita matematiche
-- ---------------------------------------------------------------------------
local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

local function lerp(a, b, t)
    return a + (b - a) * t
end

local function lerpVec(a, b, t)
    return vector3(lerp(a.x, b.x, t), lerp(a.y, b.y, t), lerp(a.z, b.z, t))
end

-- Interpolazione angolare con wrap a 360 gradi.
local function lerpAngle(a, b, t)
    local diff = ((b - a + 540.0) % 360.0) - 180.0
    return a + diff * t
end

local function lerpRot(a, b, t)
    return vector3(
        lerpAngle(a.x, b.x, t),
        lerpAngle(a.y, b.y, t),
        lerpAngle(a.z, b.z, t)
    )
end

local function degToRad(d) return d * math.pi / 180.0 end

-- Vettore forward da rotazione camera (pitch, roll, yaw).
local function rotationToDirection(rot)
    local pitch = degToRad(rot.x)
    local yaw = degToRad(rot.z)
    local cosPitch = math.abs(math.cos(pitch))
    return vector3(
        -math.sin(yaw) * cosPitch,
        math.cos(yaw) * cosPitch,
        math.sin(pitch)
    )
end

local function rightVector(rot)
    local yaw = degToRad(rot.z - 90.0)
    return vector3(-math.sin(yaw), math.cos(yaw), 0.0)
end

-- Rotazione per guardare da `from` verso `to`.
local function lookAtRotation(from, to)
    local dir = to - from
    local dist = #(vector3(dir.x, dir.y, 0.0))
    local pitch = math.deg(math.atan2(dir.z, dist))
    local yaw = math.deg(math.atan2(-dir.x, dir.y))
    return vector3(pitch, 0.0, yaw)
end

local function easeInOut(t)
    return t * t * (3.0 - 2.0 * t)
end

-- Catmull-Rom spline tra p1 e p2 con vicini p0, p3.
local function catmullRom(p0, p1, p2, p3, t)
    local t2 = t * t
    local t3 = t2 * t
    return vector3(
        0.5 * ((2.0 * p1.x) + (-p0.x + p2.x) * t + (2.0 * p0.x - 5.0 * p1.x + 4.0 * p2.x - p3.x) * t2 + (-p0.x + 3.0 * p1.x - 3.0 * p2.x + p3.x) * t3),
        0.5 * ((2.0 * p1.y) + (-p0.y + p2.y) * t + (2.0 * p0.y - 5.0 * p1.y + 4.0 * p2.y - p3.y) * t2 + (-p0.y + 3.0 * p1.y - 3.0 * p2.y + p3.y) * t3),
        0.5 * ((2.0 * p1.z) + (-p0.z + p2.z) * t + (2.0 * p0.z - 5.0 * p1.z + 4.0 * p2.z - p3.z) * t2 + (-p0.z + 3.0 * p1.z - 3.0 * p2.z + p3.z) * t3)
    )
end

-- Esegue fn con pcall: un errore in una modalita/callback non deve mai
-- lasciare la camera bloccata. Ritorna ok, risultato-o-errore.
local function safeCall(label, fn, ...)
    local ok, result = pcall(fn, ...)
    if not ok then
        print(('[%s] errore in %s: %s'):format(RESOURCE, label, tostring(result)))
    end
    return ok, result
end

local function feedNotify(msg)
    BeginTextCommandThefeedPost('STRING')
    AddTextComponentSubstringPlayerName(msg)
    EndTextCommandThefeedPostTicker(false, true)
end

-- Notifica avanzata: toast NUI (action='toast', type=kind) + fallback
-- ox_lib / feed GTA / chat secondo Config.Notify. kind: info|success|
-- error|violation. data: tabella extra per la UI (es. dati violazione).
local function toast(kind, title, message, durationMs, data)
    local cfg = Config.Notify or {}
    if cfg.nuiToast ~= false then
        SendNUIMessage({
            action = 'toast',
            type = kind or 'info',
            title = title or _L('app_name'),
            message = message or '',
            duration = durationMs or cfg.defaultDurationMs or 5000,
            data = data,
        })
    end
    if cfg.oxLib and GetResourceState('ox_lib') == 'started' then
        local ok = pcall(function()
            exports.ox_lib:notify({
                title = title or _L('app_name'),
                description = message or '',
                type = kind == 'violation' and 'error' or (kind or 'inform'),
                duration = durationMs or cfg.defaultDurationMs or 5000,
            })
        end)
        if ok then return end
    end
    if cfg.chatFallback then
        TriggerEvent('chat:addMessage', {
            color = kind == 'violation' and { 255, 70, 70 } or { 120, 200, 255 },
            args = { title or _L('app_name'), message or '' },
        })
    elseif cfg.feedFallback ~= false then
        local prefix = kind == 'error' and '~r~' or (kind == 'success' and '~g~'
            or (kind == 'violation' and '~r~' or '~b~'))
        feedNotify(prefix .. (message or ''))
    end
end

local function notify(msg)
    feedNotify(msg)
end

-- ---------------------------------------------------------------------------
-- Preset (KVP client)
-- ---------------------------------------------------------------------------
local function loadPresets()
    presets = {}
    for _, p in ipairs(Config.Presets.defaults) do
        presets[p.name] = { coords = p.coords, rotation = p.rotation, fov = p.fov, builtin = true }
    end
    local raw = GetResourceKvpString('camy:presets')
    if raw and raw ~= '' then
        local ok, decoded = pcall(json.decode, raw)
        if ok and type(decoded) == 'table' then
            for name, p in pairs(decoded) do
                if p.coords and p.rotation then
                    presets[name] = {
                        coords = vector3(p.coords.x, p.coords.y, p.coords.z),
                        rotation = vector3(p.rotation.x, p.rotation.y, p.rotation.z),
                        fov = p.fov or Config.Optics.defaultFov,
                    }
                end
            end
        end
    end
end

local function savePresets()
    local out = {}
    for name, p in pairs(presets) do
        if not p.builtin then
            out[name] = {
                coords = { x = p.coords.x, y = p.coords.y, z = p.coords.z },
                rotation = { x = p.rotation.x, y = p.rotation.y, z = p.rotation.z },
                fov = p.fov,
            }
        end
    end
    SetResourceKvpString('camy:presets', json.encode(out))
end

local function presetNames()
    local names = {}
    for name in pairs(presets) do names[#names + 1] = name end
    table.sort(names)
    return names
end

-- Dettaglio preset per NUI/telefono (retrocompatibile: sendState manda
-- anche la vecchia lista di soli nomi in `presets`).
local function presetDetails()
    local out = {}
    for _, name in ipairs(presetNames()) do
        local p = presets[name]
        out[#out + 1] = {
            name = name,
            builtin = p.builtin == true,
            fov = p.fov,
            coords = { x = p.coords.x, y = p.coords.y, z = p.coords.z },
            rotation = { x = p.rotation.x, y = p.rotation.y, z = p.rotation.z },
        }
    end
    return out
end

local function validPresetName(name)
    if type(name) ~= 'string' then return nil end
    name = name:gsub('^%s+', ''):gsub('%s+$', '')
    local maxLen = (Config.Presets and Config.Presets.maxNameLength) or 40
    if name == '' or #name > maxLen then return nil end
    return name
end

local function presetCount()
    local n = 0
    for _ in pairs(presets) do n = n + 1 end
    return n
end

-- Sync opzionale su DB via server (camy_presets). Senza DB il server
-- risponde stored=false e resta valido il solo KVP locale.
local function syncPresetToServer(action, name, preset, newName)
    if not (Config.Presets and Config.Presets.syncToServer) then return end
    local payload = nil
    if preset then
        payload = {
            coords = { x = preset.coords.x, y = preset.coords.y, z = preset.coords.z },
            rotation = { x = preset.rotation.x, y = preset.rotation.y, z = preset.rotation.z },
            fov = preset.fov,
            mode = state.mode,
        }
    end
    TriggerServerEvent('camy:server:presetSync', action, name, payload, newName)
end

local function sendPresetsUpdated()
    SendNUIMessage({ action = 'presetsUpdated', presets = presetDetails() })
end

-- CRUD preset. Ritornano ok, chiave-errore-locale.
local function createPreset(name, overwrite)
    name = validPresetName(name)
    if not name then return false, 'notify_preset_name_invalid' end
    if presets[name] and presets[name].builtin then return false, 'notify_preset_builtin' end
    if presets[name] and not overwrite then return false, 'notify_preset_name_invalid' end
    if not presets[name]
        and presetCount() >= Config.Presets.maxSaved + #Config.Presets.defaults then
        return false, 'notify_max_presets'
    end
    presets[name] = { coords = state.pos, rotation = state.rot, fov = state.fov }
    savePresets()
    syncPresetToServer('save', name, presets[name])
    sendPresetsUpdated()
    return true, name
end

local function renamePreset(oldName, newName)
    oldName = validPresetName(oldName)
    newName = validPresetName(newName)
    if not oldName or not newName then return false, 'notify_preset_name_invalid' end
    if not presets[oldName] then return false, 'notify_preset_not_found' end
    if presets[oldName].builtin then return false, 'notify_preset_builtin' end
    if presets[newName] then return false, 'notify_preset_name_invalid' end
    presets[newName] = presets[oldName]
    presets[oldName] = nil
    savePresets()
    syncPresetToServer('rename', oldName, presets[newName], newName)
    sendPresetsUpdated()
    return true, newName
end

local function deletePreset(name)
    name = validPresetName(name)
    if not name then return false, 'notify_preset_name_invalid' end
    if not presets[name] then return false, 'notify_preset_not_found' end
    if presets[name].builtin then return false, 'notify_preset_builtin' end
    presets[name] = nil
    savePresets()
    syncPresetToServer('delete', name, nil)
    sendPresetsUpdated()
    return true, name
end

local function duplicatePreset(name, newName)
    name = validPresetName(name)
    newName = validPresetName(newName)
    if not name or not newName then return false, 'notify_preset_name_invalid' end
    if not presets[name] then return false, 'notify_preset_not_found' end
    if presets[newName] then return false, 'notify_preset_name_invalid' end
    if presetCount() >= Config.Presets.maxSaved + #Config.Presets.defaults then
        return false, 'notify_max_presets'
    end
    local p = presets[name]
    presets[newName] = { coords = p.coords, rotation = p.rotation, fov = p.fov }
    savePresets()
    syncPresetToServer('save', newName, presets[newName])
    sendPresetsUpdated()
    return true, newName
end

-- ---------------------------------------------------------------------------
-- NUI: invio stato
-- ---------------------------------------------------------------------------
local function sendState()
    SendNUIMessage({
        action = 'state',
        active = state.active,
        mode = state.mode,
        speed = state.speed,
        fov = state.fov,
        smoothing = state.smoothing,
        letterbox = state.letterbox,
        crosshair = state.crosshair,
        playing = state.playing,
        loop = state.loop,
        playSpeed = state.playSpeed,
        segmentTime = state.segmentTime,
        keyframes = #state.keyframes,
        presets = presetNames(),
        presetDetails = presetDetails(),
        phase = state.phase,
        locale = Config.Locale or 'it',
        transitioning = state.transition ~= nil,
        coords = { x = state.pos.x, y = state.pos.y, z = state.pos.z },
        rotation = { x = state.rot.x, y = state.rot.y, z = state.rot.z },
    })
end

local function setPanel(open, focus)
    state.panelOpen = open
    state.nuiFocus = open and focus or false
    SetNuiFocus(state.nuiFocus, state.nuiFocus)
    SendNUIMessage({ action = open and 'open' or 'close' })
    if open then sendState() end
end

-- ---------------------------------------------------------------------------
-- Camera: creazione / distruzione sicura
-- ---------------------------------------------------------------------------
local function applyOptics()
    if not state.cam then return end
    SetCamFov(state.cam, state.fov)
    if Config.Optics.shake and Config.Optics.shake > 0.0 then
        ShakeCam(state.cam, 'HAND_SHAKE', Config.Optics.shake)
    else
        StopCamShaking(state.cam, true)
    end
    -- DOF: le native esistono ma l'effetto dipende da impostazioni grafiche
    -- (post-processing) del giocatore; guardie per sicurezza.
    if Config.Optics.dof then
        if SetCamDofPlanes then
            SetCamDofPlanes(state.cam, Config.Optics.dofNear, Config.Optics.dofFar,
                Config.Optics.dofNear + 1.0, Config.Optics.dofFar)
        end
        if SetCamDofFocalLength then
            SetCamDofFocalLength(state.cam, Config.Optics.dofFocalLength)
        end
        if SetCamDofMaxNearInFocusDistance then
            SetCamDofMaxNearInFocusDistance(state.cam, 1.0)
        end
    end
end

local function createCamera()
    if state.cam and DoesCamExist(state.cam) then return end
    state.phase = 'opening'
    local ped = PlayerPedId()
    local pedCoords = GetEntityCoords(ped)
    local camRot = GetGameplayCamRot(2)
    local camCoords = GetGameplayCamCoord()
    if #(camCoords - pedCoords) > 60.0 then
        camCoords = pedCoords + vector3(0.0, 0.0, 1.6)
    end
    state.pos = camCoords
    state.rot = vector3(camRot.x, 0.0, camRot.z)
    state.cam = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA',
        state.pos.x, state.pos.y, state.pos.z,
        state.rot.x, state.rot.y, state.rot.z,
        state.fov, false, 2)
    SetCamActive(state.cam, true)
    RenderScriptCams(true, true, 500, true, true)
    SetFocusPosAndVel(state.pos.x, state.pos.y, state.pos.z, 0.0, 0.0, 0.0)
    applyOptics()
    if Config.Optics.timecycle then
        SetTimecycleModifier(Config.Optics.timecycle)
    end
    state.openedAt = GetGameTimer()
    state.lastInputAt = state.openedAt
    state.consecutiveErrors = 0
    state.phase = 'active'
end

local function destroyCamera()
    -- Ripristino completo: mai lasciare il giocatore con una stuck cam.
    state.phase = 'closing'
    state.transition = nil
    RenderScriptCams(false, true, 500, true, true)
    if state.cam then
        if DoesCamExist(state.cam) then
            SetCamActive(state.cam, false)
            DestroyCam(state.cam, false)
        end
        state.cam = nil
    end
    ClearFocus()
    if Config.Optics.timecycle then
        ClearTimecycleModifier()
    end
    state.playing = false
    state.velocity = vector3(0.0, 0.0, 0.0)
    state.followPos = nil
    state.displayPos, state.displayRot, state.displayFov = nil, nil, nil
    state.phase = 'idle'
end

-- ---------------------------------------------------------------------------
-- Transizioni fluide (blend) + salvataggio/ripristino stato (KVP)
-- ---------------------------------------------------------------------------
-- Avvia un blend dalla posa renderizzata ora alla posa logica che la
-- modalita corrente calcolera' nei prossimi frame. La posa logica
-- (state.pos/rot/fov) non viene toccata: il blend vive solo in display*.
local function startBlend(durationMs)
    local ms = durationMs
    if ms == nil then ms = (Config.Camera and Config.Camera.transitionMs) or 0 end
    if not state.active or not ms or ms <= 0 then
        state.transition = nil
        return false
    end
    state.transition = {
        startedAt = GetGameTimer(),
        durationMs = ms,
        fromPos = state.displayPos or state.pos,
        fromRot = state.displayRot or state.rot,
        fromFov = state.displayFov or state.fov,
    }
    state.phase = 'transition'
    return true
end

-- Calcola la posa da renderizzare questo frame applicando l'eventuale
-- blend. Chiamata dal loop dopo l'update di modalita.
local function computeDisplayPose()
    local tr = state.transition
    if not tr then
        state.displayPos, state.displayRot, state.displayFov = state.pos, state.rot, state.fov
        return
    end
    local t = (GetGameTimer() - tr.startedAt) / math.max(tr.durationMs, 1)
    if t >= 1.0 then
        state.transition = nil
        if state.phase == 'transition' then state.phase = 'active' end
        state.displayPos, state.displayRot, state.displayFov = state.pos, state.rot, state.fov
        sendState()
        return
    end
    if Config.Camera and Config.Camera.transitionEase then t = easeInOut(clamp(t, 0.0, 1.0)) end
    state.displayPos = lerpVec(tr.fromPos, state.pos, t)
    state.displayRot = lerpRot(tr.fromRot, state.rot, t)
    state.displayFov = lerp(tr.fromFov, state.fov, t)
end

local function vecToTable(v) return { x = v.x, y = v.y, z = v.z } end

-- Snapshot completo dello stato camera in KVP (chiusura / watchdog).
local function saveStateSnapshot()
    if not (Config.Camera and Config.Camera.saveStateOnClose) then return end
    local keyframes = {}
    for i, kf in ipairs(state.keyframes) do
        keyframes[i] = { pos = vecToTable(kf.pos), rot = vecToTable(kf.rot), fov = kf.fov }
    end
    local snapshot = {
        mode = state.mode,
        pos = vecToTable(state.pos),
        rot = vecToTable(state.rot),
        fov = state.fov,
        speed = state.speed,
        smoothing = state.smoothing,
        segmentTime = state.segmentTime,
        playSpeed = state.playSpeed,
        loop = state.loop,
        letterbox = state.letterbox,
        crosshair = state.crosshair,
        orbitDistance = state.orbitDistance,
        keyframes = keyframes,
        savedAt = GetCloudTimeAsInt(),
    }
    safeCall('saveStateSnapshot', function()
        SetResourceKvpString('camy:lastState', json.encode(snapshot))
    end)
end

-- Ripristina lo snapshot KVP. Ritorna true se applicato.
local function restoreStateSnapshot()
    local raw = GetResourceKvpString('camy:lastState')
    if not raw or raw == '' then return false end
    local ok, snap = pcall(json.decode, raw)
    if not ok or type(snap) ~= 'table' or type(snap.pos) ~= 'table' then return false end
    local validModes = { freecam = true, orbit = true, cinematic = true, drone = true, follow = true }
    if snap.mode and validModes[snap.mode] then state.mode = snap.mode end
    state.pos = vector3(snap.pos.x or 0.0, snap.pos.y or 0.0, snap.pos.z or 0.0)
    if type(snap.rot) == 'table' then
        state.rot = vector3(snap.rot.x or 0.0, snap.rot.y or 0.0, snap.rot.z or 0.0)
    end
    state.fov = clamp(tonumber(snap.fov) or state.fov, Config.Optics.minFov, Config.Optics.maxFov)
    state.speed = clamp(tonumber(snap.speed) or state.speed, Config.Move.minSpeed, Config.Move.maxSpeed)
    state.smoothing = clamp(tonumber(snap.smoothing) or state.smoothing, 0.0, 0.95)
    state.segmentTime = clamp(tonumber(snap.segmentTime) or state.segmentTime,
        Config.Cinematic.minSegmentTime, Config.Cinematic.maxSegmentTime)
    state.playSpeed = clamp(tonumber(snap.playSpeed) or 1.0, 0.1, 4.0)
    state.loop = snap.loop == true
    state.letterbox = snap.letterbox == true
    state.crosshair = snap.crosshair == true
    state.orbitDistance = clamp(tonumber(snap.orbitDistance) or state.orbitDistance,
        Config.Orbit.minDistance, Config.Orbit.maxDistance)
    if Config.Camera and Config.Camera.restoreKeyframes and type(snap.keyframes) == 'table' then
        state.keyframes = {}
        for _, kf in ipairs(snap.keyframes) do
            if type(kf.pos) == 'table' and type(kf.rot) == 'table'
                and #state.keyframes < Config.Cinematic.maxKeyframes then
                state.keyframes[#state.keyframes + 1] = {
                    pos = vector3(kf.pos.x or 0.0, kf.pos.y or 0.0, kf.pos.z or 0.0),
                    rot = vector3(kf.rot.x or 0.0, kf.rot.y or 0.0, kf.rot.z or 0.0),
                    fov = tonumber(kf.fov) or Config.Optics.defaultFov,
                }
            end
        end
    end
    return true
end

-- ---------------------------------------------------------------------------
-- Apertura / chiusura / modalita
-- ---------------------------------------------------------------------------
local function checkPermission(cb)
    if not Config.RequireAce then
        state.permission = true
        if cb then cb(true) end
        return
    end
    state.permissionPending = true
    TriggerServerEvent('camy:server:checkPermission')
    -- La risposta arriva in camy:client:permissionResult; per semplicita
    -- usiamo un piccolo polling con timeout.
    CreateThread(function()
        local waited = 0
        while state.permissionPending and waited < 2000 do
            Wait(50)
            waited = waited + 50
        end
        if cb then cb(state.permission) end
    end)
end

local setMode -- forward declaration (usata da openCamy)

local function openCamy(mode, withPanel)
    checkPermission(function(allowed)
        if not allowed then
            toast('error', _L('app_name'), _L('notify_permission_denied', Config.AcePermission))
            return
        end
        if not state.active then
            local okCreate = safeCall('createCamera', createCamera)
            if not okCreate or not state.cam then
                state.phase = 'error'
                toast('error', _L('app_name'), _L('notify_camera_error'))
                state.phase = 'idle'
                return
            end
            state.active = true
            -- Ripristino stato precedente (se abilitato in config)
            if Config.Camera and Config.Camera.restoreLastState then
                local okRestore, restored = safeCall('restoreStateSnapshot', restoreStateSnapshot)
                if okRestore and restored then
                    notify('~b~' .. _L('notify_state_restored'))
                end
            end
            if mode then state.mode = mode end
            TriggerServerEvent('camy:server:log', 'open:' .. state.mode)
        elseif mode and mode ~= state.mode then
            setMode(mode)
        end
        if withPanel ~= false then
            setPanel(true, true)
        end
        sendState()
        TriggerEvent('camy:client:opened', state.mode)
    end)
end

local function closeCamy()
    if state.panelOpen then setPanel(false, false) end
    if state.galleryOpen then
        state.galleryOpen = false
        SendNUIMessage({ action = 'galleryClose' })
        SetNuiFocus(false, false)
    end
    if state.active then
        saveStateSnapshot()
        safeCall('destroyCamera', destroyCamera)
        state.active = false
        TriggerServerEvent('camy:server:log', 'close')
        TriggerEvent('camy:client:closed')
    end
    sendState()
end

setMode = function(mode)
    local valid = { freecam = true, orbit = true, cinematic = true, drone = true, follow = true }
    if not valid[mode] then return false end
    if state.active and mode ~= state.mode then
        state.prevMode = state.mode
        startBlend() -- blend dalla posa attuale a quella della nuova modalita
    end
    state.mode = mode
    state.lastInputAt = GetGameTimer()
    state.velocity = vector3(0.0, 0.0, 0.0)
    state.followPos = nil
    if mode == 'orbit' then
        local ped = PlayerPedId()
        local target = GetVehiclePedIsIn(ped, false)
        if target == 0 then target = ped end
        local c = GetEntityCoords(target)
        state.orbitYaw = state.rot.z
        state.orbitPitch = clamp(-state.rot.x, -80.0, 80.0)
        state.orbitTarget = target
        state.orbitCenter = c
    end
    if not state.active then
        openCamy(mode, state.panelOpen)
    else
        sendState()
    end
    TriggerEvent('camy:client:modeChanged', mode)
    return true
end

-- ---------------------------------------------------------------------------
-- Input helpers
-- ---------------------------------------------------------------------------
local function mouseLook(dt)
    if state.nuiFocus then return end
    local lookX = GetDisabledControlNormal(0, 1) -- LookLeftRight
    local lookY = GetDisabledControlNormal(0, 2) -- LookUpDown
    local sens = Config.Move.mouseSensitivity
    state.rot = vector3(
        clamp(state.rot.x - lookY * sens * 12.0 * dt * 10.0, -89.0, 89.0),
        state.rot.y,
        state.rot.z - lookX * sens * 12.0 * dt * 10.0
    )
end

local function speedMultiplier()
    local mult = 1.0
    if IsDisabledControlPressed(0, 21) then mult = mult * Config.Move.fastMultiplier end -- Shift
    if IsDisabledControlPressed(0, 19) then mult = mult * Config.Move.slowMultiplier end -- Alt
    return mult
end

local function wheelDelta()
    if IsDisabledControlJustPressed(0, 15) then return 1 end  -- rotella su
    if IsDisabledControlJustPressed(0, 14) then return -1 end -- rotella giu
    return 0
end

-- Collision approssimata: raycast dalla posizione attuale a quella desiderata.
local function applyCollision(from, to)
    if not Config.Move.collision then return to end
    local handle = StartShapeTestRay(from.x, from.y, from.z, to.x, to.y, to.z, -1, PlayerPedId(), 7)
    local _, hit, hitCoords = GetShapeTestResult(handle)
    if hit == 1 and hitCoords then
        local dir = to - from
        local len = #dir
        if len > 0.001 then
            local safe = hitCoords - (dir / len) * Config.Move.collisionRadius
            return safe
        end
        return from
    end
    return to
end

local INPUT_CONTROLS = { 32, 33, 34, 35, 22, 36, 21, 19, 14, 15 }
local function trackInput()
    if state.nuiFocus then
        state.lastInputAt = GetGameTimer()
        return
    end
    if math.abs(GetDisabledControlNormal(0, 1)) > 0.01
        or math.abs(GetDisabledControlNormal(0, 2)) > 0.01 then
        state.lastInputAt = GetGameTimer()
        return
    end
    for _, c in ipairs(INPUT_CONTROLS) do
        if IsDisabledControlPressed(0, c) then
            state.lastInputAt = GetGameTimer()
            return
        end
    end
end

local function disableGameplayControls()
    -- Blocca movimento/azioni del ped mentre la camera e attiva, ma lascia
    -- passare i tasti che leggiamo con IsDisabledControl*.
    local controls = { 30, 31, 36, 37, 44, 45, 140, 141, 142, 143, 257, 263, 264, 14, 15, 16, 17 }
    for _, c in ipairs(controls) do
        DisableControlAction(0, c, true)
    end
    DisablePlayerFiring(PlayerId(), true)
end

-- ---------------------------------------------------------------------------
-- Modalita: freecam
-- ---------------------------------------------------------------------------
local function updateFreecam(dt)
    mouseLook(dt)
    local wheel = wheelDelta()
    if wheel ~= 0 then
        state.speed = clamp(state.speed * (Config.Move.speedStep ^ wheel),
            Config.Move.minSpeed, Config.Move.maxSpeed)
        sendState()
    end
    local forward = rotationToDirection(state.rot)
    local right = rightVector(state.rot)
    local move = vector3(0.0, 0.0, 0.0)
    if IsDisabledControlPressed(0, 32) then move = move + forward end -- W
    if IsDisabledControlPressed(0, 33) then move = move - forward end -- S
    if IsDisabledControlPressed(0, 35) then move = move + right end   -- D
    if IsDisabledControlPressed(0, 34) then move = move - right end   -- A
    if IsDisabledControlPressed(0, 22) then move = move + vector3(0.0, 0.0, 1.0) end -- Space
    if IsDisabledControlPressed(0, 36) then move = move - vector3(0.0, 0.0, 1.0) end -- Ctrl
    if #move > 0.001 then
        move = move / #move
        local target = state.pos + move * state.speed * speedMultiplier() * dt
        target = applyCollision(state.pos, target)
        local t = 1.0 - state.smoothing
        state.pos = lerpVec(state.pos, target, clamp(t + dt * 8.0, 0.0, 1.0))
    end
end

-- ---------------------------------------------------------------------------
-- Modalita: orbit
-- ---------------------------------------------------------------------------
local function updateOrbit(dt)
    local ped = PlayerPedId()
    local target = GetVehiclePedIsIn(ped, false)
    if target == 0 then target = ped end
    state.orbitTarget = target
    local center = GetEntityCoords(target) + vector3(0.0, 0.0, Config.Orbit.heightOffset)
    state.orbitCenter = center

    if not state.nuiFocus then
        local lookX = GetDisabledControlNormal(0, 1)
        local lookY = GetDisabledControlNormal(0, 2)
        state.orbitYaw = state.orbitYaw - lookX * Config.Move.mouseSensitivity * 22.0 * dt
        state.orbitPitch = clamp(state.orbitPitch + lookY * Config.Move.mouseSensitivity * 22.0 * dt, -80.0, 85.0)
    end
    local wheel = wheelDelta()
    if wheel ~= 0 then
        state.orbitDistance = clamp(state.orbitDistance / (Config.Orbit.zoomStep ^ wheel),
            Config.Orbit.minDistance, Config.Orbit.maxDistance)
    end

    local yaw = degToRad(state.orbitYaw)
    local pitch = degToRad(state.orbitPitch)
    local offset = vector3(
        math.sin(yaw) * math.cos(pitch),
        -math.cos(yaw) * math.cos(pitch),
        math.sin(pitch)
    ) * state.orbitDistance
    local desired = center + offset
    state.pos = lerpVec(state.pos, desired, clamp(1.0 - state.smoothing + dt * 6.0, 0.0, 1.0))
    state.rot = lookAtRotation(state.pos, center)
end

-- ---------------------------------------------------------------------------
-- Modalita: drone (inerzia + tilt)
-- ---------------------------------------------------------------------------
local function updateDrone(dt)
    mouseLook(dt)
    local wheel = wheelDelta()
    if wheel ~= 0 then
        state.speed = clamp(state.speed * (Config.Move.speedStep ^ wheel),
            Config.Move.minSpeed, Config.Move.maxSpeed)
        sendState()
    end
    local forward = rotationToDirection(state.rot)
    local right = rightVector(state.rot)
    local accel = vector3(0.0, 0.0, 0.0)
    local strafe = 0.0
    local thrust = 0.0
    if IsDisabledControlPressed(0, 32) then accel = accel + forward; thrust = 1.0 end
    if IsDisabledControlPressed(0, 33) then accel = accel - forward; thrust = -1.0 end
    if IsDisabledControlPressed(0, 35) then accel = accel + right; strafe = 1.0 end
    if IsDisabledControlPressed(0, 34) then accel = accel - right; strafe = -1.0 end
    if IsDisabledControlPressed(0, 22) then accel = accel + vector3(0.0, 0.0, 1.0) end
    if IsDisabledControlPressed(0, 36) then accel = accel - vector3(0.0, 0.0, 1.0) end

    local power = Config.Drone.acceleration * (state.speed / Config.Move.baseSpeed) * speedMultiplier()
    state.velocity = state.velocity + accel * power * dt
    -- Attrito aria esponenziale
    local damp = math.exp(-Config.Drone.damping * dt)
    state.velocity = state.velocity * damp
    local maxVel = state.speed * Config.Move.fastMultiplier
    if #state.velocity > maxVel then
        state.velocity = state.velocity / #state.velocity * maxVel
    end
    local target = state.pos + state.velocity * dt
    state.pos = applyCollision(state.pos, target)

    -- Tilt visivo: roll sullo strafe, pitch sulla spinta
    local targetRoll = -strafe * Config.Drone.maxTilt
    local targetPitchTilt = -thrust * Config.Drone.maxTilt * 0.6
    local tt = clamp(Config.Drone.tiltSmoothing + dt * 4.0, 0.0, 1.0)
    state.tiltRoll = lerp(state.tiltRoll, targetRoll, tt)
    state.tiltPitch = lerp(state.tiltPitch, targetPitchTilt, tt)
end

-- ---------------------------------------------------------------------------
-- Modalita: follow / chase veicolo
-- ---------------------------------------------------------------------------
local function updateFollow(dt)
    local ped = PlayerPedId()
    local vehicle = GetVehiclePedIsIn(ped, false)
    local target = vehicle ~= 0 and vehicle or ped
    local coords = GetEntityCoords(target)
    local heading = GetEntityHeading(target)
    local yaw = degToRad(heading)
    local behind = vector3(math.sin(yaw), -math.cos(yaw), 0.0)
    local desired = coords - behind * Config.Follow.distance + vector3(0.0, 0.0, Config.Follow.height)
    if not state.followPos then state.followPos = desired end
    local t = clamp(Config.Follow.lag + dt * 3.5, 0.0, 1.0)
    state.followPos = lerpVec(state.followPos, desired, t)
    state.pos = state.followPos
    local lookTarget = coords + vector3(-math.sin(yaw), math.cos(yaw), 0.0) * Config.Follow.lookAhead
        + vector3(0.0, 0.0, 1.0)
    state.rot = lookAtRotation(state.pos, lookTarget)
end

-- ---------------------------------------------------------------------------
-- Modalita: cinematic (path keyframe Catmull-Rom)
-- ---------------------------------------------------------------------------
local function addKeyframe()
    if #state.keyframes >= Config.Cinematic.maxKeyframes then
        notify('~r~' .. _L('notify_max_keyframes'))
        return false
    end
    state.keyframes[#state.keyframes + 1] = {
        pos = state.pos,
        rot = state.rot,
        fov = state.fov,
    }
    notify('~g~' .. _L('notify_keyframe_added', #state.keyframes))
    sendState()
    return true
end

local function totalPathTime()
    if #state.keyframes < 2 then return 0.0 end
    return (#state.keyframes - 1) * state.segmentTime
end

local function samplePath(time)
    local n = #state.keyframes
    if n == 0 then return nil end
    if n == 1 then return state.keyframes[1].pos, state.keyframes[1].rot, state.keyframes[1].fov end
    local segFloat = time / state.segmentTime
    local seg = math.floor(segFloat)
    if seg >= n - 1 then
        seg = n - 2
        segFloat = n - 1
    end
    local t = segFloat - seg
    if Config.Cinematic.easeInOut then t = easeInOut(t) end
    local p1 = state.keyframes[seg + 1]
    local p2 = state.keyframes[seg + 2]
    local p0 = state.keyframes[math.max(seg, 1)]
    local p3 = state.keyframes[math.min(seg + 3, n)]
    local pos = catmullRom(p0.pos, p1.pos, p2.pos, p3.pos, t)
    local rot = lerpRot(p1.rot, p2.rot, t)
    local fov = lerp(p1.fov, p2.fov, t)
    return pos, rot, fov
end

local function playPath()
    if #state.keyframes < 2 then
        notify('~y~' .. _L('notify_need_keyframes', Config.Keys.addKeyframe))
        return false
    end
    if state.playTime >= totalPathTime() then state.playTime = 0.0 end
    state.playing = true
    setMode('cinematic')
    sendState()
    return true
end

local function updateCinematic(dt)
    if state.playing then
        state.playTime = state.playTime + dt * state.playSpeed
        local total = totalPathTime()
        if state.playTime >= total then
            if state.loop then
                state.playTime = state.playTime % math.max(total, 0.001)
            else
                state.playTime = total
                state.playing = false
                TriggerEvent('camy:client:pathFinished')
                sendState()
            end
        end
        local pos, rot, fov = samplePath(state.playTime)
        if pos then
            state.pos, state.rot, state.fov = pos, rot, fov
        end
    else
        -- In pausa la cinematica si comporta come freecam per posizionare
        -- i keyframe.
        updateFreecam(dt)
    end
end

-- ---------------------------------------------------------------------------
-- HUD informazioni
-- ---------------------------------------------------------------------------
local function drawHud()
    if not Config.Hud.showInfo or state.panelOpen then return end
    local text = ('Camy [%s]  X %.1f  Y %.1f  Z %.1f  |  Vel %.1f  FOV %.0f'):format(
        state.mode, state.pos.x, state.pos.y, state.pos.z, state.speed, state.fov)
    SetTextFont(4)
    SetTextScale(0.32, 0.32)
    SetTextColour(255, 255, 255, 220)
    SetTextOutline()
    BeginTextCommandDisplayText('STRING')
    AddTextComponentSubstringPlayerName(text)
    EndTextCommandDisplayText(0.012, 0.955)
end

-- ---------------------------------------------------------------------------
-- Loop principale
-- ---------------------------------------------------------------------------
CreateThread(function()
    loadPresets()
    local lastHud = 0
    while true do
        if state.active and state.cam then
            local dt = GetFrameTime()
            if dt <= 0.0 or dt > 0.1 then dt = 0.016 end

            -- Sicurezza: ped morto -> ripristina subito la camera gameplay.
            if IsEntityDead(PlayerPedId()) then
                closeCamy()
            else
                disableGameplayControls()
                trackInput()

                -- Update modalita protetta: un errore non blocca la camera;
                -- dopo maxConsecutiveErrors errori si chiude in sicurezza.
                local okUpdate, updateErr = pcall(function()
                    if state.mode == 'freecam' then
                        updateFreecam(dt)
                    elseif state.mode == 'orbit' then
                        updateOrbit(dt)
                    elseif state.mode == 'drone' then
                        updateDrone(dt)
                    elseif state.mode == 'follow' then
                        updateFollow(dt)
                    elseif state.mode == 'cinematic' then
                        updateCinematic(dt)
                    end
                end)
                if okUpdate then
                    state.consecutiveErrors = 0
                else
                    state.consecutiveErrors = state.consecutiveErrors + 1
                    print(('[%s] errore update %s (%d): %s'):format(
                        RESOURCE, state.mode, state.consecutiveErrors, tostring(updateErr)))
                    local maxErr = (Config.Camera and Config.Camera.maxConsecutiveErrors) or 5
                    if state.consecutiveErrors >= maxErr then
                        state.phase = 'error'
                        toast('error', _L('app_name'), _L('notify_camera_error'))
                        closeCamy()
                    end
                end

                if state.active and state.cam then
                computeDisplayPose()

                -- FOV dinamico in base alla velocita (drone/follow)
                local displayFov = state.fov
                if Config.Optics.dynamicFov and (state.mode == 'drone' or state.mode == 'follow') then
                    local vel = state.mode == 'drone' and #state.velocity
                        or #(GetEntityVelocity(GetVehiclePedIsIn(PlayerPedId(), false) ~= 0
                            and GetVehiclePedIsIn(PlayerPedId(), false) or PlayerPedId()))
                    local factor = clamp(vel / 40.0, 0.0, 1.0)
                    displayFov = clamp(state.fov + factor * Config.Optics.dynamicFovAmount,
                        Config.Optics.minFov, Config.Optics.maxFov)
                end

                local dispPos = state.displayPos or state.pos
                local dispRot = state.displayRot or state.rot
                if state.transition then
                    displayFov = state.displayFov or displayFov
                end
                local roll = dispRot.y
                local pitch = dispRot.x
                if state.mode == 'drone' then
                    roll = roll + state.tiltRoll
                    pitch = pitch + state.tiltPitch
                end
                SetCamCoord(state.cam, dispPos.x, dispPos.y, dispPos.z)
                SetCamRot(state.cam, pitch, roll, dispRot.z, 2)
                SetCamFov(state.cam, displayFov)
                SetFocusPosAndVel(dispPos.x, dispPos.y, dispPos.z, 0.0, 0.0, 0.0)

                drawHud()

                local now = GetGameTimer()
                if state.panelOpen and now - lastHud > Config.Hud.nuiUpdateMs then
                    lastHud = now
                    sendState()
                end
                end -- if state.active and state.cam (post-update)
            end
            Wait(0)
        else
            Wait(250)
        end
    end
end)

-- ---------------------------------------------------------------------------
-- Anti-stuck watchdog: handle invalido, inattivita prolungata o sessione
-- troppo lunga -> ripristino camera gameplay. Mai stuck cam.
-- ---------------------------------------------------------------------------
CreateThread(function()
    while true do
        local wd = Config.Camera and Config.Camera.watchdog
        Wait((wd and wd.checkMs) or 1000)
        if wd and wd.enabled and state.active then
            local now = GetGameTimer()
            local reason = nil
            if not state.cam or not DoesCamExist(state.cam) then
                reason = 'invalid-handle'
            elseif wd.maxSessionSeconds and wd.maxSessionSeconds > 0
                and state.openedAt > 0
                and now - state.openedAt > wd.maxSessionSeconds * 1000 then
                reason = 'max-session'
            elseif wd.idleSeconds and wd.idleSeconds > 0
                and wd.idleModes and wd.idleModes[state.mode]
                and not state.playing and not state.panelOpen
                and state.lastInputAt > 0
                and now - state.lastInputAt > wd.idleSeconds * 1000 then
                reason = 'idle'
            end
            if reason then
                print(('[%s] watchdog: ripristino camera (%s)'):format(RESOURCE, reason))
                closeCamy()
                -- Garanzia extra: anche se closeCamy fallisse, sblocca tutto.
                RenderScriptCams(false, false, 0, true, true)
                ClearFocus()
                SetNuiFocus(false, false)
                if wd.notifyOnRestore then
                    toast('info', _L('app_name'),
                        reason == 'idle' and _L('notify_watchdog_idle')
                            or _L('notify_camera_restored'))
                end
                TriggerEvent('camy:client:watchdogRestore', reason)
            end
        end
    end
end)

-- ---------------------------------------------------------------------------
-- Scatto foto (screenshot-basic opzionale) + metadati
-- ---------------------------------------------------------------------------
local function streetNameAt(coords)
    local streetHash, crossingHash = GetStreetNameAtCoord(coords.x, coords.y, coords.z)
    local street = GetStreetNameFromHashKey(streetHash)
    local crossing = crossingHash ~= 0 and GetStreetNameFromHashKey(crossingHash) or nil
    if street == '' then street = nil end
    if crossing == '' then crossing = nil end
    if street and crossing then return street .. ' / ' .. crossing end
    return street or crossing or 'Sconosciuta'
end

local function framedEntity()
    -- Entita inquadrata: raycast dal centro camera in avanti.
    local dir = rotationToDirection(state.rot)
    local from = state.pos
    local to = from + dir * 80.0
    local handle = StartShapeTestRay(from.x, from.y, from.z, to.x, to.y, to.z, -1, PlayerPedId(), 7)
    local _, hit, _, _, entity = GetShapeTestResult(handle)
    if hit == 1 and entity and entity ~= 0 then
        local eType = GetEntityType(entity) -- 1 ped, 2 veicolo, 3 oggetto
        if eType == 2 then
            return { type = 'vehicle', model = GetDisplayNameFromVehicleModel(GetEntityModel(entity)) }
        elseif eType == 1 then
            return { type = 'ped', model = tostring(GetEntityModel(entity)) }
        end
    end
    return nil
end

local function collectPhotoMetadata()
    local coords = state.active and state.pos or GetGameplayCamCoord()
    local rot = state.active and state.rot or GetGameplayCamRot(2)
    return {
        coords = { x = coords.x, y = coords.y, z = coords.z },
        rotation = { x = rot.x, y = rot.y, z = rot.z },
        fov = state.active and state.fov or GetGameplayCamFov(),
        mode = state.active and state.mode or 'gameplay',
        street = streetNameAt(coords),
        framed = framedEntity(),
        timestamp = GetCloudTimeAsInt(),
    }
end

-- Scatto generico screenshot-basic con upload configurato.
-- cb(imageUrl|nil, errorCode|nil). Usato da /camyphoto e dall'autovelox.
-- opts: { flash=bool, sound=bool, hidePanel=bool, delayMs=number }
local function captureScreenshot(cb, opts)
    opts = opts or {}
    cb = cb or function() end
    if GetResourceState('screenshot-basic') ~= 'started' then
        cb(nil, 'screenshot-basic-missing')
        return false
    end
    local uploadUrl = Config.Photo.uploadEndpoint ~= '' and Config.Photo.uploadEndpoint
        or Config.Photo.uploadWebhook
    if not uploadUrl or uploadUrl == '' then
        cb(nil, 'upload-not-configured')
        return false
    end
    if opts.flash then SendNUIMessage({ action = 'flash' }) end
    if opts.sound then
        PlaySoundFrontend(-1, 'Camera_Shoot', 'Phone_SoundSet_Michael', true)
    end
    local wasPanel = state.panelOpen and opts.hidePanel
    if wasPanel then SendNUIMessage({ action = 'hideForPhoto' }) end
    CreateThread(function()
        Wait(opts.delayMs or 60) -- lascia renderizzare un frame pulito
        local okCall, errCall = pcall(function()
            exports['screenshot-basic']:requestScreenshotUpload(uploadUrl, Config.Photo.uploadField, {
                encoding = Config.Photo.encoding,
                quality = Config.Photo.quality,
            }, function(response)
                if wasPanel then SendNUIMessage({ action = 'showAfterPhoto' }) end
                local imageUrl = nil
                local ok, decoded = pcall(json.decode, response or '')
                if ok and type(decoded) == 'table' then
                    if decoded.url then
                        imageUrl = decoded.url
                    elseif decoded.attachments and decoded.attachments[1] and decoded.attachments[1].url then
                        imageUrl = decoded.attachments[1].url
                    elseif decoded.data and decoded.data.link then
                        imageUrl = decoded.data.link
                    end
                end
                if imageUrl then cb(imageUrl, nil) else cb(nil, 'upload-failed') end
            end)
        end)
        if not okCall then
            if wasPanel then SendNUIMessage({ action = 'showAfterPhoto' }) end
            print(('[%s] screenshot-basic errore: %s'):format(RESOURCE, tostring(errCall)))
            cb(nil, 'screenshot-error')
        end
    end)
    return true
end

local function takePhoto()
    if not Config.Photo.enabled then
        notify('~r~' .. _L('notify_photo_disabled'))
        return false
    end
    local now = GetGameTimer()
    local cooldownMs = (Config.Photo.cooldownSeconds or 0) * 1000
    if now - state.lastPhotoAt < cooldownMs then
        local remain = math.ceil((cooldownMs - (now - state.lastPhotoAt)) / 1000)
        notify('~y~' .. _L('notify_photo_cooldown', remain))
        return false
    end
    local metadata = collectPhotoMetadata()
    local started = captureScreenshot(function(imageUrl, err)
        if not imageUrl then
            if err == 'screenshot-basic-missing' then
                notify('~r~' .. _L('notify_screenshot_missing'))
            elseif err == 'upload-not-configured' then
                notify('~r~' .. _L('notify_upload_not_configured'))
            else
                notify('~r~' .. _L('notify_photo_failed'))
            end
            TriggerEvent('camy:client:photoFailed', err)
            return
        end
        notify('~g~' .. _L('notify_photo_saved'))
        TriggerServerEvent('camy:server:savePhoto', imageUrl, metadata)
        TriggerEvent('camy:client:photoTaken', imageUrl, metadata)
    end, {
        flash = Config.Photo.flash,
        sound = Config.Photo.sound,
        hidePanel = true,
        delayMs = 60,
    })
    if started then state.lastPhotoAt = now end
    return started
end

local function openGallery()
    TriggerServerEvent('camy:server:getGallery')
end

-- Risposte server ------------------------------------------------------------
RegisterNetEvent('camy:client:permissionResult', function(allowed)
    state.permission = allowed == true
    state.permissionPending = false
end)

RegisterNetEvent('camy:client:photoSaved', function(photo)
    TriggerEvent('camy:client:photoStored', photo)
end)

RegisterNetEvent('camy:client:photoError', function(reason)
    notify('~r~' .. _L('notify_photo_error', tostring(reason)))
end)

-- Preset sincronizzati dal server (DB): uniti a quelli KVP/builtin.
-- I builtin non vengono mai sovrascritti.
RegisterNetEvent('camy:client:presetData', function(serverPresets)
    if type(serverPresets) ~= 'table' then return end
    for _, p in ipairs(serverPresets) do
        local name = validPresetName(p.name)
        if name and not (presets[name] and presets[name].builtin)
            and type(p.coords) == 'table' and type(p.rotation) == 'table' then
            presets[name] = {
                coords = vector3(p.coords.x or 0.0, p.coords.y or 0.0, p.coords.z or 0.0),
                rotation = vector3(p.rotation.x or 0.0, p.rotation.y or 0.0, p.rotation.z or 0.0),
                fov = tonumber(p.fov) or Config.Optics.defaultFov,
            }
        end
    end
    savePresets()
    sendPresetsUpdated()
    if state.panelOpen then sendState() end
end)

RegisterNetEvent('camy:client:settingsData', function(settings)
    SendNUIMessage({ action = 'settingsData', settings = settings or {} })
    TriggerEvent('camy:client:settingsLoaded', settings or {})
end)

RegisterNetEvent('camy:client:galleryData', function(photos, isAdmin)
    state.galleryOpen = true
    SetNuiFocus(true, true)
    SendNUIMessage({ action = 'gallery', photos = photos or {}, isAdmin = isAdmin == true })
end)

RegisterNetEvent('camy:client:galleryDeleted', function(id)
    SendNUIMessage({ action = 'galleryDeleted', id = id })
end)

-- ---------------------------------------------------------------------------
-- Comandi e keybinds
-- ---------------------------------------------------------------------------
RegisterCommand(Config.Commands.main, function()
    if state.active and state.panelOpen then
        closeCamy()
    elseif state.active then
        setPanel(true, true)
    else
        openCamy(state.mode, true)
    end
end, false)

RegisterCommand(Config.Commands.freecam, function() openCamy('freecam', false) end, false)
RegisterCommand(Config.Commands.orbit, function() openCamy('orbit', false) end, false)
RegisterCommand(Config.Commands.cinematic, function() openCamy('cinematic', true) end, false)
RegisterCommand(Config.Commands.drone, function() openCamy('drone', false) end, false)
RegisterCommand(Config.Commands.follow, function() openCamy('follow', false) end, false)
RegisterCommand(Config.Photo.command, function() takePhoto() end, false)
RegisterCommand(Config.Photo.galleryCommand, function() openGallery() end, false)

RegisterKeyMapping(Config.Commands.main, _L('keybind_toggle'), 'keyboard', Config.Keys.toggle)
RegisterKeyMapping(Config.Photo.command, _L('keybind_photo'), 'keyboard', Config.Photo.key)
RegisterKeyMapping('camy_focus', _L('keybind_focus'), 'keyboard', Config.Keys.focus)
RegisterKeyMapping('camy_keyframe', _L('keybind_keyframe'), 'keyboard', Config.Keys.addKeyframe)
RegisterKeyMapping('camy_playpath', _L('keybind_playpath'), 'keyboard', Config.Keys.playPath)

RegisterCommand('camy_focus', function()
    if state.active then
        setPanel(not state.panelOpen or not state.nuiFocus, true)
        if state.panelOpen and not state.nuiFocus then
            setPanel(true, true)
        end
    end
end, false)

RegisterCommand('camy_keyframe', function()
    if state.active then addKeyframe() end
end, false)

RegisterCommand('camy_playpath', function()
    if not state.active then return end
    if state.playing then
        state.playing = false
        sendState()
    else
        playPath()
    end
end, false)

-- Suggerimenti chat
TriggerEvent('chat:addSuggestion', '/' .. Config.Commands.main, _L('cmd_camy_help'))
TriggerEvent('chat:addSuggestion', '/' .. Config.Photo.command, _L('cmd_photo_help'))
TriggerEvent('chat:addSuggestion', '/' .. Config.Photo.galleryCommand, _L('cmd_gallery_help'))

-- ---------------------------------------------------------------------------
-- NUI callbacks
-- ---------------------------------------------------------------------------
RegisterNUICallback('close', function(_, cb)
    closeCamy()
    cb('ok')
end)

RegisterNUICallback('hidePanel', function(_, cb)
    setPanel(false, false)
    cb('ok')
end)

RegisterNUICallback('setMode', function(data, cb)
    if data and data.mode then setMode(data.mode) end
    cb('ok')
end)

RegisterNUICallback('setSetting', function(data, cb)
    if data and data.key then
        local key, value = data.key, data.value
        if key == 'speed' then
            state.speed = clamp(tonumber(value) or state.speed, Config.Move.minSpeed, Config.Move.maxSpeed)
        elseif key == 'fov' then
            state.fov = clamp(tonumber(value) or state.fov, Config.Optics.minFov, Config.Optics.maxFov)
        elseif key == 'smoothing' then
            state.smoothing = clamp(tonumber(value) or state.smoothing, 0.0, 0.95)
        elseif key == 'segmentTime' then
            state.segmentTime = clamp(tonumber(value) or state.segmentTime,
                Config.Cinematic.minSegmentTime, Config.Cinematic.maxSegmentTime)
        elseif key == 'playSpeed' then
            state.playSpeed = clamp(tonumber(value) or 1.0, 0.1, 4.0)
        elseif key == 'loop' then
            state.loop = value == true
        elseif key == 'letterbox' then
            state.letterbox = value == true
        elseif key == 'crosshair' then
            state.crosshair = value == true
        elseif key == 'collision' then
            Config.Move.collision = value == true
        end
        sendState()
    end
    cb('ok')
end)

RegisterNUICallback('addKeyframe', function(_, cb)
    addKeyframe()
    cb('ok')
end)

RegisterNUICallback('clearKeyframes', function(_, cb)
    state.keyframes = {}
    state.playing = false
    state.playTime = 0.0
    sendState()
    cb('ok')
end)

RegisterNUICallback('playPath', function(_, cb)
    playPath()
    cb('ok')
end)

RegisterNUICallback('pausePath', function(_, cb)
    state.playing = false
    sendState()
    cb('ok')
end)

RegisterNUICallback('stopPath', function(_, cb)
    state.playing = false
    state.playTime = 0.0
    local pos, rot, fov = samplePath(0.0)
    if pos then state.pos, state.rot, state.fov = pos, rot, fov end
    sendState()
    cb('ok')
end)

-- Preset CRUD via NUI. Risposta cb({ ok=bool, error=chiaveLocale|nil,
-- presets=dettagli }) oltre al vecchio cb('ok') accettato dalla UI v1.0.0:
-- la UI nuova puo' leggere ok/error, quella vecchia ignora il payload.
local function presetCallbackResult(cb, ok, value)
    if ok then
        sendState()
        cb({ ok = true, name = value, presets = presetDetails() })
    else
        SendNUIMessage({ action = 'presetError', error = value, message = _L(value) })
        notify('~r~' .. _L(value))
        cb({ ok = false, error = value, message = _L(value), presets = presetDetails() })
    end
end

RegisterNUICallback('savePreset', function(data, cb)
    local ok, value = createPreset(data and data.name, data and data.overwrite == true)
    if ok then notify('~g~' .. _L('notify_preset_saved', value)) end
    presetCallbackResult(cb, ok, value)
end)

-- Alias espliciti CRUD (stessa logica, nomi nuovi per la UI v1.1.0)
RegisterNUICallback('createPreset', function(data, cb)
    local ok, value = createPreset(data and data.name, data and data.overwrite == true)
    if ok then notify('~g~' .. _L('notify_preset_saved', value)) end
    presetCallbackResult(cb, ok, value)
end)

RegisterNUICallback('updatePreset', function(data, cb)
    local ok, value = createPreset(data and data.name, true)
    if ok then notify('~g~' .. _L('notify_preset_updated', value)) end
    presetCallbackResult(cb, ok, value)
end)

RegisterNUICallback('renamePreset', function(data, cb)
    local ok, value = renamePreset(data and (data.name or data.oldName),
        data and (data.newName or data.to))
    if ok then notify('~g~' .. _L('notify_preset_renamed', value)) end
    presetCallbackResult(cb, ok, value)
end)

RegisterNUICallback('duplicatePreset', function(data, cb)
    local ok, value = duplicatePreset(data and data.name, data and data.newName)
    if ok then notify('~g~' .. _L('notify_preset_saved', value)) end
    presetCallbackResult(cb, ok, value)
end)

RegisterNUICallback('listPresets', function(_, cb)
    cb({ ok = true, presets = presetDetails(), names = presetNames() })
end)

RegisterNUICallback('loadPreset', function(data, cb)
    local name = data and validPresetName(data.name) or nil
    local p = name and presets[name] or nil
    if not p then
        presetCallbackResult(cb, false, 'notify_preset_not_found')
        return
    end
    if not state.active then
        openCamy('freecam', true)
        -- openCamy e' asincrono (permesso): applica dopo l'apertura
        CreateThread(function()
            local waited = 0
            while not state.active and waited < 2000 do Wait(50) waited = waited + 50 end
            if state.active then
                startBlend()
                state.pos, state.rot = p.coords, p.rotation
                state.fov = p.fov or state.fov
                sendState()
            end
        end)
    else
        startBlend() -- transizione fluida verso il preset
        state.pos, state.rot = p.coords, p.rotation
        state.fov = p.fov or state.fov
        state.lastInputAt = GetGameTimer()
        sendState()
    end
    notify('~b~' .. _L('notify_preset_loaded', name))
    cb({ ok = true, name = name, presets = presetDetails() })
end)

RegisterNUICallback('deletePreset', function(data, cb)
    local ok, value = deletePreset(data and data.name)
    if ok then notify('~g~' .. _L('notify_preset_deleted', value)) end
    presetCallbackResult(cb, ok, value)
end)

RegisterNUICallback('takePhoto', function(_, cb)
    takePhoto()
    cb('ok')
end)

RegisterNUICallback('openGallery', function(_, cb)
    openGallery()
    cb('ok')
end)

RegisterNUICallback('closeGallery', function(_, cb)
    state.galleryOpen = false
    if not state.panelOpen then SetNuiFocus(false, false) end
    cb('ok')
end)

RegisterNUICallback('deletePhoto', function(data, cb)
    if data and data.id then
        TriggerServerEvent('camy:server:deletePhoto', tonumber(data.id))
    end
    cb('ok')
end)

-- ---------------------------------------------------------------------------
-- Exports per altre risorse
-- ---------------------------------------------------------------------------
exports('Open', function(mode) openCamy(mode or 'freecam', true) end)
exports('Close', function() closeCamy() end)
exports('IsActive', function() return state.active end)
exports('SetMode', function(mode) return setMode(mode) end)
exports('GetMode', function() return state.mode end)
exports('AddKeyframe', function() return addKeyframe() end)
exports('ClearKeyframes', function()
    state.keyframes = {}
    state.playTime = 0.0
    sendState()
end)
exports('PlayPath', function() return playPath() end)
exports('TakePhoto', function() return takePhoto() end)
exports('OpenGallery', function() openGallery() end)
exports('GetState', function()
    return {
        active = state.active,
        mode = state.mode,
        coords = state.pos,
        rotation = state.rot,
        fov = state.fov,
        speed = state.speed,
        keyframes = #state.keyframes,
        playing = state.playing,
    }
end)
exports('TeleportCamera', function(coords, rotation, fov)
    if not state.active then openCamy('freecam', false) end
    if state.active then startBlend() end
    if coords then state.pos = vector3(coords.x, coords.y, coords.z) end
    if rotation then state.rot = vector3(rotation.x, rotation.y, rotation.z) end
    if fov then state.fov = clamp(fov, Config.Optics.minFov, Config.Optics.maxFov) end
    state.lastInputAt = GetGameTimer()
    sendState()
end)
exports('GetPhase', function() return state.phase end)
exports('GetPresets', function() return presetDetails() end)
exports('CreatePreset', function(name) local ok, v = createPreset(name, false) return ok, v end)
exports('RenamePreset', function(oldName, newName) return renamePreset(oldName, newName) end)
exports('DeletePreset', function(name) return deletePreset(name) end)
exports('Toast', function(kind, title, message, durationMs)
    toast(kind, title, message, durationMs)
end)
exports('SaveState', function() saveStateSnapshot() end)
exports('RestoreState', function() return restoreStateSnapshot() end)

-- Ack chiusura toast dalla UI (action='toast' -> callback 'toastClose')
RegisterNUICallback('toastClose', function(_, cb) cb('ok') end)

-- ---------------------------------------------------------------------------
-- API interna condivisa con client/speedcam.lua e client/phone.lua
-- (i file client condividono l'ambiente globale, non i local)
-- ---------------------------------------------------------------------------
CamyClient = {
    notify = notify,
    toast = toast,
    safeCall = safeCall,
    captureScreenshot = captureScreenshot,
    streetNameAt = streetNameAt,
    collectPhotoMetadata = collectPhotoMetadata,
    openGallery = openGallery,
    openCamy = openCamy,
    closeCamy = closeCamy,
    setMode = setMode,
    setPanel = setPanel,
    sendState = sendState,
    presetDetails = presetDetails,
    isActive = function() return state.active end,
    getPhase = function() return state.phase end,
    getState = function() return state end,
}

-- All'avvio: chiedi al server i preset sincronizzati su DB (se abilitati).
CreateThread(function()
    Wait(1500)
    if Config.Presets and Config.Presets.syncToServer then
        TriggerServerEvent('camy:server:getPresets')
    end
end)

-- Eventi da altre risorse ----------------------------------------------------
RegisterNetEvent('camy:client:open', function(mode) openCamy(mode or 'freecam', true) end)
RegisterNetEvent('camy:client:close', function() closeCamy() end)

-- ---------------------------------------------------------------------------
-- Sicurezza: stop risorsa / respawn
-- ---------------------------------------------------------------------------
AddEventHandler('onResourceStop', function(resourceName)
    if resourceName == RESOURCE then
        closeCamy()
        SetNuiFocus(false, false)
    end
end)

AddEventHandler('gameEventTriggered', function(name, args)
    if name == 'CEventNetworkEntityDamage' and state.active then
        local victim = args[1]
        if victim == PlayerPedId() and IsEntityDead(victim) then
            closeCamy()
        end
    end
end)
