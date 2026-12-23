-- air_support/voice/events.lua
-- РЕЕСТР СОБЫТИЙ («состояний»), на которые могут говорить Officer / Dispatch / Crew.
-- Здесь лежит ЛОГИКА события (когда срабатывает, приоритет, кто и в каком порядке говорит).
-- САМИ ФРАЗЫ лежат в паках: voice/packs/*.lua. Подробности и рецепты: voice/README.md
--
-- Поля события:
--   id        уникальный идентификатор (латиница, цифры, _ ), им же называется блок в паке
--   title     человекочитаемое описание (для /airdbg voice list)
--   on        автозапуск: { state = 'EN_ROUTE' } при входе в состояние системы,
--                         { mission = 'SEARCH' } при переключении миссии.
--             Если on нет, событие запускается из кода: voice.fire('ID') (см. комментарий «как»)
--   speakers  кто и в каком порядке говорит (диалог). Пустой слот в паке = молчит
--   priority  1 фон ... 5 критично; важные реплики идут впереди обычных
--   cooldown  сек, не чаще (на событие); max_age  сек, после которых реплика устаревает
--   interrupt true: может прервать звучащую реплику с меньшим приоритетом
--   group     события одной группы не говорят одновременно: побеждает больший приоритет,
--             остальные подавляются на voice_group_window сек
--   ignore_cancel true: реплика звучит и после /cancelair (уход, закрытие вызова); без флага отмена гасит устаревшие реплики
--   enabled   false: событие выключено (вызовы voice.fire игнорируются)
--
-- ДОБАВИТЬ событие: скопируйте любой блок ниже, поменяйте id, добавьте такой же блок в пак.
-- УБРАТЬ событие: удалите блок здесь (или поставьте enabled = false) и блок в паке.

local ALL = { 'OFFICER', 'DISPATCH', 'CREW' }

return {

    -- ======== СОСТОЯНИЯ СИСТЕМЫ (разд. 17.1 ТЗ) ========
    -- как: зарезервировано: к этому моменту радио уже очищено, поэтому автоматически не вызывается
    { id = 'STATE_IDLE', title = 'Система свободна', speakers = ALL, priority = 2, max_age = 15, enabled = false },
    -- как: автоматически при входе в состояние REQUESTING
    { id = 'STATE_REQUESTING', title = 'Оператор запросил поддержку', on = { state = 'REQUESTING' }, speakers = ALL, priority = 4, max_age = 15 },
    -- как: автоматически при входе в DISPATCHING (после выбора точки, если она выбиралась)
    { id = 'STATE_DISPATCHING', title = 'Диспетчер назначает юнит', on = { state = 'DISPATCHING' }, speakers = ALL, priority = 4, max_age = 20 },
    -- как: из кода: в момент создания вертолёта (dispatch/manager.lua, on_spawn)
    { id = 'STATE_EN_ROUTE', title = 'Вертолёт поднялся и летит к месту', speakers = ALL, priority = 3, max_age = 20 },
    -- как: из кода: в момент прибытия (dispatch/manager.lua)
    { id = 'STATE_ON_SCENE', title = 'Вертолёт прибыл на место', speakers = ALL, priority = 4, max_age = 20 },
    -- как: автоматически при входе в TASK_SWITCHING (каждая смена миссии)
    { id = 'STATE_TASK_SWITCHING', title = 'Смена задачи', on = { state = 'TASK_SWITCHING' }, speakers = ALL, priority = 1, cooldown = 8, max_age = 6 },
    -- как: автоматически при входе в STANDBY
    { id = 'STATE_STANDBY', title = 'Ожидание', on = { state = 'STANDBY' }, speakers = ALL, priority = 2, cooldown = 10, max_age = 8, group = 'STANDBY' },
    -- как: автоматически при входе в LEAVING
    { id = 'STATE_LEAVING', title = 'Вертолёт уходит из района', on = { state = 'LEAVING' }, speakers = ALL, priority = 3, max_age = 20, ignore_cancel = true },
    -- как: автоматически при входе в CLEANUP
    { id = 'STATE_CLEANUP', title = 'Вызов закрывается', on = { state = 'CLEANUP' }, speakers = ALL, priority = 2, max_age = 15, ignore_cancel = true },

    -- ======== МИССИИ (разд. 17.2 ТЗ): срабатывают при переключении миссии ========
    -- как: автоматически при переключении миссии
    { id = 'MISSION_VEHICLE_PURSUIT', title = 'Сопровождение транспорта', on = { mission = 'VEHICLE_PURSUIT' }, speakers = ALL, priority = 2, cooldown = 10, max_age = 8, group = 'CONTACT' },
    -- как: автоматически при переключении миссии
    { id = 'MISSION_FOOT_PURSUIT', title = 'Сопровождение пешей цели', on = { mission = 'FOOT_PURSUIT' }, speakers = ALL, priority = 2, cooldown = 10, max_age = 8, group = 'CONTACT' },
    -- как: автоматически при переключении миссии
    { id = 'MISSION_AREA_SURVEILLANCE', title = 'Наблюдение за районом', on = { mission = 'AREA_SURVEILLANCE' }, speakers = ALL, priority = 2, cooldown = 20, max_age = 8 },
    -- как: автоматически при переключении миссии
    { id = 'MISSION_INTERIOR_SURVEILLANCE', title = 'Наблюдение за зданием', on = { mission = 'INTERIOR_SURVEILLANCE' }, speakers = ALL, priority = 2, cooldown = 20, max_age = 8, group = 'LOSS' },
    -- как: автоматически при переключении миссии
    { id = 'MISSION_SEARCH', title = 'Поиск потерянной цели', on = { mission = 'SEARCH' }, speakers = ALL, priority = 3, cooldown = 20, max_age = 10, group = 'LOSS' },
    -- как: автоматически при переключении миссии
    { id = 'MISSION_STANDBY', title = 'Удержание района', on = { mission = 'STANDBY' }, speakers = ALL, priority = 2, cooldown = 10, max_age = 8, group = 'STANDBY' },
    -- как: зарезервировано: такой миссии пока нет, вертолёт уходит через STATE_LEAVING
    { id = 'MISSION_RETURNING', title = 'Возврат/уход', speakers = ALL, priority = 2, max_age = 15, enabled = false },

    -- ======== СОБЫТИЯ ЦЕЛИ (разд. 7 ТЗ): из кода mission/manager.lua ========
    -- как: из кода: первый контакт
    { id = 'TARGET_VISUAL', title = 'Установлен визуальный контакт с целью', speakers = ALL, priority = 3, cooldown = 20, max_age = 10, group = 'CONTACT' },
    -- как: из кода: потеря контакта
    { id = 'TARGET_LOST', title = 'Потерян визуальный контакт', speakers = ALL, priority = 4, cooldown = 10, max_age = 8, group = 'LOSS' },
    -- как: из кода
    { id = 'TARGET_REACQUIRED', title = 'Контакт восстановлен', speakers = ALL, priority = 3, cooldown = 8, max_age = 8, group = 'CONTACT' },
    -- как: из кода
    { id = 'TARGET_ON_FOOT', title = 'Цель вышла из транспорта', speakers = ALL, priority = 4, cooldown = 8, max_age = 8, group = 'CONTACT' },
    -- как: из кода: вместо TARGET_ON_FOOT, если рядом были пассажиры
    { id = 'TARGET_ON_FOOT_GROUP', title = 'Из транспорта вышли несколько человек', speakers = ALL, priority = 4, cooldown = 8, max_age = 8, group = 'CONTACT' },
    -- как: из кода
    { id = 'TARGET_IN_VEHICLE', title = 'Цель села в транспорт', speakers = ALL, priority = 3, cooldown = 8, max_age = 8, group = 'CONTACT' },
    -- как: из кода
    { id = 'TARGET_NEW_VEHICLE', title = 'Цель сменила транспорт', speakers = ALL, priority = 3, cooldown = 8, max_age = 8, group = 'CONTACT' },
    -- как: из кода
    { id = 'TARGET_STATIONARY', title = 'Цель остановилась', speakers = ALL, priority = 2, cooldown = 15, max_age = 8 },
    -- как: из кода
    { id = 'TARGET_MOVING', title = 'Цель снова движется', speakers = ALL, priority = 2, cooldown = 15, max_age = 8 },
    -- как: из кода
    { id = 'TARGET_INTERIOR', title = 'Цель, вероятно, вошла в здание', speakers = ALL, priority = 4, cooldown = 20, max_age = 10 },
    -- как: из кода: таймаут поиска
    { id = 'TARGET_SEARCH_FAILED', title = 'Поиск ничего не дал', speakers = ALL, priority = 4, cooldown = 20, max_age = 12, group = 'STANDBY' },
    -- как: из кода
    { id = 'TARGET_DEAD', title = 'Цель погибла (подтверждено)', speakers = ALL, priority = 4, max_age = 12, group = 'STANDBY' },
    -- как: из кода
    { id = 'TARGET_ENDED', title = 'Цель отключилась (подтверждено)', speakers = ALL, priority = 4, max_age = 12, group = 'STANDBY' },

    -- ======== КОМАНДЫ ОПЕРАТОРА И ПРОЧЕЕ ========
    -- как: из кода (interrupt: прерывает менее важные реплики)
    { id = 'CMD_CANCEL', title = '/cancelair: отмена вызова', speakers = ALL, priority = 5, max_age = 15, interrupt = true, ignore_cancel = true },
    -- как: из кода
    { id = 'CMD_TARGET', title = '/airtarget: назначена новая цель', speakers = ALL, priority = 4, max_age = 15 },
    -- как: из кода
    { id = 'CMD_HOLD', title = '/airhold: наблюдение за районом', speakers = ALL, priority = 3, max_age = 15 },
    -- как: из кода
    { id = 'CMD_SEARCH', title = '/airsearch: искать цель', speakers = ALL, priority = 3, max_age = 15 },
    -- как: из кода (interrupt)
    { id = 'CALL_FAILED', title = 'Вызов не удался', speakers = ALL, priority = 5, max_age = 15, interrupt = true, ignore_cancel = true },
    -- как: из кода: раз в 30-50 с, пока нет цели
    { id = 'AMBIENT_AREA', title = 'Фоновая реплика во время патруля', speakers = ALL, priority = 1, cooldown = 25, max_age = 8 },
}
