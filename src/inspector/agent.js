// Code exécuté dans la page inspectée, dans un monde JavaScript à part : la page ne le voit pas et ne
// peut pas le modifier. Il lit le document, surligne, et n'y écrit que ce que l'utilisateur demande.
globalThis.__petrelInspector ||= (() => {
  const nodes = new Map(); // id → nœud
  const ids = new WeakMap(); // nœud → id
  const hidden = new WeakMap(); // élément masqué → visibilité d'avant
  let next = 1;
  let frame = null;
  let picking = null;
  let found = [];
  let query = null;
  let cursor = 0;

  const idOf = (node) => {
    let id = ids.get(node);
    if (!id) {
      id = next++;
      ids.set(node, id);
      nodes.set(id, node);
    }
    return id;
  };
  const element = (id) => {
    const node = nodes.get(id);
    return node?.nodeType === 1 && node.isConnected ? node : null;
  };
  const cut = (text, max) => (text.length > max ? text.slice(0, max) + '…' : text);
  const shown = (node) =>
    node !== frame &&
    (node.nodeType === 1 || (node.nodeType === 3 && node.nodeValue.trim()) || node.nodeType === 8);
  const childrenOf = (node) => [...(node.shadowRoot?.childNodes || []), ...node.childNodes].filter(shown);

  const summary = (node) => {
    if (node.nodeType !== 1) {
      return {
        id: idOf(node),
        kind: node.nodeType === 8 ? 'comment' : 'text',
        text: cut(node.nodeValue.trim().replace(/\s+/g, ' '), 200),
        count: 0,
      };
    }
    const attributes = [...node.attributes].slice(0, 12).map((a) => [a.name, cut(a.value, 80)]);
    const kids = childrenOf(node);
    const onlyText = kids.length === 1 && kids[0].nodeType === 3 && kids[0].nodeValue.trim().length < 80;
    return {
      id: idOf(node),
      kind: 'element',
      tag: node.localName,
      attributes,
      text: onlyText ? kids[0].nodeValue.trim() : '',
      count: onlyText ? 0 : kids.length,
    };
  };

  const highlight = (id) => {
    const node = nodes.get(id);
    const target = node?.nodeType === 1 ? node : node?.parentElement;
    if (!target?.isConnected) return unhighlight();
    const box = target.getBoundingClientRect();
    if (!frame) {
      frame = document.createElement('petrel-highlight');
      frame.style.cssText =
        'position:fixed;pointer-events:none;z-index:2147483647;margin:0;padding:0;' +
        'background:rgba(70,150,255,.25);outline:1.5px solid rgb(70,150,255)';
    }
    Object.assign(frame.style, {
      left: box.x + 'px',
      top: box.y + 'px',
      width: box.width + 'px',
      height: box.height + 'px',
    });
    document.documentElement.appendChild(frame);
    return true;
  };
  const unhighlight = () => {
    frame?.remove();
    return false;
  };

  // Chemin de la racine au nœud, pour déplier l'arbre jusqu'à lui.
  const path = (node) => {
    const chain = [];
    for (let n = node; n && n !== document; n = n.parentNode || n.host) {
      if (n.nodeType !== 11) chain.unshift(idOf(n));
    }
    return chain;
  };

  const at = ({ x, y }) => {
    const node = document.elementFromPoint(x, y);
    return node ? path(node) : null;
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
          if (matches(rule.selectorText)) {
            list.push({ selector: cut(rule.selectorText, 300), css: cut(rule.style.cssText, 1000), context });
          }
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
        if (sheet && !sheet.disabled) visit(sheet.cssRules, context);
      } catch {
        unreadable++; // feuille d'un autre site : le navigateur en interdit la lecture
      }
    };
    const root = node.getRootNode();
    for (const sheet of [...(root.styleSheets || []), ...(root.adoptedStyleSheets || [])]) read(sheet, '');
    return { list, unreadable };
  };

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
    const wanted = [
      'display', 'position', 'width', 'height', 'color', 'background-color', 'background-image',
      'font-family', 'font-size', 'font-weight', 'line-height', 'text-align', 'flex-direction',
      'justify-content', 'align-items', 'gap', 'grid-template-columns', 'overflow', 'z-index',
      'opacity', 'border-radius', 'box-shadow', 'transform', 'cursor', 'visibility',
    ];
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
      rules: rules(node),
      styles: wanted
        .map((p) => [p, cut(style.getPropertyValue(p), 200)])
        .filter(([, v]) => v && !['none', 'normal', 'auto', 'visible', 'static', '1'].includes(v)),
      html: cut(node.outerHTML, 20000),
    };
  };

  // Un sélecteur CSS qui ne désigne que cet élément.
  const selector = (id) => {
    let node = element(id);
    const parts = [];
    while (node) {
      if (node.id && node.getRootNode().querySelectorAll('#' + CSS.escape(node.id)).length === 1) {
        parts.unshift('#' + CSS.escape(node.id));
        break;
      }
      let part = CSS.escape(node.localName);
      const siblings = [...(node.parentNode?.children || [])].filter((n) => n.localName === node.localName);
      if (siblings.length > 1) part += `:nth-of-type(${siblings.indexOf(node) + 1})`;
      parts.unshift(part);
      node = node.parentElement;
    }
    return parts.join(' > ');
  };

  const all = function* (node) {
    yield node;
    for (const child of childrenOf(node)) yield* all(child);
  };

  // Sélecteur CSS s'il désigne quelque chose, sinon texte. La même recherche passe au suivant.
  const search = (text) => {
    if (text !== query) {
      query = text;
      cursor = 0;
      try {
        found = [...document.querySelectorAll(text)];
      } catch {
        found = [];
      }
      if (!found.length) {
        const needle = text.toLowerCase();
        found = [...all(document.documentElement)].filter((node) =>
          node.nodeType === 1
            ? node.localName.includes(needle) ||
              [...node.attributes].some((a) => `${a.name}="${a.value}"`.toLowerCase().includes(needle))
            : node.nodeValue.toLowerCase().includes(needle),
        );
      }
    } else {
      cursor++;
    }
    const live = found.filter((node) => node.isConnected && node !== frame);
    if (!live.length) return { count: 0, index: 0, chain: null };
    cursor %= live.length;
    return { count: live.length, index: cursor + 1, chain: path(live[cursor]) };
  };

  const pick = (on) => {
    if (picking) {
      for (const [type, listener] of picking) removeEventListener(type, listener, true);
      picking = null;
      unhighlight();
    }
    if (!on) return false;
    const stop = (e) => {
      e.preventDefault();
      e.stopImmediatePropagation();
    };
    const move = (e) => highlight(idOf(e.composedPath()[0]));
    const click = (e) => {
      stop(e);
      const chain = path(e.composedPath()[0]);
      pick(false);
      window.webkit.messageHandlers.petrelPick.postMessage(chain);
    };
    picking = [
      ['mousemove', move],
      ['mousedown', stop],
      ['mouseup', stop],
      ['click', click],
    ];
    for (const [type, listener] of picking) addEventListener(type, listener, true);
    return true;
  };

  return {
    root: () => summary(document.documentElement),
    children: (id) => {
      const node = nodes.get(id);
      if (!node) return [];
      const kids = childrenOf(node);
      const list = kids.slice(0, 500).map(summary);
      if (kids.length > 500) list.push({ id: 0, kind: 'comment', text: `${kids.length - 500} de plus`, count: 0 });
      return list;
    },
    summary: (id) => (nodes.get(id)?.isConnected ? summary(nodes.get(id)) : null),
    details,
    highlight,
    unhighlight,
    at,
    pick,
    search,
    selector,
    html: (id) => element(id)?.outerHTML ?? null,

    // Modifications demandées depuis l'inspecteur.
    setAttribute: ({ id, name, value }) => {
      element(id)?.setAttribute(name, value);
      return true;
    },
    setText: ({ id, value }) => {
      const node = nodes.get(id);
      if (node?.nodeType === 1) node.textContent = value;
      else if (node) node.nodeValue = value;
      return true;
    },
    addStyle: ({ id, css }) => {
      const node = element(id);
      if (!node) return false;
      const before = node.style.cssText;
      node.style.cssText = `${before}${before && !before.trim().endsWith(';') ? ';' : ''} ${css}`;
      return node.style.cssText !== before;
    },
    hide: (id) => {
      const node = element(id);
      if (!node) return false;
      if (hidden.has(node)) {
        node.style.visibility = hidden.get(node);
        hidden.delete(node);
      } else {
        hidden.set(node, node.style.visibility);
        node.style.visibility = 'hidden';
      }
      return true;
    },
    remove: (id) => {
      const node = nodes.get(id);
      if (!node || node === document.documentElement) return false;
      node.remove();
      return true;
    },
    // Marque l'élément que la console appellera $0.
    mark: (id) => {
      const node = element(id);
      // La console ne cherche que dans le document : rien n'est laissé dans un shadow root.
      if (node?.getRootNode() === document) node.setAttribute('data-petrel-0', '');
      return true;
    },

    network: () =>
      [...performance.getEntriesByType('navigation'), ...performance.getEntriesByType('resource')]
        .slice(-600)
        .map((e) => ({
          url: cut(e.name, 600),
          type: e.entryType === 'navigation' ? 'document' : e.initiatorType,
          status: e.responseStatus || 0,
          size: e.transferSize || e.encodedBodySize || 0,
          start: Math.round(e.startTime),
          time: Math.round(e.duration),
        })),
  };
})();
