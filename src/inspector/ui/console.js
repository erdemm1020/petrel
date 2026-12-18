// Onglet « Console » : messages de la page, saisie avec historique et complétion.
let keepLog = false;

const hint = () => {
  const node = el('div', 'hint', 'Les messages d’avant l’ouverture ne sont pas gardés.');
  node.append(button('Recharger la page', () => post({ cmd: 'reload' })));
  $('log').append(node);
};

const filterLine = (line) => {
  const needle = $('logsearch').value.toLowerCase();
  line.hidden = !!needle && !line.textContent.toLowerCase().includes(needle);
};

const append = (line) => {
  const box = $('log');
  const bottom = box.scrollHeight - box.scrollTop - box.clientHeight < 30;
  filterLine(line);
  box.append(line);
  while (box.childElementCount > 2000) box.firstChild.remove();
  if (bottom) box.scrollTop = box.scrollHeight;
};

const line = (level, content) => {
  const node = el('div', 'line ' + level);
  node.append(el('span', 'when', new Date().toLocaleTimeString()), content);
  return node;
};

const log = (level, text, group) => {
  const last = $('log').lastElementChild;
  const key = `${level}\n${text}`;
  if (group && last?.dataset.key === key) {
    let count = last.querySelector('.count');
    if (!count) {
      count = el('span', 'count', '1');
      last.prepend(count);
    }
    count.textContent = Number(count.textContent) + 1;
    return;
  }
  const node = line(level === 'debug' ? 'log' : level, el('span', 'text', text));
  if (group) node.dataset.key = key;
  // Un long message est replié ; un clic l'ouvre.
  if (text.length > 400 || text.split('\n').length > 4) {
    node.classList.add('long');
    node.onclick = () => window.getSelection().isCollapsed && node.classList.toggle('open');
  }
  append(node);
};

// console.table : reçu en JSON, et la page peut l'avoir forgé.
const logTable = (text) => {
  try {
    const { columns, rows: cells } = JSON.parse(text);
    const grid = el('table', 'text');
    const head = el('tr');
    head.append(el('th', '', '(index)'), ...columns.map((c) => el('th', '', String(c))));
    grid.append(head);
    for (const row of cells) {
      const tr = el('tr');
      tr.append(...row.map((c) => el('td', '', String(c))));
      grid.append(tr);
    }
    append(line('log', grid));
  } catch {
    log('log', text);
  }
};

choose('level', (level) => ($('log').dataset.filter = level));
$('logsearch').oninput = () => all('#log > .line').forEach(filterLine);
$('clear').onclick = () => ($('log').textContent = '');
$('keeplog').onclick = () => $('keeplog').classList.toggle('on', (keepLog = !keepLog));
$('times').onclick = () => $('times').classList.toggle('on', $('log').classList.toggle('times'));
const journal = () => all('#log > .line').map((node) => `[${node.classList[1]}] ${node.querySelector('.text').textContent}`).join('\n');
$('copylog').onclick = () => copyText(journal(), $('copylog'));
$('savelog').onclick = () => saveFile('console.txt', journal(), $('savelog'));

// ——— Saisie ———

const typed = [];
let position = 0;
let completions = [];
let chosen = -1;
let prefix = '';

const grow = (input) => (input.rows = Math.min(input.value.split('\n').length, 8));
const hideCompletions = () => {
  completions = [];
  chosen = -1;
  $('complete').hidden = true;
};

const insert = (name) => {
  const input = $('input');
  input.value = input.value.slice(0, input.value.length - prefix.length) + name;
  prefix = name;
};

// Les noms de propriétés qui prolongent la fin de la saisie (document.bo → body).
const complete = async () => {
  if (completions.length) {
    chosen = (chosen + 1) % completions.length;
    insert(completions[chosen]);
    all('#complete span').forEach((node, i) => node.classList.toggle('chosen', i === chosen));
    return;
  }
  const match = $('input').value.match(/(?:([A-Za-z_$][\w$]*(?:\.[A-Za-z_$][\w$]*)*)\.)?([A-Za-z_$][\w$]*)?$/);
  if (!match || (!match[1] && !match[2])) return;
  const [, base = 'globalThis', start = ''] = match;
  const source =
    `(() => { const names = new Set(); for (let o = ${base}; o; o = Object.getPrototypeOf(o)) ` +
    `Object.getOwnPropertyNames(o).forEach((n) => names.add(n)); ` +
    `return [...names].filter((n) => n.startsWith(${JSON.stringify(start)}) && /^[A-Za-z_$][\\w$]*$/.test(n)).sort().slice(0, 60).join(' '); })()`;
  const result = await ask({ cmd: 'eval', src: source, sel: null });
  if (!result?.ok) return;
  let names;
  try {
    names = JSON.parse(result.text).split(' ').filter(Boolean);
  } catch {
    return;
  }
  if (!names.length) return;
  prefix = start;
  completions = names;
  chosen = -1;
  const list = $('complete');
  list.textContent = '';
  list.append(...names.map((n) => el('span', '', n)));
  list.hidden = names.length === 1;
  if (names.length === 1) {
    insert(names[0]);
    hideCompletions();
  }
};

const run = async (source) => {
  typed.push(source);
  position = typed.length;
  log('input', '› ' + source);
  const result = await ask({ cmd: 'eval', src: source, sel: selected?.item.id ?? null });
  log(result?.ok ? 'log' : 'error', result?.text ?? 'undefined');
};

$('input').oninput = (event) => {
  hideCompletions();
  grow(event.target);
};
$('input').onkeydown = (event) => {
  const input = event.target;
  if (event.key === 'Tab') {
    event.preventDefault();
    complete();
  } else if (event.key === 'Escape') {
    hideCompletions();
  } else if (event.key === 'Enter' && !event.shiftKey) {
    event.preventDefault();
    hideCompletions();
    const source = input.value;
    if (!source.trim()) return;
    input.value = '';
    grow(input);
    run(source);
  } else if (event.key === 'ArrowUp' && position > 0 && !input.value.includes('\n')) {
    event.preventDefault();
    input.value = typed[--position];
    grow(input);
  } else if (event.key === 'ArrowDown' && position < typed.length && !input.value.includes('\n')) {
    input.value = typed[++position] ?? '';
    grow(input);
  }
};

panels.console = {
  show: () => $('input').focus(),
  receive: (level, text) => (level === 'table' ? logTable(text) : log(level, text, true)),
  reset: () => {
    if (keepLog) return log('input', '— autre onglet —');
    $('log').textContent = '';
    hint();
  },
};
