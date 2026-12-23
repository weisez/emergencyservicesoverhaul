-- air_support/hud/selection_marker.lua
-- Маркер выбора точки (разд. 13.2 ТЗ): кольцо на поверхности + столбик. Рисуется только пока
-- активен режим выбора. Кольцо проецируется точка за точкой, высота каждой точки берётся с
-- поверхности, поэтому маркер ложится на склоны и крыши. Цвет: зелёный допустимо, красный нет.
-- Не зависит от Directional Indicator (Этап 6).
local cfg     = require 'air_support.config'
local terrain = require 'air_support.aircraft.terrain'

local M = {}
local vis = false
local px, py, pz, valid = 0, 0, 0, true
local sx, sy, sz, have_smooth = 0, 0, 0, false

local SEGMENTS = 24
local GREEN, RED = 0xDD33FF66, 0xDDFF4444

function M.show(x, y, z, is_valid)
    px, py, pz, valid = x, y, z, is_valid and true or false
    vis = true
    -- плавное следование за курсором; при резком скачке (первый кадр, дальний прыжок) прыгаем сразу
    if not have_smooth or terrain.dist3d(sx, sy, sz, x, y, z) > 150 then
        sx, sy, sz, have_smooth = x, y, z, true
    else
        local k = cfg.marker_smooth
        sx, sy, sz = sx + (x - sx) * k, sy + (y - sy) * k, sz + (z - sz) * k
    end
end

function M.hide() vis, have_smooth = false, false end
function M.is_visible() return vis end
function M.position() return sx, sy, sz, valid end

local function project(x, y, z)
    local f = rawget(_G, 'convert3DCoordsToScreen')
    if type(f) ~= 'function' then return nil end
    local vis_f = rawget(_G, 'isPointOnScreen')
    if type(vis_f) == 'function' and not vis_f(x, y, z, 0.0) then return nil end
    local ok, a, b = pcall(f, x, y, z)
    if ok and type(a) == 'number' and type(b) == 'number' then return a, b end
    return nil
end

-- Вызывать каждый кадр, пока режим выбора активен.
function M.draw()
    if not vis then return end
    local line = rawget(_G, 'renderDrawLine')
    if type(line) ~= 'function' then return end
    local col = valid and GREEN or RED
    local r = cfg.marker_radius
    local pts = {}
    for i = 0, SEGMENTS do
        local a = i / SEGMENTS * 2 * math.pi
        local x, y = sx + math.cos(a) * r, sy + math.sin(a) * r
        local z = (terrain.ground_z(x, y, sz + 6.0) or sz) + 0.25
        pts[i] = { project(x, y, z) }
    end
    for i = 1, SEGMENTS do
        local a, b = pts[i - 1], pts[i]
        if a[1] and b[1] then pcall(line, a[1], a[2], b[1], b[2], 2.0, col) end
    end
    local c0x, c0y = project(sx, sy, sz + 0.3)
    local c1x, c1y = project(sx, sy, sz + 12.0)
    if c0x and c1x then pcall(line, c0x, c0y, c1x, c1y, 2.0, col) end
end

return M
