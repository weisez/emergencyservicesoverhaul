-- air_support/mission/area_surveillance.lua
-- Наблюдение за территорией (разд. 5.3 ТЗ), шаговая версия: step() возвращает цель полёта,
-- блокирующих циклов нет. Центр меняется на лету (set_center), вертолёт не пересоздаётся.
local cfg     = require 'air_support.config'
local orbit   = require 'air_support.aircraft.orbit'
local terrain = require 'air_support.aircraft.terrain'

local M = {}
M.__index = M

function M.new(center, opts)
    opts = opts or {}
    local self = setmetatable({}, M)
    self.orb = orbit.new(center[1], center[2], center[3], { radius = opts.radius })
    self.name = opts.name or 'AREA_SURVEILLANCE'
    self.wp, self.wp_t, self.legs = nil, 0, 0
    return self
end

function M:set_center(x, y, z)
    self.orb = orbit.new(x, y, z, { dir = self.orb.dir, radius = self.orb.radius })
    self.wp = nil
end

function M:step(c)
    local h, now = c.heli, os.clock()
    local expired = self.wp and now - self.wp_t > 40
    if not self.wp or expired
        or terrain.dist3d(h.x, h.y, h.z, self.wp[1], self.wp[2], self.wp[3]) < cfg.waypoint_radius * 1.5 then
        if expired then self.orb:reverse() end
        self.legs = self.legs + 1
        if self.legs % 8 == 0 and math.random() < 0.5 then self.orb:reverse() end
        local x, y, z = self.orb:next()
        self.wp, self.wp_t = { x, y, z }, now
    end
    return { x = self.wp[1], y = self.wp[2], z = self.wp[3], speed = cfg.cruise_speed * 0.7,
        radius = cfg.waypoint_radius * 1.5, pass = true }
end

return M
