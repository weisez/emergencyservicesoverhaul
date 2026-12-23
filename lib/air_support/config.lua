-- air_support/config.lua
-- Централизованные настройки (раздел 21 ТЗ). Значения полётных параметров
-- ПРЕДВАРИТЕЛЬНЫЕ: их нужно подобрать экспериментально через /airdbg heli.
local C = {
    -- модели
    helicopter_model = 497,   -- Police Maverick
    pilot_model      = 280,   -- LSPD officer skin (заменяемо)
    pilot_ped_type   = 6,     -- PEDTYPE_COP
    observer_enabled = false, -- второй член экипажа: после Этапа 1

    -- параметры пробного полёта (Этап 0/1)
    probe_spawn_distance = 220.0, -- м от игрока
    probe_altitude       = 90.0,  -- м над игроком
    probe_speed          = 40.0,  -- cruise speed
    probe_duration       = 90,    -- сек, потом автоматический уход/удаление
    probe_log_interval   = 2000,  -- мс

    -- полёт (Этап 2). ВСЕ значения предварительные, подбираются по логам /airdbg flight.
    -- Скорости в тех единицах, что ждёт setCarCruiseSpeed (сверить с фактической: см. лог spd=).
    min_altitude   = 45.0,   -- м над землёй
    max_altitude   = 140.0,
    ceiling_z      = 450.0,  -- абсолютный потолок
    cruise_speed   = 40.0,
    max_speed      = 60.0,
    min_speed      = 8.0,
    acceleration   = 10.0,   -- ед/с^2
    deceleration   = 14.0,
    decel_distance = 120.0,  -- с какого расстояния до цели начинать тормозить
    arrival_radius = 45.0,
    alt_tolerance  = 25.0,
    waypoint_radius = 35.0,
    patrol_radius  = 120.0,
    orbit_step_deg = 45.0,
    flight_tick    = 250,    -- мс между шагами контроллера
    obstacle_check_interval = 700, -- мс
    clearance      = 12.0,   -- запас от препятствий (боковые лучи)
    lookahead      = 260.0,  -- на какую длину вперёд проверяем трассу
    spawn_min      = 320.0,  -- появление: не ближе (дальность стрима транспорта проверить)
    spawn_max      = 450.0,
    spawn_attempts = 12,
    arrival_timeout = 150,   -- сек
    leave_distance = 500.0,
    leave_timeout  = 120,    -- сек

    -- диспетчер и радио (Этап 3)
    dispatch_ack_delay    = { 2.0, 4.0 }, -- сек после реплики до следующего шага
    dispatch_assign_delay = { 2.5, 4.5 },
    radio_cooldown        = 4.0,   -- пауза между НЕважными (приоритет < 3) репликами
    radio_gap             = 0.6,   -- минимальная пауза между любыми репликами
    subtitle_duration     = 2.0,   -- минимальная длительность показа реплики
    subtitle_chars_per_sec = 17.0, -- скорость «речи» для расчёта длительности
    ambient_interval      = { 30.0, 50.0 },
    require_known_department = false, -- true: вызов только если ESO знает отдел (LSPD/SFPD/LVPD/FBI)
    allow_call_from_interior = false,

    -- цели и миссии (Этап 4)
    visual_range        = 350.0, -- дальше этого визуального контакта нет
    visual_check_interval = 0.5, -- сек между лучами вертолёт -> цель
    reacquire_after     = 0.8,   -- сек устойчивой видимости до «контакт установлен»
    stream_grace        = 1.0,   -- сек без цели в стриме до «потеряна» (мерцание стрима)
    los_grace           = 2.5,   -- сек перекрытой видимости до «потеряна»
    dead_confirm        = 1.5,   -- сек подтверждения смерти по состоянию педа
    disconnect_confirm  = 1.5,
    stationary_speed    = 1.5,   -- м/с
    stationary_time     = 3.0,
    stream_distance_estimate = 200.0, -- ПРИБЛИЗИТЕЛЬНО, проверить: радиус стрима игроков
    interior_inference  = true,  -- вывод «вероятно, в интерьере» по косвенным признакам
    speed_unit_scale    = 1.0,   -- м/с -> единицы setCarCruiseSpeed (подобрать по логам)
    follow_distance     = 90.0,
    follow_side         = 45.0,
    vehicle_agl_hi      = 110.0,
    foot_altitude       = 110.0,
    foot_radius         = 80.0,
    search_radius       = 250.0,
    search_timeout      = 100.0, -- сек поиска до режима ожидания
    interior_radius     = 70.0,
    retarget_threshold  = 30.0,  -- на сколько должна сместиться цель, чтобы перестроить маршрут
    occupant_scan_interval = 2.0,

    -- выбор точки мышью (Этап 5)
    area_selection     = true,     -- /requestair без ID открывает выбор точки
    cursor_ray_method  = 'manual', -- 'manual' (расчёт как в ESO) | 'api' (convertScreenCoordsToWorld3D)
    select_max_range   = 800.0,    -- дальше от камеры точку выбрать нельзя
    select_timeout     = 60.0,     -- сек, потом вызов закрывается
    select_overhead    = 40.0,     -- проверка «сверху свободно» (тоннель, мост, навес)
    select_world_limit = 3100.0,   -- границы карты SA
    marker_radius      = 6.0,
    marker_smooth      = 0.4,      -- 0..1, доля шага к целевой точке за кадр

    -- индикатор направления на вертолёт (Этап 6): виджет (красные вращающиеся лопасти + белая дуга)
    -- ездит по окружности вокруг центра экрана в сторону вертолёта, как индикаторы направления урона
    indicator_x            = 0.5,    -- центр окружности, доля ширины экрана
    indicator_y            = 0.5,    -- доля высоты экрана
    indicator_radius       = 0.30,   -- радиус окружности, доля высоты экрана
    indicator_scale        = 1.0,    -- размер виджета (база рассчитана на высоту экрана 1080)
    indicator_visible_range = 700.0, -- дальше этого вертолёт считается «не в прямой видимости»
    indicator_visible_mode = 'hide', -- когда вертолёт виден напрямую: 'hide' (скрыть) | 'dim' (остаётся на окружности, приглушён)
    indicator_dim_alpha    = 0.45,
    indicator_debounce     = 0.25,   -- сек устойчивости видимости до переключения (против мерцания на краю экрана)
    indicator_fade         = 0.25,   -- сек плавного появления/исчезновения
    indicator_smooth       = 10.0,   -- 1/с, сглаживание движения по окружности
    indicator_spin         = 7.0,    -- рад/с, вращение лопастей

    -- субтитры радиопереговоров (Этап 6)
    subtitle_font          = 'Arial',
    subtitle_font_size     = 16,     -- для высоты экрана 1080
    subtitle_max_width     = 0.5,    -- доля ширины экрана
    subtitle_bottom        = 0.90,   -- нижний край блока, доля высоты экрана
    subtitle_fade_in       = 0.15,
    subtitle_fade_out      = 0.35,
    subtitle_cut_fade      = 0.12,   -- быстрое затухание при прерывании реплики

    -- голос: офицер / диспетчер / экипаж (Этап 7). Фразы и события правятся в voice/*.lua
    voice_packs         = { 'default' },  -- какие паки фраз подключены (voice/packs/<имя>.lua), фразы паков суммируются
    voice_play_stubs    = true,           -- false: фразы-заглушки '[STUB] ...' молчат (в игре останутся только настоящие)
    -- voice_stub_speakers = { 'CREW' },  -- (по умолчанию не задано = заглушки всех) озвучивать заглушки только этих говорящих
    voice_closing_wait  = 25.0,           -- сек: сколько ждать, чтобы договорить закрывающий диалог после отмены/ухода
    voice_volume        = 1.0,            -- общая громкость голосов (0..1)
    voice_group_window  = 0.0,            -- сек: подавлять события одной группы и ПОСЛЕ сказанного (0 = только внутри одного тика, обычно этого достаточно)
    voice_audio_root    = 'moonloader\\Immersive Siren\\air_support\\voice\\', -- каталог звуков; пак ищется в подкаталоге <id>\\

    -- служебное
    model_load_timeout = 5.0,     -- сек
    log_to_chat        = true,    -- дублировать лог в чат (только ASCII)
}
return C
