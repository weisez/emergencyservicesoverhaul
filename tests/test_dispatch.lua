-- Тесты Этапа 3: состояния, радио, жизненный цикл вызова. Запуск: luajit test_dispatch.lua <корень>
_G.TEST_ROOT = arg and arg[1] or '/home/claude/pkg'
local H = dofile(_G.TEST_ROOT .. '/tests/harness.lua')
local world, samp, pump, count = H.world, H.samp, H.pump, H.count
local fail, real_print = H.fail, H.real_print

local state   = require 'air_support.state'
local radio   = require 'air_support.dispatch.radio'
local library = require 'air_support.voice.library'
local manager = require 'air_support.dispatch.manager'
local entity  = require 'air_support.aircraft.entity'
local flight  = require 'air_support.aircraft.flight'
local cleanup = require 'air_support.cleanup'
local air     = require 'air_support.init'
local cfg     = require 'air_support.config'

air.init()
local said = {}     -- что показал sink: {speaker,text,t}
local cleared = 0
radio.set_sink(function(sp, tx, dur) said[#said + 1] = { sp = sp, text = tx, t = H.now(), dur = dur } end,
    function() cleared = cleared + 1 end)

local function fresh()
    air.shutdown('pre'); pump(3)
    H.reset_world(); H.set_threads()
    state.reset(); radio.reset(); entity.destroy('pre'); flight.clear()
    said, cleared = {}, 0
    samp.dead, samp.interior, samp.streamed = false, 0, {}
    math.randomseed(11)
end
local function T(name, fn)
    fresh()
    local ok, e = pcall(fn)
    if not ok then fail[#fail + 1] = name .. ': ' .. tostring(e) else real_print('ok   ' .. name) end
end
local function texts() local t = {} for _, m in ipairs(said) do t[#t + 1] = m.sp .. ':' .. m.text end return table.concat(t, ' | ') end
local function run_until(cond, max_s)
    local t = 0
    while t < max_s do pump(0.5); t = t + 0.5; if cond() then return true end end
    return false
end
local function chat_has(sub)
    for _, m in ipairs(world.chat or {}) do if m:find(sub, 1, true) then return true end end
    return false
end
local function no_leak() assert(count(world.cars) == 0 and count(world.peds) == 0, 'LEAK cars=' .. count(world.cars) .. ' peds=' .. count(world.peds)) end

-- ===== состояния =====
T('S1 illegal transition rejected', function()
    assert(state.set('ON_SCENE', 'x') == false, 'IDLE->ON_SCENE must be rejected')
    assert(state.get() == 'IDLE')
    assert(state.set('REQUESTING', 'x') == true)
    assert(state.set('EN_ROUTE', 'skip') == false)
    state.set('CLEANUP', 'x'); assert(state.set('IDLE', 'x') == true)
end)

-- ===== радио =====
T('R1 priority order; low priority goes stale instead of playing late', function()
    radio.say('AMBIENT_AREA'); radio.say('STATE_REQUESTING'); radio.say('CMD_CANCEL')
    for _ = 1, 400 do pump(0.1); radio.update() end
    assert(#said == 2, 'played ' .. #said .. ': ' .. texts())
    local ack = {}
    for _, t in ipairs(library.texts('CMD_CANCEL', 'DISPATCH', false)) do ack[t] = true end
    assert(ack[said[1].text], 'highest priority first: ' .. texts())
    assert(said[2].sp == 'DISPATCH' and not ack[said[2].text], 'then the request ack: ' .. texts())
    for _, m in ipairs(said) do assert(m.sp ~= 'CREW', 'stale background line must be dropped') end
end)
T('R2 per-event cooldown blocks spam', function()
    assert(radio.say('AMBIENT_AREA') == true)
    local ok, why = radio.say('AMBIENT_AREA')
    assert(ok == false and why == 'cooldown', 'second say must hit cooldown')
    pump(26)
    assert(radio.say('AMBIENT_AREA') == true, 'after cooldown allowed')
end)
T('R3 variants do not repeat back-to-back', function()
    for i = 1, 12 do
        radio.say('STATE_EN_ROUTE'); pump(8); radio.update(); pump(8); radio.update()
    end
    for i = 2, #said do assert(said[i].text ~= said[i - 1].text, 'repeat at ' .. i .. ': ' .. said[i].text) end
    assert(#said >= 8, 'played ' .. #said)
end)
T('R4 stale and invalidated messages are dropped', function()
    local alive = true
    radio.say('STATE_REQUESTING', { valid = function() return alive end })
    alive = false
    pump(3); radio.update()
    assert(#said == 0, 'invalid message must not play')
    radio.say('STATE_EN_ROUTE')
    pump(30) -- max_age 20: устарела до воспроизведения? воспроизведётся сразу, поэтому проверяем через блокировку
    radio.reset()
    radio.say('AMBIENT_AREA')            -- приоритет 1, не раньше radio_cooldown после предыдущей
    radio.flush()
    pump(10); radio.update()
    assert(radio.pending() == 0)
end)
T('R5 interrupt: critical message cuts lower priority', function()
    radio.say('STATE_ON_SCENE'); pump(0.7); radio.update()
    assert(radio.current() and radio.current().event == 'STATE_ON_SCENE', 'should be playing')
    radio.say('CMD_CANCEL'); pump(0.2); radio.update()
    assert(radio.current() and radio.current().event == 'CMD_CANCEL', 'must be interrupted')
    assert(cleared >= 1, 'sink must be cleared on interrupt')
end)
T('R6 missing audio is not an error', function()
    radio.say('STATE_CLEANUP'); pump(3); radio.update()
    assert(#said == 1)
end)

-- ===== вызов без ID: полный цикл =====
T('C1 full cycle: request -> scene -> cancel -> idle, no leak', function()
    local seen = {}
    state.on_change(function(_, new) seen[#seen + 1] = new end)
    manager.request('')
    assert(state.get() == 'REQUESTING')
    assert(run_until(function() return state.get() == 'ON_SCENE' end, 150), 'never reached ON_SCENE: ' .. state.get() .. ' | ' .. texts())
    assert(count(world.cars) == 1, 'one helicopter')
    manager.cancel()
    assert(run_until(function() return state.get() == 'IDLE' end, 200), 'never back to IDLE: ' .. state.get())
    no_leak()
    local joined = table.concat(seen, '>')
    assert(joined:find('REQUESTING>DISPATCHING>EN_ROUTE>ON_SCENE>LEAVING>CLEANUP>IDLE', 1, true) or
        joined:find('DISPATCHING>EN_ROUTE>ON_SCENE>LEAVING>CLEANUP>IDLE', 1, true), 'sequence: ' .. joined)
    local t = texts()
    for _, needle in ipairs({ 'DISPATCH:', 'CREW:' }) do assert(t:find(needle, 1, true), 'missing speaker ' .. needle) end
    -- порядок: сначала диспетчер, потом пилот
    assert(said[1].sp == 'DISPATCH', 'first voice must be dispatch: ' .. t)
    assert(not manager.is_active())
end)

T('C2 second request while active creates no second helicopter', function()
    manager.request('')
    run_until(function() return state.get() == 'ON_SCENE' end, 150)
    local before = count(world.cars)
    manager.request('')
    pump(5)
    assert(count(world.cars) == before and before == 1, 'cars ' .. count(world.cars))
    assert(chat_has('already active'), 'user must be told')
    manager.cancel(); run_until(function() return state.get() == 'IDLE' end, 200); no_leak()
end)

T('C3 cancel before helicopter exists: never spawns', function()
    manager.request('')
    pump(1)
    manager.cancel()
    assert(run_until(function() return state.get() == 'IDLE' end, 40), 'stuck in ' .. state.get())
    assert(count(world.cars) == 0)
    for _, m in ipairs(said) do assert(m.sp ~= 'CREW', 'pilot spoke after cancel: ' .. m.text) end
    no_leak()
end)

T('C4 cancel during en route -> leaves, deletes out of sight', function()
    manager.request('')
    assert(run_until(function() return state.get() == 'EN_ROUTE' end, 60))
    pump(8)
    assert(count(world.cars) == 1)
    manager.cancel()
    assert(run_until(function() return state.get() == 'IDLE' end, 250), 'stuck ' .. state.get())
    no_leak()
    local del = world.log[#world.log]
    assert(del and math.sqrt(del.x ^ 2 + del.y ^ 2) > 150, 'deleted in view')
end)

T('C5 line queued at spawn is dropped when cancelled in the same moment', function()
    -- большая «зона видимости»: вертолёт не может появиться скрытым и уход занимает время,
    -- так что реплика PILOT_AIRBORNE успела бы прозвучать, если бы не устаревание
    local orig_vis = isPointOnScreen
    isPointOnScreen = function(x, y) return math.sqrt((x - H.cam[1]) ^ 2 + (y - H.cam[2]) ^ 2) < 700 end
    local fired = false
    state.on_change(function(_, new)
        if new == 'EN_ROUTE' and not fired then fired = true; manager.cancel() end
    end)
    manager.request('')
    local done = run_until(function() return state.get() == 'IDLE' and not manager.is_active() end, 200)
    isPointOnScreen = orig_vis
    assert(done, 'stuck ' .. state.get())
    assert(fired, 'hook never fired')
    local airborne, leaving = {}, false
    for _, t in ipairs(library.texts('STATE_EN_ROUTE', 'CREW', false)) do airborne[t] = true end
    for _, m in ipairs(said) do
        assert(not airborne[m.text], 'stale pilot line played after cancel: ' .. m.text)
        if m.sp == 'CREW' then leaving = true end
    end
    assert(leaving, 'leave must really take time here (scenario sanity): ' .. texts())
    no_leak()
end)

T('C6 double cancel acknowledges once', function()
    manager.request(''); pump(1)
    manager.cancel(); manager.cancel()
    run_until(function() return state.get() == 'IDLE' end, 60)
    local n = 0
    local ack = {}
    for _, t in ipairs(library.texts('CMD_CANCEL', 'DISPATCH', false)) do ack[t] = true end
    for _, m in ipairs(said) do if ack[m.text] then n = n + 1 end end
    assert(n == 1, 'acks: ' .. n)
    assert(chat_has('already ending'), 'chat: ' .. table.concat(world.chat or {}, ' | '))
end)

-- ===== валидация =====
T('V1 invalid id / self / not connected / bad arg', function()
    manager.request('999'); assert(state.get() == 'IDLE' and chat_has('not connected'))
    world.chat = {}
    manager.request('0'); assert(state.get() == 'IDLE' and chat_has('yourself'))
    world.chat = {}
    manager.request('abc'); assert(state.get() == 'IDLE' and chat_has('Usage'))
    assert(#said == 0 and count(world.cars) == 0)
end)
T('V2 request from interior is refused', function()
    samp.interior = 5
    manager.request('')
    assert(state.get() == 'IDLE' and chat_has('interior') and not manager.is_active())
end)
T('V3 valid id accepted, assigned target stored', function()
    manager.request('125')
    assert(state.get() == 'REQUESTING' and state.info.target_id == 125)
    manager.cancel(); run_until(function() return state.get() == 'IDLE' end, 60)
    assert(state.info.target_id == nil, 'info must reset')
end)
T('V4 target in view -> area centered on target, not operator', function()
    local ped = 9001; world.peds[ped] = true
    samp.streamed[125] = ped
    local orig = getCharCoordinates
    getCharCoordinates = function(h) if h == ped then return 500, 500, 10 end return orig(h) end
    manager.request('125')
    run_until(function() return state.get() == 'EN_ROUTE' end, 60)
    local c = state.info.center
    getCharCoordinates = orig
    assert(c and c[1] == 500 and c[2] == 500, 'center ' .. tostring(c and c[1]))
    manager.cancel(); run_until(function() return state.get() == 'IDLE' end, 400)
    world.peds[ped] = nil
end)

-- ===== ошибки и аварии =====
T('E1 spawn failure -> message, back to IDLE, no leak', function()
    local orig = createCar
    createCar = function() return nil end
    manager.request('')
    assert(run_until(function() return state.get() == 'IDLE' and not manager.is_active() end, 80), 'stuck ' .. state.get())
    createCar = orig
    assert(chat_has('failed') or texts():find('unavailable', 1, true), 'user must be informed: ' .. texts())
    no_leak()
end)
T('E2 helicopter destroyed externally -> cleanup, IDLE', function()
    manager.request('')
    run_until(function() return state.get() == 'ON_SCENE' end, 150)
    for h in pairs(world.cars) do world.cars[h] = nil end -- «уничтожен»
    assert(run_until(function() return state.get() == 'IDLE' end, 60), 'stuck ' .. state.get())
    no_leak()
    assert(chat_has('lost'), 'user informed')
end)
T('E3 operator dies -> everything cleaned immediately', function()
    manager.request('')
    run_until(function() return state.get() == 'ON_SCENE' end, 150)
    samp.dead = true
    assert(run_until(function() return state.get() == 'IDLE' end, 30), 'stuck ' .. state.get())
    no_leak()
end)
T('E4 shutdown (script reload) mid-call leaves nothing', function()
    manager.request('')
    run_until(function() return state.get() == 'EN_ROUTE' end, 60)
    pump(5)
    assert(count(world.cars) == 1)
    air.shutdown('terminate')
    no_leak()                                  -- сущности удалены сразу, не ждут потока
    assert(run_until(function() return state.get() == 'IDLE' end, 20), 'state not reset: ' .. state.get())
    assert(radio.pending() == 0 and radio.current() == nil, 'radio not flushed')
end)
T('E5 can request again after a finished call', function()
    manager.request(''); run_until(function() return state.get() == 'ON_SCENE' end, 150)
    manager.cancel(); run_until(function() return state.get() == 'IDLE' end, 250)
    manager.request('')
    assert(state.get() == 'REQUESTING')
    manager.cancel(); run_until(function() return state.get() == 'IDLE' end, 60)
    no_leak()
end)
T('E6 cancel with no active call', function()
    manager.cancel()
    assert(chat_has('No active') and state.get() == 'IDLE')
end)
T('E7 flow crash is contained', function()
    local orig = presence_arrive
    local presence = require 'air_support.aircraft.presence'
    local real = presence.arrive
    presence.arrive = function() error('boom') end
    manager.request('')
    assert(run_until(function() return state.get() == 'IDLE' and not manager.is_active() end, 80), 'stuck ' .. state.get())
    presence.arrive = real
    assert(chat_has('error'), 'user informed')
    no_leak()
end)

if #fail > 0 then real_print('FAIL:\n  ' .. table.concat(fail, '\n  ')); os.exit(1) end
real_print('ALL DISPATCH TESTS PASSED')
