-- air_support/probe.lua
-- Пробы Этапа 0: проверка того, что реально доступно в вашей сборке
-- MoonLoader/SAMPFUNCS. Результаты пишутся в moonloader.log и в чат.
-- Намеренно НЕ используются функции, дающие позицию игрока вне стриминга:
-- по ТЗ вертолёт не должен знать координаты цели без визуального контакта.
local cfg     = require 'air_support.config'
local log     = require 'air_support.logger'
local entity  = require 'air_support.aircraft.entity'
local cleanup = require 'air_support.cleanup'
local flight  = require 'air_support.aircraft.flight'
local orbit   = require 'air_support.aircraft.orbit'
local presence = require 'air_support.aircraft.presence'
local terrain = require 'air_support.aircraft.terrain'

local M = {}
local running, abort = false, false

local function fmt1(v) return v and string.format('%.1f', v) or 'nil' end

-- ---------------- /airdbg heli ----------------
local function run_heli_test()
    local px, py, pz = getCharCoordinates(PLAYER_PED)
    local ang = math.random() * math.pi * 2
    local d = cfg.probe_spawn_distance
    local sx, sy, sz = px + math.cos(ang) * d, py + math.sin(ang) * d, pz + cfg.probe_altitude
    local heading = math.deg(math.atan2(px - sx, py - sy)) % 360 -- грубо: носом к игроку

    log.info('heli: spawn %.0fm away, alt +%.0f', d, cfg.probe_altitude)
    local ok, why = entity.spawn(sx, sy, sz, heading)
    if not ok then log.err('heli: spawn failed: %s', tostring(why)); return end

    local tx, ty, tz = px, py, pz + cfg.probe_altitude
    log.info('heli: goto result=%s', tostring(entity.goto_coords(tx, ty, tz, cfg.probe_speed)))

    local t0, arrived = os.clock(), false
    while not abort and os.clock() - t0 < cfg.probe_duration do
        wait(cfg.probe_log_interval)
        local s = entity.snapshot()
        if not s then log.warn('heli: lost (destroyed/dead)'); return end
        local pxn, pyn, pzn = getCharCoordinates(PLAYER_PED)
        local d2 = math.sqrt((s.x - pxn) ^ 2 + (s.y - pyn) ^ 2)
        -- пробуем визуальный контакт лучом вертолёт -> игрок (здания и объекты)
        local hit = processLineOfSight(s.x, s.y, s.z, pxn, pyn, pzn + 0.8, true, false, false, true, false, false, false, false)
        local engine = 'n/a'
        local car = entity.handles()
        if car and type(isCarEngineOn) == 'function' then
            local okE, on = pcall(isCarEngineOn, car); engine = okE and tostring(on) or 'err'
        end
        log.info('heli: t=%.0fs dist2d=%s alt=%s spd=%s los_clear=%s engine_on=%s',
            os.clock() - t0, fmt1(d2), fmt1(s.z - pzn), fmt1(s.speed), tostring(not hit), engine)
        if not arrived and d2 < 60 then arrived = true; log.info('heli: arrived in %.0fs', os.clock() - t0) end
    end
    log.info('heli: test end (arrived=%s)', tostring(arrived))
end

-- общий запуск пробы в потоке: один активный сценарий, гарантированная очистка
local function start(name, fn)
    if running then log.warn('probe already running'); return end
    running, abort = true, false
    cleanup.register('probe', function() abort = true end)
    lua_thread.create(function()
        local ok, err = pcall(fn)
        if not ok then log.err('%s probe crashed: %s', name, tostring(err)) end
        flight.clear()
        entity.destroy(name .. '_end')
        cleanup.unregister('probe')
        running = false
    end)
end

function M.heli() start('heli', run_heli_test) end

-- ---------------- /airdbg flight ----------------
-- Полный сценарий Этапа 2: появление вне видимости -> прибытие -> облёт района -> уход.
local function run_flight_test()
    local cx, cy, cz = getCharCoordinates(PLAYER_PED)
    local last_log = 0
    local function tick(status, plan)
        local now = os.clock()
        if now - last_log < 2.0 then return false end
        last_log = now
        local snap = entity.snapshot()
        if not snap then return false end
        local px, py, pz = getCharCoordinates(PLAYER_PED)
        local _, _, nwp, cmd = flight.status()
        log.info('flight: %s/%s wp=%d dist2d=%s alt=%s spd=%s cmd=%s vis=%s', status, plan, nwp,
            fmt1(terrain.dist2d(snap.x, snap.y, px, py)), fmt1(snap.z - pz), fmt1(snap.speed), fmt1(cmd),
            tostring(terrain.is_visible(snap.x, snap.y, snap.z, 15.0)))
        return false
    end
    local function aborted() return abort end

    local res, why = presence.arrive(cx, cy, cz, { abort = aborted, on_tick = tick })
    log.info('flight: arrive result = %s', tostring(res or why))
    if res ~= 'arrived' then return end

    local orb = orbit.new(cx, cy, cz)
    local t0 = os.clock()
    while not abort and os.clock() - t0 < cfg.probe_duration do
        local x, y, z = orb:next()
        local r = flight.fly_to(x, y, z, { speed = cfg.cruise_speed * 0.7, radius = cfg.waypoint_radius * 1.5,
            pass = true, timeout = 40, abort = aborted, on_tick = tick })
        if r == 'lost' or r == 'aborted' then log.info('flight: orbit ended (%s)', r); return end
        if r == 'timeout' then orb:reverse() end -- застряли у препятствия: сменить направление
    end
    log.info('flight: leave result = %s', tostring(presence.leave({ abort = aborted })))
end

function M.flight() start('flight', run_flight_test) end

-- ---------------- /airdbg los ----------------
-- Как далеко «видит» коллизия: горизонтальные лучи в 8 направлениях на высоте камеры.
-- Если на 300-500 м лучи ничего не находят даже в городе, коллизия далеко не подгружена.
function M.los()
    local x, y, z = getCharCoordinates(PLAYER_PED)
    z = z + 20.0
    local parts = {}
    for i = 0, 7 do
        local a = i * math.pi / 4
        local hitd = 'none'
        for _, d in ipairs({ 50, 100, 150, 200, 300, 400, 500 }) do
            local hit = processLineOfSight(x, y, z, x + math.cos(a) * d, y + math.sin(a) * d, z,
                true, false, false, true, false, false, false, false)
            if hit then hitd = tostring(d); break end
        end
        parts[#parts + 1] = string.format('%d:%s', i * 45, hitd)
    end
    log.info('los: first-hit distance by bearing(deg): %s', table.concat(parts, ' '))
end

-- ---------------- /airdbg ray ----------------
-- Центр экрана -> луч в мир. Проверяет доступность API и формат результата.
function M.ray()
    local selection = require 'air_support.selection'
    local okA, missing = selection.available()
    if not okA then log.err('ray: api missing: %s', tostring(missing)); return end
    local pts = {}
    for _, method in ipairs({ 'manual', 'api' }) do
        local ox, oy, oz, fx, fy, fz = selection.cursor_ray(method)
        if not ox then
            log.warn('ray[%s]: no ray (api missing?)', method)
        else
            local hit, col = processLineOfSight(ox, oy, oz, fx, fy, fz, true, false, false, true, false, false, false, false)
            local keys = {}
            if type(col) == 'table' then
                for k, v in pairs(col) do keys[#keys + 1] = tostring(k) .. ':' .. type(v) end
                table.sort(keys)
            end
            local x, y, z = selection.pick_point(method)
            pts[method] = x and { x, y, z } or nil
            log.info('ray[%s]: hit=%s pick=%s,%s,%s colpoint={%s}', method, tostring(hit), fmt1(x), fmt1(y), fmt1(z), table.concat(keys, ' '))
        end
    end
    if pts.manual and pts.api then
        log.info('ray: manual vs api differ by %.1f m (small = both fine)', terrain.dist3d(pts.manual[1], pts.manual[2], pts.manual[3], pts.api[1], pts.api[2], pts.api[3]))
    end
    log.info('ray: move the cursor with /airdbg select to see the live marker')
end

-- ---------------- /airdbg select ----------------
-- Проверка режима выбора без вызова вертолёта: курсор, маркер, клик, ESC.
function M.select()
    local selection = require 'air_support.selection'
    if running then log.warn('probe already running'); return end
    running = true
    lua_thread.create(function()
        local res, x, y, z = selection.run({})
        log.info('select: result=%s pos=%s,%s,%s', tostring(res), fmt1(x), fmt1(y), fmt1(z))
        running = false
    end)
end

-- ---------------- /airdbg hud ----------------
-- Предпросмотр индикатора направления: стрелка делает круг вокруг вращающихся лопастей.
function M.hud()
    local directional = require 'air_support.hud.directional'
    local renderer = require 'air_support.hud.renderer'
    local manager = require 'air_support.dispatch.manager'
    local dur = 12.0
    renderer.start()
    directional.demo(dur)
    log.info('hud: indicator demo for %.0f s (position: indicator_x/indicator_y in config.lua)', dur)
    lua_thread.create(function()
        wait(math.floor(dur * 1000) + 500)
        if not manager.is_active() then renderer.stop('demo_end') end
    end)
end

-- ---------------- /airdbg sub ----------------
-- Предпросмотр субтитров: короткая, длинная и подряд идущие реплики.
function M.sub()
    local subtitles = require 'air_support.dispatch.subtitles'
    local renderer = require 'air_support.hud.renderer'
    local manager = require 'air_support.dispatch.manager'
    if not subtitles.available() then log.err('sub: render API for text is missing'); return end
    renderer.start()
    lua_thread.create(function()
        subtitles.show('DISPATCH', 'Air support request received. Stand by.', 3.0); wait(3600)
        subtitles.show('PILOT', "We've got visual. Maintaining observation.", 3.0); wait(3600)
        subtitles.show('PILOT', 'This is a deliberately long line to check word wrapping: the air unit is orbiting the last known position of the subject and will keep the area under observation until further notice.', 6.0); wait(6600)
        if not manager.is_active() then renderer.stop('sub_end') end
    end)
end

-- ---------------- /airdbg voice ----------------
--   /airdbg voice            сводка и замечания по пакам
--   /airdbg voice check      полный отчёт в moonloader.log (опечатки, пустые слоты, отсутствующие звуки)
--   /airdbg voice list       события и число фраз по говорящим (в moonloader.log)
--   /airdbg voice say ID     проиграть событие сейчас (субтитры и звук), например: /airdbg voice say STATE_ON_SCENE
--   /airdbg voice reload     перечитать voice/*.lua с диска без перезапуска игры
function M.voice(arg)
    local library = require 'air_support.voice.library'
    local director = require 'air_support.voice.director'
    local radio = require 'air_support.dispatch.radio'
    local renderer = require 'air_support.hud.renderer'
    local manager = require 'air_support.dispatch.manager'
    local sub, rest = (arg or ''):match('^%s*(%S*)%s*(.-)%s*$')
    sub = (sub or ''):lower()

    local function summary()
        local st = library.stats()
        local packs, off = library.packs()
        log.info('voice: паки [%s]%s; событий %d, фраз %d (заглушек %d, настоящих %d), со звуком %d (файлов нет: %d); ошибок %d, замечаний %d',
            table.concat(packs, ','), #off > 0 and (' выкл: ' .. table.concat(off, ',')) or '', st.events, st.phrases, st.stubs,
            st.real, st.with_audio, st.missing_audio, st.errors, st.warnings)
    end

    if sub == '' then
        summary()
    elseif sub == 'reload' then
        library.reload(); director.reset(); summary()
    elseif sub == 'check' then
        summary()
        for _, i in ipairs(library.issues()) do print(string.format('[AirSupport][voice][%s] %s', i.level, i.msg)) end
        local order, events = library.events()
        local empty = {}
        for _, id in ipairs(order) do
            local def = events[id]
            if def.enabled ~= false and not library.playable(id, true) then empty[#empty + 1] = id end
        end
        print('[AirSupport][voice] события без единой фразы: ' .. (#empty > 0 and table.concat(empty, ', ') or 'нет'))
        log.info('voice: отчёт записан в moonloader.log')
    elseif sub == 'list' then
        local order, events = library.events()
        local speakers = {}
        for sp in pairs(library.speakers()) do speakers[#speakers + 1] = sp end
        table.sort(speakers)
        for _, id in ipairs(order) do
            local def = events[id]
            local cnt = {}
            for _, sp in ipairs(speakers) do
                local all, real = #library.phrases(id, sp, true), #library.phrases(id, sp, false)
                cnt[#cnt + 1] = string.format('%s %d(%d)', sp, all, real)
            end
            print(string.format('[AirSupport][voice] %-30s %s grp=%s  %s', id, def.enabled == false and 'OFF' or 'on ', tostring(def.group), table.concat(cnt, '  ')))
        end
        log.info('voice: список событий в moonloader.log (число фраз, в скобках настоящих)')
    elseif sub == 'say' then
        if rest == '' then log.warn('voice: укажите событие, например /airdbg voice say STATE_ON_SCENE'); return end
        local ok, why = director.preview(rest)
        if not ok then log.warn('voice: %s не проиграно: %s', rest, tostring(why)); return end
        if manager.is_active() then return end -- во время вызова радио крутится само
        renderer.start()
        lua_thread.create(function()
            local t0 = os.clock()
            repeat wait(100); radio.update() until radio.idle() or os.clock() - t0 > 40
            wait(600)
            if not manager.is_active() then renderer.stop('voice_say_end') end
        end)
    else
        log.info('usage: /airdbg voice | check | list | say <EVENT> | reload')
    end
end

-- ---------------- /airdbg players ----------------
-- Что клиент знает о игроках в стриме. Попросите знакомого зайти в интерьер /
-- сесть в машину и повторите, чтобы увидеть, какие поля меняются.
function M.players()
    if type(sampGetMaxPlayerId) ~= 'function' then log.err('players: sampfuncs missing'); return end
    local shown = 0
    for id = 0, sampGetMaxPlayerId(false) do
        if sampIsPlayerConnected(id) then
            local okH, ped = sampGetCharHandleBySampPlayerId(id)
            if okH and ped and doesCharExist(ped) and shown < 12 then
                shown = shown + 1
                local interior = 'n/a'
                if type(getCharActiveInterior) == 'function' then
                    local ok, v = pcall(getCharActiveInterior, ped)
                    interior = ok and tostring(v) or 'err'
                end
                local x, y, z = getCharCoordinates(ped)
                log.info('players: id=%d streamed=yes incar=%s interior=%s pos=%s,%s,%s',
                    id, tostring(isCharInAnyCar(ped)), interior, fmt1(x), fmt1(y), fmt1(z))
            end
        end
    end
    log.info('players: streamed shown=%d', shown)
end

-- ---------------- /airdbg self ----------------
function M.self()
    local interior = 'n/a'
    if type(getActiveInterior) == 'function' then
        local ok, v = pcall(getActiveInterior); interior = ok and tostring(v) or 'err'
    end
    log.info('self: interior=%s samp=%s', interior, tostring(isSampLoaded and isSampLoaded()))
    -- список API, на которые рассчитывает ТЗ
    local need = { 'createCar', 'createCharInsideCar', 'carGotoCoordinates', 'setCarCruiseSpeed',
        'setHeliBladesFullSpeed', 'processLineOfSight', 'convertScreenCoordsToWorld3D',
        'getActiveCameraCoordinates', 'loadAudioStream', 'setAudioStreamVolume',
        'getCharActiveInterior', 'sampGetCharHandleBySampPlayerId', 'sampGetPlayerNickname',
        'switchCarEngine', 'isCarEngineOn', 'doesFileExist', 'getAudioStreamLength', 'releaseAudioStream' }
    local missing = {}
    for _, n in ipairs(need) do
        if type(rawget(_G, n)) ~= 'function' then missing[#missing + 1] = n end
    end
    log.info('self: missing api = %s', #missing > 0 and table.concat(missing, ', ') or 'none')
end

function M.stop() abort = true end

return M
