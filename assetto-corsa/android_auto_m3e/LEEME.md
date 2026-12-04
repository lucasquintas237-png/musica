# Android Auto con estilo actual + Material 3 Expressive (solo BMW M135)

Copia del Android Auto de Custom Shaders Patch (`extension/lua/cars/android_auto`) con otro aspecto.
Solo la usa el BMW; los demás coches siguen con el original.

Qué cambia (archivo `system.lua`):
- Pantalla principal como la de Android Auto (Coolwalk): el mapa del navegador de CSP en una tarjeta
  grande a la izquierda, y a la derecha una tarjeta con lo que suena (portada, título, progreso y
  botones; primero la web Música, si no, lo que diga Windows) y otra con el tiempo. El botón de abajo
  a la izquierda alterna entre la pantalla principal y la lista de apps.
- Barra de abajo en el orden de la guía de Google: botón de apps (rejilla de 3×3 puntos),
  las 3 últimas apps abiertas, la píldora de lo que suena, notificaciones con globo de número,
  y a la derecha hora, cobertura y batería. Ya no hay barra de arriba, como en el Android Auto actual.
- Colores del tema oscuro de Google Material 3, iconos redondos, tarjetas con esquinas de 24–28 px,
  y al pulsar, el botón de apps pasa de círculo a cuadrado redondeado.

## Instalar

1. Copia la carpeta `assettocorsa/extension/lua/cars/android_auto` entera como
   `assettocorsa/extension/lua/cars/android_auto_m3e`.
2. Sustituye en ella `system.lua` y `config.ini` por los de esta carpeta
   (`config.ini` solo cambia `SCRIPT = android_auto_m3e/script.lua`).
3. En `content/cars/exmods_bmw_m135_25/extension/ext_config.ini` cambia
   `[INCLUDE: android_auto/config.ini]` por `[INCLUDE: android_auto_m3e/config.ini]`.

Para volver al original, deshaz el paso 3.

Las apps nuevas (como `musica`) van en `android_auto_m3e/apps` para que salgan en el BMW.
