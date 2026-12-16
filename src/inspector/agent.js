// Code exécuté dans la page inspectée, dans un monde JavaScript à part : la page ne le voit pas et ne
// peut pas le modifier. Il ne fait que lire le document et dessiner un cadre de surbrillance.
globalThis.__petrelInspector ||= (() => {
  const nodes = new Map(); // id → nœud
  const ids = new WeakMap(); // nœud → id
  let next = 1;
  let frame = null;
  let picking = null;

  const idOf = (node) => {
    let id = ids.get(node);
    if (!id) {
      id = next++;
      ids.set(node, id);
      nodes.set(id, node);
    }
    return id;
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
    const element = node?.nodeType === 1 ? node : node?.parentElement;
    if (!element?.isConnected) return unhighlight();
    const box = element.getBoundingClientRect();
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

  const details = (id) => {
    const node = nodes.get(id);
    if (!node || node.nodeType !== 1) return null;
    const style = getComputedStyle(node);
    const box = node.getBoundingClientRect();
    const sides = (name, suffix = '') =>
      ['top', 'right', 'bottom', 'left'].map((s) => parseFloat(style.getPropertyValue(`${name}-${s}${suffix}`)) || 0);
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
        width: Math.round(box.width * 10) / 10,
        height: Math.round(box.height * 10) / 10,
        margin: sides('margin'),
        border: sides('border', '-width'),
        padding: sides('padding'),
      },
      styles: wanted
        .map((p) => [p, cut(style.getPropertyValue(p), 200)])
        .filter(([, v]) => v && !['none', 'normal', 'auto', 'visible', 'static', '1'].includes(v)),
      html: cut(node.outerHTML, 20000),
    };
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
    details,
    highlight,
    unhighlight,
    at,
    pick,
    network: () =>
      [...performance.getEntriesByType('navigation'), ...performance.getEntriesByType('resource')]
        .slice(-600)
        .map((e) => ({
          url: cut(e.name, 600),
          type: e.entryType === 'navigation' ? 'document' : e.initiatorType,
          size: e.transferSize || e.encodedBodySize || 0,
          start: Math.round(e.startTime),
          time: Math.round(e.duration),
        })),
  };
})();
