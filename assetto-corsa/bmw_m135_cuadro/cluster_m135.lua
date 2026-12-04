--[[
  Cuadro de instrumentos digital para el BMW M135 xDrive 2025 (exmods_bmw_m135_25).
  Pantalla con script de Custom Shaders Patch que sustituye a la del coche (malla Object053).

  Qué enseña:
  • Izquierda: velocidad grande con barra inclinada de segmentos.
  • Derecha: revoluciones con zona roja, marcha (D/M/N/R) y luz de cambio que parpadea.
  • Centro: la canción que suena (portada, título, artista y progreso). Lee la música de Windows
    (Spotify, navegador, etc.) y la de la app «Música» del Android Auto. Sin música: ordenador
    de a bordo (consumo, autonomía, velocidad media, distancia).
  • Abajo: hora, temperatura exterior, gasolina con autonomía, temperatura del aceite y kilómetros.
  • Arriba: intermitentes, luces, ABS y control de tracción actuando.
  • Al arrancar, barrido de agujas como en el coche de verdad.

  Para cambiar cosas, toca solo el bloque AJUSTES de aquí abajo y vuelve a cargar el coche
  (o en el juego: app «Lua Debug» › recargar scripts del coche).
]]

------------------------------------------------------------------------------- AJUSTES
local AJUSTES = {
  velocidadMax   = 280,      -- km/h del final de la barra de velocidad
  millas         = false,    -- true para mph
  marchaAuto     = true,     -- true: «D3»; false: «M3» (modo manual de BMW)
  barridoInicio  = true,     -- barrido de agujas al cargar
  tema           = 'sport',  -- 'sport' (azul/rojo M), 'comfort' (blanco/azul), 'eco' (verde)
  musica         = true,     -- tarjeta de música en el centro
  brillo         = 1.0,      -- 0.5 … 1.5
}

------------------------------------------------------------------------------- colores
local TEMAS = {
  sport   = { acento = rgbm(0.11, 0.53, 1, 1),  acento2 = rgbm(1, 0.18, 0.2, 1), barra = rgbm(0.85, 0.9, 1, 1) },
  comfort = { acento = rgbm(0.55, 0.75, 1, 1),  acento2 = rgbm(0.25, 0.45, 1, 1), barra = rgbm(0.95, 0.95, 0.97, 1) },
  eco     = { acento = rgbm(0.2, 0.85, 0.75, 1), acento2 = rgbm(0.1, 0.6, 1, 1),  barra = rgbm(0.75, 1, 0.92, 1) },
}
local T = TEMAS[AJUSTES.tema] or TEMAS.sport
local B = AJUSTES.brillo
local function c(r, g, b, a) return rgbm(r * B, g * B, b * B, a or 1) end
local BLANCO, GRIS, GRIS2, OSCURO = c(1, 1, 1), c(0.62, 0.65, 0.72), c(0.36, 0.38, 0.44), rgbm(0.02, 0.022, 0.03, 1)
local ROJO, NARANJA, VERDE, AZUL = c(1, 0.16, 0.18), c(1, 0.55, 0.1), c(0.2, 0.95, 0.4), c(0.2, 0.55, 1)
local M_AZUL_C, M_AZUL_O, M_ROJO = rgbm(0.0, 0.62, 0.9, 1), rgbm(0.05, 0.16, 0.45, 1), rgbm(0.86, 0.1, 0.12, 1)

local W, H = 1600, 800

------------------------------------------------------------------------------- utilidades
local function lerp(a, b, k) return a + (b - a) * k end
local function clamp(x, a, b) return math.max(a, math.min(b, x)) end
local function alpha(col, a) return rgbm(col.r, col.g, col.b, col.mult * a) end
local function mix(a, b, k) return rgbm(lerp(a.r, b.r, k), lerp(a.g, b.g, k), lerp(a.b, b.b, k), lerp(a.mult, b.mult, k)) end

local fonts = {
  bold = 'Segoe UI;Weight=Bold',
  black = 'Segoe UI;Weight=Black',
  semi = 'Segoe UI;Weight=SemiBold',
  normal = 'Segoe UI',
}
local function text(s, size, x1, y1, x2, y2, col, font, ha)
  ui.pushDWriteFont(fonts[font or 'normal'])
  ui.dwriteDrawTextClipped(s, size, vec2(x1, y1), vec2(x2, y2), ha or ui.Alignment.Center, ui.Alignment.Center, false, col or BLANCO)
  ui.popDWriteFont()
end

-- las barras y los paneles van inclinados, como en el cuadro de BMW
local SKEW = 0.22
local function slantRect(x1, y1, x2, y2, col)
  local d = (y2 - y1) * SKEW
  ui.drawQuadFilled(vec2(x1 + d, y1), vec2(x2 + d, y1), vec2(x2, y2), vec2(x1, y2), col)
end

------------------------------------------------------------------------------- piezas del coche viejas fuera
-- (las barras animadas de revoluciones y velocidad del modelo original, que quedarían encima)
pcall(function () ac.findMeshes('{ Box001, Box002, Object084 }'):setVisible(false) end)

------------------------------------------------------------------------------- estado
local s = {
  t = 0, speed = 0, rpm = 0, sweep = AJUSTES.barridoInicio and 0 or 2,
  flash = 0, blink = 0,
  -- ordenador de a bordo
  tripKm = 0, tripFuel = 0, lastFuel = nil, instL100 = 0, tripTime = 0,
  -- música
  musicCheck = 0, music = nil, musicFrom = '', musicTitle = '', musicArtist = '', musicPos = -1, musicDur = -1, musicPlaying = false,
}

local function readMusic()
  local m = ac.currentlyPlaying()
  local ok = m and (m.title or '') ~= '' and (m.isPlaying or m.playbackStatus == 4 or m.playbackStatus == 5)
  -- app «Música» del Android Auto (su título es «Canción · Artista»)
  local web = ac.load('.musica.np')
  if (not ok or not m.isPlaying) and type(web) == 'string' and web ~= '' then
    local paused = web:sub(1, #'⏸ ') == '⏸ '
    if paused then web = web:sub(#'⏸ ' + 1) end
    local t, a = web:match('^(.-) · (.+)$')
    s.music, s.musicFrom = nil, 'Música'
    s.musicTitle, s.musicArtist = t or web, a or ''
    s.musicPos, s.musicDur, s.musicPlaying = -1, -1, not paused
    return
  end
  if ok then
    s.music, s.musicFrom = m, m.sourceID or ''
    s.musicTitle, s.musicArtist = m.title, m.artist ~= '' and m.artist or m.album
    s.musicPos, s.musicDur, s.musicPlaying = m.trackPosition, m.trackDuration, m.isPlaying
  else
    s.music, s.musicTitle, s.musicPlaying = nil, '', false
  end
end

------------------------------------------------------------------------------- dibujo
local function background()
  ui.drawRectFilled(vec2(0, 0), vec2(W, H), OSCURO)
  -- luz suave del acento detrás de cada lado
  ui.drawCircleFilled(vec2(330, 380), 380, alpha(T.acento, 0.05), 48)
  ui.drawCircleFilled(vec2(W - 330, 380), 380, alpha(T.acento2, 0.04 + 0.08 * s.flash), 48)
  -- rayas M en la esquina inferior derecha
  if AJUSTES.tema == 'sport' then
    local x, y = W - 250, H - 26
    for i, col in ipairs({ M_AZUL_C, M_AZUL_O, M_ROJO }) do
      slantRect(x + (i - 1) * 26, y - 6, x + (i - 1) * 26 + 18, y + 6, alpha(col, 0.9))
    end
  end
  -- líneas finas de separación
  ui.drawLine(vec2(560, 120), vec2(560, 650), alpha(GRIS2, 0.25), 1.5)
  ui.drawLine(vec2(W - 560, 120), vec2(W - 560, 650), alpha(GRIS2, 0.25), 1.5)
end

-- barra de segmentos inclinada (de abajo arriba), para velocidad y revoluciones
local function segBar(x, yTop, yBot, wSeg, n, k, colFn, mirror)
  local h = (yBot - yTop) / n
  for i = 0, n - 1 do
    local y2 = yBot - i * h
    local y1 = y2 - h + 5
    local on = (i + 0.5) / n <= k
    local col = colFn(i / (n - 1), on)
    local d = (n - i) * 2.2 * (mirror and -1 or 1)          -- curva: los de abajo se separan
    if mirror then slantRect(x - wSeg + d, y1, x + d, y2, col) else slantRect(x + d, y1, x + wSeg + d, y2, col) end
  end
end

local function speedSide(speed)
  local shown = AJUSTES.millas and speed * 0.621371 or speed
  local max = AJUSTES.millas and AJUSTES.velocidadMax * 0.621371 or AJUSTES.velocidadMax
  local k = clamp(shown / max, 0, 1)
  segBar(70, 120, 650, 34, 32, k, function (p, on)
    if not on then return alpha(GRIS2, 0.22) end
    return mix(alpha(T.barra, 0.75), T.acento, p)
  end)
  text(string.format('%d', math.floor(shown + 0.5)), 190, 150, 220, 540, 450, BLANCO, 'bold')
  text(AJUSTES.millas and 'mph' or 'km/h', 36, 150, 430, 540, 480, GRIS, 'semi')
  -- marcas de la escala
  for v = 0, max, max > 200 and 50 or 40 do
    local y = 650 - (v / max) * 530
    text(tostring(v), 20, 150, y - 14, 200, y + 14, alpha(GRIS, 0.7), 'semi', ui.Alignment.Start)
  end
end

local function gearText()
  local g = car.gear
  if g < 0 then return 'R' end
  if g == 0 then return 'N' end
  return (AJUSTES.marchaAuto and 'D' or 'M') .. g
end

local function rpmSide(rpm)
  local lim = (car.rpmLimiter and car.rpmLimiter > 1000) and car.rpmLimiter or 7000
  local maxR = math.ceil(lim / 1000) * 1000
  local k = clamp(rpm / maxR, 0, 1)
  local red = (lim - 700) / maxR
  segBar(W - 70, 120, 650, 34, 32, k, function (p, on)
    local isRed = p >= red
    if not on then return isRed and alpha(ROJO, 0.28) or alpha(GRIS2, 0.22) end
    if isRed then return ROJO end
    if p > red - 0.12 then return NARANJA end
    return mix(alpha(T.barra, 0.75), T.acento2, p * 0.6)
  end, true)
  for v = 0, maxR / 1000 do
    local y = 650 - (v * 1000 / maxR) * 530
    text(tostring(v), 20, W - 200, y - 14, W - 150, y + 14, alpha(v * 1000 >= lim - 700 and ROJO or GRIS, 0.8), 'semi', ui.Alignment.End)
  end
  -- marcha en un recuadro
  local gx, gy = W - 345, 300
  local gcol = car.gear < 0 and ROJO or (s.flash > 0.5 and ROJO or BLANCO)
  ui.drawRect(vec2(gx - 105, gy - 95), vec2(gx + 105, gy + 95), alpha(s.flash > 0.5 and ROJO or T.acento, 0.85), 18, nil, 4)
  text(gearText(), car.gear > 0 and 120 or 140, gx - 105, gy - 95, gx + 105, gy + 95, gcol, 'black')
  text(string.format('%.1f', rpm / 1000), 40, gx - 110, gy + 110, gx + 110, gy + 160, GRIS, 'semi')
  text('x1000 rpm', 22, gx - 110, gy + 150, gx + 110, gy + 185, GRIS2, 'normal')
end

local function musicCard()
  local x1, y1, x2, y2 = 600, 150, W - 600, 600
  ui.drawRectFilled(vec2(x1, y1), vec2(x2, y2), rgbm(1, 1, 1, 0.035), 28)
  local cx = (x1 + x2) / 2
  local cover = s.music and s.music.hasCover
  if cover then
    ui.drawImageRounded(s.music, vec2(cx - 110, y1 + 30), vec2(cx + 110, y1 + 250), rgbm.colors.white, vec2(0, 0), vec2(1, 1), 22)
  else
    ui.drawRectFilled(vec2(cx - 110, y1 + 30), vec2(cx + 110, y1 + 250), alpha(T.acento, 0.18), 22)
    -- nota musical
    ui.drawCircleFilled(vec2(cx - 20, y1 + 185), 26, alpha(T.acento, 0.9), 24)
    ui.drawRectFilled(vec2(cx + 1, y1 + 85), vec2(cx + 9, y1 + 185), alpha(T.acento, 0.9))
    ui.drawQuadFilled(vec2(cx + 1, y1 + 85), vec2(cx + 50, y1 + 100), vec2(cx + 50, y1 + 125), vec2(cx + 1, y1 + 110), alpha(T.acento, 0.9))
  end
  text(s.musicTitle, 38, x1 + 20, y1 + 268, x2 - 20, y1 + 320, BLANCO, 'bold')
  text(s.musicArtist, 28, x1 + 20, y1 + 318, x2 - 20, y1 + 360, GRIS, 'normal')
  -- progreso
  if s.musicDur and s.musicDur > 0 and s.musicPos and s.musicPos >= 0 then
    local k = clamp(s.musicPos / s.musicDur, 0, 1)
    ui.drawRectFilled(vec2(x1 + 40, y1 + 385), vec2(x2 - 40, y1 + 391), alpha(GRIS2, 0.4), 3)
    ui.drawRectFilled(vec2(x1 + 40, y1 + 385), vec2(lerp(x1 + 40, x2 - 40, k), y1 + 391), T.acento, 3)
    local f = function (t) return string.format('%d:%02d', math.floor(t / 60), t % 60) end
    text(f(s.musicPos), 20, x1 + 40, y1 + 398, x1 + 140, y1 + 425, GRIS2, 'normal', ui.Alignment.Start)
    text(f(s.musicDur), 20, x2 - 140, y1 + 398, x2 - 40, y1 + 425, GRIS2, 'normal', ui.Alignment.End)
  else
    text(s.musicPlaying and '♪  Sonando' or '❚❚  En pausa', 22, x1, y1 + 380, x2, y1 + 420, alpha(T.acento, 0.9), 'semi')
  end
end

local function tripCard()
  local x1, y1, x2, y2 = 600, 150, W - 600, 600
  ui.drawRectFilled(vec2(x1, y1), vec2(x2, y2), rgbm(1, 1, 1, 0.035), 28)
  text('ORDENADOR DE A BORDO', 22, x1, y1 + 20, x2, y1 + 60, alpha(T.acento, 0.95), 'bold')
  local avg = s.tripKm > 0.2 and (s.tripFuel / s.tripKm * 100) or 0
  local range = avg > 0.5 and car.fuel / avg * 100 or 0
  local rows = {
    { 'Consumo ahora', s.speed > 5 and string.format('%.1f l/100', s.instL100) or '—' },
    { 'Consumo medio', avg > 0 and string.format('%.1f l/100', avg) or '—' },
    { 'Autonomía', range > 0 and string.format('%d km', math.floor(range)) or '—' },
    { 'Velocidad media', s.tripTime > 10 and string.format('%d km/h', math.floor(s.tripKm / (s.tripTime / 3600))) or '—' },
    { 'Recorrido', string.format('%.1f km', s.tripKm) },
  }
  for i, r in ipairs(rows) do
    local y = y1 + 80 + (i - 1) * 70
    text(r[1], 26, x1 + 40, y, x2 - 40, y + 60, GRIS, 'normal', ui.Alignment.Start)
    text(r[2], 34, x1 + 40, y, x2 - 40, y + 60, BLANCO, 'bold', ui.Alignment.End)
    if i < #rows then ui.drawLine(vec2(x1 + 40, y + 65), vec2(x2 - 40, y + 65), alpha(GRIS2, 0.2), 1) end
  end
end

local function arrow(x, y, dir, on)
  local col = on and VERDE or alpha(GRIS2, 0.25)
  ui.drawTriangleFilled(vec2(x + dir * 40, y), vec2(x, y - 24), vec2(x, y + 24), col)
  ui.drawRectFilled(vec2(math.min(x, x - dir * 26), y - 10), vec2(math.max(x, x - dir * 26), y + 10), col)
end

local function topBar()
  local blinkOn = s.blink % 0.8 < 0.45
  arrow(560, 60, -1, (car.turningLeftLights or car.hazardLights) and blinkOn)
  arrow(W - 560, 60, 1, (car.turningRightLights or car.hazardLights) and blinkOn)
  -- testigos
  local x = W / 2 - 150
  local function lamp(label, on, col)
    if on then
      ui.drawRectFilled(vec2(x, 38), vec2(x + 90, 82), alpha(col, 0.22), 10)
      text(label, 22, x, 38, x + 90, 82, col, 'bold')
    end
    x = x + 100
  end
  lamp('LUCES', car.headlightsActive and car.lowBeams, VERDE)
  lamp('LARGAS', car.headlightsActive and not car.lowBeams, AZUL)
  lamp('ABS', car.absInAction == true, NARANJA)
  lamp('DSC', car.tractionControlInAction == true, NARANJA)
  -- barra de luz de cambio
  if s.flash > 0 then ui.drawRectFilled(vec2(560, 0), vec2(W - 560, 10), alpha(ROJO, s.flash), 0) end
end

local function bottomBar()
  local y1, y2 = 680, 760
  -- hora y temperatura
  local tm = os.date('*t')
  text(string.format('%02d:%02d', tm.hour, tm.min), 40, 600, y1, 760, y2, BLANCO, 'semi', ui.Alignment.Start)
  local okAmb, amb = pcall(function () return ac.getSim().ambientTemperature end)
  if not okAmb or type(amb) ~= 'number' then amb = nil end
  if amb then text(string.format('%d °C', math.floor(amb + 0.5)), 30, 740, y1, 860, y2, GRIS, 'normal', ui.Alignment.Start) end
  -- gasolina
  local fk = car.maxFuel > 0 and clamp(car.fuel / car.maxFuel, 0, 1) or 0
  local fx1, fx2 = 880, 1060
  ui.drawRectFilled(vec2(fx1, y1 + 34), vec2(fx2, y1 + 46), alpha(GRIS2, 0.35), 6)
  ui.drawRectFilled(vec2(fx1, y1 + 34), vec2(lerp(fx1, fx2, fk), y1 + 46), fk < 0.12 and NARANJA or T.barra, 6)
  local avg = s.tripKm > 0.2 and (s.tripFuel / s.tripKm * 100) or 0
  local range = avg > 0.5 and car.fuel / avg * 100 or 0
  text(range > 0 and string.format('%d km', math.floor(range)) or string.format('%d l', math.floor(car.fuel)), 24, fx1, y1 - 4, fx2, y1 + 32, fk < 0.12 and NARANJA or GRIS, 'semi')
  -- aceite y cuentakilómetros
  if car.oilTemperature and car.oilTemperature > 0 then
    text(string.format('Aceite %d°', math.floor(car.oilTemperature)), 24, 600, y2 - 4, 900, y2 + 30, GRIS2, 'normal', ui.Alignment.Start)
  end
  text(string.format('%d km', math.floor(car.distanceDrivenTotalKm or 0)), 26, 840, y1, W - 600, y2, GRIS, 'normal', ui.Alignment.End)
end

------------------------------------------------------------------------------- bucle
function script.update(dt)
  s.t = s.t + dt
  s.blink = s.blink + dt
  -- barrido de inicio: sube hasta el final y vuelve, luego valores reales
  local realSpeed, realRpm = car.speedKmh, car.rpm
  if s.sweep < 2 then
    s.sweep = s.sweep + dt * 1.2
    local k = s.sweep < 1 and math.sin(s.sweep * math.pi / 2) or math.cos((s.sweep - 1) * math.pi / 2)
    realSpeed = k * AJUSTES.velocidadMax
    realRpm = k * ((car.rpmLimiter and car.rpmLimiter > 1000) and car.rpmLimiter or 7000)
  end
  s.speed = lerp(s.speed, realSpeed, clamp(dt * 12, 0, 1))
  s.rpm = lerp(s.rpm, realRpm, clamp(dt * 18, 0, 1))
  -- luz de cambio
  local lim = (car.rpmLimiter and car.rpmLimiter > 1000) and car.rpmLimiter or 7000
  local shift = s.sweep >= 2 and car.rpm > lim * 0.93 and car.gear > 0
  s.flash = shift and ((s.t * 8) % 1 < 0.5 and 1 or 0.35) or math.max(0, s.flash - dt * 4)
  -- ordenador de a bordo
  local km = car.speedKmh / 3600 * dt
  s.tripKm = s.tripKm + km
  if car.speedKmh > 1 then s.tripTime = s.tripTime + dt end
  if s.lastFuel then
    local used = s.lastFuel - car.fuel
    if used > 0 and used < 0.05 then
      s.tripFuel = s.tripFuel + used
      if km > 0 then s.instL100 = lerp(s.instL100, used / km * 100, clamp(dt * 2, 0, 1)) end
    end
  end
  s.lastFuel = car.fuel
  -- música (cada medio segundo)
  if AJUSTES.musica and s.t > s.musicCheck then
    s.musicCheck = s.t + 0.5
    pcall(readMusic)
  end

  background()
  speedSide(s.speed)
  rpmSide(s.rpm)
  if AJUSTES.musica and s.musicTitle ~= '' then musicCard() else tripCard() end
  topBar()
  bottomBar()
end
