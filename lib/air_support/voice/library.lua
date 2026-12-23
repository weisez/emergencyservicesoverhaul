-- air_support/voice/library.lua
-- Загрузчик фраз: читает говорящих (speakers.lua), события (events.lua) и паки (packs/*.lua),
-- проверяет их на опечатки и собирает единый набор фраз на слот (событие + говорящий).
-- Сломанный пак или фраза никогда не роняют игру: проблема попадает в отчёт (/airdbg voice check),
-- остальное продолжает работать. Ничего не знает ни про радио, ни про звук.
local cfg = require 'air_support.config'
local log = require 'air_support.logger'

local M = {}

local compiled -- { speakers, events (map id -> def), order (список id), phrases[event][speaker] = {...}, issues, stats }

local function issue(level, fmt, ...)
    local ok, msg = pcall(string.format, fmt, ...)
    compiled.issues[#compiled.issues + 1] = { level = level, msg = ok and msg or tostring(fmt) }
end

local function load_module(name)
    local ok, mod = pcall(require, name)
    if not ok then return nil, tostring(mod) end
    return mod
end

local function is_absolute(path) return path:match('^%a:') ~= nil or path:lower():match('^moonloader[\\/]') ~= nil end

local function resolve_audio(audio, pack)
    if type(audio) ~= 'string' or audio == '' then return nil end
    audio = audio:gsub('/', '\\')
    if is_absolute(audio) then return audio end
    local dir = pack.audio_dir or (cfg.voice_audio_root .. tostring(pack.id) .. '\\')
    if dir:sub(-1) ~= '\\' then dir = dir .. '\\' end
    return dir .. audio
end

-- Одна запись фразы -> нормализованная таблица или nil
local function normalize(entry, pack, where)
    local text, audio, volume, weight
    if type(entry) == 'string' then
        text = entry
    elseif type(entry) == 'table' then
        if entry.disabled then return nil end
        text, audio = entry.text or entry[1], entry.audio or entry[2]
        volume, weight = entry.volume, entry.weight
    else
        issue('error', '%s: фраза должна быть строкой или таблицей, а не %s', where, type(entry))
        return nil
    end
    if type(text) ~= 'string' or text == '' then
        issue('error', '%s: у фразы пустой или не строковый text', where)
        return nil
    end
    if audio ~= nil and type(audio) ~= 'string' then
        issue('error', '%s: audio должен быть строкой (фраза «%s»)', where, text)
        audio = nil
    end
    return {
        text = text, audio = audio, audio_path = resolve_audio(audio, pack),
        volume = tonumber(volume) or 1.0, weight = math.max(0.0, tonumber(weight) or 1.0),
        stub = text:sub(1, 6) == '[STUB]', pack = pack.id,
    }
end

local function add_slot(event, speaker, entry, pack, groups)
    local where = string.format('пак %s, %s.%s', tostring(pack.id), event, speaker)
    local list = compiled.phrases[event][speaker]
    if type(entry) == 'string' and entry:sub(1, 1) == '@' then
        local g = groups and groups[entry:sub(2)]
        if type(g) ~= 'table' then issue('error', '%s: нет общего набора «%s» (groups.%s)', where, entry, entry:sub(2)); return end
        for _, e in ipairs(g[speaker] or {}) do
            local n = normalize(e, pack, where .. ' (из ' .. entry .. ')')
            if n then list[#list + 1] = n end
        end
        return
    end
    local n = normalize(entry, pack, where)
    if n then list[#list + 1] = n end
end

local function load_pack(name)
    local pack, err = load_module('air_support.voice.packs.' .. tostring(name))
    if not pack then issue('error', 'пак «%s» не загрузился: %s', tostring(name), err); return end
    if type(pack) ~= 'table' then issue('error', 'пак «%s» должен возвращать таблицу', tostring(name)); return end
    pack.id = pack.id or name
    if pack.id ~= name then issue('warn', 'пак «%s»: id внутри файла = «%s», лучше совпадающий с именем файла', name, tostring(pack.id)) end
    if pack.enabled == false then compiled.disabled_packs[#compiled.disabled_packs + 1] = name; return end
    compiled.packs[#compiled.packs + 1] = name

    for event, slots in pairs(pack.events or {}) do
        if not compiled.events[event] then
            issue('warn', 'пак %s: события «%s» нет в events.lua (опечатка или событие удалено), блок пропущен', name, tostring(event))
        elseif type(slots) ~= 'table' then
            issue('error', 'пак %s: блок %s должен быть таблицей по говорящим', name, event)
        else
            for speaker, entries in pairs(slots) do
                if not compiled.speakers[speaker] then
                    issue('warn', 'пак %s: %s.%s: говорящего «%s» нет в speakers.lua (опечатка?), слот пропущен', name, event, tostring(speaker), tostring(speaker))
                elseif type(entries) ~= 'table' then
                    issue('error', 'пак %s: %s.%s должен быть списком фраз', name, event, speaker)
                else
                    for _, entry in ipairs(entries) do add_slot(event, speaker, entry, pack, pack.groups) end
                end
            end
        end
    end
end

-- ---------------- загрузка ----------------
function M.load()
    compiled = { speakers = {}, events = {}, order = {}, phrases = {}, issues = {}, packs = {}, disabled_packs = {}, stats = {} }

    local sp, e1 = load_module('air_support.voice.speakers')
    if type(sp) == 'table' then compiled.speakers = sp else issue('error', 'speakers.lua не загрузился: %s', tostring(e1)) end

    local ev, e2 = load_module('air_support.voice.events')
    if type(ev) == 'table' then
        for i, def in ipairs(ev) do
            if type(def) ~= 'table' or type(def.id) ~= 'string' then
                issue('error', 'events.lua: запись №%d без строкового id', i)
            elseif compiled.events[def.id] then
                issue('error', 'events.lua: id «%s» повторяется', def.id)
            else
                def.speakers = def.speakers or {}
                for _, s in ipairs(def.speakers) do
                    if not compiled.speakers[s] then issue('warn', 'events.lua: %s: говорящего «%s» нет в speakers.lua', def.id, tostring(s)) end
                end
                compiled.events[def.id] = def
                compiled.order[#compiled.order + 1] = def.id
                compiled.phrases[def.id] = {}
                for s in pairs(compiled.speakers) do compiled.phrases[def.id][s] = {} end
            end
        end
    else
        issue('error', 'events.lua не загрузился: %s', tostring(e2))
    end

    for _, name in ipairs(cfg.voice_packs or {}) do load_pack(name) end

    -- статистика
    local total, stubs, with_audio, missing = 0, 0, 0, 0
    local exists = rawget(_G, 'doesFileExist')
    for _, id in ipairs(compiled.order) do
        for _, list in pairs(compiled.phrases[id]) do
            for _, p in ipairs(list) do
                total = total + 1
                if p.stub then stubs = stubs + 1 end
                if p.audio_path then
                    with_audio = with_audio + 1
                    if type(exists) == 'function' then
                        local ok, found = pcall(exists, p.audio_path)
                        if ok and not found then missing = missing + 1 end
                    end
                end
            end
        end
    end
    compiled.stats = { events = #compiled.order, phrases = total, stubs = stubs, real = total - stubs,
        with_audio = with_audio, missing_audio = missing, packs = #compiled.packs }

    local errs, warns = 0, 0
    for _, i in ipairs(compiled.issues) do if i.level == 'error' then errs = errs + 1 else warns = warns + 1 end end
    compiled.stats.errors, compiled.stats.warnings = errs, warns

    -- в игру: только то, что требует внимания, без спама
    for n, i in ipairs(compiled.issues) do
        if n > 5 then log.warn('voice: ещё %d замечаний, полный список: /airdbg voice check', #compiled.issues - 5); break end
        log.warn('voice: %s', i.msg)
    end
    log.debug('voice: паков %d, событий %d, фраз %d (заглушек %d), со звуком %d', #compiled.packs, #compiled.order, total, stubs, with_audio)
    return compiled.stats
end

-- Перечитать файлы с диска (правка руками без перезапуска игры).
-- Сбрасываются ТОЛЬКО данные: говорящие, события и паки. Код (директор, радио) остаётся тем же
-- экземпляром, иначе разные части системы начали бы работать с разными копиями.
function M.reload()
    for name in pairs(package.loaded) do
        if name == 'air_support.voice.speakers' or name == 'air_support.voice.events'
            or (type(name) == 'string' and name:find('^air_support%.voice%.packs%.')) then
            package.loaded[name] = nil
        end
    end
    return M.load()
end

local function ensure() if not compiled then M.load() end return compiled end

-- ---------------- доступ ----------------
function M.event(id) return ensure().events[id] end
function M.events() local c = ensure(); return c.order, c.events end
function M.speaker(id) return ensure().speakers[id] end
function M.speakers() return ensure().speakers end
function M.issues() return ensure().issues end
function M.stats() return ensure().stats end
function M.packs() local c = ensure(); return c.packs, c.disabled_packs end

-- Список фраз слота. allow_stubs: false убирает заглушки; функция(speaker) решает по говорящему.
function M.phrases(event, speaker, allow_stubs)
    local c = ensure()
    local slot = c.phrases[event] and c.phrases[event][speaker]
    if not slot then return {} end
    if type(allow_stubs) == 'function' then allow_stubs = allow_stubs(speaker) end
    if allow_stubs ~= false then return slot end
    local out = {}
    for _, p in ipairs(slot) do if not p.stub then out[#out + 1] = p end end
    return out
end

-- Тексты слота (удобно для тестов и отчётов)
function M.texts(event, speaker, allow_stubs)
    local t = {}
    for _, p in ipairs(M.phrases(event, speaker, allow_stubs)) do t[#t + 1] = p.text end
    return t
end

-- Есть ли у события хоть одна произносимая фраза у разрешённых ему говорящих
function M.playable(event, allow_stubs)
    local def = ensure().events[event]
    if not def then return false end
    for _, s in ipairs(def.speakers) do
        if #M.phrases(event, s, allow_stubs) > 0 then return true end
    end
    return false
end

return M
