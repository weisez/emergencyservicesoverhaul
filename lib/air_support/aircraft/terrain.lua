-- air_support/aircraft/terrain.lua
-- Тонкие безопасные обёртки над игровым API (высота земли, видимость, камера).
-- Если нужной функции нет, возвращаются консервативные значения.
local M = {}

-- Высота поверхности под точкой (земля или крыша). Возвращает число или nil.
-- Формат результата getGroundZFor3dCoord зависит от сборки MoonLoader: число или (ok, z).
function M.ground_z(x, y, hint)
    local fn = rawget(_G, 'getGroundZFor3dCoord')
    if type(fn) ~= 'function' then return nil end
    local ok, a, b = pcall(fn, x, y, hint or 800.0)
    if not ok then return nil end
    local z
    if type(a) == 'boolean' then
        if a then z = b end
    else
        z = a
    end
    if type(z) ~= 'number' or z ~= z then return nil end
    return z
end

-- Точка видна на экране? Если API нет, считаем «видна»: безопаснее не удалять и не появляться.
function M.is_visible(x, y, z, radius)
    local fn = rawget(_G, 'isPointOnScreen')
    if type(fn) ~= 'function' then return true end
    local ok, v = pcall(fn, x, y, z, radius or 10.0)
    if not ok then return true end
    return v and true or false
end

function M.camera()
    local fn = rawget(_G, 'getActiveCameraCoordinates')
    if type(fn) == 'function' then
        local ok, x, y, z = pcall(fn)
        if ok and type(x) == 'number' then return x, y, z end
    end
    return getCharCoordinates(PLAYER_PED)
end

-- Интерьер оператора (0 = обычный мир). Если API нет, считаем 0.
function M.operator_interior()
    local f = rawget(_G, 'getActiveInterior')
    if type(f) == 'function' then
        local ok, v = pcall(f)
        if ok and type(v) == 'number' then return v end
    end
    f = rawget(_G, 'getCharActiveInterior')
    if type(f) == 'function' then
        local ok, v = pcall(f, PLAYER_PED)
        if ok and type(v) == 'number' then return v end
    end
    return 0
end

function M.dist2d(x1, y1, x2, y2) return math.sqrt((x2 - x1) ^ 2 + (y2 - y1) ^ 2) end
function M.dist3d(x1, y1, z1, x2, y2, z2)
    return math.sqrt((x2 - x1) ^ 2 + (y2 - y1) ^ 2 + (z2 - z1) ^ 2)
end

return M
