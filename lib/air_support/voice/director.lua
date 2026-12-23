-- air_support/voice/director.lua
-- Директор голоса: решает, КТО и КОГДА говорит. Принимает события (fire), подавляет дубли
-- внутри групп, выбирает фразы (без подряд идущих повторов) и ставит реплики диалога в очередь
-- радио в порядке events.lua. Сами фразы и их звук: voice/library.lua, dispatch/radio.lua.
local cfg     = require 'air_support.config'
local log     = require 'air_support.logger'
local state   = require 'air_support.state'
local library = require 'air_support.voice.library'
local radio   = require 'air_support.dispatch.radio'

local M = {}

local pending, last_fire, history, group_last = {}, {}, {}, {}
local seq = 0
local live_valid, alive_valid = nil, nil -- условия актуальности от диспетчера: «вызов идёт и не отменён» / «система жива»
local inited = false
local warned_unknown = {}

-- Какие заглушки звучат: voice_play_stubs (все вкл/выкл) и необязательный список говорящих voice_stub_speakers
local function allow_stubs()
    if cfg.voice_play_stubs == false then return false end
    local only = cfg.voice_stub_speakers
    if type(only) ~= 'table' then return true end
    return function(speaker)
        for _, s in ipairs(only) do if s == speaker then return true end end
        return false
    end
end

function M.set_validity(live_fn, alive_fn) live_valid, alive_valid = live_fn, alive_fn end

-- Событие. ctx: valid() -> актуально ли, always=true (игнорировать default_valid, например отмена),
-- priority / cooldown (переопределяют реестр). Возвращает true или false, причина.
function M.fire(id, ctx)
    ctx = ctx or {}
    local def = library.event(id)
    if not def then
        if not warned_unknown[id] then warned_unknown[id] = true; log.warn('voice: неизвестное событие «%s»', tostring(id)) end
        return false, 'unknown_event'
    end
    if def.enabled == false then return false, 'disabled' end
    local now = os.clock()
    local cd = ctx.cooldown or def.cooldown or 0
    if last_fire[id] and now - last_fire[id] < cd then return false, 'cooldown' end
    if not library.playable(id, allow_stubs()) then return false, 'silent' end
    last_fire[id] = now
    seq = seq + 1
    pending[#pending + 1] = { id = id, def = def, ctx = ctx, t = now, seq = seq }
    return true
end

-- Выбор фразы слота: не повторяем подряд, учитываем weight
local function pick(event, speaker)
    local list = library.phrases(event, speaker, allow_stubs())
    local n = #list
    if n == 0 then return nil end
    local key = event .. '|' .. speaker
    local hist = history[key] or {}
    local used = {}
    for _, i in ipairs(hist) do used[i] = true end
    local pool, total = {}, 0
    for i = 1, n do
        if not used[i] and list[i].weight > 0 then pool[#pool + 1] = i; total = total + list[i].weight end
    end
    if #pool == 0 then -- все недавно звучали: запрещаем только самую последнюю
        for i = 1, n do
            if i ~= hist[#hist] and list[i].weight > 0 then pool[#pool + 1] = i; total = total + list[i].weight end
        end
    end
    if #pool == 0 then pool[1], total = 1, 1 end
    local r, idx = math.random() * total, pool[#pool]
    for _, i in ipairs(pool) do
        r = r - (list[i].weight > 0 and list[i].weight or 1)
        if r <= 0 then idx = i; break end
    end
    hist[#hist + 1] = idx
    while #hist > math.max(1, n - 1) do table.remove(hist, 1) end
    history[key] = hist
    return list[idx]
end

local function make_valid(ctx, def)
    return function()
        if not ctx.always then
            local gate = def.ignore_cancel and alive_valid or live_valid   -- уход и закрытие вызова звучат и после отмены
            if gate and not gate() then return false end
        end
        if ctx.valid and not ctx.valid() then return false end
        return true
    end
end

local function enqueue_exchange(p)
    local def, ctx = p.def, p.ctx
    local prio = ctx.priority or def.priority or 1
    local valid = make_valid(ctx, def)
    for _, speaker in ipairs(def.speakers) do
        local phrase = pick(def.id, speaker)
        if phrase then
            radio.enqueue({
                event = def.id, speaker = speaker, text = phrase.text,
                audio_path = phrase.audio_path, volume = phrase.volume,
                priority = prio, interrupt = def.interrupt,
                created = p.t, expire = p.t + (def.max_age or 20), valid = valid,
            })
        end
    end
end

-- Раз в тик радио: разрешить события, накопленные с прошлого раза
function M.update()
    if #pending == 0 then return end
    local now = os.clock()
    local batch = pending
    pending = {}

    local best = {} -- группа -> лучшее событие этого тика (при равенстве побеждает раньше сработавшее)
    for _, p in ipairs(batch) do
        local g = p.def.group
        if g then
            local cur = best[g]
            local pp, cp = p.ctx.priority or p.def.priority or 1, cur and (cur.ctx.priority or cur.def.priority or 1)
            if not cur or pp > cp then best[g] = p end
        end
    end
    for _, p in ipairs(batch) do
        local g = p.def.group
        local drop = false
        if g then
            if best[g] ~= p then drop = true
            elseif group_last[g] and now - group_last[g] < (cfg.voice_group_window or 1.5) then drop = true end
        end
        if drop then
            last_fire[p.id] = nil -- подавленное событие не должно «съедать» свой cooldown
            log.debug('voice: %s подавлено группой %s', p.id, tostring(g))
        else
            enqueue_exchange(p)
            if g then group_last[g] = now end
        end
    end
end

function M.pending_count() return #pending end
function M.flush_pending() pending = {} end

function M.reset()
    pending, last_fire, history, group_last, warned_unknown = {}, {}, {}, {}, {}
end

-- Автозапуск событий по состояниям системы (events.lua, поле on.state)
function M.init()
    if inited then return end
    inited = true
    state.on_change(function(_, new)
        local order = library.events()
        for _, id in ipairs(order) do
            local def = library.event(id)
            if def.on and def.on.state == new then M.fire(id) end
        end
    end)
end

-- Автозапуск по смене миссии (вызывает mission/manager.lua). fresh() -> ещё актуально ли.
function M.mission_changed(name, fresh)
    local order = library.events()
    for _, id in ipairs(order) do
        local def = library.event(id)
        if def.on and def.on.mission == name then M.fire(id, { valid = fresh }) end
    end
end

-- Проиграть событие прямо сейчас, минуя cooldown (отладка: /airdbg voice say ID)
function M.preview(id) return M.fire(id, { always = true, cooldown = 0 }) end

return M
