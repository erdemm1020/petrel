// Onglet « Analyse » : ce qui va et ce qui ne va pas sur la page.
let report = []; // [{ title, items: [{ level, text, id }] }]
const marks = { ok: '●', warn: '▲', bad: '✕', info: ' ' };

const drawReport = () => {
  const box = $('report');
  box.textContent = '';
  for (const section of report) {
    const count = (level) => section.items.filter((i) => i.level === level).length;
    const summary = [count('bad') && `${count('bad')} problème(s)`, count('warn') && `${count('warn')} à voir`]
      .filter(Boolean)
      .join(' · ');
    heading(box, summary ? `${section.title} : ${summary}` : section.title);
    for (const found of section.items) {
      const node = el('div', 'finding ' + found.level + (found.id ? ' link' : ''));
      node.append(el('span', 'dot', marks[found.level]), el('span', '', found.text));
      if (found.id) node.onclick = () => revealId(found.id);
      box.append(node);
    }
  }
};

const analyse = async () => {
  $('auditnote').textContent = 'Analyse…';
  const [sections, page] = await Promise.all([agent('audit'), ask({ cmd: 'page' })]);
  report = sections || [];
  // Ce que seul Petrel sait : la mémoire de la page et le certificat du site.
  const add = (title, level, text) => report.find((s) => s.title === title)?.items.push({ level, text, id: 0 });
  if (page?.memory) add('Vitesse', 'info', `Mémoire de la page : ${page.memory}`);
  if (page?.certificate?.length) {
    add('Sécurité', 'info', 'Certificat :');
    for (const line of page.certificate) add('Sécurité', 'info', '   ' + line);
  }
  $('auditnote').textContent = '';
  drawReport();
};

$('analyse').onclick = analyse;
$('fps').onclick = async () => {
  $('auditnote').textContent = 'Mesure sur 2 secondes…';
  const fps = await agent('fps');
  $('auditnote').textContent = fps ? `${fps} images par seconde` : 'Page non dessinée : rien à mesurer';
};
$('copyreport').onclick = () =>
  copyText(
    report.map((s) => `## ${s.title}\n` + s.items.map((i) => `${marks[i.level]} ${i.text}`).join('\n')).join('\n\n'),
    $('copyreport'),
  );

panels.audit = {
  show: () => report.length || analyse(),
  refresh: analyse,
  page: () => {
    report = [];
    if (tab === 'audit') analyse();
    else $('report').textContent = '';
  },
  reset: () => panels.audit.page(),
};
