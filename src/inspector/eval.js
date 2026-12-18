// Exécute la saisie de la console dans le monde de la page ; `src` est passé en argument, jamais collé ici.
const marked = document.querySelector('[data-petrel-0]');
if (marked) {
  marked.removeAttribute('data-petrel-0');
  globalThis.$0 = marked;
}
// Les raccourcis des outils web, sans écraser ceux de la page (jQuery garde son $).
globalThis.$ ||= (selector, root = document) => root.querySelector(selector);
globalThis.$$ ||= (selector, root = document) => [...root.querySelectorAll(selector)];
globalThis.$x ||= (path, root = document) => {
  const found = document.evaluate(path, root, null, XPathResult.ORDERED_NODE_SNAPSHOT_TYPE, null);
  return Array.from({ length: found.snapshotLength }, (_, i) => found.snapshotItem(i));
};
const short = (element) => element.outerHTML.slice(0, 200);
const format = (value) => {
  try {
    if (typeof value === 'string') return JSON.stringify(value);
    if (value instanceof Element) return value.outerHTML.slice(0, 2000);
    if (value instanceof NodeList || value instanceof HTMLCollection) value = [...value];
    if (Array.isArray(value) && value.some((v) => v instanceof Element)) {
      return value.slice(0, 100).map((v) => (v instanceof Element ? short(v) : String(v))).join('\n');
    }
    if (typeof value === 'function') return String(value).slice(0, 2000);
    if (value instanceof Error) return String(value.stack || value);
    if (value instanceof Map) value = Object.fromEntries(value);
    if (value instanceof Set) value = [...value];
    if (value && typeof value === 'object') {
      return JSON.stringify(value, (key, v) => (v instanceof Element ? short(v) : v), 2) ?? String(value);
    }
    return String(value);
  } catch {
    return String(value);
  }
};
try {
  let result = (0, eval)(src);
  if (result && typeof result.then === 'function') result = await result;
  globalThis.$_ = result;
  return { ok: true, text: format(result).slice(0, 20000) };
} catch (error) {
  return { ok: false, text: String(error) };
}
