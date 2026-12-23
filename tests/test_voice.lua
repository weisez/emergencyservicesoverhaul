-- Тесты Этапа 7: голосовая система (говорящие, события, паки, директор, звук).
-- Запуск: luajit test_voice.lua <корень>
_G.TEST_ROOT = arg and arg[1] or '/home/claude/pkg'
local H = dofile(_G.TEST_ROOT .. '/tests/harness.lua')
local world, samp, pump, count = H.world, H.samp, H.pump, H.count
local fail, real_print = H.fail, H.real_print

local cfg       = require 'air_support.config'
local state     = require 'air_support.state'
local radio     = require 'air_support.dispatch.radio'
local manager   = require 'air_support.dispatch.manager'
local entity    = require 'air_support.aircraft.entity'
local flight    = require 'air_support.aircraft.flight'
local target    = require 'air_support.target.manager'
local missions  = require 'air_support.mission.manager'
local library   = require 'air_support.voice.library'
local director  = require 'air_support.voice.director'
local audio     = require 'air_support.audio.manager'
local cleanup   = require 'air_support.cleanup'
local air       = require 'air_support.init'
air.init()

-- ---------- заглушки звука ----------
local A
local function reset_audio()
    A = { files = {}, loads = {}, plays = {}, stops = {}, released = {}, vol = {}, lens = {}, next = 7000 }
end
reset_audio()
package.loaded['moonloader'] = { audiostream_state = { STOP = 0, PLAY = 1, PAUSE = 2 } }
function doesFileExist(p) return A.files[p] == true end
function loadAudioStream(p)
    A.loads[#A.loads + 1] = p
    if A.fail_load then return nil end
    A.next = A.next + 1; A.vol[A.next] = 1.0; A.paths = A.paths or {}; A.paths[A.next] = p
    return A.next
end
function setAudioStreamVolume(h, v) A.vol[h] = v end
function setAudioStreamState(h, st)
    if st == 1 then A.plays[#A.plays + 1] = { h = h, path = A.paths[h], vol = A.vol[h] }
    elseif st == 0 then A.stops[#A.stops + 1] = h end
end
function releaseAudioStream(h) A.released[#A.released + 1] = h end
function getAudioStreamLength(h) return A.lens[A.paths and A.paths[h] or ''] end

-- ---------- служебное ----------
local said
local function install_sink()
    said = {}
    radio.set_sink(function(sp, tx, dur) said[#said + 1] = { sp = sp, text = tx, dur = dur, t = H.now() } end, function() said.cleared = (said.cleared or 0) + 1 end)
end
local saved_packs = { table.unpack and table.unpack(cfg.voice_packs) or unpack(cfg.voice_packs) }
local function fresh()
    air.shutdown('pre'); pump(3)
    H.reset_world(); H.set_threads()
    state.reset(); radio.reset(); entity.destroy('pre'); flight.clear(); target.clear('t'); missions.reset()
    cleanup.run_all('pre'); reset_audio(); audio.release_all()
    package.loaded['air_support.voice.events'] = nil
    for k in pairs(package.loaded) do if type(k) == 'string' and (k:find('^air_support%.voice%.packs%.') ) then package.loaded[k] = nil end end
    for k in pairs(package.preload) do if type(k) == 'string' and k:find('^air_support%.voice%.packs%.') then package.preload[k] = nil end end
    cfg.voice_packs = { 'default' }; cfg.voice_play_stubs = true; cfg.voice_volume = 1.0; cfg.voice_group_window = 0.0
    library.load(); director.reset()
    install_sink()
    samp.dead, samp.interior, samp.streamed, samp.nicks = false, 0, {}, {}
    samp.connected = { [0] = true, [5] = true, [125] = true }
    math.randomseed(51)
end
local function T(name, fn)
    fresh()
    local ok, e = pcall(fn)
    cfg.voice_packs = { 'default' }; cfg.voice_play_stubs = false
    if not ok then fail[#fail + 1] = name .. ': ' .. tostring(e) else real_print('ok   ' .. name) end
end
local function drain(max_s)
    local t = 0
    while t < (max_s or 60) do
        pump(0.1); t = t + 0.1; radio.update()
        if radio.idle() then break end
    end
    pump(0.2); radio.update()
end
local function speakers_said() local t = {} for _, m in ipairs(said) do t[#t + 1] = m.sp end return table.concat(t, ',') end
local function inject_pack(name, pack) package.loaded['air_support.voice.packs.' .. name] = pack end
local function inject_events(list) package.loaded['air_support.voice.events'] = list end
local function issue_has(sub, level)
    for _, i in ipairs(library.issues()) do
        if i.msg:find(sub, 1, true) and (not level or i.level == level) then return true end
    end
    return false
end
local function run_until(cond, max_s)
    local t = 0
    while t < max_s do pump(0.5); t = t + 0.5; if cond() then return true end end
    return false
end
local function no_leak() assert(count(world.cars) == 0 and count(world.peds) == 0, 'LEAK') end

-- ======================= целостность поставляемых данных =======================
T('I1 shipped data is consistent: no errors or warnings, no orphans', function()
    local st = library.stats()
    assert(st.errors == 0 and st.warnings == 0, 'issues: ' .. (library.issues()[1] and library.issues()[1].msg or ''))
    assert(st.events >= 30 and st.packs == 1)
end)

T('I2 every state of the state machine and every mission has an event; every event has a slot for every speaker', function()
    for _, n in ipairs(state.NAMES) do assert(library.event('STATE_' .. n), 'no event for state ' .. n) end
    for _, n in ipairs(missions.NAMES) do assert(library.event('MISSION_' .. n), 'no event for mission ' .. n) end
    assert(library.event('MISSION_RETURNING'), 'RETURNING from the spec has a (reserved) event')
    local order = library.events()
    for _, id in ipairs(order) do
        for _, sp in ipairs({ 'OFFICER', 'DISPATCH', 'CREW' }) do
            assert(#library.phrases(id, sp, true) >= 1, id .. '/' .. sp .. ' has no phrase (stub or real)')
        end
    end
end)

T('I3 audio file names in the shipped pack are unique and follow <speaker>/<event>_<n>.wav', function()
    local seen = {}
    local order = library.events()
    for _, id in ipairs(order) do
        for _, sp in ipairs({ 'OFFICER', 'DISPATCH', 'CREW' }) do
            for _, p in ipairs(library.phrases(id, sp, true)) do
                assert(p.audio and p.audio:find('^' .. sp:lower() .. '/' .. id:lower() .. '_%d+%.wav$'), 'name: ' .. tostring(p.audio))
                assert(not seen[p.audio_path], 'duplicate audio ' .. p.audio_path); seen[p.audio_path] = true
            end
        end
    end
end)

T('I5 the shipped example pack (from the README) is valid and adds phrases when enabled', function()
    local ex = require 'air_support.voice.packs.example_extra'
    assert(ex.enabled == false, 'shipped disabled')
    ex.enabled = true
    cfg.voice_packs = { 'default', 'example_extra' }
    library.load()
    assert(library.stats().errors == 0 and library.stats().warnings == 0, library.issues()[1] and library.issues()[1].msg or '')
    local t = {}
    for _, x in ipairs(library.texts('STATE_ON_SCENE', 'CREW', false)) do t[x] = true end
    assert(t['Over the area now.'] and t['Copy.'] and t['Roger that.'], 'own phrase + @acks group expanded into the slot')
    assert(t['On scene. We have the area.'], 'default phrases are still there (packs add up)')
    ex.enabled = false
end)

T('I4 stubs are marked and can be silenced as a whole', function()
    local st = library.stats()
    assert(st.stubs > 60 and st.real > 20, 'stubs ' .. st.stubs .. ' real ' .. st.real)
    cfg.voice_play_stubs = false
    assert(library.playable('STATE_REQUESTING', false) == true, 'real DISPATCH line exists')
    assert(library.playable('STATE_IDLE', false) == false, 'stub-only event is silent without stubs')
    assert(library.playable('STATE_IDLE', true) == true)
end)

-- ======================= формы записи фраз и валидация =======================
T('L1 all phrase forms, @group expansion, audio path resolution', function()
    inject_events({ { id = 'X_TEST', title = 't', speakers = { 'DISPATCH', 'CREW' }, priority = 2 } })
    inject_pack('t1', { id = 't1', audio_dir = 'moonloader\\Test\\v\\', groups = { acks = { CREW = { 'Copy.', { 'Roger.', 'g/roger.wav' } } } },
        events = { X_TEST = {
            DISPATCH = { 'plain', { 'pair text', 'dispatch/pair.wav' }, { text = 'full', audio = 'a/b.wav', volume = 0.5, weight = 3 },
                { text = 'off', disabled = true }, { 'abs', 'C:\\snd\\abs.wav' }, { 'game', 'moonloader\\x\\y.wav' } },
            CREW = { 'mine', '@acks' } } } })
    cfg.voice_packs = { 't1' }; library.load()
    local d = library.phrases('X_TEST', 'DISPATCH')
    assert(#d == 5, 'disabled phrase skipped, got ' .. #d)
    assert(d[1].text == 'plain' and d[1].audio_path == nil, 'text only')
    assert(d[2].audio_path == 'moonloader\\Test\\v\\dispatch\\pair.wav', d[2].audio_path)
    assert(d[3].volume == 0.5 and d[3].weight == 3 and d[3].audio_path == 'moonloader\\Test\\v\\a\\b.wav')
    assert(d[4].audio_path == 'C:\\snd\\abs.wav' and d[5].audio_path == 'moonloader\\x\\y.wav', 'absolute paths kept')
    local c = library.texts('X_TEST', 'CREW')
    assert(#c == 3 and c[1] == 'mine' and c[2] == 'Copy.' and c[3] == 'Roger.', 'group expanded: ' .. table.concat(c, '|'))
    assert(library.phrases('X_TEST', 'CREW')[3].audio_path == 'moonloader\\Test\\v\\g\\roger.wav')
    assert(library.stats().errors == 0)
end)

T('L2 validation reports typos without crashing; valid parts still work', function()
    inject_events({ { id = 'E1', title = 't', speakers = { 'DISPATCH', 'GHOST' } } })
    inject_pack('t2', { id = 't2', events = {
        E1 = { DISPATCH = { 'ok', 42, { text = '' }, '@nogroup', { text = 'bad audio', audio = 7 } }, CREWW = { 'typo speaker' } },
        E_NOPE = { DISPATCH = { 'x' } },
        E2 = 'not a table' } })
    cfg.voice_packs = { 't2' }
    library.load()
    assert(issue_has('нет в events.lua', 'warn'), 'unknown event reported')
    assert(issue_has('CREWW', 'warn'), 'speaker typo reported')
    assert(issue_has('GHOST', 'warn'), 'event refers to an unknown speaker')
    assert(issue_has('нет общего набора', 'error'), 'missing group reported')
    assert(issue_has('пустой', 'error') or issue_has('пуст', 'error'), 'empty text reported')
    assert(issue_has('должна быть строкой или таблицей', 'error'), 'wrong entry type reported')
    assert(issue_has('audio должен быть строкой', 'error'), 'bad audio field reported')
    assert(#library.phrases('E1', 'DISPATCH') == 2, 'valid phrases kept: ' .. #library.phrases('E1', 'DISPATCH'))
end)

T('L3 a broken pack file is reported and the other packs keep working', function()
    package.preload['air_support.voice.packs.broken'] = function() error('синтаксис сломан') end
    cfg.voice_packs = { 'broken', 'default' }
    library.load()
    assert(issue_has('broken', 'error') and issue_has('не загрузился', 'error'))
    assert(library.playable('STATE_REQUESTING', false), 'default pack still loaded')
    cfg.voice_packs = { 'ghost_pack_that_does_not_exist', 'default' }
    library.load()
    assert(issue_has('ghost_pack', 'error') and library.playable('STATE_REQUESTING', false))
end)

T('L4 packs add up; disabled pack and removed pack contribute nothing', function()
    inject_events({ { id = 'E1', title = 't', speakers = { 'CREW' } } })
    inject_pack('a', { id = 'a', events = { E1 = { CREW = { 'from a' } } } })
    inject_pack('b', { id = 'b', events = { E1 = { CREW = { 'from b' } } } })
    inject_pack('c', { id = 'c', enabled = false, events = { E1 = { CREW = { 'from c' } } } })
    cfg.voice_packs = { 'a', 'b', 'c' }; library.load()
    local t = library.texts('E1', 'CREW'); table.sort(t)
    assert(table.concat(t, '|') == 'from a|from b', table.concat(t, '|'))
    local _, off = library.packs(); assert(off[1] == 'c')
    cfg.voice_packs = { 'a' }; library.load()
    assert(table.concat(library.texts('E1', 'CREW'), '|') == 'from a')
end)

T('L5 duplicate event ids and unknown speakers in the registry are reported', function()
    inject_events({ { id = 'D', title = 'one', speakers = { 'CREW' } }, { id = 'D', title = 'two', speakers = { 'CREW' } }, { title = 'no id' } })
    library.load()
    assert(issue_has('повторяется', 'error') and issue_has('без строкового id', 'error'))
end)

T('L6 reload picks up manual edits on disk', function()
    local path = _G.TEST_ROOT .. '/lib/air_support/voice/packs/tmp_edit_test.lua'
    local function write(text)
        local f = assert(io.open(path, 'w'))
        f:write("return { id = 'tmp_edit_test', events = { STATE_ON_SCENE = { CREW = { '" .. text .. "' } } } }\n"); f:close()
    end
    write('first version')
    local ok, err = pcall(function()
        cfg.voice_packs = { 'tmp_edit_test' }; library.load()
        assert(library.texts('STATE_ON_SCENE', 'CREW')[1] == 'first version')
        write('second version, edited by hand')
        library.reload()
        assert(library.texts('STATE_ON_SCENE', 'CREW')[1] == 'second version, edited by hand', 'reload must re-read the file')
    end)
    os.remove(path)
    assert(ok, err)
end)

-- ======================= директор =======================
T('D1 an event is an exchange: officer, dispatcher, crew in the order of the registry', function()
    assert(director.fire('STATE_REQUESTING') == true)
    drain()
    assert(speakers_said() == 'OFFICER,DISPATCH,CREW', speakers_said())
    assert(said[1].text:find('%[STUB%] OFFICER / STATE_REQUESTING'), said[1].text)
    local real = false
    for _, m in ipairs(said) do if m.sp == 'DISPATCH' and not m.text:find('STUB', 1, true) then real = true end end
    assert(real, 'the dispatcher slot has a real line, not a stub')
end)

T('D2 cooldown per event; a silent event neither sounds nor burns its cooldown', function()
    cfg.voice_play_stubs = false
    assert(director.fire('STATE_IDLE') == false)                            -- заглушек нет, настоящих нет, но событие и так выключено
    local ok, why = director.fire('TARGET_STATIONARY'); assert(ok == true)
    local ok2, why2 = director.fire('TARGET_STATIONARY')
    assert(ok2 == false and why2 == 'cooldown', tostring(why2))
    -- «тишина»: событие без единой произносимой фразы не занимает cooldown
    inject_events({ { id = 'QUIET', title = 'q', speakers = { 'CREW' }, cooldown = 10 } })
    inject_pack('q', { id = 'q', events = { QUIET = { CREW = {} } } }); cfg.voice_packs = { 'q' }; library.load(); director.reset()
    local okq, whyq = director.fire('QUIET'); assert(okq == false and whyq == 'silent')
    inject_pack('q', { id = 'q', events = { QUIET = { CREW = { 'now there is a phrase' } } } })
    cfg.voice_packs = { 'q' }; library.load()
    assert(director.fire('QUIET') == true, 'cooldown was not consumed by the silent attempt')
end)

T('D3 group: one winner per tick by priority, losers keep their cooldown, other groups unaffected', function()
    cfg.voice_play_stubs = true
    -- «вышел из машины» (приоритет 4) и «миссия: пешее сопровождение» (2) в одной группе CONTACT
    director.fire('MISSION_FOOT_PURSUIT'); director.fire('TARGET_ON_FOOT')
    drain()
    local texts = {}
    for _, m in ipairs(said) do texts[#texts + 1] = m.text end
    local joined = table.concat(texts, '|')
    assert(joined:find('TARGET_ON_FOOT', 1, true) or joined:find('on foot', 1, true), 'higher priority won: ' .. joined)
    assert(not joined:find('MISSION_FOOT_PURSUIT', 1, true), 'lower priority suppressed: ' .. joined)
    -- проигравший не потерял cooldown (проверяем сразу, пока cooldown 10 с не мог истечь сам)
    said = {}; radio.reset(); install_sink()
    director.fire('MISSION_FOOT_PURSUIT'); director.fire('TARGET_ON_FOOT'); radio.update()
    assert(director.fire('MISSION_FOOT_PURSUIT') == true, 'suppressed event may fire again right away')
    director.reset(); radio.reset(); install_sink()
    -- разные группы не мешают друг другу
    said = {}; director.reset(); radio.reset(); install_sink()
    director.fire('TARGET_LOST'); director.fire('CMD_HOLD'); drain()
    local both = {}
    for _, m in ipairs(said) do both[#both + 1] = m.text end
    local j = table.concat(both, '|')
    assert(j:find('CMD_HOLD', 1, true) or j:find('holding on the area', 1, true) or j:find('observe the area', 1, true), 'ungrouped event plays: ' .. j)
    assert(j:find('TARGET_LOST', 1, true) or j:find('sight', 1, true) or j:find('visual', 1, true), 'lost plays: ' .. j)
end)

T('D4 no immediate repeats; weight 0 never; heavy weight dominates', function()
    inject_events({ { id = 'W', title = 'w', speakers = { 'CREW' } } })
    inject_pack('w', { id = 'w', events = { W = { CREW = { { 'heavy', weight = 20 }, { 'never', weight = 0 }, { 'rare' } } } } })
    cfg.voice_packs = { 'w' }; library.load(); director.reset()
    local counts, last = { heavy = 0, rare = 0, never = 0 }, nil
    for i = 1, 400 do
        director.reset()
        radio.reset(); install_sink()
        director.fire('W', { cooldown = 0 }); radio.update(); pump(0.05)
        local m = said[1] and said[1].text
        if m then counts[m] = (counts[m] or 0) + 1 end
        radio.flush()
    end
    assert(counts.never == 0, 'weight 0 must never play')
    assert(counts.heavy > counts.rare * 5, 'weights respected: ' .. counts.heavy .. ' vs ' .. counts.rare)
    -- подряд без повторов (history живёт между вызовами, поэтому без reset)
    director.reset(); radio.reset(); install_sink()
    inject_pack('w', { id = 'w', events = { W = { CREW = { 'one', 'two', 'three' } } } }); library.load()
    for i = 1, 40 do
        director.fire('W', { cooldown = 0 }); drain(20)
    end
    local repeats = 0
    for i = 2, #said do if said[i].text == said[i - 1].text then repeats = repeats + 1 end end
    assert(#said >= 35, 'enough lines were actually spoken: ' .. #said)
    assert(repeats == 0, 'immediate repeats: ' .. repeats)
end)

T('D5 stubs switch: with stubs off only real lines are heard', function()
    cfg.voice_play_stubs = false
    director.fire('STATE_REQUESTING'); drain()
    assert(speakers_said() == 'DISPATCH', speakers_said())
    for _, m in ipairs(said) do assert(not m.text:find('STUB', 1, true)) end
    said = {}
    director.fire('MISSION_AREA_SURVEILLANCE'); drain()
    assert(#said == 0, 'stub-only event is silent')
end)

T('D5b stubs can be limited to chosen speakers, one at a time', function()
    cfg.voice_play_stubs = true
    cfg.voice_stub_speakers = { 'DISPATCH' }
    local ok, err = pcall(function()
        director.fire('MISSION_AREA_SURVEILLANCE'); drain()
        assert(speakers_said() == 'DISPATCH', 'only the chosen speaker is heard: ' .. speakers_said())
        said = {}; radio.reset(); install_sink()
        director.fire('STATE_ON_SCENE'); drain()
        assert(speakers_said() == 'DISPATCH,CREW', 'chosen stub + the real crew line: ' .. speakers_said())
        cfg.voice_stub_speakers = { 'OFFICER' }
        said = {}; radio.reset(); install_sink()
        assert(director.fire('MISSION_STANDBY') == true)
        drain()
        assert(speakers_said() == 'OFFICER', speakers_said())
        cfg.voice_stub_speakers = {}
        assert(library.playable('MISSION_AREA_SURVEILLANCE', (function() return function(sp) return false end end)()) == false)
        said = {}; radio.reset(); install_sink(); director.reset()
        assert(director.fire('MISSION_AREA_SURVEILLANCE') == false, 'empty list = no stubs, nothing to say')
    end)
    cfg.voice_stub_speakers = nil
    assert(ok, err)
end)

T('D6 validity: cancel silences ordinary lines, not leaving/closing ones; shutdown silences all; always bypasses', function()
    local cancelled, dead = false, false
    director.set_validity(function() return not cancelled and not dead end, function() return not dead end)
    cancelled = true
    director.fire('TARGET_VISUAL'); director.fire('STATE_LEAVING'); drain()
    for _, m in ipairs(said) do assert(not m.text:find('TARGET_VISUAL', 1, true) and not m.text:find('visual', 1, true), 'stale line played: ' .. m.text) end
    local leaving = false
    for _, m in ipairs(said) do if m.text:find('STATE_LEAVING', 1, true) or m.text:find('leaving', 1, true) or m.text:find('departing', 1, true) or m.text:find('Breaking off', 1, true) then leaving = true end end
    assert(leaving, 'leaving line survives a cancel: ' .. speakers_said())
    said = {}; radio.reset(); install_sink(); dead = true
    director.fire('STATE_LEAVING'); director.fire('CMD_CANCEL', { always = true }); drain()
    local acks = 0
    for _, m in ipairs(said) do if m.sp == 'DISPATCH' and (m.text:find('cancel', 1, true) or m.text:find('Recalling', 1, true) or m.text:find('CMD_CANCEL', 1, true)) then acks = acks + 1 end end
    assert(acks >= 1, 'always bypasses validity')
    for _, m in ipairs(said) do assert(not m.text:find('STATE_LEAVING', 1, true), 'hard stop silences ignore_cancel events too') end
    director.set_validity(nil, nil)
end)

T('D7 auto triggers: state entry, mission switch; disabled events never fire', function()
    director.set_validity(nil, nil)
    cfg.voice_play_stubs = true
    state.set('REQUESTING', 't'); state.set('DISPATCHING', 't')
    drain()
    local t = {}
    for _, m in ipairs(said) do t[#t + 1] = m.text end
    local j = table.concat(t, '|')
    assert(j:find('STATE_REQUESTING', 1, true) and j:find('STATE_DISPATCHING', 1, true), 'both state entries sounded: ' .. j)
    said = {}; radio.reset(); install_sink()
    director.mission_changed('AREA_SURVEILLANCE', function() return true end)
    drain()
    assert(#said >= 1 and said[1].text:find('MISSION_AREA_SURVEILLANCE', 1, true), 'mission switch sounded')
    said = {}; radio.reset(); install_sink()
    assert(director.fire('STATE_IDLE') == false and director.fire('MISSION_RETURNING') == false, 'reserved events are off')
    state.reset(); state.set('REQUESTING', 't'); state.set('CLEANUP', 't', true); state.set('IDLE', 't', true)
    drain(); radio.flush()
    for _, m in ipairs(said) do assert(not m.text:find('STATE_IDLE', 1, true), 'IDLE is never spoken') end
end)

T('D8 unknown event: one warning, no error; flush leaves nothing behind', function()
    assert(director.fire('NO_SUCH_EVENT') == false)
    assert(director.fire('NO_SUCH_EVENT') == false)
    director.fire('STATE_REQUESTING'); director.fire('CMD_TARGET')
    assert(director.pending_count() == 2)
    radio.flush()
    assert(director.pending_count() == 0 and radio.pending() == 0 and radio.current() == nil and radio.idle())
end)

T('D9 interruption: a critical line cuts a lower priority one', function()
    director.fire('STATE_ON_SCENE', { cooldown = 0 }); radio.update(); pump(0.7); radio.update()
    local cur = radio.current(); assert(cur and cur.event == 'STATE_ON_SCENE', 'playing')
    director.fire('CMD_CANCEL', { always = true }); radio.update(); pump(0.2); radio.update()
    assert(radio.current() and radio.current().event == 'CMD_CANCEL', 'interrupted by the cancel line')
    assert((said.cleared or 0) >= 1, 'subtitle cleared on interrupt')
end)

-- ======================= звук =======================
-- Детерминированные данные: ONE говорит экипаж (1 фраза со звуком), TWO критичная реплика диспетчера
local P_ONE = 'moonloader\\T\\crew\\one.wav'
local P_TWO = 'moonloader\\T\\d\\two.wav'
local function audio_fixture(volume)
    inject_events({ { id = 'ONE', title = 't', speakers = { 'CREW' }, priority = 3 },
        { id = 'TWO', title = 't2', speakers = { 'DISPATCH' }, priority = 5, interrupt = true, ignore_cancel = true } })
    inject_pack('one', { id = 'one', audio_dir = 'moonloader\\T\\', events = {
        ONE = { CREW = { { text = 'crew line with a recording', audio = 'crew/one.wav', volume = volume } } },
        TWO = { DISPATCH = { { 'interrupt line', 'd/two.wav' } } } } })
    cfg.voice_packs = { 'one' }; library.load(); director.reset(); radio.reset(); install_sink()
end

T('A1 audio plays when the file exists, with the right volume; missing file = subtitle only', function()
    audio_fixture(0.8)
    A.files[P_ONE] = true
    cfg.voice_volume = 0.5
    director.fire('ONE'); drain(10)
    assert(#A.plays == 1 and A.plays[1].path == P_ONE, 'played ' .. #A.plays)
    assert(math.abs(A.plays[1].vol - 0.4) < 1e-6, 'volume = voice_volume * speaker * phrase = 0.5*1*0.8: ' .. tostring(A.plays[1].vol))
    assert(#said == 1, 'subtitle shown too')
    reset_audio(); said = {}; radio.reset(); install_sink()
    director.fire('ONE', { cooldown = 0 }); drain(10)
    assert(#A.plays == 0 and #A.loads == 0 and #said == 1, 'no file: nothing loaded, subtitle still shown')
end)

T('A2 stream stops at the end, on interrupt and on flush; streams are cached and released', function()
    audio_fixture(1.0)
    A.files[P_ONE], A.files[P_TWO] = true, true
    director.fire('ONE'); drain(10)
    assert(#A.plays == 1 and #A.stops == 1, 'stopped at the natural end: plays=' .. #A.plays .. ' stops=' .. #A.stops)
    -- прерывание
    reset_audio(); A.files[P_ONE], A.files[P_TWO] = true, true
    radio.reset(); install_sink(); audio.release_all()
    director.fire('ONE', { cooldown = 0 }); radio.update(); pump(0.7); radio.update()
    director.fire('TWO'); radio.update(); pump(0.2); radio.update()
    assert(#A.stops >= 1, 'first stream stopped by the interrupt, stops=' .. #A.stops)
    assert(#A.plays == 2, 'interrupting line started its own recording')
    -- flush
    local before = #A.stops
    radio.flush()
    assert(#A.stops > before, 'flush stops the current stream')
    -- кэш и освобождение
    audio.release_all(); reset_audio(); A.files[P_ONE] = true   -- сначала освободить старые потоки, потом обнулить счётчики
    for _ = 1, 3 do radio.reset(); install_sink(); director.fire('ONE', { cooldown = 0 }); drain(10) end
    local loads = 0; for _, l in ipairs(A.loads) do if l == P_ONE then loads = loads + 1 end end
    assert(loads == 1, 'cached: loaded ' .. loads .. ' times')
    audio.release_all()
    assert(#A.released == 1, 'released ' .. #A.released)
end)

T('A3 subtitle lasts as long as the recording when the API reports its length', function()
    audio_fixture(1.0)
    A.files[P_ONE] = true; A.lens[P_ONE] = 9.0
    director.fire('ONE'); drain(15)
    assert(said[1].dur >= 9.0 and said[1].dur <= 9.6, 'duration follows the file: ' .. said[1].dur)
    said = {}; radio.reset(); install_sink(); A.lens = {}
    director.fire('ONE', { cooldown = 0 }); drain(15)
    assert(said[1].dur < 6.0, 'estimated from the text when no length is available: ' .. said[1].dur)
end)

T('A4 broken audio API never breaks the call: failed load, missing functions', function()
    audio_fixture(1.0)
    A.files[P_ONE] = true
    A.fail_load = true
    director.fire('ONE'); drain(10)
    assert(#said == 1 and #A.plays == 0, 'subtitle shown, nothing played')
    -- загрузка кидает исключение: реплика не должна пострадать
    A.fail_load = false; said = {}; radio.reset(); install_sink(); audio.release_all()
    local real_load = loadAudioStream
    loadAudioStream = function() error('codec exploded') end
    local okThrow, errThrow = pcall(function() director.fire('ONE', { cooldown = 0 }); drain(10) end)
    loadAudioStream = real_load
    assert(okThrow, 'exception in loadAudioStream leaked: ' .. tostring(errThrow))
    assert(#said == 1, 'subtitle still shown after a throwing codec')
    local saved = { loadAudioStream, setAudioStreamState }
    loadAudioStream, setAudioStreamState = nil, nil
    A.fail_load = false; said = {}; radio.reset(); install_sink(); audio.release_all()
    director.fire('ONE', { cooldown = 0 }); drain(10)
    loadAudioStream, setAudioStreamState = saved[1], saved[2]
    assert(#said == 1, 'no audio API: subtitles only')
end)

T('A5 shutdown releases audio streams', function()
    audio_fixture(1.0)
    A.files[P_ONE] = true
    director.fire('ONE'); drain(10)
    assert(#A.loads == 1, 'loads ' .. #A.loads)
    air.shutdown('terminate')
    assert(#A.released == 1, 'released at shutdown: ' .. #A.released)
end)

-- ======================= сквозные сценарии =======================
T('E1 a call with stubs on: all three speakers are heard, order and labels are right, nothing leaks', function()
    cfg.voice_play_stubs = true
    manager.request('')
    assert(run_until(function() return state.get() == 'ON_SCENE' end, 400), 'never on scene: ' .. state.get())
    assert(said[1].sp == 'OFFICER', 'the call starts with the officer: ' .. speakers_said())
    local seen = {}
    for _, m in ipairs(said) do seen[m.sp] = true end
    assert(seen.OFFICER and seen.DISPATCH and seen.CREW, 'all three speakers: ' .. speakers_said())
    -- внутри обмена порядок OFFICER -> DISPATCH -> CREW
    local i_off, i_dis
    for i, m in ipairs(said) do
        if not i_off and m.sp == 'OFFICER' and m.text:find('STATE_REQUESTING', 1, true) then i_off = i end
        if i_off and not i_dis and m.sp == 'DISPATCH' then i_dis = i end
    end
    assert(i_off and i_dis and i_off < i_dis, 'officer before dispatcher in the exchange')
    manager.cancel()
    assert(run_until(function() return state.get() == 'IDLE' end, 400), 'stuck ' .. state.get())
    no_leak()
    assert(radio.pending() == 0 and director.pending_count() == 0)
end)

T('E2 the same call with stubs off sounds like before (real lines only, no officer)', function()
    cfg.voice_play_stubs = false
    manager.request('')
    assert(run_until(function() return state.get() == 'ON_SCENE' end, 200), 'never on scene: ' .. state.get())
    for _, m in ipairs(said) do assert(m.sp ~= 'OFFICER' and not m.text:find('STUB', 1, true), 'unexpected: ' .. m.sp .. ' ' .. m.text) end
    assert(#said >= 3, 'ack, assignment, airborne, on scene: ' .. #said)
    manager.cancel(); run_until(function() return state.get() == 'IDLE' end, 400); no_leak()
end)

T('E4 after /cancelair the closing dialogue is heard in order: cancel ack, leaving, call closed', function()
    cfg.voice_play_stubs = false
    manager.request('')
    assert(run_until(function() return state.get() == 'ON_SCENE' end, 200), 'never on scene')
    said = {}
    manager.cancel()
    assert(run_until(function() return state.get() == 'IDLE' end, 300), 'stuck ' .. state.get())
    local cancel_texts, leave_texts, close_texts = {}, {}, {}
    for _, t in ipairs(library.texts('CMD_CANCEL', 'DISPATCH', false)) do cancel_texts[t] = true end
    for _, t in ipairs(library.texts('STATE_LEAVING', 'CREW', false)) do leave_texts[t] = true end
    for _, t in ipairs(library.texts('STATE_CLEANUP', 'DISPATCH', false)) do close_texts[t] = true end
    local i_c, i_l, i_x
    for i, m in ipairs(said) do
        if cancel_texts[m.text] and not i_c then i_c = i end
        if leave_texts[m.text] and not i_l then i_l = i end
        if close_texts[m.text] and not i_x then i_x = i end
    end
    assert(i_c and i_l and i_x, 'all three closing lines heard: cancel=' .. tostring(i_c) .. ' leaving=' .. tostring(i_l) .. ' closed=' .. tostring(i_x))
    assert(i_c < i_l and i_l < i_x, 'in order')
    no_leak()
end)

T('E5 shutdown while the closing dialogue is playing ends the call at once', function()
    cfg.voice_play_stubs = true
    manager.request('')
    assert(run_until(function() return state.get() == 'ON_SCENE' end, 400), 'never on scene')
    manager.cancel()
    assert(run_until(function() return state.get() == 'CLEANUP' or state.get() == 'LEAVING' end, 120), 'never closing: ' .. state.get())
    air.shutdown('terminate')
    assert(run_until(function() return state.get() == 'IDLE' end, 20), 'closing wait must not hold the shutdown: ' .. state.get())
    no_leak()
    assert(radio.pending() == 0 and director.pending_count() == 0)
end)

T('E6 operator dies during the closing dialogue: the call ends immediately, not after the whole dialogue', function()
    cfg.voice_play_stubs = true
    manager.request('')
    assert(run_until(function() return state.get() == 'ON_SCENE' end, 400), 'never on scene')
    manager.cancel()
    assert(run_until(function() return state.get() == 'CLEANUP' end, 200), 'never reached CLEANUP: ' .. state.get())
    assert(radio.current() ~= nil or radio.pending() > 0, 'closing dialogue is still going')
    samp.dead = true
    assert(run_until(function() return state.get() == 'IDLE' end, 4), 'must not wait for the rest of the dialogue: ' .. state.get())
    samp.dead = false
    no_leak()
end)

T('E3 /airdbg voice: summary, check, list, say, reload and bad input do not crash', function()
    local probe = require 'air_support.probe'
    cfg.voice_play_stubs = true
    manager.init()                                   -- настоящий sink диспетчера (субтитры / чат)
    world.chat = {}
    probe.voice('')
    probe.voice('check'); probe.voice('list'); probe.voice('reload'); probe.voice('nonsense')
    probe.voice('say')
    probe.voice('say NO_SUCH_EVENT')
    probe.voice('say STATE_ON_SCENE')
    for _ = 1, 400 do pump(0.1) if state.get() == 'IDLE' and radio.idle() then end end
    local heard = false
    for _, m in ipairs(world.chat or {}) do if m:find('STATE_ON_SCENE', 1, true) or m:find('On scene', 1, true) or m:find('AIR UNIT', 1, true) then heard = true end end
    assert(heard, 'preview played through the dispatcher sink')
    assert(not require('air_support.hud.renderer').is_running(), 'preview cleaned up after itself')
end)

if #fail > 0 then real_print('FAIL:\n  ' .. table.concat(fail, '\n  ')); os.exit(1) end
real_print('ALL VOICE TESTS PASSED')
