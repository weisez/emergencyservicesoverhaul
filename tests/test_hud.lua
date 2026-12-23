-- Тесты Этапа 6: индикатор направления и субтитры. Проверяют НАРИСОВАННОЕ (линии, текст),
-- а не внутренние числа. Запуск: luajit test_hud.lua <корень>
_G.TEST_ROOT = arg and arg[1] or '/home/claude/pkg'
local H = dofile(_G.TEST_ROOT .. '/tests/harness.lua')
local world, samp, pump, count = H.world, H.samp, H.pump, H.count
local fail, real_print = H.fail, H.real_print

local state       = require 'air_support.state'
local radio       = require 'air_support.dispatch.radio'
local manager     = require 'air_support.dispatch.manager'
local entity      = require 'air_support.aircraft.entity'
local flight      = require 'air_support.aircraft.flight'
local target      = require 'air_support.target.manager'
local missions    = require 'air_support.mission.manager'
local directional = require 'air_support.hud.directional'
local subtitles   = require 'air_support.dispatch.subtitles'
local renderer    = require 'air_support.hud.renderer'
local cleanup     = require 'air_support.cleanup'
local cfg         = require 'air_support.config'
local air         = require 'air_support.init'
air.init()

-- ---------- заглушки рисования и камеры ----------
local R, res, look
local function reset_render()
    R = { lines = {}, polys = {}, boxes = {}, texts = {}, released = 0, fonts = 0 }
    res = { 1920, 1080 }
    look = { 0, 1 } -- горизонтальное направление взгляда камеры (север)
end
reset_render()
function getScreenResolution() return res[1], res[2] end
function getActiveCameraPointAt() return H.cam[1] + look[1], H.cam[2] + look[2], H.cam[3] end
function getCharHeading() return 0 end
function renderDrawLine(x1, y1, x2, y2, w, col) R.lines[#R.lines + 1] = { x1, y1, x2, y2, w, col } end
function renderDrawPolygon(x, y, r, n, rot, col) R.polys[#R.polys + 1] = { x, y, r, n, rot, col } end
function renderDrawBox(x, y, w, h, col) R.boxes[#R.boxes + 1] = { x, y, w, h, col } end
function renderCreateFont() R.fonts = R.fonts + 1; return 900 + R.fonts end
function renderReleaseFont() R.released = R.released + 1 end
function renderGetFontDrawTextLength(_, s) return #s * 7 end
function renderGetFontDrawHeight() return 16 end
function renderFontDrawText(f, s, x, y, col) R.texts[#R.texts + 1] = { s, x, y, col } end
-- «экран»: полуугол обзора 40 градусов по горизонтали относительно взгляда камеры
function isPointOnScreen(x, y)
    local fx, fy = look[1], look[2]
    local dx, dy = x - H.cam[1], y - H.cam[2]
    local ang = math.atan2(fx * dy - fy * dx, fx * dx + fy * dy)
    return math.abs(ang) < math.rad(40)
end
function setCam(lx, ly) look = { lx, ly } end

local function rgb(col) return col % 0x1000000 end
local function alpha(col) return math.floor(col / 0x1000000) / 255 end
local function clear_log() R.lines, R.polys, R.boxes, R.texts = {}, {}, {}, {} end

local function fresh()
    air.shutdown('pre'); pump(3)
    H.reset_world(); H.set_threads()
    state.reset(); radio.reset(); entity.destroy('pre'); flight.clear(); target.clear('t'); missions.reset()
    renderer.stop('t'); subtitles.release(); directional.reset(); cleanup.run_all('pre')
    reset_render(); H.cam[1], H.cam[2], H.cam[3] = 0, 0, 10
    samp.dead, samp.interior, samp.streamed, samp.nicks = false, 0, {}, {}
    samp.connected = { [0] = true, [5] = true, [125] = true }
    math.randomseed(41)
end
local function T(name, fn)
    fresh()
    local ok, e = pcall(fn)
    if not ok then fail[#fail + 1] = name .. ': ' .. tostring(e) else real_print('ok   ' .. name) end
end
local function cam_now()
    return { x = H.cam[1], y = H.cam[2], z = H.cam[3], lx = H.cam[1] + look[1], ly = H.cam[2] + look[2], lz = H.cam[3] }
end
local function settle(heli, seconds)
    for _ = 1, math.floor((seconds or 2) / 0.05) do
        pump(0.05)
        directional.update(0.05, heli, heli and cam_now() or nil)
    end
end
-- что нарисовано за один кадр: центр лопастей, его положение на окружности и сторона дуги
local function analyze()
    clear_log(); directional.draw()
    local red, white = {}, {}
    for _, l in ipairs(R.lines) do
        local c = rgb(l[6])
        if c == 0xE23B3B then red[#red + 1] = l elseif c == 0xFFFFFF then white[#white + 1] = l end
    end
    local info = { red = red, white = white, n = #R.lines }
    if #red > 0 then
        info.cx, info.cy = red[1][1], red[1][2]
        local ox, oy = res[1] * cfg.indicator_x, res[2] * cfg.indicator_y
        local dx, dy = info.cx - ox, info.cy - oy
        info.pos_dir = math.deg(math.atan2(dx, -dy)) % 360          -- где виджет на окружности (по часовой от «вверх»)
        info.pos_dist = math.sqrt(dx * dx + dy * dy)                -- расстояние до центра экрана
    end
    if #white > 0 and info.cx then
        local sx, sy = 0, 0
        for _, l in ipairs(white) do sx = sx + (l[1] + l[3]) / 2; sy = sy + (l[2] + l[4]) / 2 end
        sx, sy = sx / #white - info.cx, sy / #white - info.cy
        info.arrow_dir = math.deg(math.atan2(sx, -sy)) % 360         -- сторона дуги относительно лопастей
        info.arrow_dist = math.sqrt(sx * sx + sy * sy)
    end
    return info
end
local function angdiff(a, b) return math.abs((a - b + 180) % 360 - 180) end
local function widget_alpha() return directional.state().widget_a end

-- ---------- индикатор: геометрия ----------
T('H1 bearing: front/right/back/left for every camera facing', function()
    local faces = { N = { 0, 1 }, E = { 1, 0 }, S = { 0, -1 }, W = { -1, 0 } }
    local dirs = { N = { 0, 300 }, E = { 300, 0 }, S = { 0, -300 }, W = { -300, 0 }, NE = { 212, 212 } }
    local want = {
        N = { N = 0, E = 90, S = 180, W = -90, NE = 45 },
        E = { N = -90, E = 0, S = 90, W = 180, NE = -45 },
        S = { N = 180, E = -90, S = 0, W = 90, NE = -135 },
        W = { N = 90, E = 180, S = -90, W = 0, NE = 135 },
    }
    for f, fv in pairs(faces) do
        for d, dv in pairs(dirs) do
            local th = directional.bearing(0, 0, fv[1], fv[2], dv[1], dv[2])
            assert(th, 'nil bearing')
            assert(angdiff(math.deg(th), want[f][d]) < 1.0, string.format('facing %s heli %s: got %.1f want %d', f, d, math.deg(th), want[f][d]))
        end
    end
end)

T('H2 shortest angular difference across the wrap', function()
    local d = directional.angle_diff
    assert(math.abs(math.deg(d(math.rad(350), math.rad(10))) - 20) < 1e-6)
    assert(math.abs(math.deg(d(math.rad(10), math.rad(350))) + 20) < 1e-6)
    assert(math.abs(math.deg(d(0, math.rad(90))) - 90) < 1e-6)
end)

T('H3 the widget sits ON THE RING around the screen centre, toward the helicopter (8 directions)', function()
    local heli_dirs = { { 0, 300, 0 }, { 212, 212, 45 }, { 300, 0, 90 }, { 212, -212, 135 }, { 0, -300, 180 },
        { -212, -212, 225 }, { -300, 0, 270 }, { -212, 212, 315 } }
    for _, hd in ipairs(heli_dirs) do
        directional.reset()
        local heli = { x = hd[1] * 3, y = hd[2] * 3, z = 90 }     -- далеко: точно «не в прямой видимости»
        settle(heli, 2.0)
        local a = analyze()
        assert(a.cx and #a.red >= 4, 'rotor must be drawn')
        assert(angdiff(a.pos_dir, hd[3]) < 4.0, string.format('heli at %d: widget at %.1f deg on the ring', hd[3], a.pos_dir))
        assert(math.abs(a.pos_dist - 1080 * cfg.indicator_radius) < 1.5, 'on the ring, radius ' .. a.pos_dist)
        assert(a.arrow_dir and angdiff(a.arrow_dir, hd[3]) < 6.0, 'crescent outside the rotor, facing the helicopter: ' .. tostring(a.arrow_dir))
        assert(a.arrow_dist > 28 and a.arrow_dist < 42, 'crescent hugs the rotor: ' .. tostring(a.arrow_dist))
    end
end)

T('H4 the widget travels smoothly around the ring when the camera turns a full 360', function()
    local heli = { x = 0, y = 600, z = 90 }
    settle(heli, 1.0)
    local prev, max_step, drawn, hidden = nil, 0, 0, 0
    local seen = {}
    for i = 0, 400 do
        local yaw = i / 400 * 2 * math.pi
        setCam(math.sin(yaw), math.cos(yaw))
        pump(0.05); directional.update(0.05, heli, cam_now())
        local a = analyze()
        if a.pos_dir then
            drawn = drawn + 1
            seen[math.floor(a.pos_dir / 90) % 4] = true
            if prev then max_step = math.max(max_step, angdiff(a.pos_dir, prev)) end
            prev = a.pos_dir
        else
            hidden = hidden + 1                    -- вертолёт перед камерой: виджет скрыт
        end
    end
    assert(drawn > 250 and hidden > 20, 'widget drawn most of the turn, hidden while the heli is in front: ' .. drawn .. '/' .. hidden)
    for q = 0, 3 do assert(seen[q], 'widget visited quadrant ' .. q) end
    assert(max_step < 25, 'smooth travel, max step per frame ' .. max_step)
end)

T('H5 rotor: four blades, rotating, identical length, outline under the colour', function()
    settle({ x = 600, y = 0, z = 90 }, 1.0)
    local a1 = analyze()
    assert(#a1.red == 4, 'four blades, got ' .. #a1.red)
    local len = {}
    for _, l in ipairs(a1.red) do len[#len + 1] = math.sqrt((l[3] - l[1]) ^ 2 + (l[4] - l[2]) ^ 2) end
    for i = 2, 4 do assert(math.abs(len[i] - len[1]) < 0.01, 'equal blades') end
    local ang1 = math.atan2(a1.red[1][4] - a1.red[1][2], a1.red[1][3] - a1.red[1][1])
    pump(0.05); directional.update(0.05, { x = 600, y = 0, z = 90 }, cam_now())
    local a2 = analyze()
    local ang2 = math.atan2(a2.red[1][4] - a2.red[1][2], a2.red[1][3] - a2.red[1][1])
    assert(math.abs(directional.angle_diff(ang1, ang2)) > 0.05, 'blades must rotate between frames')
    local first_red, first_black
    for i, l in ipairs(R.lines) do
        if rgb(l[6]) == 0xE23B3B and not first_red then first_red = i end
        if rgb(l[6]) == 0x000000 and not first_black then first_black = i end
    end
    assert(first_black < first_red, 'outline first, then colour')
end)

-- ---------- индикатор: видимость ----------
T('H6 shown when the helicopter is not directly visible; hidden when it is', function()
    local off = { x = 300, y = 0, z = 90 }          -- справа, вне кадра (камера смотрит на север)
    settle(off, 2.0)
    assert(widget_alpha() > 0.95, 'off-screen: widget shown')
    local on = { x = 0, y = 300, z = 90 }           -- прямо по курсу, чисто
    settle(on, 2.0)
    assert(widget_alpha() < 0.01 and analyze().n == 0, 'directly visible: nothing drawn')
end)

T('H7 occluded or too far counts as not directly visible even when on screen', function()
    local on = { x = 0, y = 300, z = 90 }
    world.boxes = { { -50, 100, 0, 50, 120, 400 } }  -- здание между камерой и вертолётом
    settle(on, 2.0)
    assert(widget_alpha() > 0.95, 'occluded: widget shown, toward the front')
    assert(angdiff(analyze().pos_dir, 0) < 4, 'front = top of the ring')
    world.boxes = {}
    settle(on, 2.0)
    assert(widget_alpha() < 0.01, 'clear again: hidden')
    local far = { x = 0, y = cfg.indicator_visible_range + 200, z = 90 }
    settle(far, 2.0)
    assert(widget_alpha() > 0.95, 'too far: widget shown')
end)

T('H8 edge flicker does not toggle the widget (debounce) but a stable change does', function()
    local on = { x = 0, y = 300, z = 90 }
    settle(on, 2.0)
    assert(widget_alpha() < 0.01)
    local toggles, last = 0, directional.state().vis
    for i = 1, 40 do
        setCam(i % 2 == 0 and 0 or 1, i % 2 == 0 and 1 or 0)
        pump(0.05); directional.update(0.05, on, cam_now())
        if directional.state().vis ~= last then toggles = toggles + 1; last = directional.state().vis end
    end
    assert(toggles == 0, 'flicker must not toggle, toggles=' .. toggles)
    setCam(1, 0)
    settle(on, 1.0)
    assert(directional.state().vis == false and widget_alpha() > 0.95, 'stable change applies')
end)

T('H9 visible_mode dim keeps the dimmed widget on the ring instead of hiding it', function()
    cfg.indicator_visible_mode = 'dim'
    local ok, err = pcall(function()
        settle({ x = 0, y = 300, z = 90 }, 2.0)
        assert(math.abs(widget_alpha() - cfg.indicator_dim_alpha) < 0.02, 'dimmed: ' .. widget_alpha())
        local a = analyze()
        assert(#a.red == 4 and math.abs(a.pos_dist - 1080 * cfg.indicator_radius) < 1.5, 'still on the ring')
    end)
    cfg.indicator_visible_mode = 'hide'
    assert(ok, err)
end)

T('H10 no helicopter: nothing drawn; appears with a fade when it spawns', function()
    settle(nil, 1.0)
    assert(analyze().n == 0)
    local heli = { x = 300, y = 0, z = 90 }
    local seen = {}
    for _ = 1, 8 do pump(0.05); directional.update(0.05, heli, cam_now()); seen[#seen + 1] = widget_alpha() end
    assert(seen[1] > 0 and seen[1] < 0.6, 'starts fading in')
    for i = 2, #seen do assert(seen[i] >= seen[i - 1], 'monotonic fade') end
end)

T('H11 helicopter right above the camera keeps the last direction, no NaN', function()
    settle({ x = 300, y = 0, z = 90 }, 2.0)
    local before = analyze().pos_dir
    settle({ x = 0.5, y = 0.5, z = 90 }, 1.0)
    local a = analyze()
    assert(a.pos_dir and angdiff(a.pos_dir, before) < 3, 'direction kept: ' .. tostring(a.pos_dir) .. ' vs ' .. tostring(before))
    for _, l in ipairs(R.lines) do for i = 1, 4 do assert(l[i] == l[i], 'NaN coordinate') end end
end)

T('H12 resolution: widget size and ring radius scale with the height, centre by fractions, all on screen', function()
    local heli = { x = 300, y = 0, z = 90 }
    settle(heli, 2.0)
    local a1 = analyze()
    local len1 = math.sqrt((a1.red[1][3] - a1.red[1][1]) ^ 2 + (a1.red[1][4] - a1.red[1][2]) ^ 2)
    res = { 1280, 720 }
    directional.reset(); settle(heli, 2.0)
    local a2 = analyze()
    local len2 = math.sqrt((a2.red[1][3] - a2.red[1][1]) ^ 2 + (a2.red[1][4] - a2.red[1][2]) ^ 2)
    assert(math.abs(len2 / len1 - 720 / 1080) < 0.01, 'blade size scales with height: ' .. len2 / len1)
    assert(math.abs(a2.pos_dist - 720 * cfg.indicator_radius) < 1.5, 'ring radius scales: ' .. a2.pos_dist)
    assert(angdiff(a2.pos_dir, 90) < 4)
    for _, l in ipairs(R.lines) do
        for _, p in ipairs({ { l[1], l[2] }, { l[3], l[4] } }) do
            assert(p[1] >= 0 and p[1] <= 1280 and p[2] >= 0 and p[2] <= 720, 'inside the screen')
        end
    end
end)

T('H12b whole widget stays on screen for every direction on a 4:3 and a 21:9 screen', function()
    for _, r in ipairs({ { 1024, 768 }, { 2560, 1080 }, { 800, 600 } }) do
        res = { r[1], r[2] }
        for deg = 0, 345, 15 do
            directional.reset()
            local th = math.rad(deg)
            settle({ x = math.sin(th) * 900, y = math.cos(th) * 900, z = 90 }, 1.5)
            analyze()
            for _, l in ipairs(R.lines) do
                for _, p in ipairs({ { l[1], l[2] }, { l[3], l[4] } }) do
                    assert(p[1] >= 0 and p[1] <= r[1] and p[2] >= 0 and p[2] <= r[2],
                        string.format('%dx%d bearing %d: point %.0f,%.0f off screen', r[1], r[2], deg, p[1], p[2]))
                end
            end
        end
    end
end)

T('H13 camera API missing: the real frame() falls back to the character heading', function()
    local box = H.run_thread(function() return entity.spawn(300, 0, 90, 0) end)
    pump(1); assert(box.r and box.r[1] == true, 'helicopter spawned')
    local gc, gp = getActiveCameraCoordinates, getActiveCameraPointAt
    getActiveCameraCoordinates, getActiveCameraPointAt = nil, nil
    local ok, err = pcall(function()
        directional.reset()
        for _ = 1, 60 do pump(0.05); directional.frame() end
        local a = analyze()
        assert(a.pos_dir, 'widget drawn using the fallback camera')
        assert(angdiff(a.pos_dir, 90) < 8, 'heli is to the east, character faces north: ' .. tostring(a.pos_dir))
    end)
    getActiveCameraCoordinates, getActiveCameraPointAt = gc, gp
    entity.destroy('t')
    assert(ok, err)
end)

T('H14 indicator points at the HELICOPTER, not at the assigned target', function()
    H.add_target(125, -400, 0, 10)                     -- цель на западе
    target.assign(125)
    local heli = { x = 400, y = 0, z = 90 }            -- вертолёт на востоке
    settle(heli, 2.0)
    local a = analyze()
    assert(angdiff(a.pos_dir, 90) < 4, 'must be on the east side (helicopter), got ' .. tostring(a.pos_dir))
end)

T('H15 demo: the widget makes a full circle around the screen', function()
    directional.demo(8.0)
    local quadrants = {}
    for _ = 1, 8 / 0.1 do
        pump(0.1); directional.update(0.1, nil, nil)
        local a = analyze()
        if a.pos_dir then quadrants[math.floor(a.pos_dir / 90) % 4] = true end
    end
    for q = 0, 3 do assert(quadrants[q], 'quadrant ' .. q .. ' never visited') end
end)

-- ---------- субтитры ----------
local function shown_texts() local t = {} for _, x in ipairs(R.texts) do t[#t + 1] = x[1] end return t end
local function sub_frame(sec_step, n)
    for _ = 1, n or 1 do pump(sec_step or 0.05); clear_log(); subtitles.frame() end
end

T('U1 subtitle: bottom centre, speaker on its own line, plate and shadow', function()
    assert(subtitles.show('CREW', "We've got visual. Maintaining observation.", 3.0))
    sub_frame(0.5)
    local t = shown_texts()
    local label_ok, body_ok = false, false
    for _, s in ipairs(t) do
        if s:find('AIR UNIT', 1, true) then label_ok = true end
        if s:find("We've got visual", 1, true) then body_ok = true end
    end
    assert(label_ok and body_ok, 'label and text lines: ' .. table.concat(t, '|'))
    assert(R.texts[1][1] == R.texts[2][1] and rgb(R.texts[1][4]) == 0x000000 and rgb(R.texts[2][4]) ~= 0x000000
        and math.abs(R.texts[1][2] - R.texts[2][2]) == 1, 'shadow (black, offset 1px) then the text itself')
    local b = R.boxes[1]
    assert(b, 'plate drawn')
    assert(math.abs((b[1] + b[3] / 2) - 960) < 1.0, 'plate centred horizontally')
    assert(b[2] + b[4] <= 1080 * cfg.subtitle_bottom + 1 and b[2] > 1080 * 0.5, 'lower part of the screen')
    assert(alpha(b[5]) <= 0.56 and alpha(b[5]) > 0.3, 'translucent plate')
    for _, x in ipairs(R.texts) do assert(x[2] >= b[1] and x[3] >= b[2] and x[3] <= b[2] + b[4], 'text inside plate') end
end)

T('U2 fade in, hold, fade out, then gone', function()
    subtitles.show('DISPATCH', 'Copy, air support cancelled.', 2.0)
    clear_log(); subtitles.frame()                       -- первый кадр в тот же момент, что и show
    assert(subtitles.current() ~= nil, 'a line must survive a frame drawn at the very moment of show()')
    pump(0.05); clear_log(); subtitles.frame()
    local a_start = R.boxes[1] and alpha(R.boxes[1][5]) or 0
    pump(0.5); clear_log(); subtitles.frame()
    local a_mid = alpha(R.boxes[1][5])
    pump(1.35); clear_log(); subtitles.frame()
    local a_end = R.boxes[1] and alpha(R.boxes[1][5]) or 0
    assert(a_start < a_mid, 'fades in: ' .. a_start .. ' -> ' .. a_mid)
    assert(a_end < a_mid, 'fades out near the end')
    pump(0.5); clear_log(); subtitles.frame()
    assert(#R.boxes == 0 and subtitles.current() == nil, 'removed after the duration')
end)

T('U3 long text wraps within the allowed width and stays on screen', function()
    local long = string.rep('the air unit is orbiting the last known position ', 9)
    subtitles.show('CREW', long, 6.0)
    sub_frame(0.5)
    local body = {}
    for _, x in ipairs(R.texts) do
        if x[4] and rgb(x[4]) == 0xFFFFFF then body[#body + 1] = x end
    end
    assert(#body >= 3, 'wrapped into several lines: ' .. #body)
    for _, x in ipairs(body) do assert(#x[1] * 7 <= 1920 * cfg.subtitle_max_width + 1, 'line within max width') end
    local b = R.boxes[1]
    assert(b[1] >= 0 and b[1] + b[3] <= 1920 and b[2] >= 0 and b[2] + b[4] <= 1080, 'plate inside the screen')
    local w = subtitles.wrap(('x'):rep(500), 300, function(s) return #s * 7 end)
    for _, l in ipairs(w) do assert(#l * 7 <= 300, 'overlong word is split') end
end)

T('U4 interruption: clear fades out fast; a new line replaces at once', function()
    subtitles.show('CREW', 'First line.', 5.0)
    sub_frame(0.5)
    subtitles.clear()
    pump(0.05); clear_log(); subtitles.frame()
    assert(#R.boxes == 1 and alpha(R.boxes[1][5]) < 0.55, 'already fading')
    pump(0.2); clear_log(); subtitles.frame()
    assert(#R.boxes == 0, 'gone within the cut fade')
    subtitles.show('CREW', 'Second line.', 5.0); sub_frame(0.3)
    subtitles.show('DISPATCH', 'Third line.', 5.0)
    sub_frame(0.05)
    local t = table.concat(shown_texts(), '|')
    assert(t:find('Third line.', 1, true) and not t:find('Second line.', 1, true), 'replaced immediately')
end)

T('U5 resolution: font and plate scale with the screen', function()
    subtitles.show('CREW', 'Scaling check line.', 5.0); sub_frame(0.5)
    local b1 = R.boxes[1]
    res = { 1280, 720 }
    sub_frame(0.05)
    local b2 = R.boxes[1]
    assert(math.abs((b2[1] + b2[3] / 2) - 640) < 1.0, 'still centred')
    assert(b2[2] + b2[4] <= 720 * cfg.subtitle_bottom + 1, 'bottom anchor scales')
    assert(R.fonts >= 2, 'font recreated for the new size')
end)

T('U6 render API missing: show() reports failure and the chat fallback is used', function()
    local saved = renderCreateFont; renderCreateFont = nil
    assert(subtitles.show('CREW', 'No font available.', 2.0) == false)
    renderCreateFont = saved
    -- через диспетчер: реплика не теряется, уходит в чат
    renderCreateFont = nil
    radio.set_sink(function(sp, tx, dur) if not subtitles.show(sp, tx, dur) then sampAddChatMessage('[AIR] ' .. sp .. ': ' .. tx) end end, subtitles.clear)
    radio.say('STATE_CLEANUP'); pump(3); radio.update()
    renderCreateFont = saved
    local found = false
    for _, m in ipairs(world.chat or {}) do if m:find('DISPATCH:', 1, true) then found = true end end
    assert(found, 'fallback to chat')
end)

T('U7 release frees the font once and later frames draw nothing', function()
    subtitles.show('CREW', 'Release me.', 5.0); sub_frame(0.2)
    subtitles.release()
    assert(R.released == 1, 'released ' .. R.released)
    sub_frame(0.1)
    assert(#R.boxes == 0 and #R.texts == 0)
end)

-- ---------- сквозные ----------
local function run_until(cond, max_s)
    local t = 0
    while t < max_s do pump(0.5); t = t + 0.5; if cond() then return true end end
    return false
end
local function all_text() local t = {} for _, x in ipairs(R.texts) do t[#t + 1] = x[1] end return table.concat(t, '|') end

T('E1 a call shows radio as subtitles in sync, the indicator tracks the real helicopter, and nothing remains afterwards', function()
    -- радио -> субтитры (как в manager.init)
    radio.set_sink(function(sp, tx, dur) if not subtitles.show(sp, tx, dur) then error('subtitles unavailable') end end, subtitles.clear)
    manager.request('')
    assert(renderer.is_running(), 'HUD thread started with the call')
    local seen_dispatch, seen_pilot, arrow_checked = false, false, false
    local t = 0
    while t < 160 and state.get() ~= 'ON_SCENE' do
        pump(0.1); t = t + 0.1
        local snap = entity.snapshot()
        local txt = (function() local x = {} for _, r in ipairs(R.texts) do x[#x + 1] = r[1] end return table.concat(x, '|') end)()
        if txt:find('DISPATCH', 1, true) then seen_dispatch = true end
        if txt:find('AIR UNIT', 1, true) then seen_pilot = true end
        if snap and not arrow_checked and directional.state().widget_a > 0.9 then
            -- сверяем нарисованную стрелку с реальным положением вертолёта
            local cam = cam_now()
            local want = math.deg(directional.bearing(cam.x, cam.y, cam.lx, cam.ly, snap.x, snap.y)) % 360
            local drawn
            for _, l in ipairs(R.lines) do end
            local a = analyze()
            if a.pos_dir then
                assert(angdiff(a.pos_dir, want) < 25, string.format('widget at %.0f vs real bearing %.0f', a.pos_dir, want))
                arrow_checked = true
            end
        end
        clear_log()
    end
    assert(state.get() == 'ON_SCENE', 'never on scene')
    assert(seen_dispatch and seen_pilot, 'subtitles from both dispatch and pilot were drawn')
    assert(arrow_checked, 'indicator was verified against the real helicopter')
    manager.cancel()
    assert(run_until(function() return state.get() == 'IDLE' end, 300), 'stuck ' .. state.get())
    assert(not renderer.is_running(), 'HUD thread stopped')
    assert(R.released >= 1, 'font released')
    clear_log(); pump(2)
    assert(#R.lines == 0 and #R.texts == 0 and #R.boxes == 0, 'nothing drawn after the call')
end)

T('E2 shutdown mid-call stops the HUD at once', function()
    manager.request(''); pump(5)
    assert(renderer.is_running())
    air.shutdown('terminate')
    assert(not renderer.is_running(), 'renderer stopped synchronously')
    clear_log(); pump(1)
    assert(#R.lines == 0 and #R.texts == 0, 'no frames after shutdown')
end)

T('E3 an error in the indicator does not break subtitles or the call; element gets disabled', function()
    radio.set_sink(function(sp, tx, dur) subtitles.show(sp, tx, dur) end, subtitles.clear)
    local gc = getActiveCameraCoordinates
    getActiveCameraCoordinates = function() error('boom') end
    manager.request('')
    assert(run_until(function() return state.get() == 'ON_SCENE' end, 200), 'call must still work: ' .. state.get())
    getActiveCameraCoordinates = gc
    assert(renderer.disabled('directional'), 'indicator disabled after repeated errors')
    assert(not renderer.disabled('subtitles'), 'subtitles unaffected')
    manager.cancel(); run_until(function() return state.get() == 'IDLE' end, 300)
    assert(count(world.cars) == 0)
end)

T('E4 /airdbg hud preview works without a call and cleans up', function()
    local probe = require 'air_support.probe'
    probe.hud()
    assert(renderer.is_running())
    pump(3)
    local a = analyze()
    assert(#a.red == 4 and a.pos_dir and a.arrow_dir, 'rotor and crescent in the demo')
    pump(14)
    assert(not renderer.is_running(), 'preview stops itself')
end)

T('E5 the real dispatcher sink: subtitles when drawing works, chat fallback when it does not', function()
    manager.init()                                       -- ставит настоящий sink диспетчера
    world.chat = {}
    radio.say('STATE_CLEANUP')
    for _ = 1, 40 do                                    -- здесь нет потока вызова: радио и кадр крутим вручную
        pump(0.1); radio.update(); clear_log(); subtitles.frame()
        if #R.texts > 0 then break end
    end
    local drawn = all_text()
    assert(drawn:find('DISPATCH', 1, true) and drawn:find('Air unit', 1, true), 'shown as subtitles: ' .. drawn)
    for _, m in ipairs(world.chat or {}) do assert(not m:find('DISPATCH:', 1, true), 'must not duplicate into chat') end
    radio.reset(); subtitles.release(); clear_log(); world.chat = {}
    local saved = renderCreateFont; renderCreateFont = nil
    radio.say('STATE_REQUESTING'); pump(1); radio.update(); pump(0.2)
    renderCreateFont = saved
    local fell_back = false
    for _, m in ipairs(world.chat or {}) do if m:find('DISPATCH:', 1, true) then fell_back = true end end
    assert(fell_back, 'chat fallback')
end)

if #fail > 0 then real_print('FAIL:\n  ' .. table.concat(fail, '\n  ')); os.exit(1) end
real_print('ALL HUD TESTS PASSED')
