-- air_support/hud/directional.lua
-- Индикатор направления на вертолёт (разд. 13.1 ТЗ).
-- Виджет: красные вращающиеся лопасти (крест) и белая дуга-стрелка снаружи от них. Сам виджет
-- ездит по окружности вокруг центра экрана (как индикаторы направления урона) в сторону
-- вертолёта относительно КАМЕРЫ: впереди вверху, справа справа, сзади внизу, остальное по
-- окружности. Показывается, когда вертолёта нет в прямой видимости (за краем экрана, за
-- препятствием или слишком далеко); когда он виден напрямую, виджет скрывается
-- (indicator_visible_mode). Всегда указывает на ВЕРТОЛЁТ, а не на подозреваемого, и не зависит
-- от визуального контакта с целью.
local cfg     = require 'air_support.config'
local log     = require 'air_support.logger'
local terrain = require 'air_support.aircraft.terrain'
local planner = require 'air_support.aircraft.route_planner'
local entity  = require 'air_support.aircraft.entity'

local M = {}

local RED, WHITE, OUTLINE, HUB = 0xE23B3B, 0xFFFFFF, 0x000000, 0xFF7A7A
local TWO_PI = 2 * math.pi

local function new_state()
    return { angle = 0.0, has_angle = false, phase = 0.0, widget_a = 0.0,
        vis = false, vis_raw = false, vis_since = 0.0, last_ray = -1e9, ray_clear = true, demo = nil, last_t = nil }
end
local S = new_state()

function M.reset() S = new_state() end
function M.state() return S end

-- ---------------- математика (чистые функции, покрыты тестами) ----------------
-- Кратчайшая разность углов a -> b в диапазоне [-pi, pi)
function M.angle_diff(a, b) return (b - a + math.pi) % TWO_PI - math.pi end

-- Угол на вертолёт относительно камеры: 0 впереди (вверх), +pi/2 справа, pi сзади (вниз).
-- Только по горизонтали. nil, если вертолёт почти над камерой или камера вырождена.
function M.bearing(cam_x, cam_y, look_x, look_y, tx, ty)
    local fx, fy = look_x - cam_x, look_y - cam_y
    local fl = math.sqrt(fx * fx + fy * fy)
    if fl < 1e-4 then return nil end
    fx, fy = fx / fl, fy / fl
    local rx, ry = fy, -fx -- правый вектор, как в ESO
    local dx, dy = tx - cam_x, ty - cam_y
    if dx * dx + dy * dy < 4.0 then return nil end
    return math.atan2(dx * rx + dy * ry, dx * fx + dy * fy)
end

local function argb(alpha, rgb)
    alpha = math.max(0.0, math.min(1.0, alpha))
    return math.floor(alpha * 255 + 0.5) * 0x1000000 + rgb
end
M._argb = argb

-- ---------------- камера и видимость ----------------
local function camera()
    local gc, gp = rawget(_G, 'getActiveCameraCoordinates'), rawget(_G, 'getActiveCameraPointAt')
    if type(gc) == 'function' and type(gp) == 'function' then
        local cx, cy, cz = gc()
        local lx, ly, lz = gp()
        if type(cx) == 'number' and type(lx) == 'number' then
            return { x = cx, y = cy, z = cz, lx = lx, ly = ly, lz = lz }
        end
    end
    -- запасной вариант: направление взгляда персонажа
    local x, y, z = getCharCoordinates(PLAYER_PED)
    local h = math.rad(getCharHeading(PLAYER_PED))
    return { x = x, y = y, z = z, lx = x - math.sin(h), ly = y + math.cos(h), lz = z }
end

local function on_screen(cam, heli)
    local f = rawget(_G, 'isPointOnScreen')
    if type(f) == 'function' then
        local ok, v = pcall(f, heli.x, heli.y, heli.z, 4.0)
        if ok then return v and true or false end
    end
    local th = M.bearing(cam.x, cam.y, cam.lx, cam.ly, heli.x, heli.y)
    return th ~= nil and math.abs(th) < math.rad(40)
end

-- «Прямая видимость»: в пределах дальности, в кадре и не закрыт препятствием.
function M.directly_visible(cam, heli)
    if terrain.dist3d(cam.x, cam.y, cam.z, heli.x, heli.y, heli.z) > cfg.indicator_visible_range then return false end
    if not on_screen(cam, heli) then return false end
    local now = os.clock()
    if now - S.last_ray >= 0.1 then
        S.last_ray = now
        S.ray_clear = not planner.los(cam.x, cam.y, cam.z, heli.x, heli.y, heli.z)
    end
    return S.ray_clear
end

-- ---------------- обновление ----------------
local function fade(cur, want, dt)
    local step = dt / math.max(0.01, cfg.indicator_fade)
    if want > cur then return math.min(want, cur + step) end
    return math.max(want, cur - step)
end

-- heli: {x,y,z} или nil; cam: результат camera()
function M.update(dt, heli, cam)
    local now = os.clock()
    S.phase = (S.phase + cfg.indicator_spin * dt) % TWO_PI
    local target_angle, want_w = nil, 0.0

    if S.demo and now - S.demo.t0 >= S.demo.dur then S.demo = nil end
    if S.demo then
        target_angle = ((now - S.demo.t0) * math.rad(50)) % TWO_PI
        want_w = 1.0
    elseif heli and cam then
        local th = M.bearing(cam.x, cam.y, cam.lx, cam.ly, heli.x, heli.y)
        if th then target_angle = th end -- над камерой: сохраняем прежнее направление
        local raw = M.directly_visible(cam, heli)
        if raw ~= S.vis_raw then S.vis_raw, S.vis_since = raw, now end
        if S.vis ~= S.vis_raw and now - S.vis_since >= cfg.indicator_debounce then S.vis = S.vis_raw end
        if S.vis then
            want_w = (cfg.indicator_visible_mode == 'dim') and cfg.indicator_dim_alpha or 0.0
        else
            want_w = 1.0
        end
    end

    if target_angle then
        if not S.has_angle then
            S.angle, S.has_angle = target_angle, true
        else
            local d = M.angle_diff(S.angle, target_angle)
            S.angle = (S.angle + d * (1 - math.exp(-cfg.indicator_smooth * dt))) % TWO_PI
        end
    end
    S.widget_a = fade(S.widget_a, want_w, dt)
end

-- ---------------- отрисовка ----------------
local function line(x1, y1, x2, y2, w, col)
    pcall(renderDrawLine, x1, y1, x2, y2, w, col)
end

-- Каждый кадр. Размеры масштабируются по высоте экрана (база 1080), положение задано долями.
function M.draw()
    if S.widget_a <= 0.01 or type(rawget(_G, 'renderDrawLine')) ~= 'function' then return end
    local sw, sh = getScreenResolution()
    local k = (sh / 1080.0) * cfg.indicator_scale
    local ux, uy = math.sin(S.angle), -math.cos(S.angle)         -- направление на вертолёт на экране
    local ring = sh * cfg.indicator_radius
    local cx = sw * cfg.indicator_x + ux * ring                  -- центр лопастей: на окружности
    local cy = sh * cfg.indicator_y + uy * ring
    local wa = S.widget_a

    -- лопасти: четыре, с тёмной обводкой, крутятся
    -- пропорции сняты со скриншота-образца: лопасти ~11 px, дуга на ~13 px от центра и ~0.64 размаха лопастей
    local blade_len, blade_w, outl = 14.0 * k, 5.4 * k, 1.7 * k
    for i = 0, 3 do
        local a = S.phase + i * math.pi / 2
        local ex, ey = cx + math.cos(a) * blade_len, cy + math.sin(a) * blade_len
        line(cx, cy, ex, ey, blade_w + outl * 2, argb(wa * 0.85, OUTLINE))
    end
    for i = 0, 3 do
        local a = S.phase + i * math.pi / 2
        local ex, ey = cx + math.cos(a) * blade_len, cy + math.sin(a) * blade_len
        line(cx, cy, ex, ey, blade_w, argb(wa, RED))
    end
    if type(rawget(_G, 'renderDrawPolygon')) == 'function' then
        pcall(renderDrawPolygon, cx, cy, 3.2 * k, 10, 0.0, argb(wa, HUB))
    end

    -- дуга-стрелка снаружи от лопастей (со стороны вертолёта), как на скриншоте: гладкая арка,
    -- тонкая по краям и толще посередине. Стыки сегментов закрыты маленькими кругами.
    local arc_r = 33.0 * k
    local has_poly = type(rawget(_G, 'renderDrawPolygon')) == 'function'
    local function crescent(half_deg, bulge, w_min, w_max, extra, col)
        local n, px, py, pw = 12, nil, nil, nil
        for j = -n, n do
            local t = j / n
            local a = S.angle + math.rad(half_deg) * t
            local r = arc_r + bulge * (1 - t * t)
            local x, y = cx + math.sin(a) * r, cy - math.cos(a) * r
            local w = w_min + (w_max - w_min) * (1 - t * t) + extra
            if px then line(px, py, x, y, (pw + w) / 2, col) end
            if has_poly then pcall(renderDrawPolygon, x, y, w / 2, 8, 0.0, col) end
            px, py, pw = x, y, w
        end
    end
    crescent(14, 3.8 * k, 1.4 * k, 5.0 * k, 2.6 * k, argb(wa * 0.85, OUTLINE))   -- обводка
    crescent(14, 3.8 * k, 1.4 * k, 5.0 * k, 0.0, argb(wa, WHITE))                -- сама дуга
end

-- Один кадр: данные о вертолёте и камере, обновление, отрисовка.
local last_frame
function M.frame()
    local now = os.clock()
    local dt = math.min(math.max(now - (last_frame or now), 0.0), 0.1)
    last_frame = now
    local h = entity.snapshot()
    M.update(dt, h, h and camera() or nil)
    M.draw()
end

-- Демонстрация: стрелка делает полный круг (для настройки положения и размера)
function M.demo(duration) S.demo = { t0 = os.clock(), dur = duration or 12.0 } end
function M.demo_active() return S.demo ~= nil end

return M
