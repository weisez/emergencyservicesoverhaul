-- air_support/mission/manager.lua
-- Решает, ЧТО делает вертолёт (разд. 3 ТЗ): по состоянию цели выбирает миссию, переключает
-- её на лету без пересоздания вертолёта и переводит события цели в радиореплики.
-- Как лететь решает aircraft/flight.lua.
local cfg      = require 'air_support.config'
local log      = require 'air_support.logger'
local state    = require 'air_support.state'
local radio    = require 'air_support.dispatch.radio'
local director = require 'air_support.voice.director'
local entity   = require 'air_support.aircraft.entity'
local flight   = require 'air_support.aircraft.flight'
local terrain  = require 'air_support.aircraft.terrain'
local target   = require 'air_support.target.manager'
local area     = require 'air_support.mission.area_surveillance'
local vehicle  = require 'air_support.mission.vehicle_pursuit'
local foot     = require 'air_support.mission.foot_pursuit'
local search   = require 'air_support.mission.search'
local interior = require 'air_support.mission.interior_surveillance'

local M = {}

-- Все миссии (для отчётов и проверок полноты озвучки)
M.NAMES = { 'VEHICLE_PURSUIT', 'FOOT_PURSUIT', 'AREA_SURVEILLANCE', 'INTERIOR_SURVEILLANCE', 'SEARCH', 'STANDBY' }

local cur, cur_name = nil, nil
local override = nil     -- 'AREA' (команда /airhold)
local ended_mode = false -- цель закончилась (смерть/отключение): ждём новых указаний
local standby_center = nil
local area_center = nil   -- район, выбранный оператором мышью
local search_announced = false

function M.mission() return cur_name end
function M.set_override(v) override = v end
function M.get_override() return override end
function M.announce_search_again() search_announced = false end
function M.on_new_target() override, ended_mode, standby_center, search_announced, area_center = nil, false, nil, false, nil end

-- Новый район наблюдения (выбор мышью). Если вертолёт уже патрулирует, центр меняется на лету.
function M.retarget_area(x, y, z)
    override, area_center = 'AREA', { x, y, z }
    if cur_name == 'AREA_SURVEILLANCE' and cur and cur.set_center then cur:set_center(x, y, z) end
end

function M.reset()
    cur, cur_name, override, ended_mode, standby_center, search_announced, area_center = nil, nil, nil, false, nil, false, nil
end

-- ---------------- голос ----------------
-- События цели озвучивает voice/director.lua; фразы лежат в паках (voice/packs/*.lua).
local function say(event, ctx, fresh)
    local c = {}
    if ctx then for k, v in pairs(ctx) do c[k] = v end end
    if fresh then
        local base = c.valid
        c.valid = function() return (not base or base()) and fresh() end
    end
    director.fire(event, c)
end

local function flag(name) return function() local s = target.get(); return s and s.flags[name] and true or false end end
local function not_observed() local s = target.get(); return s and not s.observed or false end
local function observed() local s = target.get(); return s and s.observed or false end

local function handle_event(ev, ctx)
    local n = ev.name
    if n == 'VISUAL' then say('TARGET_VISUAL', ctx, observed)
    elseif n == 'LOST' then say('TARGET_LOST', ctx, not_observed)
    elseif n == 'REACQUIRED' then say('TARGET_REACQUIRED', ctx, observed)
    elseif n == 'ON_FOOT' then
        local group = ev.data and ev.data.companions and ev.data.companions > 0
        say(group and 'TARGET_ON_FOOT_GROUP' or 'TARGET_ON_FOOT', ctx, flag('on_foot'))
    elseif n == 'IN_VEHICLE' then say('TARGET_IN_VEHICLE', ctx, flag('in_vehicle'))
    elseif n == 'NEW_VEHICLE' then say('TARGET_NEW_VEHICLE', ctx, flag('in_vehicle'))
    elseif n == 'STATIONARY' then say('TARGET_STATIONARY', ctx, flag('stationary'))
    elseif n == 'MOVING' then say('TARGET_MOVING', ctx, flag('moving'))
    elseif n == 'INTERIOR_PROBABLE' then say('TARGET_INTERIOR', ctx, flag('probable_interior'))
    elseif n == 'DEAD' then say('TARGET_DEAD', ctx)
    elseif n == 'DISCONNECTED' then say('TARGET_ENDED', ctx)
    end
end

-- ---------------- выбор миссии ----------------
local function decide(t, suspended)
    if suspended and cur_name then return cur_name end -- оператор в интерьере: ничего не меняем
    if override == 'AREA' then return 'AREA_SURVEILLANCE' end
    if ended_mode then return 'STANDBY' end
    if not t then return 'AREA_SURVEILLANCE' end
    if t.observed then
        return t.flags.in_vehicle and 'VEHICLE_PURSUIT' or 'FOOT_PURSUIT'
    end
    if t.flags.probable_interior then return 'INTERIOR_SURVEILLANCE' end
    local since = t.lost_since or t.assigned_at or os.clock()
    if os.clock() - since < cfg.search_timeout then return 'SEARCH' end
    return 'STANDBY'
end

local function center_of(t, ctx)
    local lk = t and t.last_known
    if lk then return { lk.x, lk.y, lk.z } end
    if standby_center then return standby_center end
    return ctx.center
end

local function make(name, t, ctx)
    if name == 'VEHICLE_PURSUIT' then return vehicle.new()
    elseif name == 'FOOT_PURSUIT' then return foot.new()
    elseif name == 'SEARCH' then return search.new(center_of(t, ctx))
    elseif name == 'INTERIOR_SURVEILLANCE' then return interior.new(center_of(t, ctx))
    elseif name == 'STANDBY' then return area.new(center_of(t, ctx), { name = 'STANDBY' })
    end
    return area.new(area_center or center_of(t, ctx)) -- AREA_SURVEILLANCE
end

local function switch(name, t, ctx, live)
    local old = cur_name
    if old then state.set('TASK_SWITCHING', 'mission ' .. name) end
    cur, cur_name = make(name, t, ctx), name
    state.info.mission = name
    if name == 'STANDBY' then state.set('STANDBY', 'standby') else state.set('ON_SCENE', 'mission') end
    log.debug('mission %s -> %s', tostring(old), name)

    -- голос: миссия (MISSION_*) и «поиск не дал результата» (TARGET_SEARCH_FAILED)
    local at = name
    director.mission_changed(name, function() return cur_name == at end)
    if name == 'STANDBY' and t and not ended_mode then say('TARGET_SEARCH_FAILED', live) end
end

-- ---------------- основной цикл ----------------
-- opts.abort() -> bool (вызывается каждый тик), opts.ctx() -> ctx для радио (актуальность реплик).
-- Возвращает 'aborted' | 'lost'.
function M.run(center, opts)
    opts = opts or {}
    cur, cur_name = nil, nil
    local ctx = { center = center }
    local last = os.clock()
    while true do
        wait(cfg.flight_tick)
        local now = os.clock()
        local dt = math.min(now - last, 1.0)
        last = now
        if opts.abort and opts.abort() then flight.clear(); return 'aborted' end
        local heli = entity.snapshot()
        if not heli then return 'lost' end

        local live = opts.ctx and opts.ctx() or nil
        local suspended = terrain.operator_interior() ~= 0
        for _, ev in ipairs(target.update(dt, heli, { suspended = suspended })) do
            handle_event(ev, live)
            if ev.name == 'DEAD' or ev.name == 'DISCONNECTED' then
                local e = target.take_ended()
                ended_mode = true
                state.info.target_id = nil
                if e and e.last_known then
                    standby_center = { e.last_known.x, e.last_known.y, e.last_known.z }
                end
            end
        end

        local t = target.get()
        local want = decide(t, suspended)
        if want ~= cur_name then switch(want, t, ctx, live) end

        local goal = cur:step({ heli = heli, target = t, dt = dt, now = now, center = center })
        if goal then flight.retarget(goal.x, goal.y, goal.z, goal) end
        if flight.update(dt) == 'lost' then return 'lost' end
    end
end

return M
