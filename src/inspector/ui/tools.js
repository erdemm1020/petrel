// Onglet « Outils » : voir la page comme un autre appareil, aides visuelles, captures.
const devices = [
  ['Fenêtre normale', 0, 0, ''],
  ['iPhone SE', 375, 667, 'iphone'],
  ['iPhone 16', 393, 852, 'iphone'],
  ['iPhone 16 Pro Max', 440, 956, 'iphone'],
  ['Android', 412, 915, 'android'],
  ['iPad mini', 744, 1133, 'ipad'],
  ['iPad', 820, 1180, 'ipad'],
  ['Portable 1280', 1280, 800, ''],
  ['Taille libre', -1, -1, ''],
];
const agents = {
  '': ['Petrel (comme Safari)', ''],
  chrome: ['Chrome sur Mac', 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36'],
  firefox: ['Firefox sur Mac', 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10.15; rv:143.0) Gecko/20100101 Firefox/143.0'],
  iphone: ['Safari sur iPhone', 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Mobile/15E148 Safari/604.1'],
  ipad: ['Safari sur iPad', 'Mozilla/5.0 (iPad; CPU OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Mobile/15E148 Safari/604.1'],
  android: ['Chrome sur Android', 'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36'],
  google: ['Robot de Google', 'Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)'],
};

for (const [name] of devices) $('device').append(new Option(name, name));
for (const [key, [name]] of Object.entries(agents)) $('agentname').append(new Option(name, key));

const emulation = () => ({
  width: Number($('devicewidth').value) || 0,
  height: Number($('deviceheight').value) || 0,
  agent: agents[$('agentname').value][1],
  scheme: $('scheme').value,
  media: $('media').value,
  blockScripts: $('scripts').value === 'off',
});
const emulate = () => post({ cmd: 'emulate', state: emulation() });

$('device').onchange = () => {
  const [, width, height, agentName] = devices.find((d) => d[0] === $('device').value);
  if (width < 0) return $('devicewidth').focus();
  $('devicewidth').value = width || '';
  $('deviceheight').value = height || '';
  $('agentname').value = agentName;
  emulate();
};
$('devicewidth').onchange = $('deviceheight').onchange = () => {
  $('device').value = 'Taille libre';
  emulate();
};
$('rotate').onclick = () => {
  [$('devicewidth').value, $('deviceheight').value] = [$('deviceheight').value, $('devicewidth').value];
  emulate();
};
for (const id of ['agentname', 'scheme', 'media', 'scripts']) {
  $(id).onchange = () => {
    emulate();
    // Ces deux-là ne valent que pour une page chargée ainsi.
    if (id === 'agentname' || id === 'scripts') post({ cmd: 'reload' });
  };
}

for (const node of all('[data-aid]')) {
  node.onclick = () => {
    const on = node.classList.toggle('on');
    agent('aid', { name: node.dataset.aid, on });
  };
}

const capture = (node, kind) => async () => flash(node, (await ask({ cmd: 'shot', kind })) ? 'Enregistré ✓' : 'Échec');
$('shotview').onclick = capture($('shotview'), 'visible');
$('shotpage').onclick = capture($('shotpage'), 'page');
$('eyedropper').onclick = async () => {
  const color = await ask({ cmd: 'pickColor' });
  if (!color) return;
  post({ cmd: 'copy', text: color });
  $('color').textContent = '';
  const swatch = el('span', 'swatch');
  swatch.style.backgroundColor = color;
  $('color').append(swatch, `${color} copié`);
};
$('hardreload').onclick = () => post({ cmd: 'reload', hard: true });
confirmed($('wipe'), async () => {
  await ask({ cmd: 'clearSite' });
  $('toolnote').textContent = 'Données du site effacées.';
});

panels.tools = {
  // Les aides disparaissent avec la page ; l'écran simulé, lui, reste.
  page: () => all('[data-aid]').forEach((node) => node.classList.remove('on')),
  reset: () => {
    for (const id of ['devicewidth', 'deviceheight', 'agentname', 'scheme', 'media', 'scripts']) $(id).value = '';
    $('device').selectedIndex = 0;
    panels.tools.page();
  },
};
