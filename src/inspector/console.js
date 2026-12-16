// Recopie la console de la page vers l'inspecteur. Injecté seulement quand l'inspecteur est ouvert.
(() => {
  if (window.__petrelConsole) return;
  window.__petrelConsole = true;
  const format = (value, depth = 0) => {
    try {
      if (typeof value === 'string') return depth ? JSON.stringify(value) : value;
      if (value instanceof Error) return `${value.name}: ${value.message}\n${value.stack || ''}`.trim();
      if (value instanceof Element) return `<${value.localName}${value.id ? ' #' + value.id : ''}>`;
      if (typeof value === 'function') return `ƒ ${value.name || '(anonyme)'}()`;
      if (value && typeof value === 'object') {
        if (depth > 2) return Array.isArray(value) ? '[…]' : '{…}';
        const items = Array.isArray(value)
          ? value.slice(0, 100).map((v) => format(v, depth + 1))
          : Object.keys(value).slice(0, 100).map((k) => `${k}: ${format(value[k], depth + 1)}`);
        return Array.isArray(value) ? `[${items.join(', ')}]` : `{${items.join(', ')}}`;
      }
      return String(value);
    } catch {
      return '(illisible)';
    }
  };
  const send = (level, parts) => {
    try {
      window.webkit.messageHandlers.petrelConsole.postMessage({
        level,
        text: parts.map((p) => format(p)).join(' ').slice(0, 20000),
      });
    } catch {
      // l'inspecteur est fermé
    }
  };
  for (const level of ['log', 'info', 'warn', 'error', 'debug']) {
    const original = console[level].bind(console);
    console[level] = (...args) => {
      send(level, args);
      original(...args);
    };
  }
  addEventListener('error', (e) => send('error', [`${e.message} (${e.filename}:${e.lineno})`]));
  addEventListener('unhandledrejection', (e) => send('error', ['Promesse rejetée :', e.reason]));
})();
