-- air_support/state.lua
-- Состояние воздушной поддержки (разд. 17.1 ТЗ). Состояние миссии и состояние цели
-- живут отдельно (mission/, target/) и от этого модуля не зависят.
local log = require 'air_support.logger'

local M = {}

local ALLOWED = {
    IDLE          = { REQUESTING = true },
    REQUESTING    = { DISPATCHING = true, CLEANUP = true },
    DISPATCHING   = { EN_ROUTE = true, CLEANUP = true },
    EN_ROUTE      = { ON_SCENE = true, LEAVING = true, CLEANUP = true },
    ON_SCENE      = { TASK_SWITCHING = true, STANDBY = true, LEAVING = true, CLEANUP = true },
    TASK_SWITCHING = { ON_SCENE = true, STANDBY = true, LEAVING = true, CLEANUP = true },
    STANDBY       = { ON_SCENE = true, TASK_SWITCHING = true, LEAVING = true, CLEANUP = true },
    LEAVING       = { CLEANUP = true },
    CLEANUP       = { IDLE = true },
}

-- Все состояния по порядку жизненного цикла (для отчётов и проверок полноты озвучки)
M.NAMES = { 'IDLE', 'REQUESTING', 'DISPATCHING', 'EN_ROUTE', 'ON_SCENE', 'TASK_SWITCHING', 'STANDBY', 'LEAVING', 'CLEANUP' }

local cur = 'IDLE'
local listeners = {}

-- Данные текущего вызова (сбрасываются при возврате в IDLE)
M.info = { target_id = nil, center = nil, mission = nil }

function M.get() return cur end

-- Переход. force=true допустим только для аварийной очистки.
function M.set(new, reason, force)
    if new == cur then return true end
    if not (force or (ALLOWED[cur] and ALLOWED[cur][new])) then
        log.warn('state: illegal transition %s -> %s (%s)', cur, new, tostring(reason))
        return false
    end
    local old = cur
    cur = new
    log.debug('state %s -> %s (%s)', old, new, tostring(reason))
    if new == 'IDLE' then M.info = { target_id = nil, center = nil, mission = nil } end
    for _, fn in ipairs(listeners) do pcall(fn, old, new, reason) end
    return true
end

function M.on_change(fn) listeners[#listeners + 1] = fn end

-- для тестов и аварийного сброса
function M.reset()
    cur = 'IDLE'
    M.info = { target_id = nil, center = nil, mission = nil }
end

return M
