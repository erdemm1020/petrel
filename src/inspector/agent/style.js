  // Les styles d'un élément : règles modifiables, valeurs calculées, boîte, accessibilité.

  // « a: b; c: url("x;y") » → [['a','b'], ['c','url("x;y")']] : les « ; » entre guillemets ou parenthèses restent.
  const declarations = (text) => {
    const list = [];
    let part = '';
    let quote = '';
    let depth = 0;
    for (const c of text + ';') {
      if (quote) {
        if (c === quote) quote = '';
      } else if (c === '"' || c === "'") quote = c;
      else if (c === '(') depth++;
      else if (c === ')') depth--;
      else if (c === ';' && depth <= 0) {
        const colon = part.indexOf(':');
        if (colon > 0) list.push([part.slice(0, colon).trim(), part.slice(colon + 1).trim()]);
        part = '';
        continue;
      }
      part += c;
    }
    return list;
  };

  const sheets = []; // les blocs de style affichés : leur numéro sert à les modifier
  const disabled = new WeakMap(); // bloc → déclarations décochées (nom → valeur)

  const block = (style, selector, context) => {
    let ref = sheets.indexOf(style);
    if (ref < 0) ref = sheets.push(style) - 1;
    const on = declarations(style.cssText).map(([name, value]) => ({ name, value: cut(value, 500), on: true }));
    const off = [...(disabled.get(style) || [])]
      .filter(([name]) => !on.some((d) => d.name === name))
      .map(([name, value]) => ({ name, value, on: false }));
    return { ref, selector, context, list: [...on, ...off] };
  };

  // Les règles des feuilles de style qui visent l'élément, dans l'ordre d'application.
  const rules = (node) => {
    const list = [];
    let unreadable = 0;
    const matches = (selector) => {
      try {
        return node.matches(selector);
      } catch {
        return false;
      }
    };
    const visit = (all, context) => {
      for (const rule of all) {
        if (list.length >= 100) return;
        if (rule.styleSheet !== undefined) {
          read(rule.styleSheet, context);
        } else if (rule.selectorText !== undefined) {
          if (matches(rule.selectorText)) list.push(block(rule.style, cut(rule.selectorText, 300), context));
          if (rule.cssRules?.length) visit(rule.cssRules, context);
        } else if (rule.media !== undefined) {
          if (matchMedia(rule.media.mediaText).matches) visit(rule.cssRules, `@media ${rule.media.mediaText}`);
        } else if (rule.cssRules) {
          const unsupported = rule instanceof CSSSupportsRule && !CSS.supports(rule.conditionText);
          if (!unsupported) visit(rule.cssRules, context);
        }
      }
    };
    const read = (sheet, context) => {
      try {
        if (sheet && !sheet.disabled && !ownSheets.has(sheet)) visit(sheet.cssRules, context);
      } catch {
        unreadable++; // feuille d'un autre site : le navigateur en interdit la lecture
      }
    };
    const root = node.getRootNode();
    for (const sheet of [...(root.styleSheets || []), ...(root.adoptedStyleSheets || [])]) read(sheet, '');
    return { list, unreadable };
  };

  // Les feuilles ajoutées par l'inspecteur (contours, grille…) : jamais montrées comme celles de la page.
  const ownSheets = new WeakSet();

  // Une couleur CSS quelconque (oklch, color()…) en [r, v, b, a], en la peignant sur un pixel.
  let brush = null;
  const rgba = (color) => {
    brush ||= Object.assign(document.createElement('canvas'), { width: 1, height: 1 }).getContext('2d', {
      willReadFrequently: true,
    });
    brush.clearRect(0, 0, 1, 1);
    brush.fillStyle = '#000';
    brush.fillStyle = color;
    brush.fillRect(0, 0, 1, 1);
    const [r, g, b, a] = brush.getImageData(0, 0, 1, 1).data;
    return [r, g, b, a / 255];
  };
  const luminance = ([r, g, b]) => {
    const linear = (v) => ((v /= 255) <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4);
    return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b);
  };
  // Contraste du texte sur le premier fond opaque en remontant ; null si une image est en travers.
  const contrast = (node) => {
    let background = [255, 255, 255, 1];
    for (let n = node; n; n = n.parentElement) {
      const style = getComputedStyle(n);
      if (style.backgroundImage !== 'none') return null;
      const color = rgba(style.backgroundColor);
      if (color[3] > 0.5) {
        background = color;
        break;
      }
    }
    const [a, b] = [luminance(rgba(getComputedStyle(node).color)), luminance(background)];
    return Math.round(((Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05)) * 100) / 100;
  };

  const roles = {
    a: 'lien', button: 'bouton', img: 'image', nav: 'navigation', main: 'contenu principal', header: 'en-tête',
    footer: 'pied de page', aside: 'complément', form: 'formulaire', input: 'champ', select: 'liste',
    textarea: 'zone de texte', table: 'tableau', ul: 'liste', ol: 'liste', li: 'élément de liste',
    h1: 'titre 1', h2: 'titre 2', h3: 'titre 3', h4: 'titre 4', h5: 'titre 5', h6: 'titre 6', dialog: 'dialogue',
  };
  // Le nom qu'un lecteur d'écran dirait, dans les cas courants.
  const accessibleName = (node) => {
    const byId = (node.getAttribute('aria-labelledby') || '')
      .split(/\s+/)
      .map((id) => node.getRootNode().getElementById?.(id)?.textContent || '')
      .join(' ')
      .trim();
    const labels = node.labels ? [...node.labels].map((l) => l.textContent).join(' ').trim() : '';
    const text = /^(a|button|h[1-6]|label|li|summary|option)$/.test(node.localName) ? node.textContent : '';
    const value = /^(submit|button|reset)$/.test(node.type) ? node.value : '';
    const inner = node.querySelector?.('img[alt]')?.getAttribute('alt') || '';
    const name =
      byId || node.getAttribute('aria-label') || labels || node.getAttribute('alt') || value || text.trim() || inner ||
      node.getAttribute('title') || '';
    return cut(name.trim().replace(/\s+/g, ' '), 200);
  };

  const useful = [
    'display', 'position', 'width', 'height', 'color', 'background-color', 'background-image',
    'font-family', 'font-size', 'font-weight', 'line-height', 'text-align', 'flex-direction',
    'justify-content', 'align-items', 'gap', 'grid-template-columns', 'overflow', 'z-index',
    'opacity', 'border-radius', 'box-shadow', 'transform', 'cursor', 'visibility',
  ];
  const trivial = ['none', 'normal', 'auto', 'visible', 'static', '1'];

  const computed = ({ id, every }) => {
    const node = element(id);
    if (!node) return [];
    const style = getComputedStyle(node);
    const names = every ? [...style] : useful;
    return names
      .map((p) => [p, cut(style.getPropertyValue(p), 300)])
      .filter(([, v]) => v && (every || !trivial.includes(v)));
  };

  const pseudo = (node) =>
    ['::before', '::after']
      .map((name) => [name, getComputedStyle(node, name).content])
      .filter(([, content]) => content && content !== 'none' && content !== 'normal');

  const details = (id) => {
    const node = element(id);
    if (!node) return null;
    const style = getComputedStyle(node);
    const box = node.getBoundingClientRect();
    const sides = (name, suffix = '') =>
      ['top', 'right', 'bottom', 'left'].map((s) => parseFloat(style.getPropertyValue(`${name}-${s}${suffix}`)) || 0);
    const margin = sides('margin');
    const border = sides('border', '-width');
    const padding = sides('padding');
    const round = (value) => Math.round(Math.max(value, 0) * 10) / 10;
    const matched = rules(node);
    const hasText = [...node.childNodes].some((n) => n.nodeType === 3 && n.nodeValue.trim());
    return {
      tag: node.localName,
      attributes: [...node.attributes].map((a) => [a.name, cut(a.value, 2000)]),
      box: {
        x: Math.round(box.x),
        y: Math.round(box.y),
        width: round(box.width),
        height: round(box.height),
        content: [
          round(box.width - border[1] - border[3] - padding[1] - padding[3]),
          round(box.height - border[0] - border[2] - padding[0] - padding[2]),
        ],
        margin,
        border,
        padding,
      },
      inline: node.style ? block(node.style, 'element.style', '') : null,
      rules: matched,
      styles: computed({ id }),
      pseudo: pseudo(node),
      access: {
        role: node.getAttribute('role') || roles[node.localName] || '',
        name: accessibleName(node),
        contrast: hasText ? contrast(node) : null,
        focusable: node.tabIndex >= 0,
        aria: [...node.attributes].filter((a) => a.name.startsWith('aria-')).map((a) => [a.name, cut(a.value, 200)]),
      },
      font: hasText ? `${style.fontWeight} ${style.fontSize} / ${style.lineHeight} ${style.fontFamily}` : '',
      html: cut(node.outerHTML, 20000),
    };
  };

  Object.assign(api, {
    details,
    computed,
    // Une déclaration d'un bloc affiché : valeur changée, décochée, recochée ou retirée (valeur vide).
    setDecl: ({ ref, name, value, on }) => {
      const style = sheets[ref];
      if (!style) return false;
      const before = style.cssText;
      const off = disabled.get(style) || new Map();
      disabled.set(style, off);
      const restore = () => (style.cssText = before);
      if (!on) {
        off.set(name, value);
        style.removeProperty(name);
      } else {
        off.delete(name);
        const important = /\s*!\s*important\s*$/i.test(value);
        const plain = value.replace(/\s*!\s*important\s*$/i, '');
        if (plain) style.setProperty(name, plain, important ? 'important' : '');
        else style.removeProperty(name);
      }
      if (style.cssText === before) return false;
      remember(restore);
      return true;
    },
    styleText: (id) => {
      const list = computed({ id, every: false });
      return list.length ? list.map(([name, value]) => `${name}: ${value};`).join('\n') : null;
    },
  });
