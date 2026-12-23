-- air_support/aircraft/presence.lua
-- Появление вертолёта вне поля зрения, прибытие к району и уход (разд. 9 ТЗ).
-- Функции arrive/leave блокирующие: вызывать только из lua_thread.
local cfg     = require 'air_support.config'
local log     = require 'air_support.logger'
local entity  = require 'air_support.aircraft.entity'
local flight  = require 'air_support.aircraft.flight'
local terrain = require 'air_support.aircraft.terrain'

local M = {}

local function rnd(a, b) return a + math.random() * (b - a) end

-- Динамический выбор точки появления: вне экрана и достаточно далеко от камеры.
-- Возвращает x, y, z, угол (от центра района) и признак, что точка действительно вне поля зрения.
function M.pick_spawn(cx, cy, cz)
    local camx, camy, camz = terrain.camera()
    local best, best_d
    for _ = 1, cfg.spawn_attempts do
        local ang = math.random() * 2 * math.pi
        local d = rnd(cfg.spawn_min, cfg.spawn_max)
        local x, y = cx + math.cos(ang) * d, cy + math.sin(ang) * d
        local gz = terrain.ground_z(x, y, cz + 300.0) or cz
        local z = math.min(cfg.ceiling_z, math.max(gz, cz) + cfg.min_altitude + rnd(0, 30))
        local cd = terrain.dist3d(camx, camy, camz, x, y, z)
        if cd >= cfg.spawn_min * 0.8 and not terrain.is_visible(x, y, z, 15.0) then
            return x, y, z, ang, true
        end
        if not best_d or cd > best_d then best, best_d = { x, y, z, ang }, cd end
    end
    log.warn('spawn: no hidden point found, using farthest')
    return best[1], best[2], best[3], best[4], false
end

-- Создать вертолёт и довести его до точки наблюдения у района (cx, cy).
-- opts.abort() -> bool. Возвращает 'arrived' | 'timeout' | 'aborted' | 'lost' | nil, причина.
function M.arrive(cx, cy, cz, opts)
    opts = opts or {}
    local sx, sy, sz, ang, hidden = M.pick_spawn(cx, cy, cz)
    local heading = math.deg(math.atan2(cx - sx, cy - sy)) % 360
    local ok, why = entity.spawn(sx, sy, sz, heading)
    if not ok then return nil, why end
    log.debug('arrive: spawned %.0fm from area, hidden=%s', terrain.dist2d(sx, sy, cx, cy), tostring(hidden))
    if opts.on_spawn then pcall(opts.on_spawn) end

    -- точка наблюдения: на радиусе патруля со стороны подлёта, на средней высоте
    local gx = cx + math.cos(ang) * cfg.patrol_radius
    local gy = cy + math.sin(ang) * cfg.patrol_radius
    local gground = terrain.ground_z(gx, gy, cz + 300.0) or cz
    local gz = math.min(cfg.ceiling_z, math.max(gground, cz) + (cfg.min_altitude + cfg.max_altitude) * 0.5)

    local res = flight.fly_to(gx, gy, gz, {
        speed = cfg.cruise_speed, radius = cfg.arrival_radius,
        timeout = cfg.arrival_timeout, abort = opts.abort, on_tick = opts.on_tick,
    })
    return res
end

-- Уход: уйти от камеры, набрать высоту, и только когда вертолёт далеко и вне поля
-- зрения (или вышло время), удалить сущности. Возвращает 'left' | 'aborted' | 'lost'.
function M.leave(opts)
    opts = opts or {}
    local s = entity.snapshot()
    if not s then return 'lost' end
    local camx, camy = terrain.camera()
    local dx, dy = s.x - camx, s.y - camy
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 1.0 then dx, dy, len = math.cos(s.heading), math.sin(s.heading), 1.0 end
    dx, dy = dx / len, dy / len
    local tx, ty = s.x + dx * cfg.leave_distance, s.y + dy * cfg.leave_distance
    local tz = math.min(cfg.ceiling_z, s.z + 40.0)
    log.info('leave: heading away from camera')

    local function gone()
        local p = entity.snapshot()
        if not p then return true end
        local cx0, cy0, cz0 = terrain.camera()
        return terrain.dist3d(cx0, cy0, cz0, p.x, p.y, p.z) > cfg.leave_distance * 0.6
            and not terrain.is_visible(p.x, p.y, p.z, 15.0)
    end

    local res = flight.fly_to(tx, ty, tz, {
        speed = cfg.cruise_speed, radius = 60.0, pass = true,
        timeout = cfg.leave_timeout, abort = opts.abort,
        on_tick = function() return gone() end,
    })
    if res == 'aborted' then return 'aborted' end
    if res == 'lost' then return 'lost' end

    -- дождаться, пока вертолёт не будет виден (но не бесконечно)
    local t0 = os.clock()
    while entity.is_alive() and not gone() and os.clock() - t0 < 30 do
        if opts.abort and opts.abort() then return 'aborted' end
        wait(500)
    end
    flight.clear()
    entity.destroy('left_area')
    return 'left'
end

return M
