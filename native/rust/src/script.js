// The web platform as landing-page scripts use it, for lfm's checks (design 6.5, tier 3): a DOM over
// Blitz's document (the native operations in `__n`, script.rs), a virtual clock that timers,
// animation frames, observers and CSS animations share, and the reports the checks read. An API a
// script uses that is not here is reported as unverified by name, never faked.
(() => {
  "use strict";
  const N = globalThis.__n;
  delete globalThis.__n;
  // What the engine answers with nothing arrives as undefined; the DOM says null.
  for (const k of ["attr", "read", "url", "query", "matches"]) {
    const f = N[k];
    N[k] = (...a) => f(...a) ?? null;
  }
  const G = globalThis;
  const ID = Symbol("node");
  const FRAME = 1000 / 60;

  // ── The clock and the reports ──
  const lfm = {
    time: 0,
    timers: [],
    seq: 0,
    rafs: [],
    rafSeq: 0,
    lastFrame: -FRAME,
    observing: new Set(),
    changed: true,
    scripts: new Map(), // script file name to its element
    current: -1, // the element of the script running now
    external: [], // scripts from other sites, not run
    rejections: new Map(),
    writes: new Map(), // element id to motion writes [time, prop, value]
    animations: [],
    scrollListeners: false,
    reduce: N.reduce(),
    // Engine work the frames' callbacks did, and how many frames ran them: a loop's cost per frame.
    frameWork: 0,
    frames: 0,
  };
  G.__lfm = lfm;

  class Unverified extends Error {
    constructor(api) {
      super(api + " is not implemented in lfm's checks");
      this.name = "Unverified";
      this.api = api;
    }
  }
  const unverified = (api) => {
    N.report("unverified", api, -1);
    throw new Unverified(api);
  };
  // Noted, and the script goes on: what it does is not shown in the checks.
  const unshown = (api) => N.report("unverified", api, -1);
  // A deprecated API Chrome reports in its Issues panel, by Chrome's issue type
  // (DeprecationIssueType), at the script that used it.
  const deprecated = (type) => N.report("deprecated", type, lfm.current);
  // The powerful features Chrome keeps from pages served over plain HTTP (localhost is secure).
  const insecure = () => location.protocol === "http:" && !/^(localhost|127\.0\.0\.1|\[::1\])$/.test(location.hostname) && !location.hostname.endsWith(".localhost");

  // Where an error was thrown: the first frame of its stack in a page script.
  const origin = (stack) => {
    for (const line of String(stack || "").split("\n")) {
      const m = /\(?([^\s()]+):(\d+):(\d+)\)?\s*$/.exec(line.trim());
      // A module from a file runs under its URL; the page's scripts are known by path.
      const file = m && /^https?:/.test(m[1]) ? (N.url(m[1], null) || [])[7] : m && m[1];
      if (m && lfm.scripts.has(file)) return { file, line: +m[2], column: +m[3] };
    }
    return null;
  };
  const describe = (e) => {
    if (e instanceof Error) return (e.name || "Error") + ": " + e.message;
    try {
      return typeof e === "object" ? JSON.stringify(e) : String(e);
    } catch (_) {
      return String(e);
    }
  };
  const place = (o) => (o ? o.file.replace(/^inline:\d+$/, "inline script") + ":" + o.line + ":" + o.column + ": " : "");
  lfm.fail = (e, how) => {
    if (e instanceof Unverified) return;
    const o = e instanceof Error ? origin(e.stack) : null;
    // A name another site's script would have defined: that script is not run here.
    if (e instanceof ReferenceError && lfm.external.length > 0) {
      const name = e.message.replace(/ is not defined$/, "");
      N.report("unverified", '"' + name + "\" from another site's script (" + lfm.external[0] + (lfm.external.length > 1 ? " and more" : "") + ")", -1);
      return;
    }
    N.report("error", place(o) + (how || "Uncaught ") + describe(e), o ? lfm.scripts.get(o.file) : lfm.current);
    try {
      dispatch(window, new ErrorEvent("error", { message: describe(e), error: e }));
    } catch (_) {}
  };
  lfm.rejected = (promise, reason, handled) => {
    if (handled) lfm.rejections.delete(promise);
    else lfm.rejections.set(promise, reason);
  };
  // A module's evaluation: an error in it is uncaught, as in browsers.
  lfm.module = (p) => {
    p.then(null, (e) => lfm.fail(e));
  };
  lfm.settleRejections = () => {
    for (const [, reason] of lfm.rejections) lfm.fail(reason, "Uncaught (in promise) ");
    lfm.rejections.clear();
  };
  const guard = (fn, self, args) => {
    try {
      return fn.apply(self, args);
    } catch (e) {
      lfm.fail(e);
    }
  };

  // The next task at or before [limit] ms: run it and answer its time, or -1 when none is due.
  lfm.next = (limit) => {
    let timer = null;
    for (const t of lfm.timers) if (!timer || t.at < timer.at || (t.at === timer.at && t.seq < timer.seq)) timer = t;
    const wantsFrame = lfm.rafs.length > 0 || (lfm.observing.size > 0 && lfm.changed) || scrolled;
    const frameAt = wantsFrame ? Math.max(lfm.time, lfm.lastFrame + FRAME) : Infinity;
    const at = Math.min(timer ? timer.at : Infinity, frameAt);
    if (at === Infinity || at > limit) return -1;
    advance(at);
    if (frameAt <= (timer ? timer.at : Infinity)) frame();
    else {
      lfm.timers.splice(lfm.timers.indexOf(timer), 1);
      if (timer.every !== undefined) lfm.timers.push({ ...timer, at: lfm.time + timer.every, seq: lfm.seq++ });
      lfm.current = timer.script;
      guard(timer.fn, G, timer.args);
    }
    return at;
  };
  const advance = (t) => {
    if (t > lfm.time) {
      lfm.time = t;
      N.clock(t);
      stepAnimations();
    }
  };
  const frame = () => {
    lfm.lastFrame = lfm.time;
    // What this frame's callbacks change is rendered by the next frame, as in browsers.
    lfm.changed = false;
    if (scrolled) {
      scrolled = false;
      dispatch(document, new Event("scroll", { bubbles: true }));
    }
    const rafs = lfm.rafs;
    lfm.rafs = [];
    const work = N.work();
    for (const r of rafs) {
      lfm.current = r.script;
      guard(r.fn, G, [lfm.time]);
    }
    if (rafs.length > 0) {
      lfm.frameWork += N.work() - work;
      lfm.frames += 1;
    }
    for (const o of [...lfm.observing]) o.__check();
    // The frame renders: styles and layout as they stand now (a transition a class change started
    // starts here).
    if (lfm.changed) N.rect(N.root());
  };
  // What the scripts still keep running as the run ends (2 s after load, and after a walk through
  // the page): a frame loop, with its work per frame in milliseconds on a phone, and timers that
  // repeat more often than ten times a second.
  lfm.demand = (msPerWork) => {
    const loops = new Set(lfm.rafs.map((r) => r.script));
    const each = lfm.frames > 0 ? (lfm.frameWork / lfm.frames) * msPerWork : 0;
    for (const s of loops) N.report("frame-loop", each.toFixed(1), s);
    for (const t of lfm.timers) if (t.every !== undefined && t.every < 100) N.report("interval", String(t.every), t.script);
  };
  // At each position of a walk: a video a script plays that is entirely off the screen.
  lfm.offscreen = () => {
    for (const v of playing) {
      if (!v.isConnected) continue;
      const r = v.getBoundingClientRect();
      if (r.bottom <= 0 || r.top >= window.innerHeight || r.right <= 0 || r.left >= window.innerWidth) N.report("video", "", v[ID]);
    }
  };
  // Input a visitor gives (section 14, the interaction register): the elements with a listener for
  // it, and the event types listened for on the document or the window, where a handler serves the
  // elements under it (delegation).
  const INPUT = /^(click|input|change|pointerdown|pointerup|mousedown|mouseup|keydown|touchstart|pointermove|mousemove|toggle)$/;
  const inputs = new Map();
  const delegated = new Set();
  lfm.inputs = () => inputs.size > 0 || delegated.size > 0 || document.querySelector("[onclick],[oninput],[onchange]") !== null;
  // What to try, at most [limit]: each element with a listener, then for delegated listeners the
  // controls a handler could serve (buttons, toggles, fields), each with the event to give it.
  lfm.targets = (limit) => {
    const out = [];
    const seen = new Set();
    const add = (id, type) => {
      if (out.length < limit && !seen.has(id)) {
        seen.add(id);
        out.push(id + ":" + type);
      }
    };
    for (const [id, type] of inputs) if (N.kind(id) === 1) add(id, type);
    const field = (e) => /^(input|select|textarea)$/.test(e.localName);
    for (const e of document.querySelectorAll("[onclick],[oninput],[onchange]")) add(e[ID], e.hasAttribute("onclick") ? "click" : "input");
    if (delegated.size > 0)
      for (const e of document.querySelectorAll("button,[role=button],[aria-controls],[aria-expanded],[tabindex],input,select,textarea,a[href^='#']"))
        add(e[ID], field(e) ? (delegated.has("input") ? "input" : "change") : "click");
    return out;
  };
  // The input a visitor gives an element: a click as a pointer gives it, a new value for a field, a
  // key, a pointer moving over it.
  lfm.poke = (id, type) => {
    const e = wrap(id);
    if (!e || !e.isConnected) return;
    lfm.current = -1;
    const at = () => {
      const r = e.getBoundingClientRect();
      return { clientX: r.left + r.width / 2, clientY: r.top + r.height / 2, bubbles: true, cancelable: true };
    };
    if (/^(input|change)$/.test(type) && /^(input|select|textarea)$/.test(e.localName)) {
      if (e.localName === "select") e.selectedIndex = (e.selectedIndex + 1) % Math.max(1, e.options.length);
      else if (/^(checkbox|radio)$/i.test(e.type)) e.checked = !e.checked;
      else if (/^(range|number)$/i.test(e.type)) {
        const lo = e.min === "" ? 0 : Number(e.min);
        const hi = e.max === "" ? lo + 100 : Number(e.max);
        e.value = String(Number(e.value) === hi ? lo : hi);
      } else e.value = e.value + "42";
      dispatch(e, new Event("input", { bubbles: true }));
      dispatch(e, new Event("change", { bubbles: true }));
    } else if (type === "keydown") {
      for (const key of ["Enter", "ArrowRight"]) dispatch(e, new KeyboardEvent("keydown", { key, code: key, bubbles: true, cancelable: true }));
    } else if (/^(pointermove|mousemove)$/.test(type)) {
      dispatch(e, new PointerEvent("pointermove", at()));
      dispatch(e, new MouseEvent("mousemove", at()));
    } else if (type === "toggle") {
      e.open = !e.open;
      dispatch(e, new Event("toggle"));
    } else {
      dispatch(e, new PointerEvent("pointerdown", at()));
      dispatch(e, new MouseEvent("mousedown", at()));
      dispatch(e, new PointerEvent("pointerup", at()));
      dispatch(e, new MouseEvent("mouseup", at()));
      e.click();
    }
  };
  // The scripts respond to scrolling or keep running (a frame loop, a video they play).
  lfm.reactive = () => lfm.observing.size > 0 || lfm.rafs.length > 0 || lfm.scrollListeners || playing.size > 0;
  // The walk scrolled the page: a scroll event when the position changed.
  let lastScroll = 0;
  lfm.scrolledTo = () => {
    const y = N.scroll()[1];
    if (y !== lastScroll) scrolled = true;
    lastScroll = y;
    changed();
  };
  lfm.loaded = (phase) => {
    if (phase === 0) {
      document.readyState = "interactive";
      dispatch(document, new Event("readystatechange"));
      dispatch(document, new Event("DOMContentLoaded", { bubbles: true }));
    } else {
      document.readyState = "complete";
      dispatch(document, new Event("readystatechange"));
      dispatch(window, new Event("load"));
      dispatch(window, new Event("pageshow"));
    }
  };
  const changed = () => {
    lfm.changed = true;
  };

  // Deterministic randomness and time: every run of a page is the same.
  let seed = 0x9e3779b9;
  Math.random = () => {
    seed ^= seed << 13;
    seed ^= seed >>> 17;
    seed ^= seed << 5;
    return (seed >>> 0) / 4294967296;
  };
  const EPOCH = Date.UTC(2026, 0, 15, 10, 0, 0);
  const RealDate = Date;
  // The local zone is UTC, as the clock is fixed: QuickJS asks the machine's zone (localtime_r), so
  // a page would read and lay out otherwise on another machine, and a result kept in .lfm/pages
  // would differ from one made now. The strings are QuickJS's own in UTC, byte for byte.
  const utcParse = (() => {
    const P = RealDate.prototype;
    const offset = P.getTimezoneOffset;
    const zoned = /(?:Z|[+-]\d{2}:?\d{2}|\b(?:GMT|UTC|UT|[ECMP][SD]T|WES?T|CES?T|EES?T)\b)/;
    const dateOnly = /^\s*[+-]?\d{4,6}(?:-\d{2}(?:-\d{2})?)?\s*$/;
    // A string without a zone is read as local time by QuickJS: the same fields, read as UTC.
    const parse = (s) => {
      const t = RealDate.parse(s);
      if (t !== t || dateOnly.test(s) || zoned.test(s)) return t;
      const u = t - offset.call(new RealDate(t)) * 60000;
      return t - offset.call(new RealDate(u)) * 60000;
    };
    for (const name of ["FullYear", "Month", "Date", "Day", "Hours", "Minutes", "Seconds", "Milliseconds"]) {
      P["get" + name] = P["getUTC" + name];
      if (name !== "Day") P["set" + name] = P["setUTC" + name];
    }
    P.getTimezoneOffset = function () {
      return this.getTime() === this.getTime() ? 0 : NaN;
    };
    if (P.getYear) P.getYear = function () {
      return this.getUTCFullYear() - 1900;
    };
    if (P.setYear) P.setYear = function (y) {
      y = Number(y);
      if (y !== y) return this.setTime(NaN);
      const i = Math.trunc(y);
      return this.setUTCFullYear(i >= 0 && i <= 99 ? 1900 + i : y);
    };
    const two = (n) => String(n).padStart(2, "0");
    const year = (y) => (y < 0 ? "-" + String(-y).padStart(4, "0") : String(y).padStart(4, "0"));
    const DAYS = "SunMonTueWedThuFriSat", MONTHS = "JanFebMarAprMayJunJulAugSepOctNovDec";
    const valid = (d) => d.getTime() === d.getTime();
    const dayPart = (d) => DAYS.substr(d.getUTCDay() * 3, 3) + " " + MONTHS.substr(d.getUTCMonth() * 3, 3) + " " + two(d.getUTCDate()) + " " + year(d.getUTCFullYear());
    const timePart = (d) => two(d.getUTCHours()) + ":" + two(d.getUTCMinutes()) + ":" + two(d.getUTCSeconds()) + " GMT+0000";
    const localeDay = (d) => two(d.getUTCMonth() + 1) + "/" + two(d.getUTCDate()) + "/" + year(d.getUTCFullYear());
    const localeTime = (d) => two(((d.getUTCHours() + 11) % 12) + 1) + ":" + two(d.getUTCMinutes()) + ":" + two(d.getUTCSeconds()) + (d.getUTCHours() < 12 ? " AM" : " PM");
    const shown = (f) => function () {
      return valid(this) ? f(this) : "Invalid Date";
    };
    P.toString = shown((d) => dayPart(d) + " " + timePart(d));
    P.toDateString = shown(dayPart);
    P.toTimeString = shown(timePart);
    P.toLocaleString = shown((d) => localeDay(d) + ", " + localeTime(d));
    P.toLocaleDateString = shown(localeDay);
    P.toLocaleTimeString = shown(localeTime);
    return parse;
  })();
  class FakeDate extends RealDate {
    constructor(...a) {
      if (a.length === 0) super(EPOCH + lfm.time);
      else if (a.length === 1) super(typeof a[0] === "string" ? utcParse(a[0]) : a[0]);
      else super(RealDate.UTC(...a));
    }
    static now() {
      return EPOCH + Math.floor(lfm.time);
    }
    static parse(s) {
      return utcParse(String(s));
    }
  }
  G.Date = FakeDate;

  // ── Events ──
  const listeners = new WeakMap();
  class Event {
    constructor(type, init = {}) {
      this.type = String(type);
      this.bubbles = !!init.bubbles;
      this.cancelable = !!init.cancelable;
      this.composed = !!init.composed;
      this.defaultPrevented = false;
      this.target = null;
      this.currentTarget = null;
      this.eventPhase = 0;
      this.timeStamp = lfm.time;
      this.isTrusted = false;
      this.__stop = false;
      this.__now = false;
    }
    preventDefault() {
      if (this.cancelable) this.defaultPrevented = true;
    }
    stopPropagation() {
      this.__stop = true;
    }
    stopImmediatePropagation() {
      this.__stop = this.__now = true;
    }
    composedPath() {
      return this.__path || [];
    }
  }
  Event.NONE = 0;
  Event.CAPTURING_PHASE = 1;
  Event.AT_TARGET = 2;
  Event.BUBBLING_PHASE = 3;
  const subclass = (name, fields) =>
    class extends Event {
      constructor(type, init = {}) {
        super(type, init);
        for (const [k, v] of Object.entries(fields)) this[k] = k in init ? init[k] : v;
      }
      static get name() {
        return name;
      }
    };
  const UIEvent = subclass("UIEvent", { detail: 0, view: null });
  const MouseEvent = subclass("MouseEvent", { clientX: 0, clientY: 0, pageX: 0, pageY: 0, screenX: 0, screenY: 0, button: 0, buttons: 0, ctrlKey: false, shiftKey: false, altKey: false, metaKey: false, relatedTarget: null });
  const PointerEvent = subclass("PointerEvent", { clientX: 0, clientY: 0, pointerId: 1, pointerType: "mouse", button: 0, isPrimary: true });
  const KeyboardEvent = subclass("KeyboardEvent", { key: "", code: "", ctrlKey: false, shiftKey: false, altKey: false, metaKey: false, repeat: false });
  const FocusEvent = subclass("FocusEvent", { relatedTarget: null });
  const InputEvent = subclass("InputEvent", { data: null, inputType: "" });
  const CustomEvent = subclass("CustomEvent", { detail: null });
  const ErrorEvent = subclass("ErrorEvent", { message: "", error: null, filename: "", lineno: 0, colno: 0 });
  const TouchEvent = subclass("TouchEvent", { touches: [], changedTouches: [], targetTouches: [] });
  const WheelEvent = subclass("WheelEvent", { deltaX: 0, deltaY: 0, deltaMode: 0 });
  const SubmitEvent = subclass("SubmitEvent", { submitter: null });
  const AnimationEvent = subclass("AnimationEvent", { animationName: "", elapsedTime: 0 });
  const TransitionEvent = subclass("TransitionEvent", { propertyName: "", elapsedTime: 0 });
  const PopStateEvent = subclass("PopStateEvent", { state: null });
  const HashChangeEvent = subclass("HashChangeEvent", { oldURL: "", newURL: "" });
  const PageTransitionEvent = subclass("PageTransitionEvent", { persisted: false });
  const StorageEvent = subclass("StorageEvent", { key: null, oldValue: null, newValue: null });
  const ProgressEvent = subclass("ProgressEvent", { loaded: 0, total: 0, lengthComputable: false });
  const MediaQueryListEvent = subclass("MediaQueryListEvent", { matches: false, media: "" });

  class EventTarget {
    addEventListener(type, fn, opts) {
      if (!fn) return;
      if (type === "unload" && this === G) deprecated("UnloadHandler");
      const capture = typeof opts === "boolean" ? opts : !!(opts && opts.capture);
      const once = !!(opts && typeof opts === "object" && opts.once);
      const passive = !!(opts && typeof opts === "object" && opts.passive);
      let m = listeners.get(this);
      if (!m) listeners.set(this, (m = new Map()));
      let l = m.get(type);
      if (!l) m.set(type, (l = []));
      if (l.some((x) => x.fn === fn && x.capture === capture)) return;
      l.push({ fn, capture, once, passive, script: lfm.current });
      if (/^(scroll|scrollend|wheel|touchmove|touchstart|pointermove)$/.test(type)) lfm.scrollListeners = true;
      if (INPUT.test(type)) {
        if (this[ID] !== undefined && this !== document && this !== document.body && this !== document.documentElement) inputs.set(this[ID], type);
        else delegated.add(type);
      }
      // A touch or wheel listener the browser must wait for before it scrolls: passive: false, or
      // no passive at all on an element (Chrome makes those on the window, the document and the
      // body passive by itself). One that never calls preventDefault holds scrolling up for
      // nothing: Lighthouse judged its listeners by the same test of their source.
      if (/^(touchstart|touchmove|wheel|mousewheel)$/.test(type) && !passive) {
        const said = opts && typeof opts === "object" && "passive" in opts;
        const root = this === G || this === document || this === document.body;
        const handler = typeof fn === "function" ? fn : fn && fn.handleEvent;
        let source = "";
        try {
          source = Function.prototype.toString.call(handler);
        } catch (_) {}
        if ((said || !root) && !source.includes("preventDefault")) N.report("passive", type, this[ID] !== undefined ? this[ID] : lfm.current);
      }
      if (opts && typeof opts === "object" && opts.signal) opts.signal.addEventListener("abort", () => this.removeEventListener(type, fn, opts));
    }
    removeEventListener(type, fn, opts) {
      const capture = typeof opts === "boolean" ? opts : !!(opts && opts.capture);
      const l = listeners.get(this)?.get(type);
      if (l) {
        const k = l.findIndex((x) => x.fn === fn && x.capture === capture);
        if (k >= 0) l.splice(k, 1);
      }
    }
    dispatchEvent(e) {
      return dispatch(this, e);
    }
  }
  const invoke = (node, e, capture) => {
    const l = listeners.get(node)?.get(e.type);
    if (l) {
      for (const x of [...l]) {
        if (x.capture !== capture && e.eventPhase !== 2) continue;
        if (x.once) node.removeEventListener(e.type, x.fn, x.capture);
        e.currentTarget = node;
        lfm.current = x.script;
        // A browser has rendered the page before a scroll event: what earlier events changed is laid
        // out already, and only what this listener changes and then reads forces a layout.
        const forced = e.type === "scroll" ? (N.flush(), N.layouts()) : 0;
        if (typeof x.fn === "function") guard(x.fn, node, [e]);
        else if (x.fn && typeof x.fn.handleEvent === "function") guard(x.fn.handleEvent, x.fn, [e]);
        if (e.type === "scroll" && N.layouts() > forced) N.report("scroll-layout", "", x.script);
        if (e.__now) return;
      }
    }
    const on = !capture && node["on" + e.type];
    if (typeof on === "function") {
      e.currentTarget = node;
      if (guard(on, node, [e]) === false) e.preventDefault();
    }
  };
  const dispatch = (target, e) => {
    e.target = target;
    const path = [];
    for (let n = target; n; n = n === document ? window : n === window ? null : n.parentNode) path.push(n);
    e.__path = path;
    for (let k = path.length - 1; k > 0 && !e.__stop; k--) {
      e.eventPhase = 1;
      invoke(path[k], e, true);
    }
    if (!e.__stop) {
      e.eventPhase = 2;
      invoke(target, e, true);
      if (!e.__now) invoke(target, e, false);
    }
    if (e.bubbles) for (let k = 1; k < path.length && !e.__stop; k++) {
      e.eventPhase = 3;
      invoke(path[k], e, false);
    }
    e.eventPhase = 0;
    e.currentTarget = null;
    return !e.defaultPrevented;
  };

  // ── Nodes ──
  const cache = new Map();
  const fragments = new Set();
  const wrap = (id) => {
    if (id === null || id === undefined || id < 0) return null;
    let w = cache.get(id);
    if (w) return w;
    const k = N.kind(id);
    if (k === 9) return document;
    const C = k === 1 ? (fragments.has(id) ? DocumentFragment : classFor(N.name(id), N.ns(id))) : k === 3 ? Text : k === 8 ? Comment : Node;
    w = Object.create(C.prototype);
    w[ID] = id;
    cache.set(id, w);
    return w;
  };
  const idOf = (n) => {
    if (n === document) return N.root();
    if (!n || n[ID] === undefined) throw new TypeError("parameter is not of type 'Node'");
    return n[ID];
  };
  const list = (ids) => {
    const a = ids.map(wrap);
    a.item = (k) => a[k] ?? null;
    return a;
  };
  const elementsOf = (ids) => ids.filter((i) => N.kind(i) === 1 && !fragments.has(i));

  // Mutation observers see what scripts change.
  const mutationObservers = [];
  const record = (r) => {
    changed();
    for (const o of mutationObservers) o.__record(r);
  };
  const motionProps = new Set(["transform", "translate", "rotate", "scale", "top", "left", "right", "bottom", "margin-top", "margin-left", "margin-right", "margin-bottom", "offset-distance", "background-position"]);
  const noteWrite = (id, prop, value) => {
    if (!motionProps.has(prop)) return;
    let w = lfm.writes.get(id);
    if (!w) lfm.writes.set(id, (w = []));
    w.push([lfm.time, prop, value]);
    N.report("touch", "", id);
  };

  const insertNode = (parent, child, before) => {
    if (child === document) throw new TypeError("a document cannot be inserted");
    const pid = idOf(parent);
    const bid = before ? idOf(before) : -1;
    const cid = idOf(child);
    const moved = fragments.has(cid) ? N.kids(cid) : [cid];
    for (const c of moved) N.insert(pid, c, bid);
    record({ type: "childList", target: parent, addedNodes: moved.map(wrap), removedNodes: [], previousSibling: null, nextSibling: before || null });
    for (const c of moved) connected(c);
    return child;
  };
  // Scripts and images put into the page load, as in browsers.
  const connected = (id) => {
    if (N.kind(id) !== 1 || !N.inDocument(id)) return;
    const name = N.name(id);
    if (name === "script") loadScript(id);
    else if (name === "img" || name === "iframe" || name === "source" || name === "video" || name === "audio") request(id, N.attr(id, "src"));
    else if (name === "link" && /\bstylesheet\b/i.test(N.attr(id, "rel") || "")) request(id, N.attr(id, "href"));
    for (const k of N.kids(id)) connected(k);
  };
  const request = (id, src) => {
    if (!src || /^(data|blob|javascript|about):/i.test(src)) return;
    const u = N.url(src, document.baseURI);
    if (u && N.local(u[0]) && N.read(u[0]) === null) {
      N.report("request", "HTTP 404 " + u[7] + u[8], id);
      setTimeout(() => dispatch(wrap(id), new Event("error")), 0);
    } else setTimeout(() => dispatch(wrap(id), new Event("load")), 0);
  };
  const loadScript = (id) => {
    if (lfm.scripts.has("inline:" + id) || N.attr(id, "data-lfm-ran") !== null) return;
    const type = (N.attr(id, "type") || "").trim().toLowerCase();
    if (!["", "text/javascript", "application/javascript", "module"].includes(type)) return;
    const src = N.attr(id, "src");
    if (src === null) {
      const name = "inline:" + id;
      lfm.scripts.set(name, id);
      if (type === "module") return unshown("module scripts added by a script");
      setTimeout(() => runScript(N.text(id), name, id), 0);
      return;
    }
    const u = N.url(src, document.baseURI);
    if (!u) return;
    if (!N.local(u[0])) {
      lfm.external.push(u[4]);
      return;
    }
    const code = N.read(u[0]);
    if (code === null) {
      N.report("request", "HTTP 404 " + u[7] + u[8], id);
      setTimeout(() => dispatch(wrap(id), new Event("error")), 0);
      return;
    }
    const name = u[7];
    lfm.scripts.set(name, id);
    if (type === "module") return unshown("module scripts added by a script");
    setTimeout(() => {
      runScript(code, name, id);
      dispatch(wrap(id), new Event("load"));
    }, 0);
  };
  const runScript = (code, name, id) => {
    const before = lfm.current;
    lfm.current = id;
    document.currentScript = wrap(id);
    try {
      N.run(code, name);
    } catch (e) {
      lfm.fail(e);
    }
    document.currentScript = null;
    lfm.current = before;
  };
  lfm.runScript = runScript;

  class Node extends EventTarget {
    get nodeType() {
      return N.kind(this[ID]);
    }
    get nodeName() {
      const k = N.kind(this[ID]);
      return k === 1 ? this.tagName : k === 3 ? "#text" : k === 8 ? "#comment" : "#document";
    }
    get ownerDocument() {
      return document;
    }
    get parentNode() {
      return wrap(N.parent(this[ID]));
    }
    get parentElement() {
      const p = N.parent(this[ID]);
      return p >= 0 && N.kind(p) === 1 ? wrap(p) : null;
    }
    get childNodes() {
      return list(N.kids(this[ID]));
    }
    get firstChild() {
      return wrap(N.kids(this[ID])[0] ?? -1);
    }
    get lastChild() {
      const k = N.kids(this[ID]);
      return wrap(k[k.length - 1] ?? -1);
    }
    get nextSibling() {
      return sibling(this, 1, false);
    }
    get previousSibling() {
      return sibling(this, -1, false);
    }
    get isConnected() {
      return N.inDocument(this[ID]);
    }
    get textContent() {
      return N.text(this[ID]);
    }
    set textContent(v) {
      const id = this[ID];
      if (N.kind(id) === 1) {
        const removed = N.kids(id).map(wrap);
        N.setText(id, v === null || v === undefined ? "" : String(v));
        record({ type: "childList", target: this, addedNodes: N.kids(id).map(wrap), removedNodes: removed });
      } else {
        N.setData(id, String(v));
        record({ type: "characterData", target: this });
      }
    }
    get nodeValue() {
      return N.kind(this[ID]) === 1 ? null : N.text(this[ID]);
    }
    set nodeValue(v) {
      if (N.kind(this[ID]) !== 1) this.textContent = v;
    }
    hasChildNodes() {
      return N.kids(this[ID]).length > 0;
    }
    appendChild(c) {
      return insertNode(this, c, null);
    }
    insertBefore(c, ref) {
      return insertNode(this, c, ref);
    }
    removeChild(c) {
      if (N.parent(idOf(c)) !== idOf(this)) throw new DOMException("The node to be removed is not a child of this node.", "NotFoundError");
      N.detach(idOf(c));
      record({ type: "childList", target: this, addedNodes: [], removedNodes: [c] });
      return c;
    }
    replaceChild(c, old) {
      insertNode(this, c, old);
      return this.removeChild(old);
    }
    cloneNode(deep) {
      return wrap(N.clone(this[ID], !!deep));
    }
    contains(o) {
      for (let n = o; n; n = n.parentNode) if (n === this) return true;
      return false;
    }
    getRootNode() {
      let n = this;
      while (n.parentNode) n = n.parentNode;
      return n;
    }
    compareDocumentPosition(o) {
      if (o === this) return 0;
      if (this.contains(o)) return 20;
      if (o.contains(this)) return 10;
      return N.before(idOf(o), this[ID]) ? 2 : 4;
    }
    isSameNode(o) {
      return o === this;
    }
    isEqualNode(o) {
      return !!o && o.outerHTML === this.outerHTML;
    }
    normalize() {}
  }
  Object.assign(Node, { ELEMENT_NODE: 1, TEXT_NODE: 3, COMMENT_NODE: 8, DOCUMENT_NODE: 9, DOCUMENT_FRAGMENT_NODE: 11, DOCUMENT_POSITION_PRECEDING: 2, DOCUMENT_POSITION_FOLLOWING: 4, DOCUMENT_POSITION_CONTAINS: 8, DOCUMENT_POSITION_CONTAINED_BY: 16 });
  const sibling = (n, step, elements) => {
    const p = N.parent(n[ID]);
    if (p < 0) return null;
    const kids = N.kids(p);
    for (let k = kids.indexOf(n[ID]) + step; k >= 0 && k < kids.length; k += step) if (!elements || N.kind(kids[k]) === 1) return wrap(kids[k]);
    return null;
  };
  class CharacterData extends Node {
    get data() {
      return N.text(this[ID]);
    }
    set data(v) {
      this.textContent = v;
    }
    get length() {
      return this.data.length;
    }
    remove() {
      const p = this.parentNode;
      if (p) p.removeChild(this);
    }
  }
  class Text extends CharacterData {
    get wholeText() {
      return this.data;
    }
    get nextElementSibling() {
      return sibling(this, 1, true);
    }
    get previousElementSibling() {
      return sibling(this, -1, true);
    }
  }
  class Comment extends CharacterData {}
  class DOMException extends Error {
    constructor(message = "", name = "Error") {
      super(message);
      this.name = name;
    }
  }

  // ── Elements ──
  const kebab = (p) => (p === "cssFloat" ? "float" : p.startsWith("--") ? p : p.replace(/^(webkit|moz|ms)(?=[A-Z])/, "-$1").replace(/[A-Z]/g, (m) => "-" + m.toLowerCase()));
  const camel = (p) => p.replace(/-([a-z])/g, (_, c) => c.toUpperCase());
  // A declaration list split at its top-level semicolons.
  const declarations = (text) => {
    const out = new Map();
    let depth = 0, quote = "", start = 0;
    const take = (s) => {
      const k = s.indexOf(":");
      if (k > 0) out.set(s.slice(0, k).trim().toLowerCase().replace(/^(--.*)$/i, (m) => s.slice(0, k).trim()), s.slice(k + 1).trim());
    };
    for (let i = 0; i < text.length; i++) {
      const c = text[i];
      if (quote) {
        if (c === quote) quote = "";
      } else if (c === '"' || c === "'") quote = c;
      else if (c === "(") depth++;
      else if (c === ")") depth--;
      else if (c === ";" && depth === 0) {
        take(text.slice(start, i));
        start = i + 1;
      }
    }
    take(text.slice(start));
    return out;
  };
  const styles = new WeakMap();
  const styleOf = (el) => {
    let s = styles.get(el);
    if (s) return s;
    const id = el[ID];
    const read = () => declarations(N.attr(id, "style") || "");
    const write = (m) => {
      const text = [...m].map(([k, v]) => k + ": " + v).join("; ");
      if (text) N.setAttr(id, "style", text);
      else N.delAttr(id, "style");
      record({ type: "attributes", target: el, attributeName: "style" });
    };
    const api = {
      getPropertyValue: (p) => (read().get(p.startsWith("--") ? p : p.toLowerCase()) || "").replace(/\s*!important$/, ""),
      getPropertyPriority: (p) => (/!important$/.test(read().get(p) || "") ? "important" : ""),
      setProperty: (p, v, prio) => {
        const m = read();
        const name = p.startsWith("--") ? p : p.toLowerCase();
        if (v === null || v === "" || v === undefined) m.delete(name);
        else m.set(name, String(v) + (prio === "important" ? " !important" : ""));
        noteWrite(id, name, String(v));
        write(m);
      },
      removeProperty: (p) => {
        const m = read();
        const old = m.get(p) || "";
        m.delete(p);
        write(m);
        return old;
      },
      item: (k) => [...read().keys()][k] || "",
    };
    s = new Proxy(api, {
      get(t, p) {
        if (typeof p === "symbol") return undefined;
        if (p in t) return t[p];
        if (p === "cssText") return N.attr(id, "style") || "";
        if (p === "length") return read().size;
        if (/^\d+$/.test(p)) return t.item(+p);
        return t.getPropertyValue(kebab(p));
      },
      set(t, p, v) {
        if (p === "cssText") {
          N.setAttr(id, "style", String(v));
          for (const [k, val] of declarations(String(v))) noteWrite(id, k, val);
          record({ type: "attributes", target: el, attributeName: "style" });
        } else t.setProperty(kebab(p), v);
        return true;
      },
      has(t, p) {
        return typeof p === "string";
      },
    });
    styles.set(el, s);
    return s;
  };
  class DOMTokenList {
    constructor(el, attr) {
      this.__el = el;
      this.__attr = attr;
    }
    __get() {
      return (N.attr(this.__el[ID], this.__attr) || "").split(/\s+/).filter(Boolean);
    }
    __set(l) {
      setAttribute(this.__el, this.__attr, [...new Set(l)].join(" "));
    }
    get length() {
      return this.__get().length;
    }
    get value() {
      return N.attr(this.__el[ID], this.__attr) || "";
    }
    set value(v) {
      setAttribute(this.__el, this.__attr, v);
    }
    item(k) {
      return this.__get()[k] ?? null;
    }
    contains(t) {
      return this.__get().includes(String(t));
    }
    add(...t) {
      this.__set([...this.__get(), ...t.map(String)]);
    }
    remove(...t) {
      const r = new Set(t.map(String));
      this.__set(this.__get().filter((x) => !r.has(x)));
    }
    toggle(t, force) {
      const has = this.contains(t);
      const want = force === undefined ? !has : !!force;
      if (want && !has) this.add(t);
      else if (!want && has) this.remove(t);
      return want;
    }
    replace(a, b) {
      const l = this.__get();
      const k = l.indexOf(a);
      if (k < 0) return false;
      l[k] = b;
      this.__set(l);
      return true;
    }
    supports() {
      return true;
    }
    forEach(f, self) {
      this.__get().forEach((v, k) => f.call(self, v, k, this));
    }
    entries() {
      return this.__get().entries();
    }
    keys() {
      return this.__get().keys();
    }
    values() {
      return this.__get().values();
    }
    [Symbol.iterator]() {
      return this.__get()[Symbol.iterator]();
    }
    toString() {
      return this.value;
    }
  }
  const setAttribute = (el, name, value) => {
    const id = el[ID];
    const n = N.ns(id) === "html" ? String(name).toLowerCase() : String(name);
    const old = N.attr(id, n);
    N.setAttr(id, n, String(value));
    if (n === "style") for (const [k, v] of declarations(String(value))) noteWrite(id, k, v);
    if (n === "class" || n === "style") N.report("touch", "", id);
    record({ type: "attributes", target: el, attributeName: n, oldValue: old });
    if ((n === "src" && /^(img|iframe|source|video|audio|script)$/.test(N.name(id))) || (n === "href" && N.name(id) === "link")) {
      if (N.inDocument(id)) n === "src" && N.name(id) === "script" ? loadScript(id) : request(id, String(value));
    }
  };
  const rect = (id) => {
    const [x, y, width, height] = N.rect(id);
    return new DOMRect(x, y, width, height);
  };
  class DOMRect {
    constructor(x = 0, y = 0, width = 0, height = 0) {
      Object.assign(this, { x, y, width, height });
    }
    get top() {
      return Math.min(this.y, this.y + this.height);
    }
    get left() {
      return Math.min(this.x, this.x + this.width);
    }
    get right() {
      return Math.max(this.x, this.x + this.width);
    }
    get bottom() {
      return Math.max(this.y, this.y + this.height);
    }
    toJSON() {
      return { x: this.x, y: this.y, width: this.width, height: this.height, top: this.top, left: this.left, right: this.right, bottom: this.bottom };
    }
  }
  const query = (scope, sel, all) => {
    const r = N.query(scope, String(sel), all);
    if (r === null) throw new DOMException("'" + sel + "' is not a valid selector", "SyntaxError");
    return r;
  };
  const html = (s) => String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");

  class Element extends Node {
    get tagName() {
      const n = N.name(this[ID]);
      return N.ns(this[ID]) === "html" ? n.toUpperCase() : n;
    }
    get localName() {
      return N.name(this[ID]);
    }
    get namespaceURI() {
      const ns = N.ns(this[ID]);
      return ns === "svg" ? "http://www.w3.org/2000/svg" : ns === "math" ? "http://www.w3.org/1998/Math/MathML" : "http://www.w3.org/1999/xhtml";
    }
    get id() {
      return N.attr(this[ID], "id") || "";
    }
    set id(v) {
      setAttribute(this, "id", v);
    }
    get className() {
      return N.attr(this[ID], "class") || "";
    }
    set className(v) {
      setAttribute(this, "class", v);
    }
    get classList() {
      return new DOMTokenList(this, "class");
    }
    get attributes() {
      const a = N.attrs(this[ID]);
      const out = [];
      for (let k = 0; k < a.length; k += 2) out.push({ name: a[k], value: a[k + 1], localName: a[k] });
      out.getNamedItem = (n) => out.find((x) => x.name === n) || null;
      out.item = (k) => out[k] || null;
      return out;
    }
    getAttributeNames() {
      return this.attributes.map((a) => a.name);
    }
    getAttribute(n) {
      return N.attr(this[ID], N.ns(this[ID]) === "html" ? String(n).toLowerCase() : String(n));
    }
    getAttributeNS(_, n) {
      return this.getAttribute(n);
    }
    hasAttribute(n) {
      return this.getAttribute(n) !== null;
    }
    hasAttributes() {
      return N.attrs(this[ID]).length > 0;
    }
    setAttribute(n, v) {
      setAttribute(this, n, v);
    }
    setAttributeNS(_, n, v) {
      setAttribute(this, n, v);
    }
    removeAttribute(n) {
      const name = N.ns(this[ID]) === "html" ? String(n).toLowerCase() : String(n);
      if (N.attr(this[ID], name) === null) return;
      N.delAttr(this[ID], name);
      if (name === "class" || name === "style") N.report("touch", "", this[ID]);
      record({ type: "attributes", target: this, attributeName: name });
    }
    removeAttributeNS(_, n) {
      this.removeAttribute(n);
    }
    toggleAttribute(n, force) {
      const has = this.hasAttribute(n);
      const want = force === undefined ? !has : !!force;
      if (want && !has) this.setAttribute(n, "");
      else if (!want && has) this.removeAttribute(n);
      return want;
    }
    get dataset() {
      const el = this;
      return new Proxy(
        {},
        {
          get: (_, p) => (typeof p === "string" ? el.getAttribute("data-" + kebab(p)) ?? undefined : undefined),
          set: (_, p, v) => (el.setAttribute("data-" + kebab(p), v), true),
          deleteProperty: (_, p) => (el.removeAttribute("data-" + kebab(p)), true),
          has: (_, p) => el.hasAttribute("data-" + kebab(p)),
          ownKeys: () => el.getAttributeNames().filter((n) => n.startsWith("data-")).map((n) => camel(n.slice(5))),
          getOwnPropertyDescriptor: (_, p) => ({ enumerable: true, configurable: true, value: el.getAttribute("data-" + kebab(p)) }),
        }
      );
    }
    get style() {
      return styleOf(this);
    }
    set style(v) {
      styleOf(this).cssText = v;
    }
    get children() {
      return list(elementsOf(N.kids(this[ID])));
    }
    get childElementCount() {
      return elementsOf(N.kids(this[ID])).length;
    }
    get firstElementChild() {
      return wrap(elementsOf(N.kids(this[ID]))[0] ?? -1);
    }
    get lastElementChild() {
      const k = elementsOf(N.kids(this[ID]));
      return wrap(k[k.length - 1] ?? -1);
    }
    get nextElementSibling() {
      return sibling(this, 1, true);
    }
    get previousElementSibling() {
      return sibling(this, -1, true);
    }
    get innerHTML() {
      return N.innerHTML(this[ID]);
    }
    set innerHTML(v) {
      const removed = N.kids(this[ID]).map(wrap);
      N.setInnerHTML(this[ID], String(v));
      const added = N.kids(this[ID]);
      record({ type: "childList", target: this, addedNodes: added.map(wrap), removedNodes: removed });
      for (const c of added) connected(c);
    }
    get outerHTML() {
      return N.outerHTML(this[ID]);
    }
    set outerHTML(v) {
      const t = document.createElement("template");
      t.innerHTML = v;
      this.replaceWith(...t.content.childNodes);
    }
    get innerText() {
      return N.text(this[ID]);
    }
    set innerText(v) {
      this.textContent = v;
    }
    get outerText() {
      return this.innerText;
    }
    insertAdjacentHTML(where, text) {
      const t = document.createElement("template");
      t.innerHTML = text;
      this.insertAdjacentElement(where, t.content);
    }
    insertAdjacentText(where, text) {
      this.insertAdjacentElement(where, document.createTextNode(text));
    }
    insertAdjacentElement(where, el) {
      switch (String(where).toLowerCase()) {
        case "beforebegin":
          return this.parentNode && insertNode(this.parentNode, el, this);
        case "afterbegin":
          return insertNode(this, el, this.firstChild);
        case "beforeend":
          return insertNode(this, el, null);
        case "afterend":
          return this.parentNode && insertNode(this.parentNode, el, this.nextSibling);
      }
      throw new DOMException("bad position", "SyntaxError");
    }
    append(...nodes) {
      for (const n of nodes) insertNode(this, typeof n === "string" ? document.createTextNode(n) : n, null);
    }
    prepend(...nodes) {
      const first = this.firstChild;
      for (const n of nodes) insertNode(this, typeof n === "string" ? document.createTextNode(n) : n, first);
    }
    before(...nodes) {
      const p = this.parentNode;
      if (p) for (const n of nodes) insertNode(p, typeof n === "string" ? document.createTextNode(n) : n, this);
    }
    after(...nodes) {
      const p = this.parentNode;
      const next = this.nextSibling;
      if (p) for (const n of nodes) insertNode(p, typeof n === "string" ? document.createTextNode(n) : n, next);
    }
    replaceWith(...nodes) {
      const p = this.parentNode;
      if (!p) return;
      this.before(...nodes);
      p.removeChild(this);
    }
    replaceChildren(...nodes) {
      for (const c of this.childNodes) this.removeChild(c);
      this.append(...nodes);
    }
    remove() {
      const p = this.parentNode;
      if (p) p.removeChild(this);
    }
    querySelector(s) {
      return wrap(query(this[ID], s, false)[0] ?? -1);
    }
    querySelectorAll(s) {
      return list(query(this[ID], s, true));
    }
    getElementsByTagName(t) {
      return this.querySelectorAll(t);
    }
    getElementsByClassName(c) {
      return this.querySelectorAll(String(c).trim().split(/\s+/).map((x) => "." + CSS.escape(x)).join(""));
    }
    matches(s) {
      const r = N.matches(this[ID], String(s));
      if (r === null) throw new DOMException("'" + s + "' is not a valid selector", "SyntaxError");
      return r;
    }
    webkitMatchesSelector(s) {
      return this.matches(s);
    }
    closest(s) {
      for (let n = this; n && n.nodeType === 1; n = n.parentElement) if (n.matches(s)) return n;
      return null;
    }
    getBoundingClientRect() {
      return rect(this[ID]);
    }
    getClientRects() {
      return [rect(this[ID])];
    }
    get clientWidth() {
      return this === document.documentElement ? window.innerWidth : N.elScroll(this[ID])[4];
    }
    get clientHeight() {
      return this === document.documentElement ? window.innerHeight : N.elScroll(this[ID])[5];
    }
    get clientTop() {
      return 0;
    }
    get clientLeft() {
      return 0;
    }
    get scrollWidth() {
      return N.elScroll(this[ID])[2];
    }
    get scrollHeight() {
      return N.elScroll(this[ID])[3];
    }
    get scrollTop() {
      return this === document.documentElement || this === document.body ? window.scrollY : N.elScroll(this[ID])[1];
    }
    set scrollTop(v) {
      if (this === document.documentElement || this === document.body) window.scrollTo(window.scrollX, v);
      else N.setElScroll(this[ID], this.scrollLeft, +v);
      changed();
    }
    get scrollLeft() {
      return this === document.documentElement || this === document.body ? window.scrollX : N.elScroll(this[ID])[0];
    }
    set scrollLeft(v) {
      if (this === document.documentElement || this === document.body) window.scrollTo(v, window.scrollY);
      else N.setElScroll(this[ID], +v, this.scrollTop);
      changed();
    }
    scrollTo(a, b) {
      const o = typeof a === "object" && a ? a : { left: a, top: b };
      if (o.behavior === "smooth") smooth(this);
      if (this === document.documentElement || this === document.body) return window.scrollTo(o);
      N.setElScroll(this[ID], o.left ?? this.scrollLeft, o.top ?? this.scrollTop);
      changed();
    }
    scroll(a, b) {
      this.scrollTo(a, b);
    }
    scrollBy(a, b) {
      const o = typeof a === "object" && a ? a : { left: a, top: b };
      this.scrollTo({ left: this.scrollLeft + (o.left || 0), top: this.scrollTop + (o.top || 0), behavior: o.behavior });
    }
    scrollIntoView(o) {
      if (o && typeof o === "object" && o.behavior === "smooth") smooth(this);
      const r = this.getBoundingClientRect();
      window.scrollTo(window.scrollX, window.scrollY + r.top);
    }
    get offsetWidth() {
      return Math.round(N.rect(this[ID])[2]);
    }
    get offsetHeight() {
      return Math.round(N.rect(this[ID])[3]);
    }
    get offsetTop() {
      return Math.round(N.rect(this[ID])[1] + window.scrollY);
    }
    get offsetLeft() {
      return Math.round(N.rect(this[ID])[0] + window.scrollX);
    }
    get offsetParent() {
      return document.body;
    }
    focus() {
      const before = document.activeElement;
      if (before === this) return;
      document.activeElement = this;
      if (before && before !== document.body) dispatch(before, new FocusEvent("blur"));
      dispatch(this, new FocusEvent("focus"));
      dispatch(this, new FocusEvent("focusin", { bubbles: true }));
    }
    blur() {
      if (document.activeElement !== this) return;
      document.activeElement = document.body;
      dispatch(this, new FocusEvent("blur"));
    }
    click() {
      const e = new MouseEvent("click", { bubbles: true, cancelable: true });
      if (this.localName === "input" && /^(checkbox|radio)$/i.test(this.type)) this.checked = this.type === "radio" ? true : !this.checked;
      dispatch(this, e);
    }
    animate(keyframes, options) {
      return new Animation(new KeyframeEffect(this, keyframes, options), document.timeline).__start();
    }
    getAnimations() {
      return lfm.animations.filter((a) => a.effect.target === this && a.playState !== "finished");
    }
    attachShadow() {
      unverified("shadow DOM (attachShadow)");
    }
    requestFullscreen() {
      return new Promise(() => {});
    }
    setPointerCapture() {}
    releasePointerCapture() {}
    hasPointerCapture() {
      return false;
    }
    computedStyleMap() {
      unverified("computedStyleMap");
    }
  }
  const smooth = (el) => {
    if (lfm.reduce) N.report("motion", "smooth scrolling by script", el && el[ID] !== undefined ? el[ID] : -1);
    N.report("touch", "", -1);
  };
  // Properties reflected from attributes, by kind.
  const reflect = (C, names, kind = "string") => {
    for (const n of names) {
      const attr = n === "htmlFor" ? "for" : n === "httpEquiv" ? "http-equiv" : n.toLowerCase();
      Object.defineProperty(C.prototype, n, {
        configurable: true,
        get() {
          const v = N.attr(this[ID], attr);
          if (kind === "bool") return v !== null;
          if (kind === "number") return v === null || isNaN(+v) ? 0 : +v;
          if (kind === "url") return v === null ? "" : (N.url(v, document.baseURI) || [v])[0];
          return v ?? "";
        },
        set(v) {
          if (kind === "bool") v ? setAttribute(this, attr, "") : this.removeAttribute(attr);
          else setAttribute(this, attr, v);
        },
      });
    }
  };
  class HTMLElement extends Element {
    get hidden() {
      return this.hasAttribute("hidden");
    }
    set hidden(v) {
      v ? setAttribute(this, "hidden", v === "until-found" ? v : "") : this.removeAttribute("hidden");
    }
    get tabIndex() {
      const v = this.getAttribute("tabindex");
      return v === null ? (/^(a|button|input|select|textarea)$/.test(this.localName) ? 0 : -1) : +v;
    }
    set tabIndex(v) {
      setAttribute(this, "tabindex", v);
    }
    get isContentEditable() {
      return this.getAttribute("contenteditable") === "true";
    }
    showPopover() {
      setAttribute(this, "data-lfm-popover-open", "");
    }
    hidePopover() {
      this.removeAttribute("data-lfm-popover-open");
    }
    togglePopover() {
      this.hasAttribute("data-lfm-popover-open") ? this.hidePopover() : this.showPopover();
    }
  }
  reflect(HTMLElement, ["title", "lang", "dir", "accessKey", "translate", "contentEditable", "inputMode", "enterKeyHint", "autocapitalize", "popover"]);
  reflect(HTMLElement, ["inert", "draggable", "spellcheck"], "bool");
  const classes = {};
  const element = (name, tags, extra = {}) => {
    const C = class extends HTMLElement {};
    Object.defineProperty(C, "name", { value: name });
    Object.defineProperties(C.prototype, Object.getOwnPropertyDescriptors(extra));
    for (const t of tags) classes[t] = C;
    G[name] = C;
    return C;
  };
  const form = {
    get value() {
      const s = values.get(this);
      if (s !== undefined) return s;
      if (this.localName === "textarea") return this.textContent;
      if (this.localName === "select") {
        const o = this.options[this.selectedIndex];
        return o ? o.value : "";
      }
      if (this.localName === "input" && this.type === "range") return rangeValue(this);
      return N.attr(this[ID], "value") ?? (/^(checkbox|radio)$/i.test(this.type) ? "on" : "");
    },
    set value(v) {
      values.set(this, String(v));
      changed();
    },
    get checked() {
      const s = checks.get(this);
      return s !== undefined ? s : this.hasAttribute("checked");
    },
    set checked(v) {
      checks.set(this, !!v);
      changed();
    },
    get form() {
      return this.closest("form");
    },
    get type() {
      const t = (N.attr(this[ID], "type") || "").toLowerCase();
      return this.localName === "button" ? t || "submit" : this.localName === "select" ? "select-one" : this.localName === "textarea" ? "textarea" : t || "text";
    },
    set type(v) {
      setAttribute(this, "type", v);
    },
    get validity() {
      return validity(this);
    },
    get validationMessage() {
      const v = validity(this);
      return v.valid ? "" : custom.get(this) || (v.valueMissing ? "Please fill out this field." : v.rangeUnderflow ? "Value must be greater than or equal to " + this.min + "." : v.rangeOverflow ? "Value must be less than or equal to " + this.max + "." : v.stepMismatch ? "Please enter a valid value." : v.typeMismatch ? "Please enter a valid value." : "Please match the requested format.");
    },
    get willValidate() {
      return !this.disabled && !/^(hidden|button|reset)$/i.test(this.type);
    },
    get valueAsNumber() {
      if (!numeric(this)) return NaN;
      const v = this.value;
      if (/^(date|datetime-local|month|week|time)$/.test(this.type)) {
        const d = this.valueAsDate;
        return d ? d.getTime() : NaN;
      }
      return v === "" ? NaN : Number(v);
    },
    set valueAsNumber(n) {
      if (!numeric(this)) throw new DOMException("This input element does not support Number values.", "InvalidStateError");
      this.value = Number.isFinite(n) ? String(n) : "";
    },
    get valueAsDate() {
      if (!/^(date|datetime-local|month|time)$/.test(this.type) || !this.value) return null;
      const d = new RealDate(this.type === "time" ? "1970-01-01T" + this.value + "Z" : this.type === "month" ? this.value + "-01T00:00:00Z" : this.value + (this.type === "date" ? "T00:00:00Z" : "Z"));
      return isNaN(d) ? null : d;
    },
    set valueAsDate(d) {
      this.value = d ? d.toISOString().slice(0, this.type === "date" ? 10 : this.type === "month" ? 7 : 16) : "";
    },
    stepUp(n = 1) {
      step(this, n);
    },
    stepDown(n = 1) {
      step(this, -n);
    },
    get labels() {
      return this.id ? document.querySelectorAll('label[for="' + CSS.escape(this.id) + '"]') : [];
    },
    checkValidity() {
      const ok = validity(this).valid;
      if (!ok) dispatch(this, new Event("invalid", { cancelable: true }));
      return ok;
    },
    reportValidity() {
      return this.checkValidity();
    },
    setCustomValidity(m) {
      if (m) custom.set(this, String(m));
      else custom.delete(this);
    },
    select() {},
    setSelectionRange() {},
  };
  const values = new WeakMap();
  const checks = new WeakMap();
  const custom = new WeakMap();
  const numeric = (el) => el.localName === "input" && /^(number|range|date|datetime-local|month|week|time)$/.test(el.type);
  const num = (v, d) => (v === null || v === "" || isNaN(Number(v)) ? d : Number(v));
  // The constraints browsers check (HTML's constraint validation), on the current value.
  const validity = (el) => {
    const v = el.value;
    const t = el.type;
    const r = { valueMissing: false, typeMismatch: false, patternMismatch: false, tooLong: false, tooShort: false, rangeUnderflow: false, rangeOverflow: false, stepMismatch: false, badInput: false, customError: custom.has(el) };
    if (el.disabled || el.localName === "button" || /^(hidden|button|reset|submit|image)$/.test(t)) return { ...r, customError: false, valid: true };
    if (el.hasAttribute("required")) {
      if (/^(checkbox)$/.test(t)) r.valueMissing = !el.checked;
      else if (t === "radio") r.valueMissing = !(el.name ? [...document.querySelectorAll('input[type=radio][name="' + CSS.escape(el.name) + '"]')].some((x) => x.checked) : el.checked);
      else r.valueMissing = v === "";
    }
    if (v !== "") {
      if (t === "email") r.typeMismatch = !v.split(el.multiple ? "," : "\u0000").every((x) => /^[^\s@]+@[^\s@]+$/.test(x.trim()));
      if (t === "url") r.typeMismatch = !N.url(v, null);
      const pattern = el.getAttribute && el.getAttribute("pattern");
      if (pattern !== null && pattern !== undefined && /^(text|search|url|tel|email|password)$/.test(t)) {
        // Browsers compile pattern with the v flag; an engine without it gets the u flag.
        for (const flag of ["v", "u"]) {
          try {
            r.patternMismatch = !new RegExp("^(?:" + pattern + ")$", flag).test(v);
            break;
          } catch (_) {}
        }
      }
      if (numeric(el) && t !== "range") {
        const n = el.valueAsNumber;
        if (isNaN(n)) r.badInput = t === "number";
        else {
          const min = el.getAttribute("min"), max = el.getAttribute("max");
          const asNum = (x) => (/^(date|datetime-local|month|time)$/.test(t) ? new RealDate(t === "time" ? "1970-01-01T" + x + "Z" : x + (t === "date" ? "T00:00:00Z" : t === "month" ? "-01T00:00:00Z" : "Z")).getTime() : Number(x));
          if (min !== null && min !== "" && n < asNum(min)) r.rangeUnderflow = true;
          if (max !== null && max !== "" && n > asNum(max)) r.rangeOverflow = true;
          const st = el.getAttribute("step");
          if (t === "number" && st !== "any") {
            const s = num(st, 1);
            const base = num(min, 0);
            r.stepMismatch = s > 0 && Math.abs((n - base) / s - Math.round((n - base) / s)) > 1e-9;
          }
        }
      }
    }
    r.valid = !Object.values(r).some(Boolean);
    return r;
  };
  // A range input without a value sits at the middle of its range, on a step.
  const rangeValue = (el) => {
    const min = num(el.getAttribute("min"), 0), max = Math.max(min, num(el.getAttribute("max"), 100));
    const v = N.attr(el[ID], "value");
    const n = v === null || isNaN(Number(v)) ? min + (max - min) / 2 : Math.min(max, Math.max(min, Number(v)));
    const st = num(el.getAttribute("step"), 1);
    return String(st > 0 ? Math.min(max, min + Math.round((n - min) / st) * st) : n);
  };
  const step = (el, k) => {
    if (!numeric(el)) throw new DOMException("This form element is not steppable.", "InvalidStateError");
    const st = num(el.getAttribute("step"), 1);
    let n = num(el.value, num(el.getAttribute("min"), 0)) + st * k;
    const min = el.getAttribute("min"), max = el.getAttribute("max");
    if (min !== null && min !== "") n = Math.max(n, Number(min));
    if (max !== null && max !== "") n = Math.min(n, Number(max));
    el.value = String(Math.round(n * 1e9) / 1e9);
  };
  for (const t of ["input", "textarea", "button", "select", "output", "fieldset"]) void t;
  const Input = element("HTMLInputElement", ["input"], form);
  reflect(Input, ["name", "placeholder", "autocomplete", "pattern", "min", "max", "step", "accept", "defaultValue"]);
  reflect(Input, ["disabled", "required", "readOnly", "multiple", "autofocus"], "bool");
  const TextArea = element("HTMLTextAreaElement", ["textarea"], form);
  reflect(TextArea, ["name", "placeholder"]);
  reflect(TextArea, ["disabled", "required", "readOnly"], "bool");
  const Button = element("HTMLButtonElement", ["button"], form);
  reflect(Button, ["name"]);
  reflect(Button, ["disabled"], "bool");
  // Properties of several objects, getters kept as getters.
  const mix = (...objs) => objs.reduce((o, x) => Object.defineProperties(o, Object.getOwnPropertyDescriptors(x)), {});
  const Select = element("HTMLSelectElement", ["select"], mix(form, {
    get options() {
      return this.querySelectorAll("option");
    },
    get selectedIndex() {
      const s = selected.get(this);
      if (s !== undefined) return s;
      const o = [...this.options];
      const k = o.findIndex((x) => x.hasAttribute("selected"));
      return k >= 0 ? k : o.length ? 0 : -1;
    },
    set selectedIndex(k) {
      selected.set(this, +k);
      values.delete(this);
      changed();
    },
    get selectedOptions() {
      return [this.options[this.selectedIndex]].filter(Boolean);
    },
  }));
  Object.defineProperty(Select.prototype, "value", {
    get() {
      const o = this.options[this.selectedIndex];
      return o ? o.value : "";
    },
    set(v) {
      this.selectedIndex = [...this.options].findIndex((o) => o.value === String(v));
    },
  });
  reflect(Select, ["name"]);
  reflect(Select, ["disabled", "required", "multiple"], "bool");
  const selected = new WeakMap();
  const Option = element("HTMLOptionElement", ["option"], {
    get value() {
      return N.attr(this[ID], "value") ?? this.textContent.trim();
    },
    set value(v) {
      setAttribute(this, "value", v);
    },
    get text() {
      return this.textContent;
    },
    get selected() {
      const s = this.closest("select");
      return s ? s.options[s.selectedIndex] === this : this.hasAttribute("selected");
    },
    set selected(v) {
      const s = this.closest("select");
      if (s && v) s.selectedIndex = [...s.options].indexOf(this);
    },
  });
  reflect(Option, ["label"]);
  reflect(Option, ["disabled"], "bool");
  const Form = element("HTMLFormElement", ["form"], {
    get elements() {
      const a = this.querySelectorAll("input, select, textarea, button, output, fieldset");
      for (const e of a) if (e.name && !(e.name in a)) a[e.name] = e;
      a.namedItem = (n) => a.find((e) => e.name === n || e.id === n) || null;
      return a;
    },
    get length() {
      return this.elements.length;
    },
    submit() {},
    requestSubmit(s) {
      if (dispatch(this, new SubmitEvent("submit", { bubbles: true, cancelable: true, submitter: s || null }))) unshown("form submission");
    },
    reset() {
      for (const e of this.elements) {
        values.delete(e);
        checks.delete(e);
      }
      dispatch(this, new Event("reset", { bubbles: true }));
    },
    checkValidity() {
      return true;
    },
    reportValidity() {
      return true;
    },
  });
  reflect(Form, ["action", "method", "name", "target", "enctype"]);
  reflect(Form, ["noValidate"], "bool");
  const A = element("HTMLAnchorElement", ["a"], {
    get pathname() {
      return (N.url(this.href, document.baseURI) || [])[7] || "";
    },
    get hash() {
      return (N.url(this.href, document.baseURI) || [])[9] || "";
    },
    get search() {
      return (N.url(this.href, document.baseURI) || [])[8] || "";
    },
    get host() {
      return (N.url(this.href, document.baseURI) || [])[4] || "";
    },
    get hostname() {
      return (N.url(this.href, document.baseURI) || [])[5] || "";
    },
    get origin() {
      return (N.url(this.href, document.baseURI) || [])[10] || "";
    },
    get protocol() {
      return (N.url(this.href, document.baseURI) || [])[1] || "";
    },
    get text() {
      return this.textContent;
    },
  });
  reflect(A, ["href"], "url");
  reflect(A, ["target", "rel", "download", "hreflang", "type", "referrerPolicy"]);
  const Img = element("HTMLImageElement", ["img"], {
    get complete() {
      return true;
    },
    get naturalWidth() {
      return +(this.getAttribute("width") || 0);
    },
    get naturalHeight() {
      return +(this.getAttribute("height") || 0);
    },
    get currentSrc() {
      return this.src;
    },
    decode() {
      return Promise.resolve();
    },
  });
  reflect(Img, ["src"], "url");
  reflect(Img, ["alt", "srcset", "sizes", "loading", "decoding", "crossOrigin", "fetchPriority", "useMap"]);
  reflect(Img, ["width", "height"], "number");
  reflect(Img, ["isMap"], "bool");
  const media = {
    play() {
      playing.add(this);
      dispatch(this, new Event("play"));
      return Promise.resolve();
    },
    pause() {
      playing.delete(this);
      dispatch(this, new Event("pause"));
    },
    get paused() {
      return !playing.has(this);
    },
    load() {},
    canPlayType() {
      return "maybe";
    },
    get duration() {
      return NaN;
    },
    get readyState() {
      return 4;
    },
    get ended() {
      return false;
    },
    get currentTime() {
      return 0;
    },
    set currentTime(_) {},
    get volume() {
      return 1;
    },
    set volume(_) {},
    get playbackRate() {
      return 1;
    },
    set playbackRate(_) {},
  };
  // Videos a script plays, until a script pauses them.
  const playing = new Set();
  const Media = element("HTMLMediaElement", [], media);
  reflect(Media, ["src"], "url");
  reflect(Media, ["preload", "crossOrigin"]);
  reflect(Media, ["autoplay", "loop", "muted", "controls", "playsInline", "defaultMuted"], "bool");
  for (const [name, tag] of [["HTMLVideoElement", "video"], ["HTMLAudioElement", "audio"]]) {
    const C = class extends Media {};
    Object.defineProperty(C, "name", { value: name });
    classes[tag] = C;
    G[name] = C;
  }
  reflect(G.HTMLVideoElement, ["poster"], "url");
  // WebKit's prefixed fullscreen, which Chrome still answers and reports as deprecated.
  for (const [name, type] of [["webkitEnterFullscreen", "PrefixedVideoEnterFullscreen"], ["webkitEnterFullScreen", "PrefixedVideoEnterFullScreen"], ["webkitExitFullscreen", "PrefixedVideoExitFullscreen"], ["webkitExitFullScreen", "PrefixedVideoExitFullScreen"]])
    Object.defineProperty(G.HTMLVideoElement.prototype, name, { configurable: true, value() {
      deprecated(type);
    } });
  for (const [name, type] of [["webkitSupportsFullscreen", "PrefixedVideoSupportsFullscreen"], ["webkitDisplayingFullscreen", "PrefixedVideoDisplayingFullscreen"]])
    Object.defineProperty(G.HTMLVideoElement.prototype, name, { configurable: true, get() {
      deprecated(type);
      return false;
    } });
  reflect(G.HTMLVideoElement, ["width", "height"], "number");
  const contexts = new WeakMap();
  element("HTMLCanvasElement", ["canvas"], {
    getContext(kind) {
      if (kind !== "2d") {
        unshown("canvas " + kind + " drawing");
        return null;
      }
      unshown("canvas drawing");
      let c = contexts.get(this);
      if (!c) contexts.set(this, (c = canvas2d(this)));
      return c;
    },
    get width() {
      return +(this.getAttribute("width") || 300);
    },
    set width(v) {
      setAttribute(this, "width", v);
    },
    get height() {
      return +(this.getAttribute("height") || 150);
    },
    set height(v) {
      setAttribute(this, "height", v);
    },
    toDataURL() {
      return "data:,";
    },
    toBlob(f) {
      setTimeout(() => f(null), 0);
    },
  });
  // Drawing calls succeed and draw nothing the checks see (named once as unverified above).
  const canvas2d = (canvas) =>
    new Proxy(
      { canvas, measureText: (t) => ({ width: String(t).length * 8, actualBoundingBoxAscent: 8, actualBoundingBoxDescent: 2 }), getImageData: (x, y, w, h) => ({ width: w, height: h, data: new Uint8ClampedArray(w * h * 4) }), createImageData: (w, h) => ({ width: w, height: h, data: new Uint8ClampedArray(w * h * 4) }), getTransform: () => ({ a: 1, b: 0, c: 0, d: 1, e: 0, f: 0 }), isPointInPath: () => false },
      {
        get: (t, p) => (p in t ? t[p] : typeof p === "string" && /^(create\w*Gradient|createPattern)$/.test(p) ? () => ({ addColorStop() {} }) : typeof p === "string" && /^[a-z]/.test(p) && !/^(fillStyle|strokeStyle|font|lineWidth|globalAlpha|textAlign|textBaseline|lineCap|lineJoin|shadow\w*|filter|globalCompositeOperation|imageSmoothing\w*|direction|letterSpacing|miterLimit|lineDashOffset)$/.test(p) ? () => {} : t["__" + String(p)]),
        set: (t, p, v) => ((t["__" + String(p)] = v), true),
      }
    );
  element("HTMLTemplateElement", ["template"], {
    get content() {
      const f = N.content(this[ID]);
      fragments.add(f);
      return wrap(f);
    },
  });
  element("HTMLDialogElement", ["dialog"], {
    get open() {
      return this.hasAttribute("open");
    },
    set open(v) {
      v ? setAttribute(this, "open", "") : this.removeAttribute("open");
    },
    show() {
      this.open = true;
    },
    showModal() {
      this.open = true;
    },
    close(v) {
      if (!this.open) return;
      this.open = false;
      this.returnValue = v ?? this.returnValue ?? "";
      dispatch(this, new Event("close"));
    },
  });
  element("HTMLDetailsElement", ["details"], {
    get open() {
      return this.hasAttribute("open");
    },
    set open(v) {
      v ? setAttribute(this, "open", "") : this.removeAttribute("open");
      setTimeout(() => dispatch(this, new Event("toggle")), 0);
    },
  });
  const Script = element("HTMLScriptElement", ["script"], {
    get text() {
      return this.textContent;
    },
    set text(v) {
      this.textContent = v;
    },
  });
  reflect(Script, ["src"], "url");
  reflect(Script, ["type", "crossOrigin", "integrity", "referrerPolicy"]);
  reflect(Script, ["async", "defer", "noModule"], "bool");
  const Link = element("HTMLLinkElement", ["link"], {
    get relList() {
      return new DOMTokenList(this, "rel");
    },
    get sheet() {
      return null;
    },
  });
  reflect(Link, ["href"], "url");
  reflect(Link, ["rel", "as", "media", "type", "crossOrigin", "hreflang", "sizes", "fetchPriority"]);
  reflect(Link, ["disabled"], "bool");
  element("HTMLStyleElement", ["style"], {
    get sheet() {
      return null;
    },
  });
  const Label = element("HTMLLabelElement", ["label"], {
    get control() {
      return this.htmlFor ? document.getElementById(this.htmlFor) : this.querySelector("input, select, textarea, button");
    },
  });
  reflect(Label, ["htmlFor"]);
  element("HTMLIFrameElement", ["iframe"], {
    get contentWindow() {
      unverified("the window of an iframe");
    },
    get contentDocument() {
      return null;
    },
  });
  reflect(G.HTMLIFrameElement, ["src"], "url");
  const Meta = element("HTMLMetaElement", ["meta"]);
  reflect(Meta, ["name", "content", "httpEquiv", "charset"]);
  element("HTMLBodyElement", ["body"]);
  element("HTMLHtmlElement", ["html"]);
  element("HTMLHeadElement", ["head"]);
  element("HTMLDivElement", ["div"]);
  element("HTMLSpanElement", ["span"]);
  element("HTMLParagraphElement", ["p"]);
  element("HTMLHeadingElement", ["h1", "h2", "h3", "h4", "h5", "h6"]);
  element("HTMLUListElement", ["ul"]);
  element("HTMLOListElement", ["ol"]);
  element("HTMLLIElement", ["li"]);
  // Tables as their DOM interfaces build them.
  const childrenNamed = (el, ...tags) => [...el.children].filter((c) => tags.includes(c.localName));
  const insertAt = (parent, tag, k, among) => {
    const n = document.createElement(tag);
    if (k === -1 || k === among.length) parent.appendChild(n);
    else if (k < -1 || k > among.length) throw new DOMException("The index provided (" + k + ") is outside the range.", "IndexSizeError");
    else among[k].before(n);
    return n;
  };
  const rowsOf = (el) => (el.localName === "table" ? [...childrenNamed(el, "thead"), ...childrenNamed(el, "tbody", "tr"), ...childrenNamed(el, "tfoot")].flatMap((x) => (x.localName === "tr" ? [x] : childrenNamed(x, "tr"))) : childrenNamed(el, "tr"));
  const section = {
    get rows() {
      return list(rowsOf(this).map((r) => r[ID]));
    },
    insertRow(k = -1) {
      const rows = rowsOf(this);
      if (this.localName === "table" && (k === -1 || k === rows.length) && rows.length > 0) return rows[rows.length - 1].parentNode.appendChild(document.createElement("tr"));
      if (this.localName === "table" && rows.length === 0) {
        const body = childrenNamed(this, "tbody").pop() || this.appendChild(document.createElement("tbody"));
        return body.appendChild(document.createElement("tr"));
      }
      return insertAt(rows[Math.min(k, rows.length - 1)]?.parentNode || this, "tr", k === rows.length ? -1 : k, rows);
    },
    deleteRow(k) {
      const rows = rowsOf(this);
      const r = rows[k === -1 ? rows.length - 1 : k];
      if (r) r.remove();
      else if (k !== -1) throw new DOMException("The index provided (" + k + ") is outside the range.", "IndexSizeError");
    },
  };
  element("HTMLTableElement", ["table"], mix(section, {
    get tBodies() {
      return list(childrenNamed(this, "tbody").map((b) => b[ID]));
    },
    get tHead() {
      return childrenNamed(this, "thead")[0] || null;
    },
    get tFoot() {
      return childrenNamed(this, "tfoot")[0] || null;
    },
    get caption() {
      return childrenNamed(this, "caption")[0] || null;
    },
    createTBody() {
      const b = document.createElement("tbody");
      const last = childrenNamed(this, "tbody").pop();
      last ? last.after(b) : this.appendChild(b);
      return b;
    },
    createTHead() {
      return this.tHead || this.insertBefore(document.createElement("thead"), this.firstElementChild);
    },
    createTFoot() {
      return this.tFoot || this.appendChild(document.createElement("tfoot"));
    },
    createCaption() {
      return this.caption || this.insertBefore(document.createElement("caption"), this.firstChild);
    },
    deleteTHead() {
      this.tHead?.remove();
    },
    deleteTFoot() {
      this.tFoot?.remove();
    },
    deleteCaption() {
      this.caption?.remove();
    },
  }));
  element("HTMLTableSectionElement", ["thead", "tbody", "tfoot"], section);
  element("HTMLTableRowElement", ["tr"], {
    get cells() {
      return list(childrenNamed(this, "td", "th").map((c) => c[ID]));
    },
    get rowIndex() {
      const t = this.closest("table");
      return t ? rowsOf(t).indexOf(this) : -1;
    },
    get sectionRowIndex() {
      return this.parentNode ? childrenNamed(this.parentNode, "tr").indexOf(this) : -1;
    },
    insertCell(k = -1) {
      return insertAt(this, "td", k, childrenNamed(this, "td", "th"));
    },
    deleteCell(k) {
      const c = childrenNamed(this, "td", "th");
      c[k === -1 ? c.length - 1 : k]?.remove();
    },
  });
  const Cell = element("HTMLTableCellElement", ["td", "th"], {
    get cellIndex() {
      return this.parentNode ? childrenNamed(this.parentNode, "td", "th").indexOf(this) : -1;
    },
  });
  for (const [k, attr] of [["colSpan", "colspan"], ["rowSpan", "rowspan"]])
    Object.defineProperty(Cell.prototype, k, {
      get() {
        const v = parseInt(this.getAttribute(attr), 10);
        return v > 0 ? v : 1;
      },
      set(v) {
        setAttribute(this, attr, v);
      },
    });
  reflect(Cell, ["headers", "scope", "abbr"]);
  element("HTMLPictureElement", ["picture"]);
  element("HTMLSourceElement", ["source"]);
  element("HTMLProgressElement", ["progress"]);
  element("HTMLSlotElement", ["slot"]);
  element("HTMLUnknownElement", []);
  class SVGElement extends Element {
    get dataset() {
      return Object.getOwnPropertyDescriptor(Element.prototype, "dataset").get.call(this);
    }
    getBBox() {
      const r = this.getBoundingClientRect();
      return { x: 0, y: 0, width: r.width, height: r.height };
    }
    getTotalLength() {
      unverified("SVG geometry (getTotalLength)");
    }
    getPointAtLength() {
      unverified("SVG geometry (getPointAtLength)");
    }
    getScreenCTM() {
      return { a: 1, b: 0, c: 0, d: 1, e: 0, f: 0, inverse() {
        return this;
      } };
    }
  }
  const SVGSVGElement = class extends SVGElement {};
  const SVGGraphicsElement = class extends SVGElement {};
  const SVGPathElement = class extends SVGGraphicsElement {};
  const classFor = (tag, ns) => (ns === "svg" ? (tag === "svg" ? SVGSVGElement : tag === "path" ? SVGPathElement : SVGGraphicsElement) : ns === "math" ? Element : classes[tag] || (tag.includes("-") ? HTMLElement : HTMLElement));

  class DocumentFragment extends Node {
    get nodeType() {
      return 11;
    }
    get nodeName() {
      return "#document-fragment";
    }
    get children() {
      return list(elementsOf(N.kids(this[ID])));
    }
    get firstElementChild() {
      return wrap(elementsOf(N.kids(this[ID]))[0] ?? -1);
    }
    get childElementCount() {
      return elementsOf(N.kids(this[ID])).length;
    }
    get parentNode() {
      return null;
    }
    querySelector(s) {
      return Element.prototype.querySelector.call(this, s);
    }
    querySelectorAll(s) {
      return Element.prototype.querySelectorAll.call(this, s);
    }
    getElementById(i) {
      return this.querySelector("#" + CSS.escape(i));
    }
    append(...n) {
      Element.prototype.append.apply(this, n);
    }
    prepend(...n) {
      Element.prototype.prepend.apply(this, n);
    }
    replaceChildren(...n) {
      Element.prototype.replaceChildren.apply(this, n);
    }
  }
  const fragment = () => {
    const f = N.create("lfm-fragment", "html");
    fragments.add(f);
    return wrap(f);
  };

  // ── The document ──
  class Document extends Node {}
  const document = Object.create(Document.prototype);
  const cookies = new Map();
  let title = null;
  Object.defineProperties(document, {
    nodeType: { value: 9 },
    nodeName: { value: "#document" },
    documentElement: { get: () => wrap(N.query(N.root(), ":root", false)[0] ?? -1) },
    head: { get: () => wrap(N.query(N.root(), "head", false)[0] ?? -1) },
    body: { get: () => wrap(N.query(N.root(), "body", false)[0] ?? -1) },
    scrollingElement: { get: () => document.documentElement },
    title: {
      get: () => (title !== null ? title : (wrap(N.query(N.root(), "title", false)[0] ?? -1)?.textContent || "").trim()),
      set: (v) => {
        title = String(v);
      },
    },
    URL: { get: () => location.href },
    documentURI: { get: () => location.href },
    baseURI: { get: () => N.base() },
    referrer: { value: "" },
    domain: { get: () => location.hostname },
    characterSet: { value: "UTF-8" },
    charset: { value: "UTF-8" },
    contentType: { value: "text/html" },
    compatMode: { value: "CSS1Compat" },
    visibilityState: { value: "visible" },
    hidden: { value: false },
    defaultView: { get: () => window },
    cookie: {
      get: () => [...cookies].map(([k, v]) => k + "=" + v).join("; "),
      set: (v) => {
        N.report("cookie", String(v), lfm.current);
        const [pair, ...attrs] = String(v).split(";");
        const k = pair.indexOf("=");
        const name = (k < 0 ? "" : pair.slice(0, k)).trim();
        const expired = attrs.some((a) => /^\s*max-age\s*=\s*(0|-)/i.test(a) || (/^\s*expires\s*=/i.test(a) && new RealDate(a.split("=")[1]) < new RealDate(EPOCH)));
        if (expired) cookies.delete(name);
        else cookies.set(name, pair.slice(k + 1).trim());
      },
    },
    images: { get: () => document.querySelectorAll("img") },
    links: { get: () => document.querySelectorAll("a[href], area[href]") },
    forms: { get: () => document.querySelectorAll("form") },
    scripts: { get: () => document.querySelectorAll("script") },
    fonts: {
      value: Object.assign(new EventTarget(), {
        ready: Promise.resolve(),
        status: "loaded",
        load: () => Promise.resolve([]),
        check: () => true,
        add() {
          unshown("fonts loaded by script (FontFace)");
        },
        forEach() {},
        size: 0,
      }),
    },
    timeline: { value: { get currentTime() {
      return lfm.time;
    } } },
  });
  document.readyState = "loading";
  document.currentScript = null;
  document.activeElement = null;
  Object.assign(document, {
    getElementById: (i) => wrap(N.byId(String(i))),
    querySelector: (s) => wrap(query(N.root(), s, false)[0] ?? -1),
    querySelectorAll: (s) => list(query(N.root(), s, true)),
    getElementsByTagName: (t) => document.querySelectorAll(t),
    getElementsByClassName: (c) => document.querySelectorAll(String(c).trim().split(/\s+/).map((x) => "." + CSS.escape(x)).join("")),
    getElementsByName: (n) => document.querySelectorAll('[name="' + CSS.escape(n) + '"]'),
    createElement: (t) => wrap(N.create(String(t).toLowerCase(), "html")),
    createElementNS: (ns, t) => wrap(N.create(String(t).replace(/^\w+:/, ""), /svg/.test(ns) ? "svg" : /MathML/.test(ns) ? "math" : "html")),
    createTextNode: (s) => wrap(N.createText(String(s))),
    createComment: (s) => wrap(N.createComment(String(s))),
    createDocumentFragment: fragment,
    createEvent: (kind) => {
      const lower = String(kind).toLowerCase();
      if (lower === "keyboardevents") deprecated("DocumentCreateEventKeyboardEvents");
      if (lower === "transitionevent") deprecated("DocumentCreateEventTransitionEvent");
      const e = new (kind === "CustomEvent" ? CustomEvent : kind.startsWith("Mouse") ? MouseEvent : Event)("");
      e.initEvent = (type, bubbles, cancelable) => Object.assign(e, { type, bubbles: !!bubbles, cancelable: !!cancelable });
      e.initCustomEvent = (type, bubbles, cancelable, detail) => Object.assign(e, { type, bubbles: !!bubbles, cancelable: !!cancelable, detail });
      return e;
    },
    createRange: () => ({ selectNodeContents() {}, setStart() {}, setEnd() {}, collapse() {}, expand() {
      deprecated("RangeExpand");
    }, getBoundingClientRect: () => new DOMRect(), createContextualFragment: (h) => {
      const t = document.createElement("template");
      t.innerHTML = h;
      return t.content;
    } }),
    createTreeWalker: () => unverified("document.createTreeWalker"),
    importNode: (n, deep) => n.cloneNode(deep),
    adoptNode: (n) => n,
    hasFocus: () => true,
    getSelection: () => window.getSelection(),
    elementFromPoint: (x, y) => wrap(N.hit(x, y)),
    elementsFromPoint: (x, y) => [wrap(N.hit(x, y))].filter(Boolean),
    getAnimations: () => lfm.animations.filter((a) => a.playState !== "finished"),
    write: () => unverified("document.write"),
    writeln: () => unverified("document.writeln"),
    open: () => unverified("document.open"),
    execCommand: () => unverified("document.execCommand"),
    startViewTransition: (f) => {
      const done = Promise.resolve(typeof f === "function" ? f() : undefined);
      return { finished: done, ready: done, updateCallbackDone: done, skipTransition() {} };
    },
    exitFullscreen: () => Promise.resolve(),
    append: () => unverified("document.append"),
  });
  for (const k of ["addEventListener", "removeEventListener", "dispatchEvent"]) document[k] = EventTarget.prototype[k];
  cache.set(N.root(), document);
  document[ID] = N.root();

  // ── Animations (Web Animations), on the virtual clock ──
  const timing = (o) => {
    const t = typeof o === "number" ? { duration: o } : o || {};
    return { duration: +t.duration || 0, delay: +t.delay || 0, iterations: t.iterations === undefined ? 1 : +t.iterations, fill: t.fill || "auto", easing: t.easing || "linear", direction: t.direction || "normal", endDelay: +t.endDelay || 0 };
  };
  const frames = (k) => {
    if (Array.isArray(k)) return k.map((f) => ({ ...f }));
    if (!k) return [];
    const props = Object.keys(k).filter((p) => !["offset", "easing", "composite"].includes(p));
    const n = Math.max(...props.map((p) => (Array.isArray(k[p]) ? k[p].length : 1)));
    return Array.from({ length: n }, (_, i) => Object.fromEntries(props.map((p) => [p, Array.isArray(k[p]) ? k[p][Math.min(i, k[p].length - 1)] : k[p]])));
  };
  class KeyframeEffect {
    constructor(target, keyframes, options) {
      this.target = target;
      this.__frames = frames(keyframes);
      this.__timing = timing(options);
    }
    getKeyframes() {
      return this.__frames;
    }
    getTiming() {
      return this.__timing;
    }
    getComputedTiming() {
      const t = this.__timing;
      return { ...t, endTime: t.delay + t.duration * t.iterations + t.endDelay, activeDuration: t.duration * t.iterations };
    }
    updateTiming(o) {
      Object.assign(this.__timing, o);
    }
  }
  class Animation extends EventTarget {
    constructor(effect, timeline) {
      super();
      this.effect = effect || null;
      this.timeline = timeline || null;
      this.playState = "idle";
      this.startTime = null;
      this.playbackRate = 1;
      this.id = "";
      this.onfinish = null;
      this.oncancel = null;
      this.__finished = null;
      this.__resolve = null;
      this.__reset();
    }
    __reset() {
      this.finished = new Promise((r, j) => {
        this.__resolve = r;
        this.__reject = j;
      });
      this.finished.catch(() => {});
    }
    __start() {
      const e = this.effect;
      if (!e || !e.target) return this;
      const moves = e.__frames.some((f) => Object.keys(f).some((p) => motionProps.has(kebab(p))));
      if (moves && e.__timing.duration > 0) {
        N.report("touch", "", e.target[ID]);
        N.report("animated", "", e.target[ID]);
        if (lfm.reduce) N.report("motion", "an animation started by script (element.animate)", e.target[ID]);
      }
      this.play();
      return this;
    }
    __apply(k) {
      const f = this.effect.__frames[k];
      if (!f || !this.effect.target || this.effect.target.nodeType !== 1) return;
      const s = this.effect.target.style;
      for (const [p, v] of Object.entries(f)) if (!["offset", "easing", "composite"].includes(p)) s.setProperty(kebab(p), String(v));
    }
    play() {
      if (this.playState === "running") return;
      if (this.playState !== "paused") this.startTime = lfm.time;
      else this.startTime = lfm.time - (this.__held || 0);
      this.playState = "running";
      if (!lfm.animations.includes(this)) lfm.animations.push(this);
      const fill = this.effect.__timing.fill;
      if (fill === "backwards" || fill === "both") this.__apply(0);
      stepAnimations();
    }
    pause() {
      if (this.playState !== "running") return;
      this.__held = lfm.time - this.startTime;
      this.playState = "paused";
    }
    finish() {
      if (this.playState === "finished") return;
      this.playState = "finished";
      const fill = this.effect.__timing.fill;
      if (fill === "forwards" || fill === "both") this.__apply(this.effect.__frames.length - 1);
      const self = this;
      Promise.resolve().then(() => {
        self.__resolve(self);
        const e = new Event("finish");
        dispatch(self, e);
      });
    }
    cancel() {
      if (this.playState === "idle") return;
      this.playState = "idle";
      lfm.animations.splice(lfm.animations.indexOf(this), 1);
      this.__reject(new DOMException("The user aborted a request.", "AbortError"));
      this.__reset();
      dispatch(this, new Event("cancel"));
    }
    reverse() {
      this.playbackRate = -this.playbackRate;
    }
    updatePlaybackRate(r) {
      this.playbackRate = r;
    }
    persist() {}
    commitStyles() {
      this.__apply(this.effect.__frames.length - 1);
    }
    get currentTime() {
      return this.startTime === null ? null : this.playState === "paused" ? this.__held : lfm.time - this.startTime;
    }
    set currentTime(t) {
      this.startTime = lfm.time - t;
      stepAnimations();
    }
    get pending() {
      return false;
    }
    get ready() {
      return Promise.resolve(this);
    }
  }
  const stepAnimations = () => {
    for (const a of [...lfm.animations]) {
      if (a.playState !== "running") continue;
      const t = a.effect.getComputedTiming();
      if (Number.isFinite(t.endTime) && lfm.time - a.startTime >= t.endTime) a.finish();
    }
  };
  G.Animation = Animation;
  G.KeyframeEffect = KeyframeEffect;

  // ── Observers ──
  const margins = (m, w, h) => {
    const p = String(m || "0px").trim().split(/\s+/).map((v, i) => (v.endsWith("%") ? (parseFloat(v) / 100) * (i % 2 === 0 ? h : w) : parseFloat(v) || 0));
    const [t, r = t, b = t, l = r] = p;
    return [t, r, b, l];
  };
  class IntersectionObserver {
    constructor(cb, o = {}) {
      this.__cb = cb;
      this.root = o.root || null;
      this.rootMargin = o.rootMargin || "0px";
      this.thresholds = [].concat(o.threshold ?? 0).map(Number).sort((a, b) => a - b);
      this.__targets = new Map();
      this.__script = lfm.current;
    }
    observe(t) {
      if (!this.__targets.has(t)) this.__targets.set(t, null);
      lfm.observing.add(this);
      changed();
    }
    unobserve(t) {
      this.__targets.delete(t);
      if (!this.__targets.size) lfm.observing.delete(this);
    }
    disconnect() {
      this.__targets.clear();
      lfm.observing.delete(this);
    }
    takeRecords() {
      return [];
    }
    __check() {
      const entries = [];
      const vw = window.innerWidth, vh = window.innerHeight;
      const root = this.root ? this.root.getBoundingClientRect() : new DOMRect(0, 0, vw, vh);
      const [mt, mr, mb, ml] = margins(this.rootMargin, root.width, root.height);
      const rb = new DOMRect(root.x - ml, root.y - mt, root.width + ml + mr, root.height + mt + mb);
      for (const [t, last] of this.__targets) {
        if (!t.isConnected) continue;
        const r = t.getBoundingClientRect();
        const x0 = Math.max(r.left, rb.left), y0 = Math.max(r.top, rb.top), x1 = Math.min(r.right, rb.right), y1 = Math.min(r.bottom, rb.bottom);
        const hit = x1 >= x0 && y1 >= y0 && (x1 > x0 || y1 > y0 || r.width === 0 || r.height === 0);
        const area = r.width * r.height;
        const ratio = hit ? (area > 0 ? ((x1 - x0) * (y1 - y0)) / area : 1) : 0;
        const crossed = this.thresholds.filter((th) => (th === 0 ? hit : ratio >= th)).length;
        const state = hit + ":" + crossed;
        if (state === last) continue;
        this.__targets.set(t, state);
        entries.push({ target: t, isIntersecting: hit && crossed > 0, intersectionRatio: ratio, boundingClientRect: r, intersectionRect: hit ? new DOMRect(x0, y0, x1 - x0, y1 - y0) : new DOMRect(), rootBounds: rb, time: lfm.time, isVisible: false });
      }
      if (entries.length) {
        lfm.current = this.__script;
        guard(this.__cb, this, [entries, this]);
      }
    }
  }
  class ResizeObserver {
    constructor(cb) {
      this.__cb = cb;
      this.__targets = new Map();
      this.__script = lfm.current;
    }
    observe(t) {
      this.__targets.set(t, null);
      lfm.observing.add(this);
      changed();
    }
    unobserve(t) {
      this.__targets.delete(t);
    }
    disconnect() {
      this.__targets.clear();
      lfm.observing.delete(this);
    }
    __check() {
      const entries = [];
      for (const [t, last] of this.__targets) {
        const r = t.getBoundingClientRect();
        const size = r.width + "x" + r.height;
        if (size === last) continue;
        this.__targets.set(t, size);
        const box = [{ inlineSize: r.width, blockSize: r.height }];
        entries.push({ target: t, contentRect: new DOMRect(0, 0, r.width, r.height), borderBoxSize: box, contentBoxSize: box, devicePixelContentBoxSize: box });
      }
      if (entries.length) {
        lfm.current = this.__script;
        guard(this.__cb, this, [entries, this]);
      }
    }
  }
  class MutationObserver {
    constructor(cb) {
      this.__cb = cb;
      this.__targets = [];
      this.__queue = [];
      this.__script = lfm.current;
    }
    observe(target, o = {}) {
      this.__targets.push({ target, o });
      if (!mutationObservers.includes(this)) mutationObservers.push(this);
    }
    disconnect() {
      this.__targets = [];
      this.__queue = [];
      mutationObservers.splice(mutationObservers.indexOf(this), 1);
    }
    takeRecords() {
      const q = this.__queue;
      this.__queue = [];
      return q;
    }
    __record(r) {
      const wanted = this.__targets.some(({ target, o }) => {
        const near = r.target === target || (o.subtree && target.contains(r.target));
        if (!near) return false;
        if (r.type === "childList") return !!o.childList;
        if (r.type === "attributes") return !!(o.attributes || o.attributeFilter || o.attributeOldValue) && (!o.attributeFilter || o.attributeFilter.includes(r.attributeName));
        return !!(o.characterData || o.characterDataOldValue);
      });
      if (!wanted) return;
      if (!this.__queue.length)
        queueMicrotask(() => {
          const q = this.takeRecords();
          if (q.length) {
            lfm.current = this.__script;
            guard(this.__cb, this, [q, this]);
          }
        });
      this.__queue.push({ addedNodes: [], removedNodes: [], attributeName: null, oldValue: null, previousSibling: null, nextSibling: null, ...r });
    }
  }

  // ── Media queries ──
  const touch = () => N.viewport()[0] < 768;
  const feature = (f) => {
    const m = /^\(\s*([a-z-]+)\s*(?::\s*([^)]+?))?\s*\)$/i.exec(f.trim());
    const r = /^\(\s*([a-z-]+)\s*(<=|>=|<|>|=)\s*([^)]+?)\s*\)$/i.exec(f.trim());
    const [w, h] = N.viewport();
    const len = (v) => {
      const n = parseFloat(v);
      return /em$/.test(v) ? n * 16 : n;
    };
    const dims = { width: w, height: h, "device-width": w, "device-height": h, "aspect-ratio": w / h, resolution: 1 };
    if (r) {
      const a = dims[r[1].toLowerCase()];
      if (a === undefined) return unknown(f);
      const b = len(r[3]);
      return { "<=": a <= b, ">=": a >= b, "<": a < b, ">": a > b, "=": a === b }[r[2]];
    }
    if (!m) return unknown(f);
    const [, name, value] = m;
    const v = (value || "").trim().toLowerCase();
    const key = name.toLowerCase();
    for (const [pre, cmp] of [["min-", (a, b) => a >= b], ["max-", (a, b) => a <= b]]) {
      if (key.startsWith(pre)) {
        const d = key.slice(pre.length);
        if (d === "aspect-ratio") {
          const [p, q] = v.split("/").map(Number);
          return cmp(w / h, p / (q || 1));
        }
        if (d === "resolution" || d === "device-pixel-ratio" || d === "-webkit-device-pixel-ratio") return cmp(1, parseFloat(v));
        if (dims[d] !== undefined) return cmp(dims[d], len(v));
      }
    }
    switch (key) {
      case "prefers-reduced-motion":
        // A script that asks may move things differently when motion is to be reduced.
        N.report("touch", "", -1);
        return value === undefined ? lfm.reduce : v === "reduce" ? lfm.reduce : v === "no-preference" ? !lfm.reduce : false;
      case "prefers-color-scheme":
        return value === undefined || v === "light";
      case "prefers-contrast":
        return value === undefined ? false : v === "no-preference";
      case "prefers-reduced-transparency":
      case "prefers-reduced-data":
        return value === undefined ? false : v === "no-preference";
      case "forced-colors":
        return value === undefined ? false : v === "none";
      case "inverted-colors":
        return value === undefined ? false : v === "none";
      case "hover":
      case "any-hover":
        return value === undefined ? !touch() : v === (touch() ? "none" : "hover");
      case "pointer":
      case "any-pointer":
        return value === undefined ? true : v === (touch() ? "coarse" : "fine");
      case "orientation":
        return v === (h >= w ? "portrait" : "landscape");
      case "display-mode":
        return v === "browser";
      case "scripting":
        return value === undefined || v === "enabled";
      case "update":
        return value === undefined || v === "fast";
      case "color":
        return true;
      case "monochrome":
        return value !== undefined && +v === 0;
      default:
        if (dims[key] !== undefined) return value === undefined ? dims[key] > 0 : dims[key] === len(v);
        return unknown(f);
    }
  };
  const unknown = (f) => {
    unshown("the media feature " + f + " in matchMedia");
    return false;
  };
  const mediaMatches = (q) =>
    String(q)
      .split(",")
      .some((part) => {
        let s = part.trim().toLowerCase();
        if (!s) return false;
        let not = false;
        if (s.startsWith("not ")) {
          not = true;
          s = s.slice(4);
        }
        s = s.replace(/^only\s+/, "");
        const terms = s.split(/\s+and\s+/);
        const ok = terms.every((t) => {
          t = t.trim();
          if (t === "screen" || t === "all") return true;
          if (t === "print" || t === "speech" || t === "tv") return false;
          if (/^not\s*\(/.test(t)) return !feature(t.slice(3));
          return feature(t);
        });
        return not ? !ok : ok;
      });
  const matchMedia = (q) => {
    const l = Object.assign(new EventTarget(), {
      media: String(q),
      matches: mediaMatches(q),
      onchange: null,
      addListener(f) {
        this.addEventListener("change", f);
      },
      removeListener(f) {
        this.removeEventListener("change", f);
      },
    });
    return l;
  };

  // ── URLs and requests ──
  class URLSearchParams {
    constructor(init = "") {
      this.__p = [];
      if (typeof init === "string") {
        for (const part of init.replace(/^\?/, "").split("&")) {
          if (!part) continue;
          const k = part.indexOf("=");
          const dec = (s) => decodeURIComponent(s.replace(/\+/g, " "));
          this.__p.push(k < 0 ? [dec(part), ""] : [dec(part.slice(0, k)), dec(part.slice(k + 1))]);
        }
      } else if (init && typeof init[Symbol.iterator] === "function") for (const [k, v] of init) this.__p.push([String(k), String(v)]);
      else if (init) for (const [k, v] of Object.entries(init)) this.__p.push([k, String(v)]);
    }
    get(k) {
      return this.__p.find((p) => p[0] === k)?.[1] ?? null;
    }
    getAll(k) {
      return this.__p.filter((p) => p[0] === k).map((p) => p[1]);
    }
    has(k) {
      return this.__p.some((p) => p[0] === k);
    }
    set(k, v) {
      const i = this.__p.findIndex((p) => p[0] === k);
      this.__p = this.__p.filter((p, j) => p[0] !== k || j === i);
      if (i >= 0) this.__p[this.__p.findIndex((p) => p[0] === k)][1] = String(v);
      else this.__p.push([k, String(v)]);
      this.__sync?.();
    }
    append(k, v) {
      this.__p.push([String(k), String(v)]);
      this.__sync?.();
    }
    delete(k) {
      this.__p = this.__p.filter((p) => p[0] !== k);
      this.__sync?.();
    }
    sort() {
      this.__p.sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0));
    }
    forEach(f, self) {
      for (const [k, v] of this.__p) f.call(self, v, k, this);
    }
    keys() {
      return this.__p.map((p) => p[0])[Symbol.iterator]();
    }
    values() {
      return this.__p.map((p) => p[1])[Symbol.iterator]();
    }
    entries() {
      return this.__p.map((p) => [...p])[Symbol.iterator]();
    }
    [Symbol.iterator]() {
      return this.entries();
    }
    get size() {
      return this.__p.length;
    }
    toString() {
      const enc = (s) => encodeURIComponent(s).replace(/%20/g, "+");
      return this.__p.map(([k, v]) => enc(k) + "=" + enc(v)).join("&");
    }
  }
  const parts = ["href", "protocol", "username", "password", "host", "hostname", "port", "pathname", "search", "hash", "origin"];
  class URL {
    constructor(href, base) {
      const p = N.url(String(href), base === undefined ? null : String(base));
      if (!p) throw new TypeError("Invalid URL: " + href);
      this.__set(p);
    }
    __set(p) {
      parts.forEach((k, i) => (this["__" + k] = p[i]));
      const sp = new URLSearchParams(this.__search);
      sp.__sync = () => {
        const s = sp.toString();
        this.search = s ? "?" + s : "";
      };
      this.__params = sp;
    }
    get searchParams() {
      return this.__params;
    }
    toString() {
      return this.__href;
    }
    toJSON() {
      return this.__href;
    }
    static canParse(h, b) {
      return N.url(String(h), b === undefined ? null : String(b)) !== null;
    }
    static createObjectURL() {
      return "blob:" + location.origin + "/lfm";
    }
    static revokeObjectURL() {}
  }
  for (const k of parts)
    Object.defineProperty(URL.prototype, k, {
      get() {
        return this["__" + k];
      },
      set(v) {
        if (k === "origin") return;
        const rebuilt = { ...Object.fromEntries(parts.map((x) => [x, this["__" + x]])), [k]: String(v) };
        const s = k === "href" ? String(v) : rebuilt.protocol + "//" + (rebuilt.username ? rebuilt.username + (rebuilt.password ? ":" + rebuilt.password : "") + "@" : "") + (k === "hostname" ? rebuilt.hostname + (rebuilt.port ? ":" + rebuilt.port : "") : rebuilt.host) + rebuilt.pathname + (k === "search" && rebuilt.search && !rebuilt.search.startsWith("?") ? "?" : "") + rebuilt.search + (k === "hash" && rebuilt.hash && !rebuilt.hash.startsWith("#") ? "#" : "") + rebuilt.hash;
        const p = N.url(s, null);
        if (p) this.__set(p);
      },
    });
  class Headers {
    constructor(init) {
      this.__h = new Map();
      if (init) for (const [k, v] of init instanceof Headers ? init.__h : typeof init[Symbol.iterator] === "function" ? init : Object.entries(init)) this.__h.set(String(k).toLowerCase(), String(v));
    }
    get(k) {
      return this.__h.get(String(k).toLowerCase()) ?? null;
    }
    has(k) {
      return this.__h.has(String(k).toLowerCase());
    }
    set(k, v) {
      this.__h.set(String(k).toLowerCase(), String(v));
    }
    append(k, v) {
      this.set(k, this.has(k) ? this.get(k) + ", " + v : v);
    }
    delete(k) {
      this.__h.delete(String(k).toLowerCase());
    }
    forEach(f) {
      this.__h.forEach((v, k) => f(v, k, this));
    }
    entries() {
      return this.__h.entries();
    }
    [Symbol.iterator]() {
      return this.__h.entries();
    }
  }
  class Response {
    constructor(body = "", init = {}) {
      this.__body = body === null ? "" : String(body);
      this.status = init.status ?? 200;
      this.ok = this.status >= 200 && this.status < 300;
      this.statusText = init.statusText ?? "";
      this.headers = new Headers(init.headers);
      this.url = init.url || "";
      this.redirected = false;
      this.type = "basic";
      this.bodyUsed = false;
    }
    text() {
      this.bodyUsed = true;
      return Promise.resolve(this.__body);
    }
    json() {
      this.bodyUsed = true;
      return new Promise((r) => r(JSON.parse(this.__body)));
    }
    arrayBuffer() {
      return Promise.resolve(new TextEncoder().encode(this.__body).buffer);
    }
    blob() {
      return Promise.resolve(new Blob([this.__body]));
    }
    clone() {
      return new Response(this.__body, this);
    }
  }
  const never = () => new Promise(() => {});
  // A local file answers as the server would; a request to another site never answers (the checks
  // make none), and a local request other than GET has no server to answer it.
  const fetch = (input, init = {}) => {
    const href = typeof input === "string" ? input : input instanceof URL ? input.href : input && input.url;
    const u = N.url(String(href), document.baseURI);
    if (!u) return Promise.reject(new TypeError("Failed to parse URL from " + href));
    const method = String(init.method || (input && input.method) || "GET").toUpperCase();
    if (!N.local(u[0]) || (method !== "GET" && method !== "HEAD")) return never();
    const body = N.read(u[0]);
    const script = lfm.current;
    return new Promise((resolve) =>
      setTimeout(() => {
        if (body === null) N.report("request", "HTTP 404 " + u[7] + u[8], script);
        resolve(new Response(body === null ? "Not Found" : body, { status: body === null ? 404 : 200, url: u[0], headers: { "content-type": u[7].endsWith(".json") ? "application/json" : "text/plain" } }));
      }, 1)
    );
  };
  class XMLHttpRequest extends EventTarget {
    constructor() {
      super();
      this.readyState = 0;
      this.status = 0;
      this.responseText = "";
      this.response = "";
      this.responseType = "";
      this.onload = this.onerror = this.onreadystatechange = null;
    }
    open(method, url, async) {
      if (async === false) deprecated("XMLHttpRequestSynchronousInNonWorkerOutsideBeforeUnload");
      this.__m = method;
      this.__u = url;
      this.readyState = 1;
    }
    setRequestHeader() {}
    getResponseHeader() {
      return null;
    }
    getAllResponseHeaders() {
      return "";
    }
    abort() {}
    send() {
      fetch(this.__u, { method: this.__m }).then((r) =>
        r.text().then((t) => {
          this.readyState = 4;
          this.status = r.status;
          this.responseText = t;
          this.response = this.responseType === "json" ? JSON.parse(t) : t;
          dispatch(this, new Event("readystatechange"));
          dispatch(this, new ProgressEvent("load"));
          dispatch(this, new ProgressEvent("loadend"));
        })
      );
    }
  }
  XMLHttpRequest.DONE = 4;

  // ── Small platform pieces ──
  class Storage {
    constructor() {
      this.__m = new Map();
    }
    get length() {
      return this.__m.size;
    }
    key(k) {
      return [...this.__m.keys()][k] ?? null;
    }
    getItem(k) {
      return this.__m.has(String(k)) ? this.__m.get(String(k)) : null;
    }
    setItem(k, v) {
      this.__m.set(String(k), String(v));
    }
    removeItem(k) {
      this.__m.delete(String(k));
    }
    clear() {
      this.__m.clear();
    }
  }
  class TextEncoder {
    get encoding() {
      return "utf-8";
    }
    encode(s = "") {
      const b = [];
      for (const ch of String(s)) {
        let c = ch.codePointAt(0);
        if (c < 0x80) b.push(c);
        else if (c < 0x800) b.push(0xc0 | (c >> 6), 0x80 | (c & 63));
        else if (c < 0x10000) b.push(0xe0 | (c >> 12), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63));
        else b.push(0xf0 | (c >> 18), 0x80 | ((c >> 12) & 63), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63));
      }
      return new Uint8Array(b);
    }
  }
  class TextDecoder {
    constructor(label = "utf-8") {
      this.encoding = label;
    }
    decode(buf) {
      if (!buf) return "";
      const b = buf instanceof Uint8Array ? buf : new Uint8Array(buf.buffer || buf);
      let s = "";
      for (let i = 0; i < b.length; ) {
        const c = b[i];
        let cp, n;
        if (c < 0x80) [cp, n] = [c, 1];
        else if (c >> 5 === 6) [cp, n] = [((c & 31) << 6) | (b[i + 1] & 63), 2];
        else if (c >> 4 === 14) [cp, n] = [((c & 15) << 12) | ((b[i + 1] & 63) << 6) | (b[i + 2] & 63), 3];
        else [cp, n] = [((c & 7) << 18) | ((b[i + 1] & 63) << 12) | ((b[i + 2] & 63) << 6) | (b[i + 3] & 63), 4];
        s += String.fromCodePoint(cp);
        i += n;
      }
      return s;
    }
  }
  const B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  const btoa = (s) => {
    s = String(s);
    let out = "";
    for (let i = 0; i < s.length; i += 3) {
      const [a, b, c] = [s.charCodeAt(i), s.charCodeAt(i + 1), s.charCodeAt(i + 2)];
      if (a > 255 || b > 255 || c > 255) throw new DOMException("The string to be encoded contains characters outside of the Latin1 range.", "InvalidCharacterError");
      const n = (a << 16) | ((b || 0) << 8) | (c || 0);
      out += B64[n >> 18] + B64[(n >> 12) & 63] + (i + 1 < s.length ? B64[(n >> 6) & 63] : "=") + (i + 2 < s.length ? B64[n & 63] : "=");
    }
    return out;
  };
  const atob = (s) => {
    s = String(s).replace(/[\s=]/g, "");
    let out = "", acc = 0, bits = 0;
    for (const ch of s) {
      const v = B64.indexOf(ch);
      if (v < 0) throw new DOMException("The string to be decoded is not correctly encoded.", "InvalidCharacterError");
      acc = (acc << 6) | v;
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        out += String.fromCharCode((acc >> bits) & 255);
      }
    }
    return out;
  };
  class Blob {
    constructor(parts = [], o = {}) {
      this.__s = parts.map(String).join("");
      this.type = o.type || "";
    }
    get size() {
      return this.__s.length;
    }
    text() {
      return Promise.resolve(this.__s);
    }
    slice() {
      return this;
    }
  }
  class AbortSignal extends EventTarget {
    constructor() {
      super();
      this.aborted = false;
      this.reason = undefined;
      this.onabort = null;
    }
    throwIfAborted() {
      if (this.aborted) throw this.reason;
    }
    static timeout(ms) {
      const c = new AbortController();
      setTimeout(() => c.abort(new DOMException("signal timed out", "TimeoutError")), ms);
      return c.signal;
    }
    static abort(r) {
      const c = new AbortController();
      c.abort(r);
      return c.signal;
    }
  }
  class AbortController {
    constructor() {
      this.signal = new AbortSignal();
    }
    abort(reason) {
      if (this.signal.aborted) return;
      this.signal.aborted = true;
      this.signal.reason = reason ?? new DOMException("signal is aborted without reason", "AbortError");
      dispatch(this.signal, new Event("abort"));
    }
  }
  const clone = (v) => (v === undefined ? undefined : JSON.parse(JSON.stringify(v)));
  const crypto = {
    getRandomValues: (a) => {
      for (let i = 0; i < a.length; i++) a[i] = Math.floor(Math.random() * 4294967296);
      return a;
    },
    randomUUID: () => "10000000-1000-4000-8000-100000000000".replace(/[018]/g, (c) => (c ^ (Math.floor(Math.random() * 256) & (15 >> (c / 4)))).toString(16)),
    get subtle() {
      return unverified("crypto.subtle");
    },
  };

  // Numbers as the common locales write them; other Intl services are named when used.
  const separators = { en: [",", "."], de: [".", ","], fr: [" ", ","], es: [".", ","], it: [".", ","], nl: [".", ","], pt: [".", ","], sv: [" ", ","], da: [".", ","], nb: [" ", ","], fi: [" ", ","], pl: [" ", ","], cs: [" ", ","], ch: ["’", "."], at: [" ", ","] };
  const symbols = { EUR: "€", USD: "$", GBP: "£", CHF: "CHF", JPY: "¥", SEK: "kr", DKK: "kr.", NOK: "kr", PLN: "zł", CZK: "Kč", CAD: "CA$", AUD: "A$" };
  class NumberFormat {
    constructor(locale, o = {}) {
      const tag = String([].concat(locale || "en-US")[0] || "en-US");
      this.__tag = tag;
      const lang = tag.split("-")[0].toLowerCase();
      const region = (tag.split("-")[1] || "").toLowerCase();
      this.__sep = region === "ch" && lang === "de" ? separators.ch : region === "at" ? separators.at : separators[lang] || separators.en;
      this.__o = o;
      this.__lang = lang;
      const style = o.style || "decimal";
      const fraction = style === "currency" ? (o.currency === "JPY" ? 0 : 2) : 0;
      this.__min = o.minimumFractionDigits ?? (style === "percent" ? 0 : fraction);
      this.__max = Math.max(this.__min, o.maximumFractionDigits ?? (style === "currency" ? fraction : style === "percent" ? 0 : 3));
      if (o.notation && o.notation !== "standard") unshown("Intl.NumberFormat with notation " + o.notation);
    }
    format(n) {
      const o = this.__o;
      let v = Number(n);
      if (o.style === "percent") v *= 100;
      if (!Number.isFinite(v)) return String(v);
      let fixed = Math.abs(v).toFixed(this.__max);
      if (this.__max > this.__min) fixed = fixed.replace(new RegExp("0{1," + (this.__max - this.__min) + "}$"), "").replace(/\.$/, "");
      let [int, frac] = fixed.split(".");
      if (o.useGrouping !== false && !(this.__lang === "es" && int.length <= 4) && !(this.__lang === "pl" && int.length <= 4)) int = int.replace(/\B(?=(\d{3})+(?!\d))/g, this.__sep[0]);
      let s = int + (frac ? this.__sep[1] + frac : "");
      const neg = v < 0 && Number(fixed) !== 0;
      if (o.style === "percent") s = this.__lang === "en" ? s + "%" : s + " %";
      if (o.style === "currency") {
        const sym = o.currencyDisplay === "code" ? o.currency : symbols[o.currency] || o.currency;
        s = this.__lang === "en" || (this.__lang === "nl" && false) ? sym + s : this.__lang === "nl" ? sym + " " + s : s + " " + sym;
      }
      return (neg ? "-" : "") + s;
    }
    formatToParts(n) {
      return [{ type: "literal", value: this.format(n) }];
    }
    resolvedOptions() {
      return { locale: this.__tag, numberingSystem: "latn", style: this.__o.style || "decimal", minimumFractionDigits: this.__min, maximumFractionDigits: this.__max, ...this.__o };
    }
    static supportedLocalesOf(l) {
      return [].concat(l);
    }
  }
  class PluralRules {
    constructor(locale, o = {}) {
      this.__lang = String([].concat(locale || "en")[0]).split("-")[0];
      this.__o = o;
    }
    select(n) {
      if (this.__o.type === "ordinal") {
        if (this.__lang !== "en") return "other";
        const t = n % 10, h = n % 100;
        return t === 1 && h !== 11 ? "one" : t === 2 && h !== 12 ? "two" : t === 3 && h !== 13 ? "few" : "other";
      }
      if (this.__lang === "fr") return n >= 0 && n < 2 ? "one" : "other";
      return n === 1 ? "one" : "other";
    }
    resolvedOptions() {
      return { locale: this.__lang, type: this.__o.type || "cardinal" };
    }
  }
  // Dates in the common locales and time zones. A zone is UTC, a fixed offset, or one following
  // the EU or US daylight-saving rule; any other is unverified, never guessed.
  const zones = {
    EU1: "Europe/Berlin Europe/Paris Europe/Vienna Europe/Zurich Europe/Amsterdam Europe/Brussels Europe/Madrid Europe/Rome Europe/Stockholm Europe/Copenhagen Europe/Oslo Europe/Warsaw Europe/Prague Europe/Budapest Europe/Luxembourg Europe/Ljubljana Europe/Zagreb Europe/Bratislava Europe/Belgrade Europe/Monaco Europe/Malta Europe/Andorra Europe/Vaduz Europe/San_Marino Europe/Vatican Europe/Gibraltar Europe/Tirane Europe/Sarajevo Europe/Skopje Europe/Podgorica",
    EU0: "Europe/London Europe/Dublin Europe/Lisbon Atlantic/Canary Atlantic/Madeira Atlantic/Faroe",
    EU2: "Europe/Helsinki Europe/Athens Europe/Bucharest Europe/Sofia Europe/Riga Europe/Tallinn Europe/Vilnius Europe/Kiev Europe/Kyiv Asia/Nicosia",
    US5: "America/New_York America/Toronto America/Detroit",
    US6: "America/Chicago America/Winnipeg",
    US7: "America/Denver America/Edmonton",
    US8: "America/Los_Angeles America/Vancouver",
  };
  const zoneOf = {};
  for (const [k, list] of Object.entries(zones)) for (const z of list.split(" ")) zoneOf[z] = k;
  const lastSunday = (y, m) => {
    const d = new RealDate(Date.UTC(y, m + 1, 0));
    return d.getUTCDate() - d.getUTCDay();
  };
  const nthSunday = (y, m, n) => {
    const first = new RealDate(Date.UTC(y, m, 1)).getUTCDay();
    return 1 + ((7 - first) % 7) + 7 * (n - 1);
  };
  // Minutes east of UTC in a zone at an instant.
  const offset = (zone, t) => {
    if (!zone || zone === "UTC" || zone === "Etc/UTC" || zone === "GMT") return 0;
    const fixed = /^(?:Etc\/GMT|UTC|GMT)([+-])(\d{1,2})(?::?(\d{2}))?$/.exec(zone);
    if (fixed) return (zone.startsWith("Etc/") ? -1 : 1) * (fixed[1] === "+" ? 1 : -1) * (+fixed[2] * 60 + +(fixed[3] || 0));
    const k = zoneOf[zone];
    if (!k) {
      unverified("the time zone " + zone + " in Intl.DateTimeFormat");
    }
    const y = new RealDate(t).getUTCFullYear();
    if (k.startsWith("EU")) {
      const base = +k[2] * 60;
      const start = Date.UTC(y, 2, lastSunday(y, 2), 1), end = Date.UTC(y, 9, lastSunday(y, 9), 1);
      return base + (t >= start && t < end ? 60 : 0);
    }
    const base = -(+k[2]) * 60;
    const start = Date.UTC(y, 2, nthSunday(y, 2, 2), 2) - base * 60000, end = Date.UTC(y, 10, nthSunday(y, 10, 1), 2) - (base + 60) * 60000;
    return base + (t >= start && t < end ? 60 : 0);
  };
  const names = {
    de: ["Januar Februar März April Mai Juni Juli August September Oktober November Dezember", "Jan. Feb. März Apr. Mai Juni Juli Aug. Sept. Okt. Nov. Dez.", "Sonntag Montag Dienstag Mittwoch Donnerstag Freitag Samstag", "So. Mo. Di. Mi. Do. Fr. Sa."],
    en: ["January February March April May June July August September October November December", "Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec", "Sunday Monday Tuesday Wednesday Thursday Friday Saturday", "Sun Mon Tue Wed Thu Fri Sat"],
    fr: ["janvier février mars avril mai juin juillet août septembre octobre novembre décembre", "janv. févr. mars avr. mai juin juil. août sept. oct. nov. déc.", "dimanche lundi mardi mercredi jeudi vendredi samedi", "dim. lun. mar. mer. jeu. ven. sam."],
    es: ["enero febrero marzo abril mayo junio julio agosto septiembre octubre noviembre diciembre", "ene feb mar abr may jun jul ago sept oct nov dic", "domingo lunes martes miércoles jueves viernes sábado", "dom lun mar mié jue vie sáb"],
    it: ["gennaio febbraio marzo aprile maggio giugno luglio agosto settembre ottobre novembre dicembre", "gen feb mar apr mag giu lug ago set ott nov dic", "domenica lunedì martedì mercoledì giovedì venerdì sabato", "dom lun mar mer gio ven sab"],
    nl: ["januari februari maart april mei juni juli augustus september oktober november december", "jan feb mrt apr mei jun jul aug sep okt nov dec", "zondag maandag dinsdag woensdag donderdag vrijdag zaterdag", "zo ma di wo do vr za"],
    sv: ["januari februari mars april maj juni juli augusti september oktober november december", "jan. feb. mars apr. maj juni juli aug. sep. okt. nov. dec.", "söndag måndag tisdag onsdag torsdag fredag lördag", "sön mån tis ons tors fre lör"],
  };
  class DateTimeFormat {
    constructor(locale, o = {}) {
      const tag = String([].concat(locale || "en-US")[0] || "en-US");
      this.__tag = tag;
      this.__lang = tag.split("-")[0].toLowerCase();
      this.__region = (tag.split("-")[1] || "").toUpperCase();
      if (!names[this.__lang]) unverified("Intl.DateTimeFormat for " + tag);
      if (o.timeZoneName || o.era || o.fractionalSecondDigits || o.dayPeriod) unverified("Intl.DateTimeFormat with " + Object.keys(o).filter((k) => ["timeZoneName", "era", "fractionalSecondDigits", "dayPeriod"].includes(k)).join(", "));
      const styles = { full: { weekday: "long", day: "numeric", month: "long", year: "numeric" }, long: { day: "numeric", month: "long", year: "numeric" }, medium: { day: "numeric", month: "short", year: "numeric" }, short: { day: "2-digit", month: "2-digit", year: "2-digit" } };
      const times = { full: { hour: "2-digit", minute: "2-digit", second: "2-digit" }, long: { hour: "2-digit", minute: "2-digit", second: "2-digit" }, medium: { hour: "2-digit", minute: "2-digit", second: "2-digit" }, short: { hour: "2-digit", minute: "2-digit" } };
      let f = { ...(o.dateStyle ? styles[o.dateStyle] : {}), ...(o.timeStyle ? times[o.timeStyle] : {}) };
      for (const k of ["weekday", "year", "month", "day", "hour", "minute", "second"]) if (o[k]) f[k] = o[k];
      if (!Object.keys(f).length) f = { year: "numeric", month: "numeric", day: "numeric" };
      this.__f = f;
      this.__zone = o.timeZone;
      this.__h12 = o.hour12 !== undefined ? o.hour12 : o.hourCycle ? /h1[12]/.test(o.hourCycle) : this.__lang === "en" && (this.__region === "US" || this.__region === "");
      if (this.__zone) offset(this.__zone, EPOCH);
    }
    formatToParts(date) {
      const t = date === undefined ? EPOCH + lfm.time : +new RealDate(date);
      if (isNaN(t)) throw new RangeError("Invalid time value");
      const d = new RealDate(t + (this.__zone ? offset(this.__zone, t) : 0) * 60000);
      const f = this.__f, L = this.__lang, R = this.__region;
      const [months, shorts, days, dshort] = names[L].map((x) => x.split(" "));
      const two = (n) => String(n).padStart(2, "0");
      const v = {
        year: f.year === "2-digit" ? two(d.getUTCFullYear() % 100) : String(d.getUTCFullYear()),
        month: f.month === "long" ? months[d.getUTCMonth()] : f.month === "short" ? shorts[d.getUTCMonth()] : f.month === "narrow" ? months[d.getUTCMonth()][0].toUpperCase() : f.month === "2-digit" ? two(d.getUTCMonth() + 1) : String(d.getUTCMonth() + 1),
        day: f.day === "2-digit" ? two(d.getUTCDate()) : String(d.getUTCDate()),
        weekday: f.weekday === "long" ? days[d.getUTCDay()] : dshort[d.getUTCDay()],
      };
      let h = d.getUTCHours();
      const pm = h >= 12;
      if (this.__h12) h = h % 12 || 12;
      v.hour = f.hour === "2-digit" || (!this.__h12 && L !== "en") ? two(h) : String(h);
      v.minute = two(d.getUTCMinutes());
      v.second = two(d.getUTCSeconds());
      const parts = [];
      const lit = (value) => value && parts.push({ type: "literal", value });
      const put = (type) => parts.push({ type, value: v[type] });
      const words = f.month === "long" || f.month === "short" || f.month === "narrow";
      const has = (k) => f[k] !== undefined;
      // The date, in the locale's order and punctuation.
      const writeDate = () => {
        if (has("weekday")) {
          put("weekday");
          if (has("day") || has("month") || has("year")) lit(L === "en" ? ", " : L === "de" ? ", " : " ");
        }
        if (!has("day") && !has("month") && !has("year")) return;
        if (L === "sv" && !words) {
          const order = ["year", "month", "day"].filter(has);
          order.forEach((k, i) => (put(k), i < order.length - 1 && lit("-")));
          return;
        }
        if (words) {
          if (L === "en" && R !== "GB") {
            if (has("month")) put("month");
            if (has("day")) (lit(" "), put("day"));
            if (has("year")) (lit(has("day") ? ", " : " "), put("year"));
            return;
          }
          if (has("day")) (put("day"), lit(L === "de" ? ". " : L === "es" ? " de " : " "));
          if (has("month")) put("month");
          if (has("year")) (lit(L === "es" ? " de " : " "), put("year"));
          return;
        }
        const sep = L === "de" ? "." : L === "nl" ? "-" : "/";
        const order = L === "en" && R !== "GB" ? ["month", "day", "year"] : ["day", "month", "year"];
        const shown = order.filter(has);
        shown.forEach((k, i) => (put(k), i < shown.length - 1 && lit(sep)));
        if (L === "de" && shown.length < 3 && shown[shown.length - 1] !== "year") lit(".");
      };
      writeDate();
      if (has("hour") || has("minute")) {
        if (parts.length) lit(L === "en" ? ", " : L === "de" ? ", " : " ");
        if (has("hour")) put("hour");
        if (has("minute")) (has("hour") && lit(":"), put("minute"));
        if (has("second")) (lit(":"), put("second"));
        if (this.__h12) (lit(" "), parts.push({ type: "dayPeriod", value: pm ? "PM" : "AM" }));
      }
      return parts;
    }
    format(date) {
      return this.formatToParts(date).map((p) => p.value).join("");
    }
    formatRange(a, b) {
      return this.format(a) + " – " + this.format(b);
    }
    resolvedOptions() {
      return { locale: this.__tag, calendar: "gregory", numberingSystem: "latn", timeZone: this.__zone || "Europe/Berlin", ...this.__f };
    }
    static supportedLocalesOf(l) {
      return [].concat(l);
    }
  }
  const conjunctions = { de: ["und", "oder"], en: ["and", "or"], fr: ["et", "ou"], es: ["y", "o"], it: ["e", "o"], nl: ["en", "of"], sv: ["och", "eller"], pt: ["e", "ou"], da: ["og", "eller"], pl: ["i", "lub"] };
  class ListFormat {
    constructor(locale, o = {}) {
      const tag = String([].concat(locale || "en-US")[0] || "en-US");
      this.__lang = tag.split("-")[0].toLowerCase();
      this.__us = this.__lang === "en" && !/-GB$/i.test(tag);
      this.__type = o.type || "conjunction";
      this.__style = o.style || "long";
      if (!conjunctions[this.__lang]) unverified("Intl.ListFormat for " + tag);
    }
    format(list) {
      const a = [...list].map(String);
      if (a.length < 2) return a.join("");
      if (this.__type === "unit") return a.join(this.__style === "narrow" ? " " : ", ");
      const word = conjunctions[this.__lang][this.__type === "disjunction" ? 1 : 0];
      return a.slice(0, -1).join(", ") + (this.__us && a.length > 2 ? "," : "") + " " + word + " " + a[a.length - 1];
    }
    formatToParts(list) {
      return [{ type: "literal", value: this.format(list) }];
    }
  }
  const nativeDate = { date: RealDate.prototype.toLocaleDateString, time: RealDate.prototype.toLocaleTimeString, all: RealDate.prototype.toLocaleString };
  RealDate.prototype.toLocaleDateString = function (l, o = {}) {
    return l === undefined && !Object.keys(o).length ? nativeDate.date.call(this) : new DateTimeFormat(l, o.year || o.month || o.day || o.weekday || o.dateStyle ? o : { ...o, year: "numeric", month: "numeric", day: "numeric" }).format(this);
  };
  RealDate.prototype.toLocaleTimeString = function (l, o = {}) {
    return l === undefined && !Object.keys(o).length ? nativeDate.time.call(this) : new DateTimeFormat(l, o.hour || o.minute || o.timeStyle ? o : { ...o, hour: "2-digit", minute: "2-digit", second: "2-digit" }).format(this);
  };
  RealDate.prototype.toLocaleString = function (l, o = {}) {
    return l === undefined && !Object.keys(o).length ? nativeDate.all.call(this) : new DateTimeFormat(l, Object.keys(o).some((k) => k !== "timeZone" && k !== "hour12") ? o : { ...o, year: "numeric", month: "numeric", day: "numeric", hour: "2-digit", minute: "2-digit", second: "2-digit" }).format(this);
  };
  const Intl = new Proxy(
    { NumberFormat, PluralRules, DateTimeFormat, ListFormat },
    {
      get: (t, p) => (p in t ? t[p] : typeof p === "string" ? (p === "v8BreakIterator" && deprecated("IntlV8BreakIterator"), unverified("Intl." + p)) : undefined),
    }
  );
  const nativeLocale = Number.prototype.toLocaleString;
  Number.prototype.toLocaleString = function (locale, o) {
    return locale === undefined && o === undefined ? nativeLocale.call(this) : new NumberFormat(locale, o).format(this);
  };

  // ── The window ──
  const location = {};
  const setLocation = (href) => {
    const p = N.url(href, null);
    if (p) parts.forEach((k, i) => (location["__" + k] = p[i]));
  };
  for (const k of parts)
    Object.defineProperty(location, k, {
      enumerable: true,
      get: () => location["__" + k],
      set: (v) => {
        if (k === "hash") {
          const old = location.href;
          setLocation(location.href.replace(/#.*$/, "") + (String(v).startsWith("#") ? v : "#" + v));
          setTimeout(() => dispatch(window, new HashChangeEvent("hashchange", { oldURL: old, newURL: location.href })), 0);
        } else unshown("navigation by script (location." + k + ")");
      },
    });
  setLocation(N.base());
  Object.assign(location, {
    assign: () => unshown("navigation by script (location.assign)"),
    replace: () => unshown("navigation by script (location.replace)"),
    reload: () => unshown("navigation by script (location.reload)"),
    toString: () => location.href,
    ancestorOrigins: [],
  });
  const states = [null];
  const history = {
    get length() {
      return states.length;
    },
    get state() {
      return states[states.length - 1];
    },
    scrollRestoration: "auto",
    pushState: (s, _, url) => {
      states.push(clone(s) ?? null);
      if (url !== undefined && url !== null) setLocation(N.url(String(url), location.href)?.[0] || location.href);
    },
    replaceState: (s, _, url) => {
      states[states.length - 1] = clone(s) ?? null;
      if (url !== undefined && url !== null) setLocation(N.url(String(url), location.href)?.[0] || location.href);
    },
    back: () => unshown("history.back"),
    forward: () => unshown("history.forward"),
    go: () => unshown("history.go"),
  };
  let scrolled = false;
  const scrollWindow = (x, y) => {
    const [px, py] = N.scroll();
    N.scrollTo(x, y);
    const [nx, ny] = N.scroll();
    if (nx !== px || ny !== py) {
      scrolled = true;
      changed();
    }
  };
  const window = G;
  const timer = (fn, delay, args, every) => {
    const id = ++lfm.seq;
    const code = typeof fn === "function" ? fn : () => (0, eval)(String(fn));
    const d = Math.max(0, +delay || 0);
    lfm.timers.push({ id, fn: code, args, at: lfm.time + d, every: every ? Math.max(4, d) : undefined, seq: lfm.seq, script: lfm.current });
    return id;
  };
  const clearTimer = (id) => {
    const k = lfm.timers.findIndex((t) => t.id === id);
    if (k >= 0) lfm.timers.splice(k, 1);
  };
  Object.setPrototypeOf(G, EventTarget.prototype);
  // Called bare (addEventListener(...)), the window's event methods act on the window, as in
  // browsers.
  for (const k of ["addEventListener", "removeEventListener", "dispatchEvent"]) G[k] = EventTarget.prototype[k].bind(G);
  // Through descriptors: the unverified APIs are getters, asked only when a script uses them.
  Object.defineProperties(G, Object.getOwnPropertyDescriptors({
    window,
    self: G,
    top: G,
    parent: G,
    frames: G,
    opener: null,
    frameElement: null,
    document,
    location,
    history,
    navigator: {
      userAgent: "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36",
      language: "en-US",
      languages: ["en-US", "en"],
      platform: "Linux armv8l",
      vendor: "Google Inc.",
      onLine: true,
      cookieEnabled: true,
      hardwareConcurrency: 8,
      deviceMemory: 8,
      webdriver: false,
      doNotTrack: null,
      get maxTouchPoints() {
        return touch() ? 5 : 0;
      },
      clipboard: { writeText: () => Promise.resolve(), readText: () => never(), write: () => Promise.resolve() },
      sendBeacon: () => true,
      vibrate: () => true,
      userActivation: { isActive: false, hasBeenActive: false },
      connection: { effectiveType: "4g", saveData: false, addEventListener() {} },
      get serviceWorker() {
        unshown("service workers");
        return { register: () => never(), ready: never(), controller: null, getRegistrations: () => Promise.resolve([]), addEventListener() {} };
      },
      get geolocation() {
        if (insecure()) deprecated("GeolocationInsecureOrigin");
        return unverified("geolocation");
      },
      mediaDevices: {
        getUserMedia: () => {
          if (insecure()) deprecated("GetUserMediaInsecureOrigin");
          return never();
        },
        enumerateDevices: () => Promise.resolve([]),
      },
      permissions: { query: () => Promise.resolve({ state: "prompt", addEventListener() {} }) },
      storage: { estimate: () => Promise.resolve({ quota: 0, usage: 0 }), persist: () => Promise.resolve(false) },
    },
    screen: {
      get width() {
        return N.viewport()[0];
      },
      get height() {
        return N.viewport()[1];
      },
      get availWidth() {
        return N.viewport()[0];
      },
      get availHeight() {
        return N.viewport()[1];
      },
      colorDepth: 24,
      pixelDepth: 24,
      orientation: { type: "portrait-primary", angle: 0, addEventListener() {} },
    },
    visualViewport: Object.assign(new EventTarget(), {
      get width() {
        return N.viewport()[0];
      },
      get height() {
        return N.viewport()[1];
      },
      scale: 1,
      offsetTop: 0,
      offsetLeft: 0,
      get pageTop() {
        return N.scroll()[1];
      },
      get pageLeft() {
        return N.scroll()[0];
      },
    }),
    devicePixelRatio: 1,
    isSecureContext: true,
    origin: location.origin,
    name: "",
    closed: false,
    localStorage: new Storage(),
    sessionStorage: new Storage(),
    performance: {
      now: () => lfm.time,
      timeOrigin: EPOCH,
      mark: () => ({}),
      measure: () => ({}),
      getEntriesByType: () => [],
      getEntriesByName: () => [],
      getEntries: () => [],
      clearMarks() {},
      clearMeasures() {},
      timing: { navigationStart: EPOCH },
      navigation: { type: 0 },
    },
    PerformanceObserver: class {
      observe() {}
      disconnect() {}
      static get supportedEntryTypes() {
        return [];
      }
    },
    console: G.console,
    setTimeout: (fn, d, ...a) => timer(fn, d, a, false),
    setInterval: (fn, d, ...a) => timer(fn, d, a, true),
    clearTimeout: clearTimer,
    clearInterval: clearTimer,
    setImmediate: (fn, ...a) => timer(fn, 0, a, false),
    queueMicrotask: (f) =>
      Promise.resolve().then(() => {
        try {
          f();
        } catch (e) {
          lfm.fail(e);
        }
      }),
    requestAnimationFrame: (fn) => {
      const id = ++lfm.rafSeq;
      lfm.rafs.push({ id, fn, script: lfm.current });
      return id;
    },
    cancelAnimationFrame: (id) => {
      lfm.rafs = lfm.rafs.filter((r) => r.id !== id);
    },
    webkitRequestAnimationFrame: (fn) => {
      deprecated("PrefixedRequestAnimationFrame");
      return window.requestAnimationFrame(fn);
    },
    webkitCancelAnimationFrame: (id) => {
      deprecated("PrefixedCancelAnimationFrame");
      window.cancelAnimationFrame(id);
    },
    requestIdleCallback: (fn, o) => timer(() => fn({ didTimeout: false, timeRemaining: () => 50 }), Math.min(50, (o && o.timeout) || 50), [], false),
    cancelIdleCallback: clearTimer,
    getComputedStyle: (el, pseudo) => {
      if (pseudo) unshown("getComputedStyle of a pseudo-element");
      const id = idOf(el);
      const get = (p) => N.computed(id, p.startsWith("--") ? p : kebab(p));
      return new Proxy(
        { getPropertyValue: (p) => get(String(p)), getPropertyPriority: () => "" },
        { get: (t, p) => (p in t ? t[p] : typeof p === "string" ? (p === "length" ? 0 : get(p)) : undefined) }
      );
    },
    matchMedia,
    scrollTo: (a, b) => {
      const o = typeof a === "object" && a ? a : { left: a, top: b };
      if (o.behavior === "smooth") smooth(null);
      const [x, y] = N.scroll();
      scrollWindow(o.left ?? x, o.top ?? y);
    },
    scroll: (a, b) => window.scrollTo(a, b),
    scrollBy: (a, b) => {
      const o = typeof a === "object" && a ? a : { left: a, top: b };
      const [x, y] = N.scroll();
      window.scrollTo({ left: x + (o.left || 0), top: y + (o.top || 0), behavior: o.behavior });
    },
    getSelection: () => ({ toString: () => "", rangeCount: 0, removeAllRanges() {}, addRange() {}, getRangeAt: () => null, collapse() {} }),
    alert: () => unshown("window.alert"),
    confirm: () => (unshown("window.confirm"), false),
    prompt: () => (unshown("window.prompt"), null),
    print: () => unshown("window.print"),
    open: () => (unshown("window.open"), null),
    close: () => {},
    focus: () => {},
    blur: () => {},
    postMessage: (data) => setTimeout(() => dispatch(window, Object.assign(new Event("message"), { data, origin: location.origin, source: window })), 0),
    reportError: (e) => lfm.fail(e),
    structuredClone: clone,
    fetch,
    XMLHttpRequest,
    Headers,
    Request: class {
      constructor(url, init = {}) {
        this.url = String(url);
        this.method = init.method || "GET";
        this.headers = new Headers(init.headers);
      }
    },
    Response,
    URL,
    URLSearchParams,
    Blob,
    File: class extends Blob {},
    FormData: class {
      constructor(f) {
        this.__p = [];
        if (f) for (const e of f.elements) if (e.name && !e.disabled && (!/^(checkbox|radio)$/i.test(e.type) || e.checked)) this.__p.push([e.name, e.value]);
      }
      get(k) {
        return this.__p.find((p) => p[0] === k)?.[1] ?? null;
      }
      getAll(k) {
        return this.__p.filter((p) => p[0] === k).map((p) => p[1]);
      }
      has(k) {
        return this.__p.some((p) => p[0] === k);
      }
      append(k, v) {
        this.__p.push([k, String(v)]);
      }
      set(k, v) {
        this.__p = this.__p.filter((p) => p[0] !== k);
        this.__p.push([k, String(v)]);
      }
      delete(k) {
        this.__p = this.__p.filter((p) => p[0] !== k);
      }
      entries() {
        return this.__p[Symbol.iterator]();
      }
      [Symbol.iterator]() {
        return this.entries();
      }
    },
    AbortController,
    AbortSignal,
    TextEncoder,
    TextDecoder,
    atob,
    btoa,
    crypto,
    Intl,
    CSS: {
      supports: () => true,
      escape: (s) => String(s).replace(/^(\d)/, "\\3$1 ").replace(/[^\w- -￿]/g, (c) => "\\" + c),
      px: (n) => n + "px",
      registerProperty() {},
    },
    Node,
    Element,
    HTMLElement,
    SVGElement,
    SVGSVGElement,
    SVGGraphicsElement,
    SVGPathElement,
    CharacterData,
    Text,
    Comment,
    Document,
    HTMLDocument: Document,
    DocumentFragment,
    DOMException,
    DOMRect,
    DOMRectReadOnly: DOMRect,
    DOMTokenList,
    EventTarget,
    Event,
    UIEvent,
    MouseEvent,
    PointerEvent,
    KeyboardEvent,
    FocusEvent,
    InputEvent,
    CustomEvent,
    ErrorEvent,
    TouchEvent,
    WheelEvent,
    SubmitEvent,
    AnimationEvent,
    TransitionEvent,
    PopStateEvent,
    HashChangeEvent,
    PageTransitionEvent,
    StorageEvent,
    ProgressEvent,
    MediaQueryListEvent,
    IntersectionObserver,
    IntersectionObserverEntry: class {},
    ResizeObserver,
    MutationObserver,
    Storage,
    Image: class {
      constructor(w, h) {
        const img = document.createElement("img");
        if (w !== undefined) img.width = w;
        if (h !== undefined) img.height = h;
        return img;
      }
    },
    Audio: class {
      constructor(src) {
        const a = document.createElement("audio");
        if (src) a.src = src;
        return a;
      }
    },
    Option: class {
      constructor(text = "", value) {
        const o = document.createElement("option");
        o.textContent = text;
        if (value !== undefined) o.value = value;
        return o;
      }
    },
    customElements: {
      define: (name) => unverified("custom elements (" + name + ")"),
      get: () => undefined,
      whenDefined: () => never(),
      upgrade() {},
    },
    FontFace: class {
      constructor(family) {
        this.family = family;
        this.status = "unloaded";
      }
      load() {
        unshown("fonts loaded by script (FontFace)");
        this.status = "loaded";
        return Promise.resolve(this);
      }
    },
    Worker: class {
      constructor() {
        unverified("web workers");
      }
    },
    SharedWorker: class {
      constructor() {
        unverified("shared workers");
      }
    },
    WebSocket: class {
      constructor() {
        unshown("WebSocket connections");
        return Object.assign(new EventTarget(), { readyState: 0, send() {}, close() {} });
      }
    },
    EventSource: class {
      constructor() {
        unshown("EventSource connections");
        return Object.assign(new EventTarget(), { readyState: 0, close() {} });
      }
    },
    BroadcastChannel: class extends EventTarget {
      postMessage() {}
      close() {}
    },
    MessageChannel: class {
      constructor() {
        this.port1 = Object.assign(new EventTarget(), { postMessage() {}, start() {}, close() {} });
        this.port2 = Object.assign(new EventTarget(), { postMessage() {}, start() {}, close() {} });
      }
    },
    get indexedDB() {
      return unverified("IndexedDB");
    },
    get caches() {
      return unverified("the Cache API");
    },
    get speechSynthesis() {
      return unverified("speech synthesis");
    },
    get AudioContext() {
      return unverified("Web Audio");
    },
    get webkitAudioContext() {
      return undefined;
    },
    get Notification() {
      if (insecure()) deprecated("NotificationInsecureOrigin");
      return unverified("notifications");
    },
    XSLTProcessor: class {
      constructor() {
        deprecated("XSLT");
        unverified("XSLTProcessor");
      }
    },
    get onunload() {
      return lfm.onunload ?? null;
    },
    set onunload(f) {
      if (typeof f === "function") deprecated("UnloadHandler");
      lfm.onunload = f;
    },
    get OffscreenCanvas() {
      return unverified("OffscreenCanvas");
    },
    get WebAssembly() {
      return unverified("WebAssembly");
    },
  }));
  for (const k of ["innerWidth", "outerWidth"]) Object.defineProperty(G, k, { get: () => N.viewport()[0] });
  for (const k of ["innerHeight", "outerHeight"]) Object.defineProperty(G, k, { get: () => N.viewport()[1] });
  for (const k of ["scrollX", "pageXOffset"]) Object.defineProperty(G, k, { get: () => N.scroll()[0] });
  for (const k of ["scrollY", "pageYOffset"]) Object.defineProperty(G, k, { get: () => N.scroll()[1] });

  // console.error is what visitors' consoles show as an error; the rest is quiet.
  const show = (v) => (typeof v === "string" ? v : v instanceof Error ? describe(v) : (() => {
    try {
      return JSON.stringify(v) ?? String(v);
    } catch (_) {
      return String(v);
    }
  })());
  G.console = {
    error: (...a) => {
      const o = origin(new Error().stack);
      N.report("console", place(o) + "console.error: " + a.map(show).join(" "), o ? lfm.scripts.get(o.file) : lfm.current);
    },
    log() {},
    info() {},
    warn() {},
    debug() {},
    trace() {},
    dir() {},
    table() {},
    group() {},
    groupCollapsed() {},
    groupEnd() {},
    time() {},
    timeEnd() {},
    timeLog() {},
    count() {},
    countReset() {},
    assert: (c, ...a) => {
      if (!c) G.console.error("Assertion failed:", ...a);
    },
    clear() {},
  };
  window.console = G.console;
  document.activeElement = document.body;
})();
