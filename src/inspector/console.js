// Recopie la console et les requêtes de la page vers l'inspecteur. Injecté seulement quand il est ouvert.
(() => {
  // Inspecteur fermé : la page suivante n'est pas touchée.
  if (!window.webkit?.messageHandlers?.petrelConsole) return;
  window.__petrelQuiet = false;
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
  const post = (level, text) => {
    if (window.__petrelQuiet) return;
    try {
      window.webkit.messageHandlers.petrelConsole.postMessage({ level, text });
    } catch {
      // l'inspecteur est fermé
    }
  };
  const send = (level, parts) => post(level, parts.map((p) => format(p)).join(' ').slice(0, 20000));

  for (const level of ['log', 'info', 'warn', 'error', 'debug']) {
    const original = console[level].bind(console);
    console[level] = (...args) => {
      send(level, args);
      original(...args);
    };
  }
  // En capture : les ressources qui échouent (image, script…) ne remontent pas jusqu'à la fenêtre.
  addEventListener(
    'error',
    (e) => {
      const source = e.target !== window && (e.target?.src || e.target?.href);
      if (source) send('error', [`Échec du chargement : ${source}`]);
      else if (e.message !== undefined) send('error', [`${e.message} (${e.filename}:${e.lineno})`]);
    },
    true,
  );
  addEventListener('unhandledrejection', (e) => send('error', ['Promesse rejetée :', e.reason]));

  // Requêtes faites par la page : méthode, statut, en-têtes et début de la réponse.
  const BODY = 20000;
  const report = (entry) => post('net', JSON.stringify(entry));
  const absolute = (url) => new URL(url, location.href).href;

  const readBody = async (response) => {
    const type = response.headers.get('content-type') || '';
    if (!/json|text|xml|javascript/.test(type) || type.includes('event-stream') || !response.body) return null;
    const reader = response.clone().body.getReader();
    const decoder = new TextDecoder();
    let text = '';
    while (text.length < BODY) {
      const { done, value } = await reader.read();
      if (done) break;
      text += decoder.decode(value, { stream: true });
    }
    reader.cancel().catch(() => {});
    return text.slice(0, BODY);
  };

  const originalFetch = window.fetch;
  window.fetch = function (input, init) {
    const promise = originalFetch.apply(this, arguments);
    if (window.__petrelQuiet) return promise;
    let request;
    try {
      request = {
        type: 'fetch',
        url: absolute(input?.url ?? input),
        method: String(init?.method ?? input?.method ?? 'GET').toUpperCase(),
        start: Math.round(performance.now()),
      };
    } catch {
      return promise;
    }
    const elapsed = () => Math.round(performance.now() - request.start);
    return promise.then(
      (response) => {
        const time = elapsed();
        readBody(response)
          .catch(() => null)
          .then((body) =>
            report({ ...request, time, status: response.status, headers: [...response.headers], body }),
          );
        return response;
      },
      (error) => {
        report({ ...request, time: elapsed(), status: 0, error: String(error) });
        throw error;
      },
    );
  };

  const { open, send: sendRequest } = XMLHttpRequest.prototype;
  const requests = new WeakMap();
  XMLHttpRequest.prototype.open = function (method, url) {
    try {
      requests.set(this, { type: 'xmlhttprequest', method: String(method).toUpperCase(), url: absolute(url) });
    } catch {
      // adresse illisible : open lèvera sa propre erreur
    }
    return open.apply(this, arguments);
  };
  XMLHttpRequest.prototype.send = function () {
    const request = requests.get(this);
    if (request && !window.__petrelQuiet) {
      const start = Math.round(performance.now());
      this.addEventListener(
        'loadend',
        () => {
          const readable = this.responseType === '' || this.responseType === 'text';
          const headers = this.getAllResponseHeaders()
            .trim()
            .split(/\r?\n/)
            .filter(Boolean)
            .map((line) => {
              const colon = line.indexOf(':');
              return [line.slice(0, colon), line.slice(colon + 1).trim()];
            });
          report({
            ...request,
            start,
            time: Math.round(performance.now() - start),
            status: this.status,
            headers,
            body: readable ? this.responseText.slice(0, BODY) : null,
          });
        },
        { once: true },
      );
    }
    return sendRequest.apply(this, arguments);
  };
})();
