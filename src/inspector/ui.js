(() => {
  'use strict';
  // Tout ce qui vient de la page est posé par textContent : jamais interprété comme du HTML.
  const $ = (id) => document.getElementById(id);
  const all = (selector) => [...document.querySelectorAll(selector)];
  const el = (tag, className, text) => {
    const node = document.createElement(tag);
    if (className) node.className = className;
    if (text !== undefined) node.textContent = text;
    return node;
  };
  const button = (text, action, id) => {
    const node = el('button', '', text);
    if (id) node.id = id;
    node.onclick = action;
    return node;
  };
  const post = (message) => window.webkit.messageHandlers.petrel.postMessage(message);
  const waiting = new Map();
  let request = 0;
  const ask = (command) =>
    new Promise((resolve) => {
      waiting.set(++request, resolve);
      post({ ...command, req: request });
    });
  const agent = (fn, arg) => ask({ cmd: 'agent', fn, arg: arg ?? null });

  let tab = 'elements';
  let selected = null;
  const rows = new Map(); // id → { wrap, row, label, open, item }

  // ——— Arbre ———

  const select = async (id) => {
    selected?.row.classList.remove('on');
    selected = rows.get(id) || null;
    if (!selected) return;
    selected.row.classList.add('on');
    selected.row.scrollIntoView({ block: 'nearest' });
    showDetails(await agent('details', id));
  };

  // Un champ à la place de `target` ; Entrée valide, Échap ou un clic ailleurs annule.
  const edit = (target, value, apply) => {
    const field = el('input', 'edit');
    field.value = value;
    field.size = Math.min(Math.max(value.length, 12), 60);
    target.replaceWith(field);
    field.focus();
    field.select();
    let done = false;
    const finish = (commit) => {
      if (done) return;
      done = true;
      const next = field.value;
      field.replaceWith(target);
      if (commit) apply(next);
    };
    field.onkeydown = (event) => {
      event.stopPropagation();
      if (event.key === 'Enter') finish(true);
      if (event.key === 'Escape') finish(false);
    };
    field.onblur = () => finish(false);
    field.onclick = field.ondblclick = (event) => event.stopPropagation();
  };

  const change = async (entry, fn, arg) => {
    await agent(fn, arg);
    const item = await agent('summary', entry.item.id);
    if (item) {
      entry.item = item;
      fillLabel(entry);
    }
    await select(entry.item.id);
  };

  const editable = (node, value, apply) => {
    node.ondblclick = (event) => {
      event.stopPropagation();
      edit(node, value, apply);
    };
    node.title = 'Double-clic pour modifier';
    return node;
  };

  function fillLabel(entry) {
    const { item, label } = entry;
    label.textContent = '';
    label.className = '';
    const text = (value) =>
      editable(el('span', 'content', value), value, (next) => change(entry, 'setText', { id: item.id, value: next }));
    if (item.kind === 'element') {
      label.append(el('span', 'tag', '<' + item.tag));
      for (const [name, value] of item.attributes) {
        const shown = el('span', 'value', value ? `="${value}"` : '');
        editable(shown, value, (next) => change(entry, 'setAttribute', { id: item.id, name, value: next }));
        label.append(' ', el('span', 'name', name), shown);
      }
      label.append(el('span', 'tag', '>'));
      if (item.text) label.append(text(item.text), el('span', 'tag', `</${item.tag}>`));
    } else if (item.kind === 'comment') {
      label.className = 'comment';
      label.textContent = `<!-- ${item.text} -->`;
    } else {
      label.append(text(item.text));
    }
  }

  const addRow = (item, parent) => {
    const wrap = el('div');
    const row = el('div', 'row');
    const twist = el('span', 'twist', item.count ? '▸' : '');
    const label = el('span');
    const kids = el('div', 'kids');
    row.append(twist, label);
    wrap.append(row, kids);
    parent.append(wrap);
    const entry = { wrap, row, label, kids, item, loading: null };
    entry.open = (want) => {
      if (!entry.item.count) return entry.loading;
      const opening = want ?? twist.textContent === '▸';
      twist.textContent = opening ? '▾' : '▸';
      kids.hidden = !opening;
      // Une seule lecture des enfants, que tous les appelants peuvent attendre.
      if (opening && !entry.loading) {
        entry.loading = agent('children', entry.item.id).then((children) => {
          for (const child of children) addRow(child, kids);
        });
      }
      return entry.loading;
    };
    entry.isOpen = () => twist.textContent === '▾';
    rows.set(item.id, entry);
    fillLabel(entry);
    twist.onclick = (event) => {
      event.stopPropagation();
      entry.open();
    };
    row.onclick = () => select(entry.item.id);
    row.ondblclick = () => entry.open();
    row.onmouseenter = () => agent('highlight', entry.item.id);
    row.onmouseleave = () => agent('unhighlight');
    return entry;
  };

  const removeSelected = async () => {
    const entry = selected;
    if (!entry || !(await agent('remove', entry.item.id))) return;
    const parent = entry.wrap.parentElement.parentElement.querySelector(':scope > .row');
    for (const [id, other] of rows) if (entry.wrap.contains(other.row)) rows.delete(id);
    entry.wrap.remove();
    selected = null;
    for (const other of rows.values()) if (other.row === parent) return select(other.item.id);
  };

  const loadTree = async () => {
    rows.clear();
    selected = null;
    $('tree').textContent = '';
    $('side').textContent = '';
    $('searchcount').textContent = '';
    const root = await agent('root');
    if (!root) return;
    const top = addRow(root, $('tree'));
    await top.open(true);
    const body = [...rows.values()].find((r) => r.item.tag === 'body');
    if (body) await body.open(true);
  };

  const reveal = async (chain) => {
    if (!chain?.length) return;
    showTab('elements');
    for (const id of chain.slice(0, -1)) await rows.get(id)?.open(true);
    // Un nœud sans ligne (texte seul, au-delà de la limite) : son plus proche ancêtre.
    const last = [...chain].reverse().find((id) => rows.has(id));
    await select(last);
  };

  $('search').onkeydown = async (event) => {
    if (event.key !== 'Enter' || !event.target.value) return;
    const result = await agent('search', event.target.value);
    $('searchcount').textContent = result?.count ? `${result.index}/${result.count}` : 'aucun';
    if (result?.chain) await reveal(result.chain);
  };

  $('tree').onkeydown = (event) => {
    if (event.metaKey || event.ctrlKey || !selected) return;
    const visible = all('#tree .row').filter((row) => row.offsetParent);
    const go = (row) => {
      for (const entry of rows.values()) if (entry.row === row) select(entry.item.id);
    };
    const index = visible.indexOf(selected.row);
    const actions = {
      ArrowDown: () => go(visible[index + 1]),
      ArrowUp: () => go(visible[index - 1]),
      ArrowRight: () => (selected.isOpen() ? go(visible[index + 1]) : selected.open(true)),
      ArrowLeft: () =>
        selected.isOpen() ? selected.open(false) : go(selected.wrap.parentElement.parentElement.querySelector(':scope > .row')),
      h: () => change(selected, 'hide', selected.item.id),
      Delete: removeSelected,
      Backspace: removeSelected,
    };
    const action = actions[event.key];
    if (action) {
      event.preventDefault();
      action();
    }
  };

  // ——— Détails de l'élément ———

  const boxModel = (box) => {
    const layer = (name, sides, inner) => {
      const node = el('div', 'layer ' + name);
      const [top, right, bottom, left] = sides.map((v) => Math.round(v * 10) / 10 || '–');
      const middle = el('div', 'middle');
      middle.append(el('span', '', left), inner, el('span', '', right));
      node.append(el('div', 'title', name), el('div', '', top), middle, el('div', '', bottom));
      return node;
    };
    const content = el('div', 'content', `${box.content[0]} × ${box.content[1]}`);
    const wrap = el('div', 'boxmodel');
    wrap.append(layer('margin', box.margin, layer('border', box.border, layer('padding', box.padding, content))));
    return wrap;
  };

  const copy = async (node, fn) => {
    const text = await agent(fn, selected?.item.id);
    if (!text) return;
    post({ cmd: 'copy', text });
    const label = node.textContent;
    node.textContent = 'Copié ✓';
    setTimeout(() => (node.textContent = label), 1200);
  };

  const showDetails = (info) => {
    const side = $('side');
    const scroll = side.scrollTop;
    side.textContent = '';
    if (!info || !selected) return;
    const entry = selected;
    const title = (text) => side.append(el('h4', '', text));
    const pair = (name, value, shown = el('span', '', value)) => {
      const line = el('div', 'pair');
      line.append(el('span', 'name', name), el('span', 'value', ': '));
      if (CSS.supports('color', value)) {
        const swatch = el('span', 'swatch');
        swatch.style.backgroundColor = value;
        line.append(swatch);
      }
      line.append(shown);
      side.append(line);
    };

    const actions = el('div', 'actions');
    const selectorButton = button('Copier le sélecteur', () => copy(selectorButton, 'selector'), 'copysel');
    const htmlButton = button('Copier le HTML', () => copy(htmlButton, 'html'), 'copyhtml');
    actions.append(
      selectorButton,
      htmlButton,
      button('Masquer (H)', () => change(entry, 'hide', entry.item.id)),
      button('Supprimer (⌫)', removeSelected),
    );
    side.append(actions, boxModel(info.box));
    pair('taille', `${info.box.width} × ${info.box.height}`);
    pair('position', `${info.box.x}, ${info.box.y}`);

    if (info.attributes.length) title('Attributs');
    for (const [name, value] of info.attributes) {
      const shown = el('span', '', value);
      editable(shown, value, (next) => change(entry, 'setAttribute', { id: entry.item.id, name, value: next }));
      pair(name, value, shown);
    }

    title('Ajouter un style');
    const add = el('input');
    add.id = 'addstyle';
    add.placeholder = 'color: red; padding: 8px';
    add.spellcheck = false;
    add.onkeydown = async (event) => {
      if (event.key === 'Enter' && add.value) await change(entry, 'addStyle', { id: entry.item.id, css: add.value });
    };
    side.append(add);

    const rules = el('div');
    rules.id = 'rules';
    for (const rule of info.rules.list) {
      const block = el('div', 'rule');
      if (rule.context) block.append(el('div', 'value', rule.context));
      block.append(el('span', 'tag', rule.selector), el('span', 'value', ' { '), rule.css, el('span', 'value', ' }'));
      rules.append(block);
    }
    if (info.rules.unreadable) {
      rules.append(el('div', 'value', `${info.rules.unreadable} feuille(s) d’un autre site : illisible(s)`));
    }
    if (rules.childElementCount) title('Règles CSS');
    side.append(rules);

    title('Styles calculés');
    for (const [name, value] of info.styles) pair(name, value);
    title('HTML');
    side.append(el('div', 'pair', info.html));
    side.scrollTop = scroll;
  };

  // ——— Console ———

  const hint = () => {
    const node = el('div', 'hint', 'Les messages d’avant l’ouverture ne sont pas gardés.');
    node.append(button('Recharger la page', () => post({ cmd: 'reload' })));
    $('log').append(node);
  };

  const log = (level, text, group) => {
    const box = $('log');
    const bottom = box.scrollHeight - box.scrollTop - box.clientHeight < 30;
    const last = box.lastElementChild;
    const key = `${level}\n${text}`;
    if (group && last?.dataset.key === key) {
      let count = last.querySelector('.count');
      if (!count) {
        count = el('span', 'count', '1');
        last.prepend(count);
      }
      count.textContent = Number(count.textContent) + 1;
    } else {
      const line = el('div', 'line ' + level);
      if (group) line.dataset.key = key;
      line.append(el('span', 'text', text));
      box.append(line);
      while (box.childElementCount > 1000) box.firstChild.remove();
    }
    if (bottom) box.scrollTop = box.scrollHeight;
  };

  for (const choice of all('[data-level]')) {
    choice.onclick = () => {
      for (const other of all('[data-level]')) other.classList.toggle('on', other === choice);
      $('log').dataset.filter = choice.dataset.level;
    };
  }
  $('clear').onclick = () => ($('log').textContent = '');

  const typed = [];
  let position = 0;
  const grow = (input) => {
    input.rows = Math.min(input.value.split('\n').length, 8);
  };
  $('input').oninput = (event) => grow(event.target);
  $('input').onkeydown = async (event) => {
    const input = event.target;
    if (event.key === 'Enter' && !event.shiftKey) {
      event.preventDefault();
      const source = input.value;
      if (!source.trim()) return;
      typed.push(source);
      position = typed.length;
      input.value = '';
      grow(input);
      log('input', '› ' + source);
      const result = await ask({ cmd: 'eval', src: source, sel: selected?.item.id ?? null });
      log(result?.ok ? 'log' : 'error', result?.text ?? 'undefined');
    } else if (event.key === 'ArrowUp' && position > 0 && !input.value.includes('\n')) {
      event.preventDefault();
      input.value = typed[--position];
      grow(input);
    } else if (event.key === 'ArrowDown' && position < typed.length && !input.value.includes('\n')) {
      input.value = typed[++position] ?? '';
      grow(input);
    }
  };

  // ——— Réseau ———

  let resources = [];
  let requests = []; // fetch et XHR vus par la page : méthode, statut, réponse
  let kind = 'all';
  let shownRequest = null;
  let scheduled = false;

  const size = (bytes) =>
    !bytes ? '—' : bytes < 1024 ? `${bytes} o` : bytes < 1048576 ? `${Math.round(bytes / 1024)} Ko` : `${(bytes / 1048576).toFixed(1)} Mo`;
  const fetched = (entry) => entry.type === 'fetch' || entry.type === 'xmlhttprequest';
  const kinds = {
    all: () => true,
    fetch: fetched,
    script: (e) => e.type === 'script',
    css: (e) => e.type === 'css' || /\.css(\?|$)/.test(e.url),
    img: (e) => e.type === 'img' || e.type === 'image' || /\.(png|jpe?g|gif|webp|svg|ico|avif)(\?|$)/i.test(e.url),
  };

  // Les mesures du navigateur, complétées par ce que la page a dit de ses requêtes.
  const merged = () => {
    const pool = [...requests];
    const list = resources.map((resource) => {
      if (!fetched(resource)) return resource;
      const at = pool.findIndex((r) => r.url.slice(0, 600) === resource.url.replace(/…$/, ''));
      if (at < 0) return resource;
      const [seen] = pool.splice(at, 1);
      return { ...resource, ...seen, size: resource.size, start: resource.start, time: seen.time || resource.time };
    });
    return [...list, ...pool];
  };

  const showRequest = (entry) => {
    const panel = $('netdetail');
    panel.textContent = '';
    panel.hidden = !entry;
    shownRequest = entry?.url ?? null;
    if (!entry) return;
    const actions = el('div', 'actions');
    const copyUrl = button('Copier l’adresse', () => {
      post({ cmd: 'copy', text: entry.url });
      copyUrl.textContent = 'Copié ✓';
    });
    actions.append(copyUrl, button('Fermer', () => showRequest(null)));
    panel.append(actions, el('h4', '', 'Requête'), el('div', 'pair', entry.url));
    panel.append(el('div', 'pair', `${entry.method || ''} ${entry.status || entry.error || ''} · ${entry.type}`));
    if (entry.headers?.length) {
      panel.append(el('h4', '', 'En-têtes de la réponse'));
      for (const [name, value] of entry.headers) {
        const line = el('div', 'pair');
        line.append(el('span', 'name', name), el('span', 'value', ': '), value);
        panel.append(line);
      }
    }
    panel.append(el('h4', '', 'Réponse'));
    if (entry.body == null) {
      panel.append(el('div', 'value', fetched(entry) ? 'Réponse non textuelle' : 'Disponible pour fetch et XHR seulement'));
    } else {
      let body = entry.body;
      try {
        body = JSON.stringify(JSON.parse(body), null, 2);
      } catch {
        // pas du JSON : tel quel
      }
      panel.append(el('pre', '', body));
    }
  };

  const drawNetwork = () => {
    const list = merged();
    const needle = $('netsearch').value.toLowerCase();
    const shown = list.filter((e) => kinds[kind](e) && e.url.toLowerCase().includes(needle));
    const end = Math.max(1, ...list.map((e) => (e.start || 0) + (e.time || 0)));
    const body = $('net');
    body.textContent = '';
    for (const entry of shown) {
      const failed = entry.status >= 400 || !!entry.error;
      const row = el('tr', (failed ? 'failed ' : '') + (entry.url === shownRequest ? 'on' : ''));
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
        el('td', 'num', `${entry.time} ms`),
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
    resources = (await agent('network')) || [];
    drawNetwork();
  };

  // La page enchaîne les requêtes : une seule relecture pour toute une salve.
  const scheduleNetwork = () => {
    if (scheduled || tab !== 'network') return;
    scheduled = true;
    setTimeout(() => {
      scheduled = false;
      loadNetwork();
    }, 250);
  };

  const received = (text) => {
    try {
      const entry = JSON.parse(text);
      if (typeof entry.url !== 'string') return;
      requests.push(entry);
      if (requests.length > 300) requests.shift();
      scheduleNetwork();
    } catch {
      // message forgé par la page
    }
  };

  for (const choice of all('[data-kind]')) {
    choice.onclick = () => {
      for (const other of all('[data-kind]')) other.classList.toggle('on', other === choice);
      kind = choice.dataset.kind;
      drawNetwork();
    };
  }
  $('netsearch').oninput = drawNetwork;

  // ——— Panneau ———

  function showTab(name) {
    tab = name;
    for (const choice of all('[data-tab]')) choice.classList.toggle('on', choice.dataset.tab === name);
    for (const section of all('main > section')) section.classList.toggle('on', section.id === name);
    if (name === 'network') loadNetwork();
    if (name === 'console') $('input').focus();
  }

  const setPicking = (on) => {
    $('pick').classList.toggle('on', on);
    agent('pick', on);
  };

  for (const choice of all('[data-tab]')) choice.onclick = () => showTab(choice.dataset.tab);
  $('pick').onclick = () => setPicking(!$('pick').classList.contains('on'));
  $('refresh').onclick = () => (tab === 'network' ? loadNetwork() : loadTree());
  $('reload').onclick = () => post({ cmd: 'reload' });
  $('close').onclick = () => post({ cmd: 'close' });

  // Glisser la barre d'outils change la hauteur du panneau.
  document.querySelector('header').onmousedown = (down) => {
    if (down.button !== 0 || down.target.closest('button')) return;
    down.preventDefault();
    let last = down.screenY;
    const move = (event) => {
      if (event.screenY !== last) post({ cmd: 'resize', delta: event.screenY - last });
      last = event.screenY;
    };
    const up = () => {
      removeEventListener('mousemove', move);
      removeEventListener('mouseup', up);
      post({ cmd: 'resized' });
    };
    addEventListener('mousemove', move);
    addEventListener('mouseup', up);
  };

  const forget = () => {
    requests = [];
    resources = [];
    showRequest(null);
  };

  window.petrel = {
    reply: (req, value) => {
      waiting.get(req)?.(value);
      waiting.delete(req);
    },
    console: (level, text) => (level === 'net' ? received(text) : log(level, text, true)),
    picked: (chain) => {
      $('pick').classList.remove('on');
      reveal(chain);
    },
    reveal,
    // Appelé dès que la nouvelle page remplace l'ancienne : ses messages suivent ce repère.
    committed: () => {
      forget();
      log('input', '— nouvelle page —');
    },
    // La page a changé : ce qui attendait une réponse n'en aura plus.
    navigated: () => {
      waiting.clear();
      $('pick').classList.remove('on');
      loadTree();
      if (tab === 'network') loadNetwork();
    },
    reset: () => {
      waiting.clear();
      forget();
      $('log').textContent = '';
      hint();
      $('pick').classList.remove('on');
      loadTree();
      if (tab === 'network') loadNetwork();
    },
    show: showTab,
  };

  hint();
  loadTree();
})();
