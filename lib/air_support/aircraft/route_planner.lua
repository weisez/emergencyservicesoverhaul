-- air_support/aircraft/route_planner.lua
-- Проверка трассы лучами и построение обхода: прямо -> набор высоты -> боковой объезд.
-- Если безопасного маршрута нет, plan() возвращает nil, а вызывающий переходит в зависание.
-- ВАЖНО [проверить /airdbg los]: коллизия мира подгружена только вокруг игрока, поэтому
-- далёкие здания луч может «не видеть». Поэтому проверяется только ближний участок (lookahead).
local cfg = require 'air_support.config'

local M = {}

-- Заменяемо в тестах. Возвращает true, если луч упёрся в препятствие.
function M.los(x1, y1, z1, x2, y2, z2)
    local hit = processLineOfSight(x1, y1, z1, x2, y2, z2, true, false, false, true, false, false, false, false)
    return hit and true or false
end

-- Трасса от A до B заблокирована? Проверяется до lookahead метров от A.
function M.segment_blocked(x1, y1, z1, x2, y2, z2, clear, lookahead)
    clear = clear or cfg.clearance
    lookahead = lookahead or cfg.lookahead
    local dx, dy, dz = x2 - x1, y2 - y1, z2 - z1
    local len = math.sqrt(dx * dx + dy * dy + dz * dz)
    if len < 0.5 then return false end
    if len > lookahead then
        local k = lookahead / len
        x2, y2, z2 = x1 + dx * k, y1 + dy * k, z1 + dz * k
        dx, dy = x2 - x1, y2 - y1
    end
    if M.los(x1, y1, z1, x2, y2, z2) then return true end
    local hl = math.sqrt(dx * dx + dy * dy)
    if hl > 0.01 then
        local px, py = -dy / hl * clear, dx / hl * clear
        if M.los(x1 + px, y1 + py, z1, x2 + px, y2 + py, z2) then return true end
        if M.los(x1 - px, y1 - py, z1, x2 - px, y2 - py, z2) then return true end
    end
    local vz = clear * 0.6
    if M.los(x1, y1, z1 + vz, x2, y2, z2 + vz) then return true end
    if M.los(x1, y1, z1 - vz, x2, y2, z2 - vz) then return true end
    return false
end

local CLIMB_STEPS = { 30, 60, 100, 150, 220 }
local LATERAL = { 60, 120, 200, 300 }

-- Возвращает (список точек {x,y,z} без стартовой, вид) или nil.
-- lookahead: на какую длину проверять трассу (по умолчанию cfg.lookahead; для проверки
-- выбранной точки передаётся полная длина).
function M.plan(fx, fy, fz, gx, gy, gz, lookahead)
    local function blocked(x1, y1, z1, x2, y2, z2)
        return M.segment_blocked(x1, y1, z1, x2, y2, z2, nil, lookahead)
    end

    if not blocked(fx, fy, fz, gx, gy, gz) then
        return { { gx, gy, gz } }, 'direct'
    end

    -- 1) подняться над препятствием: вверх на месте, перелёт, спуск к цели
    local base = math.max(fz, gz)
    for _, step in ipairs(CLIMB_STEPS) do
        local zc = base + step
        if zc <= cfg.ceiling_z
            and not blocked(fx, fy, fz, fx, fy, zc)
            and not blocked(fx, fy, zc, gx, gy, zc)
            and not blocked(gx, gy, zc, gx, gy, gz) then
            return { { fx, fy, zc }, { gx, gy, zc }, { gx, gy, gz } }, 'climb'
        end
    end

    -- 2) объехать сбоку
    local mx, my = (fx + gx) * 0.5, (fy + gy) * 0.5
    local dx, dy = gx - fx, gy - fy
    local len = math.sqrt(dx * dx + dy * dy)
    if len > 1.0 then
        local px, py = -dy / len, dx / len
        local mz = (fz + gz) * 0.5
        for _, d in ipairs(LATERAL) do
            for _, side in ipairs({ 1, -1 }) do
                local wx, wy = mx + px * d * side, my + py * d * side
                if not blocked(fx, fy, fz, wx, wy, mz) and not blocked(wx, wy, mz, gx, gy, gz) then
                    return { { wx, wy, mz }, { gx, gy, gz } }, 'lateral'
                end
            end
        end
    end

    return nil, 'blocked'
end

return M
