require('touchscreen')

ac.setLogSilent(true)
ui.setAsynchronousImagesLoading(true)

do
  local bak = ac.currentlyPlaying
  local radioFallback
  ac.currentlyPlaying = function ()
    local r = bak()
    if r.sourceID == 'INTERNET_RADIO' then
      if not radioFallback then
        require('apps/radio/app')(false)
        radioFallback = {
          isPlaying = false,
          hasCover = false,
          title = '',
          album = '',
          artist = '',
          sourceID = '',
          albumTracksCount = -1,
          trackNumber = -1,
          trackDuration = -1,
          trackPosition = -1,
        }
      end
      return radioFallback
    end
    return r
  end
end 

local size = ac.currentDisplaySize()

---System, like a simple version of some sort of operating system running
---apps. Use its functions to run other apps, set notifications and more.
---@diagnostic disable-next-line: lowercase-global
--[[ Estilo Android Auto actual + Material 3 Expressive (copia para el BMW M135, android_auto_m3e).
  Colores: tokens del tema oscuro de Google Material 3 (superficie #121316 / contenedor #1E1F20 /
  contenedor alto #282A2C / primario #A8C7FA / texto #E3E3E3). Barra inferior en el orden de la guía
  de Google: apps, apps recientes, (widget del que suena), notificaciones, reloj y estado. ]]
local M3 = {
  surface = rgbm(0.071, 0.075, 0.086, 1),
  container = rgbm(0.118, 0.122, 0.125, 1),
  high = rgbm(0.157, 0.165, 0.173, 1),
  primary = rgbm(0.659, 0.780, 0.980, 1),
  primaryContainer = rgbm(0.031, 0.259, 0.627, 1),
  onPrimaryContainer = rgbm(0.827, 0.890, 0.992, 1),
  onSurface = rgbm(0.890, 0.890, 0.890, 1),
}

system = {
  bgColor = M3.surface,
  statusColor = M3.high,
  statusIconColor = rgbm(1, 1, 1, 1),
  statusWidth = 260,
  statusHeight = 34,
  topBarHeight = 24,
  bottomBarHeight = 50,
  narrowMode = size.x / size.y < 1.75  -- reduce side padding if `narrowMode` is `true`
}

local appCurrent, appNext, appRunning
local appTransition = 1
local appTransitionBack = false
local fullscreenNext = false
local fullscreenTransition = 0
local transparentTopBarNext = false
local btnHomePressed = 0
local appStatus = false
local appStatusTransition = 0
local apps = {}
local services = {}

local serviceDelay = 0  -- services update rarely
local notifications = {}  -- app to its notification table (single notification per app)
local notificationsSorted = {}
local showNotifications = false
local notificationsTransition = 0
local popupNotification = nil  -- latest notification to be shown as a popup
local popupTransition = 0
local popupDraggingOffset = 0
local newNotifications = false
local topBarColor = rgbm(0, 0, 0, 0.3)
local showPreviousApps = false
local previousAppsTransition = 0

local scrollBtn1 = 0
local scrollBtn2 = 0
local scrollV1, scrollV2 = vec2(), vec2()

local appIconSize = 64
local appIconMarginX = 32
local appIconMarginY = 32
local appIconTextSize = vec2(80, 24)
local appIconSideMargin = system.narrowMode and 60 or 140
local appIconArea = vec2(appIconMarginX + appIconTextSize.x, 4 + appIconMarginY + appIconSize + appIconTextSize.y)

local popups = {} ---@type {id: string, title: string, callback: function, fade: number, closed: boolean}[]

-- patching some of library APIs to make sure `appRunning` would be correct for callbacks called later
local function patchFn(g, name, n)
  local bak = g[name]
  if n == 1 then g[name] = function (cb, ...) local r = appRunning return bak(function (...) appRunning = r cb(...) end, ...) end end
  if n == 2 then g[name] = function (a1, cb, ...) local r = appRunning return bak(a1, function (...) appRunning = r cb(...) end, ...) end end
  if n == 3 then g[name] = function (a1, a2, cb, ...) local r = appRunning return bak(a1, a2, function (...) appRunning = r cb(...) end, ...) end end
end
patchFn(_G, 'setTimeout', 1)
patchFn(_G, 'setInterval', 1)
patchFn(ac, 'OnlineEvent', 2)
patchFn(ac, 'onAlbumCoverUpdate', 1)
patchFn(ac, 'onClientConnected', 1)
patchFn(ac, 'onClientDisconnected', 1)
patchFn(ac, 'onRelease', 1)
patchFn(ac, 'onScreenshot', 1)

local function closeAllPopups()
  for i = 1, #popups do
    popups[i].closed = true
  end
end

---@param size number
local function drawAppIcon(app, size)
  if app.dynamicIcon then
    appRunning = app
    local pos = ui.getCursor()
    app.dynamicIcon(pos, size)
    ui.setCursor(pos)
    ui.dummy(size)
  else
    -- iconos redondos, como en Android Auto
    local p = ui.getCursor()
    local s = type(size) == 'number' and vec2(size, size) or size
    ui.drawImageRounded(app.icon, p, p + s, rgbm.colors.white, vec2(0, 0), vec2(1, 1), math.min(s.x, s.y) / 2)
    ui.dummy(s)
  end
end

local function drawAppListIcon(app)
  if not ui.areaVisible(appIconArea) then
    ui.dummy(appIconArea)
    return
  end
  ui.pushID(app.id)
  ui.offsetCursorX(appIconMarginX)
  ui.beginGroup()
  ui.offsetCursorX((appIconTextSize.x - appIconSize) / 2)
  ui.offsetCursorY(appIconMarginY)
  drawAppIcon(app, appIconSize)
  if app.notificationMark then
    local c = ui.getCursor()
    c.x = c.x + appIconSize
    c.y = c.y - 12
    ui.drawCircleFilled(c, 8, rgbm.colors.red)
  end
  ui.textAligned(app.name, 0.5, appIconTextSize)
  ui.endGroup()
  -- capa de pulsación de Material 3 (10 % del color del texto), con forma redondeada
  if ui.itemHovered() and ui.mouseDown(ui.MouseButton.Left) then
    ui.drawRectFilled(ui.itemRectMin() - vec2(8, -appIconMarginY + 10), ui.itemRectMax() + vec2(8, 4), rgbm(1, 1, 1, 0.1), 24)
  end
  ui.popID()
  if touchscreen.itemTapped() then
    system.openApp(app)
  end
end

local function drawListOfApps(dt)
  ui.childWindow('appsList', ui.availableSpace(), function ()
    ui.offsetCursorX(appIconSideMargin)
    ui.beginGroup()
    for i = 1, #apps do
      local app = apps[(i - 1) % #apps + 1]
      drawAppListIcon(app)
      ui.sameLine(0, appIconMarginX)
      if ui.availableSpaceX() < appIconSideMargin + appIconTextSize.x + appIconMarginX then
        ui.newLine()
      end
    end
    ui.endGroup()
    ui.offsetCursorY(40)
    system.scrolling(dt)
  end)
end

local settings = ac.storage({
  background = __dirname..'/res/background.jpg'
}, 'system')
local backgroundOverride

local appLauncher = {
  main = function (dt)
    system.transparentTopBar()
    ui.drawImage(backgroundOverride or settings.background, 0, ui.windowSize(), true)
    ui.offsetCursorY(system.topBarHeight)
    drawListOfApps(dt)
  end
}

--[[ Pantalla principal como la de Android Auto (Coolwalk): el mapa en grande a la izquierda y, a la
  derecha, una tarjeta con lo que suena y otra con el tiempo. El mapa es el navegador de CSP, que se
  dibuja debajo de esta pantalla: se le deja un hueco con esquinas redondeadas y se mueve su imagen
  para que quede centrado en él. ]]
local function findApp(id)
  for i = 1, #apps do
    if apps[i].id == id then return apps[i] end
  end
end

local function maskCorner(corner, center, r, a0, a1, color)
  ui.pathLineTo(corner)
  ui.pathArcTo(center, r, a0, a1, 12)
  ui.pathFillConvex(color)
end

-- Lo que suena: primero la web Música (si está abierta en la app), si no, lo que diga Windows.
local function nowPlaying()
  local m = MusicaAC
  local t = os.preciseClock()
  if m and m.np and m.np.t and m.np.t ~= '' and t - (m.npAt or 0) < 6 then
    local d = m.np
    local pos = tonumber(d.cur) or 0
    if d.p then pos = pos + (t - m.npAt) end
    return { source = 'musica', title = d.t, artist = d.a or '', cover = d.c ~= '' and d.c or nil,
      playing = d.p == true, pos = pos, dur = tonumber(d.dur) or 0 }
  end
  local c = ac.currentlyPlaying()
  if c.title ~= '' then
    return { source = 'music', title = c.title, artist = c.artist, cover = c.hasCover and c or nil,
      playing = c.isPlaying, pos = c.trackPosition, dur = c.trackDuration }
  end
end

local function mediaCommand(np, cmd)
  if np and np.source == 'musica' and MusicaAC and MusicaAC.cmd then
    MusicaAC.cmd(cmd)
  elseif cmd == 'toggle' then ac.mediaPlayPause()
  elseif cmd == 'next' then ac.mediaNextTrack()
  else ac.mediaPreviousTrack() end
end

local playShape, playPress = 0, 0
local fontBold = 'Segoe UI:@System;Weight=Bold'

local function tapArea(id, p1, p2)
  ui.setCursor(p1)
  ui.invisibleButton(id, p2 - p1)
  return touchscreen.itemTapped()
end

local function drawMediaCard(dt, p1, p2)
  ui.drawRectFilled(p1, p2, M3.container, 24)
  local np = nowPlaying()
  local appMusica, appMusic = findApp('musica'), findApp('music')
  if not np then
    local app = appMusica or appMusic
    local c = (p1 + p2) / 2
    if app then
      ui.setCursor(c - vec2(24, 44))
      drawAppIcon(app, 48)
    end
    ui.dwriteDrawTextClipped('No se está reproduciendo nada', 16, vec2(p1.x, c.y + 12), vec2(p2.x, c.y + 36),
      ui.Alignment.Center, ui.Alignment.Center, false, rgbm(1, 1, 1, 0.7))
    if app and tapArea('__dashMedia', p1, p2) then system.openApp(app) end
    return
  end

  local pad = 16
  local h = p2.y - p1.y
  local cs = math.min(h - pad * 2, (p2.x - p1.x) * 0.4)
  local cp = p1 + pad
  if np.cover then
    ui.drawImageRounded(np.cover, cp, cp + cs, rgbm.colors.white, vec2(0, 0), vec2(1, 1), 16)
  else
    ui.drawRectFilled(cp, cp + cs, M3.high, 16)
  end

  -- texto: de qué app viene, título y artista
  local tx = cp.x + cs + pad
  local tr = p2.x - pad
  local app = np.source == 'musica' and appMusica or appMusic
  if app then
    ui.setCursor(vec2(tx, cp.y))
    drawAppIcon(app, 20)
    ui.dwriteDrawTextClipped(app.name, 13, vec2(tx + 28, cp.y), vec2(tr, cp.y + 20),
      ui.Alignment.Start, ui.Alignment.Center, false, rgbm(1, 1, 1, 0.7))
  end
  ui.pushDWriteFont(fontBold)
  ui.dwriteDrawTextClipped(np.title, 20, vec2(tx, cp.y + 32), vec2(tr, cp.y + 60),
    ui.Alignment.Start, ui.Alignment.Center, false, M3.onSurface)
  ui.popDWriteFont()
  ui.dwriteDrawTextClipped(np.artist, 15, vec2(tx, cp.y + 60), vec2(tr, cp.y + 84),
    ui.Alignment.Start, ui.Alignment.Center, false, rgbm(1, 1, 1, 0.7))

  -- barra de progreso
  local by = p2.y - pad - 48 - 16
  if np.dur and np.dur > 0 and np.pos and np.pos >= 0 then
    local k = math.saturate(np.pos / np.dur)
    ui.drawRectFilled(vec2(tx, by - 2), vec2(tr, by + 2), rgbm(1, 1, 1, 0.15), 2)
    ui.drawRectFilled(vec2(tx, by - 2), vec2(math.lerp(tx, tr, k), by + 2), M3.primary, 2)
  end

  -- controles: anterior, reproducir/pausa y siguiente. El botón grande cambia de forma (Material 3
  -- Expressive): círculo en pausa, cuadrado redondeado mientras suena, y se encoge un poco al pulsarlo.
  local cy = p2.y - pad - 24
  local cx = (tx + tr) / 2
  playShape = math.applyLag(playShape, np.playing and 1 or 0, 0.8, dt)
  local bw, bh = 64 - 6 * playPress, 48 - 4 * playPress
  ui.drawRectFilled(vec2(cx - bw / 2, cy - bh / 2), vec2(cx + bw / 2, cy + bh / 2), M3.primary,
    math.lerp(bh / 2, 14, playShape))
  ui.setCursor(vec2(cx - 11, cy - 11))
  ui.icon(np.playing and ui.Icons.Pause or ui.Icons.Play, 22, M3.surface)
  ui.setCursor(vec2(cx - 84 - 9, cy - 9))
  ui.icon(ui.Icons.Back, 18, M3.onSurface)
  ui.setCursor(vec2(cx + 84 - 9, cy - 9))
  ui.icon(ui.Icons.Next, 18, M3.onSurface)

  if tapArea('__dashPlay', vec2(cx - 40, cy - 28), vec2(cx + 40, cy + 28)) then mediaCommand(np, 'toggle') end
  playPress = math.applyLag(playPress, ui.itemHovered() and ui.mouseDown(ui.MouseButton.Left) and 1 or 0, 0.6, dt)
  if tapArea('__dashPrev', vec2(cx - 124, cy - 28), vec2(cx - 44, cy + 28)) then mediaCommand(np, 'prev') end
  if tapArea('__dashNext', vec2(cx + 44, cy - 28), vec2(cx + 124, cy + 28)) then mediaCommand(np, 'next') end
  -- el resto de la tarjeta abre la app
  if app and tapArea('__dashMedia', p1, vec2(p2.x, by - 6)) then system.openApp(app) end
end

local function drawWeatherCard(p1, p2)
  ui.drawRectFilled(p1, p2, M3.container, 24)
  local pad = 20
  local cy = (p1.y + p2.y) / 2
  ui.setCursor(vec2(p1.x + pad, cy - 24))
  ui.icon(ui.weatherIcon(sim.weatherType), 48, M3.onSurface)
  ui.pushDWriteFont(fontBold)
  ui.dwriteDrawTextClipped(string.format('%.0f°', sim.ambientTemperature), 34, vec2(p1.x + pad + 64, p1.y), vec2(p1.x + pad + 160, p2.y),
    ui.Alignment.Start, ui.Alignment.Center, false, M3.onSurface)
  ui.popDWriteFont()
  ui.dwriteDrawTextClipped(ac.getTrackName(), 15, vec2(p1.x + pad + 160, p1.y), vec2(p2.x - pad, p2.y),
    ui.Alignment.End, ui.Alignment.Center, false, rgbm(1, 1, 1, 0.7))
  local app = findApp('weather')
  if app and tapArea('__dashWeather', p1, p2) then system.openApp(app) end
end

local dashboard = {
  id = '__dashboard',
  name = 'Inicio',
  displays = { 'NAVIGATOR_0' },
  main = function (dt)
    local sz = ui.windowSize()
    local W, Hc = sz.x, sz.y
    local pad, r = 12, 24
    local mapW = math.floor((W - pad * 3) * 0.6)
    local x0, y0, x1, y1 = pad, pad, pad + mapW, Hc - pad
    local bg = M3.surface

    -- el mapa, centrado en su tarjeta
    local full = ac.currentDisplaySize()
    local navCenter = vec2(full.x / 2, (full.y - 44) / 2)
    local cardCenter = ui.windowPos() + vec2((x0 + x1) / 2, (y0 + y1) / 2)
    ac.setDynamicTextureShift('NAVIGATOR_0', 1, cardCenter - navCenter)

    -- fondo alrededor del hueco del mapa, con sus esquinas redondeadas
    ui.drawRectFilled(vec2(0, 0), vec2(W, y0), bg)
    ui.drawRectFilled(vec2(0, y1), vec2(W, Hc), bg)
    ui.drawRectFilled(vec2(0, y0), vec2(x0, y1), bg)
    ui.drawRectFilled(vec2(x1, y0), vec2(W, y1), bg)
    maskCorner(vec2(x0, y0), vec2(x0 + r, y0 + r), r, math.pi, math.pi * 1.5, bg)
    maskCorner(vec2(x1, y0), vec2(x1 - r, y0 + r), r, math.pi * 1.5, math.pi * 2, bg)
    maskCorner(vec2(x1, y1), vec2(x1 - r, y1 - r), r, 0, math.pi * 0.5, bg)
    maskCorner(vec2(x0, y1), vec2(x0 + r, y1 - r), r, math.pi * 0.5, math.pi, bg)
    local maps = findApp('navigator')
    if maps and tapArea('__dashMap', vec2(x0, y0), vec2(x1, y1)) then system.openApp(maps) end

    -- columna derecha
    local cx0, cx1 = x1 + pad, W - pad
    local splitY = y0 + math.floor((y1 - y0 - pad) * 0.62)
    drawMediaCard(dt, vec2(cx0, y0), vec2(cx1, splitY))
    drawWeatherCard(vec2(cx0, splitY + pad), vec2(cx1, y1))
  end
}

local _offsetPos, _scrollOffset = vec2(), vec2()

local function drawApp(app, space, dt, offset)
  ui.setAsynchronousImagesLoading(true)
  local offsetPos = _offsetPos:set(offset ^ 2 * math.sign(offset) * space.x, 0)
  local resumeInput = notificationsTransition > 0.01 and touchscreen.stopInput()
  ui.setCursor(offsetPos)
  ui.childWindow(app.name, space, function ()
    if app.displays then
      for i = 1, #app.displays do 
        ac.setDynamicTextureShift(app.displays[i], 1, offsetPos) 
      end
      touchscreen.forceAwake()
    else
      local o = _scrollOffset:set(ui.getScrollX(), ui.getScrollY())
      ui.drawRectFilled(o, ui.availableSpace():add(o), system.bgColor)
    end
    appRunning = app
    if type(app.main) == 'function' then
      app.main(dt, app.args)
      if app.args then app.args = nil end
    elseif offset < 0.5 then
      if type(app.main) == 'string' then
        app.main = require(app.main)
      elseif type(app.main) == 'table' then
        local o, s = pcall(loadstring, app.main[1])
        if o then o, s = pcall(s) end
        app.main = o and s or nil
      end
    end
  end)
  if resumeInput then resumeInput() end
end

-- En el Android Auto actual no hay barra de arriba: la hora y el estado van en la barra de abajo.
local function drawTopBar(space, transition)
end

-- Apps recientes para la barra (como el «app dock» de Android Auto): las 3 últimas abiertas.
local dockApps, dockDirty = {}, true
local dockPress = {}
local function updateDock()
  dockDirty = false
  local list = table.filter(apps, function (app) return app.opened ~= nil end)
  table.sort(list, function (a, b) return a.opened > b.opened end)
  dockApps = {}
  for i = 1, math.min(3, #list) do dockApps[i] = list[i] end
end

-- Botón de apps: rejilla de 3×3 puntos; con la lista de apps abierta pasa a ser el de la pantalla
-- principal (como dice la guía de Google). Al pulsarlo, el círculo se transforma en un cuadrado
-- redondeado (cambio de forma de Material 3 Expressive) y vuelve suave al soltar.
local function drawLauncherButton(center, pressed, onLauncher)
  local r = 20 - 2 * pressed
  ui.drawRectFilled(center - r, center + r, M3.high, math.lerp(r, r * 0.45, pressed))
  local col = M3.onSurface
  if onLauncher then
    ui.drawRectFilled(center + vec2(-9, -8), center + vec2(-1.5, 8), col, 2.5)
    ui.drawRectFilled(center + vec2(1.5, -8), center + vec2(9, -1.5), col, 2.5)
    ui.drawRectFilled(center + vec2(1.5, 1.5), center + vec2(9, 8), col, 2.5)
  else
    for i = -1, 1 do
      for j = -1, 1 do
        ui.drawCircleFilled(center + vec2(i * 6.5, j * 6.5), 2.2, col, 10)
      end
    end
  end
end

local function drawBottomBar(space, dt)
  -- Find app with largest status priority if current one is unknown
  if appStatus == false then
    appStatus = table.maxEntry(apps, function (app) return app.status ~= nil and app.statusPriority > 0 and (app == appCurrent and 0.001 or app.statusPriority) or 0 end)
    if appStatus and (appStatus.statusPriority <= 0 or not appStatus.status) then appStatus = nil end
    if appStatus and type(appStatus.status) ~= 'function' then
      if type(appStatus.status) == 'string' then
        appStatus.status = require(appStatus.status)
      elseif type(appStatus.status) == 'table' then
        local o, s = pcall(loadstring, appStatus.status[1])
        if o then o, s = pcall(s) end
        appStatus.status = o and s or nil
      end
    end
  end

  local H = system.bottomBarHeight
  local cy = space.y + H / 2

  -- Fondo de la barra
  ui.drawRectFilled(vec2(0, space.y), vec2(space.x, space.y + H), M3.container)

  -- Botón de apps (toque: lista de apps; toque largo: apps recientes en grande)
  drawLauncherButton(vec2(36, cy), btnHomePressed, appNext == appLauncher)
  ui.setCursor(vec2(0, space.y))
  ui.invisibleButton('__btnHome', vec2(70, H))
  if touchscreen.itemTapped() then
    if showPreviousApps then showPreviousApps = false
    elseif appNext == appLauncher then system.openApp(dashboard, true)
    else system.openApp(appLauncher, true) end
    closeAllPopups()
  elseif touchscreen.itemLongTapped() then
    showPreviousApps = true
    closeAllPopups()
  end
  btnHomePressed = math.applyLag(btnHomePressed, ui.itemHovered() and ui.mouseDown(ui.MouseButton.Left) and 1 or 0, 0.7, dt)

  -- Apps recientes
  if dockDirty then updateDock() end
  local x = 74
  for i = 1, #dockApps do
    local app = dockApps[i]
    local pr = dockPress[app.id] or 0
    local s = 34 - 4 * pr
    local c = vec2(x + 20, cy)
    ui.setCursor(c - s / 2)
    drawAppIcon(app, s)
    ui.setCursor(vec2(x, space.y))
    ui.invisibleButton('__dock'..app.id, vec2(40, H))
    if touchscreen.itemTapped() then
      showPreviousApps = false
      system.openApp(app)
      closeAllPopups()
    end
    dockPress[app.id] = math.applyLag(pr, ui.itemHovered() and ui.mouseDown(ui.MouseButton.Left) and 1 or 0, 0.7, dt)
    x = x + 46
  end
  local statusX = x + 6

  -- App status (lo que suena, la navegación…), en una píldora
  if appStatus and appStatus.status then
    ui.setCursor(vec2(statusX, space.y))
    local width = math.lerp(system.statusHeight, system.statusWidth, appStatusTransition)
    local m = (H - system.statusHeight) / 2
    ui.drawRectFilled(vec2(statusX, space.y + m), vec2(statusX + width, space.y + system.statusHeight + m),
      system.statusColor, system.statusHeight / 2)
    ui.drawEllipseFilled(vec2(statusX + system.statusHeight / 2, cy), system.statusHeight / 2, system.statusIconColor, 24)
    ui.offsetCursorY(m)
    local appStatusWide = true
    ui.childWindow('__status', vec2(width, system.statusHeight), function ()
      ui.pushFont(ui.Font.Title)
      appRunning = appStatus
      local r = appStatus.status(dt)
      if r == false then
        appStatusWide = false
      elseif r == 'openonclick' and touchscreen.tapped() and ui.windowHovered() then
        system.openApp()
      end
      ui.popFont()
    end)
    appStatusTransition = math.applyLag(appStatusTransition, appStatusWide and 1 or 0, 0.85, dt)
  else
    appStatusTransition = math.applyLag(appStatusTransition, 0, 0.85, dt)
  end

  -- A la derecha: notificaciones y, al final, el estado (reloj, cobertura, batería)
  local toolbarW = 126 * 24 / 32
  local toolbarX = space.x - 14 - toolbarW
  local clockX = toolbarX - 62
  local bellX = clockX - H

  ui.setCursor(vec2(clockX, space.y))
  ui.pushFont(ui.Font.Title)
  ui.textAligned(string.format('%d:%02d', sim.timeHours, sim.timeMinutes), vec2(0.5, 0.5), vec2(58, H))
  ui.popFont()

  local c = vec2(toolbarX, cy - 12)
  ui.drawImage(__dirname..'/res/toolbar.png', c, c + vec2(toolbarW, 24))
  local sat = math.ceil(ac.estimateSatelliteOcclusion() * 6) / 6
  ui.drawTriangleFilled(c + vec2(52, 22), c + vec2(70, 22), c + vec2(70, 4), rgbm(1, 1, 1, 0.25))
  ui.drawTriangleFilled(c + vec2(52, 22), c + vec2(52 + 18 * sat, 22), c + vec2(52 + 18 * sat, 22 - 18 * sat), M3.onSurface)

  ui.setCursor(vec2(bellX, space.y))
  if touchscreen.iconButton(newNotifications and ui.Icons.NotificationsAny or ui.Icons.Notifications, H) then
    showNotifications = not showNotifications
    newNotifications = false
    if popupNotification then popupNotification.time = -1e9 end
  end
  -- globo con el número de notificaciones pendientes
  local count = 0
  for i = 1, #notificationsSorted do
    if notificationsSorted[i].content then count = count + 1 end
  end
  if count > 0 then
    local b = vec2(bellX + H / 2 + 10, cy - 10)
    ui.drawCircleFilled(b, 8, M3.primary, 16)
    ui.setCursor(b - 8)
    ui.dwriteTextAligned(tostring(math.min(count, 9)), 11, ui.Alignment.Center, ui.Alignment.Center, vec2(16, 16), false, M3.surface)
  end
end

appNext = dashboard

local previewBaseSize = ac.currentDisplaySize() - vec2(0, system.bottomBarHeight + system.topBarHeight)
local previewBasePos = ac.currentDisplayPosition() + vec2(0, system.topBarHeight)
local previewSize = previewBaseSize / 3

local function updateCurrentAppCanvas(app)
  if app ~= nil then
    if app.canvas == nil then app.canvas = ui.ExtraCanvas(previewBaseSize) end
    app.canvas:update(function (dt)
      ui.drawImage('dynamic::android_auto', 0, ui.availableSpace(),
        previewBasePos / ac.currentDisplayTextureResolution(),
        (previewBasePos + previewBaseSize) / ac.currentDisplayTextureResolution())
    end)
  end
end

local function onAppOpen(app, args)
  closeAllPopups()
  dockDirty = true
  app.opened = ui.time()
  app.args = args
  if app.dynamicTextures then
    table.forEach(app.dynamicTextures, function (d) ac.setRenderingCameraActive(d, true) end)
  end
end

local function onAppClose(app)
  if app.displays then
    table.forEach(app.displays, function (d) ac.setDynamicTextureShift(d, 0) end)
  end
  if app.dynamicTextures then
    table.forEach(app.dynamicTextures, function (d) ac.setRenderingCameraActive(d, false) end)
  end
end

local notificationBgColor = M3.high

local function drawNotificationContent(notification, from, size)
  ui.setCursor(from + 25)
  if type(notification.icon) == 'function' then
    appRunning = notification.app
    notification.icon(50)
  else
    ui.icon(notification.icon, 50)
  end

  ui.setCursor(from + vec2(100, 25))
  ui.pushFont(ui.Font.Title)
  ui.text(notification.content)
  ui.popFont()

  ui.setCursor(from + vec2(100, 55))
  ui.pushStyleVarAlpha(0.5)
  ui.text(notification.details)
  ui.popStyleVar()

  if notification.nonPersistent then
    ui.drawLine(from + vec2(size.x - size.y, 20), from + vec2(size.x - size.y, size.y - 20), rgbm.colors.gray, 1)
    ui.setCursor(from + vec2(size.x - size.y, 0))
    if touchscreen.iconButton(ui.Icons.Cancel, vec2(size.y, size.y), rgbm.colors.white, nil, nil, 16) then
      appRunning = notification.app
      system.setNotification(nil)
    end
  end
end

local function drawNotification(notification, size)
  if not ui.areaVisible(size) then
    ui.dummy(size)
    return
  end

  local c = ui.getCursor()
  ui.drawRectFilled(c - 1, c + size + vec2(1, 4), rgbm(0, 0, 0, 0.25), 8)
  ui.drawRectFilled(c - 3, c + size + vec2(3, 6), rgbm(0, 0, 0, 0.15), 12)
  ui.drawRectFilled(c - 5, c + size + vec2(5, 8), rgbm(0, 0, 0, 0.1), 14)
  ui.drawRectFilled(c, c + size, notificationBgColor, 24)

  ui.pushID(notification.app.id)
  drawNotificationContent(notification, c, size)

  ui.setCursor(c)
  ui.invisibleButton(notification.app.id, size)
  ui.popID()
  return notification.content and touchscreen.itemTapped()
end

local popupRunning
local popupClosing = 0 -- increased by one while calling callback for closed popup; during that time, new popups end up behind main closing popup already opened

local function addPopup(popup)
  if #popups > 10 then
    error('Too many popups', 3)
  end

  popup.app = appRunning
  popup.fade = 0
  popup.id = popup.title..tostring(math.random())
  popup.closed = false

  touchscreen.pauseInput()
  local underlying = #popups > 0 and popups[#popups].closed and popupClosing > 0
  if underlying then
    popup.fade = 1
    table.insert(popups, #popups, popup)
  else
    table.insert(popups, popup)
  end
  return popup.id
end

local function closePopup(p)      
  p.closed = true
  if p.resultCallback then
    appRunning, popupRunning = p.app, p
    popupClosing = popupClosing + 1
    p.resultCallback(nil)
    popupClosing = popupClosing - 1
  end
end

local function drawPopups(space, popupStoppedInput, dt)
  touchscreen.forceAwake()
  local toRemove, retValue
  for i = 1, #popups do
    local p = popups[i]
    p.fade = math.applyLag(p.fade, p.closed and 0 or 1, 0.8, dt)
    ui.setCursor(vec2(math.floor(p.mirror and space.x * (p.fade - 1) or space.x * (1 - p.fade)), 0))
    if p.fade > 0.001 and p.fade < 0.999 then
      touchscreen.boostFrameRate()
    end

    if p.size then
      ui.childWindow(p.id, space, function ()
        ui.pushClipRectFullScreen()
        ui.drawRectFilled(-ui.windowPos(), space - ui.windowPos(), rgbm(0, 0, 0, p.fade * 0.8))
        ui.popClipRect()
        ui.offsetCursor((space - p.size) / 2)
        ui.childWindow(p.id..':content', p.size, function ()
          ui.drawRectFilled(0, p.size, M3.container, 28)
          if i == #popups and popupStoppedInput then
            popupStoppedInput()
            retValue = true
          end
          appRunning, popupRunning = p.app, p
          if p.callback(dt) == true then
            closePopup(p)
          end
        end)
        if ui.windowHovered() and touchscreen.tapped() then          
          closePopup(p)
        end
      end)
    else
      ui.childWindow(p.id, space, function ()
        ui.drawRectFilled(0, space, system.bgColor, p.size and 20)
        if i == #popups and popupStoppedInput then
          popupStoppedInput()
          retValue = true
        end

        ui.setCursor(vec2(20, 20 + system.topBarHeight))
        if touchscreen.iconButton(ui.Icons.ArrowLeft, 36) then
          closePopup(p)
        end
        ui.sameLine(0, 12)
        ui.offsetCursorY(4)

        if p.inputValue ~= nil then
          ui.pushFont(ui.Font.Title)
          ui.setNextItemWidth(ui.availableSpaceX() - 20)
          local changed
          p.inputValue, changed = touchscreen.inputText(p.title, p.inputValue, ui.InputTextFlags.Placeholder)
          if not p.inputFocused then
            ui.setKeyboardFocusHere()
            p.inputFocused = true
          end
          ui.popFont()
          appRunning, popupRunning = p.app, p
          if p.callback(dt, p.inputValue, changed) == true then
            closePopup(p)
          end
        else
          ui.dwriteTextAligned(p.title, 20, ui.Alignment.Start, ui.Alignment.Start, vec2(space.x - 130, 36), false, rgbm.colors.white)
          appRunning, popupRunning = p.app, p
          if p.callback(dt) == true then
            closePopup(p)
          end
        end
      end)
    end

    if p.fade < 0.001 and p.closed then
      toRemove = i
    end
  end
  if toRemove then
    table.remove(popups, toRemove)
  end
  return retValue
end

local function drawNotifications(space, dt)
  notificationsTransition = math.applyLag(notificationsTransition, showNotifications and 1 or 0, 0.8, dt)
  if notificationsTransition > 0.001 then
    local padding = system.narrowMode and 120 or 200
    ui.setCursor(vec2(0, 0))
    ui.childWindow('__notificationsList', vec2(space.x, math.ceil(space.y * notificationsTransition)), function ()
      ui.drawRectFilled(0, ui.windowSize(), rgbm.new(system.bgColor.rgb, 0.9), 0)
      ui.setCursor(vec2(0, 0))
      ui.childWindow('__notificationsScrolling', space, function ()
        ui.offsetCursorY(40)
        ui.indent(padding)
        local any = false
        for i = 1, #notificationsSorted do
          -- local n = notificationsSorted[(i - 1) % #notificationsSorted + 1]
          local n = notificationsSorted[i]
          if n.content then
            if drawNotification(n, vec2(ui.windowWidth() - padding * 2, 100)) then
              showNotifications = false
              local data = n.launchArgs
              if n.nonPersistent then
                appRunning = n.app
                system.setNotification(nil)
              end
              system.openApp(n.app, false, data)
            end
            ui.offsetCursorY(20)
            any = true
          end
        end
        if not any then
          ui.pushFont(ui.Font.Title)
          ui.text('No notifications')
          ui.popFont()
        end
        ui.unindent(padding)
        system.scrolling(dt)
      end)
    end)
  end
end

local popupNofiticationDisableInput

local function drawPopupNotification(space, dt)
  if popupNofiticationDisableInput then
    popupNofiticationDisableInput()
    popupNofiticationDisableInput = nil
  end

  local popupActive = popupNotification and ui.time() - popupNotification.time < 5
  popupTransition = math.applyLag(popupTransition, popupActive and 1 or 0, 0.8, dt)
  if popupActive then touchscreen.forceAwake() end

  if popupTransition > 0.001 then
    ui.setCursor(vec2(40, math.floor(math.lerp(-110, 20, popupTransition) + popupDraggingOffset)))
    ui.childWindow('__notificationPopup', vec2(space.x - 80, 100), function ()
      ui.pushClipRectFullScreen()
      ui.drawRectFilled(-1, ui.windowSize() + vec2(1, 4), rgbm(0, 0, 0, 0.25), 8)
      ui.drawRectFilled(-3, ui.windowSize() + vec2(3, 6), rgbm(0, 0, 0, 0.15), 12)
      ui.drawRectFilled(-5, ui.windowSize() + vec2(5, 8), rgbm(0, 0, 0, 0.1), 14)
      ui.popClipRect()
      ui.drawRectFilled(0, ui.windowSize(), notificationBgColor, 24)

      drawNotificationContent(popupNotification, vec2(), ui.windowSize())

      if ui.mouseDown() and ui.windowHovered() then
        popupDraggingOffset = popupDraggingOffset + ui.mouseDelta().y
      elseif popupDraggingOffset < -20 then
        popupNotification.time = -1e9
        newNotifications = false
      else
        popupDraggingOffset = math.applyLag(popupDraggingOffset, 0, 0.85, dt)
      end

      if touchscreen.tapped() and ui.windowHovered() and popupNotification.content then
        local data = popupNotification.launchArgs
        if popupNotification.nonPersistent then
          appRunning = popupNotification.app
          system.setNotification(nil)
        end
        system.openApp(popupNotification.app.id, false, data)
        popupNotification.time = -1e9
        newNotifications = false
      end

      if ui.windowHovered() then
        popupNofiticationDisableInput = touchscreen.stopInput()
      end
    end)
  else
    popupDraggingOffset = 0
  end
end

local function drawPreviousApps(space, dt)
  local wasShown = previousAppsTransition > 0.001
  previousAppsTransition = math.applyLag(previousAppsTransition, showPreviousApps and 1 or 0, 0.8, dt)
  if previousAppsTransition > 0.001 then
    if not wasShown then updateCurrentAppCanvas(appNext) end

    local offsetY = math.floor(space.y * (1 - previousAppsTransition))
    if space.y - offsetY < 1.5 then return end
    ui.setCursor(vec2(0, offsetY))
    ui.childWindow('__previousAppsList', vec2(space.x, space.y - offsetY), function ()
      ui.drawRectFilled(0, ui.windowSize(), M3.surface, 0)
      ui.setCursor(0)

      ui.childWindow('__previousAppsScrolling', space, function ()
        ui.offsetCursorY(40)
        ui.indent(200)

        local appsSorted = table.filter(apps, function (app)
          return app.opened ~= nil
        end)
        table.sort(appsSorted, function (a, b)
          return a.opened > b.opened
        end)

        ui.pushFont(ui.Font.Title)
        for i = 1, #appsSorted do
          local app = appsSorted[i]
          local cur = ui.getCursor()
          if app.canvas then
            ui.drawImageRounded(app.canvas, cur, cur + previewSize, 20)
          else
            ui.drawRectFilled(cur, cur + previewSize, M3.container, 20)
          end
          ui.offsetCursorY(previewSize.y + 10)
          drawAppIcon(app, 24)
          ui.sameLine(0, 8)
          ui.text(app.name)
          ui.setCursor(cur)
          ui.invisibleButton(app.id, previewSize + vec2(0, 40))
          if touchscreen.itemTapped() then
            showPreviousApps = false
            system.openApp(app)
          end
          ui.offsetCursorY(20)
        end
        ui.popFont()

        if #appsSorted == 0 then
          ui.pushFont(ui.Font.Title)
          ui.text('No recent apps')
          ui.popFont()
        end
        ui.unindent(200)
        system.scrolling(dt)
      end)
    end)
  end
end

local padding = system.narrowMode and 80 or 160
local screenshotTime = 0
system.lastScreenshot = nil ---@type ui.ExtraCanvas
system.screenshots = {}

-----------------------
-- Public system API --
-----------------------

---@alias App {id: string, name: string, icon: string, statusPriority: number, notificationPriority: number}

---Adds a new app.
---@param appID string
---@param appFolder string
function system.addApp(appID, appFolder)
  local appFolderPath = __dirname..'/'..appFolder
  local manifestFilename = appFolderPath..'/manifest.ini'
  if not io.fileExists(manifestFilename) then return end
  if io.fileExists(appFolderPath..'/condition.lua') and require(appFolder..'/condition') == false then return end

  local manifest = ac.INIConfig.load(manifestFilename, ac.INIFormat.Extended)
  if manifest == nil then
    -- TODO: Why it was a nil that one time?
    ac.log('Failed to load manifest: '..manifestFilename)
    -- ac.debug('manifest', ac.INIConfig.load(manifestFilename, ac.INIFormat.Extended))
    return
  end

  local app = {
    id = appID,
    name = manifest:get('ABOUT', 'NAME', appID),
    displays = manifest:get('SCRIPTABLE_DISPLAY', 'DISPLAY', ac.INIConfig.OptionalList),
    dynamicTextures = manifest:get('DYNAMIC_TEXTURE', 'RENDERING_CAMERA', ac.INIConfig.OptionalList),
    icon = appFolderPath..'/icon.png',
    main = io.fileExists(appFolderPath..'/app.lua') and appFolder..'/app' or nil,
    status = io.fileExists(appFolderPath..'/status.lua') and appFolder..'/status' or nil,
    statusPriority = manifest:get('STATUS', 'BASE_PRIORITY', 0),
    notificationPriority = manifest:get('NOTIFICATIONS', 'PRIORITY', 0),
  }
  appRunning = app
  if io.fileExists(appFolderPath..'/service.lua') then
    local suc, ret = pcall(require, appFolder..'/service')
    if not suc then
      ac.log('App '..appID..' is not available: '..ret)
      return
    end
    app.service = ret
  end
  ac.log('App added: '..appID)
  if io.fileExists(appFolderPath..'/icon.lua') then
    app.dynamicIcon = require(appFolder..'/icon')
  end
  if app.service and app.service ~= true then
    services[#services + 1] = app
  end
  if app.displays then
    table.forEach(app.displays, function (d) ac.setDynamicTextureShift(d, 0) end)
  end
  apps[#apps + 1] = app
  table.sort(apps, function (a, b) return a.name < b.name end)
end

---Launches an app.
---@param app string|table|nil @Either an app ID or a reference to app table. If `nil`, currently ran app is opened (to use in services or statuses).
---@param moveBack boolean? @If set to `true`, animation for opening app is played backwards.
---@param args any? @If set, value will be passed to the app in an argument after `dt`.
function system.openApp(app, moveBack, args)
  if app == nil then app = appRunning end
  if appNext == app then return end
  if type(app) == 'string' then
    app = table.findFirst(apps, function (a) return a.id == app end) or ac.warn('App is missing: '..app)
    if not app then return end
  end
  
  touchscreen.pauseInput()
  updateCurrentAppCanvas(appNext)
  appCurrent = appNext
  appNext = app
  appTransition = 0
  appTransitionBack = moveBack or app == appLauncher
  onAppOpen(app, args)
end

---Closes current app, returns to app launcher.
function system.closeApp()
  system.openApp(appLauncher, true)
end

---Sets app priority to show a status block. App with highest priority which is not
---currently opened will be shown in status block.
---@param priority number @If set to 0, status block will be hidden.
function system.setStatusPriority(priority)
  if appRunning and appRunning.statusPriority ~= priority then 
    appRunning.statusPriority = priority
    appStatus = false
  end
end

---Draws an icon of a current app in status block which, if tapped, launches the app.
---@param image string @If not set, app icon is used.
---@param iconBgColor rgbm
---@overload fun(iconBgColor: rgbm)
function system.statusIcon(image, iconBgColor)
  if image == nil or iconBgColor == nil then image, iconBgColor = iconBgColor, image end
  system.statusIconColor = iconBgColor
  if image == nil then
    local c = ui.getCursor()
    drawAppIcon(appRunning, ui.windowHeight())
    ui.setCursor(c)
  else
    ui.drawImageRounded(image, 0, ui.windowHeight(), rgbm.colors.white, 0, 1, ui.windowHeight() / 2)
  end
  ui.invisibleButton('__appIcon', ui.windowHeight())
  if touchscreen.itemTapped() then system.openApp() end
end

---Adds a new button to a status block, returns `true` if button was tapped.
---@param icon ui.Icons
function system.statusButton(icon, offsetX, isAvailable)
  ui.sameLine(0, offsetX)
  local u = ui.getCursorX()
  ui.invisibleButton(icon, system.statusHeight)
  ui.setCursorX(u + 10)
  ui.setCursorY(10)
  ui.icon(icon, ui.windowHeight() - 20, isAvailable ~= false and rgbm.colors.white or rgbm.colors.gray)
  return isAvailable ~= false and touchscreen.itemTapped()
end

---Sets or removes notification for the current app (call without arguments to remove notification).
---@param icon string|function|? @Icon, can be either a filename or a function to draw something custom.
---@param content string? @Notification title.
---@param details string? @Notification message.
---@param silent boolean? @If silent, there won’t be a popup, just a notification in notifications list.
---@param nonPersistent boolean? @If set, nofitication will disappear when clicked and can be discarded.
---@param launchArgs any? @If set, value will be passed to app when notification is clicked.
function system.setNotification(icon, content, details, silent, nonPersistent, launchArgs)
  if not appRunning then return end

  local data = notifications[appRunning]
  if not data then
    data = { app = appRunning }
    notifications[appRunning] = data
    notificationsSorted[#notificationsSorted + 1] = data
    table.sort(notificationsSorted, function (a, b)
      return a.app.notificationPriority == b.app.notificationPriority and a.app.name > b.app.name or a.app.notificationPriority > b.app.notificationPriority
    end)
  end

  data.icon = icon
  if data.content ~= content or data.details ~= details then
    data.nonPersistent = nonPersistent
    data.launchArgs = launchArgs
    data.content = content
    data.details = details
    data.time = ui.time()
    if not showNotifications and data.content and not silent and appRunning ~= appCurrent then
      touchscreen.forceAwake()
      popupNotification = data
      newNotifications = true
    elseif popupNotification == data then
      popupNotification.time = -1e9
    end
    if content == nil then      
      local any = false
      for i = 1, #notificationsSorted do
        if notificationsSorted[i].content then
          any = true
        end
      end
      if not any then
        newNotifications = false
      end
    end
  end
end

---Closes app’s nofication if `launchArgs` matches one set in nofitication.
function system.closeNotificationWith(launchArgs)
  local data = notifications[appRunning]
  if data and data.launchArgs == launchArgs then
    system.setNotification(nil)
  end
end

---Sets or removes notification mark
function system.notificationMark(active)
  appRunning.notificationMark = active
end

---Switches to fullscreen mode (hides top bar). Call each frame to keep fullscreen mode active.
function system.fullscreen()
  fullscreenNext = true
end

---Switches top bar to transparent. Call each frame to keep it this way.
function system.transparentTopBar()
  transparentTopBarNext = true
end

---Returns `true` if current app is active app (can be used in services or status blocks).
function system.isAppActive()
  return appRunning == appCurrent
end

---Returns active app. Please do not alter any properties apart from ones described in App alias.
---@return App
function system.foregroundApp()
  return appCurrent
end

---Returns currently running app. Please do not alter any properties apart from ones described in App alias.
---@return App
function system.runningApp()
  return appRunning
end

---Returns icon for the current app.
---@return string
function system.appIcon()
  return appRunning.icon
end

---Opens popup window.
---@param title string
---@param callback fun(dt: number)
---@param resultCallback nil|fun(result: any)
---@return string @Returns popup ID.
function system.openPopup(title, callback, resultCallback)
  return addPopup{
    title = title,
    callback = callback, resultCallback = resultCallback
  }
end

---Opens compact popup window.
---@param title string
---@param size string
---@param callback fun(dt: number)
---@param resultCallback nil|fun(result: any)
---@return string @Returns popup ID.
function system.openCompactPopup(title, size, callback, resultCallback)
  return addPopup{
    title = title, size = size,
    callback = callback, resultCallback = resultCallback
  }
end

---Opens popup window with text input.
---@param title string
---@param defaultValue string
---@param callback fun(dt: number, value: string, changed: boolean)
---@param resultCallback nil|fun(result: any)
---@return string @Returns popup ID.
function system.openInputPopup(title, defaultValue, callback, resultCallback)
  return addPopup{
    title = title, inputValue = defaultValue or '',
    callback = callback, resultCallback = resultCallback
  }
end

---Sets data associated with popup.
---@param popupID string
---@param data any
function system.setPopupData(popupID, data)
  local p = table.findFirst(popups, function (p) return p.id == popupID end)
  if p then
    p._extraData = data
  end
end

---Gets data associated with popup.
---@param popupID string @If not set, current popup is used
function system.getPopupData(popupID)
  local p = not popupID and popupRunning or table.findFirst(popups, function (p) return p.id == popupID end)
  if p then
    return p._extraData
  end
end

---Closes popup with a given ID, optionally sets a reply to pass to a popup opening function.
---@param popupID string @If not set, current popup is used
---@param result any
function system.closePopup(popupID, result)
  local p = not popupID and popupRunning or table.findFirst(popups, function (p) return p.id == popupID end)
  if p then
    p.closed, p.result = true, result
    if p.resultCallback then 
      appRunning, popupRunning = p.app, p
      popupClosing = popupClosing + 1
      p.resultCallback(result)
      popupClosing = popupClosing - 1
    end
  end
end

---Special scrollbar styled to look similar to Android Auto
---@param dt number
function system.scrolling(dt, offsetX)
  local opacity = touchscreen.scrolling(true)

  local scrollMax = ui.getScrollMaxY()
  if scrollMax > 1 then
    local window = ui.windowSize()
    local scrollY = ui.getScrollY()
    local barMarginY = 80
    local barArea = window.y - barMarginY * 2
    local barX = (system.narrowMode and 40 or 120) + (offsetX or 0)
    local barHeight = math.lerp(40, barArea, window.y / (scrollMax + window.y))
    local barY = scrollY + barMarginY + scrollY / scrollMax * (barArea - barHeight)
    local btnSize = 8
    local btn1Y = barMarginY + scrollY - 34
    local btn2Y = barMarginY + barArea + scrollY + 34
    local itemColor = rgbm(1, 1, 1, 0.3 + 0.3 * opacity)
    ui.setCursor(0)
    ui.drawLine(scrollV1:set(barX, barY), scrollV2:set(barX, barY + barHeight), itemColor, 3)

    itemColor.mult = 0.3 + 0.3 * scrollBtn1
    ui.pathLineTo(scrollV1:set(barX - btnSize, btn1Y + btnSize))
    ui.pathLineTo(scrollV1:set(barX, btn1Y))
    ui.pathLineTo(scrollV1:set(barX + btnSize, btn1Y + btnSize))
    ui.pathStroke(itemColor, false, 3)
    if ui.mouseDown() and ui.rectHovered(scrollV1:set(barX - 40, btn1Y - 40), scrollV2:set(barX + 40, btn1Y + 40)) then
      ui.setScrollY(-40, true)
      scrollBtn1 = math.applyLag(scrollBtn1, 1, 0.8, dt)
    else
      scrollBtn1 = math.applyLag(scrollBtn1, 0, 0.8, dt)
    end

    itemColor.mult = 0.3 + 0.3 * scrollBtn2
    ui.pathLineTo(scrollV1:set(barX - btnSize, btn2Y - btnSize))
    ui.pathLineTo(scrollV1:set(barX, btn2Y))
    ui.pathLineTo(scrollV1:set(barX + btnSize, btn2Y - btnSize))
    ui.pathStroke(itemColor, false, 3)
    if ui.mouseDown() and ui.rectHovered(scrollV1:set(barX - 40, btn2Y - 40), scrollV2:set(barX + 40, btn2Y + 40)) then
      ui.setScrollY(ui.getScrollY() + 40, true)
      scrollBtn2 = math.applyLag(scrollBtn2, 1, 0.8, dt)
    else
      scrollBtn2 = math.applyLag(scrollBtn2, 0, 0.8, dt)
    end
  end
end

---AA scrolling list automatically handling padding and all that.
---@param dt number
---@param size vec2
---@param callback fun(dt: number)
---@overload fun(dt: number, callback: function)
function system.scrollList(dt, size, callback)
  if type(size) == 'function' then size, callback = ui.availableSpace(), size end
  ui.offsetCursorX(padding)
  ui.childWindow('scrollList', size - vec2(padding * 2, 0), function ()
    ui.offsetCursorY(40)
    callback(dt)
    ui.offsetCursorY(40)
    ui.pushClipRectFullScreen()
    system.scrolling(dt, -padding)
    ui.popClipRect()
  end)
end

---Adds fading out for the top bit of a scrolling list.
function system.scrollFadeTop()
  ui.drawRectFilledMultiColor(vec2(0, ui.getScrollY()), vec2(ui.windowWidth(), ui.getScrollY() + 8),
    system.bgColor, system.bgColor, rgbm.new(system.bgColor.rgb, 0), rgbm.new(system.bgColor.rgb, 0))
end

---Draws contact icon. Default size: 40.
function system.contactIcon(carIndex, driverName, size)
  size = size or 40
  local c = ui.getCursor()
  local firstLetter = (driverName or ac.getDriverName(carIndex) or ''):match('[A-Za-z]')
  local themeName = 'car'..tostring(carIndex)..'::special::theme'
  if ui.imageSize(themeName).x == 0 then
    ui.drawCircleFilled(c + size / 2, size / 2, rgbm.colors.black, 24)
  else
    ui.drawImageRounded(themeName, c, c + size, 20)
  end
  ui.dwriteTextAligned(firstLetter and firstLetter:upper() or '?', 30 * size / 40, ui.Alignment.Center, ui.Alignment.Center, vec2(size + 1, size - 2))
end

---Changes wallpaper, re-saves given image locally (image can be a canvas).
function system.setWallpaper(image)
  local customFilename = __dirname..'/res/_custom_background.jpg'
  ui.setAsynchronousImagesLoading(false)
  ui.unloadImage(customFilename)
  ui.ExtraCanvas(ui.imageSize(image)):update(function () ui.drawImage(image, 0, ui.windowSize()) end):save(customFilename)
  settings.background = customFilename
  backgroundOverride = image
  ui.setAsynchronousImagesLoading(true)
end

----------------------------------------------------------------------------
-- Main update function (which can change dynamically to alter behaviour) --
----------------------------------------------------------------------------

local function checkCompatibility()
  if size.y < 320 or size.x < 640 then
    return string.format('Display is too small: %d×%d\nFor system to function, resolution should be at least 640×320',
      size.y, size.x)
  end
  if size.y > 800 or size.x > 1280 then
    return string.format('Display is too large: %d×%d\nFor system to function, resolution should not be larger than 1280×800',
      size.y, size.x)
  end
  if size.x < size.y * 4/3 then
    return string.format('Display is too narrow: %d×%d (%.2f)\nFor system to function, aspect ratio should be at least 4:3 (1.33)',
      size.y, size.x, size.x / size.y)
  end
  if car.year < 2015 and not ac.configValues({aftermarketComponent = false}).aftermarketComponent then
    return string.format('Car is too old to have this system as a factory-installed component (this OS was released in 2015, car was made in %d)\nIf you are adding it as an aftermarket component, add “aftermarketComponent=1” to the config', car.year)
  end
end

local allowScreenshotsCache
local function allowScreenshots()
  if allowScreenshotsCache == nil then
    allowScreenshotsCache = ac.INIConfig.cspModule(ac.CSPModuleID.SmallTweaks):get('MISCELLANEOUS', 'ANDROID_AUTO_TAKE_SCREENSHOT', false) or false
  end
  return allowScreenshotsCache
end

local function actualUpdate(dt)
  ui.setAsynchronousImagesLoading(true)
  touchscreen.update(appNext ~= appCurrent, dt)

  if serviceDelay > 0 then
    serviceDelay = serviceDelay - dt
  else
    serviceDelay = 0.5
    for i = 1, #services do
      appRunning = services[i]
      services[i].service(0.5)
    end
  end

  local space = ui.availableSpace()
  space.y = space.y - system.bottomBarHeight

  local popupStoppedInput
  if #popups > 0 then
    popupStoppedInput = touchscreen.stopInput()
  end

  fullscreenNext = false
  transparentTopBarNext = false
  if previousAppsTransition < 0.5 then
    if appNext ~= appCurrent then
      appTransition = appTransition + dt * 4
      if appTransition >= 1 then
        if appCurrent then onAppClose(appCurrent) end
        appCurrent = appNext
        appStatus = false
        drawApp(appCurrent, space, dt, 0)
      else
        drawApp(appCurrent, space, dt, appTransitionBack and appTransition or -appTransition)
        drawApp(appNext, space, dt, appTransitionBack and appTransition - 1 or 1 - appTransition)
      end
    else
      drawApp(appCurrent, space, dt, 0)
    end
  end
  fullscreenTransition = math.applyLag(fullscreenTransition, fullscreenNext and 1 or 0, 0.8, dt)
  topBarColor.mult = math.applyLag(topBarColor.mult, transparentTopBarNext and 0 or 0.5, 0.8, dt)

  if #popups > 0 and drawPopups(space, popupStoppedInput, dt) then popupStoppedInput = nil end
  if ac.isSkippingFrame() then return end

  ui.pushFont(ui.Font.Main)
  drawNotifications(space, dt)
  drawPreviousApps(space, dt)
  drawTopBar(space, 1 - fullscreenTransition)
  drawBottomBar(space, dt)
  drawPopupNotification(space, dt)
  ui.popFont()

  if popupStoppedInput then
    popupStoppedInput()
  end

  touchscreen.keyboard()

  if car.gas > 0.9 and car.brake > 0.9 and car.handbrake > 0.9 and screenshotTime <= 0 and allowScreenshots() then
    system.lastScreenshot = ui.ExtraCanvas(ui.windowSize())
    system.lastScreenshot:update(function ()
      ui.drawImage('dynamic::android_auto', 0, ui.availableSpace(),
        ac.currentDisplayPosition() / ac.currentDisplayTextureResolution(),
        (ac.currentDisplayPosition() + ac.currentDisplaySize()) / ac.currentDisplayTextureResolution())
    end)
    if #system.screenshots >= 9 then
      table.remove(system.screenshots, 1)
    end
    table.insert(system.screenshots, system.lastScreenshot)
    screenshotTime = 1
  end
  if screenshotTime > 0 then
    touchscreen.boostFrameRate()
    ui.setCursor(0)
    ui.childWindow('screenshot', ui.windowSize(), function ()
      local pad = (1 - math.saturate(screenshotTime * 1.8 - 0.8) ^ 2) * 0.35
      local off = (1 - screenshotTime) ^ 2
      local offset = vec2(-pad * ui.windowWidth() + 40, (ui.windowHeight() - 40) * off)
      ui.drawRectFilled(ui.windowSize() * pad + offset - 8, ui.windowSize() * (1 - pad) + offset + 8, system.bgColor, 28)
      ui.drawImageRounded(system.lastScreenshot, ui.windowSize() * pad + offset, ui.windowSize() * (1 - pad) + offset, 20)
      ui.drawRectFilled(0, ui.windowSize(), rgbm(1, 1, 1, math.saturate(screenshotTime * 3 - 2)))
    end)
    if screenshotTime > 0.452 then
      screenshotTime = screenshotTime - dt * math.lerpInvSat(screenshotTime, 0.45, 0.55)
    elseif car.gas < 0.8 or car.brake < 0.8 then
      screenshotTime = screenshotTime - dt * math.lerpInvSat(screenshotTime, 0.455, 0.35)
    end
  end
end

-- If screen does not have right dimensions, `update()` would just draw a warning.
local compatibilityError = checkCompatibility()
if compatibilityError then
  ac.warn(compatibilityError)
  function system.update(dt)
    ui.drawRectFilled(0, ui.windowSize(), rgbm.colors.black)
    ui.offsetCursor(20)
    ui.textWrapped(compatibilityError)
  end
  return
end

if ac.configValues({alignmentTest = false}).alignmentTest then
  function system.update(dt)
    ui.drawRectFilled(0, ui.windowSize(), rgbm.colors.blue)
    for i = 1, 9 do
      ui.drawLine(vec2(0, ui.windowHeight() * i / 10), vec2(ui.windowWidth(), ui.windowHeight() * i / 10), rgbm.colors.white, 2)
    end
    for i = 1, 19 do
      ui.drawLine(vec2(ui.windowWidth() * i / 20, 0), vec2(ui.windowWidth() * i / 20, ui.windowHeight()), rgbm.colors.white, 2)
    end
  end
  return
end

local function addCarApp(id)
  -- require('..\\..\\..\\..\\content\\cars\\ks_porsche_panamera\\extension\\car_info\\test')
  -- if table.some(apps, function (item) return item.id == id end) then return end
  -- local zip = io.load('%s/%s/extension/%s.zip' % {ac.getFolder(ac.FolderID.ContentCars), car:id(), id})
  -- io.extractFromZipAsync('%s/%s/extension/%s.zip' % {ac.getFolder(ac.FolderID.ContentCars), car:id(), id}, __dirname..'/apps/__car_'..id, nil, function (err)
  --   ac.warn(err)
  -- end)
  -- local manifest = ac.INIConfig.parse(io.loadFromZip(zip, 'manifest.ini') or '', ac.INIFormat.Extended)
  -- local name = manifest:get('ABOUT', 'NAME', ''):trim()
  -- if name == '' then return end
  -- local appID = '__car_'..id
  -- local iconData, scriptMain, scriptStatus, scriptService, scriptIcon = io.loadFromZip(zip, 'icon.png'), io.loadFromZip(zip, 'app.lua'), io.loadFromZip(zip, 'status.lua'), io.loadFromZip(zip, 'service.lua'), io.loadFromZip(zip, 'icon.lua')
  -- local app = {
  --   id = appID,
  --   name = name,
  --   displays = manifest:get('SCRIPTABLE_DISPLAY', 'DISPLAY', ac.INIConfig.OptionalList),
  --   dynamicTextures = manifest:get('DYNAMIC_TEXTURE', 'RENDERING_CAMERA', ac.INIConfig.OptionalList),
  --   icon = iconData and ui.decodeImage(iconData) or ui.Icons.AppWindow,
  --   main = scriptMain and {scriptMain},
  --   status = scriptStatus and {scriptStatus},
  --   statusPriority = manifest:get('STATUS', 'BASE_PRIORITY', 0),
  --   notificationPriority = manifest:get('NOTIFICATIONS', 'PRIORITY', 0),
  -- }
  -- appRunning = app
  -- if scriptService then
  --   local suc, ret = pcall(loadstring, scriptService)
  --   if not suc then
  --     ac.log('App '..appID..' is not available: '..ret)
  --     return
  --   end
  --   app.service = ret
  -- end
  -- ac.log('Car app added: '..appID)
  -- if scriptIcon then
  --   local o, s = pcall(loadstring, scriptIcon)
  --   if o then o, s = pcall(s) end
  --   if o then app.dynamicIcon = s end
  -- end
  -- if app.service and app.service ~= true then
  --   services[#services + 1] = app
  -- end
  -- if app.displays then
  --   table.forEach(app.displays, function (d) ac.setDynamicTextureShift(d, 0) end)
  -- end
  -- apps[#apps + 1] = app
  -- table.sort(apps, function (a, b) return a.name < b.name end)
end

-- Otherwise, at first `update()` would load list of apps and then load apps one by one to keep things running smooth.
local appsToAdd
function system.update(dt)
  ui.setAsynchronousImagesLoading(true)
  if appsToAdd == nil then
    appsToAdd = {}
    io.scanDir(io.relative('apps'), function (fileName, fileAttributes)
      if fileAttributes.isDirectory then
        appsToAdd[#appsToAdd + 1] = fileName
      end
    end)
  elseif #appsToAdd > 0 then
    system.addApp(appsToAdd[1], 'apps/'..appsToAdd[1]) 
    table.remove(appsToAdd, 1)
  else
    for _, v in ipairs(ac.configValues({ ExclusiveApp = {} }).ExclusiveApp) do
      io.loadAsync('%s/%s/extension/%s.zip' % {ac.getFolder(ac.FolderID.ContentCars), car:id(), v}, function (err, data)
        if not err and data then
          __util.native('_vaaa', data, v, __util.expectReply(function (err, dir)
            system.addApp(v, dir)
          end))
        end
      end)
    end

    system.update = actualUpdate
    -- system.openApp('wallpapers')
    -- system.openApp('gallery')
    -- system.openApp('radio') 
    -- system.openApp('music')
    -- system.openApp('youtube')
    -- system.openApp('web')
    -- system.openApp('test_dials')
  end

  ui.drawRectFilled(0, ui.windowSize(), rgbm.colors.black)
  ui.setCursor(ui.windowSize() / 2 - 30)
  touchscreen.loading(60) 
end
