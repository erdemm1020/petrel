// Code exécuté dans la page inspectée, dans un monde JavaScript à part : la page ne le voit pas et ne
// peut pas le modifier. Il lit le document, surligne, et n'y écrit que ce que l'utilisateur demande.
// Le document : arbre, surlignage, recherche, modifications.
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
    node.localName !== 'petrel-overlay' &&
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

  // Chaque modification laisse de quoi la défaire.
  const undone = [];
  const remember = (revert) => {
    undone.push(revert);
    if (undone.length > 200) undone.shift();
  };
  // Remettre un nœud exactement où il était.
  const keepPlace = (node) => {
    const parent = node.parentNode;
    const after = node.nextSibling;
    return () => parent.insertBefore(node, after?.parentNode === parent ? after : null);
  };

  const xpath = (id) => {
    const parts = [];
    for (let node = element(id); node; node = node.parentElement) {
      const same = [...(node.parentNode?.children || [])].filter((n) => n.localName === node.localName);
      parts.unshift(same.length > 1 ? `${node.localName}[${same.indexOf(node) + 1}]` : node.localName);
    }
    return '/' + parts.join('/');
  };

  const nameOf = (node) =>
    node.localName +
    (node.id ? '#' + node.id : '') +
    (typeof node.className === 'string' && node.className.trim() ? '.' + node.className.trim().split(/\s+/)[0] : '');

  Object.assign(api, {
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
    // Le fil d'Ariane : les éléments de la racine à celui-ci.
    crumbs: (id) => {
      const list = [];
      for (let n = element(id); n; n = n.parentElement) list.unshift({ id: idOf(n), label: cut(nameOf(n), 40) });
      return list;
    },
    highlight,
    unhighlight,
    at,
    pick,
    search,
    selector,
    xpath,
    jsPath: (id) => (element(id) ? `document.querySelector(${JSON.stringify(selector(id))})` : null),
    html: (id) => element(id)?.outerHTML ?? null,
    scrollTo: (id) => {
      element(id)?.scrollIntoView({ block: 'center', inline: 'center' });
      return highlight(id);
    },
    // La place de l'élément dans la fenêtre, pour le photographier.
    rect: (id) => {
      const node = element(id);
      if (!node) return null;
      node.scrollIntoView({ block: 'nearest', inline: 'nearest' });
      unhighlight();
      const box = node.getBoundingClientRect();
      return { x: box.x, y: box.y, width: box.width, height: box.height };
    },

    // Modifications demandées depuis l'inspecteur.
    setAttribute: ({ id, name, value }) => {
      const node = element(id);
      if (!node) return false;
      const before = node.getAttribute(name);
      try {
        node.setAttribute(name, value);
      } catch {
        return false; // nom d'attribut impossible
      }
      remember(() => (before === null ? node.removeAttribute(name) : node.setAttribute(name, before)));
      return true;
    },
    removeAttribute: ({ id, name }) => {
      const node = element(id);
      if (!node?.hasAttribute(name)) return false;
      const before = node.getAttribute(name);
      node.removeAttribute(name);
      remember(() => node.setAttribute(name, before));
      return true;
    },
    setText: ({ id, value }) => {
      const node = nodes.get(id);
      if (!node) return false;
      if (node.nodeType === 1) {
        const before = [...node.childNodes];
        node.textContent = value;
        remember(() => node.replaceChildren(...before));
      } else {
        const before = node.nodeValue;
        node.nodeValue = value;
        remember(() => (node.nodeValue = before));
      }
      return true;
    },
    // Un <template> analyse sans exécuter : les scripts collés ne partent pas.
    setHTML: ({ id, value }) => {
      const node = element(id);
      if (!node?.parentElement) return false;
      const holder = document.createElement('template');
      holder.innerHTML = value;
      const added = [...holder.content.childNodes];
      const back = keepPlace(node);
      node.replaceWith(holder.content);
      remember(() => {
        back();
        for (const other of added) other.remove();
      });
      // Le premier élément obtenu : c'est lui que l'arbre doit resélectionner.
      const first = added.find((other) => other.nodeType === 1);
      return first ? idOf(first) : true;
    },
    duplicate: (id) => {
      const node = element(id);
      if (!node?.parentElement) return false;
      const twin = node.cloneNode(true);
      node.after(twin);
      remember(() => twin.remove());
      return true;
    },
    addStyle: ({ id, css }) => {
      const node = element(id);
      if (!node) return false;
      const before = node.style.cssText;
      node.style.cssText = `${before}${before && !before.trim().endsWith(';') ? ';' : ''} ${css}`;
      if (node.style.cssText === before) return false;
      remember(() => (node.style.cssText = before));
      return true;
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
      const back = keepPlace(node);
      node.remove();
      remember(back);
      return true;
    },
    undo: () => {
      const revert = undone.pop();
      revert?.();
      return !!revert;
    },
    // Marque l'élément que la console appellera $0.
    mark: (id) => {
      const node = element(id);
      // La console ne cherche que dans le document : rien n'est laissé dans un shadow root.
      if (node?.getRootNode() === document) node.setAttribute('data-petrel-0', '');
      return true;
    },
  });
