  // L'analyse de la page : vitesse, poids, accessibilité, sécurité, référencement.

  const item = (level, text, node) => ({ level, text: cut(text, 300), id: node ? idOf(node) : 0 });
  const some = (selector) => [...document.querySelectorAll(selector)];
  // Une liste d'éléments fautifs : un titre avec le compte, puis les premiers.
  const offenders = (out, level, title, list, describe) => {
    if (!list.length) return;
    out.push(item(level, `${title} : ${list.length}`));
    for (const node of list.slice(0, 8)) out.push(item('info', '   ' + describe(node), node));
  };
  const short = (node) => cut(node.outerHTML.replace(/\s+/g, ' '), 100);
  const ms = (value) => `${Math.round(value)} ms`;
  const weight = (bytes) =>
    bytes < 1024 ? `${bytes} o` : bytes < 1048576 ? `${Math.round(bytes / 1024)} Ko` : `${(bytes / 1048576).toFixed(1)} Mo`;

  const speed = () => {
    const out = [];
    const nav = performance.getEntriesByType('navigation')[0];
    if (nav) {
      out.push(item(nav.responseStart > 800 ? 'warn' : 'ok', `Premier octet : ${ms(nav.responseStart)}`));
      out.push(item('info', `Document prêt : ${ms(nav.domContentLoadedEventEnd)}`));
      out.push(item(nav.loadEventEnd > 4000 ? 'warn' : 'ok', `Chargement complet : ${ms(nav.loadEventEnd)}`));
    }
    for (const paint of performance.getEntriesByType('paint')) {
      out.push(item(paint.startTime > 2500 ? 'warn' : 'ok', `${paint.name} : ${ms(paint.startTime)}`));
    }
    const all = some('*');
    let depth = 0;
    for (const node of all) {
      let level = 0;
      for (let n = node; n; n = n.parentElement) level++;
      depth = Math.max(depth, level);
    }
    out.push(item(all.length > 1500 ? 'warn' : 'ok', `Éléments : ${all.length}, profondeur ${depth}`));
    const byType = new Map();
    let total = 0;
    for (const r of performance.getEntriesByType('resource')) {
      const size = r.transferSize || r.encodedBodySize || 0;
      total += size;
      const [count, sum] = byType.get(r.initiatorType) || [0, 0];
      byType.set(r.initiatorType, [count + 1, sum + size]);
    }
    out.push(item(total > 3145728 ? 'warn' : 'ok', `Poids des ressources mesurées : ${weight(total)}`));
    for (const [type, [count, sum]] of [...byType].sort((a, b) => b[1][1] - a[1][1])) {
      out.push(item('info', `   ${type} : ${count} · ${weight(sum)}`));
    }
    offenders(
      out,
      'warn',
      'Images bien plus grandes que leur affichage',
      some('img').filter((i) => i.clientWidth > 0 && i.naturalWidth > i.clientWidth * devicePixelRatio * 1.5),
      (i) => `${i.naturalWidth} px affichée en ${i.clientWidth} px : ${cut(i.currentSrc, 80)}`,
    );
    return out;
  };

  const accessibility = () => {
    const out = [];
    if (!document.documentElement.lang) out.push(item('bad', 'Langue de la page absente (<html lang>)'));
    offenders(out, 'bad', 'Images sans texte de remplacement', some('img:not([alt])'), short);
    offenders(
      out,
      'bad',
      'Champs sans étiquette',
      some('input:not([type=hidden]):not([type=submit]):not([type=button]), select, textarea').filter(
        (n) => !accessibleName(n),
      ),
      short,
    );
    offenders(out, 'bad', 'Liens et boutons sans nom', some('a[href], button').filter((n) => !accessibleName(n)), short);
    let previous = 0;
    offenders(
      out,
      'warn',
      'Titres qui sautent un niveau',
      some('h1,h2,h3,h4,h5,h6').filter((h) => {
        const level = Number(h.localName[1]);
        const jump = previous && level > previous + 1;
        previous = level;
        return jump;
      }),
      short,
    );
    const seen = new Set();
    offenders(out, 'warn', 'Identifiants en double', some('[id]').filter((n) => seen.has(n.id) || !seen.add(n.id)), short);
    const texts = some('p, span, a, li, h1, h2, h3, button, label, td')
      .filter((n) => n.offsetParent && [...n.childNodes].some((c) => c.nodeType === 3 && c.nodeValue.trim()))
      .slice(0, 400);
    offenders(
      out,
      'warn',
      'Texte au contraste insuffisant (moins de 4,5)',
      texts.filter((n) => (contrast(n) ?? 21) < 4.5),
      (n) => `${contrast(n)} : ${cut(n.textContent.trim(), 60)}`,
    );
    if (!out.length) out.push(item('ok', 'Aucun problème courant trouvé'));
    return out;
  };

  const security = () => {
    const out = [];
    const local = /^(localhost|127\.|\[::1\])/.test(location.host);
    out.push(
      location.protocol === 'https:'
        ? item('ok', 'Page servie en HTTPS')
        : item(local ? 'info' : 'bad', `Page servie en ${location.protocol.slice(0, -1).toUpperCase()}`),
    );
    if (location.protocol === 'https:') {
      offenders(
        out,
        'bad',
        'Contenu non chiffré dans une page chiffrée',
        some('[src^="http:"], link[href^="http:"]'),
        short,
      );
    }
    offenders(out, 'bad', 'Formulaires envoyés sans chiffrement', some('form[action^="http:"]'), short);
    offenders(
      out,
      'warn',
      'Liens vers un nouvel onglet sans rel="noopener"',
      some('a[target=_blank]:not([rel~=noopener]):not([rel~=noreferrer])'),
      short,
    );
    const hosts = new Set(performance.getEntriesByType('resource').map((r) => new URL(r.name).host));
    hosts.delete(location.host);
    hosts.delete('');
    out.push(item(hosts.size > 10 ? 'warn' : 'info', `Autres domaines contactés : ${hosts.size}`));
    for (const host of [...hosts].sort().slice(0, 40)) out.push(item('info', '   ' + host));
    return out;
  };

  const referencing = () => {
    const out = [];
    const title = document.title.trim();
    out.push(item(title.length >= 10 && title.length <= 65 ? 'ok' : 'warn', `Titre (${title.length} car.) : ${title}`));
    const description = document.querySelector('meta[name=description]')?.content || '';
    out.push(
      description
        ? item(description.length <= 170 ? 'ok' : 'warn', `Description (${description.length} car.) : ${description}`)
        : item('warn', 'Pas de description'),
    );
    const h1 = some('h1');
    out.push(item(h1.length === 1 ? 'ok' : 'warn', `Titres de niveau 1 : ${h1.length}`, h1[0]));
    const canonical = document.querySelector('link[rel=canonical]')?.href;
    out.push(item(canonical ? 'ok' : 'info', canonical ? `Adresse canonique : ${canonical}` : 'Pas d’adresse canonique'));
    out.push(item(document.querySelector('meta[name=viewport]') ? 'ok' : 'warn', 'Balise viewport (mobiles)'));
    out.push(item(document.doctype ? 'ok' : 'warn', 'Déclaration <!doctype>'));
    out.push(item('info', `Encodage : ${document.characterSet}`));
    for (const meta of some('meta[name], meta[property]').slice(0, 40)) {
      out.push(item('info', `   ${meta.getAttribute('name') || meta.getAttribute('property')} : ${meta.content}`, meta));
    }
    return out;
  };

  Object.assign(api, {
    audit: () => [
      { title: 'Vitesse', items: speed() },
      { title: 'Accessibilité', items: accessibility() },
      { title: 'Sécurité', items: security() },
      { title: 'Référencement', items: referencing() },
    ],
    // Images par seconde pendant deux secondes.
    fps: () =>
      new Promise((resolve) => {
        let frames = 0;
        const start = performance.now();
        const tick = (now) => {
          frames++;
          if (now - start < 2000) return requestAnimationFrame(tick);
          resolve(Math.round((frames * 1000) / (now - start)));
        };
        requestAnimationFrame(tick);
        setTimeout(() => resolve(0), 3000); // page non dessinée : pas de cadence à mesurer
      }),
  });
