// Passes the active YouTube or YouTube Music page on to NeoBar's helper, and commands back.
const HOST = 'io.github.johannesjk.neobar.ytmusic';
const ORIGINS = ['https://music.youtube.com', 'https://www.youtube.com'];
const RANKS = { playing: 2, paused: 1 };

const pages = new Map(); // Port -> { rank, order }
let current = null;
let starts = 0;
let helper = null;

chrome.runtime.onConnect.addListener((port) => {
  if (port.sender?.id !== chrome.runtime.id || !ORIGINS.includes(port.sender.origin)) {
    port.disconnect();
    return;
  }
  pages.set(port, { rank: 0, order: 0 });
  port.onMessage.addListener((message) => {
    const page = pages.get(port);
    if (message.type === 'state') {
      const rank = RANKS[message.state] ?? 0;
      if (rank === RANKS.playing && page.rank !== rank) page.order = ++starts;
      page.rank = rank;
      if (choosePage()) return; // The new page is asked for everything anyway.
    }
    if (port === current) connectHelper()?.postMessage(message);
  });
  port.onDisconnect.addListener(() => {
    pages.delete(port);
    choosePage();
  });
});

// A playing page beats a paused one, and that one a page without a song; otherwise the last one started wins.
function choosePage() {
  let best = null;
  for (const [port, page] of pages) {
    const other = pages.get(best);
    if (!other || page.rank > other.rank || (page.rank === other.rank && page.order > other.order)) best = port;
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
