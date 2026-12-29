// Reads the current video on www.youtube.com and reports it when something changes.
(() => {
  const PLAYERS = '#movie_player, #shorts-player';
  const HEAT_POINTS = 100;
  let port = null;
  let media = null;
  let sent = null; // Last reported state
  let details = ''; // Last reported chapters and curve
  let artwork = { id: null, jpeg: null };
  let settleTimer = 0;
  let checkTimer = 0;
  let curveAskedFor = null; // Video
  let captionsButton = null;

  const seconds = (value) => (Number.isFinite(value) ? value : null);

  function ask() {
    let answer = null;
    const listen = (event) => { answer = event.detail; };
    document.addEventListener('neobar-answer', listen, { once: true });
    document.dispatchEvent(new Event('neobar-ask')); // Answered before this returns.
    document.removeEventListener('neobar-answer', listen);
    try { return JSON.parse(answer); } catch { return null; }
  }

  // Leaving a video ends it, unless it goes on in the small player.
  function isOnPage() {
    return /^\/(watch|live|shorts)\b/.test(location.pathname)
      || !!document.querySelector('ytd-app[miniplayer-is-active], ytd-miniplayer[active]');
  }

  function read() {
    const page = media?.isConnected ? ask() : null;
    if (!page?.title || (media.paused && !isOnPage())) return { state: { type: 'state', site: 'youtube', state: 'stopped' } };
    const isAd = !!media.closest(PLAYERS)?.classList.contains('ad-showing');
    const isLive = page.isLive || media.duration === Infinity;
    return { page, state: {
      type: 'state',
      site: 'youtube',
      id: page.id,
      state: media.paused ? 'paused' : 'playing',
      title: isAd ? 'Werbung' : page.title,
      artist: isAd ? '' : page.author,
      duration: isAd || isLive ? null : seconds(page.duration ?? media.duration) || null,
      position: isAd || isLive || media.readyState === 0 ? null : seconds(page.position ?? media.currentTime),
      rate: media.playbackRate,
      captions: isAd ? null : page.captions,
      isLive,
      isFullscreen: !!document.fullscreenElement && document.visibilityState === 'visible',
    } };
  }

  // True if NeoBar could work the new state out from the last one.
  function isKnown(state, now) {
    if (!sent) return false;
    const old = sent.state;
    if (Object.keys(state).some((key) => key !== 'position' && old[key] !== state[key])) return false;
    if (old.position == null || state.position == null) return old.position === state.position;
    const passed = old.state === 'playing' ? (now - sent.at) / 1000 * old.rate : 0;
    return Math.abs(old.position + passed - state.position) < 0.75;
  }

  function report(force = false) {
    clearTimeout(settleTimer);
    const { page, state } = read();
    // Between two videos the player looks paused. Only report that if it stays that way.
    if (!force && state.state === 'paused' && (media.ended || media.readyState === 0)) {
      settleTimer = setTimeout(report, 1000, true);
      return;
    }
    // Stay silent until something is played for the first time.
    if (!port && state.state !== 'playing') return;
    if (!port && !connect()) return;
    const now = performance.now();
    // After an ad NeoBar has forgotten what belongs to the video.
    const isNew = force || sent?.state.title !== state.title;
    if (force || !isKnown(state, now)) {
      sent = { state, at: now };
      port.postMessage(state);
    }
    checkAtEnd(state);
    if (state.state === 'stopped' || !state.artist) return;
    watchCaptions();
    reportDetails(page, state, isNew);
    reportArtwork(state, isNew);
  }

  // The next video, or the same one again, may start without any event. One look right after the end is enough.
  function checkAtEnd({ state, duration, position, rate }) {
    clearTimeout(checkTimer);
    if (state !== 'playing' || duration == null || position == null) return;
    const rest = (duration - position) / (rate || 1);
    checkTimer = setTimeout(report, rest > 0.3 ? rest * 1000 + 700 : 5000);
  }

  function connect() {
    try {
      port = chrome.runtime.connect({ name: 'player' });
    } catch {
      return false; // The extension was removed or updated; this page needs a reload.
    }
    sent = null;
    details = '';
    artwork = { id: null, jpeg: null };
    port.onMessage.addListener((message) => {
      if (message.type === 'sync') report(true);
      if (message.type === 'command') run(message);
    });
    port.onDisconnect.addListener(() => { port = null; });
    return true;
  }

  // MARK: Chapters and the most watched parts

  function reportDetails(page, { title, artist }, force) {
    const message = { type: 'details', title, artist, chapters: page.chapters, heat: heat() };
    const text = JSON.stringify(message);
    if (force || text !== details) {
      details = text;
      port.postMessage(message);
    }
    // The page draws the curve a little later than it starts the video.
    if (!message.heat.length && curveAskedFor !== page.id) {
      curveAskedFor = page.id;
      setTimeout(() => { if (port) report(); }, 4000);
    }
  }

  // The curve above YouTube's own progress bar, one drawing per chapter, as 100 values from 0 to 1.
  function heat() {
    const parts = [...(media.closest(PLAYERS)?.querySelectorAll('.ytp-heat-map-chapter') ?? [])].map((part) => ({
      left: parseFloat(part.style.left) || 0,
      width: parseFloat(part.style.width) || 0,
      path: part.querySelector('.ytp-modern-heat-map')?.getAttribute('d') ?? '',
    }));
    const full = Math.max(0, ...parts.map((part) => part.left + part.width));
    if (!full) return [];
    const points = parts.flatMap(({ left, width, path }) => path.split('C').slice(1, 400).map((curve) => {
      const [x, y] = curve.trim().split(/[\s,]+/).slice(-2).map(Number);
      return [(left + (x / 1000) * width) / full, Math.min(1, Math.max(0, 1 - y / 100))];
    })).filter(([x, y]) => Number.isFinite(x) && Number.isFinite(y)).sort((a, b) => a[0] - b[0]);
    if (points.length < 10) return [];
    let i = 0;
    return Array.from({ length: HEAT_POINTS }, (_, n) => {
      const at = n / (HEAT_POINTS - 1);
      while (i < points.length - 2 && points[i + 1][0] < at) i += 1;
      const [[x0, y0], [x1, y1]] = [points[i], points[i + 1]];
      const part = x1 > x0 ? Math.min(1, Math.max(0, (at - x0) / (x1 - x0))) : 0;
      return Math.round((y0 + (y1 - y0) * part) * 100) / 100;
    });
  }

  // MARK: Pictures

  async function load(url) {
    if (!url.startsWith('https://i.ytimg.com/')) throw new Error('Not a picture of YouTube');
    const get = (cache) => fetch(url, { cache, credentials: 'omit' });
    // The page's own copy in the cache may be one that scripts must not read.
    const response = await get('force-cache').catch(() => get('reload'));
    if (!response.ok) throw new Error('No picture');
    return createImageBitmap(await response.blob());
  }

  async function jpeg(bitmap, x, y, width, height) {
    const canvas = new OffscreenCanvas(120, 68);
    canvas.getContext('2d').drawImage(bitmap, x, y, width, height, 0, 0, 120, 68);
    const blob = await canvas.convertToBlob({ type: 'image/jpeg', quality: 0.8 });
    return btoa(String.fromCharCode(...new Uint8Array(await blob.arrayBuffer())));
  }

  async function reportArtwork({ id, title, artist }, force) {
    if (artwork.id === id) {
      if (force && artwork.jpeg) port.postMessage({ type: 'artwork', title, artist, jpeg: artwork.jpeg });
      return;
    }
    const current = (artwork = { id, jpeg: null });
    try {
      const bitmap = await load(`https://i.ytimg.com/vi/${encodeURIComponent(id)}/mqdefault.jpg`);
      const picture = await jpeg(bitmap, 0, 0, bitmap.width, bitmap.height);
      bitmap.close();
      if (artwork !== current) return; // Another video by now.
      current.jpeg = picture;
      port?.postMessage({ type: 'artwork', title, artist, jpeg: picture });
    } catch {
      // No picture is fine.
    }
  }

  // The small pictures YouTube shows above its own progress bar: sheets with 25 or so each.
  const preview = { id: null, plan: null, sheets: new Map(), wanted: null, isBusy: false, last: -1, timer: 0 };

  function plan(spec, duration) {
    const [base, ...levels] = spec.split('|');
    const all = levels.map((level, index) => {
      const [width, height, count, columns, rows, interval, name, sigh] = level.split('#');
      return { index, width: +width, height: +height, count: +count, columns: +columns, rows: +rows, interval: +interval / 1000, name, sigh };
    });
    const best = all.find((level) => level.width >= 120) ?? all.at(-1);
    if (!best?.count || !best.columns || !best.rows) return null;
    return { ...best, interval: best.interval || duration / best.count,
      url: (sheet) => `${base.replace('$L', best.index).replace('$N', best.name.replace('$M', sheet))}&sigh=${best.sigh}` };
  }

  // While pictures load, only the latest place counts.
  async function showPreview(position) {
    preview.wanted = position;
    if (preview.isBusy) return;
    preview.isBusy = true;
    clearTimeout(preview.timer);
    try {
      const page = ask();
      if (!page?.storyboard) return;
      if (preview.id !== page.id) {
        forgetSheets();
        preview.id = page.id;
        preview.plan = plan(page.storyboard, page.duration ?? media.duration);
      }
      const pictures = preview.plan;
      while (pictures && preview.wanted != null) {
        const place = preview.wanted;
        preview.wanted = null;
        const tile = Math.min(pictures.count - 1, Math.max(0, Math.floor(place / pictures.interval)));
        if (tile === preview.last) continue;
        const each = pictures.columns * pictures.rows, sheet = Math.floor(tile / each), rest = tile % each;
        if (!preview.sheets.has(sheet)) {
          preview.sheets.set(sheet, await load(pictures.url(sheet)));
          if (preview.sheets.size > 4) {
            const [oldest, bitmap] = preview.sheets.entries().next().value;
            bitmap.close();
            preview.sheets.delete(oldest);
          }
        }
        const picture = await jpeg(preview.sheets.get(sheet), (rest % pictures.columns) * pictures.width,
          Math.floor(rest / pictures.columns) * pictures.height, pictures.width, pictures.height);
        preview.last = tile;
        port?.postMessage({ type: 'preview', position: place, jpeg: picture });
      }
    } catch {
      // Dragging works without pictures too.
    } finally {
      preview.isBusy = false;
      preview.timer = setTimeout(forgetSheets, 20000);
    }
  }

  function forgetSheets() {
    preview.sheets.forEach((bitmap) => bitmap.close());
    preview.sheets.clear();
    preview.id = null;
    preview.last = -1;
  }

  // MARK: Commands

  function run({ command, position, rate }) {
    const act = (action) => document.dispatchEvent(new CustomEvent('neobar-do', { detail: action }));
    if (!media) return;
    if (command === 'playPause') act(media.paused ? 'play' : 'pause');
    if (command === 'seek' && Number.isFinite(position)) {
      preview.last = -1;
      act(`seek:${Math.max(0, Math.min(position, seconds(ask()?.duration) ?? position))}`);
    }
    if (command === 'captions') { act('captions'); report(); }
    if (command === 'rate' && rate >= 0.25 && rate <= 2) act(`rate:${rate}`);
    if (command === 'preview' && Number.isFinite(position)) showPreview(position);
  }

  // MARK: Changes

  // Subtitles switched on the page or with the keyboard. There is no event for it.
  const captionsChange = new MutationObserver(() => report());
  function watchCaptions() {
    const button = media.closest(PLAYERS)?.querySelector('.ytp-subtitles-button') ?? null;
    if (button === captionsButton) return;
    captionsChange.disconnect();
    captionsButton = button;
    if (button) captionsChange.observe(button, { attributeFilter: ['aria-pressed'] });
  }

  function onMedia(event) {
    // Small previews on the start page are videos too.
    if (!(event.target instanceof HTMLMediaElement) || !event.target.closest(PLAYERS)) return;
    if (event.type === 'play' || event.type === 'playing') media = event.target;
    if (event.target === media) report();
  }

  // Media events do not bubble, but they can be captured.
  for (const type of ['play', 'playing', 'pause', 'seeked', 'durationchange', 'ratechange', 'ended']) {
    document.addEventListener(type, onMedia, true);
  }
  for (const type of ['fullscreenchange', 'visibilitychange', 'yt-navigate-finish', 'yt-page-data-updated']) {
    document.addEventListener(type, () => { if (media) report(); });
  }
})();
