// Reads the current song on music.youtube.com and reports it when something changes.
(() => {
  const ARTWORK_SIZE = 120;
  let port = null;
  let media = null;
  let sent = null; // Last reported state
  let artwork = { key: null, jpeg: null };
  let settleTimer = 0;
  let checkTimer = 0;

  const seconds = (value) => (Number.isFinite(value) ? value : null);

  // Position and duration of the song itself, see page.js.
  function time() {
    let answer = null;
    const listen = (event) => { answer = event.detail; };
    document.addEventListener('neobar-answer', listen, { once: true });
    document.dispatchEvent(new Event('neobar-ask')); // Answered before this returns.
    document.removeEventListener('neobar-answer', listen);
    let now = null;
    try { now = JSON.parse(answer); } catch { /* Same as no answer. */ }
    if (now?.isAd) return { duration: null, position: null }; // Nobody can seek in it.
    const position = now ? now.position : media.currentTime, duration = now ? now.duration : media.duration;
    return { duration: seconds(duration) || null, position: media.readyState > 0 ? seconds(position) : null };
  }

  function read() {
    const metadata = navigator.mediaSession.metadata;
    media ??= document.querySelector('video, audio');
    if (!metadata?.title || !media) return { type: 'state', state: 'stopped' };
    return {
      type: 'state',
      state: media.paused ? 'paused' : 'playing',
      title: metadata.title.slice(0, 300),
      artist: metadata.artist.slice(0, 300),
      ...time(),
    };
  }

  // True if NeoBar could work the new state out from the last one.
  function isKnown(state, now) {
    if (!sent) return false;
    const old = sent.state;
    if (['state', 'title', 'artist', 'duration'].some((key) => old[key] !== state[key])) return false;
    if (old.position == null || state.position == null) return old.position === state.position;
    const passed = old.state === 'playing' ? (now - sent.at) / 1000 : 0;
    return Math.abs(old.position + passed - state.position) < 0.75;
  }

  function report(force = false) {
    clearTimeout(settleTimer);
    const state = read();
    // Between two songs the player looks paused. Only report that if it stays that way.
    if (!force && state.state === 'paused' && (media.ended || media.readyState === 0)) {
      settleTimer = setTimeout(report, 1000, true);
      return;
    }
    // Stay silent until something is played for the first time.
    if (!port && state.state !== 'playing') return;
    if (!port && !connect()) return;
    const now = performance.now();
    if (force || !isKnown(state, now)) {
      sent = { state, at: now };
      port.postMessage(state);
    }
    if (state.state !== 'stopped') reportArtwork(state, force);
    checkAtEnd(state);
  }

  // The next song, or the same one again, may start without any event. One look right after the end is enough.
  function checkAtEnd({ state, duration, position }) {
    clearTimeout(checkTimer);
    if (state !== 'playing' || duration == null || position == null) return;
    const rest = (duration - position) / (media.playbackRate || 1);
    checkTimer = setTimeout(report, rest > 0.3 ? rest * 1000 + 700 : 5000);
  }

  function connect() {
    try {
      port = chrome.runtime.connect({ name: 'player' });
    } catch {
      return false; // The extension was removed or updated; this page needs a reload.
    }
    sent = null;
    artwork.key = null;
    port.onMessage.addListener((message) => {
      if (message.type === 'sync') report(true);
      if (message.type === 'command') run(message.command, message.position);
    });
    port.onDisconnect.addListener(() => { port = null; });
    return true;
  }

  // The page has loaded the cover already, so this normally comes from Chrome's cache.
  async function reportArtwork({ title, artist }, force) {
    const url = pickArtwork(navigator.mediaSession.metadata?.artwork ?? []);
    const key = JSON.stringify([title, artist, url]);
    if (artwork.key === key) {
      if (force && artwork.jpeg) port.postMessage({ type: 'artwork', title, artist, jpeg: artwork.jpeg });
      return;
    }
    const current = (artwork = { key, jpeg: null });
    if (!url) return;
    try {
      const jpeg = await shrink(url);
      if (artwork !== current) return; // The song changed in the meantime.
      current.jpeg = jpeg;
      port?.postMessage({ type: 'artwork', title, artist, jpeg });
    } catch {
      // No cover is fine.
    }
  }

  function pickArtwork(images) {
    const sized = images
      .filter((image) => image.src.startsWith('https://'))
      .map((image) => ({ src: image.src, size: Math.min(...(image.sizes || '0').split(' ')[0].split('x').map(Number)) || 0 }))
      .sort((a, b) => a.size - b.size);
    return (sized.find((image) => image.size >= ARTWORK_SIZE) ?? sized.at(-1))?.src;
  }

  async function shrink(url) {
    const response = await fetch(url, { cache: 'force-cache', credentials: 'omit' });
    if (!response.ok) throw new Error('No cover');
    const bitmap = await createImageBitmap(await response.blob());
    const side = Math.min(bitmap.width, bitmap.height);
    const canvas = new OffscreenCanvas(ARTWORK_SIZE, ARTWORK_SIZE);
    canvas.getContext('2d').drawImage(
      bitmap, (bitmap.width - side) / 2, (bitmap.height - side) / 2, side, side,
      0, 0, ARTWORK_SIZE, ARTWORK_SIZE);
    bitmap.close();
    const jpeg = await canvas.convertToBlob({ type: 'image/jpeg', quality: 0.85 });
    return btoa(String.fromCharCode(...new Uint8Array(await jpeg.arrayBuffer())));
  }

  // Prefers what the page registered for media keys, then falls back to its buttons.
  function run(command, position) {
    const press = (action, fallback) => {
      const event = new CustomEvent('neobar-command', { detail: action, cancelable: true });
      if (document.dispatchEvent(event)) fallback();
    };
    const click = (selector) => document.querySelector(`ytmusic-player-bar ${selector}`)?.click();
    if (command === 'playPause' && media) {
      if (media.paused) press('play', () => media.play());
      else press('pause', () => media.pause());
    }
    if (command === 'seek' && media && Number.isFinite(position)) {
      const place = Math.max(0, Math.min(position, time().duration ?? position));
      press(`seekto:${place}`, () => { media.currentTime = place; });
    }
    if (command === 'next') press('nexttrack', () => click('.next-button'));
    if (command === 'previous') press('previoustrack', () => click('.previous-button'));
  }

  function onMedia(event) {
    if (!(event.target instanceof HTMLMediaElement)) return;
    if (event.type === 'play') media = event.target;
    if (event.target !== media) return;
    report();
  }

  // Media events do not bubble, but they can be captured.
  for (const type of ['play', 'playing', 'pause', 'seeked', 'durationchange', 'ended']) {
    document.addEventListener(type, onMedia, true);
  }
  document.addEventListener('neobar-metadata', () => {
    report();
    // The time may still be that of the song before.
    setTimeout(report, 800);
  });
})();
