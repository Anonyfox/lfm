// lfm's side of Lantern (design 6.5, tier 3): from what lfm knows of a page's first load (every
// request with its real size, priority and what discovers it; the main thread's work, scripts
// measured in QuickJS), an observed load as a fast unthrottled browser would record it, turned into
// Lantern's network requests and trace events; then Lighthouse's mobile simulation of FCP, LCP,
// Speed Index and TBT on that graph. `globalThis.Lantern` is the bundled library (lantern.js).
(() => {
  "use strict";
  // The URL parts Lantern reads (QuickJS has no URL): absolute http(s) and data URLs, resolved
  // against a base.
  if (typeof globalThis.URL === "undefined") {
    const re = /^([a-zA-Z][a-zA-Z0-9+.-]*:)(?:\/\/([^\/?#]*))?([^?#]*)(\?[^#]*)?(#.*)?$/;
    globalThis.URL = class URL {
      constructor(input, base) {
        let s = String(input);
        if (!/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(s)) {
          if (base === undefined) throw new TypeError("Invalid URL: " + s);
          const b = new URL(base);
          s = s.startsWith("//") ? b.protocol + s : s.startsWith("/") ? b.origin + s : s.startsWith("?") ? b.origin + b.pathname + s : s.startsWith("#") ? b.origin + b.pathname + b.search + s : b.origin + b.pathname.replace(/[^/]*$/, "") + s;
        }
        const m = re.exec(s);
        if (!m) throw new TypeError("Invalid URL: " + s);
        this.protocol = m[1].toLowerCase();
        this.host = (m[2] || "").toLowerCase();
        this.hostname = this.host.replace(/:\d+$/, "");
        this.port = (/:(\d+)$/.exec(this.host) || [])[1] || "";
        this.pathname = m[3] || (m[2] !== undefined ? "/" : "");
        this.search = m[4] && m[4] !== "?" ? m[4] : "";
        this.hash = m[5] && m[5] !== "#" ? m[5] : "";
      }
      get origin() {
        return this.protocol === "http:" || this.protocol === "https:" ? this.protocol + "//" + this.host : "null";
      }
      get href() {
        return this.protocol + (this.host || this.protocol === "http:" || this.protocol === "https:" ? "//" + this.host : "") + this.pathname + this.search + this.hash;
      }
      toString() {
        return this.href;
      }
    };
  }
  const L = globalThis.Lantern;

  // The observed load: a fast connection to a static host, a desktop-class CPU (Lighthouse's
  // simulation multiplies CPU work by its own slowdown).
  const OBSERVED = { rttMs: 4, bytesPerMs: 12500, setupRtts: 3 };
  // Lighthouse's mobile defaults (simulated slow 4G, 4x CPU slowdown).
  const MOBILE = { rttMs: 150, throughputKbps: 1638.4, requestLatencyMs: 562.5, downloadThroughputKbps: 1474.56, uploadThroughputKbps: 675, cpuSlowdownMultiplier: 4 };
  // A static host answers at once; its own latency is outside the build.
  const SERVER_MS = 0;
  const ORIGIN_US = 1e9; // trace time of navigation start, in microseconds

  globalThis.lfmLantern = (input) => {
    const m = JSON.parse(input);
    const origin = new URL(m.url).origin;
    // ── The observed load, in milliseconds after navigation start ──
    const requests = [];
    const tasks = [];
    let cpuFree = 0;
    // A task on the main thread: it starts when it is ready and the thread is free.
    const task = (ready, dur, events) => {
      if (!Number.isFinite(ready) || !Number.isFinite(dur)) throw new Error("a main-thread task without a time: " + events[0].name);
      const start = Math.max(ready, cpuFree);
      cpuFree = start + Math.max(dur, 0.01);
      tasks.push({ start, dur: Math.max(dur, 0.01), events });
      return cpuFree;
    };
    let connected = false;
    const fetch = (r, discovered) => {
      const sameOrigin = r.url.startsWith(origin);
      const setup = (sameOrigin && connected) || r.dataUrl ? 0 : OBSERVED.setupRtts * OBSERVED.rttMs;
      if (sameOrigin) connected = true;
      const start = discovered;
      const headers = r.dataUrl ? start : start + setup + OBSERVED.rttMs;
      const end = r.dataUrl ? start : headers + r.transfer / OBSERVED.bytesPerMs;
      requests.push({ r, start, headers, end });
      return end;
    };
    const doc = { id: "doc", url: m.url, type: "Document", transfer: m.doc.transfer, bytes: m.doc.bytes, priority: "VeryHigh", initiator: "other" };
    const docEnd = fetch(doc, 0);
    const byId = new Map(m.resources.map((r) => [r.id, r]));
    const ends = new Map();
    // The preload scanner finds what the markup names as soon as the document arrives.
    for (const r of m.resources) if (r.initiator === "parser" || r.initiator === "preload") ends.set(r.id, fetch(r, docEnd + 0.1));
    // Parsing runs the inline classic scripts where they stand.
    const inline = m.inlineScripts || [];
    const parseMs = m.parseMs + inline.filter((s) => !s.module).reduce((a, s) => a + s.evalMs, 0);
    const parsed = task(docEnd, parseMs, [{ name: "ParseHTML", data: { frame: "main" } }, ...inline.filter((s) => !s.module).map(() => ({ name: "EvaluateScript", data: { url: m.url, frame: "main" } }))]);
    // Stylesheets are parsed as they arrive; blocking scripts run in document order once the
    // stylesheets before them are parsed.
    let stylesReady = parsed;
    for (const r of m.resources)
      if (r.type === "Stylesheet" && ends.has(r.id)) {
        const done = task(ends.get(r.id), r.parseMs, [{ name: "ParseAuthorStyleSheet", data: { styleSheetUrl: r.url, frame: "main" } }]);
        if (r.blocking) stylesReady = Math.max(stylesReady, done);
      }
    let blockingScripts = stylesReady;
    const evaluated = new Map();
    const evaluate = (r, ready) => {
      const done = task(ready, r.evalMs, [{ name: "EvaluateScript", data: { url: r.url, frame: "main" } }, ...(r.sends || []).map((id) => ({ name: "ResourceSendRequest", data: { requestId: id, frame: "main" } }))]);
      evaluated.set(r.id, done);
      for (const id of r.sends || []) if (byId.has(id) && !ends.has(id)) ends.set(id, fetch(byId.get(id), done));
      return done;
    };
    for (const r of m.resources)
      if (r.type === "Script" && r.blocking && ends.has(r.id)) blockingScripts = evaluate(r, Math.max(ends.get(r.id), blockingScripts));
    // The first style and layout, which find fonts and background images, then the first paint.
    const laidOut = task(Math.max(parsed, stylesReady, blockingScripts), m.layoutMs, [{ name: "Layout", data: { frame: "main" } }]);
    for (const r of m.resources) if (r.initiator === "layout" && !ends.has(r.id)) ends.set(r.id, fetch(r, laidOut));
    const painted = task(laidOut, m.paintMs, [{ name: "Paint", data: { frame: "main" } }]);
    const fcp = painted;
    // Deferred and module scripts after parsing, in order; async ones as they arrive.
    let deferred = parsed;
    for (const r of m.resources)
      if (r.type === "Script" && !r.blocking && !r.async && ends.has(r.id)) deferred = evaluate(r, Math.max(ends.get(r.id), deferred));
    // Inline modules run after parsing too, with the deferred scripts.
    for (const s of inline.filter((s) => s.module)) deferred = task(Math.max(parsed, deferred), s.evalMs, [{ name: "EvaluateScript", data: { url: m.url, frame: "main" } }]);
    for (const r of m.resources) if (r.type === "Script" && r.async && ends.has(r.id)) evaluate(r, ends.get(r.id));
    // Later work in the order it becomes ready: each arrival that shows (an image, a font) is
    // painted; timers and frames the scripts left run after load, as the first load ran them.
    const loaded = Math.max(deferred, ...[...ends.values()]);
    const late = [];
    for (const r of m.resources)
      if ((r.type === "Image" || r.type === "Font") && ends.has(r.id)) late.push({ ready: ends.get(r.id), dur: m.repaintMs, events: [{ name: "Paint", data: { frame: "main" } }], paints: r.id });
    for (const t of m.scriptTasks) late.push({ ready: loaded + t.at, dur: t.dur, events: [{ name: "FunctionCall", data: { url: t.url, frame: "main" } }] });
    late.sort((a, b) => a.ready - b.ready);
    const paintsAt = new Map();
    for (const l of late) {
      const end = task(l.ready, l.dur, l.events);
      if (l.paints !== undefined) paintsAt.set(l.paints, end);
    }
    // The largest paint: its image's paint, or the first paint after the fonts its text needs.
    const lcp = Math.max(fcp, ...(m.lcp.needs || []).map((id) => paintsAt.get(id) || 0));
    // Speed Index as it was observed: the first screen's area, each part visible once what it
    // needs has arrived and been painted (and never before the first paint).
    const parts = m.firstScreen.length ? m.firstScreen : [{ area: 1, needs: [] }];
    const total = parts.reduce((a, p) => a + p.area, 0) || 1;
    const shown = parts.map((p) => ({ at: Math.max(fcp, ...p.needs.map((id) => paintsAt.get(id) || fcp)), area: p.area / total })).sort((a, b) => a.at - b.at);
    let observedSi = 0, done = 0, last = 0;
    for (const s of shown) {
      observedSi += (1 - done) * (s.at - last);
      done += s.area;
      last = s.at;
    }
    // ── Lantern's inputs ──
    const us = (ms) => Math.round(ORIGIN_US + ms * 1000);
    const lanternRequests = requests.map(({ r, start, headers, end }, k) => {
      const parsedUrl = new URL(r.url, m.url);
      return {
        requestId: r.id === "doc" ? "doc" : String(r.id),
        connectionId: r.url.startsWith(origin) ? 1 : 2 + k,
        connectionReused: r.url.startsWith(origin) && k > 0,
        url: r.url,
        protocol: r.dataUrl ? "data" : "h2",
        parsedURL: { scheme: parsedUrl.protocol.replace(":", ""), host: parsedUrl.hostname, securityOrigin: parsedUrl.origin },
        documentURL: m.url,
        rendererStartTime: start,
        networkRequestTime: start,
        responseHeadersEndTime: headers,
        networkEndTime: end,
        transferSize: r.transfer,
        resourceSize: r.bytes,
        fromDiskCache: false,
        fromMemoryCache: false,
        isLinkPreload: r.initiator === "preload",
        finished: true,
        failed: false,
        statusCode: 200,
        initiator: r.initiator === "script" ? { type: "script", url: r.by } : r.initiator === "layout" && r.by ? { type: "parser", url: r.by } : r.initiator === "preload" ? { type: "preload", url: m.url } : r.id === "doc" ? { type: "other" } : { type: "parser", url: m.url },
        timing: r.dataUrl ? undefined : { requestTime: start / 1000, proxyStart: -1, proxyEnd: -1, dnsStart: -1, dnsEnd: -1, connectStart: -1, connectEnd: -1, sslStart: -1, sslEnd: -1, workerStart: -1, workerReady: -1, workerFetchStart: -1, workerRespondWithSettled: -1, sendStart: 0, sendEnd: 0, pushStart: 0, pushEnd: 0, receiveHeadersStart: headers - start, receiveHeadersEnd: headers - start },
        resourceType: r.type,
        mimeType: r.mime || "",
        priority: r.priority,
        renderBlocking: r.id === "doc" ? undefined : r.blocking ? "blocking" : "non_blocking",
        frameId: "main",
        fromWorker: false,
        serverResponseTime: SERVER_MS,
      };
    });
    // Initiator requests, so script-started requests hang off their script.
    const reqByUrl = new Map(lanternRequests.map((q) => [q.url, q]));
    for (const q of lanternRequests) if (q.initiator.url && q.initiator.url !== q.url) q.initiatorRequest = reqByUrl.get(q.initiator.url);
    const events = [];
    for (const t of tasks) {
      events.push({ name: "RunTask", ph: "X", pid: 1, tid: 1, ts: us(t.start), dur: Math.round(t.dur * 1000), args: {} });
      t.events.forEach((e, k) => events.push({ name: e.name, ph: "X", pid: 1, tid: 1, ts: us(t.start) + k, dur: 0, args: { data: e.data } }));
    }
    events.sort((a, b) => a.ts - b.ts || (a.name === "RunTask" ? -1 : 1));
    const graph = L.Graph.PageDependencyGraph.createGraph(events, lanternRequests, { requestedUrl: m.url, mainDocumentUrl: m.url });
    const simulator = L.Simulation.Simulator.createSimulator({
      throttlingMethod: "simulate",
      throttling: MOBILE,
      networkAnalysis: { rtt: OBSERVED.rttMs, additionalRttByOrigin: new Map(), serverResponseTimeByOrigin: new Map(), throughput: OBSERVED.bytesPerMs * 8000 },
      precomputedLanternData: {
        additionalRttByOrigin: Object.fromEntries([...new Set(lanternRequests.map((q) => q.parsedURL.securityOrigin))].map((o) => [o, 0])),
        serverResponseTimeByOrigin: Object.fromEntries([...new Set(lanternRequests.map((q) => q.parsedURL.securityOrigin))].map((o) => [o, SERVER_MS])),
      },
    });
    // Speed Index, TTI and TBT simulate the same full graph; a simulation depends only on its graph
    // (the simulator resets its state each run), so each graph is simulated once.
    const simulated = new Map();
    const simulate = simulator.simulate.bind(simulator);
    simulator.simulate = (g, o) => simulated.get(g) ?? simulated.set(g, simulate(g, o)).get(g);
    const lcpRequest = m.lcp.image !== undefined && m.lcp.image !== null ? String(m.lcp.image) : undefined;
    const processedNavigation = {
      timestamps: { firstContentfulPaint: us(fcp), largestContentfulPaint: us(lcp) },
      largestContentfulPaintEvt: { args: { frame: "main", data: { type: lcpRequest ? "image" : "text" } } },
      lcpRequestId: lcpRequest,
    };
    const data = { simulator, graph, processedNavigation };
    const fcpResult = L.Metrics.FirstContentfulPaint.compute(data);
    const lcpResult = L.Metrics.LargestContentfulPaint.compute(data, { fcpResult });
    const siResult = L.Metrics.SpeedIndex.compute(data, { fcpResult, observedSpeedIndex: observedSi });
    const ttiResult = L.Metrics.Interactive.compute(data, { lcpResult });
    const tbtResult = L.Metrics.TotalBlockingTime.compute(data, { fcpResult, interactiveResult: ttiResult });
    // Lantern keeps each simulation's node timings for DevTools; here they would keep this page's
    // graph alive until the next page.
    L.Simulation.Simulator.allNodeTimings.clear();
    return JSON.stringify({ fcp: fcpResult.timing, lcp: lcpResult.timing, si: siResult.timing, tbt: tbtResult.timing, tti: ttiResult.timing, observed: { fcp, lcp, si: observedSi } });
  };
})();
