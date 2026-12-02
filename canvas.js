'use strict';
/* canvas.js — fondo de vídeo del reproductor (como el «Canvas» de Spotify): un trozo de 10 s del
   videoclip de la canción, en bucle, sin sonido y desenfocado, detrás de la portada y de todo.
   Es un reproductor de YouTube más (el oficial, silenciado): solo funciona con el reproductor
   abierto y la pestaña visible; si pausas la música se queda quieto en ese fotograma. */
const Canvas = (() => {
  const LEN = 10;                     // segundos del trozo
  const W = 480, H = 270;             // el vídeo se pide pequeño (gasta menos datos) y se amplía: con el desenfoque no se nota
  let host, frame, yt = null, ready = false;
  let want = '', loaded = '', start = 0, bad = new Set(), forTrack = null, lookupTok = 0, shown = false;

  const on = () => !IN_AC && store.get('settings', {}).canvas !== false;
  const open = () => $('#player').classList.contains('open') && document.visibilityState === 'visible';

  function build() {
    host = document.createElement('div');
    host.className = 'p-canvas';
    host.setAttribute('aria-hidden', 'true');
    frame = document.createElement('div');
    frame.className = 'pc-frame';
    const d = document.createElement('div');
    frame.appendChild(d);
    host.appendChild(frame);
    $('#player .pbg').after(host);
    fit();
    addEventListener('resize', fit);
    yt = new YT.Player(d, {
      width: W, height: H,
      playerVars: { autoplay: 1, mute: 1, controls: 0, disablekb: 1, playsinline: 1, rel: 0, fs: 0, iv_load_policy: 3, origin: location.origin },
      events: {
        onReady: () => { ready = true; yt.mute(); sync(); },
        onStateChange: e => {
          if (e.data === 0) { try { yt.seekTo(start, true); yt.playVideo(); } catch (_) {} }
          if (e.data === 1) {
            // el videoclip puede durar menos que la canción: el trozo se mueve para que quepa
            const d = yt.getDuration() || 0;
            if (d > 0 && start + LEN > d) { start = Math.max(0, Math.floor(Math.min(d * 0.4, d - LEN - 1))); yt.seekTo(start, true); }
            setTimeout(() => show(true), 1200);   // espera a que pasen el fotograma negro y el rótulo inicial
          }
        },
        onError: () => { bad.add(loaded); loaded = ''; show(false); }   // no se puede insertar: sin fondo
      }
    });
  }
  // tapa toda la pantalla (como background-size: cover) con un poco de margen para el desenfoque
  function fit() {
    if (!frame) return;
    const s = Math.max(innerWidth / W, innerHeight / H) * 1.12;
    frame.style.transform = `translate(-50%, -50%) scale(${s})`;
  }
  function show(v) {
    if (v && !(want && want === loaded)) v = false;
    if (shown === v) return;
    shown = v;
    host && host.classList.toggle('on', v);
    $('#player').classList.toggle('has-canvas', v);
  }

  // dónde empieza el trozo: hacia el 40 % de la canción (suele pillar el estribillo)
  const startFor = t => { const d = +t.dur || 0; return d >= 60 ? Math.floor(d * 0.4) : 0; };

  async function lookup(t) {
    const tok = ++lookupTok;
    forTrack = t; want = '';
    show(false);
    const id = await YTM.videoVersion(t).catch(() => '');
    if (tok !== lookupTok) return;
    want = id && !bad.has(id) ? id : '';
    start = startFor(t);
    sync();
  }

  function sync() {
    const t = App.current;
    if (!on() || !t) { if (yt && ready && loaded) { try { yt.stopVideo(); } catch (_) {} loaded = ''; } return show(false); }
    if (t !== forTrack) return lookup(t);
    if (!want || !open()) {                              // sin vídeo, o el reproductor cerrado: quieto
      if (yt && ready && loaded) try { yt.pauseVideo(); } catch (_) {}
      show(false);                                       // al volver a abrir aparece cuando ya se mueve
      return;
    }
    if (!yt) { if (window.YT && YT.Player) build(); return; }
    if (!ready) return;
    if (loaded !== want) {
      loaded = want; show(false);
      try { yt.loadVideoById({ videoId: want, startSeconds: start }); yt.mute(); } catch (_) {}
      return;
    }
    let st = -1, cur = 0;
    try { st = yt.getPlayerState(); cur = yt.getCurrentTime() || 0; } catch (_) {}
    /* En pausa el vídeo no se pausa (YouTube pondría su botón de «play» en medio): va a cámara
       lenta, que parece casi quieto. Si de todos modos queda pausado, se vuelve a poner en marcha. */
    const rate = App.state.playing ? 1 : 0.25;
    try { if (yt.getPlaybackRate() !== rate) yt.setPlaybackRate(rate); } catch (_) {}
    if (st === 3) host.classList.add('dip');             // cargando: sin la ruedecita de YouTube a la vista
    else if (st === 1 && !(cur >= start + LEN - 0.35)) host.classList.remove('dip');
    if (st !== 1 && st !== 3) try { yt.playVideo(); } catch (_) {}
    // bucle: al pasar los 10 s vuelve al principio del trozo, con un fundido corto para que no salte
    if (cur >= start + LEN - 0.35) host.classList.add('dip');
    if (cur >= start + LEN || cur < start - 1) { try { yt.seekTo(start, true); } catch (_) {} setTimeout(() => host.classList.remove('dip'), 300); }
  }

  setInterval(sync, 150);
  document.addEventListener('visibilitychange', sync);
  return { sync };
})();
