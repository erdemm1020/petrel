// Ce que Petrel appelle dans l'interface, et la barre du haut.
let docked = 'bottom';

const setPicking = (on) => {
  $('pick').classList.toggle('on', on);
  agent('pick', on);
};
const every = (method) => Object.values(panels).forEach((panel) => panel[method]?.());

for (const choice of all('[data-tab]')) choice.onclick = () => showTab(choice.dataset.tab);
$('pick').onclick = () => setPicking(!$('pick').classList.contains('on'));
$('refresh').onclick = () => panels[tab]?.refresh?.();
$('reload').onclick = () => post({ cmd: 'reload' });
$('dock').onclick = () => post({ cmd: 'dock', side: docked === 'bottom' ? 'right' : 'bottom' });
$('close').onclick = () => post({ cmd: 'close' });

// Glisser la barre d'outils change la hauteur du panneau (sa largeur quand il est à droite).
document.querySelector('header').onmousedown = (down) => {
  if (down.button !== 0 || down.target.closest('button')) return;
  down.preventDefault();
  const along = (event) => (docked === 'right' ? event.screenX : event.screenY);
  let last = along(down);
  const move = (event) => {
    if (along(event) !== last) post({ cmd: 'resize', delta: along(event) - last });
    last = along(event);
  };
  const up = () => {
    removeEventListener('mousemove', move);
    removeEventListener('mouseup', up);
    post({ cmd: 'resized' });
  };
  addEventListener('mousemove', move);
  addEventListener('mouseup', up);
};

window.petrel = {
  reply: (req, value) => {
    waiting.get(req)?.(value);
    waiting.delete(req);
  },
  console: (level, text) => (level === 'net' ? panels.network.received(text) : panels.console.receive(level, text)),
  picked: (chain) => {
    $('pick').classList.remove('on');
    reveal(chain);
  },
  reveal,
  // Appelé dès que la nouvelle page remplace l'ancienne : ses messages suivent ce repère.
  committed: () => {
    panels.network.committed();
    log('input', '— nouvelle page —');
  },
  // La page a changé : ce qui attendait une réponse n'en aura plus.
  navigated: () => {
    waiting.clear();
    $('pick').classList.remove('on');
    every('page');
  },
  reset: () => {
    waiting.clear();
    $('pick').classList.remove('on');
    every('reset');
  },
  // Le bord auquel Petrel a ancré le panneau.
  docked: (side) => {
    docked = side;
    document.body.classList.toggle('right', side === 'right');
  },
  show: showTab,
};

hint();
loadTree();
