-- air_support/target/manager.lua
-- Трекер назначенной цели (разд. 7 ТЗ). Три разных понятия:
--   Primary Target     - игрок, назначенный оператором (T.id)
--   Observed Target    - T.observed: есть устойчивый визуальный контакт
--   Last Known Position- T.last_known: обновляется ТОЛЬКО пока контакт есть
-- ЖЁСТКОЕ ПРАВИЛО: без визуального контакта snapshot.pos == nil, а last_known заморожена.
-- Смерть и отключение фиксируются только по подтверждению (событие SA-MP или устойчивое
-- состояние), стрим-аут никогда не трактуется как смерть/отключение.
local cfg     = require 'air_support.config'
local log     = require 'air_support.logger'
local planner = require 'air_support.aircraft.route_planner'
local terrain = require 'air_support.aircraft.terrain'

local M = {}

-- Названия состояний цели (разд. 7.2 и 17.3 ТЗ), для логов и отладки
M.STATES = { 'AVAILABLE', 'IN_VEHICLE', 'ON_FOOT', 'STATIONARY', 'MOVING', 'IN_INTERIOR',
    'VISUAL_LOST', 'STREAMED_OUT', 'DISCONNECTED', 'DEAD', 'UNKNOWN' }

local T = nil       -- текущая цель
local ended = nil   -- {reason, last_known} после смерти/отключения, забирается take_ended()

local function get_ped(id)
    local f = rawget(_G, 'sampGetCharHandleBySampPlayerId')
    if type(f) ~= 'function' then return nil end
    local okc, ok, ped = pcall(f, id)
    if okc and ok and ped and doesCharExist(ped) then return ped end
    return nil
end

local function still_connected(id, nick)
    local f = rawget(_G, 'sampIsPlayerConnected')
    if type(f) ~= 'function' then return true end
    local okc, c = pcall(f, id)
    if not (okc and c) then return false end
    local g = rawget(_G, 'sampGetPlayerNickname')
    if nick and type(g) == 'function' then -- ID мог перейти к другому игроку
        local okn, n = pcall(g, id)
        if okn and n and n ~= nick then return false end
    end
    return true
end

local function pcall_num(fn, ...)
    if type(fn) ~= 'function' then return nil end
    local ok, v = pcall(fn, ...)
    if ok and type(v) == 'number' then return v end
    return nil
end

-- ---------------- назначение ----------------
function M.assign(id)
    local nick
    local g = rawget(_G, 'sampGetPlayerNickname')
    if type(g) == 'function' then
        local ok, n = pcall(g, id)
        if ok then nick = n end
    end
    T = {
        id = id, nick = nick, assigned_at = os.clock(),
        observed = false, ever_seen = false, raw = false,
        vis_t = 0, blind_t = 0, last_ray = -1e9, ray_ok = false,
        live = nil, last_known = nil, lost_since = nil, lost_cause = nil,
        streamed = false, in_vehicle = false, car = nil, last_car = nil,
        stationary = false, still_t = 0,
        dead_t = 0, conn_t = 0, dead_confirmed = false, quit_confirmed = false,
        probable_interior = false, occupants = 0, last_scan = -1e9,
    }
    ended = nil
    log.debug('target assigned: id=%d nick=%s', id, tostring(nick))
    return true
end

function M.clear(reason)
    if T then log.debug('target cleared (%s)', tostring(reason)) end
    T, ended = nil, nil
end

function M.id() return T and T.id or nil end
function M.has_target() return T ~= nil end

function M.take_ended()
    local e = ended
    ended = nil
    return e
end

-- «Искать заново»: перезапустить таймер поиска (команда /airsearch)
function M.restart_search()
    if T and not T.observed then T.lost_since = os.clock(); return true end
    return false
end

-- Подтверждения из событий SA-MP (см. install_hooks)
function M.notify_death(id) if T and T.id == id then T.dead_confirmed = true end end
function M.notify_quit(id) if T and T.id == id then T.quit_confirmed = true end end

local function finish(reason)
    ended = { reason = reason, last_known = T and T.last_known or nil, id = T and T.id or nil }
    log.debug('target ended: %s', reason)
    T = nil
end

-- ---------------- снимок состояния ----------------
function M.get()
    if not T then return nil end
    local lk = T.last_known
    local pos
    if T.observed then
        local p = (T.raw and T.live) or lk
        if p then pos = { x = p.x, y = p.y, z = p.z } end
    end
    local src = (T.observed and T.raw and T.live) or lk
    local snap = {
        id = T.id, nick = T.nick, observed = T.observed, live = T.observed and T.raw or false,
        pos = pos, -- nil, если контакта нет
        vel = src and { vx = src.vx, vy = src.vy, speed = src.speed } or nil,
        last_known = lk and { x = lk.x, y = lk.y, z = lk.z, vx = lk.vx, vy = lk.vy, speed = lk.speed,
            in_vehicle = lk.in_vehicle, t = lk.t } or nil,
        lost_since = T.lost_since, lost_cause = T.lost_cause, assigned_at = T.assigned_at,
        occupants = T.occupants, ever_seen = T.ever_seen,
        flags = {
            in_vehicle = T.ever_seen and T.in_vehicle or false,
            on_foot = T.ever_seen and not T.in_vehicle or false,
            stationary = T.stationary, moving = T.ever_seen and not T.stationary or false,
            probable_interior = T.probable_interior,
            visual_lost = T.ever_seen and not T.observed, streamed_out = not T.streamed,
        },
    }
    return snap
end

-- Список состояний в терминах ТЗ (для логов)
function M.states()
    if not T then return { 'UNKNOWN' } end
    local s = {}
    if T.observed then
        s[#s + 1] = T.in_vehicle and 'IN_VEHICLE' or 'ON_FOOT'
        s[#s + 1] = T.stationary and 'STATIONARY' or 'MOVING'
    elseif T.ever_seen then
        s[#s + 1] = 'VISUAL_LOST'
        if not T.streamed then s[#s + 1] = 'STREAMED_OUT' end
        if T.probable_interior then s[#s + 1] = 'IN_INTERIOR' end
    else
        s[#s + 1] = T.streamed and 'AVAILABLE' or 'UNKNOWN'
    end
    return s
end

-- ---------------- обновление ----------------
-- heli: {x,y,z} вертолёта (или nil, если вертолёта ещё нет); ctx.suspended: оператор в интерьере.
-- Возвращает список событий {name=..., data=...}.
function M.update(dt, heli, ctx)
    ctx = ctx or {}
    if not T then return {} end
    local ev = {}
    local function emit(name, data) ev[#ev + 1] = { name = name, data = data } end
    local now = os.clock()

    -- 1) отключение: подтверждение события или устойчивое отсутствие игрока
    if T.quit_confirmed then emit('DISCONNECTED'); finish('DISCONNECTED'); return ev end
    if not still_connected(T.id, T.nick) then
        T.conn_t = T.conn_t + dt
        if T.conn_t >= cfg.disconnect_confirm then emit('DISCONNECTED'); finish('DISCONNECTED'); return ev end
    else
        T.conn_t = 0
    end
    -- 2) смерть: событие убийства (работает и вне стрима) или устойчиво мёртвый пед в стриме
    if T.dead_confirmed then emit('DEAD'); finish('DEAD'); return ev end

    -- оператор в интерьере: весь мир выпадает из стрима, выводов о цели не делаем
    if ctx.suspended then T.raw = false; return ev end

    local ped = get_ped(T.id)
    T.streamed = ped ~= nil
    local x, y, z, dead
    if ped then
        x, y, z = getCharCoordinates(ped)
        dead = isCharDead(ped)
        if dead then
            T.dead_t = T.dead_t + dt
            if T.dead_t >= cfg.dead_confirm then emit('DEAD'); finish('DEAD'); return ev end
        else
            T.dead_t = 0
        end
    else
        T.dead_t = 0
    end

    -- 3) сырая видимость: цель в стриме, в пределах дальности, луч от вертолёта не перекрыт
    local raw = false
    if ped and heli and not dead then
        local d = terrain.dist3d(heli.x, heli.y, heli.z, x, y, z)
        if d > cfg.visual_range then
            T.ray_ok, T.last_ray = false, now
        elseif now - T.last_ray >= cfg.visual_check_interval then
            T.last_ray = now
            T.ray_ok = not planner.los(heli.x, heli.y, heli.z, x, y, z + 0.8)
        end
        raw = T.ray_ok and d <= cfg.visual_range
    end
    T.raw = raw

    if raw then
        T.blind_t = 0
        T.vis_t = T.vis_t + dt
        if not T.observed and T.vis_t >= cfg.reacquire_after then
            T.observed = true
            local first = not T.ever_seen
            T.ever_seen = true
            T.probable_interior, T.lost_since, T.lost_cause = false, nil, nil
            T.live = nil -- скорость считаем заново, старая точка устарела
            emit(first and 'VISUAL' or 'REACQUIRED')
        end
    else
        T.vis_t = 0
        if T.observed then
            T.blind_t = T.blind_t + dt
            local grace = T.streamed and cfg.los_grace or cfg.stream_grace
            if T.blind_t >= grace then
                T.observed = false
                T.lost_since = now
                T.lost_cause = T.streamed and 'blocked' or 'streamed_out'
                local lk = T.last_known
                if cfg.interior_inference and T.lost_cause == 'streamed_out' and lk and not lk.in_vehicle then
                    -- пропал из стрима, хотя оператор близко: вероятно, ушёл в интерьер/другой мир
                    local ox, oy = getCharCoordinates(PLAYER_PED)
                    if terrain.dist2d(ox, oy, lk.x, lk.y) < cfg.stream_distance_estimate * 0.6 then
                        T.probable_interior = true
                    end
                end
                emit('LOST', { cause = T.lost_cause, interior = T.probable_interior })
                if T.probable_interior then emit('INTERIOR_PROBABLE') end
            end
        end
    end

    -- 4) живой образец и last_known: ТОЛЬКО при контакте
    if T.observed and raw then
        local prev = T.live
        local vx, vy = 0.0, 0.0
        if prev and now - prev.t > 0.04 then
            local dts = now - prev.t
            vx = prev.vx * 0.5 + ((x - prev.x) / dts) * 0.5
            vy = prev.vy * 0.5 + ((y - prev.y) / dts) * 0.5
        end
        local speed = math.sqrt(vx * vx + vy * vy)
        local in_car = isCharInAnyCar(ped) and true or false
        local car
        if in_car then
            local f = rawget(_G, 'storeCarCharIsInNoSave')
            if type(f) == 'function' then local ok, c = pcall(f, ped); if ok then car = c end end
        end
        T.live = { x = x, y = y, z = z, vx = vx, vy = vy, speed = speed, t = now, in_vehicle = in_car }
        T.last_known = T.live

        -- смена типа передвижения
        if T.ever_seen and prev then
            if in_car and not T.in_vehicle then
                if T.last_car and car and car ~= T.last_car then emit('NEW_VEHICLE') else emit('IN_VEHICLE') end
            elseif not in_car and T.in_vehicle then
                emit('ON_FOOT', { companions = math.max(0, T.occupants - 1) })
            elseif in_car and car and T.car and car ~= T.car then
                emit('NEW_VEHICLE')
            end
        end
        T.in_vehicle, T.car = in_car, car
        if car then T.last_car = car end

        -- стоит / движется
        if speed < cfg.stationary_speed then T.still_t = T.still_t + dt else T.still_t = 0 end
        local stat = T.still_t >= cfg.stationary_time
        if stat ~= T.stationary then
            T.stationary = stat
            emit(stat and 'STATIONARY' or 'MOVING')
        end

        -- пассажиры: просто считаем, никого автоматически не назначаем
        if in_car and car and now - T.last_scan >= cfg.occupant_scan_interval then
            T.last_scan = now
            T.occupants = M._count_occupants(car)
        end
    end
    return ev
end

function M._count_occupants(car)
    local maxf = rawget(_G, 'sampGetMaxPlayerId')
    if type(maxf) ~= 'function' then return 1 end
    local okm, maxid = pcall(maxf, false)
    if not okm or type(maxid) ~= 'number' then return 1 end
    local n = 0
    local store = rawget(_G, 'storeCarCharIsInNoSave')
    for id = 0, math.min(maxid, 1003) do
        local p = get_ped(id)
        if p and isCharInAnyCar(p) and type(store) == 'function' then
            local ok, c = pcall(store, p)
            if ok and c == car then n = n + 1 end
        end
    end
    return math.max(n, 1)
end

-- События SA-MP подключаем цепочкой: чужие обработчики (ESO) продолжают работать.
local installed = false
function M.install_hooks()
    if installed then return true end
    local ok, sampev = pcall(require, 'samp.events')
    if not ok or type(sampev) ~= 'table' then log.warn('samp.events unavailable, polling only'); return false end
    local function chain(name, fn)
        local old = sampev[name]
        sampev[name] = function(...)
            pcall(fn, ...)
            if old then return old(...) end
        end
    end
    chain('onPlayerDeathNotification', function(killerId, killedId) M.notify_death(killedId) end)
    chain('onPlayerQuit', function(playerId) M.notify_quit(playerId) end)
    installed = true
    return true
end

return M
