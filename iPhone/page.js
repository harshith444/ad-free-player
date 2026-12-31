// Runs inside the hidden YouTube Music page, before the page's own code.
(() => {
  const tell = (t, more) => { try { webkit.messageHandlers.player.postMessage(Object.assign({ t }, more)) } catch (e) {} };

  // 1. Keep playing when the app is in the background: the page stops the song when it thinks it is hidden.
  const fixed = (k, v) => Object.defineProperty(Document.prototype, k, { get: () => v, configurable: true });
  fixed('hidden', false); fixed('visibilityState', 'visible'); fixed('webkitHidden', false); fixed('webkitVisibilityState', 'visible');
  const mute = e => { if (e.target === document || e.target === window) e.stopImmediatePropagation() };
  for (const n of ['visibilitychange', 'webkitvisibilitychange', 'pagehide', 'freeze', 'blur']) {
    window.addEventListener(n, mute, true); document.addEventListener(n, mute, true);
  }

  // 2. Take the ads out of what YouTube sends for each song.
  let removed = 0;
  const clean = o => {
    if (o && typeof o === 'object') {
      for (const k of ['adPlacements', 'adSlots', 'playerAds']) if (k in o) { delete o[k]; removed++ }
      if (o.playerResponse) clean(o.playerResponse);
    }
    return o;
  };
  const parse = JSON.parse;
  JSON.parse = function () { return clean(parse.apply(this, arguments)) };
  const json = Response.prototype.json;
  Response.prototype.json = function () { return json.apply(this, arguments).then(clean) };
  let first; Object.defineProperty(window, 'ytInitialPlayerResponse', { get: () => first, set: v => { first = clean(v) }, configurable: true });

  // 3. Nothing makes a sound until the app asks for a song.
  const quiet = !!window.AFPquiet;   // for the health check: everything plays, nothing is heard
  let want = false, cur = null, next = null, pending = null, last = 0, startAt = 0;
  const play = HTMLMediaElement.prototype.play;
  HTMLMediaElement.prototype.play = function () {
    return want ? play.apply(this, arguments) : Promise.reject(new DOMException('waiting for the app', 'NotAllowedError'));
  };

  // 4. The lock screen, car and headphone buttons talk to the app, not to the page.
  const ms = navigator.mediaSession, P = window.MediaSession && MediaSession.prototype;
  let setMeta = () => {}, handle = () => {}, where = () => {};
  if (ms && P) {
    const m = Object.getOwnPropertyDescriptor(P, 'metadata');
    setMeta = v => m.set.call(ms, v);
    handle = P.setActionHandler.bind(ms);
    where = P.setPositionState ? P.setPositionState.bind(ms) : where;
    Object.defineProperty(P, 'metadata', { get: () => null, set: () => {}, configurable: true });
    P.setActionHandler = () => {}; P.setPositionState = () => {};
  }
  const player = () => { const p = document.querySelector('#movie_player'); return p && p.loadVideoById ? p : null };
  const video = () => document.querySelector('video');

  const start = (id, at) => {
    want = true; cur = id; startAt = Date.now();
    const p = player();
    if (!p) { pending = [id, at]; return }
    pending = null;
    p.loadVideoById(id, at || 0);
    if (quiet) { if (p.mute) p.mute(); return }
    if (p.isMuted && p.isMuted()) p.unMute();
    if (p.setVolume) p.setVolume(100);
  };
  const AFP = window.AFP = {
    start,
    next: id => { next = id },
    pause: () => { want = false; const p = player(); if (p) p.pauseVideo(); const v = video(); if (v) v.pause() },
    resume: () => { want = true; const p = player(); if (p) p.playVideo(); const v = video(); if (v && v.paused) v.play().catch(() => {}) },
    seek: t => { const p = player(); if (p) p.seekTo(t, true) },
    about: (title, artist, art) => setMeta(new MediaMetadata({ title, artist, album: 'Hell NO', artwork: art ? [{ src: art, sizes: '512x512', type: 'image/jpeg' }] : [] })),
  };
  // iOS forgets buttons that were set before there was a player, and then shows "10 seconds" instead of
  // next and previous. So they are set again whenever a song starts.
  const buttons = () => {
    for (const [n, c] of [['play', 'play'], ['pause', 'pause'], ['nexttrack', 'next'], ['previoustrack', 'previous']]) handle(n, () => tell('cmd', { c }));
    try { handle('seekto', d => tell('cmd', { c: 'seek', at: d.seekTime })) } catch (e) {}
  };
  buttons();

  const report = force => {
    const now = Date.now(); if (!force && now - last < 900) return; last = now;
    const v = video(), p = player(); if (!v || !p || !cur) return;
    const id = (p.getVideoData && p.getVideoData() || {}).video_id;
    const ad = p.classList.contains('ad-showing');
    if (ad) { v.muted = true; if (isFinite(v.duration)) v.currentTime = v.duration } else if (quiet) v.muted = true; else if (v.muted) v.muted = false;
    const dur = isFinite(v.duration) ? v.duration : 0;
    if (dur) try { where({ duration: dur, position: Math.min(v.currentTime, dur), playbackRate: 1 }) } catch (e) {}
    tell('tick', { id, time: v.currentTime, dur, paused: v.paused, want, ad, removed });
  };
  const own = (n, f) => window.addEventListener(n, e => { if (e.target instanceof HTMLMediaElement) f(e) }, true);
  // The page picks its own next song when one ends, so the app's next song starts just before that.
  const finish = () => {
    const id = next; next = null;
    if (id) start(id, 0);
    tell('ended', { next: id });
  };
  const playingId = () => { const p = player(); return p && p.getVideoData && (p.getVideoData() || {}).video_id };
  own('timeupdate', e => {
    const v = e.target;
    if (want && next && v.duration > 20 && v.duration - v.currentTime < 0.4 && playingId() === cur) finish(); else report(false);
  });
  own('pause', () => report(true));
  own('playing', e => { buttons(); if (quiet) e.target.muted = true; if (!want) e.target.pause(); report(true) });
  own('ended', e => {
    e.stopImmediatePropagation();
    if (want && playingId() === cur && Date.now() - startAt > 3000) finish();
  });

  // The page is ready once its player exists. "Continue listening?" boxes get a yes.
  let ready = false;
  setInterval(() => {
    const p = player();
    if (p && !ready) { ready = true; tell('ready') }
    if (p && pending) start(pending[0], pending[1]);
    // The page went off to a song of its own: bring it back.
    if (want && cur && !pending && Date.now() - startAt > 2000) {
      const id = playingId();
      if (id && id !== cur) { tell('astray', { id }); start(cur, 0) }
    }
    if (want) { const b = document.querySelector('ytmusic-you-there-renderer button'); if (b && b.offsetParent) b.click() }
  }, 250);
})();
