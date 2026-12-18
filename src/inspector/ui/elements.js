// Onglet « Éléments » : l'arbre, le fil d'Ariane, les styles et les actions sur l'élément choisi.
let selected = null;
let info = null; // détails de l'élément choisi
let sideView = 'styles';
let everyProperty = false;
let propertyFilter = '';
const rows = new Map(); // id → { wrap, row, label, open, item }

const select = async (id) => {
  selected?.row.classList.remove('on');
  selected = rows.get(id) || null;
  if (!selected) return;
  selected.row.classList.add('on');
  selected.row.scrollIntoView({ block: 'nearest' });
  info = await agent('details', id);
  await showDetails();
  showCrumbs(await agent('crumbs', id));
};

const showCrumbs = (list) => {
  $('crumbs').textContent = '';
  for (const crumb of list || []) {
    $('crumbs').append(button(crumb.label, () => select(crumb.id), crumb.id === selected?.item.id ? 'on' : ''));
  }
  $('crumbs').scrollLeft = $('crumbs').scrollWidth;
};

const change = async (entry, fn, arg) => {
  if (!(await agent(fn, arg))) return;
  const item = await agent('summary', entry.item.id);
  if (item) {
    entry.item = item;
    fillLabel(entry);
  }
  await select(entry.item.id);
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
        for (const child of children || []) addRow(child, kids);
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

const loadTree = async () => {
  rows.clear();
  selected = null;
  info = null;
  $('tree').textContent = '';
  $('side').textContent = '';
  $('crumbs').textContent = '';
  $('searchcount').textContent = '';
  const root = await agent('root');
  if (!root || rows.size) return;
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
  await select([...chain].reverse().find((id) => rows.has(id)));
};
const revealId = async (id) => reveal((await agent('crumbs', id))?.map((c) => c.id));

// Après un ajout ou un retrait de nœuds : on relit l'arbre et on revient au même endroit.
const refreshTree = async (keep = selected?.item.id) => {
  const chain = keep ? (await agent('crumbs', keep))?.map((c) => c.id) : null;
  await loadTree();
  if (chain?.length) await reveal(chain);
};
// Une réponse numérique désigne le nœud à resélectionner.
const restructure = async (fn, arg, keep) => {
  const result = await agent(fn, arg);
  if (result) await refreshTree(typeof result === 'number' ? result : keep);
};
const removeSelected = () => {
  if (!selected) return;
  const parent = selected.wrap.parentElement.parentElement.querySelector(':scope > .row');
  const keep = [...rows.values()].find((r) => r.row === parent)?.item.id;
  restructure('remove', selected.item.id, keep);
};

$('search').onkeydown = async (event) => {
  if (event.key !== 'Enter' || !event.target.value) return;
  const result = await agent('search', event.target.value);
  $('searchcount').textContent = result?.count ? `${result.index}/${result.count}` : 'aucun';
  if (result?.chain) await reveal(result.chain);
};

$('tree').onkeydown = (event) => {
  if (event.metaKey && event.key === 'z') {
    event.preventDefault();
    restructure('undo');
    return;
  }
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

// ——— L'élément choisi ———

const copies = [
  ['selector', 'Sélecteur CSS'],
  ['xpath', 'XPath'],
  ['jsPath', 'Chemin JavaScript'],
  ['html', 'HTML'],
  ['styleText', 'Styles utiles'],
];

const actionBar = (entry) => {
  const bar = el('div', 'actions');
  const copy = el('select');
  copy.id = 'copymenu';
  copy.append(new Option('Copier…', ''), ...copies.map(([value, text]) => new Option(text, value)));
  copy.onchange = async () => {
    const text = copy.value && (await agent(copy.value, entry.item.id));
    if (text) post({ cmd: 'copy', text });
    copy.value = '';
  };
  const shoot = button('Capturer', async () => {
    const rect = await agent('rect', entry.item.id);
    if (!rect) return;
    flash(shoot, (await ask({ cmd: 'shot', kind: 'element', rect })) ? 'Enregistré ✓' : 'Échec');
  });
  bar.append(
    copy,
    button('Modifier le HTML', async () =>
      dialog('HTML de l’élément', (await agent('html', entry.item.id)) || '', (value) =>
        restructure('setHTML', { id: entry.item.id, value }, entry.item.id),
      ),
    ),
    button('Dupliquer', () => restructure('duplicate', entry.item.id)),
    button('Défiler jusqu’à', () => agent('scrollTo', entry.item.id)),
    shoot,
    button('Masquer (H)', () => change(entry, 'hide', entry.item.id)),
    button('Supprimer (⌫)', removeSelected),
    button('Annuler (⌘Z)', () => restructure('undo')),
  );
  return bar;
};

const styleBlock = (entry, rule) => {
  const block = el('div', 'rule');
  if (rule.context) block.append(el('div', 'value', rule.context));
  const head = el('div');
  head.append(el('span', 'tag', rule.selector), el('span', 'value', ' {'));
  block.append(head);
  const apply = (name, value, on) => change(entry, 'setDecl', { ref: rule.ref, name, value, on });
  for (const declaration of rule.list) {
    const line = el('label', 'decl' + (declaration.on ? '' : ' off'));
    const box = el('input');
    box.type = 'checkbox';
    box.checked = declaration.on;
    box.onchange = () => apply(declaration.name, declaration.value, box.checked);
    const value = el('span', '', declaration.value);
    editable(value, declaration.value, (next) => apply(declaration.name, next, true));
    value.onclick = (event) => event.preventDefault(); // un clic sur la valeur ne décoche pas
    line.append(box, el('span', 'name', declaration.name), el('span', 'value', ': '));
    if (CSS.supports('color', declaration.value)) {
      const swatch = el('span', 'swatch');
      swatch.style.backgroundColor = declaration.value;
      line.append(swatch);
    }
    line.append(value);
    block.append(line);
  }
  const more = button('+ déclaration', () =>
    edit(more, '', (text) => {
      const colon = text.indexOf(':');
      if (colon > 0) apply(text.slice(0, colon).trim(), text.slice(colon + 1).trim().replace(/;$/, ''), true);
    }),
  );
  more.classList.add('x');
  block.append(more, el('div', 'value', '}'));
  return block;
};

const sides = {
  styles: (side, entry) => {
    const add = adder('color: red; padding: 8px', (css) => change(entry, 'addStyle', { id: entry.item.id, css }));
    add.id = 'addstyle';
    side.append(add);

    heading(side, 'Attributs');
    for (const [name, value] of info.attributes) {
      const shown = el('span', '', value || '""');
      editable(shown, value, (next) => change(entry, 'setAttribute', { id: entry.item.id, name, value: next }));
      pair(side, name, value, shown).append(
        button('✕', () => change(entry, 'removeAttribute', { id: entry.item.id, name }), 'x'),
      );
    }
    side.append(
      adder('nom=valeur', (text) => {
        const [name, ...rest] = text.split('=');
        change(entry, 'setAttribute', { id: entry.item.id, name: name.trim(), value: rest.join('=').replace(/^"|"$/g, '') });
      }),
    );

    heading(side, 'Règles CSS');
    const rules = el('div');
    rules.id = 'rules';
    if (info.inline) rules.append(styleBlock(entry, info.inline));
    for (const rule of info.rules.list) rules.append(styleBlock(entry, rule));
    if (info.rules.unreadable) {
      rules.append(el('div', 'value', `${info.rules.unreadable} feuille(s) d’un autre site : illisible(s)`));
    }
    side.append(rules);
    if (info.pseudo.length) heading(side, 'Pseudo-éléments');
    for (const [name, content] of info.pseudo) pair(side, name, content);
  },

  computed: async (side, entry) => {
    const bar = el('div', 'actions');
    const filter = el('input');
    filter.id = 'propertyfilter';
    filter.placeholder = 'Filtrer';
    filter.value = propertyFilter;
    const every = button('Toutes', () => {
      everyProperty = !everyProperty;
      showDetails();
    }, everyProperty ? 'on' : '');
    bar.append(filter, every);
    const list = el('div');
    side.append(bar, list);
    const styles = (await agent('computed', { id: entry.item.id, every: everyProperty })) || [];
    const draw = () => {
      list.textContent = '';
      for (const [name, value] of styles) {
        if (`${name}: ${value}`.includes(propertyFilter)) pair(list, name, value);
      }
    };
    filter.oninput = () => {
      propertyFilter = filter.value;
      draw();
    };
    draw();
  },

  box: (side) => {
    const layer = (name, values, inner) => {
      const node = el('div', 'layer ' + name);
      const [top, right, bottom, left] = values.map((v) => Math.round(v * 10) / 10 || '–');
      const middle = el('div', 'middle');
      middle.append(el('span', '', left), inner, el('span', '', right));
      node.append(el('div', 'title', name), el('div', '', top), middle, el('div', '', bottom));
      return node;
    };
    const { box } = info;
    const content = el('div', 'content', `${box.content[0]} × ${box.content[1]}`);
    const wrap = el('div', 'boxmodel');
    wrap.append(layer('margin', box.margin, layer('border', box.border, layer('padding', box.padding, content))));
    side.append(wrap);
    pair(side, 'taille', `${box.width} × ${box.height}`);
    pair(side, 'position', `${box.x}, ${box.y}`);
    for (const [name, value] of info.styles) {
      if (/display|position|flex|grid|gap|justify|align|z-index|overflow/.test(name)) pair(side, name, value);
    }
    if (info.font) pair(side, 'police', info.font);
  },

  access: (side) => {
    const { access } = info;
    pair(side, 'rôle', access.role || '(aucun)');
    pair(side, 'nom', access.name || '(aucun)');
    pair(side, 'au clavier', access.focusable ? 'accessible' : 'non atteint');
    if (access.contrast !== null) {
      const verdict = access.contrast >= 7 ? 'excellent (AAA)' : access.contrast >= 4.5 ? 'correct (AA)' : 'insuffisant';
      pair(side, 'contraste', `${access.contrast} : ${verdict}`);
    }
    for (const [name, value] of access.aria) pair(side, name, value);
  },
};

const showDetails = async () => {
  const side = $('side');
  const scroll = side.scrollTop;
  side.textContent = '';
  if (!info || !selected) return;
  side.append(actionBar(selected));
  await sides[sideView](side, selected);
  side.scrollTop = scroll;
};

choose('side', (view) => {
  sideView = view;
  showDetails();
});

panels.elements = { page: loadTree, reset: loadTree, refresh: loadTree };
