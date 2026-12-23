-- air_support/mission/search.lua  (разд. 5.5 ТЗ)
-- Поиск потерянной цели вокруг ПОСЛЕДНЕЙ достоверной позиции со сдвигом по последнему
-- направлению движения. Радиус поиска растёт со временем. Живые координаты не используются.
local cfg     = require 'air_support.config'
local orbit   = require 'air_support.aircraft.orbit'
local terrain = require 'air_support.aircraft.terrain'

local M = {}
M.__index = M

function M.new(center, name)
    local self = setmetatable({}, M)
    self.name = name or 'SEARCH'
    self.t0 = os.clock()
    self.base = center
    self.orb = orbit.new(center[1], center[2], center[3], { radius = 60.0, agl = cfg.max_altitude })
    self.wp, self.wp_t = nil, 0
    return self
end

function M:step(c)
    local h, t = c.heli, c.target
    local lk = t and t.last_known
    local now = os.clock()
    local el = now - self.t0
    local cx, cy, cz = self.base[1], self.base[2], self.base[3]
    if lk then
        cx, cy, cz = lk.x, lk.y, lk.z
        local since = t.lost_since and (now - t.lost_since) or el
        local sp = lk.speed or 0
        local shift = math.min(since, 25.0) * sp * 0.6 -- предположение о движении после потери
        if sp > 2 then
            cx = cx + lk.vx / sp * shift
            cy = cy + lk.vy / sp * shift
        end
    end
    self.orb.cx, self.orb.cy = cx, cy
    self.orb.ground = terrain.ground_z(cx, cy, cz + 300.0) or cz
    self.orb.radius = math.min(cfg.search_radius, 60.0 + 3.0 * el)
    if not self.wp or now - self.wp_t > 25
        or terrain.dist3d(h.x, h.y, h.z, self.wp[1], self.wp[2], self.wp[3]) < cfg.waypoint_radius * 1.5 then
        local x, y, z = self.orb:next()
        self.wp, self.wp_t = { x, y, z }, now
    end
    return { x = self.wp[1], y = self.wp[2], z = self.wp[3], speed = cfg.cruise_speed * 0.8,
        radius = cfg.waypoint_radius * 1.5, pass = true }
end

return M
