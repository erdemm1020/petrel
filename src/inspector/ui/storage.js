// Onglet « Stockage » : ce que le site garde sur le Mac, à lire, modifier et effacer.
let area = 'cookies';

const sheet = (heads) => {
  const grid = el('table');
  const head = el('tr');
  head.append(...heads.map((h) => el('th', '', h)));
  grid.append(head);
  $('stored').append(grid);
  return (cells) => {
    const tr = el('tr');
    for (const cell of cells) {
      const td = el('td');
      if (cell instanceof Node) td.append(cell);
      else td.textContent = cell;
      tr.append(td);
    }
    grid.append(tr);
    return tr;
  };
};
const value = (text, apply) => {
  const node = el('span', '', text || '(vide)');
  node.title = text;
  return editable(node, text, apply);
};
const nothing = (text) => $('stored').append(el('div', 'value', text));
const act = async (promise) => {
  await promise;
  await loadStorage();
};

// Une ligne de saisie « nom / valeur » pour ajouter.
const newEntry = (apply) => {
  const bar = el('div', 'group');
  const name = el('input');
  name.placeholder = 'nom';
  const text = el('input');
  text.placeholder = 'valeur';
  const add = () => name.value.trim() && apply(name.value.trim(), text.value);
  text.onkeydown = name.onkeydown = (event) => event.key === 'Enter' && add();
  bar.append(name, text, button('Ajouter', add));
  return bar;
};

const views = {
  cookies: async () => {
    const list = (await ask({ cmd: 'cookies' })) || [];
    $('stored').append(
      newEntry((name, text) => act(ask({ cmd: 'cookieSet', cookie: { name, value: text, path: '/' } }))),
    );
    if (!list.length) return nothing('Aucun cookie pour ce site.');
    const row = sheet(['Nom', 'Valeur', 'Domaine', 'Chemin', 'Expire', 'Protections', '']);
    for (const cookie of list) {
      row([
        cookie.name,
        value(cookie.value, (next) => act(ask({ cmd: 'cookieSet', cookie: { ...cookie, value: next } }))),
        cookie.domain,
        cookie.path,
        cookie.expires ? new Date(cookie.expires * 1000).toLocaleString() : 'session',
        [cookie.secure && 'Secure', cookie.httpOnly && 'HttpOnly', cookie.sameSite].filter(Boolean).join(' · '),
        button('✕', () => act(ask({ cmd: 'cookieDelete', cookie })), 'x'),
      ]);
    }
  },

  local: () => keyValues('local'),
  session: () => keyValues('session'),

  databases: async () => {
    const list = (await agent('databases')) || [];
    if (!list.length) return nothing('Aucune base IndexedDB.');
    for (const database of list) {
      const head = el('h4', '', `${database.name} (version ${database.version}) `);
      head.append(button('Supprimer', () => act(agent('databaseDelete', database.name)), 'x'));
      $('stored').append(head);
      for (const { store, count, records } of database.stores) {
        const box = el('details');
        box.append(el('summary', '', `${store} : ${count} enregistrement(s)`));
        for (const [key, content] of records) pair(box, key, content);
        $('stored').append(box);
      }
    }
  },

  caches: async () => {
    const list = (await agent('cacheStorage')) || [];
    if (!list.length) return nothing('Aucun cache.');
    for (const cache of list) {
      const head = el('h4', '', `${cache.name} : ${cache.count} réponse(s) `);
      head.append(button('Supprimer', () => act(agent('cacheDelete', cache.name)), 'x'));
      $('stored').append(head, ...cache.urls.map((url) => el('div', 'pair', url)));
    }
  },

  workers: async () => {
    const list = (await agent('workers')) || [];
    if (!list.length) return nothing('Aucun service worker.');
    for (const worker of list) pair($('stored'), worker.scope, worker.script);
  },
};

async function keyValues(name) {
  const list = (await agent('storage', name)) || [];
  $('stored').append(newEntry((key, text) => act(agent('storageSet', { name, key, value: text }))));
  if (!list.length) return nothing('Rien d’enregistré.');
  $('stored').append(button(`Tout effacer (${list.length})`, () => act(agent('storageClear', name))));
  const row = sheet(['Clé', 'Valeur', '']);
  for (const [key, content] of list) {
    row([
      key,
      value(content, (next) => act(agent('storageSet', { name, key, value: next }))),
      button('✕', () => act(agent('storageRemove', { name, key })), 'x'),
    ]);
  }
}

async function loadStorage() {
  const shown = area;
  $('stored').textContent = '';
  await views[shown]();
}

choose('area', (name) => {
  area = name;
  loadStorage();
});

// Irréversible : un second clic confirme.
const confirmed = (node, action) => {
  node.dataset.label = node.textContent;
  node.onclick = () => {
    if (node.classList.contains('on')) {
      node.classList.remove('on');
      node.textContent = node.dataset.label;
      action();
    } else {
      node.classList.add('on');
      node.textContent = 'Cliquer encore pour confirmer';
      setTimeout(() => {
        node.classList.remove('on');
        node.textContent = node.dataset.label;
      }, 3000);
    }
  };
};
confirmed($('clearsite'), () => act(ask({ cmd: 'clearSite' })));

panels.storage = {
  show: loadStorage,
  refresh: loadStorage,
  page: () => tab === 'storage' && loadStorage(),
  reset: () => {
    $('stored').textContent = '';
    if (tab === 'storage') loadStorage();
  },
};
