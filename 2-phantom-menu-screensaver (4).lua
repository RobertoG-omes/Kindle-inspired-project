--[[
Phantom menu sleep screen: an Atlus-style (Persona-like) menu screen built from the current book.

Enable it in: Settings > Screen > Sleep screen > Wallpaper > "Show phantom menu on sleep screen".
Everything is drawn into an offscreen buffer (shapes, rotated letters, the tilted cover), then
copied to the screen in one go. The buffer is 8-bit greyscale by default, or 32-bit colour when
the screen is a colour e-ink one and a colour theme is picked in
Sleep screen > Wallpaper > "Phantom menu theme". Layout coordinates are in a 1236 x 1648 design space,
scaled to the actual screen.

Two styles are available in Sleep screen > Wallpaper > "Phantom menu style": the original Persona-like
menu, a Fallout / Pip-Boy terminal read-out (dithered cover, block progress bar, command lines), an
Elden Ring style page (Grace header, framed cover, boss-HUD progress bar), a Metaphor: ReFantazio fantasy UI
(slanted bands, tilted cover) a Hades Boon-screen frame (Greek key borders, God Gauge bar)
and an Assassin's Creed Animus read-out (DNA helix background, memory fragment frame, synchronization bar).
--]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local ReaderUI = require("apps/reader/readerui")
local ScreenSaverWidget = require("ui/widget/screensaverwidget")
local Screensaver = require("ui/screensaver")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local Widget = require("ui/widget/widget")
local bit = require("bit")
local logger = require("logger")
local util = require("util")
local _ = require("gettext")

local Screen = Device.screen
local C8 = Blitbuffer.Color8
local ColorRGB32 = Blitbuffer.ColorRGB32

local SCREENSAVER_TYPE = "phantom_menu"

local THEME_SETTING = "phantom_menu_theme"
local STYLE_SETTING = "phantom_menu_style"

-- layouts: "persona" is the original Atlus-like menu, "terminal" the Fallout / Pip-Boy read-out,
-- "eldenring" a sober Grace / boss-HUD page, "metaphor" a slanted fantasy UI, "hades" a boon-screen frame,
-- "assassin" an Animus memory-sync read-out
local STYLES = {
    persona = { name = "Persona menu (default)" },
    terminal = { name = "Terminal (Fallout / Pip-Boy)" },
    eldenring = { name = "Elden Ring (Grace / Boss HUD)" },
    metaphor = { name = "Metaphor: ReFantazio (Fantasy UI)" },
    hades = { name = "Hades (Boon / Olympus)" },
    assassin = { name = "Assassin's Creed (Animus / Sync)" },
}
local STYLE_ORDER = { "persona", "terminal", "eldenring", "metaphor", "hades", "assassin" }

-- A colour is { r, g, b, l = luminance }: l is what greyscale buffers get.
local function col(hex)
    local r, g, b = bit.band(bit.rshift(hex, 16), 0xFF), bit.band(bit.rshift(hex, 8), 0xFF), bit.band(hex, 0xFF)
    return { r, g, b, l = math.floor(0.299 * r + 0.587 * g + 0.114 * b + 0.5) }
end

-- Every colour on the screen is one of these roles.
--   ink / paper    the dark and light of the layout (outlines, rims, shadows and text)
--   accent         selected menu row, pointer, ticker bar; on_accent is text drawn on it
--   tag / tag_text the weekday block on the calendar card
--   ray            speed rays on the background
--   tex_dark/light the art texture inside the splash, kept dim behind the cover
--   dim            values on unselected menu rows
--   scrap_accent   share of ransom-note letters printed on accent-coloured scraps
-- "classic" is the original black and white look and is used on greyscale screens.
local THEMES = {
    classic = {
        name = "Classic (black and white)",
        ink = col(0x000000), paper = col(0xFFFFFF),
        accent = col(0xFFFFFF), on_accent = col(0x000000),
        tag = col(0x000000), tag_text = col(0xFFFFFF),
        ray = col(0x222222), tex_dark = col(0x464646), tex_light = col(0xE6E6E6),
        dim = col(0xB4B4B4), scrap_accent = 0,
    },
    persona3 = {
        name = "Persona 3 (blue)",
        ink = col(0x050B2B), paper = col(0xE6F7FF),
        accent = col(0x19B5FE), on_accent = col(0x050B2B),
        tag = col(0x0B3FBF), tag_text = col(0xE6F7FF),
        ray = col(0x0A1D52), tex_dark = col(0x0B2A6B), tex_light = col(0x2FB6F5),
        dim = col(0x7FA9D6), scrap_accent = 0.3,
    },
    persona4 = {
        name = "Persona 4 (yellow)",
        ink = col(0x0A0A0A), paper = col(0xFFFBE6),
        accent = col(0xFFD500), on_accent = col(0x0A0A0A),
        tag = col(0x0A0A0A), tag_text = col(0xFFD500),
        ray = col(0x3A2E00), tex_dark = col(0x7A5C00), tex_light = col(0xFFD500),
        dim = col(0xC9B458), scrap_accent = 0.3,
    },
    persona5 = {
        name = "Persona 5 (red)",
        ink = col(0x0A0A0A), paper = col(0xFFFFFF),
        accent = col(0xE5191C), on_accent = col(0xFFFFFF),
        tag = col(0xE5191C), tag_text = col(0xFFFFFF),
        ray = col(0x3A0508), tex_dark = col(0x5A0A0D), tex_light = col(0xE5191C),
        dim = col(0xA8A8A8), scrap_accent = 0.3,
    },
    pipboy = {
        name = "Pip-Boy (green phosphor)",
        ink = col(0x03140A), paper = col(0x9BFFB4),
        accent = col(0x1AFF5C), on_accent = col(0x03140A),
        tag = col(0x03140A), tag_text = col(0x1AFF5C),
        ray = col(0x06301A), tex_dark = col(0x0B3D1E), tex_light = col(0x1AFF5C),
        dim = col(0x2E8F4E), scrap_accent = 0.3,
    },
    amber = {
        name = "Terminal (amber)",
        ink = col(0x140A00), paper = col(0xFFD9A0),
        accent = col(0xFFB000), on_accent = col(0x140A00),
        tag = col(0x140A00), tag_text = col(0xFFB000),
        ray = col(0x331C00), tex_dark = col(0x5C3600), tex_light = col(0xFFB000),
        dim = col(0xA66F00), scrap_accent = 0.3,
    },
}
local THEME_ORDER = { "classic", "persona3", "persona4", "persona5", "pipboy", "amber" }

-- Not part of any theme: black and white for masks, whatever the theme.
local MASK_ON, MASK_OFF = col(0xFFFFFF), col(0x000000)

-- true while drawing into 32-bit colour buffers, false for 8-bit greyscale ones
local rgb_mode = false

local FONT = {
    sans_bi = "noto/NotoSans-BoldItalic.ttf",
}
-- mixed faces for the ransom-note letters
local RANSOM_FACES = {
    "noto/NotoSerif-Bold.ttf",
    "noto/NotoSans-Bold.ttf",
    "noto/NotoSans-BoldItalic.ttf",
    "droid/DroidSansMono.ttf",
}
-- letter sizes relative to the line size; few distinct sizes keep KOReader's font cache small
local RANSOM_SCALES = { 0.82, 0.96, 1.1 }

--------------------------------------------------------------------------------
-- Drawing helpers (on 8-bit greyscale or 32-bit colour buffers, see rgb_mode)
--------------------------------------------------------------------------------

-- deterministic random numbers, so a book always gets the same scraps and splash
local function newRandom(seed)
    local state = seed % 2147483646 + 1
    return function(a, b)
        state = state * 16807 % 2147483647
        local r = (state - 1) / 2147483646
        if a then return a + r * (b - a) end
        return r
    end
end

local function stringSeed(s)
    local h = 7
    for i = 1, #s do h = (h * 31 + s:byte(i)) % 2147483647 end
    return h
end

-- the Blitbuffer colour for one of our colours, in the current mode
local function bbColor(c)
    if rgb_mode then return ColorRGB32(c[1], c[2], c[3], 0xFF) end
    return C8(c.l)
end

-- note: paintRect and fill take a luminance, so colour buffers need paintRectRGB32
local function paintRect(bb, x, y, w, h, c)
    if rgb_mode then
        bb:paintRectRGB32(x, y, w, h, bbColor(c))
    else
        bb:paintRect(x, y, w, h, bbColor(c))
    end
end

-- sets one pixel (an element of a pixel row) to a colour
local function putPixel(p, c)
    if rgb_mode then
        p.r, p.g, p.b, p.alpha = c[1], c[2], c[3], 0xFF
    else
        p.a = c.l
    end
end

-- luminance (0-255) of a pixel of one of our buffers
local function lumaOf(p)
    if rgb_mode then return (p.r * 77 + p.g * 150 + p.b * 29) / 256 end
    return p.a
end

-- even-odd scanline fill; pts is a flat {x1, y1, x2, y2, ...} list,
-- fill is a colour or a function(y, x0, x1) painting that span itself
local function fillPoly(bb, pts, fill)
    local n = #pts / 2
    local w, h = bb:getWidth(), bb:getHeight()
    local ymin, ymax = math.huge, -math.huge
    for i = 2, #pts, 2 do
        if pts[i] < ymin then ymin = pts[i] end
        if pts[i] > ymax then ymax = pts[i] end
    end
    ymin, ymax = math.max(0, math.floor(ymin)), math.min(h - 1, math.ceil(ymax))
    local color = type(fill) == "table" and fill
    local xs = {}
    for y = ymin, ymax do
        local yc = y + 0.5
        local count = 0
        for i = 1, n do
            local j = i % n + 1
            local x1, y1, x2, y2 = pts[2 * i - 1], pts[2 * i], pts[2 * j - 1], pts[2 * j]
            if (y1 <= yc and y2 > yc) or (y2 <= yc and y1 > yc) then
                count = count + 1
                xs[count] = x1 + (yc - y1) * (x2 - x1) / (y2 - y1)
            end
        end
        for k = #xs, count + 1, -1 do xs[k] = nil end
        table.sort(xs)
        for k = 1, count - 1, 2 do
            local x0 = math.max(0, math.ceil(xs[k] - 0.5))
            local x1 = math.min(w - 1, math.floor(xs[k + 1] - 0.5))
            if x1 >= x0 then
                if color then
                    paintRect(bb, x0, y, x1 - x0 + 1, 1, color)
                else
                    fill(y, x0, x1)
                end
            end
        end
    end
end

-- moves every point d pixels away from (cx, cy): a cheap outline for convex-ish shapes
local function grow(pts, cx, cy, d)
    local out = {}
    for i = 1, #pts, 2 do
        local dx, dy = pts[i] - cx, pts[i + 1] - cy
        local len = math.sqrt(dx * dx + dy * dy)
        if len == 0 then len = 1 end
        out[i] = pts[i] + dx / len * d
        out[i + 1] = pts[i + 1] + dy / len * d
    end
    return out
end

local function centroid(pts)
    local sx, sy, n = 0, 0, #pts / 2
    for i = 1, #pts, 2 do sx, sy = sx + pts[i], sy + pts[i + 1] end
    return sx / n, sy / n
end

local function thickLine(bb, x0, y0, x1, y1, width, color)
    local dx, dy = x1 - x0, y1 - y0
    local len = math.sqrt(dx * dx + dy * dy)
    local nx, ny = -dy / len * width / 2, dx / len * width / 2
    fillPoly(bb, { x0 + nx, y0 + ny, x1 + nx, y1 + ny, x1 - nx, y1 - ny, x0 - nx, y0 - ny }, color)
end

local function star(bb, x, y, r, color)
    local pts = {}
    for k = 0, 9 do
        local rr = k % 2 == 0 and r or r * 0.42
        local a = math.rad(-90 + k * 36)
        pts[#pts + 1] = x + rr * math.cos(a)
        pts[#pts + 1] = y + rr * math.sin(a)
    end
    fillPoly(bb, pts, color)
end

-- half extents of a w x h box rotated by deg
local function rotatedExtents(w, h, deg)
    local c, s = math.abs(math.cos(math.rad(deg))), math.abs(math.sin(math.rad(deg)))
    return (w * c + h * s) / 2, (w * s + h * c) / 2
end

-- Draws src rotated counter-clockwise by deg around its center, centered on (cx, cy).
-- With a mask (same size as src), only pixels where the mask is set are drawn.
-- With a colour, that is painted instead of src's pixels (src may then be nil).
local function rotBlit(dst, src, mask, cx, cy, deg, color)
    local ref = src or mask
    local sw, sh = ref:getWidth(), ref:getHeight()
    local dw, dh = dst:getWidth(), dst:getHeight()
    local c, s = math.cos(math.rad(deg)), math.sin(math.rad(deg))
    local hw, hh = sw / 2, sh / 2
    local ex, ey = rotatedExtents(sw, sh, deg)
    local x0, x1 = math.max(0, math.floor(cx - ex)), math.min(dw - 1, math.ceil(cx + ex))
    local y0, y1 = math.max(0, math.floor(cy - ey)), math.min(dh - 1, math.ceil(cy + ey))
    for y = y0, y1 do
        local v = y + 0.5 - cy
        local row = dst:getPixelP(0, y)
        for x = x0, x1 do
            local u = x + 0.5 - cx
            local sx = math.floor(u * c - v * s + hw)
            local sy = math.floor(u * s + v * c + hh)
            if sx >= 0 and sx < sw and sy >= 0 and sy < sh then
                local m = mask and mask:getPixelP(sx, sy)[0]
                if not m or (rgb_mode and m.r or m.a) > 127 then
                    if color then
                        putPixel(row[x], color)
                    elseif rgb_mode then
                        local s = src:getPixelP(sx, sy)[0]
                        local d = row[x]
                        d.r, d.g, d.b, d.alpha = s.r, s.g, s.b, 0xFF
                    else
                        row[x].a = src:getPixelP(sx, sy)[0].a
                    end
                end
            end
        end
    end
end

local function newBB(w, h, color)
    local bb = Blitbuffer.new(math.max(1, math.floor(w)), math.max(1, math.floor(h)),
        rgb_mode and Blitbuffer.TYPE_BBRGB32 or Blitbuffer.TYPE_BB8)
    paintRect(bb, 0, 0, bb:getWidth(), bb:getHeight(), color or MASK_OFF)
    return bb
end

--------------------------------------------------------------------------------
-- Text
--------------------------------------------------------------------------------

-- Font:getFace scales sizes by screen dpi; the layout works in real pixels
local function face(name, px)
    return Font:getFace(name, px * 1000 / Screen:scaleBySize(1000))
end

-- anchor: "l", "m" or "r" on x, "t" or "m" on y; returns the text size
local function drawText(bb, text, font_name, px, color, x, y, ax, ay, max_width)
    local tw = TextWidget:new {
        text = text,
        face = face(font_name, px),
        fgcolor = bbColor(color),
        max_width = max_width,
    }
    local size = tw:getSize()
    local dx = (ax == "r" and size.w) or (ax == "m" and size.w / 2) or 0
    local dy = (ay == "m" and size.h / 2) or 0
    tw:paintTo(bb, math.floor(x - dx), math.floor(y - dy))
    tw:free()
    return size
end

-- ransom note: every letter on its own scrap, mixed faces and sizes, some inverted (and, in colour
-- themes, some printed on accent-coloured scraps), all tilted.
-- slope tilts the whole line (pixels down per pixel right). Returns the x after the last letter.
local function ransom(dst, mask, x, y, text, size, rand, theme, opts)
    opts = opts or {}
    local inv_ratio = opts.inv_ratio or 0.5
    local accent_ratio = opts.no_accent and 0 or theme.scrap_accent
    local start_x = x
    for _, ch in ipairs(util.splitToChars(text)) do
        if ch == " " then
            x = x + size * 0.35
        else
            local r = rand()
            local inv = r < inv_ratio
            local on_accent = not inv and r > 1 - accent_ratio
            local tw = TextWidget:new {
                text = ch,
                face = face(RANSOM_FACES[math.min(#RANSOM_FACES, math.floor(rand(1, #RANSOM_FACES + 1)))],
                    math.floor(size * RANSOM_SCALES[math.min(3, math.floor(rand(1, 4)))])),
                fgcolor = bbColor(inv and theme.paper or (on_accent and theme.on_accent or theme.ink)),
            }
            local sz = tw:getSize()
            local pad = math.floor(size * 0.1)
            local rim = (inv and opts.outline ~= false) and math.max(2, math.floor(size * 0.04)) or 0
            local w, h = sz.w + 2 * (pad + rim), sz.h + 2 * rim
            local tile = newBB(w, h, on_accent and theme.accent or theme.paper)
            if inv then paintRect(tile, rim, rim, w - 2 * rim, h - 2 * rim, theme.ink) end
            tw:paintTo(tile, rim + pad, rim)
            tw:free()
            local deg = rand(-14, 14)
            local cx = x + w / 2
            local cy = y + h / 2 + rand(-0.1, 0.1) * size + (cx - start_x) * (opts.slope or 0)
            rotBlit(dst, tile, nil, cx, cy, deg)
            if mask then rotBlit(mask, tile, nil, cx, cy, deg, MASK_ON) end
            tile:free()
            x = x + w * 0.92 - 4
        end
    end
    return x
end

--------------------------------------------------------------------------------
-- Book data
--------------------------------------------------------------------------------

local function compactDuration(secs)
    local h, m = math.floor(secs / 3600), math.floor((secs % 3600) / 60)
    if h == 0 then return string.format("%iM", m) end
    return string.format("%iH %iM", h, m)
end

local function timeOfDay(hour)
    if hour < 5 then return "LATE NIGHT"
    elseif hour < 9 then return "EARLY MORNING"
    elseif hour < 12 then return "MORNING"
    elseif hour < 14 then return "LUNCHTIME"
    elseif hour < 18 then return "AFTERNOON"
    elseif hour < 21 then return "EVENING"
    end
    return "LATE NIGHT"
end

local function getBookData(ui, state)
    local props = ui.doc_props or {}
    local title = (props.display_title or ""):gsub("%s*%b()", ""):gsub("%s*%b[]", "")
    local author = (props.authors or ""):match("^[^\n]*") or ""
    local settings = ui.doc_settings and ui.doc_settings.data or {}
    local total = math.max(settings.doc_pages or 1, 1)
    local page = math.min(math.max((state and state.page) or 1, 1), total)
    local avg = ui.statistics and ui.statistics.avg_time or 0.5
    local now = os.date("*t")
    return {
        title = util.trim(title) ~= "" and util.trim(title) or "Untitled",
        author = author,
        series = (props.series and props.series ~= "") and props.series or nil,
        series_index = props.series_index,
        page = page,
        total = total,
        pct = math.floor(page / total * 100 + 0.5),
        time_left = compactDuration(avg * (total - page)),
        date = string.format("%i/%i", now.month, now.day),
        weekday = os.date("%a"):upper(),
        time_of_day = timeOfDay(now.hour),
    }
end

-- the cover as a buffer we own (8-bit or colour, per rgb_mode), or nil
local function getCover(ui)
    if not (ui.bookinfo and ui.document) then return end
    local ok, bb = pcall(ui.bookinfo.getCoverImage, ui.bookinfo, ui.document)
    if not ok or not bb then return end
    local owned = newBB(bb:getWidth(), bb:getHeight())
    owned:blitFrom(bb, 0, 0, 0, 0, bb:getWidth(), bb:getHeight())
    bb:free()
    return owned
end

-- splits the title into up to 3 lines of similar length
local function titleLines(title)
    local words = util.splitToArray(title:upper(), " ")
    local n = #title <= 9 and 1 or (#title <= 20 and 2 or 3)
    local target = #title / n
    local lines, cur = {}, ""
    for _, word in ipairs(words) do
        if cur ~= "" and #cur + 1 + #word > target + 3 and #lines < n - 1 then
            table.insert(lines, cur)
            cur = word
        else
            cur = cur == "" and word or cur .. " " .. word
        end
    end
    table.insert(lines, cur)
    return lines
end

--------------------------------------------------------------------------------
-- The screen
--------------------------------------------------------------------------------

local function drawPersona(canvas, book, cover, theme)
    theme = theme or THEMES.classic
    rgb_mode = canvas:getType() == Blitbuffer.TYPE_BBRGB32
    local W, H = canvas:getWidth(), canvas:getHeight()
    local kx, ky = W / 1236, H / 1648
    local k = math.min(kx, ky)
    local function X(v) return v * kx end
    local function Y(v) return v * ky end
    local rand = newRandom(stringSeed(book.title))

    paintRect(canvas, 0, 0, W, H, theme.ink)

    -- speed rays
    local ox, oy = X(820), Y(640)
    for deg = 0, 354, 6 do
        local a0, a1 = math.rad(deg), math.rad(deg + 2.2)
        local R = 3000 * k
        fillPoly(canvas, { ox, oy, ox + R * math.cos(a0), oy + R * math.sin(a0), ox + R * math.cos(a1), oy + R * math.sin(a1) }, theme.ray)
    end

    -- splash: white rim, black rim, then the art texture split by a diagonal
    local scx, scy = X(800), Y(640)
    local splash = {}
    local spikes = 17
    for i = 0, spikes * 2 - 1 do
        local a = 2 * math.pi * i / (spikes * 2) + rand(-0.05, 0.05)
        local r = (i % 2 == 0) and rand(640 * 0.85, 640 * 1.1) or rand(430 * 0.8, 430)
        splash[#splash + 1] = scx + r * k * math.cos(a)
        splash[#splash + 1] = scy + r * k * math.sin(a)
    end
    fillPoly(canvas, grow(splash, scx, scy, 10 * k), theme.paper)
    fillPoly(canvas, grow(splash, scx, scy, 4 * k), theme.ink)

    local split_y0, split_y1 = Y(1250), Y(380) -- the slash, from the left edge to the right edge
    if cover then
        -- the cover's illustration (below its own lettering), scaled to fill the screen
        local cw, ch = cover:getWidth(), cover:getHeight()
        local art_top = math.floor(ch * 0.58)
        local aw, ah = cw, ch - art_top
        local f = math.max(W / aw, H / ah)
        local off_x, off_y = (aw - W / f) * 0.66, (ah - H / f) * 0.45
        fillPoly(canvas, splash, function(y, x0, x1)
            local row = canvas:getPixelP(0, y)
            -- bilinear sampling, so the upscaled art thresholds into smooth shapes
            local fy = math.min(ch - 1.001, math.max(0, art_top + off_y + y / f - 0.5))
            local sy = math.floor(fy)
            local ty = fy - sy
            local r0, r1 = cover:getPixelP(0, sy), cover:getPixelP(0, sy + 1)
            for x = x0, x1 do
                local fx = math.min(cw - 1.001, math.max(0, off_x + x / f - 0.5))
                local sx = math.floor(fx)
                local tx = fx - sx
                local l00, l01 = lumaOf(r0[sx]), lumaOf(r0[sx + 1])
                local l10, l11 = lumaOf(r1[sx]), lumaOf(r1[sx + 1])
                local top = l00 + (l01 - l00) * tx
                local bottom = l10 + (l11 - l10) * tx
                local v = top + (bottom - top) * ty
                local line_y = split_y0 + (split_y1 - split_y0) * x / W
                if y > line_y then -- negative below the slash
                    putPixel(row[x], v > 92 and theme.tex_dark or theme.tex_light)
                else
                    putPixel(row[x], v > 150 and theme.tex_light or theme.tex_dark)
                end
            end
        end)
    else
        fillPoly(canvas, splash, theme.tex_light)
    end
    thickLine(canvas, 0, split_y0, W, split_y1, 14 * k, theme.paper)
    thickLine(canvas, 0, split_y0 + 22 * k, W, split_y1 + 22 * k, 10 * k, theme.ink)

    -- the cover, tilted, on a jagged white scrap with a hard black shadow
    if cover then
        local cw = math.floor(560 * k)
        local ch = math.floor(cw * cover:getHeight() / cover:getWidth())
        local scaled = cover:scale(cw, ch)
        local pad = math.floor(30 * k)
        local card_w, card_h = cw + 2 * pad, ch + 2 * pad
        local jag = {}
        local function edge(x, y) jag[#jag + 1] = x; jag[#jag + 1] = y end
        local cut = function() return rand(0, pad - 6 * k) end
        for i = 0, 11 do edge(card_w * i / 12, cut()) end
        for i = 0, 11 do edge(card_w - cut(), card_h * i / 12) end
        for i = 0, 11 do edge(card_w - card_w * i / 12, card_h - cut()) end
        for i = 0, 11 do edge(cut(), card_h - card_h * i / 12) end

        local card = newBB(card_w, card_h, theme.paper)
        card:blitFrom(scaled, pad, pad, 0, 0, cw, ch)
        scaled:free()
        local card_mask = newBB(card_w, card_h, MASK_OFF)
        fillPoly(card_mask, jag, MASK_ON)
        paintRect(card_mask, pad, pad, cw, ch, MASK_ON)

        local rim_d = math.floor(7 * k)
        local rim = newBB(card_w + 2 * rim_d, card_h + 2 * rim_d, MASK_OFF)
        local jag_rim = {}
        for i = 1, #jag, 2 do jag_rim[i], jag_rim[i + 1] = jag[i] + rim_d, jag[i + 1] + rim_d end
        local jcx, jcy = centroid(jag_rim)
        fillPoly(rim, grow(jag_rim, jcx, jcy, rim_d), MASK_ON)

        local cx, cy, deg = X(820), Y(600), 7
        rotBlit(canvas, nil, rim, cx + 22 * k, cy + 26 * k, deg, theme.ink) -- shadow
        rotBlit(canvas, nil, rim, cx, cy, deg, theme.ink)
        rotBlit(canvas, card, card_mask, cx, cy, deg)
        card:free()
        card_mask:free()
        rim:free()
    end

    -- calendar card, top right
    do
        local s = 0.85 * k
        local lw, lh = 520 * s, 260 * s
        local layer, mask = newBB(lw, lh, theme.ink), newBB(lw, lh, MASK_OFF)
        local shape = { 30 * s, 30 * s, 500 * s, 0, 480 * s, 200 * s, 0, 230 * s }
        fillPoly(layer, shape, theme.paper)
        fillPoly(mask, shape, MASK_ON)
        drawText(layer, book.date, FONT.sans_bi, (#book.date <= 4 and 124 or 100) * s, theme.ink, 40 * s, 34 * s)
        fillPoly(layer, { 330 * s, 40 * s, 480 * s, 30 * s, 470 * s, 110 * s, 320 * s, 120 * s }, theme.tag)
        drawText(layer, book.weekday, FONT.sans_bi, 50 * s, theme.tag_text, 400 * s, 75 * s, "m", "m")
        local words = util.splitToArray(book.time_of_day, " ")
        for i, word in ipairs(words) do
            drawText(layer, word, FONT.sans_bi, (#word > 6 and 26 or 34) * s, theme.ink, 330 * s, (130 + (i - 1) * 35) * s)
        end
        local ex, ey = rotatedExtents(lw, lh, 8)
        rotBlit(canvas, layer, mask, W - X(480) + ex, Y(24) + ey, 8)
        layer:free()
        mask:free()
    end

    -- ransom title, top left, each line sloping down to the right
    do
        local lines = titleLines(book.title)
        local size = (#lines == 3 and 84 or 98) * k
        local longest = 0
        for _, line in ipairs(lines) do longest = math.max(longest, #line) end
        size = math.min(size, 760 * k / (longest * 0.78))
        for i, line in ipairs(lines) do
            ransom(canvas, nil, X(20 + 30 * (i - 1)), Y(40) + (i - 1) * size * 1.52, line, size, rand, theme,
                { slope = math.tan(math.rad(8)) })
        end
    end

    -- menu: a stack of slanted rows, the selected one inverted and blown up
    do
        local lw, lh = 1000 * k, 760 * k
        local layer, mask = newBB(lw, lh, theme.ink), newBB(lw, lh, MASK_OFF)
        local last_label, last_value
        if book.series then
            last_label, last_value = "SERIES", book.series_index and ("BOOK " .. book.series_index) or book.series:upper()
        else
            last_label, last_value = "AUTHOR", (book.author:match("(%S+)$") or book.author):upper()
        end
        local rows = {
            { "RESUME", "P." .. book.page },
            { "PROGRESS", book.pct .. "%" },
            { "TIME", book.time_left },
            { last_label, last_value },
        }
        local y = 20 * k
        for i, row in ipairs(rows) do
            local x = (40 + (i - 1) * 44) * k
            if i == 2 then
                local shape = { x - 30 * k, y + 10 * k, x + 900 * k, y - 20 * k, x + 870 * k, y + 190 * k, x - 10 * k, y + 170 * k }
                fillPoly(layer, shape, theme.accent)
                fillPoly(mask, shape, MASK_ON)
                ransom(layer, mask, x + 10 * k, y + 22 * k, row[1], 70 * k, rand, theme,
                    { inv_ratio = 0.35, outline = false, no_accent = true })
                drawText(layer, row[2], FONT.sans_bi, 110 * k, theme.on_accent, x + 860 * k, y + 90 * k, "r", "m")
                y = y + 220 * k
            else
                local shape = { x, y + 6 * k, x + 560 * k, y, x + 545 * k, y + 86 * k, x + 8 * k, y + 92 * k }
                local scx2, scy2 = centroid(shape)
                fillPoly(layer, shape, theme.paper)
                fillPoly(mask, shape, MASK_ON)
                fillPoly(layer, grow(shape, scx2, scy2, -5 * k), theme.ink)
                drawText(layer, row[1], FONT.sans_bi, 50 * k, theme.paper, x + 26 * k, y + 46 * k, "l", "m")
                drawText(layer, row[2], FONT.sans_bi, 40 * k, theme.dim, x + 530 * k, y + 46 * k, "r", "m")
                y = y + 118 * k
            end
        end
        local ex, ey = rotatedExtents(lw, lh, 7)
        rotBlit(canvas, layer, mask, X(40) + ex, Y(900) + ey, 7)
        layer:free()
        mask:free()
    end

    -- pointer at the selected row, stars
    fillPoly(canvas, { X(6), Y(1150), X(140), Y(1110), X(52), Y(1200) }, theme.accent)
    for _, st in ipairs({ { 1130, 360, 40 }, { 110, 900, 30 }, { 1160, 1500, 50 }, { 700, 150, 22 } }) do
        star(canvas, X(st[1]), Y(st[2]), (st[3] + 10) * k, theme.ink)
        star(canvas, X(st[1]), Y(st[2]), st[3] * k, theme.paper)
    end

    -- ticker along the bottom
    local bar_h = math.floor(64 * k)
    paintRect(canvas, 0, H - bar_h, W, bar_h, theme.accent)
    -- built with inserts: a nil in a table constructor leaves a hole that table.concat rejects
    local parts = {}
    if book.author ~= "" then table.insert(parts, book.author:upper()) end
    if book.series and book.series ~= "" then table.insert(parts, book.series:upper()) end
    table.insert(parts, "KEEP READING")
    local ticker = "•  " .. table.concat(parts, "  •  ") .. "  "
    drawText(canvas, ticker:rep(3), FONT.sans_bi, 30 * k, theme.on_accent, 24 * k, H - bar_h / 2, "l", "m", W - 24 * k)
end

--------------------------------------------------------------------------------
-- Terminal style (Fallout / Pip-Boy): a CRT-like read-out of the current book
--------------------------------------------------------------------------------

local MONO = "droid/DroidSansMono.ttf"
local MONO_ADVANCE = 0.6 -- width of one monospace character, relative to its size

-- every string of the terminal screen, in one place so it is easy to rename
local TERMINAL_TEXT = {
    header = "ROBCO INDUSTRIES // TERMINAL DE LEITURA", -- or e.g. "ONYX-CHIBA OS v2.4"
    loaded = "> ARQUIVO_CARREGADO: %s",
    progress = "SYNC / PROGRESSO:",
    title = "TITULO",
    position = "POSIÇÃO_ATUAL",
    time = "TEMPO_RESTANTE", -- the time left in the book (use "TEMPO_CONECTADO" if you prefer)
    directory = "DIRETÓRIO",
    resume = "CONTINUAR_LEITURA",
    no_cover = "SEM CAPA",
}

-- 4x4 ordered-dither matrix, for the retro stippled cover
local BAYER4 = { 0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5 }

-- a rectangle with cut corners (octagon), as a flat point list
local function chamferRect(x, y, w, h, c)
    return {
        x + c, y, x + w - c, y, x + w, y + c, x + w, y + h - c,
        x + w - c, y + h, x + c, y + h, x, y + h - c, x, y + c,
    }
end

local function textLen(s) return #util.splitToChars(s) end

-- a DOS-like file name for the "loaded file" tag: LIVRO_01.DAT, or built from the title
local function terminalFileName(book)
    local n = tonumber(book.series_index)
    if n then return string.format("LIVRO_%02d.DAT", math.floor(n)) end
    local name = book.title:upper():gsub("[^%w]+", "_")
    name = name:gsub("^_+", ""):gsub("_+$", "")
    name = name:sub(1, 16)
    if name == "" then name = "LIVRO" end
    return name .. ".DAT"
end

-- "SPRAWL / LIVRO 1" for a series book, the author otherwise
local function terminalDirectory(book)
    if book.series then
        local s = book.series:upper()
        local n = tonumber(book.series_index)
        if n then
            return string.format("%s / LIVRO %s", s, n == math.floor(n) and string.format("%d", n) or tostring(n))
        end
        return s
    end
    return book.author ~= "" and book.author:upper() or "RAIZ"
end

local function drawTerminal(canvas, book, cover, theme)
    theme = theme or THEMES.classic
    rgb_mode = canvas:getType() == Blitbuffer.TYPE_BBRGB32
    local W, H = canvas:getWidth(), canvas:getHeight()
    local kx, ky = W / 1236, H / 1648
    local k = math.min(kx, ky)
    local function X(v) return v * kx end
    local function Y(v) return v * ky end
    local T = TERMINAL_TEXT
    local mx = math.floor(X(70))

    -- integer-safe rectangle
    local function rect(x, y, w, h, color)
        local ix, iy = math.floor(x), math.floor(y)
        local iw, ih = math.max(1, math.ceil(w)), math.max(1, math.ceil(h))
        paintRect(canvas, ix, iy, iw, ih, color)
    end
    local function rule(y, thickness, color)
        rect(mx, y, W - 2 * mx, math.max(2, thickness), color)
    end

    paintRect(canvas, 0, 0, W, H, theme.ink)

    -- header: solid bar with the system name, and the date in a block at the right edge
    local hb = math.floor(Y(92))
    paintRect(canvas, 0, 0, W, hb, theme.accent)
    local date = book.date .. " " .. book.weekday
    local dsize = 38 * k
    local padx = X(28)
    local chip_x = math.floor(W - textLen(date) * MONO_ADVANCE * dsize - 2 * padx)
    paintRect(canvas, chip_x, 0, W - chip_x, hb, theme.tag)
    drawText(canvas, date, MONO, dsize, theme.tag_text, chip_x + padx, hb / 2, "l", "m")
    drawText(canvas, T.header, MONO, 34 * k, theme.on_accent, X(36), hb / 2, "l", "m", chip_x - X(36) - X(20))
    rect(0, hb + 8 * k, W, 3 * k, theme.dim)

    -- cover frame: double outline with cut corners, centered in the screen
    local pad = math.floor(26 * k + 0.5)
    local cut = pad
    local cs = math.max(2, math.floor(2 * k + 0.5)) -- size of one dither dot
    local box_w, box_h = 720 * k, 780 * k
    local small, cw, ch
    if cover then
        local fit = math.min(box_w / cover:getWidth(), box_h / cover:getHeight())
        local cells_w = math.max(1, math.floor(cover:getWidth() * fit / cs))
        local cells_h = math.max(1, math.floor(cover:getHeight() * fit / cs))
        small = cover:scale(cells_w, cells_h)
        cw, ch = cells_w * cs, cells_h * cs
    else
        cw, ch = math.floor(520 * k), math.floor(700 * k)
    end
    local fw, fh = cw + 2 * pad, ch + 2 * pad
    local fx, fy = math.floor((W - fw) / 2), math.floor(Y(640) - fh / 2)
    local function ring(d, color)
        fillPoly(canvas, chamferRect(fx + d, fy + d, fw - 2 * d, fh - 2 * d, math.max(0, cut - 0.586 * d)), color)
    end
    ring(0, theme.accent)
    ring(5 * k, theme.ink)
    ring(11 * k, theme.paper)
    ring(14 * k, theme.ink)

    drawText(canvas, string.format(T.loaded, terminalFileName(book)), MONO, 34 * k, theme.accent,
        fx, fy - 34 * k, "l", "m", W - fx - mx)

    local cx0, cy0 = fx + pad, fy + pad
    if small then
        -- high-contrast ordered dither: one dot per pixel of the downscaled cover
        for j = 0, small:getHeight() - 1 do
            local row = small:getPixelP(0, j)
            for i = 0, small:getWidth() - 1 do
                local v = (lumaOf(row[i]) - 128) * 1.35 + 128
                local t = (BAYER4[(j % 4) * 4 + (i % 4) + 1] + 0.5) / 16 * 255
                if v > t then paintRect(canvas, cx0 + i * cs, cy0 + j * cs, cs, cs, theme.paper) end
            end
        end
        small:free()
        -- CRT scanlines over the cover
        local pitch, thick = math.max(3, math.floor(4 * k + 0.5)), math.max(1, math.floor(k + 0.5))
        for yy = pitch - 1, ch - 1, pitch do
            paintRect(canvas, cx0, cy0 + yy, cw, math.min(thick, ch - yy), theme.ink)
        end
    else
        drawText(canvas, "[ " .. T.no_cover .. " ]", MONO, 44 * k, theme.dim, cx0 + cw / 2, cy0 + ch / 2, "m", "m", cw)
    end

    -- progress: a bar of solid blocks, [█████░░░░░] 66%
    local py = Y(1125)
    local psize = 38 * k
    local lsz = drawText(canvas, T.progress, MONO, psize, theme.paper, mx, py, "l", "m")
    local psz = drawText(canvas, book.pct .. "%", MONO, psize, theme.accent, W - mx, py, "r", "m")
    local bx0 = mx + lsz.w + 18 * k
    local bx1 = W - mx - psz.w - 18 * k
    local bsz = drawText(canvas, "[", MONO, psize, theme.paper, bx0, py, "l", "m")
    drawText(canvas, "]", MONO, psize, theme.paper, bx1, py, "r", "m")
    local ix0, ix1 = bx0 + bsz.w + 6 * k, bx1 - bsz.w - 6 * k
    local blocks = 20
    local pitch = (ix1 - ix0) / blocks
    local gap = math.max(2, math.floor(pitch * 0.2))
    local bh = math.floor(46 * k)
    local filled = math.floor(book.pct / 100 * blocks + 0.5)
    local dot = math.max(2, math.floor(3 * k))
    for i = 0, blocks - 1 do
        local bxl = math.floor(ix0 + i * pitch)
        local bw = math.max(1, math.floor(ix0 + (i + 1) * pitch) - bxl - gap)
        local byt = math.floor(py - bh / 2)
        if i < filled then
            paintRect(canvas, bxl, byt, bw, bh, theme.accent)
        else -- empty block: a checkerboard, like the light-shade character
            for yy = 0, bh - 1, dot do
                for xx = 0, bw - 1, dot do
                    if (xx / dot + yy / dot) % 2 == 0 then
                        paintRect(canvas, bxl + xx, byt + yy, math.min(dot, bw - xx), math.min(dot, bh - yy), theme.dim)
                    end
                end
            end
        end
    end

    -- status lines: "> LABEL .... value"
    rule(Y(1170), 3 * k, theme.dim)
    local rows = {
        { T.title, book.title:upper() },
        { T.position, "P. " .. book.page },
        { T.time, book.time_left },
        { T.directory, terminalDirectory(book) },
    }
    local ssize = 38 * k
    local char_w = MONO_ADVANCE * ssize
    for i, row in ipairs(rows) do
        local y = Y(1215) + (i - 1) * Y(60)
        local label = drawText(canvas, "> " .. row[1], MONO, ssize, theme.paper, mx, y, "l", "m")
        local room = W - 2 * mx - label.w - 5 * char_w
        local value = drawText(canvas, row[2], MONO, ssize, theme.accent, W - mx, y, "r", "m", math.max(room, 4 * char_w))
        local dots = math.floor((W - 2 * mx - label.w - value.w) / char_w) - 2
        if dots >= 2 then
            drawText(canvas, ("."):rep(dots), MONO, ssize, theme.dim, mx + label.w + char_w, y, "l", "m")
        end
    end

    -- footer: divider and Pip-Boy style command buttons, ending with a block cursor
    rule(Y(1480), 4 * k, theme.accent)
    local fs = 36 * k
    local fyc = Y(1560)
    local bs = math.floor(46 * k)
    local top = math.floor(fyc - bs / 2)
    local x = mx
    rect(x, top, bs, bs, theme.accent) -- [▶] selected: filled
    fillPoly(canvas, { x + bs * 0.34, top + bs * 0.22, x + bs * 0.34, top + bs * 0.78, x + bs * 0.80, top + bs * 0.5 },
        theme.on_accent)
    x = x + bs + 14 * k
    local rsz = drawText(canvas, T.resume, MONO, fs, theme.paper, x, fyc, "l", "m")
    x = x + rsz.w + 40 * k
    local t = math.max(2, math.floor(3 * k)) -- [■] outlined
    rect(x, top, bs, bs, theme.paper)
    rect(x + t, top + t, bs - 2 * t, bs - 2 * t, theme.ink)
    rect(x + bs * 0.3, top + bs * 0.3, bs * 0.4, bs * 0.4, theme.paper)
    x = x + bs + 14 * k
    local cursor_w = math.ceil(MONO_ADVANCE * fs)
    local author = book.author ~= "" and book.author:upper() or "DESCONHECIDO"
    local asz = drawText(canvas, author, MONO, fs, theme.paper, x, fyc, "l", "m", math.max(W - mx - x - cursor_w - 16 * k, 4 * cursor_w))
    rect(x + asz.w + 8 * k, fyc - fs * 0.55, cursor_w, fs * 1.1, theme.accent) -- █
end

--------------------------------------------------------------------------------
-- Elden Ring style (Grace / Boss HUD): sober, ceremonial, thin double borders
--------------------------------------------------------------------------------

local SERIF = "noto/NotoSerif-Bold.ttf"

local ELDEN_TEXT = {
    header = "GRACE RESTORED // TERRAS INTERMÉDIAS",
    progress = "PROGRESSO",
    page = "PÁGINA",
    time = "TEMPO RESTANTE",
    series = "SÉRIE / LIVRO",
    author = "AUTOR",
    standalone = "VOLUME ÚNICO",
    footer = "SIT BY GRACE • KEEP READING",
    no_cover = "SEM CAPA",
}

local function diamond(bb, x, y, r, color)
    fillPoly(bb, { x, y - r, x + r, y, x, y + r, x - r, y }, color)
end

-- size of a text without drawing it
local function measureText(text, font_name, px)
    local tw = TextWidget:new { text = text, face = face(font_name, px) }
    local size = tw:getSize()
    tw:free()
    return size
end

local function drawEldenRing(canvas, book, cover, theme)
    theme = theme or THEMES.classic
    rgb_mode = canvas:getType() == Blitbuffer.TYPE_BBRGB32
    local W, H = canvas:getWidth(), canvas:getHeight()
    local kx, ky = W / 1236, H / 1648
    local k = math.min(kx, ky)
    local function X(v) return v * kx end
    local function Y(v) return v * ky end
    local T = ELDEN_TEXT
    local mx = math.floor(X(90))
    local cxm = W / 2

    local function rect(x, y, w, h, color)
        paintRect(canvas, math.floor(x), math.floor(y), math.max(1, math.ceil(w)), math.max(1, math.ceil(h)), color)
    end
    local function hline(y, x0, x1, thick, color)
        if x1 > x0 then rect(x0, y, x1 - x0, math.max(1, thick), color) end
    end
    -- a diamond with a dark rim, so it reads on top of lines
    local function jewel(x, y, r, color)
        diamond(canvas, x, y, r + 3 * k, theme.ink)
        diamond(canvas, x, y, r, color)
    end

    paintRect(canvas, 0, 0, W, H, theme.ink)

    -- screen border: a bright thin line, a dim one just inside it, diamonds on the corners
    local function insetFrame(d, thick, color)
        local t = math.max(1, math.floor(thick))
        rect(d, d, W - 2 * d, t, color)
        rect(d, H - d - t, W - 2 * d, t, color)
        rect(d, d, t, H - 2 * d, color)
        rect(W - d - t, d, t, H - 2 * d, color)
    end
    local b1 = math.floor(22 * k)
    insetFrame(b1, math.max(2, 2 * k), theme.paper)
    insetFrame(b1 + math.floor(8 * k), k, theme.dim)
    for _, c in ipairs({ { b1, b1 }, { W - b1, b1 }, { b1, H - b1 }, { W - b1, H - b1 } }) do
        jewel(c[1], c[2], 8 * k, theme.paper)
    end

    -- header: ceremonial line, the title, a double rule with a diamond in the middle
    local hy = Y(86)
    local hsz = drawText(canvas, T.header, SERIF, 30 * k, theme.accent, cxm, hy, "m", "m", W - 2 * mx - 100 * k)
    local gap = 20 * k
    local thin = math.max(1, math.floor(k))
    hline(hy, mx + 14 * k, cxm - hsz.w / 2 - gap, thin, theme.accent)
    hline(hy, cxm + hsz.w / 2 + gap, W - mx - 14 * k, thin, theme.accent)
    diamond(canvas, mx, hy, 7 * k, theme.accent)
    diamond(canvas, W - mx, hy, 7 * k, theme.accent)

    local title = book.title:upper()
    local tsize = math.max(34, math.min(66, 1000 / (math.max(textLen(title), 1) * 0.7))) * k
    drawText(canvas, title, SERIF, tsize, theme.paper, cxm, Y(160), "m", "m", W - 2 * mx)

    local ry = Y(224)
    hline(ry, mx, W - mx, thin, theme.paper)
    hline(ry + 7 * k, mx, W - mx, thin, theme.dim)
    jewel(cxm, ry + 3 * k, 12 * k, theme.paper)
    diamond(canvas, cxm, ry + 3 * k, 8 * k, theme.ink)
    diamond(canvas, cxm, ry + 3 * k, 4 * k, theme.accent)

    -- the cover, in a thin double frame with cut corners
    local pad = math.floor(30 * k + 0.5)
    local cut = math.floor(pad * 0.7)
    local box_w, box_h = 620 * k, 760 * k
    local scaled, cw, ch
    if cover then
        local fit = math.min(box_w / cover:getWidth(), box_h / cover:getHeight())
        cw = math.max(1, math.floor(cover:getWidth() * fit))
        ch = math.max(1, math.floor(cover:getHeight() * fit))
        scaled = cover:scale(cw, ch)
    else
        cw, ch = math.floor(500 * k), math.floor(700 * k)
    end
    local fw, fh = cw + 2 * pad, ch + 2 * pad
    local fx = math.floor((W - fw) / 2)
    local fy = math.max(math.floor(Y(262)), math.floor(Y(700) - fh / 2))
    local function ring(d, color)
        fillPoly(canvas, chamferRect(fx + d, fy + d, fw - 2 * d, fh - 2 * d, math.max(0, cut - 0.586 * d)), color)
    end
    ring(0, theme.paper)
    ring(math.max(2, 2.5 * k), theme.ink)
    ring(9 * k, theme.accent)
    ring(9 * k + math.max(1, 1.5 * k), theme.ink)

    if scaled then
        canvas:blitFrom(scaled, fx + pad, fy + pad, 0, 0, cw, ch)
        scaled:free()
    else
        local r = math.min(cw, ch) * 0.3
        diamond(canvas, fx + fw / 2, fy + fh / 2, r, theme.dim)
        diamond(canvas, fx + fw / 2, fy + fh / 2, r - 3 * k, theme.ink)
        drawText(canvas, T.no_cover, SERIF, 34 * k, theme.dim, fx + fw / 2, fy + fh / 2, "m", "m", cw)
    end
    jewel(fx + fw / 2, fy, 11 * k, theme.paper)
    jewel(fx + fw / 2, fy + fh, 11 * k, theme.paper)
    jewel(fx, fy + fh / 2, 8 * k, theme.accent)
    jewel(fx + fw, fy + fh / 2, 8 * k, theme.accent)

    -- boss / HP bar: a long thin double-bordered bar, solid fill, a tick every 10%
    local ly = Y(1190)
    drawText(canvas, T.progress, SERIF, 28 * k, theme.paper, mx, ly, "l", "m")
    local pct_text = book.pct .. "%"
    local psize = 32 * k
    local msz = measureText(pct_text, SERIF, psize)
    local tpad = 12 * k
    local tag_w, tag_h = msz.w + 2 * tpad, msz.h + 4 * k
    rect(W - mx - tag_w, ly - tag_h / 2, tag_w, tag_h, theme.accent)
    drawText(canvas, pct_text, SERIF, psize, theme.on_accent, W - mx - tag_w / 2, ly, "m", "m")

    local bx, by, bw, bh = mx, math.floor(Y(1226)), W - 2 * mx, math.floor(30 * k)
    local t = math.max(2, math.floor(2 * k))
    local g = math.max(2, math.floor(3 * k))
    rect(bx, by, bw, bh, theme.paper)
    rect(bx + t, by + t, bw - 2 * t, bh - 2 * t, theme.ink)
    local ix, iy = bx + t + g, by + t + g
    local iw, ih = bw - 2 * (t + g), bh - 2 * (t + g)
    local fill_w = math.floor(iw * book.pct / 100)
    if fill_w > 0 then rect(ix, iy, fill_w, ih, theme.accent) end
    local tick = math.max(1, math.floor(k))
    for i = 1, 9 do
        local tx = ix + math.floor(iw * i / 10)
        rect(tx, iy, tick, ih, (tx - ix) < fill_w and theme.ink or theme.dim)
    end
    diamond(canvas, bx - 2 * k, by + bh / 2, 6 * k, theme.paper)
    diamond(canvas, bx + bw + 2 * k, by + bh / 2, 6 * k, theme.paper)

    -- status: label on the left, value on the right, thin rules in between
    local series_text = book.series and terminalDirectory(book) or T.standalone
    local author = book.author ~= "" and book.author:upper() or "DESCONHECIDO"
    local rows = {
        { T.page, "P. " .. book.page .. " / " .. book.total },
        { T.time, book.time_left },
        { T.series, series_text },
        { T.author, author },
    }
    local r0, pitch = Y(1296), Y(56)
    for i, row in ipairs(rows) do
        local top = r0 + (i - 1) * pitch
        hline(top, mx, W - mx, thin, theme.dim)
        local y = top + pitch / 2
        local lsz = drawText(canvas, row[1], SERIF, 26 * k, theme.dim, mx + 8 * k, y, "l", "m")
        drawText(canvas, row[2], SERIF, 32 * k, theme.paper, W - mx - 8 * k, y, "r", "m",
            math.max(W - 2 * mx - lsz.w - 60 * k, 100 * k))
    end
    hline(r0 + #rows * pitch, mx, W - mx, thin, theme.paper)

    -- footer: reading status on the left, series (or author) on the right
    local fy_c = Y(1582)
    local fs = 26 * k
    diamond(canvas, mx + 8 * k, fy_c, 6 * k, theme.accent)
    local fsz = drawText(canvas, T.footer, SERIF, fs, theme.accent, mx + 26 * k, fy_c, "l", "m", (W - 2 * mx) * 0.62)
    local tail = book.series and book.series:upper() or author
    drawText(canvas, tail, SERIF, fs, theme.dim, W - mx - 8 * k, fy_c, "r", "m",
        math.max(W - 2 * mx - fsz.w - 70 * k, 80 * k))
end

--------------------------------------------------------------------------------
-- Metaphor: ReFantazio style (fantasy UI): slanted bands, serif + italic sans
--------------------------------------------------------------------------------

local METAPHOR_TEXT = {
    progress = "PROGRESSO",
    page = "PÁGINA",
    time = "TEMPO RESTANTE",
    series = "SÉRIE",
    author = "AUTOR",
    ticker = "KEEP READING",
    no_cover = "SEM CAPA",
}

-- a parallelogram leaning right: the bottom-left corner is (x, y + h), the top edge is shifted by s
local function slantPoly(x, y, w, h, s)
    return { x + s, y, x + w + s, y, x + w, y + h, x, y + h }
end

local function drawMetaphor(canvas, book, cover, theme)
    theme = theme or THEMES.classic
    rgb_mode = canvas:getType() == Blitbuffer.TYPE_BBRGB32
    local W, H = canvas:getWidth(), canvas:getHeight()
    local kx, ky = W / 1236, H / 1648
    local k = math.min(kx, ky)
    local function X(v) return v * kx end
    local function Y(v) return v * ky end
    local T = METAPHOR_TEXT
    local SANS = FONT.sans_bi
    local author = book.author ~= "" and book.author:upper() or "DESCONHECIDO"

    paintRect(canvas, 0, 0, W, H, theme.ink)

    -- nested diamonds behind the cover, like a heraldic crest
    local ccx, ccy = X(600), Y(690)
    local r = 600 * k
    diamond(canvas, ccx, ccy, r, theme.accent)
    diamond(canvas, ccx, ccy, r - 16 * k, theme.ink)
    diamond(canvas, ccx, ccy, r - 70 * k, theme.paper)
    diamond(canvas, ccx, ccy, r - 74 * k, theme.ink)

    -- the cover, tilted, on a paper card with a hard accent shadow
    do
        local pad = math.floor(18 * k)
        local g = math.floor(6 * k)
        local line = math.max(2, math.floor(2 * k))
        local box_w, box_h = 540 * k, 640 * k
        local cw, ch, scaled
        if cover then
            local fit = math.min(box_w / cover:getWidth(), box_h / cover:getHeight())
            cw = math.max(1, math.floor(cover:getWidth() * fit))
            ch = math.max(1, math.floor(cover:getHeight() * fit))
            scaled = cover:scale(cw, ch)
        else
            cw, ch = math.floor(460 * k), math.floor(600 * k)
        end
        local card_w, card_h = cw + 2 * pad, ch + 2 * pad
        local card = newBB(card_w, card_h, theme.paper)
        paintRect(card, pad - g, pad - g, cw + 2 * g, ch + 2 * g, theme.ink)
        paintRect(card, pad - g + line, pad - g + line, cw + 2 * g - 2 * line, ch + 2 * g - 2 * line, theme.paper)
        if scaled then
            card:blitFrom(scaled, pad, pad, 0, 0, cw, ch)
            scaled:free()
        else
            paintRect(card, pad, pad, cw, ch, theme.ink)
            drawText(card, T.no_cover, SERIF, 40 * k, theme.paper, pad + cw / 2, pad + ch / 2, "m", "m", cw)
        end
        local full = newBB(card_w, card_h, MASK_ON)
        local deg = 4
        rotBlit(canvas, nil, full, ccx + 22 * k, ccy + 26 * k, deg, theme.accent) -- shadow
        rotBlit(canvas, card, nil, ccx, ccy, deg)
        card:free()
        full:free()
    end

    -- title strip, top left: serif on paper, with an accent underline
    fillPoly(canvas, { 0, Y(40), X(900), Y(16), X(880), Y(150), 0, Y(176) }, theme.paper)
    fillPoly(canvas, { 0, Y(190), X(862), Y(165), X(852), Y(184), 0, Y(209) }, theme.accent)
    local title = book.title:upper()
    local tsize = math.max(36, math.min(78, 800 / (math.max(textLen(title), 1) * 0.74))) * k
    drawText(canvas, title, SERIF, tsize, theme.ink, X(40), Y(104), "l", "m", X(810))
    drawText(canvas, author, SANS, 30 * k, theme.paper, X(44), Y(246), "l", "m", X(840))

    -- date block, top right
    fillPoly(canvas, { X(925), 0, W, 0, W, Y(272), X(952), Y(244) }, theme.accent)
    local dsize = (#book.date <= 4 and 98 or 78) * k
    drawText(canvas, book.date, SANS, dsize, theme.on_accent, W - X(28), Y(78), "r", "m")
    fillPoly(canvas, { X(985), Y(142), W - X(24), Y(134), W - X(24), Y(190), X(978), Y(198) }, theme.tag)
    drawText(canvas, book.weekday, SANS, 44 * k, theme.tag_text, (X(985) + W - X(24)) / 2, Y(166), "m", "m")
    drawText(canvas, book.time_of_day, SERIF, 28 * k, theme.on_accent, W - X(28), Y(228), "r", "m", X(250))

    -- progress: a slanted bar with a slanted fill and quarter marks
    local bx, by = X(70), Y(1180)
    local bh, sl = math.floor(52 * k), 26 * k
    local bw = W - 2 * X(70) - sl
    drawText(canvas, T.progress, SANS, 32 * k, theme.paper, X(70), Y(1124), "l", "m")
    drawText(canvas, book.pct .. "%", SERIF, 66 * k, theme.accent, W - X(70), Y(1118), "r", "m")
    fillPoly(canvas, slantPoly(bx, by, bw, bh, sl), theme.paper)
    local b = math.max(3, math.floor(5 * k))
    local sl2 = sl * (bh - 2 * b) / bh
    local ix, iw = bx + sl * b / bh + b, bw - 2 * b
    local iy, ih = by + b, bh - 2 * b
    fillPoly(canvas, slantPoly(ix, iy, iw, ih, sl2), theme.ink)
    local fw = iw * book.pct / 100
    if fw >= 1 then fillPoly(canvas, slantPoly(ix, iy, fw, ih, sl2), theme.accent) end
    for i = 1, 3 do
        local tx = ix + iw * i / 4
        thickLine(canvas, tx, iy + ih, tx + sl2, iy, math.max(2, 2 * k), (tx - ix) < fw and theme.ink or theme.dim)
    end

    -- status strips: alternating paper / accent, each shifted a little to the right
    local rows = {
        { T.page, "P. " .. book.page },
        { T.time, book.time_left },
        book.series and { T.series, terminalDirectory(book) } or { T.author, author },
    }
    local rh, rp, r0 = Y(74), Y(90), Y(1268)
    local rsl = 18 * k
    for i, row in ipairs(rows) do
        local x, xr, y = X(56) + (i - 1) * X(26), W - X(56), r0 + (i - 1) * rp
        local on_paper = i % 2 == 1
        local bg = on_paper and theme.paper or theme.accent
        local fg = on_paper and theme.ink or theme.on_accent
        fillPoly(canvas, slantPoly(x, y, xr - x - rsl, rh, rsl), bg)
        local lsz = drawText(canvas, row[1], SANS, 28 * k, fg, x + rsl + 22 * k, y + rh / 2, "l", "m")
        drawText(canvas, row[2], SERIF, 36 * k, fg, xr - rsl / 2 - 22 * k, y + rh / 2, "r", "m",
            math.max(xr - x - lsz.w - 100 * k, 120 * k))
    end

    -- ticker band along the bottom
    fillPoly(canvas, { 0, Y(1586), W, Y(1568), W, H, 0, H }, theme.accent)
    local parts = {}
    if book.series and book.series ~= "" then table.insert(parts, book.series:upper()) end
    table.insert(parts, T.ticker)
    local ticker = "•  " .. table.concat(parts, "  •  ") .. "  "
    drawText(canvas, ticker:rep(3), SANS, 28 * k, theme.on_accent, X(28), Y(1620), "l", "m", W - X(56))
end

--------------------------------------------------------------------------------
-- Hades style (Boon / Olympus): symmetric frames, Greek key borders, God Gauge
--------------------------------------------------------------------------------

local HADES_TEXT = {
    kicker = "BÊNÇÃO CONCEDIDA",
    gauge = "MEDIDOR DIVINO",
    page = "PÁGINA",
    time = "TEMPO RESTANTE",
    series = "SÉRIE",
    author = "AUTOR",
    footer = "PELOS DEUSES DO OLIMPO • CONTINUE LENDO",
    no_cover = "SEM CAPA",
}

-- one Greek key (meander) tile, 6 x 6 cells; the bottom row joins the tiles together
local MEANDER = { "111110", "100010", "101010", "101110", "100000", "111111" }

-- a strip of Greek key, as many whole tiles as fit in w, centered; t is the integer cell size
local function meander(bb, x, y, w, t, color)
    local tile = 6 * t
    local n = math.max(1, math.floor(w / tile))
    local x0 = math.floor(x + (w - n * tile) / 2)
    local y0 = math.floor(y)
    for i = 0, n - 1 do
        for r = 1, 6 do
            local row = MEANDER[r]
            local c = 1
            while c <= 6 do
                if row:sub(c, c) == "1" then
                    local e = c
                    while e < 6 and row:sub(e + 1, e + 1) == "1" do e = e + 1 end
                    paintRect(bb, x0 + i * tile + (c - 1) * t, y0 + (r - 1) * t, (e - c + 1) * t, t, color)
                    c = e + 1
                else
                    c = c + 1
                end
            end
        end
    end
end

local function drawHades(canvas, book, cover, theme)
    theme = theme or THEMES.classic
    rgb_mode = canvas:getType() == Blitbuffer.TYPE_BBRGB32
    local W, H = canvas:getWidth(), canvas:getHeight()
    local kx, ky = W / 1236, H / 1648
    local k = math.min(kx, ky)
    local function X(v) return v * kx end
    local function Y(v) return v * ky end
    local T = HADES_TEXT
    local mx = math.floor(X(100))
    local cxm = W / 2
    local thin = math.max(1, math.floor(k))
    local author = book.author ~= "" and book.author:upper() or "DESCONHECIDO"

    local function rect(x, y, w, h, color)
        paintRect(canvas, math.floor(x), math.floor(y), math.max(1, math.ceil(w)), math.max(1, math.ceil(h)), color)
    end
    local function hline(y, x0, x1, thick, color)
        if x1 > x0 then rect(x0, y, x1 - x0, math.max(1, thick), color) end
    end
    local function jewel(x, y, r, color)
        diamond(canvas, x, y, r + 3 * k, theme.ink)
        diamond(canvas, x, y, r, color)
    end

    paintRect(canvas, 0, 0, W, H, theme.ink)

    -- screen border: a chamfered double frame, a jewel on each cut corner
    local b, cut_b = math.floor(18 * k), math.floor(46 * k)
    local function border(d, color)
        fillPoly(canvas, chamferRect(b + d, b + d, W - 2 * (b + d), H - 2 * (b + d), math.max(0, cut_b - 0.586 * d)), color)
    end
    border(0, theme.paper)
    border(math.max(2, 2.5 * k), theme.ink)
    border(9 * k, theme.accent)
    border(9 * k + math.max(1, 2 * k), theme.ink)
    for _, c in ipairs({ { b, b }, { W - b, b }, { b, H - b }, { W - b, H - b } }) do
        local dx, dy = c[1] < cxm and 1 or -1, c[2] < H / 2 and 1 or -1
        jewel(c[1] + dx * cut_b / 2, c[2] + dy * cut_b / 2, 7 * k, theme.accent)
    end

    -- header: Greek key, kicker between diamonds, the title, a rule with a jewel
    local t = math.max(2, math.floor(4 * k))
    meander(canvas, mx, Y(66), W - 2 * mx, t, theme.accent)
    local ky_ = Y(150)
    local ksz = drawText(canvas, T.kicker, SERIF, 26 * k, theme.accent, cxm, ky_, "m", "m", W - 2 * mx - 100 * k)
    local gap = 20 * k
    hline(ky_, mx + 14 * k, cxm - ksz.w / 2 - gap, thin, theme.accent)
    hline(ky_, cxm + ksz.w / 2 + gap, W - mx - 14 * k, thin, theme.accent)
    diamond(canvas, mx, ky_, 7 * k, theme.accent)
    diamond(canvas, W - mx, ky_, 7 * k, theme.accent)

    local title = book.title:upper()
    local tsize = math.max(34, math.min(60, 880 / (math.max(textLen(title), 1) * 0.7))) * k
    drawText(canvas, title, SERIF, tsize, theme.paper, cxm, Y(214), "m", "m", W - 2 * mx)
    local ry = Y(272)
    hline(ry, mx, W - mx, thin, theme.paper)
    hline(ry + 6 * k, mx, W - mx, thin, theme.dim)
    jewel(cxm, ry + 3 * k, 11 * k, theme.paper)
    diamond(canvas, cxm, ry + 3 * k, 6 * k, theme.accent)

    -- the relic frame: chamfered double outline, jewels on the cuts, a date plaque on the lower edge
    local pad = math.floor(34 * k + 0.5)
    local cut = math.floor(pad * 1.1)
    local box_w, box_h = 540 * k, 680 * k
    local scaled, cw, ch
    if cover then
        local fit = math.min(box_w / cover:getWidth(), box_h / cover:getHeight())
        cw = math.max(1, math.floor(cover:getWidth() * fit))
        ch = math.max(1, math.floor(cover:getHeight() * fit))
        scaled = cover:scale(cw, ch)
    else
        cw, ch = math.floor(460 * k), math.floor(620 * k)
    end
    local fw, fh = cw + 2 * pad, ch + 2 * pad
    local fx = math.floor((W - fw) / 2)
    local fy = math.max(math.floor(Y(300)), math.floor(Y(690) - fh / 2))
    local function ring(d, color)
        fillPoly(canvas, chamferRect(fx + d, fy + d, fw - 2 * d, fh - 2 * d, math.max(0, cut - 0.586 * d)), color)
    end
    ring(0, theme.paper)
    ring(3 * k, theme.ink)
    ring(9 * k, theme.accent)
    ring(12 * k, theme.ink)
    if scaled then
        canvas:blitFrom(scaled, fx + pad, fy + pad, 0, 0, cw, ch)
        scaled:free()
    else
        drawText(canvas, T.no_cover, SERIF, 36 * k, theme.dim, fx + fw / 2, fy + fh / 2, "m", "m", cw)
    end
    jewel(fx + fw / 2, fy, 14 * k, theme.accent)
    for _, c in ipairs({ { fx, fy, 1, 1 }, { fx + fw, fy, -1, 1 }, { fx, fy + fh, 1, -1 }, { fx + fw, fy + fh, -1, -1 } }) do
        jewel(c[1] + c[3] * cut / 2, c[2] + c[4] * cut / 2, 6 * k, theme.accent)
    end
    local plaque = book.date .. "  " .. book.weekday
    local psize = 26 * k
    local psz = measureText(plaque, SERIF, psize)
    local pw, ph = psz.w + 44 * k, psz.h + 8 * k
    local pcx, pcy = fx + fw / 2, fy + fh
    rect(pcx - pw / 2 - 3 * k, pcy - ph / 2 - 3 * k, pw + 6 * k, ph + 6 * k, theme.paper)
    rect(pcx - pw / 2, pcy - ph / 2, pw, ph, theme.tag)
    drawText(canvas, plaque, SERIF, psize, theme.tag_text, pcx, pcy, "m", "m")

    -- God Gauge: pointed double-bordered bar, segments, quarter marks
    local ly = Y(1136)
    drawText(canvas, T.gauge, SERIF, 26 * k, theme.dim, mx, ly, "l", "m")
    drawText(canvas, book.pct .. "%", SERIF, 40 * k, theme.accent, W - mx, ly, "r", "m")
    local gx, gy, gw, gh = mx, math.floor(Y(1178)), W - 2 * mx, math.floor(44 * k)
    local function hex(x, y, w, h)
        return { x + h / 2, y, x + w - h / 2, y, x + w, y + h / 2, x + w - h / 2, y + h, x + h / 2, y + h, x, y + h / 2 }
    end
    fillPoly(canvas, hex(gx, gy, gw, gh), theme.paper)
    local d1 = math.max(2, math.floor(3 * k))
    fillPoly(canvas, hex(gx + 1.414 * d1, gy + d1, gw - 2.828 * d1, gh - 2 * d1), theme.ink)
    diamond(canvas, gx + gh * 0.3, gy + gh / 2, gh * 0.12, theme.paper)
    diamond(canvas, gx + gw - gh * 0.3, gy + gh / 2, gh * 0.12, theme.paper)
    local sx0, sx1 = gx + gh / 2, gx + gw - gh / 2
    local segs = 20
    local pitch = (sx1 - sx0) / segs
    local sgap = math.max(2, math.floor(pitch * 0.2))
    local sy, sh = gy + math.floor(9 * k), gh - 2 * math.floor(9 * k)
    local filled = math.floor(book.pct / 100 * segs + 0.5)
    for i = 0, segs - 1 do
        local x = math.floor(sx0 + i * pitch)
        local w = math.max(1, math.floor(sx0 + (i + 1) * pitch) - x - sgap)
        if i < filled then
            rect(x, sy, w, sh, theme.accent)
        else
            rect(x, sy, w, sh, theme.dim)
            if w > 2 * thin and sh > 2 * thin then rect(x + thin, sy + thin, w - 2 * thin, sh - 2 * thin, theme.ink) end
        end
    end
    for q = 0, 4 do
        local tx = sx0 + (sx1 - sx0) * q / 4
        rect(tx - thin / 2, gy + gh + 5 * k, thin, 12 * k, theme.paper)
        if q == 2 then diamond(canvas, tx, gy + gh + 25 * k, 5 * k, theme.accent) end
    end

    -- status in three columns split by thin rules with jewels
    local cy0, cy1 = Y(1306), Y(1428)
    hline(cy0, mx, W - mx, thin, theme.paper)
    hline(cy1, mx, W - mx, thin, theme.paper)
    local colw = (W - 2 * mx) / 3
    local cols = {
        { T.page, "P. " .. book.page },
        { T.time, book.time_left },
        book.series and { T.series, terminalDirectory(book) } or { T.author, author },
    }
    for i, col_ in ipairs(cols) do
        local cx_ = mx + (i - 0.5) * colw
        drawText(canvas, col_[1], SERIF, 22 * k, theme.dim, cx_, cy0 + (cy1 - cy0) * 0.30, "m", "m", colw - 30 * k)
        drawText(canvas, col_[2], SERIF, 30 * k, theme.paper, cx_, cy0 + (cy1 - cy0) * 0.66, "m", "m", colw - 30 * k)
        if i < 3 then
            local dx = mx + i * colw
            rect(dx, cy0 + 16 * k, thin, cy1 - cy0 - 32 * k, theme.dim)
            jewel(dx, (cy0 + cy1) / 2, 6 * k, theme.accent)
        end
    end

    -- footer: Greek key, the author, a discreet line
    meander(canvas, mx, Y(1468), W - 2 * mx, t, theme.accent)
    drawText(canvas, author, SERIF, 32 * k, theme.paper, cxm, Y(1545), "m", "m", W - 2 * mx)
    drawText(canvas, T.footer, SERIF, 22 * k, theme.dim, cxm, Y(1590), "m", "m", W - 2 * mx)
end

--------------------------------------------------------------------------------
-- Assassin's Creed style (Animus / Sync): thin precise lines, memory-fragment frame
--------------------------------------------------------------------------------

local ASSASSIN_TEXT = {
    header = "DNA SEQUENCE // MEMORY SYNCHRONIZATION",
    sync = "SYNCHRONIZATION:",
    page = "PÁGINA",
    time = "TEMPO RESTANTE",
    series = "SÉRIE / LIVRO",
    author = "AUTOR",
    standalone = "VOLUME ÚNICO",
    footer = "NOTHING IS TRUE, EVERYTHING IS PERMITTED • KEEP READING",
    no_cover = "SEM FRAGMENTO",
}

local function drawAssassin(canvas, book, cover, theme)
    theme = theme or THEMES.classic
    rgb_mode = canvas:getType() == Blitbuffer.TYPE_BBRGB32
    local W, H = canvas:getWidth(), canvas:getHeight()
    local kx, ky = W / 1236, H / 1648
    local k = math.min(kx, ky)
    local function X(v) return v * kx end
    local function Y(v) return v * ky end
    local T = ASSASSIN_TEXT
    local SANS = FONT.sans_bi
    local mx = math.floor(X(90))
    local cxm = W / 2
    local thin = math.max(1, math.floor(k))
    local line2 = math.max(2, math.floor(2 * k))
    local author = book.author ~= "" and book.author:upper() or "DESCONHECIDO"

    local function rect(x, y, w, h, color)
        paintRect(canvas, math.floor(x), math.floor(y), math.max(1, math.ceil(w)), math.max(1, math.ceil(h)), color)
    end
    local function hline(y, x0, x1, thick, color)
        if x1 > x0 then rect(x0, y, x1 - x0, math.max(1, thick), color) end
    end
    local function jewel(x, y, r, color)
        diamond(canvas, x, y, r + 3 * k, theme.ink)
        diamond(canvas, x, y, r, color)
    end

    -- one vertical DNA double helix: two strands of small diamonds crossing each other, with
    -- base-pair rungs between them (short near the crossings, long at the widest points).
    -- The strand in front is brighter than the one behind, to suggest depth. Kept dim on purpose.
    local function dnaHelix(cx, y0, y1, amp, period, phase0)
        local two_pi = 2 * math.pi
        local seg = period / 36
        local node = period / 18
        local back, front = theme.ray, theme.tex_dark
        local y = y0
        while y <= y1 do
            local half = math.abs(math.sin((y - y0) / period * two_pi + phase0)) * amp
            if half > 3 * k then rect(cx - half, y, 2 * half, thin, back) end
            y = y + node
        end
        local px_a, px_b, py
        y = y0
        while y <= y1 + seg do
            local ph = (y - y0) / period * two_pi + phase0
            local xa, xb = cx + amp * math.sin(ph), cx - amp * math.sin(ph)
            if py then
                local mid = math.cos(ph - seg / period * math.pi)
                thickLine(canvas, px_a, py, xa, y, math.max(1.4, 1.6 * k), mid > 0 and front or back)
                thickLine(canvas, px_b, py, xb, y, math.max(1.4, 1.6 * k), mid > 0 and back or front)
            end
            px_a, px_b, py = xa, xb, y
            y = y + seg
        end
        y = y0
        while y <= y1 do
            local ph = (y - y0) / period * two_pi + phase0
            local sn, cs = math.sin(ph), math.cos(ph)
            local ra, rb = (cs > 0 and 4.2 or 2.6) * k, (cs > 0 and 2.6 or 4.2) * k
            diamond(canvas, cx + amp * sn, y, ra, cs > 0 and front or back)
            diamond(canvas, cx - amp * sn, y, rb, cs > 0 and back or front)
            y = y + node
        end
    end

    paintRect(canvas, 0, 0, W, H, theme.ink)

    -- Animus grid: faint scan lines with small crosses where they meet
    do
        local gx_step, gy_step = X(103), Y(103)
        for i = 1, 11 do rect(i * gx_step, 0, thin, H, theme.ray) end
        for j = 1, 15 do hline(j * gy_step, 0, W, thin, theme.ray) end
        local d = math.max(2, math.floor(3 * k))
        for i = 1, 11 do
            for j = 1, 15 do
                rect(i * gx_step - d, j * gy_step, 2 * d + thin, thin, theme.tex_dark)
                rect(i * gx_step, j * gy_step - d, thin, 2 * d + thin, theme.tex_dark)
            end
        end
    end

    -- DNA ribbons in the side margins, behind the cover frame and the text
    dnaHelix(X(165), Y(290), Y(1105), 40 * k, 200 * k, 0)
    dnaHelix(W - X(165), Y(290), Y(1105), 40 * k, 200 * k, math.pi / 2)

    -- ruler ticks along both margins, like a memory read-out
    do
        local len = 14 * k
        local step = Y(27.5)
        local i, y = 0, Y(300)
        while y <= Y(1100) do
            local major = i % 4 == 0
            local l = major and len * 2 or len
            local color = major and theme.accent or theme.dim
            rect(X(34), y, l, thin, color)
            rect(W - X(34) - l, y, l, thin, color)
            i, y = i + 1, y + step
        end
    end

    -- header: blade marker, memory identifier, double line with diamond ends
    local hy = Y(86)
    hline(Y(46), mx, W - mx, thin, theme.dim)
    local bxm = mx + 10 * k
    fillPoly(canvas, { bxm, hy - 22 * k, bxm + 9 * k, hy, bxm, hy + 22 * k, bxm - 9 * k, hy }, theme.accent)
    diamond(canvas, bxm, hy, 3.5 * k, theme.ink)
    drawText(canvas, T.header, SANS, 28 * k, theme.accent, mx + 36 * k, hy, "l", "m", W - 2 * mx - 36 * k - 90 * k)
    for i = 0, 2 do
        diamond(canvas, W - mx - i * 22 * k, hy, (i == 0 and 6 or 4) * k, i == 0 and theme.accent or theme.dim)
    end
    local ly = Y(118)
    hline(ly, mx, W - mx, thin, theme.paper)
    diamond(canvas, mx, ly, 5 * k, theme.paper)
    diamond(canvas, W - mx, ly, 5 * k, theme.paper)

    local title = book.title:upper()
    local tsize = math.max(34, math.min(62, 900 / (math.max(textLen(title), 1) * 0.7))) * k
    drawText(canvas, title, SERIF, tsize, theme.paper, cxm, Y(182), "m", "m", W - 2 * mx)
    local ry = Y(240)
    hline(ry, mx, W - mx, thin, theme.dim)
    hline(ry + 6 * k, mx + 60 * k, W - mx - 60 * k, thin, theme.dim)
    jewel(cxm, ry + thin / 2, 8 * k, theme.accent)

    -- the memory fragment: thin double frame with cut corners, alignment brackets and tick marks
    local pad = math.floor(26 * k + 0.5)
    local cut = math.floor(pad * 0.85)
    local box_w, box_h = 560 * k, 700 * k
    local scaled, cw, ch
    if cover then
        local fit = math.min(box_w / cover:getWidth(), box_h / cover:getHeight())
        cw = math.max(1, math.floor(cover:getWidth() * fit))
        ch = math.max(1, math.floor(cover:getHeight() * fit))
        scaled = cover:scale(cw, ch)
    else
        cw, ch = math.floor(480 * k), math.floor(640 * k)
    end
    local fw, fh = cw + 2 * pad, ch + 2 * pad
    local fx = math.floor((W - fw) / 2)
    local fy = math.max(math.floor(Y(290)), math.floor(Y(715) - fh / 2))
    local function ring(d, color)
        fillPoly(canvas, chamferRect(fx + d, fy + d, fw - 2 * d, fh - 2 * d, math.max(0, cut - 0.586 * d)), color)
    end
    ring(0, theme.paper)
    ring(math.max(2, 2 * k), theme.ink)
    ring(8 * k, theme.dim)
    ring(8 * k + math.max(1, 1.5 * k), theme.ink)
    local ix, iy = fx + pad, fy + pad
    if scaled then
        canvas:blitFrom(scaled, ix, iy, 0, 0, cw, ch)
        scaled:free()
    else
        -- an empty fragment: a crosshair through a diamond
        hline(iy + ch / 2, ix, ix + cw, thin, theme.dim)
        rect(ix + cw / 2, iy, thin, ch, theme.dim)
        local r = math.min(cw, ch) * 0.28
        diamond(canvas, ix + cw / 2, iy + ch / 2, r, theme.dim)
        diamond(canvas, ix + cw / 2, iy + ch / 2, r - 3 * k, theme.ink)
        drawText(canvas, T.no_cover, SANS, 28 * k, theme.dim, ix + cw / 2, iy + ch / 2, "m", "m", cw)
    end

    local g, L = 16 * k, 48 * k
    for _, c in ipairs({
        { fx - g, fy - g, 1, 1 }, { fx + fw + g, fy - g, -1, 1 },
        { fx - g, fy + fh + g, 1, -1 }, { fx + fw + g, fy + fh + g, -1, -1 },
    }) do
        rect(c[3] == 1 and c[1] or c[1] - L, c[4] == 1 and c[2] or c[2] - line2, L, line2, theme.accent)
        rect(c[3] == 1 and c[1] or c[1] - line2, c[4] == 1 and c[2] or c[2] - L, line2, L, theme.accent)
    end
    local mxm, mym = fx + fw / 2, fy + fh / 2
    rect(mxm, fy - g - 16 * k, thin, 12 * k, theme.accent)
    rect(mxm, fy + fh + g + 4 * k, thin, 12 * k, theme.accent)
    rect(fx - g - 16 * k, mym, 12 * k, thin, theme.accent)
    rect(fx + fw + g + 4 * k, mym, 12 * k, thin, theme.accent)
    diamond(canvas, mxm, fy - g - 20 * k, 4 * k, theme.accent)
    diamond(canvas, mxm, fy + fh + g + 20 * k, 4 * k, theme.accent)

    -- date tab set into the top edge of the frame
    local label = book.date .. "  " .. book.weekday
    local dsize = 22 * k
    local dsz = measureText(label, SANS, dsize)
    local tw, th = dsz.w + 30 * k, dsz.h + 6 * k
    local tx, tcy = fx + fw - 44 * k - tw, fy
    rect(tx - 2 * k, tcy - th / 2 - 2 * k, tw + 4 * k, th + 4 * k, theme.paper)
    rect(tx, tcy - th / 2, tw, th, theme.tag)
    drawText(canvas, label, SANS, dsize, theme.tag_text, tx + tw / 2, tcy, "m", "m")

    -- synchronization: label, the percentage in a cut-corner block, a thin precise bar with divisions
    local sy = Y(1168)
    local lsz = drawText(canvas, T.sync, SANS, 28 * k, theme.paper, mx, sy, "l", "m")
    local psize = 54 * k
    local pct_text = book.pct .. "%"
    local psz = measureText(pct_text, SERIF, psize)
    local pw, ph = psz.w + 32 * k, psz.h + 6 * k
    local px = mx + lsz.w + 18 * k
    fillPoly(canvas, chamferRect(px, sy - ph / 2, pw, ph, 8 * k), theme.accent)
    drawText(canvas, pct_text, SERIF, psize, theme.on_accent, px + pw / 2, sy, "m", "m")

    local bx, by, bw, bh = mx, math.floor(Y(1226)), W - 2 * mx, math.floor(26 * k)
    local t = line2
    local gap = math.max(2, math.floor(2.5 * k))
    rect(bx, by, bw, bh, theme.paper)
    rect(bx + t, by + t, bw - 2 * t, bh - 2 * t, theme.ink)
    local sx, sy_in = bx + t + gap, by + t + gap
    local sw, sh = bw - 2 * (t + gap), bh - 2 * (t + gap)
    local fill_w = math.floor(sw * book.pct / 100)
    if fill_w > 0 then rect(sx, sy_in, fill_w, sh, theme.accent) end
    for i = 1, 9 do
        local dx = sx + math.floor(sw * i / 10)
        rect(dx, sy_in, thin, sh, (dx - sx) < fill_w and theme.ink or theme.dim)
    end
    for i = 0, 10 do
        local dx = sx + math.floor(sw * i / 10)
        local major = i % 5 == 0
        rect(dx, by + bh + 4 * k, thin, (major and 14 or 8) * k, major and theme.paper or theme.dim)
    end
    local tipx = sx + fill_w
    fillPoly(canvas, { tipx - 6 * k, by - 14 * k, tipx + 6 * k, by - 14 * k, tipx, by - 4 * k }, theme.accent)

    -- reading lines: marker, label, value, thin rules
    local series_text = book.series and terminalDirectory(book) or T.standalone
    local rows = {
        { T.page, "P. " .. book.page .. " / " .. book.total },
        { T.time, book.time_left },
        { T.series, series_text },
        { T.author, author },
    }
    local r0, pitch = Y(1330), Y(54)
    for i, row in ipairs(rows) do
        local top = r0 + (i - 1) * pitch
        hline(top, mx, W - mx, thin, theme.dim)
        local y = top + pitch / 2
        diamond(canvas, mx + 8 * k, y, 5 * k, theme.accent)
        local rsz = drawText(canvas, row[1], SANS, 24 * k, theme.dim, mx + 28 * k, y, "l", "m")
        drawText(canvas, row[2], SERIF, 30 * k, theme.paper, W - mx, y, "r", "m",
            math.max(W - 2 * mx - rsz.w - 80 * k, 120 * k))
    end
    hline(r0 + #rows * pitch, mx, W - mx, thin, theme.paper)

    -- footer: the franchise motto, centered between two diamonds
    local fyc = Y(1590)
    local fs = 24 * k
    diamond(canvas, mx + 8 * k, fyc, 5 * k, theme.accent)
    diamond(canvas, W - mx - 8 * k, fyc, 5 * k, theme.accent)
    drawText(canvas, T.footer, SANS, fs, theme.dim, cxm, fyc, "m", "m", W - 2 * mx - 60 * k)
end

-- the original entry point: draws the style given (default: the Persona menu)
local function drawPhantom(canvas, book, cover, theme, style)
    if style == "terminal" then return drawTerminal(canvas, book, cover, theme) end
    if style == "eldenring" then return drawEldenRing(canvas, book, cover, theme) end
    if style == "metaphor" then return drawMetaphor(canvas, book, cover, theme) end
    if style == "hades" then return drawHades(canvas, book, cover, theme) end
    if style == "assassin" then return drawAssassin(canvas, book, cover, theme) end
    return drawPersona(canvas, book, cover, theme)
end

--------------------------------------------------------------------------------
-- Widget and screensaver hook
--------------------------------------------------------------------------------

local PhantomMenu = Widget:extend {
    ui = nil,
    state = nil,
}

-- the layout to draw with
local function pickStyle()
    local style = G_reader_settings:readSetting(STYLE_SETTING)
    return STYLES[style] and style or "persona"
end

-- the theme to draw with; colour themes need a colour screen, so anything else gets the classic look
local function pickTheme()
    local colour_screen = Screen.isColorEnabled and Screen:isColorEnabled()
    local theme = THEMES[G_reader_settings:readSetting(THEME_SETTING) or "classic"] or THEMES.classic
    if not colour_screen then return THEMES.classic, false end
    return theme, theme ~= THEMES.classic
end

function PhantomMenu:init()
    local size = Screen:getSize()
    self.dimen = Geom:new { x = 0, y = 0, w = size.w, h = size.h }
    local theme, use_colour = pickTheme()
    rgb_mode = use_colour
    self.canvas = newBB(size.w, size.h)
    local cover = getCover(self.ui)
    local ok, err = pcall(drawPhantom, self.canvas, getBookData(self.ui, self.state), cover, theme, pickStyle())
    if cover then cover:free() end
    if not ok then
        logger.warn("Phantom menu: failed to draw", err)
        self.failed = true
    end
end

function PhantomMenu:getSize() return self.dimen end

function PhantomMenu:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    bb:blitFrom(self.canvas, x, y, 0, 0, self.dimen.w, self.dimen.h)
    -- night mode inverts the whole screen: pre-invert, like ImageWidget does,
    -- so the sleep screen looks the same with night mode on or off
    if Screen.night_mode then
        bb:invertRect(x, y, self.dimen.w, self.dimen.h)
    end
end

function PhantomMenu:free()
    if self.canvas then
        self.canvas:free()
        self.canvas = nil
    end
end

local orig_screensaver_show = Screensaver.show

Screensaver.show = function(self)
    if self.screensaver_type ~= SCREENSAVER_TYPE then return orig_screensaver_show(self) end

    local ui = self.ui or ReaderUI.instance
    if not (ui and ui.document) then
        logger.dbg("Phantom menu: no book open, using the default sleep screen")
        return orig_screensaver_show(self)
    end

    if self.screensaver_widget then
        UIManager:close(self.screensaver_widget)
        self.screensaver_widget = nil
    end

    Device.screen_saver_mode = true
    local rotation_mode = Screen:getRotationMode()
    Device.orig_rotation_mode = rotation_mode
    if bit.band(rotation_mode, 1) == 1 then
        Screen:setRotationMode(Screen.DEVICE_ROTATED_UPRIGHT)
    else
        Device.orig_rotation_mode = nil
    end

    local widget = PhantomMenu:new { ui = ui, state = ui.view and ui.view.state }
    if widget.failed then
        widget:free()
        return orig_screensaver_show(self)
    end

    self.screensaver_widget = ScreenSaverWidget:new {
        widget = widget,
        background = Blitbuffer.COLOR_BLACK,
        covers_fullscreen = true,
    }
    self.screensaver_widget.modal = true
    self.screensaver_widget.dithered = true
    UIManager:show(self.screensaver_widget, "full")
end

--------------------------------------------------------------------------------
-- Sleep screen menu entry
--------------------------------------------------------------------------------

local function themeMenu()
    local items = {}
    for __, id in ipairs(THEME_ORDER) do
        table.insert(items, {
            text = _(THEMES[id].name),
            checked_func = function() return (G_reader_settings:readSetting(THEME_SETTING) or "classic") == id end,
            callback = function() G_reader_settings:saveSetting(THEME_SETTING, id) end,
            radio = true,
        })
    end
    return items
end

local function styleMenu()
    local items = {}
    for __, id in ipairs(STYLE_ORDER) do
        table.insert(items, {
            text = _(STYLES[id].name),
            checked_func = function() return pickStyle() == id end,
            callback = function() G_reader_settings:saveSetting(STYLE_SETTING, id) end,
            radio = true,
        })
    end
    return items
end

local orig_dofile = dofile

_G.dofile = function(filepath)
    local result = orig_dofile(filepath)
    if not (filepath and filepath:match("screensaver_menu%.lua$")) then return result end

    local wallpaper_submenu = result and result[1] and result[1].sub_item_table
    if not wallpaper_submenu then return result end

    table.insert(wallpaper_submenu, math.min(8, #wallpaper_submenu + 1), {
        text = _("Show phantom menu on sleep screen"),
        checked_func = function() return G_reader_settings:readSetting("screensaver_type") == SCREENSAVER_TYPE end,
        callback = function() G_reader_settings:saveSetting("screensaver_type", SCREENSAVER_TYPE) end,
        radio = true,
    })
    table.insert(wallpaper_submenu, math.min(9, #wallpaper_submenu + 1), {
        text = _("Phantom menu theme"),
        help_text = _("Colour themes need a colour e-ink screen with colour enabled; other screens always use the classic black and white look."),
        sub_item_table = themeMenu(),
    })
    table.insert(wallpaper_submenu, math.min(10, #wallpaper_submenu + 1), {
        text = _("Phantom menu style"),
        help_text = _("Persona: the original slanted menu. Terminal: a Fallout / Pip-Boy style read-out. Elden Ring: a sober Grace / boss-HUD page. Metaphor: slanted fantasy UI. Hades: a Boon-screen frame with Greek key borders. Assassin's Creed: an Animus read-out with DNA helix background and a synchronization bar."),
        sub_item_table = styleMenu(),
    })
    return result
end

-- exposed for testing outside KOReader
return {
    draw = drawPhantom, themes = THEMES, theme_order = THEME_ORDER,
    styles = STYLES, style_order = STYLE_ORDER,
}
