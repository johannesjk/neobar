// Runs inside the page. The browser has no event for "metadata changed" and no way to
// call the page's media key handlers, so this passes both on. It sends nothing itself.
//
// It also asks the player for the time. The media element cannot tell: to play without a gap the player
// puts the next song into the same element, whose time then runs on across songs.
(() => {
  const proto = MediaSession.prototype;
  const metadata = Object.getOwnPropertyDescriptor(proto, 'metadata');
  Object.defineProperty(proto, 'metadata', {
    ...metadata,
    set(value) {
      metadata.set.call(this, value);
      document.dispatchEvent(new Event('neobar-metadata'));
    },
  });

  const handlers = new Map();
  const setActionHandler = proto.setActionHandler;
  proto.setActionHandler = function (action, handler) {
    setActionHandler.call(this, action, handler);
    handlers.set(action, handler);
  };

  const player = () => document.querySelector('#movie_player');

  document.addEventListener('neobar-ask', () => {
    let detail = null;
    try {
      const { current, duration, allowSeeking } = player().getProgressState();
      detail = JSON.stringify({ position: current, duration, isAd: allowSeeking === false });
    } catch {
      // No player yet, or a different one.
    }
    document.dispatchEvent(new CustomEvent('neobar-answer', { detail }));
  });

  document.addEventListener('neobar-command', (event) => {
    const [action, place] = String(event.detail).split(':');
    if (action === 'seekto') {
      try {
        player().seekTo(Number(place), true);
        event.preventDefault();
        return;
      } catch {
        // The handler below may still know how.
      }
    }
    const handler = handlers.get(action);
    if (!handler) return;
    event.preventDefault(); // Tells content.js that the command was handled.
    handler(place === undefined ? { action } : { action, seekTime: Number(place), fastSeek: false });
  });
})();
