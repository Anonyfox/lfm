// A thin DOM over the Blitz document: element identity is the Blitz node id, state lives in Blitz.
(() => {
const N = globalThis.__n, unimpl = new Set(), stub = n => (...a) => { unimpl.add(n); };
globalThis.__unimpl = unimpl;
let now = 0; const timers = []; let tid = 0, rafs = [], rid = 0;
globalThis.__clock = { get now() { return now; }, timers, get rafs() { return rafs; } };
const cache = new Map();
const wrap = id => id < 0 ? null : (cache.get(id) || (cache.set(id, N.tag(id) === '#text' ? new Text(id) : new Element(id)), cache.get(id)));
const listeners = new Map();
class EventTarget {
  addEventListener(t, f, o) { const k = this.__key ?? this; if (!listeners.has(k)) listeners.set(k, {}); (listeners.get(k)[t] ||= []).push(f); }
  removeEventListener(t, f) { const l = listeners.get(this.__key ?? this)?.[t]; if (l) { const i = l.indexOf(f); if (i >= 0) l.splice(i, 1); } }
  dispatchEvent(e) { const l = listeners.get(this.__key ?? this)?.[e.type] || []; e.target ||= this; e.currentTarget = this; for (const f of [...l]) typeof f === 'function' ? f.call(this, e) : f.handleEvent(e); return !e.defaultPrevented; }
}
class Event { constructor(type, o = {}) { this.type = type; this.detail = o.detail; this.defaultPrevented = false; } preventDefault() { this.defaultPrevented = true; } stopPropagation() {} }
class CustomEvent extends Event {}
class Node extends EventTarget { constructor(id) { super(); this.__id = id; this.__key = id; }
  get parentNode() { return wrap(N.parent(this.__id)); } get parentElement() { return this.parentNode; }
  get textContent() { return N.text(this.__id); } set textContent(v) { N.setText(this.__id, String(v)); }
  get childNodes() { return N.children(this.__id, false).map(wrap); }
  get firstChild() { return this.childNodes[0] || null; }
  appendChild(c) { N.append(this.__id, c.__id); return c; } append(...cs) { for (const c of cs) this.appendChild(typeof c === 'string' ? document.createTextNode(c) : c); }
  removeChild(c) { N.remove(c.__id); return c; } remove() { N.remove(this.__id); }
  insertBefore(c, r) { r ? N.before(r.__id, c.__id) : N.append(this.__id, c.__id); return c; }
  contains(o) { for (let n = o; n; n = n.parentNode) if (n === this) return true; return false; }
}
class Text extends Node { get nodeType() { return 3; } }
class ClassList { constructor(el) { this.el = el; }
  get list() { return (this.el.getAttribute('class') || '').split(/\s+/).filter(Boolean); }
  set list(v) { this.el.setAttribute('class', v.join(' ')); }
  add(...c) { const l = this.list; for (const x of c) if (!l.includes(x)) l.push(x); this.list = l; }
  remove(...c) { this.list = this.list.filter(x => !c.includes(x)); }
  contains(c) { return this.list.includes(c); }
  toggle(c, f) { const has = this.contains(c), want = f === undefined ? !has : !!f; want ? this.add(c) : this.remove(c); return want; }
  replace(a, b) { this.list = this.list.map(x => x === a ? b : x); }
}
const camel = s => s.replace(/-([a-z])/g, (_, c) => c.toUpperCase()), kebab = s => s.replace(/[A-Z]/g, c => '-' + c.toLowerCase());
class Element extends Node {
  get nodeType() { return 1; } get tagName() { return N.tag(this.__id).toUpperCase(); } get localName() { return N.tag(this.__id); }
  getAttribute(n) { return N.getAttr(this.__id, n); } setAttribute(n, v) { N.setAttr(this.__id, n, String(v)); }
  removeAttribute(n) { N.rmAttr(this.__id, n); } hasAttribute(n) { return N.getAttr(this.__id, n) !== null; }
  toggleAttribute(n, f) { const want = f === undefined ? !this.hasAttribute(n) : !!f; want ? this.setAttribute(n, '') : this.removeAttribute(n); return want; }
  get id() { return this.getAttribute('id') || ''; } get className() { return this.getAttribute('class') || ''; } set className(v) { this.setAttribute('class', v); }
  get classList() { return new ClassList(this); }
  get dataset() { const el = this; return new Proxy({}, { get: (_, k) => typeof k === 'string' ? el.getAttribute('data-' + kebab(k)) ?? undefined : undefined,
    set: (_, k, v) => (el.setAttribute('data-' + kebab(k), v), true), deleteProperty: (_, k) => (el.removeAttribute('data-' + kebab(k)), true) }); }
  get style() { const el = this; return new Proxy({}, { set: (_, k, v) => (N.setStyle(el.__id, kebab(String(k)), String(v)), true), get: (_, k) => k === 'setProperty' ? (p, v) => N.setStyle(el.__id, p, String(v)) : k === 'removeProperty' ? p => N.setStyle(el.__id, p, '') : '' }); }
  get children() { return N.children(this.__id, true).map(wrap); } get firstElementChild() { return this.children[0] || null; }
  get nextElementSibling() { const p = this.parentNode; if (!p) return null; const c = p.children; return c[c.indexOf(this) + 1] || null; }
  querySelector(s) { return wrap(N.qs(this.__id, s)); } querySelectorAll(s) { return N.qsa(this.__id, s).map(wrap); }
  closest(s) { for (let n = this; n && n.nodeType === 1; n = n.parentNode) if (n.matches(s)) return n; return null; }
  matches(s) { return N.matches(this.__id, s); }
  getBoundingClientRect() { const [x, y, w, h] = N.rect(this.__id); const sy = window.scrollY; return { x, y: y - sy, left: x, top: y - sy, width: w, height: h, right: x + w, bottom: y - sy + h }; }
  get offsetWidth() { return N.rect(this.__id)[2]; } get offsetHeight() { return N.rect(this.__id)[3]; }
  get clientWidth() { return this.offsetWidth; } get clientHeight() { return this.offsetHeight; } get scrollWidth() { return this.offsetWidth; } get scrollHeight() { return this.offsetHeight; }
  get innerHTML() { unimpl.add('innerHTML(get)'); return ''; } set innerHTML(v) { N.setHtml(this.__id, String(v)); }
  get hidden() { return this.hasAttribute('hidden'); } set hidden(v) { this.toggleAttribute('hidden', !!v); }
  animate(kf, o) { __anims.push({ el: this.__id, kf, o }); return { finished: Promise.resolve(), cancel() {}, pause() {}, play() {}, addEventListener() {}, onfinish: null }; }
  focus() {} blur() {} click() { this.dispatchEvent(new Event('click')); } scrollIntoView() {}
  attachShadow() { unimpl.add('attachShadow'); return this; }
  get value() { return this.getAttribute('value') ?? (this.localName === 'textarea' ? this.textContent : ''); } set value(v) { this.setAttribute('value', v); }
  get checked() { return this.hasAttribute('checked'); } set checked(v) { this.toggleAttribute('checked', !!v); }
  get disabled() { return this.hasAttribute('disabled'); } set disabled(v) { this.toggleAttribute('disabled', !!v); }
  get open() { return this.hasAttribute('open'); } set open(v) { this.toggleAttribute('open', !!v); }
}
// Reflected string attributes, as in the HTML spec.
for (const a of ['name', 'type', 'href', 'src', 'lang', 'title', 'alt', 'rel', 'target', 'placeholder', 'role', 'tabIndex', 'htmlFor', 'dir'])
  Object.defineProperty(Element.prototype, a, { get() { return this.getAttribute(a === 'htmlFor' ? 'for' : a.toLowerCase()) ?? ''; }, set(v) { this.setAttribute(a === 'htmlFor' ? 'for' : a.toLowerCase(), v); } });
globalThis.__anims = [];
// URL and URLSearchParams: quickjs-ng has neither; the product binds the `url` crate (WHATWG) here.
class URLSearchParams { constructor(q = '') { this.p = []; q = String(q).replace(/^\?/, ''); if (q) for (const kv of q.split('&')) { const [k, v = ''] = kv.split('='); this.p.push([decodeURIComponent(k.replace(/\+/g, ' ')), decodeURIComponent(v.replace(/\+/g, ' '))]); } }
  get(k) { const e = this.p.find(x => x[0] === k); return e ? e[1] : null; } has(k) { return this.p.some(x => x[0] === k); } getAll(k) { return this.p.filter(x => x[0] === k).map(x => x[1]); }
  set(k, v) { this.delete(k); this.p.push([k, String(v)]); } append(k, v) { this.p.push([k, String(v)]); } delete(k) { this.p = this.p.filter(x => x[0] !== k); }
  toString() { return this.p.map(([k, v]) => encodeURIComponent(k) + '=' + encodeURIComponent(v)).join('&'); } forEach(f) { this.p.forEach(([k, v]) => f(v, k)); } [Symbol.iterator]() { return this.p[Symbol.iterator](); } }
class URL { constructor(u, b) { u = String(u); if (!/^[a-z][a-z0-9+.-]*:/i.test(u)) { const base = new URL(b ?? 'https://example.com/'); u = u.startsWith('/') ? base.origin + u : base.origin + base.pathname.replace(/[^/]*$/, '') + u; }
    const m = u.match(/^([a-z][a-z0-9+.-]*:)(?:\/\/([^/?#]*))?([^?#]*)(\?[^#]*)?(#.*)?$/i) || []; this.protocol = m[1] || ''; this.host = m[2] || ''; this.hostname = this.host.replace(/:\d+$/, ''); this.port = (this.host.match(/:(\d+)$/) || [])[1] || '';
    this.pathname = m[3] || '/'; this.search = m[4] || ''; this.hash = m[5] || ''; this.origin = this.protocol + '//' + this.host; this.searchParams = new URLSearchParams(this.search); }
  get href() { return this.origin + this.pathname + this.search + this.hash; } toString() { return this.href; } }
globalThis.__console = []; globalThis.console = Object.fromEntries(['log', 'info', 'warn', 'error', 'debug', 'trace', 'table'].map(k => [k, (...a) => __console.push(k + ': ' + a.map(String).join(' '))]));
globalThis.URL = URL; globalThis.URLSearchParams = URLSearchParams;
const doc = new Element(N.root()); Object.setPrototypeOf(doc, Object.create(Element.prototype, {
  documentElement: { get: () => wrap(N.qs(-1, 'html')) }, body: { get: () => wrap(N.qs(-1, 'body')) }, head: { get: () => wrap(N.qs(-1, 'head')) },
  getElementById: { value: id => wrap(N.qs(-1, '#' + CSS.escape(id))) },
  createElement: { value: t => wrap(N.create(String(t).toLowerCase())) }, createTextNode: { value: t => wrap(N.createText(String(t))) },
  createElementNS: { value: (_, t) => wrap(N.create(String(t))) },
  readyState: { value: 'complete' }, referrer: { value: '' }, activeElement: { get: () => doc.body }, visibilityState: { value: 'visible' }, hidden: { value: false },
  fonts: { value: { ready: Promise.resolve(), load: () => Promise.resolve([]), check: () => true } },
  cookie: { value: '', writable: true }, title: { get: () => doc.querySelector('title')?.textContent || '' },
}));
globalThis.document = doc;
globalThis.CSS = { escape: s => String(s).replace(/[^a-zA-Z0-9_-]/g, c => '\\' + c), supports: () => true };
const [vw, vh, reduced] = N.viewport();
let scrollY = 0;
const win = globalThis; win.window = win; win.self = win;
Object.assign(win, { Event, CustomEvent, Element, HTMLElement: Element, Node, Text, EventTarget,
  innerWidth: vw, innerHeight: vh, devicePixelRatio: 1, get scrollY() { return scrollY; }, get pageYOffset() { return scrollY; }, scrollX: 0,
  scrollTo(x, y) { scrollY = typeof x === 'object' ? x.top ?? scrollY : y; }, scrollBy() {},
  navigator: { userAgent: 'lfm', language: 'en', languages: ['en'], hardwareConcurrency: 4, connection: undefined, clipboard: { writeText: () => Promise.resolve() } },
  location: { href: 'https://example.com/', pathname: '/', search: '', hash: '', origin: 'https://example.com', host: 'example.com', hostname: 'example.com', protocol: 'https:', reload() {}, assign() {}, replace() {} },
  history: { pushState() {}, replaceState() {}, state: null }, screen: { width: vw, height: vh },
  performance: { now: () => now, mark() {}, measure() {}, getEntriesByType: () => [], timeOrigin: 0 },
  getComputedStyle: el => new Proxy({}, { get: (_, k) => k === 'getPropertyValue' ? p => N.computed(el.__id, p) : N.computed(el.__id, kebab(String(k))) }),
  matchMedia: q => { const m = q.match(/\((min|max)-width:\s*(\d+)px\)/); const rm = /prefers-reduced-motion:\s*reduce/.test(q);
    const matches = rm ? !!reduced : /prefers-reduced-motion:\s*no-preference/.test(q) ? !reduced : m ? (m[1] === 'min' ? vw >= +m[2] : vw <= +m[2]) : /prefers-color-scheme:\s*dark/.test(q) ? false : false;
    return { matches, media: q, addEventListener() {}, removeEventListener() {}, addListener() {}, removeListener() {}, onchange: null }; },
  setTimeout: (f, ms = 0, ...a) => { timers.push({ id: ++tid, at: now + Math.max(0, +ms || 0), f, a }); return tid; },
  setInterval: (f, ms = 0, ...a) => { timers.push({ id: ++tid, at: now + Math.max(1, +ms || 1), f, a, every: Math.max(1, +ms || 1) }); return tid; },
  clearTimeout: id => { const i = timers.findIndex(t => t.id === id); if (i >= 0) timers.splice(i, 1); }, clearInterval: id => win.clearTimeout(id),
  requestAnimationFrame: f => { rafs.push({ id: ++rid, f }); return rid; }, cancelAnimationFrame: id => { rafs = rafs.filter(r => r.id !== id); },
  requestIdleCallback: f => win.setTimeout(() => f({ timeRemaining: () => 10, didTimeout: false }), 1), cancelIdleCallback: id => win.clearTimeout(id),
  queueMicrotask: f => Promise.resolve().then(f),
  localStorage: (() => { const m = new Map(); return { getItem: k => m.has(k) ? m.get(k) : null, setItem: (k, v) => m.set(k, String(v)), removeItem: k => m.delete(k), clear: () => m.clear() }; })(),
  fetch: u => { unimpl.add('fetch'); return Promise.reject(new Error('no network')); },
  IntersectionObserver: class { constructor(cb, o = {}) { this.cb = cb; this.els = new Set(); this.last = new Map(); __ios.push(this); } observe(e) { this.els.add(e); } unobserve(e) { this.els.delete(e); } disconnect() { this.els.clear(); } takeRecords() { return []; } },
  ResizeObserver: class { constructor(cb) { this.cb = cb; this.els = new Set(); __ros.push(this); } observe(e) { this.els.add(e); this.pending = true; } unobserve(e) { this.els.delete(e); } disconnect() { this.els.clear(); } },
  MutationObserver: class { constructor() {} observe() {} disconnect() {} takeRecords() { return []; } },
  Worker: class { constructor() { unimpl.add('Worker'); } postMessage() {} terminate() {} addEventListener() {} },
  Intl: globalThis.Intl || { NumberFormat: class { constructor(l, o) { this.o = o || {}; } format(n) { unimpl.add('Intl'); return String(n); } }, DateTimeFormat: class { format(d) { unimpl.add('Intl'); return String(d); } }, PluralRules: class { select() { return 'other'; } } },
});
Object.setPrototypeOf(win, EventTarget.prototype);
globalThis.__ios = []; globalThis.__ros = [];
// One frame of the virtual clock: timers due, IntersectionObserver and ResizeObserver, then rAF.
globalThis.__frame = (dt, sy) => {
  now += dt; const moved = sy !== scrollY; scrollY = sy;
  if (moved) { const e = new Event('scroll'); try { win.dispatchEvent(e); doc.dispatchEvent(e); } catch (x) { __err(x); } }
  timers.sort((a, b) => a.at - b.at);
  while (timers.length && timers[0].at <= now) { const t = timers.shift(); if (t.every) timers.push({ ...t, at: t.at + t.every }); try { typeof t.f === 'function' ? t.f(...t.a) : 0; } catch (e) { __err(e); } }
  for (const io of __ios) { const ents = []; for (const el of io.els) { const r = el.getBoundingClientRect(); const vis = r.bottom > 0 && r.top < vh && r.height > 0; if (io.last.get(el) !== vis) { io.last.set(el, vis); ents.push({ target: el, isIntersecting: vis, intersectionRatio: vis ? 1 : 0, boundingClientRect: r }); } }
    if (ents.length) try { io.cb(ents, io); } catch (e) { __err(e); } }
  for (const ro of __ros) if (ro.pending) { ro.pending = false; try { ro.cb([...ro.els].map(el => ({ target: el, contentRect: el.getBoundingClientRect() })), ro); } catch (e) { __err(e); } }
  const rs = rafs; rafs = []; for (const r of rs) try { r.f(now); } catch (e) { __err(e); }
  return rafs.length + timers.length;
};
globalThis.__errors = []; globalThis.__err = e => __errors.push(String(e && e.stack || e));
})();
