--[[
    Camy - client/main.lua
    Sistema telecamera moderno per FiveM.

    Modalita: freecam, orbit, cinematic (path keyframe), drone, follow.
    Sicurezza: alla chiusura, alla morte del ped o allo stop della risorsa
    la camera gameplay viene sempre ripristinata (niente stuck cam).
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

local function notify(msg)
    BeginTextCommandThefeedPost('STRING')
    AddTextComponentSubstringPlayerName(msg)
    EndTextCommandThefeedPostTicker(false, true)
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
    if state.cam then return end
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
end

local function destroyCamera()
    -- Ripristino completo: mai lasciare il giocatore con una stuck cam.
    RenderScriptCams(false, true, 500, true, true)
    if state.cam then
        SetCamActive(state.cam, false)
        DestroyCam(state.cam, false)
        state.cam = nil
    end
    ClearFocus()
    if Config.Optics.timecycle then
        ClearTimecycleModifier()
    end
    state.playing = false
    state.velocity = vector3(0.0, 0.0, 0.0)
    state.followPos = nil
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

local function openCamy(mode, withPanel)
    checkPermission(function(allowed)
        if not allowed then
            notify('~r~Camy: permesso negato (ACE ' .. Config.AcePermission .. ')')
            return
        end
        if mode then state.mode = mode end
        if not state.active then
            createCamera()
            state.active = true
            TriggerServerEvent('camy:server:log', 'open:' .. state.mode)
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
        destroyCamera()
        state.active = false
        TriggerServerEvent('camy:server:log', 'close')
        TriggerEvent('camy:client:closed')
    end
    sendState()
end

local function setMode(mode)
    local valid = { freecam = true, orbit = true, cinematic = true, drone = true, follow = true }
    if not valid[mode] then return false end
    state.mode = mode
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
        notify('~r~Camy: massimo keyframe raggiunto')
        return false
    end
    state.keyframes[#state.keyframes + 1] = {
        pos = state.pos,
        rot = state.rot,
        fov = state.fov,
    }
    notify(('~g~Camy: keyframe %d aggiunto'):format(#state.keyframes))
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
        notify('~y~Camy: aggiungi almeno 2 keyframe (tasto ' .. Config.Keys.addKeyframe .. ')')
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

                local roll = state.rot.y
                local pitch = state.rot.x
                if state.mode == 'drone' then
                    roll = roll + state.tiltRoll
                    pitch = pitch + state.tiltPitch
                end
                SetCamCoord(state.cam, state.pos.x, state.pos.y, state.pos.z)
                SetCamRot(state.cam, pitch, roll, state.rot.z, 2)
                SetCamFov(state.cam, displayFov)
                SetFocusPosAndVel(state.pos.x, state.pos.y, state.pos.z, 0.0, 0.0, 0.0)

                drawHud()

                local now = GetGameTimer()
                if state.panelOpen and now - lastHud > Config.Hud.nuiUpdateMs then
                    lastHud = now
                    sendState()
                end
            end
            Wait(0)
        else
            Wait(250)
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

local function takePhoto()
    if not Config.Photo.enabled then
        notify('~r~Camy: scatto foto disabilitato in config')
        return false
    end
    local now = GetGameTimer()
    local cooldownMs = (Config.Photo.cooldownSeconds or 0) * 1000
    if now - state.lastPhotoAt < cooldownMs then
        local remain = math.ceil((cooldownMs - (now - state.lastPhotoAt)) / 1000)
        notify(('~y~Camy: aspetta %ds prima del prossimo scatto'):format(remain))
        return false
    end
    if GetResourceState('screenshot-basic') ~= 'started' then
        notify('~r~Camy: risorsa screenshot-basic non avviata, scatto impossibile')
        TriggerEvent('camy:client:photoFailed', 'screenshot-basic-missing')
        return false
    end
    local uploadUrl = Config.Photo.uploadEndpoint ~= '' and Config.Photo.uploadEndpoint
        or Config.Photo.uploadWebhook
    if not uploadUrl or uploadUrl == '' then
        notify('~r~Camy: configura uploadWebhook o uploadEndpoint in config.lua')
        TriggerEvent('camy:client:photoFailed', 'upload-not-configured')
        return false
    end

    state.lastPhotoAt = now
    local metadata = collectPhotoMetadata()

    -- Flash + suono otturatore
    if Config.Photo.flash then
        SendNUIMessage({ action = 'flash' })
    end
    if Config.Photo.sound then
        PlaySoundFrontend(-1, 'Camera_Shoot', 'Phone_SoundSet_Michael', true)
    end
    -- Nascondi pannello/HUD durante lo scatto per una foto pulita
    local wasPanel = state.panelOpen
    if wasPanel then SendNUIMessage({ action = 'hideForPhoto' }) end

    Wait(60) -- lascia renderizzare un frame pulito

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
        if not imageUrl then
            notify('~r~Camy: upload foto fallito, controlla webhook/endpoint')
            TriggerEvent('camy:client:photoFailed', 'upload-failed')
            return
        end
        notify('~g~Camy: foto scattata e salvata')
        TriggerServerEvent('camy:server:savePhoto', imageUrl, metadata)
        TriggerEvent('camy:client:photoTaken', imageUrl, metadata)
    end)
    return true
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
    notify('~r~Camy foto: ' .. tostring(reason))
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

RegisterKeyMapping(Config.Commands.main, 'Camy: apri/chiudi telecamera', 'keyboard', Config.Keys.toggle)
RegisterKeyMapping(Config.Photo.command, 'Camy: scatta foto', 'keyboard', Config.Photo.key)
RegisterKeyMapping('camy_focus', 'Camy: focus mouse pannello', 'keyboard', Config.Keys.focus)
RegisterKeyMapping('camy_keyframe', 'Camy: aggiungi keyframe', 'keyboard', Config.Keys.addKeyframe)
RegisterKeyMapping('camy_playpath', 'Camy: play/pausa path cinematico', 'keyboard', Config.Keys.playPath)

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
TriggerEvent('chat:addSuggestion', '/' .. Config.Commands.main, 'Apri/chiudi Camy, telecamera cinematografica')
TriggerEvent('chat:addSuggestion', '/' .. Config.Photo.command, 'Scatta una foto con Camy')
TriggerEvent('chat:addSuggestion', '/' .. Config.Photo.galleryCommand, 'Apri la galleria foto Camy')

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

RegisterNUICallback('savePreset', function(data, cb)
    local name = data and data.name and tostring(data.name):sub(1, 40) or nil
    if name and name ~= '' then
        local count = 0
        for _ in pairs(presets) do count = count + 1 end
        if not presets[name] and count >= Config.Presets.maxSaved + #Config.Presets.defaults then
            notify('~r~Camy: massimo preset raggiunto')
        else
            presets[name] = { coords = state.pos, rotation = state.rot, fov = state.fov }
            savePresets()
            notify('~g~Camy: preset "' .. name .. '" salvato')
        end
        sendState()
    end
    cb('ok')
end)

RegisterNUICallback('loadPreset', function(data, cb)
    local p = data and data.name and presets[data.name] or nil
    if p then
        if not state.active then openCamy('freecam', true) end
        state.pos = p.coords
        state.rot = p.rotation
        state.fov = p.fov or state.fov
        sendState()
    end
    cb('ok')
end)

RegisterNUICallback('deletePreset', function(data, cb)
    local name = data and data.name or nil
    if name and presets[name] and not presets[name].builtin then
        presets[name] = nil
        savePresets()
        sendState()
    end
    cb('ok')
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
    if coords then state.pos = vector3(coords.x, coords.y, coords.z) end
    if rotation then state.rot = vector3(rotation.x, rotation.y, rotation.z) end
    if fov then state.fov = clamp(fov, Config.Optics.minFov, Config.Optics.maxFov) end
    sendState()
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
