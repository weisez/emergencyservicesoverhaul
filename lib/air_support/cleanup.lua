-- air_support/cleanup.lua
-- Реестр обработчиков очистки (раздел 19 ТЗ: ничего не должно остаться после
-- отмены, ошибки, перезагрузки скрипта). Обработчики вызываются в обратном
-- порядке регистрации, каждый в pcall: сбой одного не мешает остальным.
local log = require 'air_support.logger'

local M = {}
local list = {}

function M.register(name, fn)
    for i, h in ipairs(list) do
        if h.name == name then list[i].fn = fn; return end
    end
    list[#list + 1] = { name = name, fn = fn }
end

function M.unregister(name)
    for i = #list, 1, -1 do
        if list[i].name == name then table.remove(list, i) end
    end
end

function M.run_all(reason)
    for i = #list, 1, -1 do
        local h = list[i]
        local ok, err = pcall(h.fn, reason)
        if not ok then log.err('cleanup "%s" failed: %s', h.name, tostring(err)) end
    end
end

return M
