-- air_support/selection.lua
-- Выбор точки наблюдения мышью (разд. 6 ТЗ). run() блокирующая, только из lua_thread.
-- Левый клик подтверждает допустимую точку, ESC или правая кнопка отменяют, недопустимая
-- точка не принимается и объясняется. Выход из режима (курсор, блокировка управления, маркер)
-- гарантирован при любом исходе, в том числе при shutdown (реестр cleanup).
local cfg      = require 'air_support.config'
local log      = require 'air_support.logger'
local cleanup  = require 'air_support.cleanup'
local terrain  = require 'air_support.aircraft.terrain'
local planner  = require 'air_support.aircraft.route_planner'
local entity   = require 'air_support.aircraft.entity'
local marker   = require 'air_support.hud.selection_marker'

local M = {}
local active = false
local VK_LBUTTON, VK_RBUTTON, VK_ESCAPE = 0x01, 0x02, 0x1B

-- ---------------- луч из курсора ----------------
local function have(name) return type(rawget(_G, name)) == 'function' end

function M.available()
    for _, n in ipairs({ 'showCursor', 'getCursorPos', 'getActiveCameraCoordinates', 'processLineOfSight',
        'isKeyJustPressed', 'getScreenResolution' }) do
        if not have(n) then return false, n end
    end
    return true
end

-- Возвращает ox,oy,oz (камера) и fx,fy,fz (дальняя точка луча) или nil.
function M.cursor_ray(method)
    method = method or cfg.cursor_ray_method
    local range = cfg.select_max_range * 1.25
    local sw, sh = getScreenResolution()
    local mx, my = getCursorPos()
    if not mx then mx, my = sw * 0.5, sh * 0.5 end
    local cx, cy, cz = getActiveCameraCoordinates()
    if not cx then return nil end

    if method == 'api' and have('convertScreenCoordsToWorld3D') then
        local ok, fx, fy, fz = pcall(convertScreenCoordsToWorld3D, mx, my, range)
        if ok and type(fx) == 'number' then return cx, cy, cz, fx, fy, fz end
    end

    -- расчёт как в ESO: направление камеры + FOV из памяти игры
    if not have('getActiveCameraPointAt') then return nil end
    local lx, ly, lz = getActiveCameraPointAt()
    local fwx, fwy, fwz = lx - cx, ly - cy, lz - cz
    local fl = math.sqrt(fwx * fwx + fwy * fwy + fwz * fwz)
    if fl < 0.001 then return nil end
    fwx, fwy, fwz = fwx / fl, fwy / fl, fwz / fl

    local fovDeg = 70.0
    if have('readMemory') and have('representIntAsFloat') then
        local okm, raw = pcall(readMemory, 0xB6F03C, 4, false)
        if okm and raw then
            local okf, v = pcall(representIntAsFloat, raw)
            if okf and type(v) == 'number' and v > 1.0 and v < 179.0 then fovDeg = v end
        end
    end
    local tanV = math.tan(math.rad(fovDeg) * 0.5)
    local tanH = tanV * (sw / sh)
    local ndcX = (mx / sw) * 2.0 - 1.0
    local ndcY = -((my / sh) * 2.0 - 1.0)

    local rx, ry = fwy, -fwx
    local rl = math.sqrt(rx * rx + ry * ry)
    if rl < 0.001 then rx, ry = 1.0, 0.0 else rx, ry = rx / rl, ry / rl end
    local ux = ry * fwz
    local uy = -rx * fwz
    local uz = rx * fwy - ry * fwx

    local dx = fwx + rx * ndcX * tanH + ux * ndcY * tanV
    local dy = fwy + ry * ndcX * tanH + uy * ndcY * tanV
    local dz = fwz + 0.0 * ndcX * tanH + uz * ndcY * tanV
    local dl = math.sqrt(dx * dx + dy * dy + dz * dz)
    if dl < 0.001 then return nil end
    dx, dy, dz = dx / dl, dy / dl, dz / dl
    return cx, cy, cz, cx + dx * range, cy + dy * range, cz + dz * range
end

-- Формат colpoint зависит от сборки MoonLoader: принимаем pos={x,y,z}, {x,y,z} и {x=,y=,z=}.
local function extract_hit(col)
    if type(col) ~= 'table' then return nil end
    local p = col.pos or col.position or col
    if type(p) ~= 'table' then return nil end
    local x, y, z = p[1] or p.x, p[2] or p.y, p[3] or p.z
    if type(x) == 'number' and type(y) == 'number' and type(z) == 'number' then return x, y, z end
    return nil
end

-- Запасной вариант без colpoint: идём по лучу шагом и ловим пересечение с поверхностью.
local function march(ox, oy, oz, fx, fy, fz)
    local dx, dy, dz = fx - ox, fy - oy, fz - oz
    local len = math.sqrt(dx * dx + dy * dy + dz * dz)
    if len < 1 then return nil end
    dx, dy, dz = dx / len, dy / len, dz / len
    local step, prev = 6.0, 0.0
    local t = step
    while t <= len do
        local x, y, z = ox + dx * t, oy + dy * t, oz + dz * t
        local gz = terrain.ground_z(x, y, z + 1.0)
        if gz and z <= gz then
            local lo, hi = prev, t
            for _ = 1, 8 do
                local mid = (lo + hi) * 0.5
                local mx, my, mz = ox + dx * mid, oy + dy * mid, oz + dz * mid
                local g = terrain.ground_z(mx, my, mz + 1.0)
                if g and mz <= g then hi = mid else lo = mid end
            end
            local x2, y2 = ox + dx * hi, oy + dy * hi
            return x2, y2, terrain.ground_z(x2, y2, oz + dz * hi + 1.0) or (oz + dz * hi)
        end
        prev, t = t, t + step
    end
    return nil
end

-- Точка поверхности под курсором: x,y,z или nil, причина.
function M.pick_point(method)
    local ox, oy, oz, fx, fy, fz = M.cursor_ray(method)
    if not ox then return nil, 'no_ray' end
    local ok, hit, col = pcall(processLineOfSight, ox, oy, oz, fx, fy, fz, true, false, false, true, false, false, false, false)
    if ok and hit then
        local x, y, z = extract_hit(col)
        if x then return x, y, z end
    end
    local x, y, z = march(ox, oy, oz, fx, fy, fz)
    if x then return x, y, z end
    return nil, 'no_surface'
end

-- ---------------- проверка точки (разд. 6.3 ТЗ) ----------------
-- Возвращает true или false, причина.
function M.validate(x, y, z)
    if type(x) ~= 'number' then return false, 'no surface under the cursor' end
    local lim = cfg.select_world_limit
    if math.abs(x) > lim or math.abs(y) > lim or z < -50 or z > 1500 then return false, 'outside the playable area' end
    if terrain.operator_interior() ~= 0 then return false, 'not available while you are inside an interior' end
    local cx, cy, cz = terrain.camera()
    if terrain.dist3d(cx, cy, cz, x, y, z) > cfg.select_max_range then return false, 'too far from you' end
    -- сверху должно быть свободно: под мостом, тоннелем или навесом воздушное наблюдение невозможно
    if planner.los(x, y, z + 1.5, x, y, z + cfg.select_overhead) then
        return false, 'covered area (tunnel, bridge or overhang)'
    end
    -- если вертолёт уже в воздухе, до точки должен существовать безопасный маршрут
    local h = entity.snapshot()
    if h then
        local gz = terrain.ground_z(x, y, z + 300.0) or z
        local alt = math.max(gz, z) + (cfg.min_altitude + cfg.max_altitude) * 0.5
        local full = terrain.dist3d(h.x, h.y, h.z, x, y, alt) + 1.0 -- проверяем весь путь, не только ближний участок
        local path = planner.plan(h.x, h.y, h.z, x, y, math.min(cfg.ceiling_z, alt), full)
        if not path then return false, 'no safe route to this point' end
    end
    return true
end

-- ---------------- режим выбора ----------------
local saved_cam -- {h, v} сырые значения камеры, чтобы не «дёрнуть» её при выходе (приём ESO)

local function enter()
    if have('showCursor') then pcall(showCursor, true) end
    if have('lockPlayerControl') then pcall(lockPlayerControl, true) end
    if have('readMemory') then
        local ok1, h = pcall(readMemory, 0xB6F258, 4, false)
        local ok2, v = pcall(readMemory, 0xB6F250, 4, false)
        saved_cam = (ok1 and ok2) and { h, v } or nil
    end
end

local function leave()
    if have('readMemory') and have('writeMemory') then
        local ok1, h = pcall(readMemory, 0xB6F258, 4, false)
        local ok2, v = pcall(readMemory, 0xB6F250, 4, false)
        if ok1 and ok2 then saved_cam = { h, v } end
    end
    if have('showCursor') then pcall(showCursor, false) end
    if saved_cam and have('writeMemory') then
        pcall(writeMemory, 0xB6F258, 4, saved_cam[1], false)
        pcall(writeMemory, 0xB6F250, 4, saved_cam[2], false)
    end
    if have('lockPlayerControl') then pcall(lockPlayerControl, false) end
    saved_cam = nil
    marker.hide()
end

local function exit_mode(reason)
    if not active then return end
    active = false
    leave()
    cleanup.unregister('selection')
    log.debug('selection closed (%s)', tostring(reason))
end

function M.is_active() return active end

-- opts: abort() -> bool, timeout (сек). Возвращает:
--   'ok', x, y, z | 'cancelled' | 'timeout' | 'aborted' | nil, причина
function M.run(opts)
    opts = opts or {}
    if active then return nil, 'busy' end
    local avail, missing = M.available()
    if not avail then return nil, 'api missing: ' .. tostring(missing) end

    active = true
    cleanup.register('selection', function(reason) exit_mode(reason or 'cleanup') end)
    enter()
    local t0 = os.clock()
    local last_msg = -1e9
    local result, rx, ry, rz = nil, nil, nil, nil
    local ok_run, err = pcall(function()
        while true do
            wait(0)
            if opts.abort and opts.abort() then result = 'aborted'; return end
            if not active then result = 'aborted'; return end -- закрыто снаружи (shutdown)
            if cfg.select_timeout and os.clock() - t0 > (opts.timeout or cfg.select_timeout) then result = 'timeout'; return end

            local typing = (have('sampIsChatInputActive') and sampIsChatInputActive())
                or (have('isSampfuncsConsoleActive') and isSampfuncsConsoleActive())
            if not typing then
                if isKeyJustPressed(VK_ESCAPE) or isKeyJustPressed(VK_RBUTTON) then result = 'cancelled'; return end
            end

            local x, y, z = M.pick_point()
            local valid, why = false, 'no surface under the cursor'
            if x then
                valid, why = M.validate(x, y, z)
                marker.show(x, y, z, valid)
            end
            marker.draw()

            if not typing and isKeyJustPressed(VK_LBUTTON) then
                if x and valid then result, rx, ry, rz = 'ok', x, y, z; return end
                local now = os.clock()
                if now - last_msg > 1.5 then
                    last_msg = now
                    if have('sampAddChatMessage') then
                        pcall(sampAddChatMessage, '[AIR] Cannot observe this point: ' .. tostring(why) .. '. Choose another.', 0xFFB000)
                    end
                end
            end
        end
    end)
    exit_mode(ok_run and result or 'error')
    if not ok_run then
        log.err('selection crashed: %s', tostring(err))
        return nil, 'error'
    end
    return result, rx, ry, rz
end

-- закрыть режим из другого потока (/cancelair, shutdown)
function M.cancel() exit_mode('cancel') end

return M
