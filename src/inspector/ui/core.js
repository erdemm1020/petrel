// Socle de l'interface : petits outils, messages avec Petrel, onglets du panneau.
// Tout ce qui vient de la page est posé par textContent : jamais interprété comme du HTML.
const $ = (id) => document.getElementById(id);
const all = (selector, root = document) => [...root.querySelectorAll(selector)];
const el = (tag, className, text) => {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
};
const button = (text, action, className) => {
  const node = el('button', className, text);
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

const size = (bytes) =>
  !bytes ? '—' : bytes < 1024 ? `${bytes} o` : bytes < 1048576 ? `${Math.round(bytes / 1024)} Ko` : `${(bytes / 1048576).toFixed(1)} Mo`;
const flash = (node, text = 'Copié ✓') => {
  if (!node) return;
  const before = (node.dataset.label ||= node.textContent);
  node.textContent = text;
  setTimeout(() => (node.textContent = before), 1200);
};
const copyText = (text, node) => {
  post({ cmd: 'copy', text });
  flash(node);
};
const saveFile = async (name, text, node) => flash(node, (await ask({ cmd: 'save', name, text })) ? 'Enregistré ✓' : 'Échec');
const heading = (parent, text) => parent.append(el('h4', '', text));
const pair = (parent, name, value, shown = el('span', '', value)) => {
  const line = el('div', 'pair');
  line.append(el('span', 'name', name), el('span', 'value', ': '));
  if (value && CSS.supports('color', value)) {
    const swatch = el('span', 'swatch');
    swatch.style.backgroundColor = value;
    line.append(swatch);
  }
  line.append(shown);
  parent.append(line);
  return line;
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
const editable = (node, value, apply) => {
  node.ondblclick = (event) => {
    event.stopPropagation();
    edit(node, value, apply);
  };
  node.title = 'Double-clic pour modifier';
  return node;
};
// Une saisie qui ajoute quelque chose à la validation.
const adder = (placeholder, apply, className = 'add') => {
  const field = el('input', className);
  field.placeholder = placeholder;
  field.spellcheck = false;
  field.onkeydown = (event) => {
    event.stopPropagation();
    if (event.key === 'Enter' && field.value.trim()) apply(field.value.trim());
  };
  return field;
};

// Un grand champ par-dessus le panneau, pour un texte de plusieurs lignes.
const dialog = (title, value, apply) => {
  $('dialogtitle').textContent = title;
  $('dialogtext').value = value;
  $('dialog').hidden = false;
  $('dialogtext').focus();
  const close = () => ($('dialog').hidden = true);
  const commit = () => {
    close();
    apply($('dialogtext').value);
  };
  $('dialogok').onclick = commit;
  $('dialogcancel').onclick = close;
  $('dialogtext').onkeydown = (event) => {
    if (event.key === 'Escape') close();
    if (event.key === 'Enter' && event.metaKey) commit();
  };
};

// ——— Onglets ———

// Chaque onglet s'inscrit : show() quand on l'affiche, page() quand la page a changé, reset() quand
// l'inspecteur passe à un autre onglet du navigateur.
const panels = {};
let tab = 'elements';
function showTab(name) {
  tab = name;
  for (const choice of all('[data-tab]')) choice.classList.toggle('on', choice.dataset.tab === name);
  for (const section of all('main > section')) section.classList.toggle('on', section.id === name);
  panels[name]?.show?.();
}
// Des boutons dont un seul est actif (filtres, sous-onglets).
const choose = (attribute, apply) => {
  for (const choice of all(`[data-${attribute}]`)) {
    choice.onclick = () => {
      for (const other of all(`[data-${attribute}]`)) other.classList.toggle('on', other === choice);
      apply(choice.dataset[attribute]);
    };
  }
};
