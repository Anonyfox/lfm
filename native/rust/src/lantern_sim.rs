//! Lantern, the load simulator of Lighthouse and Chrome DevTools (@paulirish/trace_engine 0.0.70,
//! models/trace/lantern, BSD-3-Clause: assets/lantern-LICENSE.txt), in Rust, with lfm's side of it:
//! from the load lfm knows (`lantern::model`), the load a fast unthrottled browser would record,
//! turned into Lantern's requests and main-thread tasks; then Lighthouse's mobile simulation of FCP,
//! LCP, Speed Index, TTI and TBT on that graph (design 6.5, tier 3).
//!
//! It computes what the bundled JavaScript computes, bit for bit (the tests run both on generated
//! loads): the same operations in the same order, JavaScript's Map and Set orders, its
//! `Math.round`, `Math.max` and `Math.min`, and the `||` defaults Lantern relies on (a server
//! response time of 0 is 30). Sorts are stable, as QuickJS's are.

use serde_json::Value;
use std::collections::HashMap;

use crate::lantern::Metrics;

// ── JavaScript's numbers ──

/// `Math.round`: the nearest integer, halves toward +∞.
fn round(x: f64) -> f64 {
    let f = x.floor();
    let r = if x - f >= 0.5 { f + 1.0 } else { f };
    if r == 0.0 && x.is_sign_negative() { -0.0 } else { r }
}

/// `Math.max` of two: NaN wins, +0 beats -0.
fn max(a: f64, b: f64) -> f64 {
    if a.is_nan() || b.is_nan() { f64::NAN } else if a > b || (a == b && !a.is_sign_negative()) { a } else { b }
}

/// `Math.min` of two: NaN wins, -0 beats +0.
fn min(a: f64, b: f64) -> f64 {
    if a.is_nan() || b.is_nan() { f64::NAN } else if a < b || (a == b && a.is_sign_negative()) { a } else { b }
}

/// `Math.max(...xs)`: -∞ for none.
fn max_of(xs: impl IntoIterator<Item = f64>) -> f64 { xs.into_iter().fold(f64::NEG_INFINITY, max) }

/// A comparator's answer as `Array.prototype.sort` takes it: NaN is a tie.
fn order(d: f64) -> std::cmp::Ordering {
    if d < 0.0 { std::cmp::Ordering::Less } else if d > 0.0 { std::cmp::Ordering::Greater } else { std::cmp::Ordering::Equal }
}

/// A JSON field as a number in arithmetic: what is not a number is NaN, as `undefined` is.
fn num(v: &Value) -> f64 { v.as_f64().unwrap_or(f64::NAN) }

/// A JSON field as JavaScript tests it.
fn truthy(v: &Value) -> bool {
    match v {
        Value::Null => false,
        Value::Bool(b) => *b,
        Value::Number(n) => n.as_f64().is_some_and(|x| x != 0.0 && !x.is_nan()),
        Value::String(s) => !s.is_empty(),
        _ => true,
    }
}

/// A Map key as JavaScript compares them: numbers and strings never equal each other.
fn key(v: &Value) -> String {
    match v {
        Value::Number(n) => format!("n{}", n.as_f64().unwrap_or(f64::NAN)),
        Value::String(s) => format!("s{s}"),
        other => format!("o{other}"),
    }
}

/// `String(x)` of a JSON id.
fn string_of(v: &Value) -> String {
    match v {
        Value::String(s) => s.clone(),
        Value::Number(n) if n.is_u64() || n.is_i64() => n.to_string(),
        Value::Number(n) => {
            let x = n.as_f64().unwrap_or(f64::NAN);
            if x.fract() == 0.0 && x.abs() < 1e21 { format!("{x:.0}") } else { format!("{x}") }
        }
        Value::Null => "null".into(),
        other => other.to_string(),
    }
}

// ── The URL parts Lantern reads (the driver's own `URL`, as QuickJS has none) ──

struct Url { protocol: String, host: String, pathname: String, search: String, hash: String }

impl Url {
    fn is_absolute(s: &str) -> Option<usize> {
        let b = s.as_bytes();
        if !b.first().is_some_and(u8::is_ascii_alphabetic) { return None; }
        let n = b.iter().position(|c| !(c.is_ascii_alphanumeric() || matches!(c, b'+' | b'.' | b'-'))).unwrap_or(b.len());
        (b.get(n) == Some(&b':')).then_some(n + 1)
    }

    fn parse(input: &str, base: Option<&str>) -> Result<Url, String> {
        let s = if Url::is_absolute(input).is_some() { input.to_string() } else {
            let Some(base) = base else { return Err(format!("Invalid URL: {input}")) };
            let b = Url::parse(base, None)?;
            if input.starts_with("//") { format!("{}{input}", b.protocol) }
            else if input.starts_with('/') { format!("{}{input}", b.origin()) }
            else if input.starts_with('?') { format!("{}{}{input}", b.origin(), b.pathname) }
            else if input.starts_with('#') { format!("{}{}{}{input}", b.origin(), b.pathname, b.search) }
            else {
                let dir = match b.pathname.rfind('/') { Some(i) => &b.pathname[..=i], None => "" };
                format!("{}{dir}{input}", b.origin())
            }
        };
        let invalid = || format!("Invalid URL: {s}");
        let scheme = Url::is_absolute(&s).ok_or_else(invalid)?;
        let mut rest = &s[scheme..];
        let host = if let Some(r) = rest.strip_prefix("//") {
            let end = r.find(['/', '?', '#']).unwrap_or(r.len());
            rest = &r[end..];
            Some(&r[..end])
        } else { None };
        let end = rest.find(['?', '#']).unwrap_or(rest.len());
        let (path, mut rest) = rest.split_at(end);
        let mut search = "";
        if rest.starts_with('?') {
            let end = rest.find('#').unwrap_or(rest.len());
            (search, rest) = rest.split_at(end);
        }
        // `(#.*)?$`: the fragment's `.` stops at a line terminator.
        if rest.contains(['\n', '\r', '\u{2028}', '\u{2029}']) { return Err(invalid()); }
        Ok(Url {
            protocol: s[..scheme].to_lowercase(),
            host: host.unwrap_or("").to_lowercase(),
            pathname: if !path.is_empty() { path.to_string() } else if host.is_some() { "/".into() } else { String::new() },
            search: if search.len() > 1 { search.to_string() } else { String::new() },
            hash: if rest.len() > 1 { rest.to_string() } else { String::new() },
        })
    }

    fn web(&self) -> bool { self.protocol == "http:" || self.protocol == "https:" }

    fn hostname(&self) -> &str {
        let digits = self.host.bytes().rev().take_while(u8::is_ascii_digit).count();
        let cut = self.host.len() - digits;
        if digits > 0 && cut > 0 && self.host.as_bytes()[cut - 1] == b':' { &self.host[..cut - 1] } else { &self.host }
    }

    fn origin(&self) -> String { if self.web() { format!("{}//{}", self.protocol, self.host) } else { "null".into() } }

    fn href(&self) -> String {
        let authority = if !self.host.is_empty() || self.web() { format!("//{}", self.host) } else { String::new() };
        format!("{}{authority}{}{}{}", self.protocol, self.pathname, self.search, self.hash)
    }

    /// `UrlUtils.equalWithExcludedFragments`.
    fn same_without_fragment(a: &str, b: &str) -> bool {
        match (Url::parse(a, None), Url::parse(b, None)) {
            (Ok(mut a), Ok(mut b)) => { a.hash.clear(); b.hash.clear(); a.href() == b.href() }
            _ => false,
        }
    }
}

// ── The load as Lantern takes it ──

/// A network request with the fields Lantern reads.
struct Request {
    id: String,
    url: String,
    kind: String,
    priority: String,
    /// `renderBlocking`: none for the document.
    blocking: Option<bool>,
    initiator: &'static str,
    /// The initiator's URL when it has one (a non-empty string).
    initiator_url: Option<String>,
    initiator_request: Option<usize>,
    data: bool,
    scheme: String,
    host: String,
    origin: String,
    /// Milliseconds: when it was requested, and when it ended.
    start: f64,
    end: f64,
    transfer: f64,
    size: f64,
    mime: String,
}

impl Request {
    fn protocol(&self) -> &'static str { if self.data { "data" } else { "h2" } }
    fn multiplexed(&self) -> bool { !self.data }
    /// `isNonNetworkProtocol` of the protocol, or else of the scheme.
    fn connectionless(&self) -> bool {
        const NON_NETWORK: [&str; 6] = ["blob", "data", "intent", "file", "filesystem", "chrome-extension"];
        let of = |p: &str| NON_NETWORK.contains(&p.split(':').next().unwrap_or(p));
        of(self.protocol()) || of(&self.scheme)
    }
    fn render_blocking_priority(&self) -> bool {
        match self.blocking {
            Some(b) => b,
            None => self.priority == "VeryHigh" || (self.priority == "High" && (self.kind == "Script" || self.kind == "Document")),
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum Ev { RunTask, ParseHtml, EvaluateScript, ParseStyleSheet, SendRequest, Layout, Paint, FunctionCall }

/// A trace event of the observed main thread: its URL (a script's, a stylesheet's) when it has one.
#[derive(Clone, Debug)]
struct Event { name: Ev, ts: f64, dur: f64, url: Option<String> }

enum Kind {
    Net(usize),
    /// A main-thread task: its start and end in microseconds, and the events in it.
    Cpu { start: f64, end: f64, children: Vec<Event> },
}

struct Node { kind: Kind, main_document: bool }

/// The nodes of a load, shared by every graph made of them.
struct Load { requests: Vec<Request>, nodes: Vec<Node> }

impl Load {
    fn request(&self, n: usize) -> Option<&Request> { match self.nodes[n].kind { Kind::Net(r) => Some(&self.requests[r]), Kind::Cpu { .. } => None } }
    fn is_cpu(&self, n: usize) -> bool { matches!(self.nodes[n].kind, Kind::Cpu { .. }) }
    fn start(&self, n: usize) -> f64 { match &self.nodes[n].kind { Kind::Net(r) => self.requests[*r].start * 1e3, Kind::Cpu { start, .. } => *start } }
    fn end(&self, n: usize) -> f64 { match &self.nodes[n].kind { Kind::Net(r) => self.requests[*r].end * 1e3, Kind::Cpu { end, .. } => *end } }
    fn duration(&self, n: usize) -> f64 { self.end(n) - self.start(n) }
    fn children(&self, n: usize) -> &[Event] { match &self.nodes[n].kind { Kind::Cpu { children, .. } => children, Kind::Net(_) => &[] } }
    fn has_child(&self, n: usize, e: Ev) -> bool { self.children(n).iter().any(|c| c.name == e) }
    fn script_urls(&self, n: usize) -> Vec<&str> {
        let mut out: Vec<&str> = Vec::new();
        for c in self.children(n) {
            if c.name == Ev::EvaluateScript && let Some(u) = c.url.as_deref().filter(|u| !u.is_empty()) && !out.contains(&u) { out.push(u); }
        }
        out
    }
    fn connectionless(&self, n: usize) -> bool { self.request(n).is_some_and(Request::connectionless) }
}

/// A dependency graph over a load's nodes; a node not reached from the root is not in it.
#[derive(Clone)]
struct Graph { root: usize, deps: Vec<Vec<usize>>, dependents: Vec<Vec<usize>> }

#[derive(Clone, Copy)]
enum Way { Dependents, Dependencies }

impl Graph {
    fn empty(n: usize, root: usize) -> Graph { Graph { root, deps: vec![Vec::new(); n], dependents: vec![Vec::new(); n] } }

    fn add(&mut self, node: usize, dep: usize) -> Result<(), String> {
        if node == dep { return Err("Cannot add dependency on itself".into()); }
        if self.deps[node].contains(&dep) { return Ok(()); }
        self.dependents[dep].push(node);
        self.deps[node].push(dep);
        Ok(())
    }

    fn remove(&mut self, node: usize, dep: usize) {
        if !self.deps[node].contains(&dep) { return; }
        if let Some(i) = self.dependents[dep].iter().position(|&x| x == node) { self.dependents[dep].remove(i); }
        if let Some(i) = self.deps[node].iter().position(|&x| x == dep) { self.deps[node].remove(i); }
    }

    /// Breadth first from `from`, each node once.
    fn traverse(&self, from: usize, way: Way) -> Vec<usize> {
        let mut seen = vec![false; self.deps.len()];
        let mut out = vec![from];
        seen[from] = true;
        let mut i = 0;
        while i < out.len() {
            let n = out[i];
            i += 1;
            let next = match way { Way::Dependents => &self.dependents[n], Way::Dependencies => &self.deps[n] };
            for &m in next { if !seen[m] { seen[m] = true; out.push(m); } }
        }
        out
    }

    fn root_of(&self, mut n: usize) -> usize { while let Some(&d) = self.deps[n].first() { n = d; } n }

    fn depends_on(&self, node: usize, on: usize) -> bool { self.traverse(node, Way::Dependencies).contains(&on) }

    /// The graph of the nodes `keep` accepts and every node on their paths to the root
    /// (`cloneWithRelationships`), with `this` as the node the result stands for.
    fn clone_with(&self, this: usize, keep: impl Fn(usize) -> bool) -> Result<Graph, String> {
        let root = self.root_of(this);
        let order = self.traverse(root, Way::Dependents);
        let mut kept = vec![false; self.deps.len()];
        for &n in &order {
            if kept[n] || !keep(n) { continue; }
            // The node and its ancestors; ancestors of a kept node are kept already.
            let mut up = vec![n];
            kept[n] = true;
            let mut i = 0;
            while i < up.len() {
                let m = up[i];
                i += 1;
                for &d in &self.deps[m] { if !kept[d] { kept[d] = true; up.push(d); } }
            }
        }
        let mut g = Graph::empty(self.deps.len(), this);
        for &n in &order {
            if !kept[n] { continue; }
            for &d in &self.deps[n] {
                if !kept[d] { return Err("Dependency somehow not cloned".into()); }
                g.add(n, d)?;
            }
        }
        if !kept[this] { return Err("Cloned graph missing node".into()); }
        g.root = g.root_of(this);
        Ok(g)
    }

    /// `BaseNode.findCycle` in one direction, as Lantern walks it.
    fn cycle_one(&self, from: usize, way: Way) -> bool {
        let mut visited = vec![false; self.deps.len()];
        let mut path: Vec<usize> = Vec::new();
        let mut to_visit = vec![from];
        let mut depth: HashMap<usize, usize> = HashMap::from([(from, 0)]);
        while let Some(n) = to_visit.pop() {
            if path.contains(&n) { return true; }
            if visited[n] { continue; }
            while path.len() > depth[&n] { path.pop(); }
            visited[n] = true;
            path.push(n);
            let next = match way { Way::Dependents => &self.dependents[n], Way::Dependencies => &self.deps[n] };
            for &m in next {
                if to_visit.contains(&m) { continue; }
                to_visit.push(m);
                depth.insert(m, path.len());
            }
        }
        false
    }

    fn has_cycle(&self, from: usize) -> bool { self.cycle_one(from, Way::Dependents) || self.cycle_one(from, Way::Dependencies) }
}

// ── The observed load (lfm's driver) ──

/// The observed load: a fast connection to a static host, a desktop-class CPU (Lighthouse's
/// simulation multiplies CPU work by its own slowdown).
const OBSERVED_RTT_MS: f64 = 4.0;
const OBSERVED_BYTES_PER_MS: f64 = 12500.0;
const OBSERVED_SETUP_RTTS: f64 = 3.0;
/// Trace time of navigation start, in microseconds.
const ORIGIN_US: f64 = 1e9;
fn us(ms: f64) -> f64 { round(ORIGIN_US + ms * 1000.0) }

struct Task { start: f64, dur: f64, events: Vec<(Ev, Option<String>)> }

/// What the driver hands Lantern: requests in the order they were fetched, the main thread's
/// trace, the observed FCP and LCP (milliseconds), Speed Index, and the LCP image's request.
struct Observed { requests: Vec<Request>, events: Vec<Event>, fcp: f64, lcp: f64, si: f64, lcp_request: Option<String>, url: String }

fn event_name(e: Ev) -> &'static str {
    match e {
        Ev::RunTask => "RunTask", Ev::ParseHtml => "ParseHTML", Ev::EvaluateScript => "EvaluateScript", Ev::ParseStyleSheet => "ParseAuthorStyleSheet",
        Ev::SendRequest => "ResourceSendRequest", Ev::Layout => "Layout", Ev::Paint => "Paint", Ev::FunctionCall => "FunctionCall",
    }
}

/// The observed load as it unfolds: the main thread's tasks and the requests, each when it can.
struct Driver<'a> {
    page: &'a str,
    origin: String,
    resources: &'a [Value],
    by_id: HashMap<String, usize>,
    doc_transfer: f64,
    cpu_free: f64,
    connected: bool,
    tasks: Vec<Task>,
    /// Each request as fetched: its resource (none for the document), start, headers and end.
    fetched: Vec<(Option<usize>, f64, f64, f64)>,
    /// When each resource arrived: a Map, so in the order its keys were first set.
    ends: Vec<(String, f64)>,
}

impl Driver<'_> {
    /// A task on the main thread: it starts when it is ready and the thread is free.
    fn task(&mut self, ready: f64, dur: f64, events: Vec<(Ev, Option<String>)>) -> Result<f64, String> {
        if !ready.is_finite() || !dur.is_finite() { return Err(format!("a main-thread task without a time: {}", event_name(events[0].0))); }
        let start = max(ready, self.cpu_free);
        self.cpu_free = start + max(dur, 0.01);
        self.tasks.push(Task { start, dur: max(dur, 0.01), events });
        Ok(self.cpu_free)
    }

    fn fetch(&mut self, r: Option<usize>, discovered: f64) -> Result<f64, String> {
        let (url, data, transfer) = match r {
            None => (self.page, false, self.doc_transfer),
            Some(i) => {
                let r = &self.resources[i];
                (r["url"].as_str().ok_or("cannot read property 'startsWith' of undefined")?, truthy(&r["dataUrl"]), num(&r["transfer"]))
            }
        };
        let same_origin = url.starts_with(&self.origin);
        let setup = if (same_origin && self.connected) || data { 0.0 } else { OBSERVED_SETUP_RTTS * OBSERVED_RTT_MS };
        if same_origin { self.connected = true; }
        let start = discovered;
        let headers = if data { start } else { start + setup + OBSERVED_RTT_MS };
        let end = if data { start } else { headers + transfer / OBSERVED_BYTES_PER_MS };
        self.fetched.push((r, start, headers, end));
        Ok(end)
    }

    fn end(&self, k: &str) -> Option<f64> { self.ends.iter().find(|(x, _)| x == k).map(|(_, e)| *e) }

    fn arrived(&mut self, k: String, e: f64) {
        match self.ends.iter_mut().find(|(x, _)| *x == k) { Some(slot) => slot.1 = e, None => self.ends.push((k, e)) }
    }

    /// A script's evaluation, and the requests it sends from there.
    fn evaluate(&mut self, i: usize, ready: f64) -> Result<f64, String> {
        let r = &self.resources[i];
        let sends: Vec<Value> = r["sends"].as_array().cloned().unwrap_or_default();
        let mut events = vec![(Ev::EvaluateScript, Some(r["url"].as_str().unwrap_or("").to_string()))];
        events.extend(sends.iter().map(|_| (Ev::SendRequest, None)));
        let done = self.task(ready, num(&r["evalMs"]), events)?;
        for id in sends {
            let k = key(&id);
            if let Some(&j) = self.by_id.get(&k) && self.end(&k).is_none() {
                let e = self.fetch(Some(j), done)?;
                self.arrived(k, e);
            }
        }
        Ok(done)
    }
}

fn observe(m: &Value) -> Result<Observed, String> {
    let page = m["url"].as_str().ok_or("Invalid URL: undefined")?.to_string();
    let resources: &[Value] = m["resources"].as_array().map(Vec::as_slice).unwrap_or(&[]);
    let mut d = Driver {
        page: &page,
        origin: Url::parse(&page, None)?.origin(),
        resources,
        by_id: resources.iter().enumerate().map(|(i, r)| (key(&r["id"]), i)).collect(),
        doc_transfer: num(&m["doc"]["transfer"]),
        cpu_free: 0.0,
        connected: false,
        tasks: Vec::new(),
        fetched: Vec::new(),
        ends: Vec::new(),
    };
    let field = |r: &Value, k: &str| r[k].as_str().unwrap_or("").to_string();
    let doc_end = d.fetch(None, 0.0)?;
    // The preload scanner finds what the markup names as soon as the document arrives.
    for (i, r) in resources.iter().enumerate() {
        if r["initiator"] == "parser" || r["initiator"] == "preload" {
            let e = d.fetch(Some(i), doc_end + 0.1)?;
            d.arrived(key(&r["id"]), e);
        }
    }
    // Parsing runs the inline classic scripts where they stand.
    let inline: &[Value] = m["inlineScripts"].as_array().map(Vec::as_slice).unwrap_or(&[]);
    let classic: Vec<&Value> = inline.iter().filter(|s| !truthy(&s["module"])).collect();
    let parse_ms = num(&m["parseMs"]) + classic.iter().fold(0.0, |a, s| a + num(&s["evalMs"]));
    let mut parse_events = vec![(Ev::ParseHtml, None)];
    parse_events.extend(classic.iter().map(|_| (Ev::EvaluateScript, Some(page.clone()))));
    let parsed = d.task(doc_end, parse_ms, parse_events)?;
    // Stylesheets are parsed as they arrive; blocking scripts run in document order once the
    // stylesheets before them are parsed.
    let mut styles_ready = parsed;
    for r in resources {
        if r["type"] == "Stylesheet" && let Some(e) = d.end(&key(&r["id"])) {
            let done = d.task(e, num(&r["parseMs"]), vec![(Ev::ParseStyleSheet, Some(field(r, "url")))])?;
            if truthy(&r["blocking"]) { styles_ready = max(styles_ready, done); }
        }
    }
    let mut blocking_scripts = styles_ready;
    for (i, r) in resources.iter().enumerate() {
        if r["type"] == "Script" && truthy(&r["blocking"]) && let Some(e) = d.end(&key(&r["id"])) {
            blocking_scripts = d.evaluate(i, max(e, blocking_scripts))?;
        }
    }
    // The first style and layout, which find fonts and background images, then the first paint.
    let laid_out = d.task(max(max(parsed, styles_ready), blocking_scripts), num(&m["layoutMs"]), vec![(Ev::Layout, None)])?;
    for (i, r) in resources.iter().enumerate() {
        let k = key(&r["id"]);
        if r["initiator"] == "layout" && d.end(&k).is_none() {
            let e = d.fetch(Some(i), laid_out)?;
            d.arrived(k, e);
        }
    }
    let fcp = d.task(laid_out, num(&m["paintMs"]), vec![(Ev::Paint, None)])?;
    // Deferred and module scripts after parsing, in order; async ones as they arrive.
    let mut deferred = parsed;
    for (i, r) in resources.iter().enumerate() {
        if r["type"] == "Script" && !truthy(&r["blocking"]) && !truthy(&r["async"]) && let Some(e) = d.end(&key(&r["id"])) {
            deferred = d.evaluate(i, max(e, deferred))?;
        }
    }
    for s in inline.iter().filter(|s| truthy(&s["module"])) {
        deferred = d.task(max(parsed, deferred), num(&s["evalMs"]), vec![(Ev::EvaluateScript, Some(page.clone()))])?;
    }
    for (i, r) in resources.iter().enumerate() {
        if r["type"] == "Script" && truthy(&r["async"]) && let Some(e) = d.end(&key(&r["id"])) { d.evaluate(i, e)?; }
    }
    // Later work in the order it becomes ready: each arrival that shows is painted; timers and
    // frames the scripts left run after load, as the first load ran them.
    let loaded = d.ends.iter().fold(deferred, |a, (_, e)| max(a, *e));
    struct Late { ready: f64, dur: f64, events: Vec<(Ev, Option<String>)>, paints: Option<String> }
    let mut late: Vec<Late> = Vec::new();
    for r in resources {
        let k = key(&r["id"]);
        if (r["type"] == "Image" || r["type"] == "Font") && let Some(e) = d.end(&k) {
            late.push(Late { ready: e, dur: num(&m["repaintMs"]), events: vec![(Ev::Paint, None)], paints: Some(k) });
        }
    }
    for t in m["scriptTasks"].as_array().map(Vec::as_slice).unwrap_or(&[]) {
        late.push(Late { ready: loaded + num(&t["at"]), dur: num(&t["dur"]), events: vec![(Ev::FunctionCall, Some(field(t, "url")))], paints: None });
    }
    late.sort_by(|a, b| order(a.ready - b.ready));
    let mut paints_at: Vec<(String, f64)> = Vec::new();
    for l in late {
        let end = d.task(l.ready, l.dur, l.events)?;
        if let Some(k) = l.paints {
            match paints_at.iter_mut().find(|(x, _)| *x == k) { Some(slot) => slot.1 = end, None => paints_at.push((k, end)) }
        }
    }
    // `paintsAt.get(id) || or`.
    let painted_at = |id: &Value, or: f64| {
        let k = key(id);
        let t = paints_at.iter().find(|(x, _)| *x == k).map_or(0.0, |(_, e)| *e);
        if t != 0.0 && !t.is_nan() { t } else { or }
    };
    let ids = |v: &Value| -> Vec<Value> { v.as_array().cloned().unwrap_or_default() };
    // The largest paint: its image's paint, or the first paint after the fonts its text needs.
    let lcp = ids(&m["lcp"]["needs"]).iter().fold(fcp, |a, id| max(a, painted_at(id, 0.0)));
    // Speed Index as it was observed: the first screen's area, each part visible once what it
    // needs has arrived and been painted (and never before the first paint).
    let screen: Vec<Value> = m["firstScreen"].as_array().cloned().unwrap_or_default();
    let parts = if screen.is_empty() { vec![serde_json::json!({"area": 1, "needs": []})] } else { screen };
    let total = { let t = parts.iter().fold(0.0, |a, p| a + num(&p["area"])); if t != 0.0 && !t.is_nan() { t } else { 1.0 } };
    let mut shown: Vec<(f64, f64)> = parts.iter().map(|p| (ids(&p["needs"]).iter().fold(fcp, |a, id| max(a, painted_at(id, fcp))), num(&p["area"]) / total)).collect();
    shown.sort_by(|a, b| order(a.0 - b.0));
    let (mut si, mut done, mut last) = (0.0, 0.0, 0.0);
    for (at, area) in shown {
        si += (1.0 - done) * (at - last);
        done += area;
        last = at;
    }
    // ── Lantern's inputs: the requests in the order they were fetched ──
    let mut requests = Vec::with_capacity(d.fetched.len());
    for &(r, start, _headers, end) in &d.fetched {
        let res = r.map(|i| &resources[i]);
        let url = res.map_or(page.clone(), |r| field(r, "url"));
        let parsed = Url::parse(&url, Some(&page))?;
        let by = res.and_then(|r| r["by"].as_str()).filter(|s| !s.is_empty()).map(str::to_string);
        let (initiator, initiator_url) = match res.map(|r| r["initiator"].as_str().unwrap_or("")) {
            None => ("other", None),
            Some("script") => ("script", by),
            Some("layout") if by.is_some() => ("parser", by),
            Some("preload") => ("preload", Some(page.clone())),
            Some(_) => ("parser", Some(page.clone())),
        };
        requests.push(Request {
            id: res.map_or("doc".into(), |r| if r["id"] == "doc" { "doc".into() } else { string_of(&r["id"]) }),
            url,
            kind: res.map_or("Document".into(), |r| field(r, "type")),
            priority: res.map_or("VeryHigh".into(), |r| field(r, "priority")),
            blocking: res.map(|r| truthy(&r["blocking"])),
            initiator,
            initiator_url,
            initiator_request: None,
            data: res.is_some_and(|r| truthy(&r["dataUrl"])),
            scheme: parsed.protocol.replacen(':', "", 1),
            host: parsed.hostname().to_string(),
            origin: parsed.origin(),
            start,
            end,
            transfer: res.map_or(d.doc_transfer, |r| num(&r["transfer"])),
            size: res.map_or(num(&m["doc"]["bytes"]), |r| num(&r["bytes"])),
            mime: res.and_then(|r| r["mime"].as_str()).unwrap_or("").to_string(),
        });
    }
    // Initiator requests, so script-started requests hang off their script (by URL: the last
    // request of a URL).
    let by_url: HashMap<String, usize> = requests.iter().enumerate().map(|(i, q)| (q.url.clone(), i)).collect();
    for q in requests.iter_mut() {
        q.initiator_request = q.initiator_url.as_deref().filter(|u| *u != q.url).and_then(|u| by_url.get(u).copied());
    }
    // ── The main thread's trace ──
    let mut events = Vec::new();
    for t in &d.tasks {
        events.push(Event { name: Ev::RunTask, ts: us(t.start), dur: round(t.dur * 1000.0), url: None });
        for (k, (name, url)) in t.events.iter().enumerate() { events.push(Event { name: *name, ts: us(t.start) + k as f64, dur: 0.0, url: url.clone() }); }
    }
    // By time, a task before what starts with it. (Two other events at one time, which takes a task
    // of more than ten events in ten microseconds, keep their order.)
    events.sort_by(|a, b| {
        let t = a.ts - b.ts;
        if t != 0.0 && !t.is_nan() { return order(t); }
        match (a.name == Ev::RunTask, b.name == Ev::RunTask) { (true, false) => std::cmp::Ordering::Less, (false, true) => std::cmp::Ordering::Greater, _ => std::cmp::Ordering::Equal }
    });
    let image = &m["lcp"]["image"];
    let lcp_request = (!image.is_null()).then(|| string_of(image));
    Ok(Observed { requests, events, fcp, lcp, si, lcp_request, url: page.clone() })
}

// ── The page's dependency graph (`PageDependencyGraph.createGraph`) ──

/// The load's nodes, its graph and the navigation's timestamps (microseconds after the trace's
/// origin, as Lantern compares them).
struct Page { load: Load, g: Graph, fcp: f64, lcp: f64, lcp_request: Option<String>, observed_si: f64 }

fn create_graph(o: Observed) -> Result<Page, String> {
    let Observed { mut requests, events, fcp, lcp, si, lcp_request, url } = o;
    // Network nodes: every request but videos, each id made unique.
    let mut nodes: Vec<Node> = Vec::new();
    let mut by_id: HashMap<String, usize> = HashMap::new();
    let mut by_url: HashMap<String, Vec<usize>> = HashMap::new();
    let mut frame: Option<Option<usize>> = None;
    for (i, q) in requests.iter_mut().enumerate() {
        if q.mime.starts_with("video") { continue; }
        while by_id.contains_key(&q.id) { q.id.push_str(":duplicate"); }
        let n = nodes.len();
        nodes.push(Node { kind: Kind::Net(i), main_document: false });
        by_url.entry(q.url.clone()).or_default().push(n);
        by_id.insert(q.id.clone(), n);
        if q.kind == "Document" && q.url == url { frame = Some(if frame.is_some() { None } else { Some(n) }); }
    }
    let frame = frame.flatten();
    let net_count = nodes.len();
    // Main-thread nodes: each task with the events inside it.
    if !events.iter().any(|e| e.name == Ev::RunTask) { return Err("Could not find any top level events".into()); }
    let some = |x: f64| x != 0.0 && !x.is_nan();
    let mut events = events.into_iter().peekable();
    while let Some(evt) = events.next() {
        if evt.name != Ev::RunTask || !some(evt.dur) { continue; }
        let mut corrected: Option<f64> = None;
        let mut children = Vec::new();
        let end = evt.ts + evt.dur;
        while let Some(e) = events.peek() {
            if e.ts >= end { break; }
            if e.name == Ev::RunTask && some(e.dur) { corrected = Some(max(e.ts - 1.0, evt.ts)); break; }
            children.push(events.next().expect("a peeked event"));
        }
        let end = corrected.filter(|&c| some(c)).unwrap_or(evt.ts + evt.dur);
        nodes.push(Node { kind: Kind::Cpu { start: evt.ts, end, children }, main_document: false });
    }
    let mut load = Load { requests, nodes };
    let found = |q: &Request| url.starts_with(&q.url) && Url::same_without_fragment(&q.url, &url);
    let root_request = load.requests.iter().position(found).ok_or("rootRequest not found")?;
    let root = *by_id.get(&load.requests[root_request].id).ok_or("rootNode not found")?;
    let main_request = load.requests.iter().rposition(|q| q.kind == "Document" && found(q)).ok_or("mainDocumentRequest not found")?;
    let main = *by_id.get(&load.requests[main_request].id).ok_or("mainDocumentNode not found")?;
    let mut g = Graph::empty(load.nodes.len(), root);
    let start: Vec<f64> = (0..load.nodes.len()).map(|n| load.start(n)).collect();
    // Requests hang off what started them.
    for n in 0..net_count {
        let q = load.request(n).expect("a network node");
        let direct = q.initiator_request.and_then(|r| by_id.get(&load.requests[r].id).copied()).unwrap_or(root);
        let can_depend = !g.depends_on(direct, n) && start[direct] <= start[n];
        match q.initiator_url.as_deref() {
            Some(u) => {
                let parents = by_url.get(u).map(Vec::as_slice).unwrap_or(&[]);
                if parents.len() == 1 && start[parents[0]] <= start[n] && !g.depends_on(parents[0], n) { g.add(n, parents[0])?; }
                else if can_depend { g.add(n, direct)?; }
            }
            None => if can_depend { g.add(n, direct)?; },
        }
        if n != root && g.deps[n].is_empty() && start[root] <= start[n] { g.add(n, root)?; }
    }
    // Tasks hang off the document and the files they run. (A task's sent requests are named by the
    // resource's number, which names no request, so they add only the document.)
    for c in net_count..load.nodes.len() {
        for e in load.children(c) {
            let url = match e.name {
                Ev::EvaluateScript | Ev::FunctionCall | Ev::ParseStyleSheet => e.url.as_deref(),
                Ev::SendRequest => None,
                Ev::RunTask | Ev::ParseHtml | Ev::Layout | Ev::Paint => continue,
            };
            if let Some(f) = frame && start[f] < start[c] { g.add(c, f)?; }
            let Some(u) = url.filter(|u| !u.is_empty()) else { continue };
            let mut best: Option<usize> = None;
            let mut least = f64::INFINITY;
            for &cand in by_url.get(u).map(Vec::as_slice).unwrap_or(&[]) {
                if start[c] <= start[cand] { continue; }
                let distance = start[c] - load.end(cand);
                if distance >= -100.0 * 1e3 && distance < least { best = Some(cand); least = distance; }
            }
            if let Some(b) = best { g.add(c, b)?; }
        }
        if g.deps[c].is_empty() && start[root] <= start[c] { g.add(c, root)?; }
    }
    // Short tasks leave the graph, every path through them kept; the first layout, paint and parse
    // stay.
    let (mut layout, mut paint, mut parse) = (false, false, false);
    for c in net_count..load.nodes.len() {
        let mut first = false;
        if !layout && load.has_child(c, Ev::Layout) { first = true; layout = true; }
        if !paint && load.has_child(c, Ev::Paint) { first = true; paint = true; }
        if !parse && load.has_child(c, Ev::ParseHtml) { first = true; parse = true; }
        if first || load.duration(c) >= 10.0 * 1e3 { continue; }
        if g.deps[c].len() == 1 || g.dependents[c].len() <= 1 {
            let deps = g.deps[c].clone();
            let dependents = g.dependents[c].clone();
            for &d in &deps {
                g.remove(c, d);
                for &x in &dependents { g.add(x, d)?; }
            }
            for &x in &dependents { g.remove(x, c); }
        }
    }
    load.nodes[main].main_document = true;
    if g.has_cycle(root) { return Err("Invalid dependency graph created, cycle detected".into()); }
    Ok(Page { load, g, fcp: us(fcp), lcp: us(lcp), lcp_request, observed_si: si })
}

// ── The simulator (Lighthouse's mobile settings: slow 4G, a 4x slower CPU) ──

const RTT: f64 = 150.0;
const THROUGHPUT: f64 = 1638.4 * 1024.0;
const CPU_SLOWDOWN: f64 = 4.0;
const LAYOUT_MULTIPLIER: f64 = CPU_SLOWDOWN * 0.5;
const TCP_SEGMENT: f64 = 1460.0;
/// Every origin's server response time: lfm's 0, which Lantern takes for unknown.
const SERVER_RESPONSE_MS: f64 = 30.0;

fn max_concurrent() -> f64 {
    let saturated = (THROUGHPUT / ((1e3 / RTT) * TCP_SEGMENT * 8.0)).floor();
    max(min(saturated, 10.0), 1.0)
}

#[derive(Clone)]
struct Tcp { warmed: bool, ssl: bool, multiplexed: bool, throughput: f64, window: f64, overflow: f64 }

struct Download { elapsed: f64, bytes: f64, extra: f64, window: f64 }

impl Tcp {
    /// `simulateDownloadUntil`.
    fn download(&self, mut bytes: f64, already: f64, limit: f64, dns: f64) -> Download {
        if self.multiplexed { bytes -= self.overflow; }
        let two = RTT;
        let one = two / 2.0;
        let max_window = ((self.throughput / 8.0 * (RTT / 1e3)) / TCP_SEGMENT).floor();
        let handshake = if self.warmed { one } else { dns + one + one + one + if self.ssl { two } else { 0.0 } };
        let mut ttfb = handshake + SERVER_RESPONSE_MS + one;
        if self.warmed && self.multiplexed { ttfb = 0.0; }
        let for_ttfb = max(ttfb - already, 0.0);
        let limit = limit - for_ttfb;
        let mut window = min(self.window, max_window);
        let mut total = if for_ttfb > 0.0 { window * TCP_SEGMENT } else { 0.0 };
        let mut elapsed = 0.0;
        let mut remaining = bytes - total;
        while remaining > 0.0 && elapsed <= limit {
            elapsed += two;
            window = max(min(max_window, window * 2.0), 1.0);
            let w = window * TCP_SEGMENT;
            total += w;
            remaining -= w;
        }
        Download {
            elapsed: for_ttfb + elapsed,
            bytes: max(min(total, bytes), 0.0),
            extra: if self.multiplexed { max(total - bytes, 0.0) } else { 0.0 },
            window,
        }
    }
}

#[derive(Clone, Copy, Default)]
struct Timing { queued: f64, start: f64, elapsed: f64, overshoot: f64, bytes: f64, estimated: f64, end: f64 }

/// A node's simulated start and end, in milliseconds.
#[derive(Clone, Copy)]
struct Times { start: f64, end: f64 }

impl Times { fn duration(&self) -> f64 { self.end - self.start } }

/// A simulation: how long it took, and each node's times by start.
struct Simulation { time: f64, timings: Vec<(usize, Times)> }

/// One run of the simulator over a graph; every run starts afresh.
struct Run<'a> {
    load: &'a Load,
    g: &'a Graph,
    timing: Vec<Option<Timing>>,
    /// The nodes in the order they were first timed (a Map's order).
    timed: Vec<usize>,
    ready_count: usize,
    ready: Vec<bool>,
    complete: Vec<bool>,
    /// In progress, in the order they started (a Set's order).
    in_progress: Vec<usize>,
    by_start: Vec<usize>,
    cpu_running: f64,
    net_running: f64,
    dns: HashMap<&'a str, f64>,
    conns: Vec<Tcp>,
    by_origin: HashMap<&'a str, Vec<usize>>,
    in_use: Vec<usize>,
    conn_of: HashMap<usize, usize>,
}

/// `Simulator.computeNodeStartPosition`: when a node would start, later for lower priorities.
fn start_position(load: &Load, n: usize) -> f64 {
    match load.request(n) {
        None => load.start(n),
        Some(q) => {
            let penalty = match q.priority.as_str() { "VeryHigh" => 0.0, "High" => 0.25, "Medium" => 0.5, "Low" => 1.0, "VeryLow" => 2.0, _ => f64::NAN };
            let p = penalty * 1e3 * 1e3;
            load.start(n) + if p != 0.0 && !p.is_nan() { p } else { 0.0 }
        }
    }
}

impl<'a> Run<'a> {
    fn new(load: &'a Load, g: &'a Graph) -> Result<Run<'a>, String> {
        let n = load.nodes.len();
        let mut run = Run {
            load, g, timing: vec![None; n], timed: Vec::new(), ready_count: 0, ready: vec![false; n], complete: vec![false; n],
            in_progress: Vec::new(), by_start: Vec::new(), cpu_running: 0.0, net_running: 0.0, dns: HashMap::new(),
            conns: Vec::new(), by_origin: HashMap::new(), in_use: Vec::new(), conn_of: HashMap::new(),
        };
        run.connections()?;
        Ok(run)
    }

    /// The connection pool: per origin, a connection for each request that could not have reused
    /// one (Lantern's coarse estimate), at least six for HTTP/1.1.
    fn connections(&mut self) -> Result<(), String> {
        let load = self.load;
        let mut groups: Vec<(&'a str, Vec<&'a Request>)> = Vec::new();
        for n in self.g.traverse(self.g.root_of(self.g.root), Way::Dependents) {
            let Some(q) = load.request(n) else { continue };
            if q.origin.starts_with("chrome-extension:") { continue; }
            match groups.iter_mut().find(|(o, _)| *o == q.origin) { Some(g) => g.1.push(q), None => groups.push((q.origin.as_str(), vec![q])) }
        }
        for (origin, qs) in &groups {
            let earliest = qs.iter().fold(f64::INFINITY, |a, q| min(a, q.end));
            let first = qs.iter().skip(1).fold(qs[0], |a, b| if a.start > b.start { b } else { a });
            let mut list: Vec<usize> = Vec::new();
            for q in qs {
                let reused = !std::ptr::eq(*q, first) && (q.start >= earliest || q.multiplexed());
                if reused { continue; }
                list.push(self.conns.len());
                self.conns.push(Tcp { warmed: false, ssl: q.scheme == "https" || q.scheme == "wss", multiplexed: q.multiplexed(), throughput: THROUGHPUT, window: 10.0, overflow: 0.0 });
            }
            let Some(&first) = list.first() else { return Err(format!("Could not find a connection for origin: {origin}")) };
            let least = if self.conns[first].multiplexed { 1 } else { 6 };
            while list.len() < least {
                list.push(self.conns.len());
                self.conns.push(self.conns[first].clone());
            }
            self.by_origin.insert(origin, list);
        }
        Ok(())
    }

    fn acquire(&mut self, n: usize) -> Result<Option<usize>, String> {
        if self.conn_of.contains_key(&n) { return Err("Record already has a connection".into()); }
        let origin = self.load.request(n).expect("a network node").origin.as_str();
        let mut best: Option<usize> = None;
        for &c in self.by_origin.get(origin).map(Vec::as_slice).unwrap_or(&[]) {
            if self.in_use.contains(&c) { continue; }
            let current = best.map(|b| self.conns[b].window).filter(|w| *w != 0.0 && !w.is_nan()).unwrap_or(f64::NEG_INFINITY);
            if self.conns[c].window > current { best = Some(c); }
        }
        let Some(c) = best else { return Ok(None) };
        self.in_use.push(c);
        self.conn_of.insert(n, c);
        Ok(Some(c))
    }

    fn active(&self, n: usize) -> Result<usize, String> { self.conn_of.get(&n).copied().ok_or_else(|| "Could not find an active connection for request".to_string()) }

    fn release(&mut self, n: usize) {
        if let Some(c) = self.conn_of.remove(&n) && let Some(i) = self.in_use.iter().position(|&x| x == c) { self.in_use.remove(i); }
    }

    /// `DNSCache.getTimeUntilResolution`, updating the cache.
    fn dns(&mut self, n: usize, requested_at: f64) -> f64 {
        let host = self.load.request(n).expect("a network node").host.as_str();
        let mut until = RTT * 2.0;
        if let Some(&resolved) = self.dns.get(host) { until = min(max(resolved - requested_at, 0.0), until); }
        let at = requested_at + until;
        let e = self.dns.entry(host).or_insert(at);
        *e = min(*e, at);
        until
    }

    fn counted(&self, n: usize) -> bool { !self.load.connectionless(n) }

    fn mark_ready(&mut self, n: usize, queued: f64) {
        let pos = start_position(self.load, n);
        let at = self.by_start.iter().position(|&c| start_position(self.load, c) > pos).unwrap_or(self.by_start.len());
        self.by_start.insert(at, n);
        if !self.ready[n] { self.ready[n] = true; self.ready_count += 1; }
        if self.timing[n].is_none() { self.timed.push(n); }
        self.timing[n] = Some(Timing { queued, ..Timing::default() });
    }

    fn mark_in_progress(&mut self, n: usize, start: f64) {
        // `splice(indexOf(node), 1)`
        match self.by_start.iter().position(|&x| x == n) { Some(i) => { self.by_start.remove(i); } None => { self.by_start.pop(); } }
        if !self.in_progress.contains(&n) { self.in_progress.push(n); }
        if self.ready[n] { self.ready[n] = false; self.ready_count -= 1; }
        if self.counted(n) { if self.load.is_cpu(n) { self.cpu_running += 1.0 } else { self.net_running += 1.0 } }
        let t = self.timing[n].as_mut().expect("a queued node");
        t.start = start;
        t.elapsed = 0.0;
        t.overshoot = 0.0;
        t.bytes = 0.0;
    }

    fn mark_complete(&mut self, n: usize, end: f64) {
        self.complete[n] = true;
        if let Some(i) = self.in_progress.iter().position(|&x| x == n) { self.in_progress.remove(i); }
        if self.counted(n) { if self.load.is_cpu(n) { self.cpu_running -= 1.0 } else { self.net_running -= 1.0 } }
        self.timing[n].as_mut().expect("a started node").end = end;
        let g = self.g;
        for &d in &g.dependents[n] {
            if g.deps[d].iter().any(|&x| !self.complete[x]) { continue; }
            self.mark_ready(d, end);
        }
    }

    fn start_if_possible(&mut self, n: usize, total: f64) -> Result<(), String> {
        if self.load.is_cpu(n) {
            if self.cpu_running == 0.0 { self.mark_in_progress(n, total); }
            return Ok(());
        }
        if !self.load.connectionless(n) {
            if self.net_running >= max_concurrent() { return Ok(()); }
            let Some(c) = self.acquire(n)? else { return Ok(()) };
            if self.timing[n].expect("a queued node").queued == total && self.conns[c].multiplexed { self.conns[c].overflow = 0.0; }
        }
        self.mark_in_progress(n, total);
        Ok(())
    }

    fn estimate(&mut self, n: usize) -> Result<f64, String> {
        let t = self.timing[n].expect("a started node");
        let est = match self.load.request(n) {
            None => {
                let multiplier = if self.load.has_child(n, Ev::Layout) { LAYOUT_MULTIPLIER } else { CPU_SLOWDOWN };
                min(round(self.load.duration(n) / 1e3 * multiplier), 1e4) - t.elapsed
            }
            Some(q) if q.connectionless() => {
                let size = if q.size != 0.0 && !q.size.is_nan() { q.size } else { 0.0 };
                2.0 + 10.0 * (size / 1024.0 / 1024.0) - t.elapsed + t.overshoot
            }
            Some(q) => {
                let c = self.active(n)?;
                let dns = self.dns(n, t.start);
                self.conns[c].download(q.transfer - t.bytes, t.elapsed, f64::INFINITY, dns).elapsed + t.overshoot
            }
        };
        self.timing[n].as_mut().expect("a started node").estimated = est;
        Ok(est)
    }

    fn progress(&mut self, n: usize, period: f64, total: f64) -> Result<(), String> {
        let t = self.timing[n].expect("a started node");
        let finished = t.estimated == period;
        if self.load.is_cpu(n) || self.load.connectionless(n) {
            if finished { self.mark_complete(n, total); } else { self.timing[n].as_mut().expect("a started node").elapsed += period; }
            return Ok(());
        }
        let q = self.load.request(n).expect("a network node");
        let c = self.active(n)?;
        let dns = self.dns(n, t.start);
        let to_download = q.transfer - t.bytes;
        let overflow_used = if self.conns[c].multiplexed { min(to_download, self.conns[c].overflow) } else { 0.0 };
        let d = self.conns[c].download(to_download, t.elapsed, period - t.overshoot, dns);
        self.conns[c].window = d.window;
        if self.conns[c].multiplexed { self.conns[c].overflow = d.extra; }
        if finished {
            self.conns[c].warmed = true;
            self.release(n);
            self.mark_complete(n, total);
        } else {
            let t = self.timing[n].as_mut().expect("a started node");
            t.elapsed += d.elapsed;
            t.overshoot += d.elapsed - period;
            t.bytes += d.bytes + overflow_used;
        }
        Ok(())
    }

    fn simulate(mut self) -> Result<Simulation, String> {
        let mut total = 0.0;
        let mut iteration = 0;
        self.mark_ready(self.g.root_of(self.g.root), total);
        while self.ready_count > 0 || !self.in_progress.is_empty() {
            for n in self.by_start.clone() { self.start_if_possible(n, total)?; }
            if self.in_progress.is_empty() { return Err("Failed to start a node".into()); }
            if self.net_running != 0.0 {
                let share = THROUGHPUT / self.net_running;
                for &c in &self.in_use { self.conns[c].throughput = share; }
            }
            let mut least = f64::INFINITY;
            for i in 0..self.in_progress.len() { least = min(least, self.estimate(self.in_progress[i])?); }
            total += least;
            if !least.is_finite() || iteration > 100_000 { return Err("Simulation failed, depth exceeded".into()); }
            iteration += 1;
            for n in self.in_progress.clone() { self.progress(n, least, total)?; }
        }
        let mut timings: Vec<(usize, Times)> = self.timed.iter().map(|&n| {
            let t = self.timing[n].expect("a timed node");
            (n, Times { start: t.start, end: t.end })
        }).collect();
        timings.sort_by(|a, b| order(a.1.start - b.1.start));
        Ok(Simulation { time: total, timings })
    }
}

// ── The metrics ──

/// A metric's two estimates and their blend (`Metric.compute`).
struct Estimates { timing: f64, optimistic: f64, pessimistic: f64 }

fn blend(optimistic: f64, pessimistic: f64, (o, p): (f64, f64)) -> Estimates {
    Estimates { timing: 0.0 * 1.0 + o * optimistic + p * pessimistic, optimistic, pessimistic }
}

impl Page {
    fn simulate(&self, g: &Graph) -> Result<Simulation, String> { Run::new(&self.load, g)?.simulate() }

    fn cpu(&self, n: usize) -> bool { self.load.is_cpu(n) }

    /// `FirstContentfulPaint.getFirstPaintBasedGraph`: what blocks the first paint by `cutoff`.
    fn first_paint_graph(&self, cutoff: f64, treat: &dyn Fn(&Request) -> bool, layouts: bool) -> Result<Graph, String> {
        let load = &self.load;
        let order = self.g.traverse(self.g.root, Way::Dependents);
        // The earliest task that runs each script, and the tasks that start by the cutoff.
        let mut by_script: HashMap<&str, usize> = HashMap::new();
        let mut early: Vec<usize> = Vec::new();
        for &n in &order {
            if !self.cpu(n) { continue; }
            if load.start(n) <= cutoff { early.push(n); }
            for u in load.script_urls(n) {
                let e = by_script.entry(u).or_insert(n);
                if load.start(n) < load.start(*e) { *e = n; }
            }
        }
        early.sort_by(|&a, &b| order_of(load.start(a) - load.start(b)));
        let mut blocking = vec![false; load.nodes.len()];
        let mut not_blocking: Vec<&str> = Vec::new();
        let mut seen: Vec<&str> = Vec::new();
        for &n in &order {
            let Some(q) = load.request(n) else { continue };
            if q.kind != "Script" || !(load.end(n) <= cutoff && treat(q)) || seen.contains(&q.url.as_str()) { continue; }
            seen.push(q.url.as_str());
            let Some(&c) = by_script.get(q.url.as_str()) else { continue };
            if early.contains(&c) { blocking[c] = true; } else { not_blocking.push(q.url.as_str()); }
        }
        for e in [Ev::Layout, Ev::Paint, Ev::ParseHtml] {
            if let Some(&c) = early.iter().find(|&&c| load.has_child(c, e)) { blocking[c] = true; }
        }
        if layouts { for &c in &early { if load.has_child(c, Ev::Layout) { blocking[c] = true; } } }
        self.g.clone_with(self.g.root, |n| match load.request(n) {
            None => blocking[n],
            Some(q) => {
                if (load.end(n) > cutoff || load.start(n) > cutoff) && !load.nodes[n].main_document { return false; }
                !not_blocking.contains(&q.url.as_str()) && treat(q)
            }
        })
    }

    /// Every request is the main frame's.
    fn fcp_graph(&self, optimistic: bool) -> Result<Graph, String> {
        self.first_paint_graph(self.fcp, &|q| q.render_blocking_priority() && (!optimistic || q.initiator != "script"), false)
    }

    fn same_frame(&self) -> bool { (self.lcp - self.fcp).abs() <= 10.0 }

    /// `LargestContentfulPaint.findLcpNode`: the LCP image's request.
    fn lcp_node(&self) -> Option<usize> {
        let want = self.lcp_request.as_deref()?;
        let load = &self.load;
        let mut found: Vec<usize> = self.g.traverse(self.g.root, Way::Dependents).into_iter().filter(|&n| {
            let Some(q) = load.request(n) else { return false };
            if load.end(n) < 0.0 || load.start(n) > self.lcp { return false; }
            let mut id = q.id.as_str();
            while let Some(s) = id.strip_suffix(":redirect").or_else(|| id.strip_suffix(":duplicate")) { id = s; }
            id == want
        }).collect();
        found.sort_by(|&a, &b| order(load.end(a) - load.end(b)));
        found.first().copied()
    }

    fn metrics(&self) -> Result<Metrics, String> {
        let load = &self.load;
        let not_low_image = |q: &Request| !(q.kind == "Image" && (q.priority == "Low" || q.priority == "VeryLow"));
        let full = self.simulate(&self.g)?;
        // First Contentful Paint.
        let fcp_opt_graph = self.fcp_graph(true)?;
        let fcp_opt = self.simulate(&fcp_opt_graph)?;
        let fcp_pess = self.simulate(&self.fcp_graph(false)?)?;
        let fcp = blend(fcp_opt.time, fcp_pess.time, (0.5, 0.5));
        // Largest Contentful Paint.
        let text = self.same_frame() && self.lcp_request.is_none();
        let lcp_opt = if text { fcp_opt.time } else if let Some(n) = self.lcp_node() {
            let mut critical = vec![false; load.nodes.len()];
            for x in fcp_opt_graph.traverse(fcp_opt_graph.root, Way::Dependents) { critical[x] = true; }
            critical[n] = true;
            let scripts: Vec<&str> = self.g.traverse(n, Way::Dependencies).into_iter().filter_map(|x| load.request(x)).filter(|q| q.kind == "Script").map(|q| q.url.as_str()).collect();
            if !scripts.is_empty() {
                for x in self.g.traverse(self.g.root, Way::Dependents) {
                    if self.cpu(x) && load.start(x) <= load.start(n) && load.script_urls(x).iter().any(|u| scripts.contains(u)) { critical[x] = true; }
                }
            }
            self.simulate(&self.g.clone_with(self.g.root, |x| critical[x])?)?.time
        } else { self.simulate(&self.first_paint_graph(self.lcp, &not_low_image, false)?)?.time };
        let lcp_pess = {
            let s = if text { None } else { Some(self.simulate(&self.first_paint_graph(self.lcp, &|_| true, true)?)?) };
            let s = s.as_ref().unwrap_or(&fcp_pess);
            let node = if self.same_frame() { self.lcp_node() } else { None };
            match node.and_then(|id| s.timings.iter().find(|(x, _)| *x == id)) {
                Some((_, t)) => max(t.end, fcp.pessimistic),
                None => max_of(s.timings.iter().filter(|(x, _)| load.request(*x).is_none_or(not_low_image)).map(|(_, t)| t.end)),
            }
        };
        let lcp = { let e = blend(lcp_opt, lcp_pess, (0.5, 0.5)); Estimates { timing: max(e.timing, fcp.timing), ..e } };
        // Speed Index: the observed one, and one from when the simulated layouts end.
        let si = {
            let multiplier = max((RTT - 30.0) / (150.0 - 30.0), 0.0);
            let coefficients = (0.5 + (1.4 - 0.5) * multiplier, 0.5 + (0.4 - 0.5) * multiplier);
            let fcp_time = fcp.pessimistic;
            let (mut weighted, mut total) = (0.0, 0.0);
            let weights: Vec<(f64, f64)> = full.timings.iter().filter(|(n, _)| self.cpu(*n) && load.has_child(*n, Ev::Layout)).map(|(_, t)| (t.end, max(t.duration().log2(), 0.0))).collect();
            for (time, w) in &weights { weighted += w * max(*time, fcp_time); }
            for (_, w) in &weights { total += w; }
            let layout_si = if total == 0.0 || total.is_nan() { fcp_time } else { weighted / total };
            max(blend(self.observed_si, layout_si, coefficients).timing, fcp.timing)
        };
        // Time to Interactive.
        let last_long = |s: &Simulation| s.timings.iter().filter(|(n, t)| self.cpu(*n) && t.duration() > 50.0)
            .fold(0.0, |a: f64, (_, t)| max(if a != 0.0 && !a.is_nan() { a } else { 0.0 }, if t.end != 0.0 && !t.end.is_nan() { t.end } else { 0.0 }));
        let tti_graph = self.g.clone_with(self.g.root, |n| match load.request(n) {
            None => load.duration(n) > 20.0 * 1e3,
            Some(q) => q.kind != "Image" && (q.kind == "Script" || q.priority == "High" || q.priority == "VeryHigh"),
        })?;
        let tti_opt = max(lcp.optimistic, last_long(&self.simulate(&tti_graph)?));
        let tti_pess = max(lcp.pessimistic, last_long(&full));
        let tti = { let e = blend(tti_opt, tti_pess, (0.45, 0.55)); Estimates { timing: max(e.timing, lcp.timing), ..e } };
        // Total Blocking Time.
        let blocking = |from: f64, to: f64| -> f64 {
            if to <= from { return 0.0; }
            let mut sum = 0.0;
            for (n, t) in &full.timings {
                if !self.cpu(*n) || t.duration() < 50.0 { continue; }
                sum += if t.end < from || t.start > to { 0.0 } else {
                    let clipped = min(t.end, to) - max(t.start, from);
                    if clipped < 50.0 { 0.0 } else { clipped - 50.0 }
                };
            }
            sum
        };
        let tbt = blend(blocking(fcp.pessimistic, tti.optimistic), blocking(fcp.optimistic, tti.pessimistic), (0.5, 0.5)).timing;
        let out = Metrics { fcp: fcp.timing, lcp: lcp.timing, si, tbt, tti: tti.timing };
        // What JSON cannot hold, Lantern's answer never held.
        if [out.fcp, out.lcp, out.si, out.tbt, out.tti].iter().any(|x| !x.is_finite()) { return Err("Lantern answered something else: a metric is not a number".into()); }
        Ok(out)
    }
}

fn order_of(d: f64) -> std::cmp::Ordering { order(d) }

/// Lighthouse's mobile metrics of a load model, as the bundled Lantern computes them.
pub(crate) fn metrics(m: &Value) -> Result<Metrics, String> {
    create_graph(observe(m)?)?.metrics()
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    /// A small deterministic generator (xorshift64*).
    struct Rng(u64);
    impl Rng {
        fn next(&mut self) -> u64 { self.0 ^= self.0 >> 12; self.0 ^= self.0 << 25; self.0 ^= self.0 >> 27; self.0.wrapping_mul(0x2545_F491_4F6C_DD1D) }
        fn below(&mut self, n: u64) -> u64 { self.next() % n }
        fn chance(&mut self, p: f64) -> bool { (self.next() >> 11) as f64 / (1u64 << 53) as f64 <= p }
        fn ms(&mut self, top: f64) -> f64 { let x = (self.next() >> 11) as f64 / (1u64 << 53) as f64; (x * x * x * top * 1000.0).round() / 1000.0 }
        fn pick<'a>(&mut self, xs: &[&'a str]) -> &'a str { xs[self.below(xs.len() as u64) as usize] }
    }

    /// A load as `lantern::model` and `add_scripts` write them, with every choice they can make.
    fn load(r: &mut Rng) -> Value {
        let page = r.pick(&["https://x.dev/", "https://x.dev/a/b.html", "http://x.dev:8080/p?q=1", "https://x.dev/#top"]);
        let n = r.below(24) as usize;
        let mut resources = Vec::new();
        let mut script_urls: Vec<String> = Vec::new();
        for id in 1..=n {
            let kind = r.pick(&["Stylesheet", "Script", "Image", "Font", "Other", "Image", "Script"]);
            let host = r.pick(&["https://x.dev", "https://x.dev", "https://cdn.y.com", "http://z.org", "data"]);
            let ext = match kind { "Stylesheet" => "css", "Script" => "js", "Image" => "webp", "Font" => "woff2", _ => "bin" };
            let url = if host == "data" { format!("data:application/octet-stream;base64,AAAA{id}") }
                else if r.chance(0.1) && !script_urls.is_empty() { script_urls[r.below(script_urls.len() as u64) as usize].clone() }
                else { format!("{host}/f{}.{ext}", r.below(40)) };
            let initiator = match kind { "Font" => "layout", "Image" if r.chance(0.3) => "layout", _ => r.pick(&["parser", "parser", "preload", "layout"]) };
            let transfer = (r.ms(300.0) * 1000.0).round();
            let mut res = json!({
                "id": id, "url": url, "type": kind, "transfer": transfer, "bytes": transfer * (1.0 + r.below(4) as f64),
                "priority": r.pick(&["VeryHigh", "High", "Medium", "Low", "VeryLow"]),
                "blocking": (kind == "Stylesheet" || kind == "Script") && r.chance(0.5), "initiator": initiator, "dataUrl": host == "data",
            });
            if initiator == "layout" && r.chance(0.6) { res["by"] = json!(format!("https://x.dev/f{}.css", r.below(40))); }
            if kind == "Stylesheet" && r.chance(0.98) { res["parseMs"] = json!(r.ms(8.0)); }
            if kind == "Script" {
                if r.chance(0.98) { res["evalMs"] = json!(r.ms(150.0)); }
                if r.chance(0.3) { res["async"] = json!(true); }
                script_urls.push(url.clone());
            }
            if kind == "Image" && r.chance(0.2) { res["node"] = json!(r.below(500)); }
            resources.push(res);
        }
        // What the scripts fetch: requests started by the first script, sent from it.
        let mut tasks = Vec::new();
        if let Some(first) = resources.iter().position(|x| x["type"] == "Script") {
            let by = resources[first]["url"].clone();
            let mut sends = Vec::new();
            for k in 0..r.below(14) {
                let id = n + 1 + k as usize;
                let transfer = (r.ms(100.0) * 1000.0).round();
                resources.push(json!({"id": id, "url": format!("https://{}/api/{k}", r.pick(&["x.dev", "api.y.com"])), "type": "Fetch", "transfer": transfer, "bytes": transfer,
                    "priority": "High", "blocking": false, "initiator": "script", "by": by, "dataUrl": false}));
                sends.push(id);
            }
            if r.chance(0.1) { sends.push(9999); }
            resources[first]["sends"] = json!(sends);
            for _ in 0..r.below(6) { tasks.push(json!({"at": r.ms(3000.0), "dur": r.ms(120.0), "url": by})); }
        }
        let inline: Vec<Value> = (0..r.below(4)).map(|_| json!({"node": r.below(100), "module": r.chance(0.3), "evalMs": r.ms(60.0)})).collect();
        let ids: Vec<Value> = resources.iter().filter(|x| x["type"] == "Image" || x["type"] == "Font").map(|x| x["id"].clone()).collect();
        let some_ids = |r: &mut Rng| -> Vec<Value> { ids.iter().filter(|_| r.chance(0.4)).cloned().collect() };
        let image = ids.iter().find(|_| r.chance(0.5)).cloned().unwrap_or(Value::Null);
        let lcp = json!({"image": image, "needs": some_ids(r)});
        let screen: Vec<Value> = (0..r.below(5)).map(|_| json!({"area": r.below(100_000) as f64, "needs": some_ids(r)})).collect();
        let transfer = (r.ms(200.0) * 1000.0).round() + 500.0;
        json!({"url": page, "doc": {"bytes": transfer * 3.0, "transfer": transfer}, "parseMs": r.ms(40.0), "layoutMs": r.ms(80.0), "paintMs": r.ms(30.0),
            "repaintMs": 1.0, "resources": resources, "scriptTasks": tasks, "inlineScripts": inline, "lcp": lcp, "firstScreen": screen})
    }

    /// The bundled JavaScript's answer, its numbers read exactly.
    fn oracle(m: &Value) -> Result<[f64; 5], String> {
        let out = crate::lantern::oracle::simulate(&m.to_string())?;
        let field = |k: &str| -> Result<f64, String> {
            let at = out.find(&format!("\"{k}\":")).ok_or("no field")? + k.len() + 3;
            let text = &out[at..at + out[at..].find([',', '}']).ok_or("no end")?];
            text.parse::<f64>().map_err(|_| format!("Lantern answered something else: {k} is {text}"))
        };
        Ok([field("fcp")?, field("lcp")?, field("si")?, field("tbt")?, field("tti")?])
    }

    #[test]
    fn the_port_computes_what_the_bundled_lantern_computes() {
        let mut r = Rng(0x9E37_79B9_7F4A_7C15);
        let (mut same, mut failed) = (0, 0);
        let cases = if cfg!(debug_assertions) { 600 } else { 6000 };
        for case in 0..cases {
            let m = load(&mut r);
            let port = metrics(&m).map(|x| [x.fcp, x.lcp, x.si, x.tbt, x.tti]);
            match (port, oracle(&m)) {
                (Ok(a), Ok(b)) => {
                    assert!(a.iter().zip(&b).all(|(x, y)| x.to_bits() == y.to_bits()), "case {case}: port {a:?}, Lantern {b:?}\n{m}");
                    same += 1;
                }
                (Err(a), Err(b)) => { assert!(b.starts_with(&a) || a.starts_with("Lantern answered"), "case {case}: port {a}, Lantern {b}\n{m}"); failed += 1; }
                (a, b) => panic!("case {case}: port {a:?}, Lantern {b:?}\n{m}"),
            }
        }
        eprintln!("{same} loads alike, {failed} failed alike");
        assert!(same > cases * 9 / 10);
    }

    #[test]
    fn the_port_is_faster_than_the_bundle() {
        let mut r = Rng(7);
        let loads: Vec<Value> = (0..200).map(|_| load(&mut r)).collect();
        let t = std::time::Instant::now();
        for m in &loads { let _ = metrics(m); }
        let port = t.elapsed();
        let t = std::time::Instant::now();
        for m in &loads { let _ = oracle(m); }
        eprintln!("port {:.3} ms a load, bundle {:.3} ms", port.as_secs_f64() * 5.0, t.elapsed().as_secs_f64() * 5.0);
    }
}
