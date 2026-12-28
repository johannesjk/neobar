// Passes the active YouTube Music page on to NeoBar's helper, and commands back.
const HOST = 'io.github.johannesjk.neobar.ytmusic';
const ORIGIN = 'https://music.youtube.com';

const pages = new Map(); // Port -> { playing, order }
let current = null;
let starts = 0;
let helper = null;

chrome.runtime.onConnect.addListener((port) => {
  if (port.sender?.id !== chrome.runtime.id || port.sender.origin !== ORIGIN) {
    port.disconnect();
    return;
  }
  pages.set(port, { playing: false, order: 0 });
  port.onMessage.addListener((message) => {
    const page = pages.get(port);
    if (message.type === 'state') {
      const playing = message.state === 'playing';
      if (playing && !page.playing) page.order = ++starts;
      page.playing = playing;
      if (choosePage()) return; // The new page is asked for everything anyway.
    }
    if (port === current) connectHelper()?.postMessage(message);
  });
  port.onDisconnect.addListener(() => {
    pages.delete(port);
    choosePage();
  });
});

// A playing page beats a paused one; otherwise the last one started wins.
function choosePage() {
  let best = null;
  for (const [port, page] of pages) {
    const other = pages.get(best);
    if (!other || page.playing > other.playing
        || (page.playing === other.playing && page.order > other.order)) best = port;
  }
  if (best === current) return false;
  current = best;
  if (current) {
    current.postMessage({ type: 'sync' });
  } else {
    helper?.disconnect(); // Ends the helper process.
    helper = null;
  }
  return true;
}

// Tried again on the next change if the helper is missing; there is no retry timer.
function connectHelper() {
  if (helper) return helper;
  const port = chrome.runtime.connectNative(HOST);
  helper = port;
  port.onMessage.addListener((message) => {
    if (message.type === 'sync' || message.type === 'command') current?.postMessage(message);
  });
  port.onDisconnect.addListener(() => {
    void chrome.runtime.lastError; // Read it, or Chrome lists it as an error.
    if (helper === port) helper = null;
  });
  return helper;
}
