-- air_support/hud/renderer.lua
-- Один поток отрисовки на весь HUD Air Support (индикатор направления + субтитры).
-- Ошибка в одном элементе не ломает остальные и не трогает полёт: каждый элемент в pcall,
-- после серии подряд идущих ошибок элемент отключается с одной записью в лог.
local log        = require 'air_support.logger'
local cleanup    = require 'air_support.cleanup'
local directional = require 'air_support.hud.directional'
local subtitles  = require 'air_support.dispatch.subtitles'

local M = {}
local running = false
local fails, disabled = {}, {}
local MAX_FAILS = 20

local function step(name, fn)
    if disabled[name] then return end
    local ok, err = pcall(fn)
    if ok then fails[name] = 0; return end
    fails[name] = (fails[name] or 0) + 1
    if fails[name] == 1 then log.err('hud %s error: %s', name, tostring(err)) end
    if fails[name] >= MAX_FAILS then
        disabled[name] = true
        log.err('hud %s disabled after %d consecutive errors', name, MAX_FAILS)
    end
end

function M.is_running() return running end
function M.disabled(name) return disabled[name] == true end

function M.start()
    if running then return end
    running, fails, disabled = true, {}, {}
    directional.reset()
    cleanup.register('hud', function() M.stop('cleanup') end)
    lua_thread.create(function()
        while running do
            wait(0)
            if not running then break end
            step('directional', directional.frame)
            step('subtitles', subtitles.frame)
        end
    end)
end

function M.stop(reason)
    if not running then return end
    running = false
    directional.reset()
    subtitles.release()
    cleanup.unregister('hud')
end

return M
