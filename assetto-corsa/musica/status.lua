-- Píldora de la barra de abajo mientras suena Música: icono, anterior, reproducir/pausa y siguiente.
local iconBgColor = rgbm(0, 0, 0, 1)

return function (dt)
  system.statusIcon(system.appIcon(), iconBgColor)
  local np = MusicaAC and MusicaAC.np
  local clicked = false
  if system.statusButton(ui.Icons.Back, 34) then
    MusicaAC.cmd('prev')
    clicked = true
  end
  if system.statusButton(np and np.p and ui.Icons.Pause or ui.Icons.Play, 34) then
    MusicaAC.cmd('toggle')
    clicked = true
  end
  if system.statusButton(ui.Icons.Next, 34) then
    MusicaAC.cmd('next')
    clicked = true
  end
  return not clicked and 'openonclick' or nil
end
