-- air_support/mission/vehicle_pursuit.lua  (разд. 5.1 ТЗ)
-- Сопровождение транспорта: позиция позади и сбоку от направления движения на безопасной
-- дистанции, медленное «плавание» стороны и высоты, скорость подстраивается под цель.
-- Точка берётся из снимка цели: без контакта это замороженная last_known, а не живые координаты.
local cfg     = require 'air_support.config'
local terrain = require 'air_support.aircraft.terrain'

local M = {}
M.__index = M

local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

function M.new()
    return setmetatable({ t0 = os.clock(), phase = math.random() * 6.28, dir = nil }, M)
end

function M:step(c)
    local t, h = c.target, c.heli
    local p = t.pos or t.last_known
    if not p then return nil end
    local vel = t.vel or { vx = 0, vy = 0, speed = 0 }
    local sp = vel.speed or 0
    if sp > 2.0 then
        self.dir = { vel.vx / sp, vel.vy / sp }
    elseif not self.dir then -- стоим и направления ещё не знаем: берём от вертолёта к цели
        local dx, dy = p.x - h.x, p.y - h.y
        local l = math.max(1.0, math.sqrt(dx * dx + dy * dy))
        self.dir = { dx / l, dy / l }
    end
    local dx, dy = self.dir[1], self.dir[2]
    local k = os.clock() - self.t0
    local side = math.sin(k * 0.12 + self.phase) * cfg.follow_side
    local gx = p.x - dx * cfg.follow_distance - dy * side
    local gy = p.y - dy * cfg.follow_distance + dx * side
    local ground = terrain.ground_z(gx, gy, p.z + 300.0) or p.z
    local agl = cfg.min_altitude + (cfg.vehicle_agl_hi - cfg.min_altitude) * (0.5 + 0.5 * math.sin(k * 0.07 + self.phase))
    local gz = math.min(cfg.ceiling_z, math.max(ground, p.z) + agl)
    local dist = terrain.dist2d(h.x, h.y, p.x, p.y)
    local want = (sp + (dist - cfg.follow_distance) * 0.15) * cfg.speed_unit_scale
    if dist > 300 then want = cfg.max_speed end
    want = clamp(want, cfg.min_speed, cfg.max_speed)
    return { x = gx, y = gy, z = gz, speed = want, radius = cfg.waypoint_radius, pass = true }
end

return M
