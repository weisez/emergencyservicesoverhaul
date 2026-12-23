-- Тесты Этапа 5: выбор точки мышью. Запуск: luajit test_select.lua <корень>
_G.TEST_ROOT = arg and arg[1] or '/home/claude/pkg'
local H = dofile(_G.TEST_ROOT .. '/tests/harness.lua')
local world, samp, pump, count = H.world, H.samp, H.pump, H.count
local fail, real_print = H.fail, H.real_print

local state     = require 'air_support.state'
local radio     = require 'air_support.dispatch.radio'
local manager   = require 'air_support.dispatch.manager'
local entity    = require 'air_support.aircraft.entity'
local flight    = require 'air_support.aircraft.flight'
local target    = require 'air_support.target.manager'
local missions  = require 'air_support.mission.manager'
local selection = require 'air_support.selection'
local marker    = require 'air_support.hud.selection_marker'
local cleanup   = require 'air_support.cleanup'
local cfg       = require 'air_support.config'
local air       = require 'air_support.init'
air.init()

-- ---------- заглушки ввода, камеры и отрисовки ----------
local input
local function reset_input()
    input = { mx = 960, my = 540, just = {}, cursor = false, locked = false, chat = false, lines = 0,
        seq = {}, mem = { [0xB6F258] = 111, [0xB6F250] = 222, [0xB6F03C] = 70.0 }, look = { 1, 0, -0.02 }, ground = true,
        no_colpoint = false }
end
reset_input()
function getScreenResolution() return 1920, 1080 end
function getCursorPos() return input.mx, input.my end
function getActiveCameraPointAt() return H.cam[1] + input.look[1], H.cam[2] + input.look[2], H.cam[3] + input.look[3] end
function readMemory(a) return input.mem[a] or 0 end
function writeMemory(a, _, v) input.mem[a] = v; input.seq[#input.seq + 1] = 'write' end
function representIntAsFloat(v) return v end
function showCursor(b) input.cursor = b; input.seq[#input.seq + 1] = b and 'cursor_on' or 'cursor_off' end
function lockPlayerControl(b) input.locked = b; input.seq[#input.seq + 1] = b and 'lock' or 'unlock' end
function isKeyJustPressed(vk) if input.just[vk] then input.just[vk] = nil; return true end return false end
function sampIsChatInputActive() return input.chat end
function isSampfuncsConsoleActive() return false end
function renderDrawLine() input.lines = input.lines + 1 end
function convert3DCoordsToScreen(x, y, z) return 960 + y, 540 - z end

-- processLineOfSight: коробки мира + плоскость земли z=0, с позицией попадания
local function slab(x1, y1, z1, x2, y2, z2, b)
    local t0, t1 = 0.0, 1.0
    local o, d = { x1, y1, z1 }, { x2 - x1, y2 - y1, z2 - z1 }
    local lo, hi = { b[1], b[2], b[3] }, { b[4], b[5], b[6] }
    for i = 1, 3 do
        if math.abs(d[i]) < 1e-9 then
            if o[i] < lo[i] or o[i] > hi[i] then return nil end
        else
            local ta, tb = (lo[i] - o[i]) / d[i], (hi[i] - o[i]) / d[i]
            if ta > tb then ta, tb = tb, ta end
            t0, t1 = math.max(t0, ta), math.min(t1, tb)
            if t0 > t1 then return nil end
        end
    end
    return t0
end
function processLineOfSight(x1, y1, z1, x2, y2, z2)
    local best
    for _, b in ipairs(world.boxes) do
        local t = slab(x1, y1, z1, x2, y2, z2, b)
        if t and (not best or t < best) then best = t end
    end
    if input.ground and (z1 > 0) ~= (z2 > 0) and z1 ~= z2 then
        local t = z1 / (z1 - z2)
        if t >= 0 and t <= 1 and (not best or t < best) then best = t end
    end
    if not best then return false end
    local col = input.no_colpoint and {} or { pos = { x1 + (x2 - x1) * best, y1 + (y2 - y1) * best, z1 + (z2 - z1) * best } }
    return true, col
end

-- ---------- вспомогательное ----------
local said = {}
radio.set_sink(function(sp, tx) said[#said + 1] = { sp = sp, text = tx, t = H.now() } end, function() end)
local function fresh()
    air.shutdown('pre'); pump(3)
    H.reset_world(); H.set_threads()
    state.reset(); radio.reset(); entity.destroy('pre'); flight.clear(); target.clear('t'); missions.reset()
    selection.cancel(); cleanup.run_all('pre'); reset_input(); marker.hide()
    said = {}
    samp.dead, samp.interior, samp.streamed, samp.nicks = false, 0, {}, {}
    samp.connected = { [0] = true, [5] = true, [125] = true }
    math.randomseed(31)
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
local function click() input.just[0x01] = true; pump(0.15) end
local function key(vk) input.just[vk] = true; pump(0.15) end
local function dist2d(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end
local function no_leak() assert(count(world.cars) == 0 and count(world.peds) == 0, 'LEAK') end
local function mode_closed()
    assert(input.cursor == false and input.locked == false, 'cursor/controls not restored: cursor=' .. tostring(input.cursor) .. ' locked=' .. tostring(input.locked))
    assert(not selection.is_active() and not marker.is_visible(), 'selection or marker still active')
end
local function start_selection() local box = H.run_thread(function() return selection.run({}) end); pump(0.3); return box end

-- ---------- луч и точка ----------
T('S1 manual ray hits the ground where expected, moves with the cursor', function()
    input.look = { 1, 0, -0.3 }
    local x, y, z = selection.pick_point('manual')
    assert(x and math.abs(x - 33.3) < 1.5 and math.abs(y) < 0.5 and math.abs(z) < 0.1, string.format('hit %s,%s,%s', tostring(x), tostring(y), tostring(z)))
    input.mx = 1400
    local x2, y2 = selection.pick_point('manual')
    assert(x2 and math.abs(y2) > 3, 'cursor to the side must move the point sideways: y=' .. tostring(y2))
    input.my = 900
    local x3 = selection.pick_point('manual')
    assert(x3 < x2, 'lower cursor = closer point')
end)

T('S2 fallback marching gives the same point when colpoint is unusable', function()
    input.look = { 1, 0, -0.3 }
    local x1, y1 = selection.pick_point('manual')
    input.no_colpoint = true
    local x2, y2, z2 = selection.pick_point('manual')
    assert(x2 and math.abs(x2 - x1) < 1.0 and math.abs(y2 - y1) < 0.5 and math.abs(z2) < 0.5, 'march ' .. tostring(x2))
end)

T('S3 validation rules', function()
    input.look = { 1, 0, -0.02 }
    local x, y, z = selection.pick_point('manual')
    assert(x and x > 400 and selection.validate(x, y, z) == true, 'plain ground is valid')
    local ok, why = selection.validate(5000, 0, 0); assert(not ok and why:find('outside'), why)
    ok, why = selection.validate(900, 0, 0); assert(not ok and why:find('too far'), tostring(why))
    samp.interior = 5
    ok, why = selection.validate(x, y, z); assert(not ok and why:find('interior'), tostring(why))
    samp.interior = 0
    world.boxes = { { x - 5, y - 5, z + 10, x + 5, y + 5, z + 30 } }
    ok, why = selection.validate(x, y, z); assert(not ok and why:find('covered'), 'bridge/tunnel: ' .. tostring(why))
    world.boxes = {}
    assert(selection.validate(nil) == false)
end)

T('S4 validation: no safe route for an airborne helicopter', function()
    local box = H.run_thread(function() return entity.spawn(-300, 0, 60, 90) end)
    pump(1); assert(box.r and box.r[1] == true)
    world.boxes = { { -20, -5000, -100, 20, 5000, 5000 } }   -- сплошная стена между вертолётом и точкой
    local ok, why = selection.validate(400, 0, 0)
    assert(not ok and why:find('route'), 'expected route error, got ' .. tostring(why))
    entity.destroy('t')
end)

-- ---------- режим выбора ----------
T('S5 valid click returns the point; cursor, controls and marker are restored', function()
    input.look = { 1, 0, -0.3 }
    local box = start_selection()
    assert(input.cursor and input.locked and selection.is_active(), 'mode must be on')
    pump(0.5); assert(marker.is_visible() and input.lines > 0, 'marker drawn: lines=' .. input.lines)
    click()
    assert(box.r and box.r[1] == 'ok' and box.r[2] > 20, 'result ' .. tostring(box.r and box.r[1]))
    mode_closed()
    assert(input.seq[1] == 'cursor_on' or input.seq[2] == 'cursor_on')
    local off = false
    for _, v in ipairs(input.seq) do if v == 'cursor_off' then off = true end end
    assert(off and input.mem[0xB6F258] == 111, 'camera values restored')
end)

T('S6 invalid click is rejected with a reason; mode stays; then a valid click works', function()
    input.look = { 1, 0, -0.02 }                      -- точка на земле у x=500
    world.boxes = { { 490, -20, 10, 510, 20, 40 } }  -- навес прямо над ней
    local box = start_selection()
    pump(0.3)
    click()
    assert(box.r == nil, 'must still be selecting')
    assert(chat_has('Cannot observe this point'), 'reason message expected')
    local n = 0; for _, m in ipairs(world.chat) do if m:find('Cannot observe', 1, true) then n = n + 1 end end
    click(); click()
    local n2 = 0; for _, m in ipairs(world.chat) do if m:find('Cannot observe', 1, true) then n2 = n2 + 1 end end
    assert(n2 <= n + 1, 'message spam must be throttled')
    world.boxes = {}                                   -- препятствие исчезло: точка теперь допустима
    click()
    assert(box.r and box.r[1] == 'ok', 'result ' .. tostring(box.r and box.r[1]))
    mode_closed()
end)

T('S7 ESC and right click cancel; timeout; external abort; all restore the mode', function()
    local box = start_selection(); key(0x1B)
    assert(box.r and box.r[1] == 'cancelled'); mode_closed()
    box = start_selection(); key(0x02)
    assert(box.r and box.r[1] == 'cancelled'); mode_closed()
    local b3 = H.run_thread(function() return selection.run({ timeout = 3 }) end)
    pump(4); assert(b3.r and b3.r[1] == 'timeout', 'timeout result'); mode_closed()
    local stop = false
    local b4 = H.run_thread(function() return selection.run({ abort = function() return stop end }) end)
    pump(0.5); stop = true; pump(0.3)
    assert(b4.r and b4.r[1] == 'aborted'); mode_closed()
end)

T('S8 clicks are ignored while typing in chat', function()
    local box = start_selection()
    input.chat = true
    click(); key(0x1B)
    assert(box.r == nil and selection.is_active(), 'chat input must block clicks and ESC')
    input.chat = false; key(0x1B)
    assert(box.r and box.r[1] == 'cancelled'); mode_closed()
end)

T('S9 shutdown during selection restores the cursor at once', function()
    local box = start_selection()
    assert(input.cursor)
    air.shutdown('terminate')
    assert(input.cursor == false and input.locked == false, 'restored synchronously')
    pump(0.5)
    assert(box.r and box.r[1] == 'aborted'); mode_closed()
end)

T('S9b registry cleanup alone restores the mode (selection started outside the dispatcher)', function()
    local box = start_selection()
    assert(input.cursor and input.locked)
    cleanup.run_all('terminate')
    assert(input.cursor == false and input.locked == false, 'registry must close the mode on its own')
    pump(0.5)
    assert(box.r and box.r[1] == 'aborted'); mode_closed()
end)

T('S10 second selection is refused while one is open', function()
    local box = start_selection()
    local res, why = selection.run({})
    assert(res == nil and why == 'busy')
    key(0x1B); mode_closed()
end)

-- ---------- сквозные сценарии вызова ----------
T('C1 /requestair without ID: select a point, helicopter patrols THERE', function()
    manager.request('')
    assert(run_until(function() return selection.is_active() end, 40), 'selection never opened, state=' .. state.get())
    assert(state.get() == 'REQUESTING', 'point is chosen while the request is still pending, got ' .. state.get())
    local heard = {}
    for _, m in ipairs(said) do heard[#heard + 1] = m.text end
    assert(#said == 1 and said[1].sp == 'DISPATCH', 'only the request ack so far: ' .. table.concat(heard, ' | '))
    assert(count(world.cars) == 0, 'no helicopter before the point is chosen')
    pump(1); click()
    assert(run_until(function() return state.get() == 'ON_SCENE' end, 200), 'never on scene: ' .. state.get())
    mode_closed()
    local c = state.info.center
    assert(c and c[1] > 400 and math.abs(c[2]) < 20, 'center must be the clicked point')
    pump(30)
    local h = entity.snapshot()
    assert(dist2d(h, { x = c[1], y = c[2] }) < 300, 'heli near the selected area: ' .. dist2d(h, { x = c[1], y = c[2] }))
    assert(dist2d(h, { x = 0, y = 0 }) > 250, 'not patrolling over the operator')
    local order = {}
    for _, m in ipairs(said) do order[#order + 1] = m.sp end
    assert(order[1] == 'DISPATCH', 'ack first')
    manager.cancel(); assert(run_until(function() return state.get() == 'IDLE' end, 300)); no_leak()
end)

T('C2 ESC during point selection closes the call: no helicopter, mode restored', function()
    manager.request('')
    assert(run_until(function() return selection.is_active() end, 40))
    key(0x1B)
    assert(run_until(function() return state.get() == 'IDLE' and not manager.is_active() end, 40), 'stuck ' .. state.get())
    mode_closed(); no_leak()
    assert(chat_has('selection cancelled'), 'user informed')
end)

T('C3 selection timeout closes the call', function()
    cfg.select_timeout = 5
    manager.request('')
    assert(run_until(function() return state.get() == 'IDLE' and not manager.is_active() end, 60), 'stuck ' .. state.get())
    cfg.select_timeout = 60
    mode_closed(); no_leak(); assert(chat_has('timed out'))
end)

T('C4 /cancelair during point selection', function()
    manager.request('')
    assert(run_until(function() return selection.is_active() end, 40))
    manager.cancel()
    assert(run_until(function() return state.get() == 'IDLE' and not manager.is_active() end, 40), 'stuck ' .. state.get())
    mode_closed(); no_leak()
end)

T('C5 request with an ID does not open point selection', function()
    H.add_target(125, 60, 0, 10)
    manager.request('125')
    run_until(function() return state.get() == 'EN_ROUTE' end, 60)
    assert(not selection.is_active())
    for _, v in ipairs(input.seq) do assert(v ~= 'cursor_on', 'cursor must not be shown for ID calls') end
    manager.cancel(); run_until(function() return state.get() == 'IDLE' end, 300)
end)

T('C6 selection API unavailable: call continues from the operator position', function()
    local saved = showCursor; showCursor = nil
    manager.request('')
    assert(run_until(function() return state.get() == 'ON_SCENE' end, 160), 'state ' .. state.get())
    showCursor = saved
    assert(chat_has('unavailable'), 'user informed')
    local c = state.info.center
    assert(math.abs(c[1]) < 1 and math.abs(c[2]) < 1, 'operator position used')
    manager.cancel(); run_until(function() return state.get() == 'IDLE' end, 300)
end)

T('C7 /airhold select mid-call: smooth move to the new area, same helicopter', function()
    input.look = { 1, 0, -0.02 }
    manager.request('')
    assert(run_until(function() return selection.is_active() end, 40)); pump(1); click()
    assert(run_until(function() return state.get() == 'ON_SCENE' end, 200))
    pump(10)
    local car0 = next(world.cars)
    manager.air_hold('select'); pump(0.3)
    assert(selection.is_active(), 'selection open while the helicopter keeps flying')
    pump(2); assert(state.get() == 'ON_SCENE' and entity.is_alive(), 'flight continues during selection')
    manager.air_hold('select'); assert(chat_has('already open'), 'second selection refused')
    input.look = { 0, 1, -0.02 }                       -- новая точка: север
    pump(0.5); click()
    assert(not selection.is_active(), 'closed after click'); mode_closed()
    local prev, max_jump = entity.snapshot(), 0
    local t = 0
    while t < 120 do
        pump(0.25); t = t + 0.25
        local s = entity.snapshot()
        local j = math.sqrt((s.x - prev.x) ^ 2 + (s.y - prev.y) ^ 2 + (s.z - prev.z) ^ 2)
        if j > max_jump then max_jump = j end
        prev = s
    end
    local s = entity.snapshot()
    assert(dist2d(s, { x = 0, y = 500 }) < 280, 'heli moved to the new area: ' .. dist2d(s, { x = 0, y = 500 }))
    assert(max_jump <= cfg.max_speed * 0.25 * 1.3, 'no teleports, max step ' .. max_jump)
    assert(count(world.cars) == 1 and next(world.cars) == car0, 'same helicopter')
    assert(state.info.mission == 'AREA_SURVEILLANCE')
    manager.cancel(); run_until(function() return state.get() == 'IDLE' end, 300); no_leak()
end)

T('C8 /airhold select cancelled keeps the current task', function()
    manager.request('')
    assert(run_until(function() return selection.is_active() end, 40)); pump(1); click()
    assert(run_until(function() return state.get() == 'ON_SCENE' end, 200)); pump(5)
    local c0 = state.info.center
    manager.air_hold('select'); pump(1.3); key(0x1B)
    assert(not selection.is_active() and chat_has('Current task kept')); mode_closed()
    assert(missions.get_override() == nil, 'no override from a cancelled selection')
    manager.cancel(); run_until(function() return state.get() == 'IDLE' end, 300)
end)

T('C9 /cancelair or shutdown while /airhold select is open closes the mode', function()
    manager.request('')
    assert(run_until(function() return selection.is_active() end, 40)); pump(1); click()
    assert(run_until(function() return state.get() == 'ON_SCENE' end, 200))
    manager.air_hold('select'); pump(0.3); assert(selection.is_active())
    manager.cancel()
    assert(run_until(function() return not selection.is_active() end, 5), 'mode must close on cancel')
    mode_closed()
    run_until(function() return state.get() == 'IDLE' end, 300); no_leak()
end)

if #fail > 0 then real_print('FAIL:\n  ' .. table.concat(fail, '\n  ')); os.exit(1) end
real_print('ALL SELECTION TESTS PASSED')
