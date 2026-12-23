-- Заглушки MoonLoader API: проверяем логику spawn/destroy/cleanup/probe без игры
package.path = '/home/claude/pkg/lib/?.lua;/home/claude/pkg/lib/?/init.lua;' .. package.path
local created = { cars = {}, peds = {} }
local nextH = 100
local models = {}
local cmds = {}
local fail = {}
function print_(...) end
function sampAddChatMessage() end
function sampRegisterChatCommand(n, f) cmds[n] = f end
function requestModel(id) models[id] = true end
function hasModelLoaded(id) return models[id] end
function markModelAsNoLongerNeeded(id) end
function createCar(m, x, y, z) nextH = nextH + 1; created.cars[nextH] = { x = x, y = y, z = z, alive = true }; return nextH end
function doesVehicleExist(h) return created.cars[h] ~= nil end
function setCarHeading() end
function createCharInsideCar(car, t, m) nextH = nextH + 1; created.peds[nextH] = true; return nextH end
function doesCharExist(h) return created.peds[h] == true end
function deleteChar(h) created.peds[h] = nil end
function deleteCar(h) created.cars[h] = nil end
function isCarDead() return false end
function isCharDead() return false end
function getCarCoordinates(h) local c = created.cars[h]; return c.x, c.y, c.z end
function getCarSpeed() return 12.3 end
function getCarHeading() return 90 end
function getCarHealth() return 1000 end
function carGotoCoordinates(h, x, y, z) created.cars[h].goto_ = { x, y, z } end
function setCarCruiseSpeed() end
function getCharCoordinates() return 0, 0, 10 end
PLAYER_PED = 1
function processLineOfSight() return false end
function isSampLoaded() return true end
-- wait / lua_thread: простейший планировщик корутин
local threads = {}
lua_thread = { create = function(fn) threads[#threads + 1] = coroutine.create(fn) end }
local now = 0
local real_clock = os.clock
os.clock = function() return now end
function wait(ms) coroutine.yield(ms or 0) end
local function pump(steps, dt)
    for _ = 1, steps do
        now = now + (dt or 1)
        for i = #threads, 1, -1 do
            local co = threads[i]
            local ok, err = coroutine.resume(co)
            if not ok then fail[#fail + 1] = tostring(err) end
            if coroutine.status(co) == 'dead' then table.remove(threads, i) end
        end
    end
end
local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end

local air = require 'air_support.init'
air.init()
assert(cmds.airdbg, 'airdbg not registered')

-- 1) полный цикл: spawn -> летит -> shutdown посреди теста -> ничего не осталось
cmds.airdbg('heli')
pump(3)
assert(count(created.cars) == 1 and count(created.peds) == 1, 'heli+pilot must exist')
local c = next(created.cars)
assert(created.cars[c].goto_, 'goto must be issued')
air.shutdown('test-midflight')
pump(5)
assert(count(created.cars) == 0 and count(created.peds) == 0, 'LEAK after shutdown')

-- 2) повторный shutdown: без ошибок
air.shutdown('again'); air.shutdown('again2')

-- 3) тест завершается по таймауту и сам чистит
cmds.airdbg('heli')
pump(200, 2)
assert(count(created.cars) == 0 and count(created.peds) == 0, 'LEAK after timeout')

-- 4) повторный запуск пока идёт первый не создаёт второй вертолёт
cmds.airdbg('heli'); pump(2); cmds.airdbg('heli'); pump(2)
assert(count(created.cars) == 1, 'second heli created')
cmds.airdbg('clear'); pump(5)
assert(count(created.cars) == 0, 'LEAK after clear')

-- 5) ошибка создания пилота -> машина тоже удаляется
local orig = createCharInsideCar
createCharInsideCar = function() return nil end
cmds.airdbg('heli'); pump(5)
assert(count(created.cars) == 0, 'car leaked on pilot failure')
createCharInsideCar = orig

-- 6) таймаут загрузки модели
local origHas = hasModelLoaded
hasModelLoaded = function() return false end
cmds.airdbg('heli'); pump(50, 1)
assert(count(created.cars) == 0, 'car on model timeout')
hasModelLoaded = origHas

assert(#fail == 0, 'thread errors: ' .. table.concat(fail, ' | '))
print('ALL STUB TESTS PASSED')
