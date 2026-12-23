-- air_support/aircraft/orbit.lua
-- Генератор точек патруля вокруг центра: овал со случайным наклоном, «дышащим» радиусом
-- и плавными колебаниями высоты. Направление можно менять (reverse).
local cfg     = require 'air_support.config'
local terrain = require 'air_support.aircraft.terrain'

local M = {}
M.__index = M

local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

function M.new(cx, cy, cz, opts)
    opts = opts or {}
    local self = setmetatable({}, M)
    self.cx, self.cy = cx, cy
    self.radius = opts.radius or cfg.patrol_radius
    self.agl = opts.agl or (cfg.min_altitude + cfg.max_altitude) * 0.5
    self.dir = opts.dir or (math.random() < 0.5 and 1 or -1)
    self.angle = opts.angle or math.random() * 2 * math.pi
    self.ellipse = opts.ellipse or (0.7 + math.random() * 0.25)
    self.rot = math.random() * math.pi
    self.k = 0
    self.ground = terrain.ground_z(cx, cy, cz + 300.0) or cz
    return self
end

function M:reverse() self.dir = -self.dir end

-- Следующая точка маршрута: x, y, z
function M:next()
    self.k = self.k + 1
    self.angle = self.angle + self.dir * math.rad(cfg.orbit_step_deg)
    local r = self.radius * (1.0 + 0.12 * math.sin(self.k * 0.9))
    local ex, ey = math.cos(self.angle) * r, math.sin(self.angle) * r * self.ellipse
    local c, s = math.cos(self.rot), math.sin(self.rot)
    local x = self.cx + ex * c - ey * s
    local y = self.cy + ex * s + ey * c
    local agl = clamp(self.agl + (cfg.max_altitude - cfg.min_altitude) * 0.3 * math.sin(self.k * 0.35),
        cfg.min_altitude, cfg.max_altitude)
    -- не ныряем, если рельеф под точкой ниже центра; над крышами поднимаемся выше
    local gz = terrain.ground_z(x, y, self.ground + 300.0) or self.ground
    local z = math.min(cfg.ceiling_z, math.max(gz, self.ground) + agl)
    return x, y, z
end

return M
