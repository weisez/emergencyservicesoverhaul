-- air_support/dispatch/subtitles.lua
-- Субтитры радиопереговоров (разд. 11 ТЗ): нижняя центральная часть экрана, имя говорящего
-- отдельной строкой, полупрозрачная подложка и тень, плавное появление и исчезновение,
-- перенос длинных реплик, масштаб по разрешению. Длительность задаёт радио (синхронно со звуком).
local cfg = require 'air_support.config'
local log = require 'air_support.logger'

local M = {}

local library = require 'air_support.voice.library'

local font, font_size
local cur -- {speaker, text, t0, dur, cut}

local function have(n) return type(rawget(_G, n)) == 'function' end

function M.available()
    return have('renderCreateFont') and have('renderFontDrawText') and have('renderDrawBox')
        and have('renderGetFontDrawTextLength') and have('getScreenResolution')
end

local function ensure_font()
    local _, sh = getScreenResolution()
    local size = math.max(8, math.floor(cfg.subtitle_font_size * sh / 1080.0 + 0.5))
    if font and font_size == size then return true end
    if font and have('renderReleaseFont') then pcall(renderReleaseFont, font) end
    local ok, f = pcall(renderCreateFont, cfg.subtitle_font, size, 0)
    if not ok or not f then font = nil; return false end
    font, font_size = f, size
    return true
end

-- Показать реплику. Возвращает false, если субтитры недоступны (вызывающий выведет в чат).
function M.show(speaker, text, duration)
    if not M.available() or not ensure_font() then return false end
    cur = { speaker = speaker, text = tostring(text), t0 = os.clock(), dur = duration or cfg.subtitle_duration, cut = nil }
    return true
end

-- Быстро убрать текущую реплику (прерывание или конец сообщения)
function M.clear()
    if cur and not cur.cut then cur.cut = os.clock() end
end

function M.current() return cur end

local function text_w(s) return renderGetFontDrawTextLength(font, s) or 0 end

-- Перенос по словам; слово длиннее строки режется по символам
function M.wrap(text, max_w, measure)
    measure = measure or text_w
    local lines, line = {}, ''
    local function push() if line ~= '' then lines[#lines + 1] = line; line = '' end end
    for word in text:gmatch('%S+') do
        while measure(word) > max_w and #word > 1 do
            local cut = #word
            while cut > 1 and measure(word:sub(1, cut)) > max_w do cut = cut - 1 end
            push(); lines[#lines + 1] = word:sub(1, cut); word = word:sub(cut + 1)
        end
        local try = (line == '') and word or (line .. ' ' .. word)
        if measure(try) <= max_w then line = try else push(); line = word end
    end
    push()
    if #lines == 0 then lines[1] = '' end
    return lines
end

local function a(alpha, rgb)
    return math.floor(math.max(0, math.min(1, alpha)) * 255 + 0.5) * 0x1000000 + rgb
end

-- Каждый кадр
function M.frame()
    if not cur or not font then return end
    local now = os.clock()
    local age = now - cur.t0
    local alpha
    if cur.cut then
        alpha = 1 - (now - cur.cut) / math.max(0.01, cfg.subtitle_cut_fade)
    else
        local remain = cur.dur - age
        if remain <= 0 then cur = nil; return end
        alpha = math.min(1.0, age / math.max(0.01, cfg.subtitle_fade_in))
        if remain < cfg.subtitle_fade_out then alpha = math.min(alpha, remain / cfg.subtitle_fade_out) end
    end
    -- удалять можно только по концу срока или завершению быстрого затухания; нулевая
    -- прозрачность в самый первый кадр (кадр и show в один тик часов) не повод терять реплику
    if cur.cut and alpha <= 0 then cur = nil; return end
    if alpha <= 0 then return end

    local sw, sh = getScreenResolution()
    if not ensure_font() then return end
    local lh = (have('renderGetFontDrawHeight') and renderGetFontDrawHeight(font)) or font_size
    local pad = math.floor(font_size * 0.6)
    local max_w = sw * cfg.subtitle_max_width
    local sp = library.speaker(cur.speaker) or {}
    local label = sp.label or tostring(cur.speaker)
    local lines = M.wrap(cur.text, max_w)

    local w = text_w(label)
    for _, l in ipairs(lines) do w = math.max(w, text_w(l)) end
    local box_w = w + pad * 2
    local box_h = lh * (#lines + 1) + pad * 2 + math.floor(lh * 0.25)
    local x0 = (sw - box_w) / 2
    local y0 = sh * cfg.subtitle_bottom - box_h

    renderDrawBox(x0, y0, box_w, box_h, a(0.55 * alpha, 0x000000))

    local function txt(s, cx, y, rgb)
        local x = cx - text_w(s) / 2
        renderFontDrawText(font, s, x + 1, y + 1, a(0.8 * alpha, 0x000000)) -- тень
        renderFontDrawText(font, s, x, y, a(alpha, rgb))
    end
    local cxm = sw / 2
    local y = y0 + pad
    txt(label, cxm, y, sp.color or 0xFFFFFF)
    y = y + lh + math.floor(lh * 0.25)
    for _, l in ipairs(lines) do txt(l, cxm, y, 0xFFFFFF); y = y + lh end
end

-- Освободить ресурсы
function M.release()
    cur = nil
    if font and have('renderReleaseFont') then pcall(renderReleaseFont, font) end
    font, font_size = nil, nil
end

return M
