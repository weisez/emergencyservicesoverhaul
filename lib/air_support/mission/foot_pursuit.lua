-- air_support/mission/foot_pursuit.lua  (разд. 5.2 ТЗ)
-- Сопровождение пешей цели: повышенная высота, позиция сбоку/позади движения, никогда не
-- «над головой». Если цель остановилась, вертолёт кружит вокруг неё (наблюдение за районом).
local cfg     = require 'air_support.config'
local orbit   = require 'air_support.aircraft.orbit'
local terrain = require 'air_support.aircraft.terrain'

local M = {}
M.__index = M

function M.new()
    return setmetatable({ t0 = os.clock(), phase = math.random() * 6.28, orb = nil, wp = nil, wp_t = 0 }, M)
end

function M:step(c)
    local t, h = c.target, c.heli
    local p = t.pos or t.last_known
    if not p then return nil end
    local vel = t.vel or { vx = 0, vy = 0, speed = 0 }
    local sp = vel.speed or 0
    local k = os.clock() - self.t0

    if sp < 1.5 then -- стоит: облёт по кругу вокруг цели
        if not self.orb then
            self.orb = orbit.new(p.x, p.y, p.z, { radius = cfg.foot_radius, agl = cfg.foot_altitude })
        end
        self.orb.cx, self.orb.cy = p.x, p.y
        local now = os.clock()
        if not self.wp or now - self.wp_t > 30
            or terrain.dist3d(h.x, h.y, h.z, self.wp[1], self.wp[2], self.wp[3]) < cfg.waypoint_radius * 1.5 then
            local x, y, z = self.orb:next()
            self.wp, self.wp_t = { x, y, z }, now
        end
        return { x = self.wp[1], y = self.wp[2], z = self.wp[3], speed = cfg.cruise_speed * 0.5,
            radius = cfg.waypoint_radius * 1.5, pass = true }
    end

    self.orb, self.wp = nil, nil
    local dx, dy = vel.vx / sp, vel.vy / sp
    local side = math.sin(k * 0.1 + self.phase) * cfg.follow_side
    local back = cfg.foot_radius * 0.8
    local gx = p.x - dx * back - dy * side
    local gy = p.y - dy * back + dx * side
    local ground = terrain.ground_z(gx, gy, p.z + 300.0) or p.z
    local gz = math.min(cfg.ceiling_z, math.max(ground, p.z) + cfg.foot_altitude)
    local want = math.max(cfg.min_speed, math.min(cfg.cruise_speed * 0.6, (sp + 6.0) * cfg.speed_unit_scale))
    return { x = gx, y = gy, z = gz, speed = want, radius = cfg.waypoint_radius, pass = true }
end

return M
