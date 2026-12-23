-- air_support/audio/manager.lua
-- Воспроизведение звуковых файлов реплик. Приёмы те же, что в ESO: loadAudioStream(путь),
-- setAudioStreamVolume, setAudioStreamState(PLAY/STOP). Нет файла, нет API или сбой загрузки:
-- тишина без ошибок (субтитр всё равно покажется). Загруженные потоки кэшируются и
-- освобождаются при завершении.
local log     = require 'air_support.logger'
local cleanup = require 'air_support.cleanup'

local M = {}
local cache = {}   -- путь -> handle (false = пробовали, не получилось)
local playing = {} -- handle -> true
local warned = {}

local function have(n) return type(rawget(_G, n)) == 'function' end

local function states()
    local ok, m = pcall(require, 'moonloader')
    if ok and type(m) == 'table' and m.audiostream_state then return m.audiostream_state end
end

local function warn_once(key, fmt, ...)
    if warned[key] then return end
    warned[key] = true
    log.warn(fmt, ...)
end

function M.available() return have('loadAudioStream') and have('setAudioStreamState') and states() ~= nil end

local function file_ok(path)
    if have('doesFileExist') then
        local ok, found = pcall(doesFileExist, path)
        if ok then return found and true or false end
    end
    return true -- проверить нечем: пусть решает loadAudioStream
end

local function load(path)
    if cache[path] ~= nil then return cache[path] or nil end
    if not file_ok(path) then cache[path] = false; return nil end
    local ok, h = pcall(loadAudioStream, path)
    if not ok or not h then
        cache[path] = false
        warn_once('load:' .. path, 'audio: не удалось загрузить %s', path)
        return nil
    end
    cache[path] = h
    return h
end

-- Запустить файл. Возвращает handle или nil. volume 0..1.
function M.play(path, volume)
    if type(path) ~= 'string' or not M.available() then return nil end
    local h = load(path)
    if not h then return nil end
    if have('setAudioStreamVolume') then pcall(setAudioStreamVolume, h, math.max(0.0, math.min(1.0, volume or 1.0))) end
    local ok = pcall(setAudioStreamState, h, states().PLAY)
    if not ok then return nil end
    playing[h] = true
    return h
end

function M.stop(h)
    if not h or not playing[h] then return end
    playing[h] = nil
    if have('setAudioStreamState') and states() then pcall(setAudioStreamState, h, states().STOP) end
end

-- Длина файла в секундах, если API умеет её сообщать
function M.length(h)
    if h and have('getAudioStreamLength') then
        local ok, len = pcall(getAudioStreamLength, h)
        if ok and type(len) == 'number' and len > 0 then return len end
    end
    return nil
end

function M.stop_all() for h in pairs(playing) do M.stop(h) end end

function M.release_all()
    M.stop_all()
    for path, h in pairs(cache) do
        if h and have('releaseAudioStream') then pcall(releaseAudioStream, h) end
        cache[path] = nil
    end
    warned = {}
end

cleanup.register('audio', function() M.release_all() end)

return M
