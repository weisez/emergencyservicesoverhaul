-- air_support/mission/interior_surveillance.lua  (разд. 5.4 ТЗ)
-- Цель, вероятно, в здании: патруль ВНЕШНЕЙ территории вокруг последней внешней позиции.
-- Вертолёт никогда не летит к координатам интерьера. Тот же облёт, что у района, но плотнее.
local cfg  = require 'air_support.config'
local area = require 'air_support.mission.area_surveillance'

local M = {}

function M.new(center)
    return area.new(center, { radius = cfg.interior_radius, name = 'INTERIOR_SURVEILLANCE' })
end

return M
