-- air_support/voice/packs/default.lua
-- ПАК ФРАЗ «default». Каждый блок = одно событие из voice/events.lua, внутри слоты по говорящим.
--
-- ФОРМАТ ФРАЗЫ (любой из вариантов):
--   'Просто текст'                                  только субтитр, без звука
--   { 'Текст', 'dispatch/file.wav' }                текст + звуковой файл (путь от audio_dir пака)
--   { text = 'Текст', audio = 'x.wav', volume = 0.8, weight = 2 }   с параметрами
--   { text = 'Текст', disabled = true }             временно отключить, не удаляя строку
--   '@имя'                                          подмешать общий набор groups.имя для этого говорящего
--
-- Заглушки помечены началом текста '[STUB]'. Заменяйте текст и имя файла своими. Чтобы
-- заглушки молчали, поставьте voice_play_stubs = false в config.lua.
-- ЗВУК: положите файл по пути  <audio_dir>\<путь из фразы>  (wav/mp3). Нет файла = играет только субтитр.
--   audio_dir по умолчанию: moonloader\\Immersive Siren\\air_support\\voice\\default\\ (см. voice_audio_root)
--
-- ДОБАВИТЬ фразу: допишите строку в нужный слот.   УБРАТЬ: удалите строку или disabled = true.
-- ДОБАВИТЬ событие: блок в voice/events.lua + такой же блок здесь.  УБРАТЬ: удалить оба.
-- ДОБАВИТЬ пак: скопируйте этот файл, поменяйте id и имя, внесите имя в voice_packs (config.lua).
--   Несколько паков суммируются: их фразы идут в один общий набор на слот.

return {
    id = 'default',
    enabled = true,
    -- audio_dir = 'moonloader\\Immersive Siren\\air_support\\voice\\default\\',   -- если нужен другой каталог

    -- Общие наборы: подмешиваются в любой слот токеном '@имя', например CREW = { 'Текст', '@common' }
    groups = {
        common = {
            OFFICER  = {},
            DISPATCH = {},
            CREW     = {},
        },
    },

    events = {

        -- ======== СОСТОЯНИЯ СИСТЕМЫ (разд. 17.1 ТЗ) ========
        STATE_IDLE = {   -- Система свободна
            OFFICER  = { { '[STUB] OFFICER / STATE_IDLE', 'officer/state_idle_1.wav' } },
            DISPATCH = { { '[STUB] DISPATCH / STATE_IDLE', 'dispatch/state_idle_1.wav' } },
            CREW     = { { '[STUB] CREW / STATE_IDLE', 'crew/state_idle_1.wav' } },
        },
        STATE_REQUESTING = {   -- Оператор запросил поддержку
            OFFICER  = { { '[STUB] OFFICER / STATE_REQUESTING', 'officer/state_requesting_1.wav' } },
            DISPATCH = {
                { 'Air support request received. Stand by.', 'dispatch/state_requesting_1.wav' },
                { 'Copy, requesting air support. Stand by for assignment.', 'dispatch/state_requesting_2.wav' },
                { 'Dispatch copies your request for an air unit. Stand by.', 'dispatch/state_requesting_3.wav' },
            },
            CREW     = { { '[STUB] CREW / STATE_REQUESTING', 'crew/state_requesting_1.wav' } },
        },
        STATE_DISPATCHING = {   -- Диспетчер назначает юнит
            OFFICER  = { { '[STUB] OFFICER / STATE_DISPATCHING', 'officer/state_dispatching_1.wav' } },
            DISPATCH = {
                { 'Air unit is being assigned to your location.', 'dispatch/state_dispatching_1.wav' },
                { 'We have an aircraft available. Air unit responding.', 'dispatch/state_dispatching_2.wav' },
                { 'Air unit is en route to your call.', 'dispatch/state_dispatching_3.wav' },
            },
            CREW     = { { '[STUB] CREW / STATE_DISPATCHING', 'crew/state_dispatching_1.wav' } },
        },
        STATE_EN_ROUTE = {   -- Вертолёт поднялся и летит к месту
            OFFICER  = { { '[STUB] OFFICER / STATE_EN_ROUTE', 'officer/state_en_route_1.wav' } },
            DISPATCH = { { '[STUB] DISPATCH / STATE_EN_ROUTE', 'dispatch/state_en_route_1.wav' } },
            CREW     = {
                { 'Air unit airborne, heading to the scene.', 'crew/state_en_route_1.wav' },
                { 'Airborne and inbound.', 'crew/state_en_route_2.wav' },
                { 'Wheels up, proceeding to your area.', 'crew/state_en_route_3.wav' },
            },
        },
        STATE_ON_SCENE = {   -- Вертолёт прибыл на место
            OFFICER  = { { '[STUB] OFFICER / STATE_ON_SCENE', 'officer/state_on_scene_1.wav' } },
            DISPATCH = { { '[STUB] DISPATCH / STATE_ON_SCENE', 'dispatch/state_on_scene_1.wav' } },
            CREW     = {
                { 'Air unit on scene. Beginning observation.', 'crew/state_on_scene_1.wav' },
                { 'On scene. We have the area.', 'crew/state_on_scene_2.wav' },
                { 'Arriving on scene, commencing orbit.', 'crew/state_on_scene_3.wav' },
            },
        },
        STATE_TASK_SWITCHING = {   -- Смена задачи
            OFFICER  = { { '[STUB] OFFICER / STATE_TASK_SWITCHING', 'officer/state_task_switching_1.wav' } },
            DISPATCH = { { '[STUB] DISPATCH / STATE_TASK_SWITCHING', 'dispatch/state_task_switching_1.wav' } },
            CREW     = { { '[STUB] CREW / STATE_TASK_SWITCHING', 'crew/state_task_switching_1.wav' } },
        },
        STATE_STANDBY = {   -- Ожидание
            OFFICER  = { { '[STUB] OFFICER / STATE_STANDBY', 'officer/state_standby_1.wav' } },
            DISPATCH = { { '[STUB] DISPATCH / STATE_STANDBY', 'dispatch/state_standby_1.wav' } },
            CREW     = { { '[STUB] CREW / STATE_STANDBY', 'crew/state_standby_1.wav' } },
        },
        STATE_LEAVING = {   -- Вертолёт уходит из района
            OFFICER  = { { '[STUB] OFFICER / STATE_LEAVING', 'officer/state_leaving_1.wav' } },
            DISPATCH = { { '[STUB] DISPATCH / STATE_LEAVING', 'dispatch/state_leaving_1.wav' } },
            CREW     = {
                { 'Copy, leaving the area.', 'crew/state_leaving_1.wav' },
                { 'Air unit departing the scene.', 'crew/state_leaving_2.wav' },
                { 'Breaking off, returning to base.', 'crew/state_leaving_3.wav' },
            },
        },
        STATE_CLEANUP = {   -- Вызов закрывается
            OFFICER  = { { '[STUB] OFFICER / STATE_CLEANUP', 'officer/state_cleanup_1.wav' } },
            DISPATCH = {
                { 'Air unit is clear. Air support terminated.', 'dispatch/state_cleanup_1.wav' },
                { 'Air unit is off the scene. Request closed.', 'dispatch/state_cleanup_2.wav' },
            },
            CREW     = { { '[STUB] CREW / STATE_CLEANUP', 'crew/state_cleanup_1.wav' } },
        },

        -- ======== МИССИИ (разд. 17.2 ТЗ): срабатывают при переключении миссии ========
        MISSION_VEHICLE_PURSUIT = {   -- Сопровождение транспорта
            OFFICER  = { { '[STUB] OFFICER / MISSION_VEHICLE_PURSUIT', 'officer/mission_vehicle_pursuit_1.wav' } },
            DISPATCH = { { '[STUB] DISPATCH / MISSION_VEHICLE_PURSUIT', 'dispatch/mission_vehicle_pursuit_1.wav' } },
            CREW     = { { '[STUB] CREW / MISSION_VEHICLE_PURSUIT', 'crew/mission_vehicle_pursuit_1.wav' } },
        },
        MISSION_FOOT_PURSUIT = {   -- Сопровождение пешей цели
            OFFICER  = { { '[STUB] OFFICER / MISSION_FOOT_PURSUIT', 'officer/mission_foot_pursuit_1.wav' } },
            DISPATCH = { { '[STUB] DISPATCH / MISSION_FOOT_PURSUIT', 'dispatch/mission_foot_pursuit_1.wav' } },
            CREW     = { { '[STUB] CREW / MISSION_FOOT_PURSUIT', 'crew/mission_foot_pursuit_1.wav' } },
        },
        MISSION_AREA_SURVEILLANCE = {   -- Наблюдение за районом
            OFFICER  = { { '[STUB] OFFICER / MISSION_AREA_SURVEILLANCE', 'officer/mission_area_surveillance_1.wav' } },
            DISPATCH = { { '[STUB] DISPATCH / MISSION_AREA_SURVEILLANCE', 'dispatch/mission_area_surveillance_1.wav' } },
            CREW     = { { '[STUB] CREW / MISSION_AREA_SURVEILLANCE', 'crew/mission_area_surveillance_1.wav' } },
        },
        MISSION_INTERIOR_SURVEILLANCE = {   -- Наблюдение за зданием
            OFFICER  = { { '[STUB] OFFICER / MISSION_INTERIOR_SURVEILLANCE', 'officer/mission_interior_surveillance_1.wav' } },
            DISPATCH = { { '[STUB] DISPATCH / MISSION_INTERIOR_SURVEILLANCE', 'dispatch/mission_interior_surveillance_1.wav' } },
            CREW     = { { '[STUB] CREW / MISSION_INTERIOR_SURVEILLANCE', 'crew/mission_interior_surveillance_1.wav' } },
        },
        MISSION_SEARCH = {   -- Поиск потерянной цели
            OFFICER  = { { '[STUB] OFFICER / MISSION_SEARCH', 'officer/mission_search_1.wav' } },
            DISPATCH = { { '[STUB] DISPATCH / MISSION_SEARCH', 'dispatch/mission_search_1.wav' } },
            CREW     = {
                { 'Searching the area where we lost the subject.', 'crew/mission_search_1.wav' },
                { 'Sweeping the last known location.', 'crew/mission_search_2.wav' },
            },
        },
        MISSION_STANDBY = {   -- Удержание района
            OFFICER  = { { '[STUB] OFFICER / MISSION_STANDBY', 'officer/mission_standby_1.wav' } },
            DISPATCH = { { '[STUB] DISPATCH / MISSION_STANDBY', 'dispatch/mission_standby_1.wav' } },
            CREW     = { { '[STUB] CREW / MISSION_STANDBY', 'crew/mission_standby_1.wav' } },
        },
        MISSION_RETURNING = {   -- Возврат/уход
            OFFICER  = { { '[STUB] OFFICER / MISSION_RETURNING', 'officer/mission_returning_1.wav' } },
            DISPATCH = { { '[STUB] DISPATCH / MISSION_RETURNING', 'dispatch/mission_returning_1.wav' } },
            CREW     = { { '[STUB] CREW / MISSION_RETURNING', 'crew/mission_returning_1.wav' } },
        },

        -- ======== СОБЫТИЯ ЦЕЛИ (разд. 7 ТЗ): из кода mission/manager.lua ========
        TARGET_VISUAL = {   -- Установлен визуальный контакт с целью
            OFFICER  = { { '[STUB] OFFICER / TARGET_VISUAL', 'officer/target_visual_1.wav' } },
            DISPATCH = { { '[STUB] DISPATCH / TARGET_VISUAL', 'dispatch/target_visual_1.wav' } },
            CREW     = {
                { 'We have visual on the subject.', 'crew/target_visual_1.wav' },
                { 'Visual contact. Keeping eyes on the subject.', 'crew/target_visual_2.wav' },
                { 'Subject in sight. Maintaining observation.', 'crew/target_visual_3.wav' },
            },
        },
        TARGET_LOST = {   -- Потерян визуальный контакт
            OFFICER  = { { '[STUB] OFFICER / TARGET_LOST', 'officer/target_lost_1.wav' } },
            DISPATCH = { { '[STUB] DISPATCH / TARGET_LOST', 'dispatch/target_lost_1.wav' } },
            CREW     = {
                { 'Lost visual on the subject.', 'crew/target_lost_1.wav' },
                { 'We have lost sight of the subject.', 'crew/target_lost_2.wav' },
                { 'Subject is out of sight.', 'crew/target_lost_3.wav' },
            },
        },
        TARGET_REACQUIRED = {   -- Контакт восстановлен
            OFFICER  = { { '[STUB] OFFICER / TARGET_REACQUIRED', 'officer/target_reacquired_1.wav' } },
            DISPATCH = { { '[STUB] DISPATCH / TARGET_REACQUIRED', 'dispatch/target_reacquired_1.wav' } },
            CREW     = {
                { 'Visual re-established.', 'crew/target_reacquired_1.wav' },
                { 'We have the subject back in sight.', 'crew/target_reacquired_2.wav' },
                { 'Reacquired visual.', 'crew/target_reacquired_3.wav' },
            },
        },
        TARGET_ON_FOOT = {   -- Цель вышла из транспорта
            OFFICER  = { { '[STUB] OFFICER / TARGET_ON_FOOT', 'officer/target_on_foot_1.wav' } },
            DISPATCH = { { '[STUB] DISPATCH / TARGET_ON_FOOT', 'dispatch/target_on_foot_1.wav' } },
            CREW     = {
                { 'Subject is on foot.', 'crew/target_on_foot_1.wav' },
                { 'Subject has bailed out of the vehicle, on foot.', 'crew/target_on_foot_2.wav' },
                { 'Subject out of the vehicle, now on foot.', 'crew/target_on_foot_3.wav' },
            },
        },
        TARGET_ON_FOOT_GROUP = {   -- Из транспорта вышли несколько человек
            OFFICER  = { { '[STUB] OFFICER / TARGET_ON_FOOT_GROUP', 'officer/target_on_foot_group_1.wav' } },
            DISPATCH = { { '[STUB] DISPATCH / TARGET_ON_FOOT_GROUP', 'dispatch/target_on_foot_group_1.wav' } },
            CREW     = {
                { 'Several subjects on foot. Staying with the primary.', 'crew/target_on_foot_group_1.wav' },
                { 'Multiple on foot, we are staying on the primary.', 'crew/target_on_foot_group_2.wav' },
            },
        },
        TARGET_IN_VEHICLE = {   -- Цель села в транспорт
            OFFICER  = { { '[STUB] OFFICER / TARGET_IN_VEHICLE', 'officer/target_in_vehicle_1.wav' } },
            DISPATCH = { { '[STUB] DISPATCH / TARGET_IN_VEHICLE', 'dispatch/target_in_vehicle_1.wav' } },
            CREW     = {
                { 'Subject is back in a vehicle.', 'crew/target_in_vehicle_1.wav' },
                { 'Subject entering a vehicle.', 'crew/target_in_vehicle_2.wav' },
            },
        },
        TARGET_NEW_VEHICLE = {   -- Цель сменила транспорт
            OFFICER  = { { '[STUB] OFFICER / TARGET_NEW_VEHICLE', 'officer/target_new_vehicle_1.wav' } },
            DISPATCH = { { '[STUB] DISPATCH / TARGET_NEW_VEHICLE', 'dispatch/target_new_vehicle_1.wav' } },
            CREW     = {
                { 'Subject has changed vehicles.', 'crew/target_new_vehicle_1.wav' },
                { 'Subject switched vehicles, we are following.', 'crew/target_new_vehicle_2.wav' },
            },
        },
        TARGET_STATIONARY = {   -- Цель остановилась
            OFFICER  = { { '[STUB] OFFICER / TARGET_STATIONARY', 'officer/target_stationary_1.wav' } },
            DISPATCH = { { '[STUB] DISPATCH / TARGET_STATIONARY', 'dispatch/target_stationary_1.wav' } },
            CREW     = {
                { 'Subject has stopped.', 'crew/target_stationary_1.wav' },
                { 'Subject is stationary.', 'crew/target_stationary_2.wav' },
            },
        },
        TARGET_MOVING = {   -- Цель снова движется
            OFFICER  = { { '[STUB] OFFICER / TARGET_MOVING', 'officer/target_moving_1.wav' } },
            DISPATCH = { { '[STUB] DISPATCH / TARGET_MOVING', 'dispatch/target_moving_1.wav' } },
            CREW     = {
                { 'Subject is on the move again.', 'crew/target_moving_1.wav' },
                { 'Subject is moving.', 'crew/target_moving_2.wav' },
            },
        },
        TARGET_INTERIOR = {   -- Цель, вероятно, вошла в здание
            OFFICER  = { { '[STUB] OFFICER / TARGET_INTERIOR', 'officer/target_interior_1.wav' } },
            DISPATCH = { { '[STUB] DISPATCH / TARGET_INTERIOR', 'dispatch/target_interior_1.wav' } },
            CREW     = {
                { 'Subject may have entered a structure. Setting up on the area.', 'crew/target_interior_1.wav' },
                { 'Possible entry into a building. Holding on the area.', 'crew/target_interior_2.wav' },
            },
        },
        TARGET_SEARCH_FAILED = {   -- Поиск ничего не дал
            OFFICER  = { { '[STUB] OFFICER / TARGET_SEARCH_FAILED', 'officer/target_search_failed_1.wav' } },
            DISPATCH = { { '[STUB] DISPATCH / TARGET_SEARCH_FAILED', 'dispatch/target_search_failed_1.wav' } },
            CREW     = {
                { 'Unable to reacquire. Holding over the last known area.', 'crew/target_search_failed_1.wav' },
                { 'Nothing yet. Holding the area, standing by.', 'crew/target_search_failed_2.wav' },
            },
        },
        TARGET_DEAD = {   -- Цель погибла (подтверждено)
            OFFICER  = { { '[STUB] OFFICER / TARGET_DEAD', 'officer/target_dead_1.wav' } },
            DISPATCH = { { '[STUB] DISPATCH / TARGET_DEAD', 'dispatch/target_dead_1.wav' } },
            CREW     = {
                { 'Subject is down. Ending observation.', 'crew/target_dead_1.wav' },
                { 'Subject is down. Terminating observation.', 'crew/target_dead_2.wav' },
            },
        },
        TARGET_ENDED = {   -- Цель отключилась (подтверждено)
            OFFICER  = { { '[STUB] OFFICER / TARGET_ENDED', 'officer/target_ended_1.wav' } },
            DISPATCH = { { '[STUB] DISPATCH / TARGET_ENDED', 'dispatch/target_ended_1.wav' } },
            CREW     = {
                { 'Observation on the subject is terminated.', 'crew/target_ended_1.wav' },
                { 'No further contact with the subject. Holding the area.', 'crew/target_ended_2.wav' },
            },
        },

        -- ======== КОМАНДЫ ОПЕРАТОРА И ПРОЧЕЕ ========
        CMD_CANCEL = {   -- /cancelair: отмена вызова
            OFFICER  = { { '[STUB] OFFICER / CMD_CANCEL', 'officer/cmd_cancel_1.wav' } },
            DISPATCH = {
                { 'Copy, air support cancelled.', 'dispatch/cmd_cancel_1.wav' },
                { 'Roger, cancelling the air unit.', 'dispatch/cmd_cancel_2.wav' },
                { 'Understood. Recalling the air unit.', 'dispatch/cmd_cancel_3.wav' },
            },
            CREW     = { { '[STUB] CREW / CMD_CANCEL', 'crew/cmd_cancel_1.wav' } },
        },
        CMD_TARGET = {   -- /airtarget: назначена новая цель
            OFFICER  = { { '[STUB] OFFICER / CMD_TARGET', 'officer/cmd_target_1.wav' } },
            DISPATCH = {
                { 'Copy, air unit is now observing the assigned subject.', 'dispatch/cmd_target_1.wav' },
                { 'Roger, air unit switching to the assigned subject.', 'dispatch/cmd_target_2.wav' },
            },
            CREW     = { { '[STUB] CREW / CMD_TARGET', 'crew/cmd_target_1.wav' } },
        },
        CMD_HOLD = {   -- /airhold: наблюдение за районом
            OFFICER  = { { '[STUB] OFFICER / CMD_HOLD', 'officer/cmd_hold_1.wav' } },
            DISPATCH = {
                { 'Copy, air unit holding on the area.', 'dispatch/cmd_hold_1.wav' },
                { 'Roger, air unit will observe the area.', 'dispatch/cmd_hold_2.wav' },
            },
            CREW     = { { '[STUB] CREW / CMD_HOLD', 'crew/cmd_hold_1.wav' } },
        },
        CMD_SEARCH = {   -- /airsearch: искать цель
            OFFICER  = { { '[STUB] OFFICER / CMD_SEARCH', 'officer/cmd_search_1.wav' } },
            DISPATCH = {
                { 'Copy, air unit searching the last known position.', 'dispatch/cmd_search_1.wav' },
                { 'Roger, air unit sweeping the last known area.', 'dispatch/cmd_search_2.wav' },
            },
            CREW     = { { '[STUB] CREW / CMD_SEARCH', 'crew/cmd_search_1.wav' } },
        },
        CALL_FAILED = {   -- Вызов не удался
            OFFICER  = { { '[STUB] OFFICER / CALL_FAILED', 'officer/call_failed_1.wav' } },
            DISPATCH = {
                { 'Air support is unavailable at this time.', 'dispatch/call_failed_1.wav' },
                { 'Unable to assign an air unit. Request closed.', 'dispatch/call_failed_2.wav' },
            },
            CREW     = { { '[STUB] CREW / CALL_FAILED', 'crew/call_failed_1.wav' } },
        },
        AMBIENT_AREA = {   -- Фоновая реплика во время патруля
            OFFICER  = { { '[STUB] OFFICER / AMBIENT_AREA', 'officer/ambient_area_1.wav' } },
            DISPATCH = { { '[STUB] DISPATCH / AMBIENT_AREA', 'dispatch/ambient_area_1.wav' } },
            CREW     = {
                { 'Nothing unusual from up here.', 'crew/ambient_area_1.wav' },
                { 'Maintaining observation of the area.', 'crew/ambient_area_2.wav' },
                { 'Area looks quiet from the air.', 'crew/ambient_area_3.wav' },
            },
        },
    },
}
