-- air_support/voice/packs/example_extra.lua
-- ПРИМЕР второго пака (ВЫКЛЮЧЕН: enabled = false). Показывает, как добавлять фразы, не трогая default.
-- Чтобы включить: enabled = true и добавьте 'example_extra' в voice_packs (config.lua).
-- Фразы нескольких паков складываются в общий набор на слот (событие + говорящий).

return {
    id = 'example_extra',
    enabled = false,

    groups = {
        acks = {                                   -- общий набор «подтверждений»
            CREW     = { 'Copy.', 'Roger that.' },
            DISPATCH = { 'Copy.', '10-4.' },
        },
    },

    events = {
        STATE_ON_SCENE = {
            CREW = { 'Over the area now.', '@acks' },   -- своя фраза + весь набор acks для CREW
        },
        STATE_LEAVING = {
            OFFICER = { { 'Thanks for the support.', 'officer/thanks_1.wav' } },
        },
    },
}
