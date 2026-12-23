-- air_support/init.lua
-- Точка входа модуля. ESO.lua вызывает M.init() после загрузки SAMP и
-- M.shutdown() в onScriptTerminate. Команды: /requestair [id], /cancelair, /airtarget, /airhold,
-- /airsearch и отладочная /airdbg.
local log     = require 'air_support.logger'
local cleanup = require 'air_support.cleanup'
local entity  = require 'air_support.aircraft.entity'
local probe   = require 'air_support.probe'
local manager = require 'air_support.dispatch.manager'
local state   = require 'air_support.state'
local flight  = require 'air_support.aircraft.flight'

local M = {}
M.VERSION = '0.7-stage7'
local started = false

function M.init()
    if started then return end
    started = true
    sampRegisterChatCommand('airdbg', function(arg)
        local rawarg = arg or ''
        arg = rawarg:lower():match('^%s*(%S*)') or ''
        if     arg == 'heli'    then probe.heli()
        elseif arg == 'flight'  then probe.flight()
        elseif arg == 'los'     then probe.los()
        elseif arg == 'select'  then probe.select()
        elseif arg == 'hud'     then probe.hud()
        elseif arg == 'sub'     then probe.sub()
        elseif arg == 'voice'   then probe.voice(rawarg:match('^%s*%S+%s*(.*)$'))
        elseif arg == 'ray'     then probe.ray()
        elseif arg == 'players' then probe.players()
        elseif arg == 'self'    then probe.self()
        elseif arg == 'state'   then
            local tgt = require 'air_support.target.manager'
            log.info('state=%s mission=%s target=%s [%s]', state.get(), tostring(state.info.mission),
                tostring(tgt.id()), table.concat(tgt.states(), ','))
        elseif arg == 'clear'   then probe.stop(); require('air_support.selection').cancel(); M.shutdown('manual')
        else log.info('usage: /airdbg heli | flight | los | ray | select | hud | sub | voice | players | self | state | clear') end
    end)
    manager.init()
    log.info('Air Support %s loaded. Commands: /requestair [id], /cancelair, /airtarget, /airhold, /airsearch, /airdbg', M.VERSION)
end

function M.shutdown(reason)
    probe.stop()
    manager.shutdown(reason or 'shutdown')
    flight.clear()
    cleanup.run_all(reason or 'shutdown')
    entity.destroy(reason or 'shutdown') -- на случай, если реестр не успел заполниться
end

return M
