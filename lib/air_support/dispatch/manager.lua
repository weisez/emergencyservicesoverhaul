-- air_support/dispatch/manager.lua
-- Жизненный цикл вызова (разд. 4 ТЗ): команда -> диспетчер -> назначение -> полёт ->
-- наблюдение -> отмена/уход -> очистка. Весь вызов ведёт ОДИН поток (flow), поэтому
-- состояния не расходятся; /cancelair и аварийные события только выставляют флаги.
local cfg      = require 'air_support.config'
local log      = require 'air_support.logger'
local state    = require 'air_support.state'
local radio    = require 'air_support.dispatch.radio'
local cleanup  = require 'air_support.cleanup'
local entity   = require 'air_support.aircraft.entity'
local flight   = require 'air_support.aircraft.flight'
local presence = require 'air_support.aircraft.presence'
local terrain  = require 'air_support.aircraft.terrain'
local target   = require 'air_support.target.manager'
local missions = require 'air_support.mission.manager'
local selection = require 'air_support.selection'
local subtitles = require 'air_support.dispatch.subtitles'
local renderer = require 'air_support.hud.renderer'
local director = require 'air_support.voice.director'
local library  = require 'air_support.voice.library'

local M = {}

local active = false       -- поток вызова существует
local cancel_flag = false  -- оператор отменил (штатный уход)
local hard = nil           -- причина аварийного завершения (смерть оператора, shutdown): без красивого ухода
local next_ambient = 0

local DEPARTMENTS = { LSPD = true, SFPD = true, LVPD = true, FBI = true }

local function rnd(r) return r[1] + math.random() * (r[2] - r[1]) end
local function notify(text, color)
    if type(sampAddChatMessage) == 'function' then pcall(sampAddChatMessage, '[AIR] ' .. text, color or 0x7EC8E3) end
end

-- Пока показываем реплики в чат; на Этапе 6 заменится субтитрами (set_sink).
local function chat_sink(speaker, text)
    local sp = library.speaker(speaker) or {}
    notify((sp.label or speaker) .. ': ' .. text, sp.color)
end

local function player_interior() return terrain.operator_interior() end

local function department_ok()
    if not cfg.require_known_department then return true end
    local f = rawget(_G, 'ESO_GetDepartment')
    if type(f) ~= 'function' then return false, 'ESO department is unavailable' end
    local ok, d = pcall(f)
    if ok and DEPARTMENTS[tostring(d)] then return true end
    return false, 'police department is not detected yet (use /esostat)'
end

local function validate_target(id)
    local conn = rawget(_G, 'sampIsPlayerConnected')
    if type(conn) ~= 'function' then return false, 'SA-MP is not available' end
    local okMe, found, myid = pcall(sampGetPlayerIdByCharHandle, PLAYER_PED) -- возвращает (result, id)
    if okMe and found and myid == id then return false, 'you cannot assign yourself as the target' end
    local okC, connected = pcall(conn, id)
    if not (okC and connected) then return false, 'player ' .. id .. ' is not connected' end
    return true
end

-- Центр района. Положение цели берём ТОЛЬКО если она в зоне видимости (в стриме);
-- иначе стартуем от позиции оператора: это его собственное знание.
local function resolve_center(target_id)
    if target_id and type(sampGetCharHandleBySampPlayerId) == 'function' then
        local ok, ped = sampGetCharHandleBySampPlayerId(target_id)
        if ok and ped and doesCharExist(ped) then
            local x, y, z = getCharCoordinates(ped)
            return x, y, z, 'target in view'
        end
    end
    local x, y, z = getCharCoordinates(PLAYER_PED)
    return x, y, z, 'operator position'
end

local function check_operator()
    if not hard and isCharDead(PLAYER_PED) then
        hard = 'operator_dead'
        notify('Operator is down. Air support terminated.', 0xFF4040)
    end
end

-- Вызывается каждую итерацию любых ожиданий потока: радио, проверки, фоновые реплики.
-- Возвращает true, если надо прекращать текущий этап.
local function pulse()
    radio.update()
    check_operator()
    local now = os.clock()
    if (state.get() == 'ON_SCENE' or state.get() == 'STANDBY') and state.info.mission == 'AREA_SURVEILLANCE'
        and not cancel_flag and not hard and now >= next_ambient then
        next_ambient = now + rnd(cfg.ambient_interval)
        director.fire('AMBIENT_AREA')
    end
    return cancel_flag or hard ~= nil
end

local function sleep(sec)
    local t0 = os.clock()
    while os.clock() - t0 < sec do
        if pulse() then return true end
        wait(100)
    end
    return false
end

local function wait_radio(max_sec)
    local t0 = os.clock()
    while not radio.idle() and os.clock() - t0 < (max_sec or 15) do
        if pulse() then return true end
        wait(100)
    end
    return false
end

-- Дождаться конца закрывающего диалога (уход, закрытие вызова). В отличие от wait_radio НЕ прерывается
-- отменой оператора (после /cancelair закрывающие реплики как раз и должны прозвучать), только аварией.
local function wait_closing(max_sec)
    local t0 = os.clock()
    while not radio.idle() and os.clock() - t0 < (max_sec or 15) do
        radio.update()
        check_operator()
        if hard then return true end
        wait(100)
    end
    return false
end

local function live_ctx()
    return { valid = function() return not cancel_flag and not hard end }
end

local function flow_body(target_id)
    -- запрос и ответ диспетчера озвучивает событие STATE_REQUESTING (вход в состояние, см. voice/events.lua)
    if wait_radio() or sleep(rnd(cfg.dispatch_ack_delay)) then return end

    -- вызов без цели: оператор выбирает район мышью (разд. 6 ТЗ)
    local picked
    if not target_id and cfg.area_selection then
        local avail, missing = selection.available()
        if avail then
            notify('Select the observation point: left click - confirm, ESC or right click - cancel.')
            local res, x, y, z = selection.run({ abort = pulse })
            if res == 'ok' then
                picked = { x, y, z }
            elseif res == 'aborted' then
                return
            elseif res == nil then
                notify('Point selection failed (' .. tostring(x) .. '). Using your position.', 0xFFB000)
            else
                notify(res == 'timeout' and 'Point selection timed out. Air support request closed.'
                    or 'Point selection cancelled. Air support request closed.', 0xFFB000)
                cancel_flag = true
                director.fire('CMD_CANCEL', { always = true })
                return
            end
        else
            notify('Point selection is unavailable (' .. tostring(missing) .. '). Using your position.', 0xFFB000)
        end
    end

    -- диспетчер назначает юнит: STATE_DISPATCHING озвучивается при входе в состояние
    state.set('DISPATCHING', 'unit assigned')
    if wait_radio() or sleep(rnd(cfg.dispatch_assign_delay)) then return end

    local cx, cy, cz, how
    if picked then cx, cy, cz, how = picked[1], picked[2], picked[3], 'selected point'
    else cx, cy, cz, how = resolve_center(target_id) end
    state.info.center = { cx, cy, cz }
    log.debug('call center: %.0f,%.0f,%.0f (%s)', cx, cy, cz, how)

    state.set('EN_ROUTE', 'en route')
    local res, why = presence.arrive(cx, cy, cz, {
        abort = pulse,
        on_spawn = function() director.fire('STATE_EN_ROUTE') end,
    })

    if res == 'arrived' then
        state.set('ON_SCENE', 'arrived')
        next_ambient = os.clock() + rnd(cfg.ambient_interval)
        director.fire('STATE_ON_SCENE')
        local r = missions.run({ cx, cy, cz }, { abort = pulse, ctx = live_ctx })
        if r == 'lost' then notify('Air unit lost.', 0xFF4040) end
    elseif res == 'aborted' then
        return
    elseif res == 'lost' then
        notify('Air unit lost.', 0xFF4040)
        director.fire('CALL_FAILED', { always = true })
    else -- nil (не удалось создать) или 'timeout'
        log.warn('arrive failed: %s', tostring(res or why))
        notify('Air support failed: ' .. tostring(res or why), 0xFF4040)
        director.fire('CALL_FAILED', { always = true })
    end
end

-- Единая точка завершения: штатный уход (если есть вертолёт и всё живо), затем очистка.
local function finalize()
    if entity.exists() and entity.is_alive() and not hard then
        state.set('LEAVING', 'ending') -- STATE_LEAVING озвучивается при входе
        presence.leave({ abort = function() radio.update(); check_operator(); return hard ~= nil end })
        if not hard then
            state.set('CLEANUP', 'left') -- STATE_CLEANUP: диспетчер закрывает вызов
            wait_closing(cfg.voice_closing_wait)
        end
    elseif not hard then
        wait_closing(cfg.voice_closing_wait) -- договорить сообщение об ошибке/отмене
    end
    state.set('CLEANUP', 'finalize', true)
    selection.cancel()
    flight.clear()
    entity.destroy('call_end')
    target.clear('call_end')
    missions.reset()
    radio.flush()
    renderer.stop('call_end')
    cleanup.unregister('dispatch.manager')
    active, cancel_flag, hard = false, false, nil
    state.set('IDLE', 'done', true)
end

local function flow(target_id)
    local ok, err = pcall(flow_body, target_id)
    if not ok then
        log.err('call flow crashed: %s', tostring(err))
        notify('Air support error. Call cancelled.', 0xFF4040)
    end
    local ok2, err2 = pcall(finalize)
    if not ok2 then -- последняя линия обороны: освободить всё и сбросить состояние
        log.err('finalize crashed: %s', tostring(err2))
        pcall(flight.clear); pcall(entity.destroy, 'finalize_crash'); pcall(radio.flush)
        pcall(target.clear, 'finalize_crash'); pcall(missions.reset); pcall(renderer.stop, 'finalize_crash')
        active, cancel_flag, hard = false, false, nil
        state.set('IDLE', 'crash', true)
    end
end

-- ---------------- команды ----------------
function M.request(arg)
    arg = (arg or ''):match('^%s*(.-)%s*$')
    local id
    if arg ~= '' then
        id = tonumber(arg:match('^(%d+)$'))
        if not id then notify('Usage: /requestair [player id]', 0xFFB000); return end
    end
    if active or state.get() ~= 'IDLE' then
        notify('Air support is already active (' .. state.get() .. ').', 0xFFB000)
        return
    end
    if isCharDead(PLAYER_PED) then notify('You cannot request air support right now.', 0xFFB000); return end
    if player_interior() ~= 0 and not cfg.allow_call_from_interior then
        notify('Air support cannot be requested from inside an interior.', 0xFFB000)
        return
    end
    local okD, whyD = department_ok()
    if not okD then notify('Air support unavailable: ' .. whyD, 0xFFB000); return end
    if id then
        local okT, whyT = validate_target(id)
        if not okT then notify('Invalid target: ' .. whyT, 0xFFB000); return end
    end

    active, cancel_flag, hard = true, false, nil
    renderer.start()
    missions.reset()
    target.clear('new_call')
    if id then target.assign(id) end
    state.info.target_id = id
    state.set('REQUESTING', 'command')
    cleanup.register('dispatch.manager', function(reason) hard = hard or reason or 'cleanup' end)
    lua_thread.create(function() flow(id) end)
end

function M.cancel()
    if not active or state.get() == 'IDLE' then
        notify('No active air support to cancel.', 0xFFB000)
        return
    end
    local st = state.get()
    if cancel_flag or st == 'LEAVING' or st == 'CLEANUP' then
        notify('Air support is already ending.', 0xFFB000)
        return
    end
    cancel_flag = true
    director.fire('CMD_CANCEL', { always = true }) -- не зависит от cancel_flag: должна прозвучать
end

local function can_command()
    if not active or state.get() == 'IDLE' then
        notify('No active air support. Use /requestair first.', 0xFFB000)
        return false
    end
    if cancel_flag or hard or state.get() == 'LEAVING' or state.get() == 'CLEANUP' then
        notify('Air support is ending.', 0xFFB000)
        return false
    end
    return true
end

-- /airtarget <ID>: назначить или сменить цель. Вертолёт не пересоздаётся.
function M.air_target(arg)
    if not can_command() then return end
    local id = tonumber((arg or ''):match('^%s*(%d+)%s*$'))
    if not id then notify('Usage: /airtarget <player id>', 0xFFB000); return end
    local okT, whyT = validate_target(id)
    if not okT then notify('Invalid target: ' .. whyT .. '. Current task kept.', 0xFFB000); return end
    if target.id() == id then notify('Already observing player ' .. id .. '.', 0xFFB000); return end
    target.assign(id)
    state.info.target_id = id
    missions.on_new_target()
    director.fire('CMD_TARGET')
end

-- Выбор нового района во время работы: маршрут плавно перестраивается, вертолёт тот же.
local function pick_area()
    if selection.is_active() then notify('Point selection is already open.', 0xFFB000); return end
    local avail, missing = selection.available()
    if not avail then notify('Point selection is unavailable (' .. tostring(missing) .. ').', 0xFFB000); return end
    if terrain.operator_interior() ~= 0 then notify('Not available while you are inside an interior.', 0xFFB000); return end
    notify('Select the observation point: left click - confirm, ESC or right click - cancel.')
    lua_thread.create(function()
        local res, x, y, z = selection.run({ abort = function() return cancel_flag or hard ~= nil or not active end })
        if res == 'ok' and active and not cancel_flag and not hard then
            missions.retarget_area(x, y, z)
            director.fire('CMD_HOLD')
        elseif res == 'cancelled' or res == 'timeout' then
            notify('Point selection cancelled. Current task kept.', 0xFFB000)
        elseif res == nil then
            notify('Point selection failed (' .. tostring(x) .. ').', 0xFFB000)
        end
    end)
end

-- /airhold: наблюдать за районом. /airhold select: выбрать район мышью.
function M.air_hold(arg)
    if not can_command() then return end
    local a = ((arg or ''):lower():match('^%s*(%S*)')) or ''
    if a == 'select' or a == 'pick' then pick_area(); return end
    if a ~= '' then notify('Usage: /airhold [select]', 0xFFB000); return end
    missions.set_override('AREA')
    director.fire('CMD_HOLD')
end

-- /airsearch: искать цель в последней известной позиции
function M.air_search()
    if not can_command() then return end
    if not target.has_target() then notify('No assigned target. Use /airtarget <id>.', 0xFFB000); return end
    local snap = target.get()
    if snap and snap.observed then notify('The target is in view right now.', 0xFFB000); return end
    missions.set_override(nil)
    target.restart_search()
    missions.announce_search_again()
    director.fire('CMD_SEARCH')
end

-- Аварийное завершение извне (shutdown / перезагрузка ESO).
function M.shutdown(reason)
    if active then hard = hard or reason or 'shutdown' end
    selection.cancel()
    radio.flush()
    renderer.stop(reason or 'shutdown')
end

function M.is_active() return active end

function M.init()
    director.set_validity(function() return not cancel_flag and not hard end, function() return not hard end)
    director.init()
    -- реплики идут в субтитры; если рисование недоступно, откат в чат
    radio.set_sink(function(speaker, text, dur)
        if not subtitles.show(speaker, text, dur) then chat_sink(speaker, text) end
    end, subtitles.clear)
    radio.set_click(function() -- переиспользуем щелчки рации ESO, если они загружены
        local t = rawget(_G, 'radioClicks')
        if type(t) ~= 'table' or #t == 0 then return end
        local s = t[math.random(#t)]
        local mod = require 'moonloader'
        if s and mod and mod.audiostream_state then setAudioStreamState(s, mod.audiostream_state.PLAY) end
    end)
    sampRegisterChatCommand('requestair', M.request)
    sampRegisterChatCommand('cancelair', M.cancel)
    sampRegisterChatCommand('airtarget', M.air_target)
    sampRegisterChatCommand('airhold', M.air_hold)
    sampRegisterChatCommand('airsearch', M.air_search)
    target.install_hooks()
end

return M
