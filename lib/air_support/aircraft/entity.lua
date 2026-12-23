-- air_support/aircraft/entity.lua
-- Локальный вертолёт и пилот (Этап 1 ТЗ). Всё создаётся MoonLoader'ом на
-- клиенте, без сетевой синхронизации SA-MP. spawn()/ожидания моделей нужно
-- вызывать ТОЛЬКО из lua_thread (внутри используется wait()).
local cfg     = require 'air_support.config'
local log     = require 'air_support.logger'
local cleanup = require 'air_support.cleanup'

local M = {}
local unit = nil -- { car, ped, heli_model, pilot_model }

-- Необязательные вызовы: если функции нет в этой сборке MoonLoader, это не фатально.
local function try(name, ...)
    local fn = rawget(_G, name)
    if type(fn) ~= 'function' then
        log.warn('api missing: %s', name)
        return false
    end
    local ok, err = pcall(fn, ...)
    if not ok then log.warn('api %s failed: %s', name, tostring(err)) end
    return ok
end

local function load_model(id)
    requestModel(id)
    local t0 = os.clock()
    while not hasModelLoaded(id) do
        wait(0)
        if os.clock() - t0 > cfg.model_load_timeout then return false end
    end
    return true
end

function M.exists() return unit ~= nil end

function M.is_alive()
    if not unit then return false end
    if not doesVehicleExist(unit.car) or not doesCharExist(unit.ped) then return false end
    if isCarDead(unit.car) or isCharDead(unit.ped) then return false end
    return true
end

function M.handles()
    if not unit then return nil end
    return unit.car, unit.ped
end

-- Создать вертолёт с пилотом. Возвращает true или nil, "причина".
function M.spawn(x, y, z, heading)
    if unit then return nil, 'already_spawned' end
    local hm, pm = cfg.helicopter_model, cfg.pilot_model

    if not load_model(hm) then return nil, 'heli_model_timeout' end
    if not load_model(pm) then
        markModelAsNoLongerNeeded(hm)
        return nil, 'pilot_model_timeout'
    end

    local car = createCar(hm, x, y, z)
    if not car or not doesVehicleExist(car) then
        markModelAsNoLongerNeeded(hm); markModelAsNoLongerNeeded(pm)
        return nil, 'create_car_failed'
    end
    -- регистрируем сразу, чтобы cleanup увидел частично созданный юнит
    unit = { car = car, ped = nil, heli_model = hm, pilot_model = pm }
    cleanup.register('aircraft.entity', function(reason) M.destroy(reason) end)

    setCarHeading(car, heading or 0.0)

    local ped = createCharInsideCar(car, cfg.pilot_ped_type, pm)
    if not ped or not doesCharExist(ped) then
        M.destroy('create_ped_failed')
        return nil, 'create_ped_failed'
    end
    unit.ped = ped

    try('setHeliBladesFullSpeed', car)
    try('switchCarEngine', car, true)
    try('setCharProofs', ped, true, true, true, true, true)
    try('setCarProofs', car, true, true, true, true, true)
    return true
end

-- Лететь к точке штатным AI. ВАЖНО: поведение carGotoCoordinates для вертолёта
-- (трактовка z как высоты, остановка/зависание) подтверждается пробой /airdbg heli.
function M.goto_coords(x, y, z, speed)
    if not M.is_alive() then return false end
    if speed then try('setCarCruiseSpeed', unit.car, speed) end
    return try('carGotoCoordinates', unit.car, x, y, z)
end

function M.set_speed(speed)
    if not M.is_alive() then return false end
    return try('setCarCruiseSpeed', unit.car, speed)
end

function M.snapshot()
    if not M.is_alive() then return nil end
    local x, y, z = getCarCoordinates(unit.car)
    return {
        x = x, y = y, z = z,
        speed = getCarSpeed(unit.car),
        heading = getCarHeading(unit.car),
        health = getCarHealth(unit.car),
    }
end

-- Идемпотентное удаление: безопасно вызывать сколько угодно раз.
function M.destroy(reason)
    if not unit then return end
    local u = unit
    unit = nil
    if u.ped and doesCharExist(u.ped) then pcall(deleteChar, u.ped) end
    if u.car and doesVehicleExist(u.car) then pcall(deleteCar, u.car) end
    pcall(markModelAsNoLongerNeeded, u.heli_model)
    pcall(markModelAsNoLongerNeeded, u.pilot_model)
    cleanup.unregister('aircraft.entity')
    log.info('aircraft destroyed (%s)', tostring(reason))
end

return M
