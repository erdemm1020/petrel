  // La page entière : requêtes mesurées, stockage, sources, aides visuelles.

  const network = () =>
    [...performance.getEntriesByType('navigation'), ...performance.getEntriesByType('resource')]
      .slice(-600)
      .map((e) => {
        const span = (a, b) => (e[b] && e[a] ? Math.max(0, Math.round(e[b] - e[a])) : 0);
        return {
          url: cut(e.name, 2000),
          type: e.entryType === 'navigation' ? 'document' : e.initiatorType,
          status: e.responseStatus || 0,
          size: e.transferSize || e.encodedBodySize || 0,
          decoded: e.decodedBodySize || 0,
          protocol: e.nextHopProtocol || '',
          start: Math.round(e.startTime),
          time: Math.round(e.duration),
          timing: {
            dns: span('domainLookupStart', 'domainLookupEnd'),
            connexion: span('connectStart', 'connectEnd'),
            TLS: span('secureConnectionStart', 'connectEnd'),
            attente: span('requestStart', 'responseStart'),
            réception: span('responseStart', 'responseEnd'),
          },
        };
      });

  // ——— Stockage ———

  const area = (name) => (name === 'session' ? sessionStorage : localStorage);
  const storage = (name) => {
    const store = area(name);
    return Object.keys(store)
      .sort()
      .slice(0, 500)
      .map((key) => [key, cut(store.getItem(key) ?? '', 5000)]);
  };

  const once = (request) =>
    new Promise((resolve, reject) => {
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => reject(request.error);
    });
  const printable = (value) => {
    try {
      return cut(typeof value === 'string' ? value : (JSON.stringify(value) ?? String(value)), 2000);
    } catch {
      return String(value);
    }
  };

  const databases = async () => {
    const list = [];
    for (const { name } of (await indexedDB.databases?.()) || []) {
      const db = await once(indexedDB.open(name));
      const stores = [];
      for (const store of [...db.objectStoreNames].slice(0, 40)) {
        const table = db.transaction(store, 'readonly').objectStore(store);
        const [count, keys, values] = await Promise.all([
          once(table.count()),
          once(table.getAllKeys(null, 50)),
          once(table.getAll(null, 50)),
        ]);
        stores.push({ store, count, records: keys.map((key, i) => [printable(key), printable(values[i])]) });
      }
      db.close();
      list.push({ name, version: db.version, stores });
    }
    return list;
  };

  const cacheStorage = async () => {
    const list = [];
    for (const name of await caches.keys()) {
      const requests = await (await caches.open(name)).keys();
      list.push({ name, count: requests.length, urls: requests.slice(0, 200).map((r) => cut(r.url, 600)) });
    }
    return list;
  };

  const workers = async () =>
    ((await navigator.serviceWorker?.getRegistrations()) || []).map((r) => ({
      scope: r.scope,
      script: (r.active || r.waiting || r.installing)?.scriptURL || '',
    }));

  // ——— Sources ———

  const sources = () => {
    const list = [{ kind: 'html', name: 'Document', url: location.href, inline: -1 }];
    [...document.scripts].forEach((script, i) => {
      const data = /json|template/.test(script.type);
      list.push(
        script.src
          ? { kind: 'js', name: script.src, url: script.src, inline: null }
          : { kind: data ? 'json' : 'js', name: `script en ligne ${i + 1}`, url: '', inline: i },
      );
    });
    [...document.styleSheets].forEach((sheet, i) => {
      if (ownSheets.has(sheet)) return;
      list.push(
        sheet.href
          ? { kind: 'css', name: sheet.href, url: sheet.href, inline: null }
          : { kind: 'css', name: `style en ligne ${i + 1}`, url: '', inline: i },
      );
    });
    return list;
  };

  const MAX_SOURCE = 2000000;
  const source = async ({ kind, url, inline }) => {
    if (inline === -1) return cut('<!doctype html>\n' + document.documentElement.outerHTML, MAX_SOURCE);
    if (inline !== null && inline !== undefined) {
      if (kind !== 'css') return document.scripts[inline]?.textContent ?? null;
      const sheet = document.styleSheets[inline];
      return sheet?.ownerNode?.textContent || [...(sheet?.cssRules || [])].map((r) => r.cssText).join('\n');
    }
    try {
      const response = await fetch(url, { cache: 'force-cache' });
      return cut(await response.text(), MAX_SOURCE);
    } catch {
      return null; // autre site sans autorisation : Petrel le lira lui-même
    }
  };

  // ——— Aides visuelles ———

  const aids = new Map(); // nom → comment l'enlever
  const addSheet = (css) => {
    const sheet = new CSSStyleSheet();
    sheet.replaceSync(css);
    ownSheets.add(sheet);
    document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
    return () => (document.adoptedStyleSheets = document.adoptedStyleSheets.filter((s) => s !== sheet));
  };
  const overlay = (css) => {
    const node = document.createElement('petrel-overlay');
    node.style.cssText = 'position:fixed;inset:0;z-index:2147483646;margin:0;padding:0;' + css;
    document.documentElement.appendChild(node);
    return node;
  };

  // Glisser sur la page mesure un rectangle.
  const ruler = () => {
    const pane = overlay('cursor:crosshair');
    const box = document.createElement('div');
    box.style.cssText = 'position:fixed;border:1px solid #f0f;background:rgba(255,0,255,.1);display:none';
    const tag = document.createElement('div');
    tag.style.cssText =
      'position:fixed;font:11px ui-monospace,monospace;background:#111;color:#fff;padding:2px 6px;border-radius:4px;display:none';
    pane.append(box, tag);
    let from = null;
    pane.onmousedown = (e) => {
      e.preventDefault();
      from = [e.clientX, e.clientY];
    };
    pane.onmouseup = () => (from = null);
    pane.onmousemove = (e) => {
      if (!from) return;
      const [x, y] = [Math.min(from[0], e.clientX), Math.min(from[1], e.clientY)];
      const [w, h] = [Math.abs(e.clientX - from[0]), Math.abs(e.clientY - from[1])];
      Object.assign(box.style, { display: 'block', left: x + 'px', top: y + 'px', width: w + 'px', height: h + 'px' });
      Object.assign(tag.style, { display: 'block', left: e.clientX + 12 + 'px', top: e.clientY + 12 + 'px' });
      tag.textContent = `${Math.round(w)} × ${Math.round(h)}`;
    };
    return () => pane.remove();
  };

  const makers = {
    contours: () => addSheet('* { outline: 1px solid rgba(255, 0, 128, .45) !important; outline-offset: -1px; }'),
    grille: () => {
      const node = overlay(
        'pointer-events:none;background-image:linear-gradient(rgba(70,150,255,.25) 1px,transparent 1px),' +
          'linear-gradient(90deg,rgba(70,150,255,.25) 1px,transparent 1px);background-size:8px 8px',
      );
      return () => node.remove();
    },
    regle: ruler,
    sanscss: () => {
      const off = [...document.styleSheets].filter((s) => !s.disabled && !ownSheets.has(s));
      for (const sheet of off) sheet.disabled = true;
      return () => off.forEach((sheet) => (sheet.disabled = false));
    },
    edition: () => {
      const before = document.designMode;
      document.designMode = 'on';
      return () => (document.designMode = before);
    },
    images: () => addSheet('img:not([alt]), img[alt=""] { outline: 3px dashed #ff3b30 !important; }'),
  };

  const aid = ({ name, on }) => {
    aids.get(name)?.();
    aids.delete(name);
    if (on && makers[name]) aids.set(name, makers[name]());
    return true;
  };

  Object.assign(api, {
    network,
    storage,
    storageSet: ({ name, key, value }) => {
      area(name).setItem(key, value);
      return true;
    },
    storageRemove: ({ name, key }) => {
      area(name).removeItem(key);
      return true;
    },
    storageClear: (name) => {
      area(name).clear();
      return true;
    },
    databases,
    cacheStorage,
    workers,
    cacheDelete: (name) => caches.delete(name),
    databaseDelete: (name) => {
      indexedDB.deleteDatabase(name);
      return true;
    },
    sources,
    source,
    aid,
    // Fermeture de l'inspecteur : la page retrouve son aspect.
    cleanup: () => {
      for (const remove of aids.values()) remove();
      aids.clear();
      unhighlight();
      return true;
    },
  });
