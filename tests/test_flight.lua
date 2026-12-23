-- Тест Этапа 2 на заглушках с простой кинематикой. Запуск: luajit test_flight.lua
local root = arg and arg[1] or '/home/claude/pkg'
package.path = root .. '/lib/?.lua;' .. root .. '/lib/?/init.lua;' .. package.path

local SIM_DT = 0.05
local now = 0.0
os.clock = function() return now end

local world = { boxes = {}, cars = {}, peds = {}, nextH = 100, models = {}, cmds = {}, log = {} }
local fail = {}
local cam = { 0, 0, 10 }

-- ---- API-заглушки ----
function sampAddChatMessage() end
local real_print = print
print = function() end
function sampRegisterChatCommand(n, f) world.cmds[n] = f end
function requestModel(id) world.models[id] = true end
function hasModelLoaded(id) return world.models[id] end
function markModelAsNoLongerNeeded() end
PLAYER_PED = 1
function getCharCoordinates() return cam[1], cam[2], cam[3] end
function getActiveCameraCoordinates() return cam[1], cam[2], cam[3] end
function getGroundZFor3dCoord() return 0.0 end
function isPointOnScreen(x, y, z) return math.sqrt((x - cam[1]) ^ 2 + (y - cam[2]) ^ 2) < 150 end
function createCar(m, x, y, z)
    world.nextH = world.nextH + 1
    world.cars[world.nextH] = { x = x, y = y, z = z, spd = 0, cruise = 0, h = 0 }
    return world.nextH
end
function doesVehicleExist(h) return world.cars[h] ~= nil end
function setCarHeading(h, a) world.cars[h].h = a end
function createCharInsideCar() world.nextH = world.nextH + 1; world.peds[world.nextH] = true; return world.nextH end
function doesCharExist(h) return world.peds[h] == true end
function deleteChar(h) world.peds[h] = nil end
function deleteCar(h)
    local c = world.cars[h]
    if c then world.log[#world.log + 1] = { kind = 'delete', x = c.x, y = c.y, z = c.z } end
    world.cars[h] = nil
end
function isCarDead() return false end
function isCharDead() return false end
function getCarCoordinates(h) local c = world.cars[h]; return c.x, c.y, c.z end
function getCarSpeed(h) return world.cars[h].spd end
function getCarHeading(h) return world.cars[h].h end
function getCarHealth() return 1000 end
function carGotoCoordinates(h, x, y, z) world.cars[h].target = { x, y, z } end
function setCarCruiseSpeed(h, v) world.cars[h].cruise = v end

-- отрезок против коробки (slab)
local function seg_box(x1, y1, z1, x2, y2, z2, b)
    local t0, t1 = 0.0, 1.0
    local o = { x1, y1, z1 }
    local d = { x2 - x1, y2 - y1, z2 - z1 }
    local lo = { b[1], b[2], b[3] }
    local hi = { b[4], b[5], b[6] }
    for i = 1, 3 do
        if math.abs(d[i]) < 1e-9 then
            if o[i] < lo[i] or o[i] > hi[i] then return false end
        else
            local ta, tb = (lo[i] - o[i]) / d[i], (hi[i] - o[i]) / d[i]
            if ta > tb then ta, tb = tb, ta end
            t0, t1 = math.max(t0, ta), math.min(t1, tb)
            if t0 > t1 then return false end
        end
    end
    return true
end
function processLineOfSight(x1, y1, z1, x2, y2, z2)
    for _, b in ipairs(world.boxes) do
        if seg_box(x1, y1, z1, x2, y2, z2, b) then return true, {} end
    end
    return false
end

-- ---- планировщик корутин + физика ----
local threads = {}
lua_thread = { create = function(fn) threads[#threads + 1] = { co = coroutine.create(fn), wake = 0 } end }
function wait(ms) coroutine.yield(ms or 0) end
local inside_violation
local function inside(x, y, z)
    for _, b in ipairs(world.boxes) do
        if x > b[1] and x < b[4] and y > b[2] and y < b[5] and z > b[3] and z < b[6] then return true end
    end
    return false
end
local function physics()
    for _, c in pairs(world.cars) do
        local t = c.target
        c.spd = 0
        if t and c.cruise > 0 then
            local dx, dy, dz = t[1] - c.x, t[2] - c.y, t[3] - c.z
            local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
            local step = math.min(dist, c.cruise * SIM_DT)
            if dist > 1e-6 then
                c.x, c.y, c.z = c.x + dx / dist * step, c.y + dy / dist * step, c.z + dz / dist * step
                c.spd = step / SIM_DT
            end
        end
        if inside(c.x, c.y, c.z) then inside_violation = string.format('%.0f,%.0f,%.0f', c.x, c.y, c.z) end
    end
end
local function pump(seconds)
    local steps = math.floor(seconds / SIM_DT)
    for _ = 1, steps do
        now = now + SIM_DT
        physics()
        for i = #threads, 1, -1 do
            local th = threads[i]
            if now >= th.wake then
                local ok, res = coroutine.resume(th.co)
                if not ok then fail[#fail + 1] = tostring(res) end
                if coroutine.status(th.co) == 'dead' then table.remove(threads, i)
                else th.wake = now + (tonumber(res) or 0) / 1000 end
            end
        end
    end
end
local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
local function reset_world()
    for h in pairs(world.cars) do world.cars[h] = nil end
    for h in pairs(world.peds) do world.peds[h] = nil end
    world.boxes, world.log, threads = {}, {}, {}
    inside_violation = nil
end

local entity   = require 'air_support.aircraft.entity'
local flight   = require 'air_support.aircraft.flight'
local presence = require 'air_support.aircraft.presence'
local planner  = require 'air_support.aircraft.route_planner'
local orbit    = require 'air_support.aircraft.orbit'
local cfg      = require 'air_support.config'
local air      = require 'air_support.init'
local function T(name, fn) entity.destroy('pre'); flight.clear(); local ok, e = pcall(fn); if not ok then fail[#fail + 1] = name .. ': ' .. tostring(e) else real_print('ok   ' .. name) end end

local function run_thread(fn) local box = {}; lua_thread.create(function() box.r = { fn() } end); return box end

-- A) низкое здание на пути: набор высоты, внутрь не заходит, долетает
T('A climb over low building', function()
    reset_world(); math.randomseed(1)
    world.boxes = { { -20, -40, -50, 20, 40, 100 } }
    local box = run_thread(function()
        assert(entity.spawn(-300, 0, 60, 90))
        return flight.fly_to(300, 0, 60, { timeout = 120 })
    end)
    pump(125)
    assert(box.r and box.r[1] == 'arrived', 'result ' .. tostring(box.r and box.r[1]))
    assert(not inside_violation, 'entered building at ' .. tostring(inside_violation))
    entity.destroy('t'); flight.clear()
end)

-- B) очень высокое здание, но обойти можно сбоку: lateral
T('B lateral detour around tall wall', function()
    reset_world()
    world.boxes = { { -20, -150, -50, 20, 150, 2000 } }
    local box = run_thread(function()
        assert(entity.spawn(-300, 0, 60, 90))
        return flight.fly_to(300, 0, 60, { timeout = 200 })
    end)
    pump(205)
    assert(box.r and box.r[1] == 'arrived', 'result ' .. tostring(box.r and box.r[1]))
    assert(not inside_violation, 'entered building at ' .. tostring(inside_violation))
    entity.destroy('t'); flight.clear()
end)

-- C) безопасного маршрута нет: зависнуть, не заходить внутрь, не падать
T('C no route -> hover, never inside', function()
    reset_world()
    world.boxes = { { -20, -5000, -100, 20, 5000, 5000 } }
    local box = run_thread(function()
        assert(entity.spawn(-300, 0, 60, 90))
        local r = flight.fly_to(300, 0, 60, { timeout = 60 })
        local status = flight.status()
        return r, status
    end)
    pump(65)
    assert(box.r and box.r[1] == 'timeout', 'result ' .. tostring(box.r and box.r[1]))
    assert(box.r[2] == 'blocked', 'status ' .. tostring(box.r[2]))
    assert(not inside_violation, 'entered building at ' .. tostring(inside_violation))
    entity.destroy('t'); flight.clear()
end)

-- D) плавность: скорость растёт не быстрее acceleration, тормозит у цели
T('D smooth speed profile', function()
    reset_world()
    local speeds = {}
    local box = run_thread(function()
        assert(entity.spawn(0, 0, 60, 0))
        return flight.fly_to(500, 0, 60, { timeout = 100, on_tick = function()
            local _, _, _, cmd = flight.status(); speeds[#speeds + 1] = cmd; return false end })
    end)
    pump(105)
    assert(box.r[1] == 'arrived')
    local maxjump = 0
    for i = 2, #speeds do maxjump = math.max(maxjump, math.abs(speeds[i] - speeds[i - 1])) end
    local limit = math.max(cfg.acceleration, cfg.deceleration) * (cfg.flight_tick / 1000) + 0.01
    assert(maxjump <= limit + 1e-6, string.format('speed jump %.2f > %.2f', maxjump, limit))
    entity.destroy('t'); flight.clear()
end)

-- E) прибытие вне поля зрения (много запусков) + уход: удаление только вне видимости
T('E arrive hidden + leave out of sight', function()
    for run = 1, 5 do
        reset_world(); math.randomseed(run * 7)
        local appeared_visible = false
        local box = run_thread(function()
            local r, why = presence.arrive(0, 0, 10, {})
            if r ~= 'arrived' then return r, why end
            return presence.leave({})
        end)
        -- проверяем момент появления
        pump(0.5)
        for _, c in pairs(world.cars) do
            if isPointOnScreen(c.x, c.y, c.z) then appeared_visible = true end
        end
        pump(260)
        assert(not appeared_visible, 'spawned in view (run ' .. run .. ')')
        assert(box.r and box.r[1] == 'left', 'run ' .. run .. ' result ' .. tostring(box.r and box.r[1]) .. '/' .. tostring(box.r and box.r[2]))
        assert(count(world.cars) == 0 and count(world.peds) == 0, 'leak')
        local del = world.log[#world.log]
        assert(del and del.kind == 'delete', 'no delete')
        assert(math.sqrt(del.x ^ 2 + del.y ^ 2) > 150, 'deleted in view')
    end
end)

-- F) shutdown посреди прибытия: ничего не остаётся
T('F shutdown mid-arrival leaves nothing', function()
    reset_world(); air.init()
    local box = run_thread(function() return presence.arrive(0, 0, 10, {}) end)
    pump(5)
    assert(count(world.cars) == 1)
    air.shutdown('test')
    pump(5)
    assert(count(world.cars) == 0 and count(world.peds) == 0, 'leak')
end)

-- G) орбита: точки в пределах радиуса и высоты
T('G orbit points sane', function()
    math.randomseed(3)
    local o = orbit.new(100, 100, 10)
    for _ = 1, 50 do
        local x, y, z = o:next()
        local d = math.sqrt((x - 100) ^ 2 + (y - 100) ^ 2)
        assert(d <= cfg.patrol_radius * 1.13 + 1, 'radius ' .. d)
        assert(z >= 10 + cfg.min_altitude - 1 and z <= 10 + cfg.max_altitude + 1, 'alt ' .. z)
    end
end)

if #fail > 0 then real_print('FAIL:\n  ' .. table.concat(fail, '\n  ')); os.exit(1) end
real_print('ALL FLIGHT TESTS PASSED')
