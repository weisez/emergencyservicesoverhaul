-- Общий стенд тестов: заглушки MoonLoader/SAMP API, планировщик корутин и простая физика.
local root = _G.TEST_ROOT or '/home/claude/pkg'
package.path = root .. '/lib/?.lua;' .. root .. '/lib/?/init.lua;' .. package.path

require('air_support.config').voice_play_stubs = false  -- старые наборы проверяют настоящие фразы; заглушки включает test_voice
local SIM_DT = 0.05
local now = 0.0
os.clock = function() return now end

local world = { tped = {}, boxes = {}, cars = {}, peds = {}, nextH = 100, models = {}, cmds = {}, log = {} }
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
function getCharCoordinates(h)
    local p = h and world.tped and world.tped[h]
    if p then return p.x, p.y, p.z end
    return cam[1], cam[2], cam[3]
end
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
    for _, p in pairs(world.tped or {}) do
        if not p.frozen then p.x, p.y = p.x + p.vx * SIM_DT, p.y + p.vy * SIM_DT end
    end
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
    world.boxes, world.log, threads, world.chat, world.tped = {}, {}, {}, {}, {}
    inside_violation = nil
end


local function run_thread(fn) local box = {}; lua_thread.create(function() box.r = { fn() } end); return box end

-- ---- дополнительные заглушки для диспетчера ----
local sampState = { me = 0, connected = { [0] = true, [5] = true, [125] = true }, streamed = {}, interior = 0, dead = false }
function sampIsPlayerConnected(id) return sampState.connected[id] == true end
function sampGetPlayerIdByCharHandle() return true, sampState.me end
function sampGetCharHandleBySampPlayerId(id)
    local h = sampState.streamed[id]
    if h then return true, h end
    return false, 0
end
function getActiveInterior() return sampState.interior end
function isCharDead(h)
    if h == PLAYER_PED then return sampState.dead end
    local p = world.tped[h]
    return p and p.dead or false
end
function isCharInAnyCar(h) local p = world.tped[h]; return p and p.car ~= nil or false end
function storeCarCharIsInNoSave(h) local p = world.tped[h]; return p and p.car end
sampState.nicks = {}
function sampGetPlayerNickname(id) return sampState.nicks[id] or ('Player' .. id) end
function sampGetMaxPlayerId() return 200 end
function sampAddChatMessage(t) world.chat = world.chat or {}; world.chat[#world.chat + 1] = t end

-- создать управляемую тестом цель (пед игрока id) и «подключить» её
local nextTargetCar = 5000
local function add_target(id, x, y, z, opts)
    opts = opts or {}
    world.nextH = world.nextH + 1
    local h = world.nextH
    world.peds[h] = true
    local rec = { x = x, y = y, z = z or 10, vx = opts.vx or 0, vy = opts.vy or 0, car = opts.car, dead = false, id = id, ped = h }
    world.tped[h] = rec
    sampState.connected[id] = true
    sampState.streamed[id] = h
    sampState.nicks[id] = opts.nick or ('Suspect' .. id)
    return rec
end

return {
    add_target = add_target,
    world = world, fail = fail, cam = cam, samp = sampState, pump = pump, count = count,
    reset_world = reset_world, run_thread = run_thread, real_print = real_print,
    violation = function() return inside_violation end,
    now = function() return now end,
    set_threads = function() threads = {} end,
}
