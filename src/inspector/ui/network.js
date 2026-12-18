// Onglet « Réseau » : requêtes mesurées par le navigateur, complétées par ce que la page dit des siennes.
let resources = [];
let requests = []; // fetch, XHR, connexions vus par la page : méthode, statut, en-têtes, réponse
const channels = new Map(); // WebSocket et EventSource : leurs messages arrivent un à un
let kind = 'all';
let sorting = null; // [colonne, sens]
let shownRequest = null;
let keepNetwork = false;
let scheduled = false;

const fetched = (entry) => ['fetch', 'xmlhttprequest', 'beacon'].includes(entry.type);
const isLive = (entry) => entry.type === 'websocket' || entry.type === 'eventsource';
const failed = (entry) => entry.status >= 400 || !!entry.error;
const ends = (entry, pattern) => pattern.test(entry.url.split(/[?#]/)[0]);
const kinds = {
  all: () => true,
  fetch: fetched,
  doc: (e) => e.type === 'document' || e.type === 'iframe' || e.type === 'frame',
  script: (e) => e.type === 'script',
  css: (e) => e.type === 'css' || ends(e, /\.css$/i),
  img: (e) => e.type === 'img' || e.type === 'image' || ends(e, /\.(png|jpe?g|gif|webp|svg|ico|avif)$/i),
  font: (e) => ends(e, /\.(woff2?|ttf|otf|eot)$/i),
  media: (e) => e.type === 'video' || e.type === 'audio' || ends(e, /\.(mp4|webm|mp3|m4a|ogg|wav|m3u8|ts)$/i),
  ws: isLive,
  failed,
};

// Une mesure du navigateur et ce que la page a dit de la même requête ne font qu'une ligne.
const merged = () => {
  const pool = [...requests];
  const list = resources.map((resource) => {
    if (!['fetch', 'xmlhttprequest'].includes(resource.type)) return resource;
    const at = pool.findIndex((r) => r.url.slice(0, 2000) === resource.url.replace(/…$/, ''));
    if (at < 0) return resource;
    const [seen] = pool.splice(at, 1);
    return { ...resource, ...seen, size: resource.size, start: resource.start, time: seen.time || resource.time };
  });
  return [...list, ...pool];
};

// ——— Détail d'une requête ———

const shellQuote = (text) => `'${String(text).replaceAll("'", "'\\''")}'`;
const sentOf = (entry) => ({
  method: entry.method || 'GET',
  headers: Object.fromEntries(entry.sent || []),
  ...(entry.payload != null && !/^\(.*octets\)$/.test(entry.payload) ? { body: entry.payload } : {}),
});
const curl = (entry) => {
  const { method, headers, body } = sentOf(entry);
  const parts = [`curl ${shellQuote(entry.url)}`];
  if (method !== 'GET') parts.push(`-X ${shellQuote(method)}`);
  for (const [name, value] of Object.entries(headers)) parts.push(`-H ${shellQuote(`${name}: ${value}`)}`);
  if (body != null) parts.push(`--data-raw ${shellQuote(body)}`);
  return parts.join(' \\\n  ');
};
const asFetch = (entry) => `fetch(${JSON.stringify(entry.url)}, ${JSON.stringify(sentOf(entry), null, 2)})`;

const prettyBody = (text) => {
  try {
    return JSON.stringify(JSON.parse(text), null, 2);
  } catch {
    return text; // pas du JSON : tel quel
  }
};

const showRequest = (entry) => {
  const panel = $('netdetail');
  panel.textContent = '';
  panel.hidden = !entry;
  shownRequest = entry?.url ?? null;
  if (!entry) return;
  const bar = el('div', 'actions');
  const copier = (label, text) => {
    const node = button(label, () => copyText(text(), node));
    return node;
  };
  const replay = button('Rejouer', async () => {
    const result = await ask({ cmd: 'eval', src: `${asFetch(entry)}.then((r) => r.status)`, sel: null });
    flash(replay, result?.ok ? `Réponse ${result.text}` : 'Refusé');
    scheduleNetwork();
  });
  bar.append(
    copier('Adresse', () => entry.url),
    copier('cURL', () => curl(entry)),
    copier('fetch', () => asFetch(entry)),
    copier('Réponse', () => entry.body ?? ''),
    replay,
    button('Ouvrir', () => post({ cmd: 'open', url: entry.url })),
    button('Fermer', () => showRequest(null)),
  );
  panel.append(bar, el('h4', '', 'Requête'), el('div', 'pair', entry.url));
  pair(panel, 'méthode', entry.method || '—');
  pair(panel, 'statut', String(entry.error || entry.status || '—'));
  pair(panel, 'type', entry.type);
  if (entry.protocol) pair(panel, 'protocole', entry.protocol);
  pair(panel, 'transféré', size(entry.size));
  if (entry.decoded) pair(panel, 'décompressé', size(entry.decoded));
  const headers = (title, list) => {
    if (!list?.length) return;
    heading(panel, title);
    for (const [name, value] of list) pair(panel, name, value);
  };
  if (entry.timing && Object.values(entry.timing).some(Boolean)) {
    heading(panel, 'Temps');
    for (const [name, value] of Object.entries(entry.timing)) if (value) pair(panel, name, `${value} ms`);
  }
  headers('En-têtes envoyés', entry.sent);
  if (entry.payload != null) panel.append(el('h4', '', 'Corps envoyé'), el('pre', '', prettyBody(entry.payload)));
  headers('En-têtes de la réponse', entry.headers);
  if (entry.frames) {
    heading(panel, `Messages (${entry.frames.length})`);
    for (const [direction, data] of entry.frames) panel.append(el('div', 'pair', `${direction} ${data}`));
    return;
  }
  heading(panel, 'Réponse');
  if (entry.body == null) {
    panel.append(el('div', 'value', fetched(entry) ? 'Réponse non textuelle' : 'Disponible pour fetch et XHR seulement'));
  } else {
    panel.append(el('pre', '', prettyBody(entry.body)));
  }
};

// ——— Liste ———

const drawNetwork = () => {
  const list = merged();
  const needle = $('netsearch').value.toLowerCase();
  const shown = list.filter((e) => kinds[kind](e) && e.url.toLowerCase().includes(needle));
  if (sorting) {
    const [key, way] = sorting;
    shown.sort((a, b) => way * (typeof a[key] === 'string' ? a[key].localeCompare(b[key] ?? '') : (a[key] || 0) - (b[key] || 0)));
  }
  const end = Math.max(1, ...list.map((e) => (e.start || 0) + (e.time || 0)));
  const body = $('net');
  body.textContent = '';
  for (const entry of shown) {
    const row = el('tr', (failed(entry) ? 'failed ' : '') + (entry.url === shownRequest ? 'on' : ''));
    const url = el('td', '', entry.url);
    url.title = entry.url;
    const track = el('div', 'bar-track');
    const fill = el('div', 'bar-fill');
    fill.style.left = `${Math.min(((entry.start || 0) / end) * 100, 99)}%`;
    fill.style.width = `${((entry.time || 0) / end) * 100}%`;
    track.append(fill);
    const flow = el('td', 'flow');
    flow.append(track);
    row.append(
      el('td', 'narrow', entry.error ? 'échec' : entry.status || '—'),
      el('td', 'narrow', entry.method || ''),
      url,
      el('td', 'kind', entry.type),
      el('td', 'num', size(entry.size)),
      el('td', 'num', `${entry.time || 0} ms`),
      flow,
    );
    row.onclick = () => {
      for (const other of body.children) other.classList.toggle('on', other === row);
      showRequest(entry);
    };
    body.append(row);
  }
  const weight = shown.reduce((sum, e) => sum + (e.size || 0), 0);
  $('total').textContent = `${shown.length} requêtes · ${size(weight)}`;
};

const loadNetwork = async () => {
  const measured = (await agent('network')) || [];
  // « Garder » : les mesures des pages d'avant restent devant celles de la page en cours.
  resources = keepNetwork ? [...resources.filter((r) => r.old), ...measured] : measured;
  drawNetwork();
};

// La page enchaîne les requêtes : une seule relecture pour toute une salve.
function scheduleNetwork() {
  if (scheduled || tab !== 'network') return;
  scheduled = true;
  setTimeout(() => {
    scheduled = false;
    loadNetwork();
  }, 250);
}

const received = (text) => {
  try {
    const entry = JSON.parse(text);
    if (entry.frame) {
      const channel = channels.get(entry.channel);
      if (!channel || channel.frames.length >= 500) return;
      channel.frames.push([String(entry.frame[0]), String(entry.frame[1])]);
    } else {
      if (typeof entry.url !== 'string') return;
      if (isLive(entry)) {
        entry.frames = [];
        channels.set(entry.channel, entry);
      }
      requests.push(entry);
      if (requests.length > 500) requests.shift();
    }
    scheduleNetwork();
  } catch {
    // message forgé par la page
  }
};

const forget = () => {
  requests = [];
  resources = [];
  channels.clear();
  showRequest(null);
};

// Le format d'échange des outils réseau.
const har = () =>
  JSON.stringify(
    {
      log: {
        version: '1.2',
        creator: { name: 'Petrel', version: '1' },
        entries: merged().map((e) => ({
          startedDateTime: new Date(performance.timeOrigin + (e.start || 0)).toISOString(),
          time: e.time || 0,
          request: {
            method: e.method || 'GET', url: e.url, httpVersion: e.protocol || '', cookies: [], queryString: [],
            headers: (e.sent || []).map(([name, value]) => ({ name, value })), headersSize: -1, bodySize: -1,
            ...(e.payload != null ? { postData: { mimeType: '', text: e.payload } } : {}),
          },
          response: {
            status: e.status || 0, statusText: '', httpVersion: e.protocol || '', cookies: [], redirectURL: '',
            headers: (e.headers || []).map(([name, value]) => ({ name, value })), headersSize: -1,
            bodySize: e.size || -1,
            content: { size: e.decoded || e.size || 0, mimeType: '', ...(e.body != null ? { text: e.body } : {}) },
          },
          cache: {},
          timings: { send: 0, wait: e.timing?.attente || 0, receive: e.timing?.réception || 0 },
        })),
      },
    },
    null,
    2,
  );

choose('kind', (value) => {
  kind = value;
  drawNetwork();
});
$('netsearch').oninput = drawNetwork;
$('keepnet').onclick = () => $('keepnet').classList.toggle('on', (keepNetwork = !keepNetwork));
$('clearnet').onclick = () => {
  forget();
  drawNetwork();
};
$('har').onclick = () => saveFile('requetes.har', har(), $('har'));
for (const head of all('th[data-sort]')) {
  head.onclick = () => {
    const key = head.dataset.sort;
    // Croissant, puis décroissant, puis l'ordre d'arrivée.
    sorting = sorting?.[0] !== key ? [key, 1] : sorting[1] === 1 ? [key, -1] : null;
    drawNetwork();
  };
}

panels.network = {
  show: loadNetwork,
  refresh: loadNetwork,
  received,
  committed: () => {
    if (keepNetwork) resources = resources.map((r) => ({ ...r, old: true }));
    else forget();
  },
  page: () => tab === 'network' && loadNetwork(),
  reset: () => {
    forget();
    if (tab === 'network') loadNetwork();
  },
};
