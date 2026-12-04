--[[ Servicio de la app Música (se ejecuta cada medio segundo aunque la app no esté en pantalla).
  Pregunta a la web qué suena y lo deja en `MusicaAC.np` para la pantalla principal, la píldora de
  la barra y el cuadro de instrumentos. La web solo existe después de abrir la app una vez. ]]

MusicaAC = MusicaAC or {}
MusicaAC.np = MusicaAC.np or nil
MusicaAC.npAt = MusicaAC.npAt or 0

local ASK = [[(function(){try{if(!window.AC)return;var t=(typeof App!=='undefined')&&App.current;
if(!t){AC.send('np',{t:''});return}
AC.send('np',{t:t.title||'',a:t.artist||'',c:t.cover||'',p:!!App.state.playing,
cur:(typeof Player!=='undefined'&&Player.time())||0,dur:(typeof Player!=='undefined'&&Player.duration())||t.dur||0})}catch(e){}})()]]

local COMMANDS = {
  toggle = 'App.toggle()',
  next = 'App.next()',
  prev = 'App.prev()',
}

function MusicaAC.cmd(name)
  local p = MusicaAC.page
  if p and COMMANDS[name] then
    p:execute('try{'..COMMANDS[name]..'}catch(e){}')
    MusicaAC.askSoon = true
  end
end

local wait = 0
local function update(dt)
  local p = MusicaAC.page
  if not p then return end
  wait = wait - dt
  if wait <= 0 or MusicaAC.askSoon then
    wait, MusicaAC.askSoon = 1, false
    p:execute(ASK)
  end
  local np = MusicaAC.np
  local fresh = np and np.t and np.t ~= '' and os.preciseClock() - MusicaAC.npAt < 6
  -- con música sonando, su píldora sale en la barra de abajo
  system.setStatusPriority(fresh and np.p and 3 or 0)
  -- para el cuadro de instrumentos: «Canción · Artista», con «⏸ » delante si está en pausa
  ac.store('.musica.np', fresh and ((np.p and '' or '⏸ ')..np.t..' · '..tostring(np.a or '')) or '')
end

-- un fallo aquí no debe tumbar todo el Android Auto
return function (dt)
  local ok, err = pcall(update, dt)
  if not ok then ac.log('Música (servicio): '..tostring(err)) end
end
