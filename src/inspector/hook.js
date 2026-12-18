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
  let indent = 0;
  // « %s », « %d », « %o » remplacés ; « %c » (mise en forme) avalé.
  const substitute = (parts) => {
    if (typeof parts[0] !== 'string' || !parts[0].includes('%')) return parts;
    const rest = parts.slice(1);
    const first = parts[0].replace(/%([sdifoOc%])/g, (match, code) => {
      if (code === '%') return '%';
      if (!rest.length) return match;
      const value = rest.shift();
      if (code === 'c') return '';
      if (code === 'd' || code === 'i') return String(parseInt(value, 10));
      if (code === 'f') return String(Number(value));
      return format(value);
    });
    return [first, ...rest];
  };
  const send = (level, parts) => {
    const text = substitute(parts).map((p) => format(p)).join(' ');
    post(level, ('  '.repeat(indent) + text).slice(0, 20000));
  };

  const originals = {};
  const wrap = (name, then) => {
    const original = (originals[name] = console[name]?.bind(console) || (() => {}));
    console[name] = (...args) => {
      then(args);
      original(...args);
    };
  };
  for (const level of ['log', 'info', 'warn', 'error', 'debug']) wrap(level, (args) => send(level, args));
  wrap('dir', (args) => send('log', [args[0]]));
  wrap('trace', (args) => send('log', ['Trace :', ...args, '\n' + (new Error().stack || '')]));
  wrap('assert', ([ok, ...args]) => ok || send('error', ['Assertion fausse :', ...args]));
  wrap('group', (args) => {
    send('log', ['▾', ...(args.length ? args : ['groupe'])]);
    indent++;
  });
  wrap('groupCollapsed', (args) => {
    send('log', ['▾', ...(args.length ? args : ['groupe'])]);
    indent++;
  });
  wrap('groupEnd', () => (indent = Math.max(0, indent - 1)));
  const counters = new Map();
  wrap('count', ([label = 'default']) => {
    counters.set(label, (counters.get(label) || 0) + 1);
    send('log', [`${label} : ${counters.get(label)}`]);
  });
  wrap('countReset', ([label = 'default']) => counters.delete(label));
  const timers = new Map();
  const elapsedSince = (label) =>
    timers.has(label) ? `${label} : ${(performance.now() - timers.get(label)).toFixed(1)} ms` : `${label} : chrono inconnu`;
  wrap('time', ([label = 'default']) => timers.set(label, performance.now()));
  wrap('timeLog', ([label = 'default', ...args]) => send('log', [elapsedSince(label), ...args]));
  wrap('timeEnd', ([label = 'default']) => {
    send('log', [elapsedSince(label)]);
    timers.delete(label);
  });
  wrap('table', ([data, wanted]) => {
    if (!data || typeof data !== 'object') return send('log', [data]);
    const rows = Object.entries(data).slice(0, 200);
    const columns = [];
    for (const [, value] of rows) {
      const keys = value && typeof value === 'object' ? Object.keys(value) : ['valeur'];
      for (const key of keys) if (!columns.includes(key) && columns.length < 20) columns.push(key);
    }
    const shown = Array.isArray(wanted) ? columns.filter((c) => wanted.includes(c)) : columns;
    const cell = (value) => format(value, 1).slice(0, 200);
    post('table', JSON.stringify({
      columns: shown,
      rows: rows.map(([index, value]) => [
        index,
        ...shown.map((c) => (value && typeof value === 'object' ? (c in value ? cell(value[c]) : '') : cell(value))),
      ]),
    }));
  });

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
  let serial = 0;
  const sent = (body) => {
    if (body == null) return null;
    if (typeof body === 'string') return body.slice(0, BODY);
    if (body instanceof URLSearchParams) return body.toString().slice(0, BODY);
    if (body instanceof FormData) return new URLSearchParams([...body].map(([k, v]) => [k, typeof v === 'string' ? v : v.name])).toString();
    return `(${body.constructor?.name || 'binaire'}, ${body.size ?? body.byteLength ?? '?'} octets)`;
  };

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
        sent: [...new Headers(init?.headers ?? input?.headers ?? {})],
        payload: sent(init?.body),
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

  const { open, send: sendRequest, setRequestHeader } = XMLHttpRequest.prototype;
  const requests = new WeakMap();
  XMLHttpRequest.prototype.setRequestHeader = function (name, value) {
    requests.get(this)?.sent.push([String(name), String(value)]);
    return setRequestHeader.apply(this, arguments);
  };
  XMLHttpRequest.prototype.open = function (method, url) {
    try {
      requests.set(this, { type: 'xmlhttprequest', method: String(method).toUpperCase(), url: absolute(url), sent: [] });
    } catch {
      // adresse illisible : open lèvera sa propre erreur
    }
    return open.apply(this, arguments);
  };
  XMLHttpRequest.prototype.send = function (body) {
    const request = requests.get(this);
    if (request && !window.__petrelQuiet) {
      request.payload = sent(body);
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

  // Connexions qui durent : WebSocket et EventSource, avec leurs messages.
  const frame = (channel, direction, data) =>
    report({ channel, frame: [direction, typeof data === 'string' ? data.slice(0, 2000) : sent(data)] });
  const live = (type, url) => {
    const channel = `${type}-${++serial}`;
    report({ channel, type, url, method: 'GET', status: 101, start: Math.round(performance.now()), time: 0 });
    return channel;
  };
  const Socket = window.WebSocket;
  if (Socket) {
    window.WebSocket = class WebSocket extends Socket {
      constructor(url, protocols) {
        super(url, protocols);
        if (window.__petrelQuiet) return;
        const channel = live('websocket', this.url);
        this.__petrelChannel = channel;
        this.addEventListener('message', (e) => frame(channel, '↓', e.data));
        this.addEventListener('close', (e) => frame(channel, '✕', `fermé (${e.code})`));
      }
      send(data) {
        if (this.__petrelChannel) frame(this.__petrelChannel, '↑', data);
        return super.send(data);
      }
    };
  }
  const Source = window.EventSource;
  if (Source) {
    window.EventSource = class EventSource extends Source {
      constructor(url, options) {
        super(url, options);
        if (window.__petrelQuiet) return;
        const channel = live('eventsource', this.url);
        this.addEventListener('message', (e) => frame(channel, '↓', e.data));
      }
    };
  }
  const beacon = navigator.sendBeacon?.bind(navigator);
  if (beacon) {
    navigator.sendBeacon = (url, data) => {
      const ok = beacon(url, data);
      try {
        report({ type: 'beacon', url: absolute(url), method: 'POST', status: 0, start: Math.round(performance.now()),
                 time: 0, payload: sent(data) });
      } catch {
        // adresse illisible
      }
      return ok;
    };
  }
})();
