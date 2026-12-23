-- air_support/aircraft/flight.lua
-- Контроллер полёта: цель -> план обхода -> плавное изменение скорости -> команды AI.
-- Движение выдаётся через entity.goto_coords (штатный AI). Если проба /airdbg heli покажет,
-- что штатный AI не годится, заменяется только слой команд (function issue()) ниже.
local cfg     = require 'air_support.config'
local entity  = require 'air_support.aircraft.entity'
local planner = require 'air_support.aircraft.route_planner'
local terrain = require 'air_support.aircraft.terrain'

local M = {}

local goal = nil
local waypoints = {}
local cur_speed = 0.0
local st = { status = 'idle', plan = 'none', last_check = -1e9, last_cmd = -1e9, cmd_key = nil }

local function approach(cur, want, dt)
    if want > cur then return math.min(want, cur + cfg.acceleration * dt) end
    return math.max(want, cur - cfg.deceleration * dt)
end

-- Единственное место, где команда уходит в игру.
local function issue(wp, speed, force)
    local key = string.format('%.0f,%.0f,%.0f', wp[1], wp[2], wp[3])
    local now = os.clock()
    if force or key ~= st.cmd_key or now - st.last_cmd > 2.0 then
        st.cmd_key, st.last_cmd = key, now
        entity.goto_coords(wp[1], wp[2], wp[3], speed)
    else
        entity.set_speed(speed)
    end
end

function M.set_goal(x, y, z, opts)
    opts = opts or {}
    goal = {
        x = x, y = y, z = z,
        speed = math.min(opts.speed or cfg.cruise_speed, cfg.max_speed),
        radius = opts.radius or cfg.arrival_radius,
        pass = opts.pass and true or false, -- пролёт без торможения (облёт территории)
    }
    waypoints = {}
    st.status, st.plan, st.last_check, st.cmd_key = 'moving', 'none', -1e9, nil
end

-- Обновить цель на лету (цель движется). Малые сдвиги не сбрасывают маршрут, большие
-- вызывают перепланирование. Скорость и радиус обновляются всегда.
function M.retarget(x, y, z, opts)
    opts = opts or {}
    if not goal then M.set_goal(x, y, z, opts); return end
    local moved = terrain.dist3d(goal.x, goal.y, goal.z, x, y, z)
    goal.x, goal.y, goal.z = x, y, z
    goal.speed = math.min(opts.speed or cfg.cruise_speed, cfg.max_speed)
    goal.radius = opts.radius or goal.radius
    goal.pass = opts.pass and true or false
    if moved > cfg.retarget_threshold then
        waypoints, st.last_check = {}, -1e9
    elseif #waypoints > 0 then
        waypoints[#waypoints] = { x, y, z } -- последняя точка маршрута всегда равна цели
    end
end

function M.goal() return goal end

function M.clear()
    goal, waypoints = nil, {}
    st.status, st.plan, cur_speed = 'idle', 'none', 0.0
end

function M.status() return st.status, st.plan, #waypoints, cur_speed end

-- Один шаг контроллера. dt в секундах. Возвращает статус.
function M.update(dt)
    if not goal then return st.status end
    local s = entity.snapshot()
    if not s then st.status = 'lost'; return st.status end

    local d2 = terrain.dist2d(s.x, s.y, goal.x, goal.y)
    local dz = goal.z - s.z
    local k = (st.status == 'arrived') and 1.5 or 1.0 -- гистерезис, чтобы не дёргаться на границе
    if d2 <= goal.radius * k and math.abs(dz) <= cfg.alt_tolerance * k then
        if not goal.pass then
            st.status = 'arrived'
            cur_speed = approach(cur_speed, cfg.min_speed, dt)
            issue({ goal.x, goal.y, goal.z }, cur_speed)
        else
            st.status = 'arrived'
        end
        return st.status
    end
    if st.status == 'arrived' then st.status = 'moving' end

    -- скорость: разгон, торможение у цели, минимум при зависании
    local dist = math.sqrt(d2 * d2 + dz * dz)
    local want = goal.speed
    if st.status == 'blocked' then
        want = cfg.min_speed
    elseif not goal.pass and dist < cfg.decel_distance then
        want = math.max(cfg.min_speed, goal.speed * dist / cfg.decel_distance)
    end
    cur_speed = math.min(approach(cur_speed, want, dt), cfg.max_speed)

    -- проверка трассы и перепланирование
    local now = os.clock()
    local need = (#waypoints == 0)
    if not need and (now - st.last_check) * 1000 >= cfg.obstacle_check_interval then
        st.last_check = now
        local w = waypoints[1]
        if st.plan == 'blocked' or planner.segment_blocked(s.x, s.y, s.z, w[1], w[2], w[3]) then need = true end
    end
    if need then
        st.last_check = now
        local path, kind = planner.plan(s.x, s.y, s.z, goal.x, goal.y, goal.z)
        if path then
            waypoints, st.plan = path, kind
            if st.status == 'blocked' then st.status = 'moving' end
        else
            -- безопасного маршрута нет: зависнуть и плавно набрать высоту, а не лезть сквозь объект
            st.plan, st.status = 'blocked', 'blocked'
            waypoints = { { s.x, s.y, math.min(cfg.ceiling_z, s.z + 20.0) } }
        end
    end

    -- промежуточные точки
    local w = waypoints[1]
    while w and #waypoints > 1 and terrain.dist3d(s.x, s.y, s.z, w[1], w[2], w[3]) < cfg.waypoint_radius do
        table.remove(waypoints, 1)
        w = waypoints[1]
    end
    if w then issue(w, cur_speed) end
    return st.status
end

-- Блокирующий полёт (только из lua_thread). Возвращает:
-- 'arrived' | 'timeout' | 'aborted' | 'lost' | 'stopped'
-- opts: speed, radius, pass, timeout, abort() -> bool, on_tick(status, plan) -> true чтобы остановиться
function M.fly_to(x, y, z, opts)
    opts = opts or {}
    M.set_goal(x, y, z, opts)
    local t0 = os.clock()
    local last = t0
    local timeout = opts.timeout or cfg.arrival_timeout
    while true do
        wait(cfg.flight_tick)
        local now = os.clock()
        local dt = math.min(now - last, 1.0)
        last = now
        if opts.abort and opts.abort() then M.clear(); return 'aborted' end
        local res = M.update(dt)
        if res == 'lost' then M.clear(); return 'lost' end
        if res == 'arrived' then return 'arrived' end
        if opts.on_tick and opts.on_tick(res, st.plan) then return 'stopped' end
        if now - t0 > timeout then return 'timeout' end
    end
end

return M
