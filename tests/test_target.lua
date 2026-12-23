-- Тесты Этапа 4: трекер цели и миссии. Запуск: luajit test_target.lua <корень>
_G.TEST_ROOT = arg and arg[1] or '/home/claude/pkg'
local H = dofile(_G.TEST_ROOT .. '/tests/harness.lua')
local world, samp, pump, count = H.world, H.samp, H.pump, H.count
local fail, real_print = H.fail, H.real_print

local state    = require 'air_support.state'
local radio    = require 'air_support.dispatch.radio'
local manager  = require 'air_support.dispatch.manager'
local entity   = require 'air_support.aircraft.entity'
local flight   = require 'air_support.aircraft.flight'
local target   = require 'air_support.target.manager'
local missions = require 'air_support.mission.manager'
local library  = require 'air_support.voice.library'
local cfg      = require 'air_support.config'
local air      = require 'air_support.init'

air.init()
cfg.search_timeout = 20.0 -- в тестах поиск короче
local said = {}
radio.set_sink(function(sp, tx) said[#said + 1] = { sp = sp, text = tx, t = H.now() } end, function() end)

local function fresh()
    air.shutdown('pre'); pump(3)
    H.reset_world(); H.set_threads()
    state.reset(); radio.reset(); entity.destroy('pre'); flight.clear(); target.clear('t'); missions.reset()
    said = {}
    samp.dead, samp.interior, samp.streamed, samp.nicks = false, 0, {}, {}
    samp.connected = { [0] = true, [5] = true, [125] = true, [126] = true }
    math.randomseed(21)
end
local function T(name, fn)
    fresh()
    local ok, e = pcall(fn)
    if not ok then fail[#fail + 1] = name .. ': ' .. tostring(e) else real_print('ok   ' .. name) end
end
local function run_until(cond, max_s)
    local t = 0
    while t < max_s do pump(0.5); t = t + 0.5; if cond() then return true end end
    return false
end
local function chat_has(sub) for _, m in ipairs(world.chat or {}) do if m:find(sub, 1, true) then return true end end return false end
local function no_leak() assert(count(world.cars) == 0 and count(world.peds) == 0 or (count(world.cars) == 0 and not entity.exists()), 'LEAK cars=' .. count(world.cars)) end
local function said_has(sub) for _, m in ipairs(said) do if m.text:lower():find(sub:lower(), 1, true) then return true end end return false end
local function wait_said(sub, max_s) return run_until(function() return said_has(sub) end, max_s or 15) end
local function has(list, name) for _, v in ipairs(list) do if v == name then return true end end return false end

-- ---------- юнит-тесты трекера ----------
local heli = { x = 100, y = 0, z = 80 }
local function run(sec, ctx)
    local evs = {}
    for _ = 1, math.floor(sec / 0.25 + 0.5) do
        pump(0.25)
        for _, e in ipairs(target.update(0.25, heli, ctx)) do evs[#evs + 1] = e.name end
    end
    return evs
end
local function acquire(rec) target.assign(rec.id); local e = run(2); assert(has(e, 'VISUAL'), 'no VISUAL'); return e end

T('U1 visual contact acquired, flags correct', function()
    local r = H.add_target(125, 50, 0, 10)
    acquire(r)
    local s = target.get()
    assert(s.observed and s.pos and s.live, 'must be observed with live pos')
    assert(s.flags.on_foot and not s.flags.in_vehicle)
end)

T('U2 blocked LOS: position frozen, never live-updated after loss', function()
    local r = H.add_target(125, 50, 0, 10); acquire(r)
    world.boxes = { { 70, -30, 0, 80, 30, 200 } }
    r.x = 20                         -- цель двигается, пока вертолёт уже «не видит»
    run(1.0)
    local s = target.get()
    assert(s.observed and not s.live, 'grace: still observed but not live')
    assert(math.abs(s.pos.x - 50) < 1, 'pos must be frozen at last contact, got ' .. s.pos.x)
    local evs = run(4)
    assert(has(evs, 'LOST'), 'LOST expected')
    s = target.get()
    assert(not s.observed and s.pos == nil, 'no position without contact')
    local lk = s.last_known.x
    r.x = -300; run(5)
    assert(target.get().last_known.x == lk, 'last_known must not change without contact')
    assert(target.get().pos == nil)
end)

T('U3 stream-out near operator on foot -> probable interior; far / in car -> not', function()
    local r = H.add_target(125, 50, 0, 10); acquire(r)
    samp.streamed[125] = nil
    local evs = run(2)
    assert(has(evs, 'LOST') and has(evs, 'INTERIOR_PROBABLE'), 'interior expected')
    assert(target.get().flags.probable_interior)
    assert(has(target.states(), 'IN_INTERIOR') and has(target.states(), 'STREAMED_OUT'))
    -- далеко от оператора
    fresh(); local r2 = H.add_target(125, 300, 0, 10); acquire(r2)
    samp.streamed[125] = nil
    evs = run(2)
    assert(has(evs, 'LOST') and not has(evs, 'INTERIOR_PROBABLE'), 'far: must not infer interior')
    -- в машине
    fresh(); local r3 = H.add_target(125, 50, 0, 10, { car = 7001 }); acquire(r3)
    samp.streamed[125] = nil
    evs = run(2)
    assert(has(evs, 'LOST') and not has(evs, 'INTERIOR_PROBABLE'), 'vehicle: must not infer interior')
end)

T('U4 reacquire clears interior flag', function()
    local r = H.add_target(125, 50, 0, 10); acquire(r)
    samp.streamed[125] = nil; run(2)
    samp.streamed[125] = r.ped
    local evs = run(2)
    assert(has(evs, 'REACQUIRED'), 'REACQUIRED expected')
    assert(not target.get().flags.probable_interior and target.get().observed)
end)

T('U5 death needs confirmation; stream-out is not death', function()
    local r = H.add_target(125, 50, 0, 10); acquire(r)
    r.dead = true; run(1.0); r.dead = false
    local evs = run(1.0)
    assert(not has(evs, 'DEAD') and target.has_target(), 'flicker must be ignored')
    r.dead = true
    evs = run(2.5)
    assert(has(evs, 'DEAD') and not target.has_target(), 'confirmed death')
    assert(target.take_ended().reason == 'DEAD')
    -- вне стрима без события смерти: не смерть и не отключение
    fresh(); local r2 = H.add_target(125, 50, 0, 10); acquire(r2)
    samp.streamed[125] = nil
    evs = run(15)
    assert(not has(evs, 'DEAD') and not has(evs, 'DISCONNECTED') and target.has_target(), 'stream-out must not end target')
    -- событие смерти приходит, пока цель вне стрима
    target.notify_death(125)
    evs = run(0.5)
    assert(has(evs, 'DEAD') and not target.has_target(), 'death notification must end target')
end)

T('U6 disconnect: confirmed, id reuse detected, quit event immediate', function()
    local r = H.add_target(125, 50, 0, 10); acquire(r)
    samp.connected[125] = false
    local evs = run(1.0)
    assert(not has(evs, 'DISCONNECTED'), 'needs confirmation time')
    evs = run(1.5)
    assert(has(evs, 'DISCONNECTED') and not target.has_target())
    fresh(); local r2 = H.add_target(125, 50, 0, 10); acquire(r2)
    samp.nicks[125] = 'SomeoneElse'  -- ID достался другому игроку
    evs = run(2.5)
    assert(has(evs, 'DISCONNECTED'), 'id reuse must end the target')
    fresh(); local r3 = H.add_target(125, 50, 0, 10); acquire(r3)
    target.notify_quit(125)
    assert(has(run(0.25), 'DISCONNECTED'), 'quit event is immediate')
end)

T('U7 vehicle events: on foot, new vehicle, back in vehicle', function()
    local r = H.add_target(125, 50, 0, 10, { car = 7001, vx = 5 }); acquire(r)
    assert(target.get().flags.in_vehicle)
    r.car = nil
    assert(has(run(1.5), 'ON_FOOT'), 'ON_FOOT expected')
    r.car = 7002
    assert(has(run(1.5), 'NEW_VEHICLE'), 'NEW_VEHICLE expected (different car than before)')
    r.car = 7003
    assert(has(run(1.5), 'NEW_VEHICLE'), 'direct change of vehicle')
end)

T('U8 stationary / moving', function()
    local r = H.add_target(125, 50, 0, 10, { vx = 0 }); acquire(r)
    assert(has(run(4), 'STATIONARY'))
    r.vx = 6
    assert(has(run(2), 'MOVING'))
end)

T('U9 operator in interior suspends inference', function()
    local r = H.add_target(125, 50, 0, 10); acquire(r)
    samp.streamed[125] = nil
    local evs = run(10, { suspended = true })
    assert(not has(evs, 'LOST') and target.get().observed, 'no inference while suspended')
    assert(not target.get().live and target.get().pos, 'pos is frozen last known')
    samp.streamed[125] = r.ped
    evs = run(2)
    assert(target.get().observed and target.get().live, 'live again after the operator is back')
end)

T('U10 occupants counted, companions reported, primary never switches', function()
    local r = H.add_target(125, 50, 0, 10, { car = 7001, vx = 3 })
    H.add_target(126, 52, 0, 10, { car = 7001, vx = 3 })
    acquire(r); run(3)
    assert(target.get().occupants == 2, 'occupants ' .. target.get().occupants)
    r.car = nil
    local got
    for _ = 1, 8 do
        pump(0.25)
        for _, e in ipairs(target.update(0.25, heli)) do if e.name == 'ON_FOOT' then got = e end end
    end
    assert(got and got.data.companions == 1, 'companions in ON_FOOT event')
    assert(target.id() == 125, 'primary target unchanged')
end)

-- ---------- сквозные сценарии ----------
local function start_call(arg)
    manager.request(arg or '')
    assert(run_until(function() return state.get() == 'ON_SCENE' end, 160), 'never on scene: ' .. state.get())
end
local function mission() return state.info.mission end
local function dist2d(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end
local function heli_pos() local s = entity.snapshot(); return s end

T('I1 vehicle pursuit keeps up with a moving car', function()
    local r = H.add_target(125, 60, 0, 10, { car = 7001 })
    start_call('125')
    assert(run_until(function() return mission() == 'VEHICLE_PURSUIT' end, 20), 'mission ' .. tostring(mission()))
    r.vx = 20
    pump(60)
    assert(mission() == 'VEHICLE_PURSUIT', 'mission ' .. tostring(mission()))
    local h = heli_pos()
    assert(target.get().observed, 'must keep contact')
    assert(dist2d(h, r) < 300, 'heli fell behind: ' .. dist2d(h, r))
    assert(r.x > 1000, 'target really moved')
    assert(wait_said('visual', 5) or #said > 0 and said_has('visual'), 'pilot reported visual')
    manager.cancel(); run_until(function() return state.get() == 'IDLE' end, 300)
end)

T('I2 target leaves the car -> foot pursuit, announced; stops -> still foot pursuit', function()
    local r = H.add_target(125, 60, 0, 10, { car = 7001 })
    start_call('125')
    run_until(function() return mission() == 'VEHICLE_PURSUIT' end, 20)
    r.car, r.vx = nil, 2
    assert(run_until(function() return mission() == 'FOOT_PURSUIT' end, 10), 'mission ' .. tostring(mission()))
    assert(wait_said('on foot', 15), 'on-foot line expected')
    r.vx = 0; pump(10)
    assert(mission() == 'FOOT_PURSUIT' and target.get().observed)
    manager.cancel(); run_until(function() return state.get() == 'IDLE' end, 300)
end)

T('I3 interior: area surveillance of last outside position, resumes on exit', function()
    local r = H.add_target(125, 60, 0, 10, { vx = 0 })
    start_call('125')
    run_until(function() return mission() == 'FOOT_PURSUIT' end, 20)
    local lk = { x = r.x, y = r.y }
    samp.streamed[125] = nil
    assert(run_until(function() return mission() == 'INTERIOR_SURVEILLANCE' end, 10), 'mission ' .. tostring(mission()))
    pump(40)
    assert(dist2d(heli_pos(), lk) < 220, 'heli left the building area: ' .. dist2d(heli_pos(), lk))
    assert(run_until(function() return said_has('structure') or said_has('building') end, 15), 'interior line expected')
    samp.streamed[125] = r.ped
    assert(run_until(function() return mission() == 'FOOT_PURSUIT' end, 10), 'must resume, got ' .. tostring(mission()))
    manager.cancel(); run_until(function() return state.get() == 'IDLE' end, 300)
end)

T('I4 far loss: SEARCH then STANDBY, reacquire resumes', function()
    local r = H.add_target(125, 60, 0, 10, { car = 7001 })
    start_call('125')
    run_until(function() return mission() == 'VEHICLE_PURSUIT' end, 20)
    local lk = { x = r.x, y = r.y }
    r.x = 1500; samp.streamed[125] = nil
    assert(run_until(function() return mission() == 'SEARCH' end, 10), 'mission ' .. tostring(mission()))
    pump(5)
    assert(dist2d(heli_pos(), lk) < 400, 'search stays near last known')
    assert(wait_said('lost', 10) or wait_said('out of sight', 10), 'lost line')
    assert(run_until(function() return state.get() == 'STANDBY' end, 40), 'never STANDBY: ' .. state.get())
    assert(mission() == 'STANDBY' and (wait_said('reacquire', 10) or wait_said('standing by', 5)), 'search failed line')
    local h = heli_pos()
    r.x, r.y = h.x + 80, h.y; samp.streamed[125] = r.ped
    assert(run_until(function() return mission() == 'VEHICLE_PURSUIT' and state.get() == 'ON_SCENE' end, 15),
        'must resume: ' .. tostring(mission()) .. '/' .. state.get())
    manager.cancel(); run_until(function() return state.get() == 'IDLE' end, 300)
end)

T('I5 /airtarget mid-call switches task, same helicopter, TASK_SWITCHING visited', function()
    start_call('')
    assert(mission() == 'AREA_SURVEILLANCE')
    local car0 = next(world.cars)
    local seen = {}
    state.on_change(function(_, new) seen[#seen + 1] = new end)
    local r = H.add_target(125, 60, 0, 10)
    manager.air_target('125')
    assert(run_until(function() return mission() == 'FOOT_PURSUIT' end, 15), 'mission ' .. tostring(mission()))
    assert(count(world.cars) == 1 and next(world.cars) == car0, 'helicopter must not be recreated')
    local s = table.concat(seen, '>')
    assert(s:find('TASK_SWITCHING>ON_SCENE', 1, true), 'sequence ' .. s)
    assert(wait_said('subject', 15), 'dispatch confirms')
    manager.cancel(); run_until(function() return state.get() == 'IDLE' end, 300)
end)

T('I6 invalid /airtarget keeps current task and target', function()
    local r = H.add_target(125, 60, 0, 10)
    start_call('125')
    run_until(function() return mission() == 'FOOT_PURSUIT' end, 20)
    manager.air_target('999')
    assert(chat_has('Invalid target') and target.id() == 125 and mission() == 'FOOT_PURSUIT')
    manager.air_target('125')
    assert(chat_has('Already observing'))
    manager.air_target('abc')
    assert(chat_has('Usage'))
    manager.cancel(); run_until(function() return state.get() == 'IDLE' end, 300)
end)

T('I7 /airhold overrides pursuit; new /airtarget releases it', function()
    local r = H.add_target(125, 60, 0, 10)
    start_call('125')
    run_until(function() return mission() == 'FOOT_PURSUIT' end, 20)
    manager.air_hold()
    assert(run_until(function() return mission() == 'AREA_SURVEILLANCE' end, 5), 'mission ' .. tostring(mission()))
    pump(8)
    assert(mission() == 'AREA_SURVEILLANCE' and target.id() == 125, 'hold persists, target kept')
    H.add_target(5, 80, 0, 10)
    manager.air_target('5')
    assert(run_until(function() return mission() == 'FOOT_PURSUIT' end, 10), 'mission ' .. tostring(mission()))
    assert(target.id() == 5)
    manager.cancel(); run_until(function() return state.get() == 'IDLE' end, 300)
end)

T('I8 /airsearch rules', function()
    start_call('')
    manager.air_search(); assert(chat_has('No assigned target'))
    local r = H.add_target(125, 60, 0, 10, { car = 7001 })
    manager.air_target('125')
    run_until(function() return mission() == 'VEHICLE_PURSUIT' end, 15)
    world.chat = {}
    manager.air_search(); assert(chat_has('in view'), 'visible target: no search')
    r.x = 2000; samp.streamed[125] = nil
    assert(run_until(function() return state.get() == 'STANDBY' end, 60), 'never STANDBY')
    manager.air_search()
    assert(run_until(function() return mission() == 'SEARCH' and state.get() == 'ON_SCENE' end, 6), 'restart search: ' .. tostring(mission()))
    manager.cancel(); run_until(function() return state.get() == 'IDLE' end, 300)
end)

T('I9 confirmed death ends tracking: standby over last known, assignment cleared', function()
    local r = H.add_target(125, 60, 0, 10)
    start_call('125')
    run_until(function() return mission() == 'FOOT_PURSUIT' end, 20)
    target.notify_death(125)
    assert(run_until(function() return state.get() == 'STANDBY' end, 10), 'state ' .. state.get())
    assert(not target.has_target() and state.info.target_id == nil)
    assert(wait_said('subject is down', 15) or wait_said('terminating', 5), 'death line')
    manager.air_search(); assert(chat_has('No assigned target'))
    manager.cancel(); run_until(function() return state.get() == 'IDLE' end, 300)
    no_leak()
end)

T('I10 confirmed disconnect ends tracking', function()
    local r = H.add_target(125, 60, 0, 10)
    start_call('125')
    run_until(function() return mission() == 'FOOT_PURSUIT' end, 20)
    target.notify_quit(125)
    assert(run_until(function() return state.get() == 'STANDBY' end, 10))
    assert(not target.has_target())
    assert(run_until(function() return said_has('terminated') or said_has('no further contact') end, 15), 'ended line')
    manager.cancel(); run_until(function() return state.get() == 'IDLE' end, 300)
end)

T('I11 operator inside an interior: helicopter keeps its task, no false loss', function()
    local r = H.add_target(125, 60, 0, 10, { car = 7001 })
    start_call('125')
    run_until(function() return mission() == 'VEHICLE_PURSUIT' end, 20)
    local before = #said
    samp.interior = 5; samp.streamed[125] = nil   -- оператор в здании: все выпали из стрима
    pump(20)
    assert(mission() == 'VEHICLE_PURSUIT', 'mission changed to ' .. tostring(mission()))
    assert(target.get().observed, 'no false loss')
    for i = before + 1, #said do assert(not said[i].text:lower():find('lost'), 'false loss message') end
    local h = heli_pos()
    assert(math.abs(h.x) < 2000 and math.abs(h.y) < 2000, 'heli stays in the real world')
    samp.interior = 0; samp.streamed[125] = r.ped
    pump(5)
    assert(target.get().live, 'contact restored')
    manager.cancel(); run_until(function() return state.get() == 'IDLE' end, 300)
end)

T('I12 cancel during pursuit cleans everything incl. target', function()
    local r = H.add_target(125, 60, 0, 10, { car = 7001 })
    start_call('125')
    run_until(function() return mission() == 'VEHICLE_PURSUIT' end, 20)
    manager.cancel()
    assert(run_until(function() return state.get() == 'IDLE' end, 300), 'stuck ' .. state.get())
    assert(count(world.cars) == 0 and not target.has_target() and missions.mission() == nil)
end)

T('I13 shutdown mid-pursuit leaves nothing', function()
    local r = H.add_target(125, 60, 0, 10, { car = 7001 })
    start_call('125')
    run_until(function() return mission() == 'VEHICLE_PURSUIT' end, 20)
    air.shutdown('terminate')
    assert(count(world.cars) == 0, 'helicopter must be removed at once')
    assert(run_until(function() return state.get() == 'IDLE' end, 20), 'state ' .. state.get())
    assert(not target.has_target() and radio.current() == nil and radio.pending() == 0)
end)

T('I14 second call after a pursuit starts clean', function()
    local r = H.add_target(125, 60, 0, 10)
    start_call('125'); run_until(function() return mission() == 'FOOT_PURSUIT' end, 20)
    manager.cancel(); run_until(function() return state.get() == 'IDLE' end, 300)
    start_call('')
    pump(2)
    assert(mission() == 'AREA_SURVEILLANCE' and not target.has_target(), 'old target must not leak into new call: ' .. tostring(mission()))
    manager.cancel(); run_until(function() return state.get() == 'IDLE' end, 300)
end)

T('I15 operator in interior: search timeout must not change the mission', function()
    local r = H.add_target(125, 60, 0, 10, { car = 7001 })
    start_call('125')
    run_until(function() return mission() == 'VEHICLE_PURSUIT' end, 20)
    r.x = 1500; samp.streamed[125] = nil
    assert(run_until(function() return mission() == 'SEARCH' end, 10), 'mission ' .. tostring(mission()))
    samp.interior = 5                       -- оператор зашёл в здание
    pump(cfg.search_timeout + 15)           -- таймаут поиска истёк
    assert(mission() == 'SEARCH' and state.get() == 'ON_SCENE',
        'mission must stay unchanged while operator is inside: ' .. tostring(mission()) .. '/' .. state.get())
    samp.interior = 0
    assert(run_until(function() return state.get() == 'STANDBY' end, 10), 'after exit the timeout applies: ' .. state.get())
    manager.cancel(); run_until(function() return state.get() == 'IDLE' end, 300)
end)

if #fail > 0 then real_print('FAIL:\n  ' .. table.concat(fail, '\n  ')); os.exit(1) end
real_print('ALL TARGET TESTS PASSED')
