-- air_support/dispatch/radio.lua
-- Очередь воспроизведения реплик: приоритеты, прерывание, устаревание, пауза между репликами.
-- Куда показывается текст (субтитры или чат) определяет sink; звук реплики играет audio/manager.
-- Что и когда говорить решает voice/director.lua; сюда реплики приходят готовыми (enqueue).
-- Вызывать M.update() регулярно (раз в ~100 мс).
local cfg     = require 'air_support.config'
local log     = require 'air_support.logger'
local audio   = require 'air_support.audio.manager'
local library = require 'air_support.voice.library'

local M = {}

local queue, playing = {}, nil
local last_end = -1e9
local seq = 0
local sink_show, sink_clear, click_fn

local function director() return require 'air_support.voice.director' end

-- sink_show(speaker, text, duration, priority); sink_clear() убирает показанное
function M.set_sink(show, clear) sink_show, sink_clear = show, clear end
function M.set_click(fn) click_fn = fn end

local function sort_queue()
    table.sort(queue, function(a, b)
        if a.priority ~= b.priority then return a.priority > b.priority end
        return a.seq < b.seq
    end)
end

-- Готовая реплика от директора: {event, speaker, text, audio_path, volume, priority, interrupt,
-- created, expire, valid}
function M.enqueue(msg)
    seq = seq + 1
    msg.seq = seq
    msg.created = msg.created or os.clock()
    msg.expire = msg.expire or (msg.created + 20)
    queue[#queue + 1] = msg
    sort_queue()
end

-- Совместимость: radio.say(событие, ctx) = director.fire
function M.say(event, ctx) return director().fire(event, ctx) end

local function start(msg, now)
    local dur = math.max(cfg.subtitle_duration, 0.8 + #msg.text / cfg.subtitle_chars_per_sec)
    local sp = library.speaker(msg.speaker) or {}
    if msg.audio_path then
        local vol = (cfg.voice_volume or 1.0) * (sp.volume or 1.0) * (msg.volume or 1.0)
        msg.handle = audio.play(msg.audio_path, vol)
        local len = msg.handle and audio.length(msg.handle)
        if len then dur = math.max(cfg.subtitle_duration, len + 0.25) end -- субтитр держится, пока звучит запись
    end
    msg.ends = now + dur
    playing = msg
    if click_fn and sp.click ~= false then pcall(click_fn) end
    if sink_show then
        local ok, err = pcall(sink_show, msg.speaker, msg.text, dur, msg.priority)
        if not ok then log.warn('radio sink failed: %s', tostring(err)) end
    end
end

local function stop_playing(now)
    if playing then
        if playing.handle then audio.stop(playing.handle) end
        if sink_clear then pcall(sink_clear) end
    end
    playing = nil
    last_end = now
end

function M.update()
    director().update()
    local now = os.clock()
    if playing and now >= playing.ends then stop_playing(now) end

    for i = #queue, 1, -1 do -- устаревшие реплики не воспроизводятся
        local q = queue[i]
        local stale = now > q.expire
        if not stale and q.valid then
            local ok, v = pcall(q.valid)
            stale = not (ok and v)
        end
        if stale then table.remove(queue, i) end
    end
    if #queue == 0 then return end

    local nxt = queue[1]
    if playing then
        if nxt.interrupt and nxt.priority > playing.priority then
            stop_playing(now)
            table.remove(queue, 1)
            start(nxt, now)
        end
        return
    end
    if now - last_end < cfg.radio_gap then return end
    if nxt.priority < 3 and now - last_end < cfg.radio_cooldown then return end
    table.remove(queue, 1)
    start(nxt, now)
end

function M.idle() return playing == nil and #queue == 0 and director().pending_count() == 0 end
function M.current() return playing end
function M.pending() return #queue end

-- очистка очереди и показанного (отмена, shutdown)
function M.flush()
    queue = {}
    director().flush_pending()
    if playing then
        if playing.handle then audio.stop(playing.handle) end
        if sink_clear then pcall(sink_clear) end
    end
    playing = nil
    last_end = os.clock()
end

function M.reset()
    M.flush()
    director().reset()
    seq = 0
    last_end = -1e9
end

return M
