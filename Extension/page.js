// Runs inside the page. The browser has no event for "metadata changed" and no way to
// call the page's media key handlers, so this passes both on. It sends nothing itself.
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

  document.addEventListener('neobar-command', (event) => {
    const handler = handlers.get(event.detail);
    if (!handler) return;
    event.preventDefault(); // Tells content.js that the command was handled.
    handler({ action: event.detail });
  });
})();
