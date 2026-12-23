-- air_support/logger.lua
-- Лог идёт в moonloader.log (print) и, опционально, в чат. Тексты только ASCII,
-- чтобы не зависеть от кодировки (ESO.lua в CP1251, этот модуль в UTF-8).
local cfg = require 'air_support.config'

local M = {}

local function emit(level, color, fmt, ...)
    local ok, msg = pcall(string.format, tostring(fmt), ...)
    if not ok then msg = tostring(fmt) end
    local line = '[AirSupport][' .. level .. '] ' .. msg
    print(line)
    if cfg.log_to_chat and type(sampAddChatMessage) == 'function' then
        pcall(sampAddChatMessage, line, color)
    end
end

-- только в консоль/лог, без чата (для частых технических событий)
function M.debug(fmt, ...)
    local ok, msg = pcall(string.format, tostring(fmt), ...)
    print('[AirSupport][DBG] ' .. (ok and msg or tostring(fmt)))
end

function M.info(fmt, ...) emit('INFO', 0x7EC8E3, fmt, ...) end
function M.warn(fmt, ...) emit('WARN', 0xFFB000, fmt, ...) end
function M.err(fmt, ...)  emit('ERR',  0xFF4040, fmt, ...) end

return M
