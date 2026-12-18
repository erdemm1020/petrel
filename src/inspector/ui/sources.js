// Onglet « Sources » : les fichiers de la page, lisibles, mis en forme, cherchables.
let files = [];
let file = null; // { entry, text, pretty }
let matches = [];
let match = -1;

const shortName = (entry) => (entry.url ? entry.url.split(/[?#]/)[0].split('/').pop() || entry.url : entry.name);

const readSource = async (entry) => {
  const direct = await agent('source', { kind: entry.kind, url: entry.url, inline: entry.inline });
  if (direct != null) return direct;
  const fetchedByPetrel = entry.url ? await ask({ cmd: 'fetch', url: entry.url }) : null;
  return typeof fetchedByPetrel === 'string' ? fetchedByPetrel : null;
};

// Découpe un JavaScript ou un CSS en lignes indentées, sans toucher aux chaînes ni aux commentaires.
const beautify = (text, kind) => {
  if (kind === 'json') {
    try {
      return JSON.stringify(JSON.parse(text), null, 2);
    } catch {
      return text;
    }
  }
  if (kind === 'html') return text.replace(/>\s*</g, '>\n<');
  let out = '';
  let depth = 0;
  let parens = 0;
  const newline = () => {
    out = out.replace(/[ \t]+$/, '');
    if (!out.endsWith('\n')) out += '\n';
    out += '  '.repeat(Math.max(depth, 0));
  };
  const token = /(\/\*[\s\S]*?\*\/|\/\/[^\n]*|"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'|`(?:\\[\s\S]|[^`\\])*`|(?<=(?:[=(,:;!&|?{}[>]|\breturn|\btypeof|\bcase|\bthrow|^)\s*)\/(?![*/])(?:\\.|\[(?:\\.|[^\]\\\n])*\]|[^/\\\n])+\/)|([{}();])|(\s+)|([^{}();\s"'`/]+|\/)/g;
  for (const [, quoted, mark, space, word] of text.matchAll(token)) {
    if (quoted) out += quoted + (quoted.startsWith('//') ? '\n' + '  '.repeat(depth) : '');
    else if (space) out += out.endsWith(' ') || out.endsWith('\n') || !out ? '' : ' ';
    else if (word) out += word;
    else if (mark === '{') {
      out += '{';
      depth++;
      newline();
    } else if (mark === '}') {
      depth--;
      newline();
      out += '}';
      newline();
    } else if (mark === ';') {
      out = out.replace(/\n\s*$/, (tail) => (out.trimEnd().endsWith('}') ? '' : tail)) + ';';
      if (!parens) newline();
    } else {
      parens += mark === '(' ? 1 : -1;
      out += mark;
    }
  }
  return out;
};

const keywords =
  'await|break|case|catch|class|const|continue|default|delete|do|else|export|extends|false|finally|for|from|function|if|import|in|instanceof|let|new|null|of|return|static|super|switch|this|throw|true|try|typeof|undefined|var|void|while|yield|async';
const colors = new RegExp(
  `(\\/\\*[\\s\\S]*?\\*\\/|(?<![:\\\\])\\/\\/[^\\n]*)|("(?:\\\\.|[^"\\\\\\n])*"|'(?:\\\\.|[^'\\\\\\n])*'|\`(?:\\\\[\\s\\S]|[^\`\\\\])*\`)|\\b(${keywords})\\b|\\b(\\d+(?:\\.\\d+)?)\\b`,
  'g',
);

// Le texte en lignes, avec quelques couleurs pour le JavaScript et le CSS de taille raisonnable.
const paint = (text, kind) => {
  const code = $('code');
  code.textContent = '';
  let current = el('span');
  const newLine = () => {
    const row = el('div', 'src');
    current = el('span');
    row.append(current);
    code.append(row);
  };
  newLine();
  let count = 1;
  const emit = (chunk, className) => {
    chunk.split('\n').forEach((piece, i) => {
      if (i) {
        if (count++ >= 20000) return;
        newLine();
      }
      if (count <= 20000 && piece) current.append(className ? el('span', className, piece) : piece);
    });
  };
  let last = 0;
  if ((kind === 'js' || kind === 'json' || kind === 'css') && text.length < 200000) {
    for (const found of text.matchAll(colors)) {
      emit(text.slice(last, found.index));
      emit(found[0], found[1] ? 'c' : found[2] ? 's' : found[3] ? 'k' : 'd');
      last = found.index + found[0].length;
    }
  }
  emit(text.slice(last));
  if (count > 20000) code.append(el('div', 'value', 'Suite non affichée (plus de 20 000 lignes) : « Enregistrer » garde tout.'));
};

const show = () => {
  matches = [];
  match = -1;
  $('codecount').textContent = '';
  $('pretty').classList.toggle('on', !!file?.pretty);
  if (!file) return ($('code').textContent = '');
  paint(file.pretty ? beautify(file.text, file.entry.kind) : file.text, file.entry.kind);
};

const openFile = async (entry) => {
  all('#sourcelist button').forEach((node, i) => node.classList.toggle('on', files[i] === entry));
  $('code').textContent = 'Lecture…';
  const text = await readSource(entry);
  if (text == null) {
    file = null;
    $('code').textContent = 'Fichier illisible (refusé par son serveur).';
    return;
  }
  // Un fichier d'une seule longue ligne est mis en forme d'office.
  const minified = text.length > 500 && text.split('\n', 3).join('').length > 500;
  file = { entry, text, pretty: minified };
  show();
};

const loadSources = async () => {
  files = (await agent('sources')) || [];
  const list = $('sourcelist');
  list.textContent = '';
  for (const entry of files) {
    const node = button(shortName(entry), () => openFile(entry));
    node.title = entry.name;
    list.append(node);
  }
  if (files.length) await openFile(files[0]);
};

const jump = (step) => {
  if (!matches.length) return;
  matches[match]?.classList.remove('found');
  match = (match + step + matches.length) % matches.length;
  matches[match].classList.add('found');
  matches[match].scrollIntoView({ block: 'center' });
  $('codecount').textContent = `${match + 1}/${matches.length}`;
};
const find = (needle) => {
  matches.forEach((row) => row.classList.remove('found'));
  matches = all('#code .src').filter((row) => row.textContent.toLowerCase().includes(needle));
  match = -1;
  $('codecount').textContent = matches.length ? '' : 'aucun';
  jump(1);
};
let searched = '';
$('codesearch').onkeydown = (event) => {
  if (event.key !== 'Enter' || !event.target.value) return;
  const needle = event.target.value.toLowerCase();
  if (needle === searched && matches.length && matches[0].isConnected) return jump(event.shiftKey ? -1 : 1);
  searched = needle;
  find(needle);
};

$('everywhere').onclick = async () => {
  const needle = $('codesearch').value.toLowerCase();
  if (!needle) return $('codesearch').focus();
  const results = [];
  for (const entry of files) {
    const text = await readSource(entry);
    (text || '').split('\n').forEach((content, i) => {
      if (results.length < 200 && content.toLowerCase().includes(needle)) results.push({ entry, line: i, content });
    });
  }
  file = null;
  const code = $('code');
  code.textContent = '';
  $('codecount').textContent = `${results.length} résultat(s)`;
  for (const result of results) {
    const node = button(
      `${shortName(result.entry)}:${result.line + 1}  ${result.content.trim().slice(0, 160)}`,
      async () => {
        await openFile(result.entry);
        searched = needle;
        find(needle);
      },
      'result',
    );
    code.append(node);
  }
};

$('pretty').onclick = () => {
  if (!file) return;
  file.pretty = !file.pretty;
  show();
};
const shownText = () => (file.pretty ? beautify(file.text, file.entry.kind) : file.text);
$('copycode').onclick = () => file && copyText(shownText(), $('copycode'));
$('savecode').onclick = () => {
  if (!file) return;
  const name = file.entry.url ? shortName(file.entry) : `source.${file.entry.kind}`;
  saveFile(/\.\w{1,5}$/.test(name) ? name : `${name}.${file.entry.kind}`, shownText(), $('savecode'));
};
$('opencode').onclick = () => file?.entry.url && post({ cmd: 'open', url: file.entry.url });

panels.sources = {
  show: loadSources,
  refresh: loadSources,
  page: () => tab === 'sources' && loadSources(),
  reset: () => {
    file = null;
    files = [];
    $('sourcelist').textContent = '';
    $('code').textContent = '';
    if (tab === 'sources') loadSources();
  },
};
