//! Page scripts (design 6.5, tier 3): QuickJS-ng (through rquickjs) running a page's scripts against
//! a DOM bound to Blitz's document, so what scripts change reaches layout, the checks and frames.
//!
//! Time is virtual: timers, animation frames, observers and CSS animations advance in fixed steps of
//! simulated time, never in real time, so a run is the same every time and takes milliseconds. A
//! run loads the page as a visitor's first load does: classic scripts in order, then deferred and
//! module scripts, `DOMContentLoaded`, `load`, then the clock runs until nothing is scheduled or
//! two seconds have passed. Scripts from other sites are not run (the checks make no requests);
//! a local file a script asks for is served from the build's files.
//!
//! The web platform is `script.js` over the native operations here: the part landing-page scripts
//! use. An API a script uses that is not implemented is reported as unverified by name.
//!
//! What a run reports: uncaught exceptions and promise rejections, `console.error`, local requests
//! that fail, the unverified APIs, and (with reduced motion requested) what scripts still move.

use crate::style::{client_rect, MemNet};
use blitz_dom::{local_name, ns, BaseDocument, LocalName, Namespace, NodeId, QualName};
use blitz_html::HtmlDocument;
use rquickjs::{
    loader::{Loader, Resolver},
    Context, Ctx, Exception, Function, Module, Object, Runtime, Value,
};
use std::cell::RefCell;
use crate::util::{FastMap as HashMap, FastSet as HashSet};
use std::collections::BTreeMap;
use std::rc::Rc;
use std::sync::Arc;

/// How long the clock runs after `load`, in virtual milliseconds.
pub(crate) const SETTLE_MS: f64 = 2000.0;
/// QuickJS asks the interrupt handler about every 10 000 operations: this many asks is the budget
/// of work a page's scripts get, about 200 million operations.
const WORK: u32 = 20_000;
/// At most this many tasks (timers and frames) run, however short their delays.
const TASKS: u32 = 20_000;
/// How long a visitor stays at each position of a walk, in virtual milliseconds: what scrolling
/// there reveals has arrived.
const STEP_MS: f64 = 1000.0;

/// What scripts make the device do all the time: a touch or wheel listener that holds scrolling
/// up, a scroll listener that forces a layout, a frame loop that keeps running, a timer more often
/// than ten times a second, a video playing off the screen.
pub(crate) const DEMAND: &[&str] = &["passive", "scroll-layout", "frame-loop", "interval", "video"];

/// One thing a visitor would hit: `kind` is "error", "console", "request", "unverified",
/// "deprecated" (the message is Chrome's issue type), "cookie" (the message is what a script wrote
/// to `document.cookie`), or one of the [`DEMAND`] kinds.
#[derive(Debug, Clone, PartialEq)]
pub(crate) struct Problem {
    pub kind: &'static str,
    pub message: String,
    /// The element it belongs to: the script, or the element whose file failed to load.
    pub node: Option<NodeId>,
    pub count: u32,
}

/// What a run found.
#[derive(Debug, Default)]
pub(crate) struct Run {
    pub problems: Vec<Problem>,
    /// Elements a script moved while reduced motion was asked for, with how.
    pub moving: Vec<(Option<NodeId>, String)>,
    /// Elements whose class or style a script changed, or that a script animated or scrolled:
    /// where scripts could change what moves.
    pub touched: HashSet<NodeId>,
    pub motion_activity: bool,
    /// Layouts the scripts forced by reading geometry after a change.
    pub layouts: u32,
    /// The virtual time the run ended at, in milliseconds.
    pub time: f64,
    /// Every local URL the scripts read or asked for, found or not: what the run depends on.
    pub reads: std::collections::BTreeSet<String>,
    /// The scripts changed the document.
    pub mutated: bool,
    /// The scripts respond to scrolling, or keep running: observers, scroll or touch listeners,
    /// animation frames still requested when the first load settled.
    pub reactive: bool,
    /// The scripts read the screen's size or the page's geometry: what they did may differ at
    /// another screen size.
    pub sized: bool,
    /// What each script's evaluation cost, counted, not timed (so a run is the same every time):
    /// QuickJS's work in units of about 10 000 operations, and the layouts it forced.
    pub evals: Vec<(NodeId, u32, u32)>,
    /// The same for each later task of the first load (a timer, a frame): when it ran (virtual
    /// milliseconds after the scripts started), its cost, and the script it came from.
    pub tasks: Vec<(f64, u32, u32, Option<NodeId>)>,
    /// Elements a script animated with motion (`element.animate`), reduced motion or not.
    pub animated: HashSet<NodeId>,
    /// The scripts listen for a visitor's input: on elements, or on the document for the elements
    /// under it.
    pub inputs: bool,
    /// With [`Setup::poke`]: each element given input, the event, and how many elements it changed.
    pub responds: Vec<(NodeId, String, u32)>,
}

struct Host {
    doc: HtmlDocument,
    net: Arc<MemNet>,
    base: url::Url,
    viewport: [u32; 2],
    reduce: bool,
    /// Seconds already on the CSS animation clock when the scripts started.
    css_offset: f64,
    /// When the clock stops after `load`, in virtual milliseconds.
    until: f64,
    time: f64,
    dirty: bool,
    run: Run,
    /// The bytecode of the modules this run loaded from [compiled]: QuickJS reads it in place, so
    /// it lives as long as the run's context.
    bytecode: Vec<Arc<Vec<u8>>>,
}

type Shared = Rc<RefCell<Host>>;

/// A page's module, compiled once per process: the same file on every page of a site, and in every
/// run of a page, reads in from bytecode instead of being parsed again. The bytecode keeps the
/// source and line tables (error stacks and `toString` read them), so the module behaves as
/// compiled from its text. Up to 64 MB of sources, then started over.
fn compiled<'js>(ctx: &Ctx<'js>, host: &Shared, name: String, code: String) -> rquickjs::Result<Module<'js, rquickjs::module::Declared>> {
    type Memo = HashMap<(String, String), Arc<Vec<u8>>>;
    static COMPILED: std::sync::LazyLock<std::sync::Mutex<(Memo, usize)>> = std::sync::LazyLock::new(Default::default);
    let key = (name, code);
    let hit = crate::util::lock(&COMPILED).0.get(&key).cloned();
    if let Some(bytes) = hit {
        // SAFETY: QuickJS's own bytecode of this source, written by this build below; the run
        // holds it for as long as its context lives.
        let m = unsafe { Module::load(ctx.clone(), &bytes) }?;
        host.borrow_mut().bytecode.push(bytes);
        return Ok(m);
    }
    let (name, code) = key;
    let m = Module::declare(ctx.clone(), name.clone(), code.clone())?;
    if let Ok(bytes) = m.write(rquickjs::WriteOptions::default()) {
        let mut memo = crate::util::lock(&COMPILED);
        if memo.1 > 64 << 20 { *memo = Default::default(); }
        memo.1 += code.len();
        memo.0.insert((name, code), Arc::new(bytes));
    }
    Ok(m)
}

impl Host {
    fn doc(&self) -> &BaseDocument { &self.doc }

    /// Layout as it stands after the last change, resolved on demand.
    fn flush(&mut self) {
        if self.dirty {
            let t = self.css_offset + self.time / 1000.0;
            let t0 = std::time::Instant::now();
            crate::util::prof("p flush", || self.doc.resolve(t));
            if crate::util::prof_on() {
                let ms = t0.elapsed().as_secs_f64() * 1e3;
                let name = if ms < 0.1 { "p flush <0.1ms" } else if ms < 0.5 { "p flush <0.5ms" } else if ms < 2.0 { "p flush <2ms" } else if ms < 10.0 { "p flush <10ms" } else { "p flush >=10ms" };
                crate::util::prof(name, || ());
                crate::util::prof_add(name, ms);
            }
            self.dirty = false;
            self.run.layouts += 1;
        }
    }

    fn report(&mut self, kind: &'static str, message: String, node: Option<NodeId>) {
        match kind {
            "touch" => {
                self.run.motion_activity = true;
                if let Some(n) = node { self.run.touched.insert(n); }
            }
            "animated" => { if let Some(n) = node { self.run.animated.insert(n); } }
            "motion" => {
                self.run.motion_activity = true;
                if !self.run.moving.iter().any(|(n, m)| *n == node && *m == message) { self.run.moving.push((node, message)); }
            }
            // What keeps the CPU busy is said once per script or element.
            _ => match self.run.problems.iter_mut().find(|p| p.kind == kind && p.message == message && (p.node == node || !DEMAND.contains(&kind))) {
                Some(p) => p.count += 1,
                None => self.run.problems.push(Problem { kind, message, node, count: 1 }),
            },
        }
    }

    /// A URL of this site (its files are what the build serves).
    fn local(&self, u: &str) -> bool {
        url::Url::parse(u).is_ok_and(|u| u.origin() == self.base.origin())
    }

    /// A local file's text, by URL (`None` when the site does not serve it). A file the site serves
    /// whose body the checks do not have (a page) answers empty, and is named as unverified.
    fn read(&mut self, u: &str) -> Option<String> {
        let mut url = url::Url::parse(u).ok()?;
        url.set_fragment(None);
        let mut plain = url.clone();
        plain.set_query(None);
        let index = format!("{}index.html", plain.as_str());
        let names = [url.as_str().to_string(), plain.as_str().to_string(), index];
        // Every name it could be served under: a file that appears under one later changes it.
        for n in &names[1..] { self.run.reads.insert(n.clone()); }
        for n in &names {
            if let Some(b) = self.net.files.get(n) { return Some(String::from_utf8_lossy(b).into_owned()); }
        }
        if self.net.paths.is_empty() {
            self.report("unverified", format!("a script's request for {}, a file the checks did not fetch", plain.path()), None);
            return Some(String::new());
        }
        if names.iter().any(|n| self.net.paths.contains(n)) {
            self.report("unverified", format!("a script reading the page {} (its HTML is not given to scripts in the checks)", plain.path()), None);
            return Some(String::new());
        }
        None
    }
}

/// Node ids as JS numbers: exact while a slot's version stays under 2^21 (the engine drops no nodes).
fn id(n: f64) -> NodeId { NodeId::from_u64(n as u64) }
fn opt(n: f64) -> Option<NodeId> { if n < 0.0 { None } else { Some(id(n)) } }
fn num(n: NodeId) -> f64 { n.as_u64() as f64 }

fn qual(name: &str, space: &str) -> QualName {
    let ns: Namespace = match space { "svg" => ns!(svg), "math" => ns!(mathml), _ => ns!(html) };
    QualName::new(None, ns, LocalName::from(name))
}

fn attr_name(name: &str) -> QualName { QualName::new(None, ns!(), LocalName::from(name)) }

fn kind(doc: &BaseDocument, n: NodeId) -> i32 {
    match doc.get_node(n).map(|n| n.data.kind()) {
        Some(blitz_dom::node::NodeKind::Document) => 9,
        Some(blitz_dom::node::NodeKind::Element) | Some(blitz_dom::node::NodeKind::AnonymousBlock) => 1,
        Some(blitz_dom::node::NodeKind::Text) => 3,
        Some(blitz_dom::node::NodeKind::Comment) => 8,
        None => 0,
    }
}

fn in_document(doc: &BaseDocument, n: NodeId) -> bool {
    let mut cur = Some(n);
    while let Some(c) = cur {
        if c == doc.root_node().id { return true; }
        cur = doc.get_node(c).and_then(|x| x.parent);
    }
    false
}

/// HTML of a node's children, as `innerHTML` reads it.
fn inner_html(doc: &BaseDocument, n: NodeId, out: &mut String) {
    let Some(node) = doc.get_node(n) else { return };
    // Raw text, as serialized with scripting on (noscript too, as lfm parses pages).
    let raw = node.element_data().is_some_and(|e| matches!(e.name.local.as_ref(), "script" | "style" | "xmp" | "iframe" | "noembed" | "noframes" | "plaintext" | "noscript"));
    for &c in &node.children { outer_html(doc, c, raw, out); }
}

fn outer_html(doc: &BaseDocument, n: NodeId, raw: bool, out: &mut String) {
    let Some(node) = doc.get_node(n) else { return };
    match &node.data {
        blitz_dom::node::NodeData::Text(t) => {
            if raw { out.push_str(&t.content) } else {
                for ch in t.content.chars() {
                    match ch { '&' => out.push_str("&amp;"), '<' => out.push_str("&lt;"), '>' => out.push_str("&gt;"), '\u{a0}' => out.push_str("&nbsp;"), c => out.push(c) }
                }
            }
        }
        blitz_dom::node::NodeData::Comment { contents } => { out.push_str("<!--"); out.push_str(contents); out.push_str("-->"); }
        blitz_dom::node::NodeData::Element(e) | blitz_dom::node::NodeData::AnonymousBlock(e) => {
            let name = e.name.local.as_ref();
            out.push('<');
            out.push_str(name);
            for a in e.attrs.iter() {
                out.push(' ');
                out.push_str(a.name.local.as_ref());
                out.push_str("=\"");
                for ch in a.value.chars() {
                    match ch { '&' => out.push_str("&amp;"), '"' => out.push_str("&quot;"), '\u{a0}' => out.push_str("&nbsp;"), c => out.push(c) }
                }
                out.push('"');
            }
            out.push('>');
            const VOID: &[&str] = &["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr"];
            if VOID.contains(&name) { return; }
            if name == "template" {
                if let Some(c) = e.template_contents { inner_html(doc, c, out); }
            } else { inner_html(doc, n, out); }
            out.push_str("</");
            out.push_str(name);
            out.push('>');
        }
        blitz_dom::node::NodeData::Document(_) => inner_html(doc, n, out),
    }
}

/// Every descendant text, as `textContent` reads it.
fn text(doc: &BaseDocument, n: NodeId) -> String {
    match doc.get_node(n) {
        Some(node) => match &node.data {
            blitz_dom::node::NodeData::Text(t) => t.content.clone(),
            blitz_dom::node::NodeData::Comment { contents } => contents.clone(),
            _ => node.text_content(),
        },
        None => String::new(),
    }
}

/// Modules import local files only, resolved like URLs.
struct Files(Shared);

impl Resolver for Files {
    fn resolve<'js>(&mut self, _: &Ctx<'js>, base: &str, name: &str, _: Option<rquickjs::loader::ImportAttributes<'js>>) -> rquickjs::Result<String> {
        let host = self.0.borrow();
        let from = url::Url::parse(base).unwrap_or_else(|_| host.base.clone());
        from.join(name).map(|u| u.to_string()).map_err(|_| rquickjs::Error::new_resolving(base, name))
    }
}

impl Loader for Files {
    fn load<'js>(&mut self, ctx: &Ctx<'js>, name: &str, _: Option<rquickjs::loader::ImportAttributes<'js>>) -> rquickjs::Result<Module<'js, rquickjs::module::Declared>> {
        let code = {
            let mut host = self.0.borrow_mut();
            if !host.local(name) { None } else { host.read(name) }
        };
        match code {
            Some(c) => {
                // Errors in it are reported against its own path.
                let path = url::Url::parse(name).map(|u| u.path().to_string()).unwrap_or_else(|_| name.to_string());
                if ctx.globals().get::<_, Object>("__lfm").and_then(|l| l.get::<_, Object>("scripts")).and_then(|m| m.get::<_, Function>("set").and_then(|f| f.call::<_, ()>((rquickjs::function::This(m.clone()), path, -1)))).is_err() { let _ = ctx.catch(); }
                compiled(ctx, &self.0, name.to_string(), c)
            }
            None => {
                let host = self.0.borrow();
                let missing = host.local(name);
                drop(host);
                if missing {
                    let path = url::Url::parse(name).map(|u| format!("{}{}", u.path(), u.query().map(|q| format!("?{q}")).unwrap_or_default())).unwrap_or_default();
                    self.0.borrow_mut().report("request", format!("HTTP 404 {path}"), None);
                }
                Err(rquickjs::Error::new_loading(name))
            }
        }
    }
}

/// A script of the page as the parser found it.
struct PageScript { node: NodeId, module: bool, when: u8, source: Option<String>, name: String }

/// The page's scripts in the order a browser runs them on first load: classic scripts in
/// document order, then deferred and module scripts, then async ones.
fn page_scripts(host: &mut Host, ids: &[NodeId]) -> Vec<PageScript> {
    // First what the markup says (inline text, or the URL to load), then the loading.
    let mut found: Vec<(NodeId, bool, u8, Result<String, url::Url>)> = Vec::new();
    {
        let doc = host.doc();
        for &n in ids {
            let Some(node) = doc.get_node(n) else { continue };
            let Some(e) = node.element_data() else { continue };
            if e.name.local != local_name!("script") || e.name.ns != ns!(html) { continue; }
            // Template contents never run.
            let mut up = node.parent;
            let mut inert = false;
            while let Some(p) = up {
                let pn = doc.get_node(p);
                if pn.and_then(|x| x.element_data()).is_some_and(|x| x.name.local == local_name!("template")) { inert = true; }
                up = pn.and_then(|x| x.parent);
            }
            if inert || !in_document(doc, n) { continue; }
            let ty = e.attr(local_name!("type")).unwrap_or("").trim().to_ascii_lowercase();
            let module = ty == "module";
            if !(module || matches!(ty.as_str(), "" | "text/javascript" | "application/javascript" | "text/ecmascript" | "application/ecmascript")) { continue; }
            if e.attr(LocalName::from("nomodule")).is_some() && !module { continue; }
            let async_ = e.attr(LocalName::from("async")).is_some();
            let defer = e.attr(LocalName::from("defer")).is_some();
            match e.attr(local_name!("src")) {
                None => found.push((n, module, if module { if async_ { 2 } else { 1 } } else { 0 }, Ok(node.text_content()))),
                Some(src) => {
                    let Ok(u) = host.base.join(src) else { continue };
                    // Other sites' scripts are not run; __lfm.external names them.
                    if u.origin() != host.base.origin() { continue; }
                    found.push((n, module, if async_ { 2 } else if defer || module { 1 } else { 0 }, Err(u)));
                }
            }
        }
    }
    let mut out = Vec::new();
    for (node, module, when, what) in found {
        match what {
            Ok(text) => out.push(PageScript { node, module, when, source: Some(text), name: format!("inline:{}", node.as_u64()) }),
            Err(u) => match host.read(u.as_str()) {
                Some(code) => out.push(PageScript { node, module, when, source: Some(code), name: if module { u.to_string() } else { u.path().to_string() } }),
                None => host.report("request", format!("HTTP 404 {}{}", u.path(), u.query().map(|q| format!("?{q}")).unwrap_or_default()), Some(node)),
            },
        }
    }
    out.sort_by_key(|s| s.when);
    out
}

/// The native operations `script.js` builds the DOM from.
fn natives<'js>(ctx: &Ctx<'js>, host: &Shared) -> rquickjs::Result<Object<'js>> {
    let n = Object::new(ctx.clone())?;
    macro_rules! op {
        ($name:literal, $f:expr) => { n.set($name, Function::new(ctx.clone(), $f)?)?; };
    }
    let h = host.clone();
    op!("reduce", move || h.borrow().reduce);
    let h = host.clone();
    op!("report", move |kind: String, message: String, node: f64| {
        let k: &'static str = match kind.as_str() {
            "error" => "error", "console" => "console", "request" => "request", "unverified" => "unverified", "motion" => "motion",
            "passive" => "passive", "scroll-layout" => "scroll-layout", "frame-loop" => "frame-loop", "interval" => "interval", "video" => "video",
            "animated" => "animated", "deprecated" => "deprecated", "cookie" => "cookie",
            _ => "touch",
        };
        h.borrow_mut().report(k, message, opt(node));
    });
    let h = host.clone();
    op!("layouts", move || h.borrow().run.layouts);
    let h = host.clone();
    op!("flush", move || h.borrow_mut().flush());
    let h = host.clone();
    op!("clock", move |t: f64| { let mut x = h.borrow_mut(); x.time = t; x.dirty = true; });
    let h = host.clone();
    op!("root", move || num(h.borrow().doc().root_node().id));
    let h = host.clone();
    op!("kind", move |n: f64| kind(h.borrow().doc(), id(n)));
    let h = host.clone();
    op!("name", move |n: f64| h.borrow().doc().get_node(id(n)).and_then(|x| x.element_data()).map(|e| e.name.local.to_string()).unwrap_or_default());
    let h = host.clone();
    op!("ns", move |n: f64| {
        let x = h.borrow();
        match x.doc().get_node(id(n)).and_then(|x| x.element_data()).map(|e| e.name.ns.clone()) {
            Some(s) if s == ns!(svg) => "svg",
            Some(s) if s == ns!(mathml) => "math",
            _ => "html",
        }
    });
    let h = host.clone();
    op!("parent", move |n: f64| h.borrow().doc().get_node(id(n)).and_then(|x| x.parent).map_or(-1.0, num));
    let h = host.clone();
    op!("kids", move |n: f64| -> Vec<f64> {
        let x = h.borrow();
        let Some(node) = x.doc().get_node(id(n)) else { return Vec::new() };
        // A template's own children are its contents, which are not its children in the DOM.
        node.children.iter().filter(|&&c| x.doc().get_node(c).is_some_and(|c| !matches!(c.data, blitz_dom::node::NodeData::AnonymousBlock(_)))).map(|&c| num(c)).collect()
    });
    let h = host.clone();
    op!("attr", move |n: f64, name: String| h.borrow().doc().get_node(id(n)).and_then(|x| x.element_data()).and_then(|e| e.attrs.iter().find(|a| &*a.name.local == name.as_str()).map(|a| a.value.clone())));
    let h = host.clone();
    op!("attrs", move |n: f64| -> Vec<String> {
        h.borrow().doc().get_node(id(n)).and_then(|x| x.element_data()).map(|e| e.attrs.iter().flat_map(|a| [a.name.local.to_string(), a.value.clone()]).collect()).unwrap_or_default()
    });
    let h = host.clone();
    op!("setAttr", move |n: f64, name: String, value: String| {
        let mut x = h.borrow_mut();
        x.doc.mutate().set_attribute(id(n), attr_name(&name), &value);
        x.dirty = true;
        x.run.mutated = true;
    });
    let h = host.clone();
    op!("delAttr", move |n: f64, name: String| {
        let mut x = h.borrow_mut();
        x.doc.mutate().clear_attribute(id(n), attr_name(&name));
        x.dirty = true;
        x.run.mutated = true;
    });
    let h = host.clone();
    op!("text", move |n: f64| text(h.borrow().doc(), id(n)));
    let h = host.clone();
    op!("setData", move |n: f64, s: String| {
        let mut x = h.borrow_mut();
        if let Some(t) = x.doc.get_node_mut(id(n)).and_then(|n| n.text_data_mut()) { t.content = s.clone(); }
        x.doc.mutate().set_node_text(id(n), &s);
        x.dirty = true;
        x.run.mutated = true;
    });
    let h = host.clone();
    op!("setText", move |n: f64, s: String| {
        let mut x = h.borrow_mut();
        let kids: Vec<NodeId> = x.doc().get_node(id(n)).map(|n| n.children.to_vec()).unwrap_or_default();
        let mut m = x.doc.mutate();
        for k in kids { m.remove_node(k); }
        if !s.is_empty() {
            let t = m.create_text_node(&s);
            m.append_children(id(n), &[t]);
        }
        drop(m);
        x.dirty = true;
        x.run.mutated = true;
    });
    let h = host.clone();
    op!("create", move |name: String, space: String| {
        let mut x = h.borrow_mut();
        num(x.doc.mutate().create_element(qual(&name, &space), Vec::new()))
    });
    let h = host.clone();
    op!("createText", move |s: String| num(h.borrow_mut().doc.mutate().create_text_node(&s)));
    let h = host.clone();
    op!("createComment", move |s: String| num(h.borrow_mut().doc.mutate().create_comment_node(&s)));
    let h = host.clone();
    op!("insert", move |ctx: Ctx<'js>, parent: f64, child: f64, before: f64| -> rquickjs::Result<()> {
        let mut x = h.borrow_mut();
        // A node never goes inside itself.
        let mut up = Some(id(parent));
        while let Some(u) = up {
            if u == id(child) { return Err(Exception::throw_message(&ctx, "HierarchyRequestError: The new child element contains the parent.")); }
            up = x.doc().get_node(u).and_then(|n| n.parent);
        }
        let mut m = x.doc.mutate();
        if m.node_has_parent(id(child)) { m.remove_node(id(child)); }
        match opt(before) {
            Some(b) => m.insert_nodes_before(b, &[id(child)]),
            None => m.append_children(id(parent), &[id(child)]),
        }
        drop(m);
        x.dirty = true;
        x.run.mutated = true;
        Ok(())
    });
    let h = host.clone();
    op!("detach", move |n: f64| {
        let mut x = h.borrow_mut();
        let mut m = x.doc.mutate();
        if m.node_has_parent(id(n)) { m.remove_node(id(n)); }
        drop(m);
        x.dirty = true;
        x.run.mutated = true;
    });
    let h = host.clone();
    op!("clone", move |n: f64, deep: bool| {
        let mut x = h.borrow_mut();
        if deep { return num(x.doc.mutate().deep_clone_node(id(n))); }
        let Some(e) = x.doc().get_node(id(n)).and_then(|n| n.element_data()).map(|e| (e.name.clone(), e.attrs.to_vec())) else {
            let t = text(x.doc(), id(n));
            return num(x.doc.mutate().create_text_node(&t));
        };
        num(x.doc.mutate().create_element(e.0, e.1))
    });
    let h = host.clone();
    op!("innerHTML", move |n: f64| { let mut s = String::new(); inner_html(h.borrow().doc(), id(n), &mut s); s });
    let h = host.clone();
    op!("outerHTML", move |n: f64| { let mut s = String::new(); outer_html(h.borrow().doc(), id(n), false, &mut s); s });
    let h = host.clone();
    op!("setInnerHTML", move |n: f64, html: String| {
        let mut x = h.borrow_mut();
        // The old children stay alive, detached, for scripts that still hold them.
        let kids: Vec<NodeId> = x.doc().get_node(id(n)).map(|n| n.children.to_vec()).unwrap_or_default();
        let mut m = x.doc.mutate();
        for k in kids { m.remove_node(k); }
        // A template's markup goes into its contents.
        let target = if m.element_name(id(n)).is_some_and(|q| q.local == local_name!("template")) { m.template_contents(id(n)) } else { id(n) };
        let old: Vec<NodeId> = m.child_ids(target).to_vec();
        for k in old { m.remove_node(k); }
        m.set_inner_html(target, &html);
        drop(m);
        x.dirty = true;
        x.run.mutated = true;
    });
    let h = host.clone();
    op!("content", move |n: f64| num(h.borrow_mut().doc.mutate().template_contents(id(n))));
    let h = host.clone();
    op!("query", move |scope: f64, sel: String, all: bool| -> Option<Vec<f64>> {
        let x = h.borrow();
        let r = if all { x.doc().query_selector_all_in(id(scope), &sel).map(|v| v.into_iter().map(num).collect()) }
            else { x.doc().query_selector_in(id(scope), &sel).map(|v| v.into_iter().map(num).collect()) };
        r.ok()
    });
    let h = host.clone();
    op!("matches", move |n: f64, sel: String| -> Option<bool> {
        let x = h.borrow();
        let root = x.doc().root_node().id;
        x.doc().query_selector_all_in(root, &sel).ok().map(|v| v.contains(&id(n)))
    });
    let h = host.clone();
    op!("byId", move |s: String| h.borrow().doc().get_element_by_id(&s).map_or(-1.0, num));
    let h = host.clone();
    op!("inDocument", move |n: f64| in_document(h.borrow().doc(), id(n)));
    let h = host.clone();
    op!("before", move |a: f64, b: f64| {
        // Whether a comes before b in tree order.
        let x = h.borrow();
        let path = |n: NodeId| { let mut p = vec![n]; while let Some(q) = x.doc().get_node(*p.last().unwrap()).and_then(|n| n.parent) { p.push(q); } p.reverse(); p };
        let (pa, pb) = (path(id(a)), path(id(b)));
        let k = pa.iter().zip(&pb).take_while(|(x, y)| x == y).count();
        match (pa.get(k), pb.get(k), k.checked_sub(1).and_then(|k| pa.get(k))) {
            (Some(ca), Some(cb), Some(&p)) => {
                let kids = x.doc().get_node(p).map(|n| n.children.to_vec()).unwrap_or_default();
                kids.iter().position(|c| c == ca) < kids.iter().position(|c| c == cb)
            }
            (None, Some(_), _) => true,
            _ => false,
        }
    });
    let h = host.clone();
    op!("rect", move |n: f64| -> Vec<f64> {
        let mut x = h.borrow_mut();
        x.run.sized = true;
        x.flush();
        client_rect(x.doc(), id(n)).map(|r| r.to_vec()).unwrap_or_else(|| vec![0.0; 4])
    });
    let h = host.clone();
    op!("computed", move |n: f64, prop: String| -> String {
        let mut x = h.borrow_mut();
        x.flush();
        let Some(node) = x.doc().get_node(id(n)) else { return String::new() };
        let Some(styles) = node.primary_styles() else { return String::new() };
        if let Some(custom) = prop.strip_prefix("--") {
            let c = styles.custom_properties();
            return c.inherited.iter().chain(c.non_inherited.iter())
                .find(|(k, _)| &**k == custom)
                .and_then(|(_, v)| v.as_ref().map(|v| v.to_variable_value().css.clone()))
                .unwrap_or_default();
        }
        match style::properties::PropertyId::parse_enabled_for_all_content(&prop) {
            Ok(p) => match p.longhand_id() {
                Some(l) => styles.computed_value_to_string(style::properties::PropertyDeclarationId::Longhand(l)),
                None => String::new(),
            },
            Err(_) => String::new(),
        }
    });
    let h = host.clone();
    op!("viewport", move || { let mut x = h.borrow_mut(); x.run.sized = true; vec![x.viewport[0] as f64, x.viewport[1] as f64] });
    let h = host.clone();
    op!("scroll", move || { let x = h.borrow(); let s = x.doc().viewport_scroll(); vec![s.x, s.y] });
    let h = host.clone();
    op!("scrollTo", move |sx: f64, sy: f64| {
        let mut x = h.borrow_mut();
        x.flush();
        let [w, vh] = x.viewport;
        let (pw, ph) = x.doc().try_root_element().map_or((w as f64, vh as f64), |r| {
            let (ox, oy) = overflow(x.doc(), r);
            ((r.final_layout().size.width as f64).max(ox), (r.final_layout().size.height as f64).max(oy))
        });
        let cx = sx.clamp(0.0, (pw - w as f64).max(0.0));
        let cy = sy.clamp(0.0, (ph - vh as f64).max(0.0));
        x.doc.set_viewport_scroll(blitz_dom::Point { x: if cx.is_finite() { cx } else { 0.0 }, y: if cy.is_finite() { cy } else { 0.0 } });
    });
    let h = host.clone();
    op!("elScroll", move |n: f64| -> Vec<f64> {
        let mut x = h.borrow_mut();
        x.run.sized = true;
        x.flush();
        let Some(node) = x.doc().get_node(id(n)) else { return vec![0.0; 6] };
        let s = node.scroll_offset();
        let l = node.final_layout();
        let (ox, oy) = overflow(x.doc(), node);
        let cw = (l.size.width - l.border.left - l.border.right - l.scrollbar_size.width) as f64;
        let ch = (l.size.height - l.border.top - l.border.bottom - l.scrollbar_size.height) as f64;
        vec![s.x, s.y, ox.max(cw), oy.max(ch), cw.max(0.0), ch.max(0.0)]
    });
    let h = host.clone();
    op!("setElScroll", move |n: f64, sx: f64, sy: f64| {
        let mut x = h.borrow_mut();
        if let Some(node) = x.doc.get_node_mut(id(n)) {
            let s = node.scroll_offset_mut();
            s.x = if sx.is_finite() { sx.max(0.0) } else { 0.0 };
            s.y = if sy.is_finite() { sy.max(0.0) } else { 0.0 };
        }
        x.dirty = true;
    });
    let h = host.clone();
    op!("hit", move |px: f64, py: f64| {
        let mut x = h.borrow_mut();
        x.run.sized = true;
        x.flush();
        x.doc().hit(px as f32, py as f32).map_or(-1.0, |hit| {
            let mut n = Some(hit.node_id);
            while let Some(i) = n { if kind(x.doc(), i) == 1 { return num(i); } n = x.doc().get_node(i).and_then(|v| v.parent); }
            -1.0
        })
    });
    let h = host.clone();
    op!("base", move || h.borrow().base.to_string());
    let h = host.clone();
    op!("local", move |u: String| h.borrow().local(&u));
    let h = host.clone();
    op!("read", move |u: String| h.borrow_mut().read(&u));
    op!("url", move |href: String, base: Option<String>| -> Option<Vec<String>> {
        let u = match base { Some(b) => url::Url::parse(&b).ok()?.join(&href).ok()?, None => url::Url::parse(&href).ok()? };
        let host = u.host_str().unwrap_or("").to_string();
        let port = u.port().map(|p| p.to_string()).unwrap_or_default();
        let query = u.query().filter(|q| !q.is_empty()).map(|q| format!("?{q}")).unwrap_or_default();
        let hash = u.fragment().filter(|f| !f.is_empty()).map(|f| format!("#{f}")).unwrap_or_default();
        let origin = u.origin().ascii_serialization();
        Some(vec![
            u.to_string(), format!("{}:", u.scheme()), u.username().to_string(), u.password().unwrap_or("").to_string(),
            if port.is_empty() { host.clone() } else { format!("{host}:{port}") }, host, port, u.path().to_string(), query, hash,
            if origin == "null" { "null".into() } else { origin },
        ])
    });
    op!("run", move |ctx: Ctx<'js>, code: String, name: String| -> rquickjs::Result<()> {
        let mut o = rquickjs::context::EvalOptions::default();
        o.global = true;
        // A classic script is sloppy unless it says "use strict": `this` in a plain call is the
        // window, as UMD wrappers and html5shiv rely on (rquickjs forces strict by default).
        o.strict = false;
        o.filename = Some(name);
        ctx.eval_with_options::<(), _>(code, o)
    });
    Ok(n)
}

/// The prelude (script.js) as bytecode, compiled when lfm is built (build.rs).
fn prelude() -> &'static [u8] {
    include_bytes!(concat!(env!("OUT_DIR"), "/platform.qjs"))
}

/// A function of `__lfm`, the prelude's side of the engine.
fn lfm<'js>(ctx: &Ctx<'js>, name: &str) -> rquickjs::Result<Function<'js>> {
    ctx.globals().get::<_, Object>("__lfm").and_then(|l| l.get::<_, Function>(name))
}

/// Drains the microtask queue; a failing job is reported like any uncaught error, and marks the
/// runtime as holding its exception.
fn drain(ctx: &Context, failed: &std::cell::Cell<bool>) {
    ctx.with(|ctx| {
        for _ in 0..100_000 {
            match ctx.drain_jobs() {
                Ok(()) => break,
                Err(e) => {
                    failed.set(true); let v = e.into_value(&ctx).unwrap_or_else(|_| Value::new_undefined(ctx.clone())); report_value(&ctx, v, None) },
            }
        }
    });
    ctx.with(|ctx| {
        if let Ok(l) = ctx.globals().get::<_, Object>("__lfm")
            && l.get::<_, Function>("settleRejections").and_then(|f| f.call::<_, ()>(())).is_err() { let _ = ctx.catch(); }
    });
}

/// The pending exception, reported through `__lfm.fail` (which knows the scripts' names).
fn fail(ctx: &Ctx<'_>, how: Option<&str>) {
    let e: Value = ctx.catch();
    report_value(ctx, e, how);
}

fn report_value<'js>(ctx: &Ctx<'js>, e: Value<'js>, how: Option<&str>) {
    if let Ok(l) = ctx.globals().get::<_, Object>("__lfm")
        && let Ok(f) = l.get::<_, Function>("fail") {
            let _ = f.call::<_, ()>((e, how));
            let _ = ctx.catch();
        }
}

/// How a run starts: the viewport, and whether reduced motion is asked for.
/// What a walk hands each scroll position: the document, laid out, and the offset.
pub(crate) type Walk<'a> = &'a mut dyn FnMut(&mut HtmlDocument, f64);

pub(crate) struct Setup<'a> {
    pub base: &'a str,
    pub net: Arc<MemNet>,
    pub viewport: [u32; 2],
    pub reduce: bool,
    /// Seconds already on the document's CSS animation clock.
    pub css_offset: f64,
    /// When the clock stops, in virtual milliseconds after `load` ([`SETTLE_MS`] for the checks).
    pub until: f64,
    /// After the first load: scrolled as a visitor scrolls (every half screen, as frames are), the
    /// scripts given a second at each position, then the document handed to this with the scroll
    /// offset, laid out.
    pub walk: Option<Walk<'a>>,
    /// After the first load, give each element that listens for input one event and record what
    /// it changed ([`Run::responds`]), instead of a walk.
    pub poke: bool,
}

/// Runs the page's scripts on `doc` (laid out and styled at the setup's viewport) through its first
/// load, and hands the document back as the scripts left it.
pub(crate) fn run(doc: HtmlDocument, ids: &[NodeId], mut setup: Setup<'_>) -> (HtmlDocument, Run) {
    let base = url::Url::parse(setup.base).unwrap_or_else(|_| url::Url::parse("https://lfm.invalid/").unwrap());
    let host: Shared = Rc::new(RefCell::new(Host {
        doc, net: setup.net, base, viewport: setup.viewport, reduce: setup.reduce, css_offset: setup.css_offset,
        until: setup.until, time: 0.0, dirty: true, run: Run::default(), bytecode: Vec::new(),
    }));
    let scripts = page_scripts(&mut host.borrow_mut(), ids);
    if !scripts.is_empty()
        && let Err(e) = execute(&host, scripts, setup.walk.take(), setup.poke) {
            host.borrow_mut().report("error", format!("The scripts could not run in lfm's engine: {e}."), None);
        }
    let host = Rc::try_unwrap(host).ok().expect("the engine is gone").into_inner();
    let mut run = host.run;
    run.time = host.time;
    (host.doc, run)
}

thread_local! {
    /// One QuickJS runtime per worker thread: the prelude's names and bytecode are interned once,
    /// and each page still gets a context of its own (its own globals).
    static RUNTIME: RefCell<Option<Runtime>> = const { RefCell::new(None) };
}

/// The thread's runtime, taken for one page: handed back by [`release`] after a normal finish, so a
/// page that panicked never leaves a runtime in an unknown state.
fn take_runtime() -> rquickjs::Result<Runtime> {
    if let Some(rt) = RUNTIME.with(|r| r.borrow_mut().take()) { return Ok(rt); }
    let rt = Runtime::new()?;
    rt.set_memory_limit(256 << 20);
    rt.set_max_stack_size(1 << 20);
    Ok(rt)
}

/// Back to the thread, holding nothing of the page.
fn release(rt: Runtime) {
    rt.set_interrupt_handler(None);
    rt.set_host_promise_rejection_tracker(None);
    rt.set_loader(Nothing, Nothing);
    rt.run_gc();
    RUNTIME.with(|r| *r.borrow_mut() = Some(rt));
}

/// The loader between pages: nothing to load.
struct Nothing;

impl Resolver for Nothing {
    fn resolve<'js>(&mut self, _: &Ctx<'js>, base: &str, name: &str, _: Option<rquickjs::loader::ImportAttributes<'js>>) -> rquickjs::Result<String> {
        Err(rquickjs::Error::new_resolving(base, name))
    }
}

impl Loader for Nothing {
    fn load<'js>(&mut self, _: &Ctx<'js>, name: &str, _: Option<rquickjs::loader::ImportAttributes<'js>>) -> rquickjs::Result<Module<'js, rquickjs::module::Declared>> {
        Err(rquickjs::Error::new_loading(name))
    }
}

fn execute(host: &Shared, scripts: Vec<PageScript>, walk: Option<Walk<'_>>, poke: bool) -> rquickjs::Result<()> {
    let rt = take_runtime()?;
    let failed = std::cell::Cell::new(false);
    let result = execute_in(&rt, host, scripts, &failed, walk, poke);
    // A runtime keeps the exceptions of jobs that failed (a page stopped mid-job), and with them
    // the page: such a runtime is dropped, never reused, and its queue never reaches another page.
    if failed.get() || rt.is_job_pending() { drop(rt) } else { release(rt) }
    result
}

fn execute_in(rt: &Runtime, host: &Shared, scripts: Vec<PageScript>, failed: &std::cell::Cell<bool>, walk: Option<Walk<'_>>, poke: bool) -> rquickjs::Result<()> {
    // Once the budget is spent every script stops: the interrupt cannot be caught.
    let spent = Rc::new(std::cell::Cell::new(false));
    let flag = spent.clone();
    // The work done so far, in the engine's own units (it asks about every 10 000 operations).
    let work = Rc::new(std::cell::Cell::new(0u32));
    let counter = work.clone();
    rt.set_interrupt_handler(Some(Box::new(move || {
        let asks = counter.get() + 1;
        counter.set(asks);
        if asks > WORK { flag.set(true); }
        asks > WORK
    })));
    // What a piece of work cost: engine units and forced layouts since `from`.
    let mark = || (work.get(), host.borrow().run.layouts);
    let stop = |ctx: &Context| -> bool {
        if !spent.get() { return false; }
        // The interrupt's exception holds the page alive in the runtime until it is taken.
        let current = ctx.with(|ctx| { let _ = ctx.catch(); ctx.globals().get::<_, Object>("__lfm").and_then(|l| l.get::<_, f64>("current")).unwrap_or(-1.0) });
        host.borrow_mut().report("error", "The scripts ran past lfm's limit of work (an endless loop?), so they were stopped.".into(), opt(current));
        true
    };
    rt.set_loader(Files(host.clone()), Files(host.clone()));
    rt.set_host_promise_rejection_tracker(Some(Box::new(|ctx: Ctx<'_>, promise: Value<'_>, reason: Value<'_>, handled: bool| {
        if let Ok(f) = ctx.globals().get::<_, Object>("__lfm").and_then(|l| l.get::<_, Function>("rejected"))
            && f.call::<_, ()>((promise, reason, handled)).is_err() { let _ = ctx.catch(); }
    })));
    let ctx = Context::full(rt)?;
    // The stack this run starts on is QuickJS's from here: the thread's runtime was made higher or
    // lower on another run's stack (a page waiting for its runs runs others' on its own stack),
    // and its limit is counted from where it was told the stack starts.
    // SAFETY: the context is this thread's and alive; only the runtime's stack bounds change.
    ctx.with(|ctx| unsafe { rquickjs::qjs::JS_UpdateStackTop(rquickjs::qjs::JS_GetRuntime(ctx.as_raw().as_ptr())) });
    ctx.with(|ctx| -> rquickjs::Result<()> {
        let n = natives(&ctx, host)?;
        let w = work.clone();
        n.set("work", Function::new(ctx.clone(), move || w.get())?)?;
        ctx.globals().set("__n", n)?;
        // The prelude as a module from bytecode compiled at build time (parsing it took most of a
        // run).
        // SAFETY: the bytes are QuickJS's own bytecode of the prelude, written by this build's
        // QuickJS (build.rs).
        let module = unsafe { Module::load(ctx.clone(), prelude()) }?;
        let (_, done) = module.eval()?;
        done.finish::<()>().map_err(|e| {
            // A failing prelude is lfm's bug: its message says where.
            let m = ctx.catch();
            match m.as_exception() {
                Some(x) => rquickjs::Error::new_from_js_message("prelude", "platform", format!("{} {}", x.message().unwrap_or_default(), x.stack().unwrap_or_default().lines().next().unwrap_or("").trim())),
                None => e,
            }
        })
    })?;
    // Names of the page's scripts, so errors find their script; scripts of other sites, which are
    // not run.
    ctx.with(|ctx| -> rquickjs::Result<()> {
        let l: Object = ctx.globals().get("__lfm")?;
        let map: Object = l.get("scripts")?;
        let set: Function = map.get("set")?;
        for s in &scripts {
            // A module from a file is named by its URL; its errors name its path.
            let key = if s.module && s.name.starts_with("http") { url::Url::parse(&s.name).map(|u| u.path().to_string()).unwrap_or_else(|_| s.name.clone()) } else { s.name.clone() };
            set.call::<_, ()>((rquickjs::function::This(map.clone()), key, num(s.node)))?;
        }
        let ext: rquickjs::Array = l.get("external")?;
        let doc = &host.borrow().doc;
        let base = host.borrow().base.clone();
        let mut k = 0;
        for n in doc.query_selector_all("script[src]").unwrap_or_default() {
            let src = doc.get_node(n).and_then(|n| n.attr(local_name!("src")).map(str::to_string)).unwrap_or_default();
            if let Ok(u) = base.join(&src)
                && u.origin() != base.origin() { ext.set(k, u.host_str().unwrap_or("").to_string())?; k += 1; }
        }
        Ok(())
    })?;
    let mut loaded = false;
    for s in scripts {
        if s.when > 0 && !loaded {
            ctx.with(|ctx| { if let Ok(f) = lfm(&ctx, "loaded") && f.call::<_, ()>((0,)).is_err() { let _ = ctx.catch(); } });
            drain(&ctx, failed);
            loaded = true;
        }
        let Some(code) = s.source else { continue };
        let before = mark();
        if s.module {
            ctx.with(|ctx| {
                let l: Object = ctx.globals().get("__lfm").unwrap();
                let _ = l.set("current", num(s.node));
                match compiled(&ctx, host, s.name.clone(), code).and_then(|m| m.eval()).map(|(_, p)| p) {
                    Ok(p) => { if let Ok(f) = lfm(&ctx, "module") && f.call::<_, ()>((p,)).is_err() { let _ = ctx.catch(); } }
                    Err(_) => fail(&ctx, None),
                }
            });
            drain(&ctx, failed);
            if stop(&ctx) { return Ok(()); }
            let after = mark();
            host.borrow_mut().run.evals.push((s.node, after.0 - before.0, after.1 - before.1));
        } else {
            ctx.with(|ctx| {
                if let Ok(f) = lfm(&ctx, "runScript") && f.call::<_, ()>((code, s.name.clone(), num(s.node))).is_err() { let _ = ctx.catch(); }
            });
            drain(&ctx, failed);
            if stop(&ctx) { return Ok(()); }
            let after = mark();
            host.borrow_mut().run.evals.push((s.node, after.0 - before.0, after.1 - before.1));
        }
    }
    if !loaded {
        ctx.with(|ctx| { if let Ok(f) = lfm(&ctx, "loaded") && f.call::<_, ()>((0,)).is_err() { let _ = ctx.catch(); } });
        drain(&ctx, failed);
    }
    ctx.with(|ctx| { if let Ok(f) = lfm(&ctx, "loaded") && f.call::<_, ()>((1,)).is_err() { let _ = ctx.catch(); } });
    drain(&ctx, failed);
    if stop(&ctx) { return Ok(()); }
    // The clock runs until nothing is scheduled within the settling time.
    let until = host.borrow().until;
    for _ in 0..TASKS {
        let before = mark();
        let next = ctx.with(|ctx| lfm(&ctx, "next").and_then(|f| f.call::<_, f64>((until,))).unwrap_or(-1.0));
        drain(&ctx, failed);
        if stop(&ctx) { return Ok(()); }
        if next < 0.0 { break; }
        let after = mark();
        if after != before {
            let script = ctx.with(|ctx| ctx.globals().get::<_, Object>("__lfm").and_then(|l| l.get::<_, f64>("current")).unwrap_or(-1.0));
            host.borrow_mut().run.tasks.push((next, after.0 - before.0, after.1 - before.1, opt(script)));
        }
    }
    let reactive = ctx.with(|ctx| lfm(&ctx, "reactive").and_then(|f| f.call::<_, bool>(())).unwrap_or(false));
    host.borrow_mut().run.reactive = reactive;
    let inputs = ctx.with(|ctx| lfm(&ctx, "inputs").and_then(|f| f.call::<_, bool>(())).unwrap_or(false));
    host.borrow_mut().run.inputs = inputs;
    if poke {
        if inputs { respond(host, &ctx, failed, &stop); }
        return Ok(());
    }
    // What the scripts still keep running as the run ends.
    let demand = || ctx.with(|ctx| {
        if let Ok(f) = lfm(&ctx, "demand")
            && f.call::<_, ()>((crate::lantern::MS_PER_WORK * crate::lantern::PHONE_SLOWDOWN,)).is_err() { let _ = ctx.catch(); }
    });
    let Some(visit) = walk else { demand(); return Ok(()) };
    let height = { let mut x = host.borrow_mut(); x.flush(); page_height(x.doc(), x.viewport) };
    let vh = host.borrow().viewport[1] as f64;
    for s in crate::frames::scrolls(height, vh) {
        host.borrow_mut().doc.set_viewport_scroll(blitz_dom::Point { x: 0.0, y: s });
        ctx.with(|ctx| { if let Ok(f) = lfm(&ctx, "scrolledTo") && f.call::<_, ()>(()).is_err() { let _ = ctx.catch(); } });
        let until = host.borrow().time + STEP_MS;
        for _ in 0..TASKS {
            let next = ctx.with(|ctx| lfm(&ctx, "next").and_then(|f| f.call::<_, f64>((until,))).unwrap_or(-1.0));
            drain(&ctx, failed);
            if stop(&ctx) { return Ok(()); }
            if next < 0.0 { break; }
        }
        let mut x = host.borrow_mut();
        // Time passed at this position whether or not a task ran: running CSS animations and
        // transitions advance. A transition that ends during a restyle shows its end value from the
        // next one (Stylo drops finished transitions then), so an animating page is styled twice.
        x.time = until;
        let animating = x.doc.is_animating();
        if animating { x.dirty = true; }
        x.flush();
        if animating { x.dirty = true; x.flush(); }
        drop(x);
        ctx.with(|ctx| { if let Ok(f) = lfm(&ctx, "offscreen") && f.call::<_, ()>(()).is_err() { let _ = ctx.catch(); } });
        let mut x = host.borrow_mut();
        visit(&mut x.doc, s);
    }
    demand();
    Ok(())
}

/// The most elements given input in one run.
const POKES: usize = 24;
/// How long what changes by itself is watched before any input, in virtual milliseconds.
const IDLE_MS: f64 = 6000.0;
/// How long the clock runs after each input, in virtual milliseconds: what it starts settles.
const AFTER_INPUT_MS: f64 = 1000.0;

/// What every element shows that input can change: whether it renders, its opacity, visibility, box
/// and transform, and its own text.
fn state(doc: &BaseDocument) -> HashMap<NodeId, (bool, u16, bool, [i32; 4], u64)> {
    use std::hash::{Hash, Hasher};
    let ids = crate::style::elements(doc);
    let seen = shown(doc, &ids);
    ids.iter().zip(seen).map(|(&n, (r, o, v, b))| {
        let mut h = std::collections::hash_map::DefaultHasher::new();
        if let Some(node) = doc.get_node(n) {
            for &c in &node.children { if let Some(t) = doc.get_node(c).and_then(|c| c.text_data()) { t.content.hash(&mut h); } }
            if let Some(e) = node.element_data() {
                // A field's value shows as its text.
                if let Some(v) = e.attr(local_name!("value")) { v.hash(&mut h); }
            }
        }
        (n, (r, o, v, b, h.finish()))
    }).collect()
}

/// The elements that differ between two states, rendered in at least one of them.
fn differ(a: &HashMap<NodeId, (bool, u16, bool, [i32; 4], u64)>, b: &HashMap<NodeId, (bool, u16, bool, [i32; 4], u64)>) -> HashSet<NodeId> {
    let mut out = HashSet::default();
    for (n, x) in a { match b.get(n) { Some(y) if y == x => {} Some(y) if !x.0 && !y.0 => {} Some(_) => { out.insert(*n); } None => if x.0 { out.insert(*n); } } }
    for (n, y) in b { if !a.contains_key(n) && y.0 { out.insert(*n); } }
    out
}

/// Section 14's interaction register: each element that listens for input is given it once, and
/// what it changed beyond itself and its ancestors is counted. What changes by itself in the same
/// time (a carousel's timer) is measured first and never counted.
fn respond(host: &Shared, ctx: &Context, failed: &std::cell::Cell<bool>, stop: &dyn Fn(&Context) -> bool) {
    // Each as "id:event".
    let targets: Vec<(f64, String)> = ctx.with(|ctx| lfm(&ctx, "targets").and_then(|f| f.call::<_, Vec<String>>((POKES as f64,))).unwrap_or_default())
        .into_iter().filter_map(|t| t.split_once(':').and_then(|(n, e)| Some((n.parse().ok()?, e.to_string())))).collect();
    if targets.is_empty() { return; }
    let settle = |host: &Shared, ms: f64| {
        let until = host.borrow().time + ms;
        for _ in 0..TASKS {
            let next = ctx.with(|ctx| lfm(&ctx, "next").and_then(|f| f.call::<_, f64>((until,))).unwrap_or(-1.0));
            drain(ctx, failed);
            if next < 0.0 { break; }
        }
        let mut x = host.borrow_mut();
        x.time = until;
        x.dirty = true;
        x.flush();
        // A transition the input started shows its end on the restyle after it ends.
        x.dirty = true;
        x.flush();
    };
    // What changes by itself (a carousel's timer, a ticking clock), watched once for longer than any
    // input is given time: never counted as a response.
    let start = state(host.borrow().doc());
    settle(host, IDLE_MS);
    if stop(ctx) { return; }
    let mut before = state(host.borrow().doc());
    let moving = differ(&start, &before);
    for (n, event) in targets {
        ctx.with(|ctx| { if let Ok(f) = lfm(&ctx, "poke") && f.call::<_, ()>((n, event.clone())).is_err() { let _ = ctx.catch(); } });
        drain(ctx, failed);
        if stop(ctx) { return; }
        settle(host, AFTER_INPUT_MS);
        if stop(ctx) { return; }
        let x = host.borrow();
        let after = state(x.doc());
        let target = id(n);
        // The element itself and what holds it change with any click (a pressed state).
        let mut own: HashSet<NodeId> = HashSet::default();
        let mut up = Some(target);
        while let Some(u) = up { own.insert(u); up = x.doc().get_node(u).and_then(|k| k.parent); }
        let changed = differ(&before, &after).into_iter().filter(|c| !moving.contains(c) && !own.contains(c)).count() as u32;
        drop(x);
        host.borrow_mut().run.responds.push((target, event, changed));
        before = after;
    }
}

/// How far a node's scrollable overflow reaches right and down, in CSS pixels (Blitz keeps it in
/// device pixels).
fn overflow(doc: &BaseDocument, node: &blitz_dom::Node) -> (f64, f64) {
    let (o, scale) = (node.scrollable_overflow(), doc.viewport().scale_f64());
    (o.x1 / scale, o.y1 / scale)
}

/// How tall the page is, at least a screen.
pub(crate) fn page_height(doc: &BaseDocument, viewport: [u32; 2]) -> f64 {
    doc.try_root_element().map_or(viewport[1] as f64, |r| {
        (r.final_layout().size.height as f64).max(overflow(doc, r).1).max(viewport[1] as f64)
    })
}

/// A problem as the style model answers it: the element by its index in the page's elements.
#[derive(serde::Serialize)]
pub(crate) struct ProblemOut { kind: &'static str, message: String, el: i64, count: u32 }

/// Something that moved with reduced motion asked for.
#[derive(serde::Serialize)]
pub(crate) struct MovingOut { el: i64, label: String, how: String }

/// Something that moves on its own: as the visitor scrolls (`scroll`), or animated by a script
/// (`script`).
#[derive(serde::Serialize)]
pub(crate) struct MovedOut { el: i64, how: &'static str }

/// An element given input, the event, and how many other elements it changed.
#[derive(serde::Serialize)]
pub(crate) struct RespondOut { el: i64, event: String, changed: u32 }

/// The page with its scripts run, as the checks read it (6.5, tier 3).
#[derive(serde::Serialize)]
pub(crate) struct Probe {
    problems: Vec<ProblemOut>,
    /// Words and whether a legible main heading shows on the first screen, at the phone: with
    /// scripts off, and once they ran.
    off: (u32, bool),
    on: (u32, bool),
    /// What moves with reduced motion asked for, judged on the page as scripts left it; absent
    /// when its scripts neither move things nor ask for the preference (the page as served is the
    /// judge then).
    #[serde(skip_serializing_if = "Option::is_none")]
    reduced: Option<Vec<MovingOut>>,
    /// Stretches of the page that show nothing legible as a visitor scrolls with the scripts
    /// responding, at each screen size; absent when the scripts neither change the page nor
    /// respond to scrolling (the page as served is the judge then).
    #[serde(skip_serializing_if = "Option::is_none")]
    empty: Option<Vec<Stretch>>,
    /// Layouts the scripts forced by reading geometry after a change.
    layouts: u32,
    /// Every local URL the scripts read or asked for, found or not.
    reads: Vec<String>,
    /// What moves on its own at the phone or the widest screen (section 14 motion register).
    moved: Vec<MovedOut>,
    /// What responds to input at the phone (section 14's interaction register).
    responds: Vec<RespondOut>,
}

/// What each rendered element shows of motion: its opacity and its transforms as computed, and the
/// animations it and its ::before and ::after run. An entrance that a class starts ends at rest, so
/// only the animation it runs tells the positions apart.
/// What [motion_state] has read before in this walk: each style's motion values by the style
/// itself (Stylo shares one style among elements styled alike and keeps it across restyles that do
/// not change it; each entry keeps its style alive, so no address is reused), and each state's
/// text by a number, so states compare as numbers.
#[derive(Default)]
struct MotionSeen {
    styles: HashMap<usize, (style::servo_arc::Arc<style::properties::ComputedValues>, String, String)>,
    texts: HashMap<String, u32>,
}

impl MotionSeen {
    /// A style's transforms and animation name, and its animation name alone.
    fn of(&mut self, st: &style::servo_arc::Arc<style::properties::ComputedValues>) -> (&str, &str) {
        use style::properties::{LonghandId, PropertyDeclarationId};
        let e = self.styles.entry(&**st as *const _ as usize).or_insert_with(|| {
            let get = |l: LonghandId| st.computed_value_to_string(PropertyDeclarationId::Longhand(l));
            let all = [LonghandId::Transform, LonghandId::Translate, LonghandId::Rotate, LonghandId::Scale, LonghandId::AnimationName]
                .iter().map(|&l| get(l)).collect::<Vec<_>>().join(" ");
            (st.clone(), all, get(LonghandId::AnimationName))
        });
        (&e.1, &e.2)
    }
}

fn motion_state(doc: &BaseDocument, seen: &mut MotionSeen) -> HashMap<NodeId, (u16, u32)> {
    let mut t = String::new();
    crate::style::elements(doc).into_iter().filter_map(|n| {
        let node = doc.get_node(n)?;
        let st = node.primary_styles()?;
        if st.get_box().display.is_none() { return None; }
        t.clear();
        t.push_str(seen.of(&st).0);
        // What a scroll scene writes: its inline style (a custom property such as --progress).
        if let Some(style) = node.element_data().and_then(|e| e.attr(local_name!("style"))) { t.push_str(" | "); t.push_str(style); }
        for p in [node.before(), node.after()].into_iter().flatten() {
            if let Some(ps) = doc.get_node(p).and_then(|p| p.primary_styles()) {
                t.push_str(" | ");
                t.push_str(seen.of(&ps).1);
            }
        }
        let next = seen.texts.len() as u32;
        let id = *seen.texts.entry(t.clone()).or_insert(next);
        Some((n, ((st.get_effects().opacity * 100.0).round() as u16, id)))
    }).collect()
}

/// From `from` to `to` px down the page at a screen size, nothing legible shows (or only faded
/// content).
#[derive(serde::Serialize)]
pub(crate) struct Stretch { width: u32, height: u32, from: f64, to: f64, faint: bool }

/// The document styled at rest after `t` seconds: what a change started (a transition) begins, runs
/// to its end, and shows its end value (Stylo applies a finished transition's end on the restyle
/// after it ends).
fn at_rest(doc: &mut HtmlDocument, t: f64) {
    const LONG: f64 = 30.0;
    doc.resolve(t);
    doc.resolve(t + LONG);
    doc.resolve(t + LONG);
}

/// What each element shows as the page is now: whether it renders, its opacity, visibility and
/// box (to the pixel).
fn shown(doc: &BaseDocument, ids: &[NodeId]) -> Vec<(bool, u16, bool, [i32; 4])> {
    let mut places = crate::style::Places::default();
    ids.iter().map(|&n| {
        let Some(st) = doc.get_node(n).and_then(|x| x.primary_styles()) else { return (false, 0, false, [0; 4]) };
        let r = crate::style::client_rect_in(doc, n, &mut places).unwrap_or([0.0; 4]);
        (!st.get_box().display.is_none(), (st.get_effects().opacity * 1000.0) as u16,
         st.get_inherited_box().visibility == style::computed_values::visibility::T::Visible,
         r.map(|v| v.round() as i32))
    }).collect()
}

/// Consecutive empty frames (within a screen of each other, alike in faintness) as one stretch,
/// as `layout.empty` merges them.
fn stretches(frames: &[(f64, bool)], vh: f64) -> Vec<(f64, f64, bool)> {
    let mut out: Vec<(f64, f64, bool)> = Vec::new();
    let mut last: Option<(f64, f64, bool)> = None;
    for &(s, faint) in frames {
        match last {
            Some((from, prev, f)) if s - prev <= vh && f == faint => last = Some((from, s, f)),
            Some((from, prev, f)) => { out.push((from, prev + vh, f)); last = Some((s, s, faint)); }
            None => last = Some((s, s, faint)),
        }
    }
    if let Some((from, prev, f)) = last { out.push((from, prev + vh, f)); }
    out
}

/// A document of the page at a screen size, styled and laid out, with its elements.
fn fresh_document(html: &str, base: &str, net: &Arc<MemNet>, viewport: [u32; 2], reduce: bool) -> (HtmlDocument, Vec<NodeId>) {
    crate::util::prof("p fresh doc", || fresh_document_(html, base, net, viewport, reduce))
}

fn fresh_document_(html: &str, base: &str, net: &Arc<MemNet>, viewport: [u32; 2], reduce: bool) -> (HtmlDocument, Vec<NodeId>) {
    use blitz_dom::DocumentConfig;
    use blitz_traits::net::NetProvider;
    use blitz_traits::shell::{ColorScheme, Viewport};
    let mut fresh = crate::util::prof("f parse", || HtmlDocument::from_html(html, DocumentConfig {
        base_url: Some(base.to_string()),
        net_provider: Some(net.clone() as Arc<dyn NetProvider>),
        font_ctx: Some(crate::style::font_context()),
        viewport: Some(Viewport::new(viewport[0], viewport[1], 1.0, ColorScheme::Light)),
        html_parser_provider: Some(Arc::new(blitz_html::HtmlProvider)),
        ..Default::default()
    }));
    crate::util::prof("f load", || fresh.handle_messages());
    fresh.set_prefers_reduced_motion(reduce);
    crate::util::prof("f resolve", || fresh.resolve(0.0));
    let ids = crate::style::elements(&fresh);
    (fresh, ids)
}

/// What a screen shows as the page is scrolled now, judged as `layout.empty` judges a frame: `None`
/// when something legible shows (text, an image or video of 64 px or more with 48² px on screen, or
/// a background image over a quarter of the screen), at half opacity or more, visible, and outside
/// fixed bars and thin sticky headers; else whether faded content (from 15 % opacity) shows.
pub(crate) fn screen_shows(doc: &BaseDocument, vw: f64, vh: f64) -> Option<bool> {
    use style::properties::{LonghandId, PropertyDeclarationId};
    use style::computed_values::position::T as Position;
    let on_screen = |[x, y, w, h]: [f64; 4]| {
        let w = (x + w).min(vw) - x.max(0.0);
        let h = (y + h).min(vh) - y.max(0.0);
        if w > 0.0 && h > 0.0 { w * h } else { 0.0 }
    };
    let mut faint = false;
    // Depth first with what each element passes on: its opacity times its parents', and whether it
    // is inside a fixed bar or thin sticky header.
    let Some(root) = doc.try_root_element().map(|r| r.id) else { return Some(false) };
    let mut places = crate::style::Places::default();
    let mut stack = vec![(root, 1.0f64, false)];
    while let Some((n, parent_alpha, parent_chrome)) = stack.pop() {
        let Some(node) = doc.get_node(n) else { continue };
        let Some(e) = node.element_data() else { continue };
        let Some(st) = node.primary_styles() else { continue };
        if st.get_box().display.is_none() { continue; }
        let name = e.name.local.as_ref();
        if matches!(name, "head" | "script" | "style" | "template" | "noscript") { continue; }
        let alpha = parent_alpha * st.get_effects().opacity as f64;
        // Where browsers show it: sticky boxes moved with the scroll, as the painter moves them.
        let mut rect = crate::style::client_rect_in(doc, n, &mut places).unwrap_or([0.0; 4]);
        rect[1] += blitz_paint::sticky_offset(doc, n, vh);
        let chrome = parent_chrome || match st.get_box().position {
            Position::Fixed => true,
            Position::Sticky => rect[3] < 0.2 * vh,
            _ => false,
        };
        let visible = st.get_inherited_box().visibility == style::computed_values::visibility::T::Visible;
        let mut ok = || {
            if chrome || !visible { return false; }
            if alpha >= 0.5 { return true; }
            if alpha >= 0.15 { faint = true; }
            false
        };
        let media = matches!(name, "img" | "video" | "canvas" | "picture" | "iframe" | "object" | "embed")
            || (name == "svg" && e.name.ns == ns!(svg) && node.parent.and_then(|p| doc.get_node(p)).and_then(|p| p.element_data()).is_none_or(|p| p.name.ns != ns!(svg)));
        if media && rect[2] >= 64.0 && rect[3] >= 64.0 && on_screen(rect) >= 48.0 * 48.0 && ok() { return None; }
        if on_screen(rect) >= 0.25 * vw * vh
            && st.computed_value_to_string(PropertyDeclarationId::Longhand(LonghandId::BackgroundImage)).contains("url(")
            && ok() { return None; }
        let text = node.children.iter().any(|&c| doc.get_node(c).and_then(|c| c.text_data()).is_some_and(|t| !t.content.trim().is_empty()));
        if text && on_screen(rect) >= 16.0 && ok() { return None; }
        if media { continue; }
        for &c in node.children.iter().rev() { stack.push((c, alpha, chrome)); }
    }
    Some(faint)
}

/// Whether the page has a script a browser would run.
pub(crate) fn scripted(doc: &BaseDocument, ids: &[NodeId]) -> bool {
    ids.iter().any(|&n| doc.get_node(n).and_then(|n| n.element_data()).is_some_and(|e| {
        e.name.local == local_name!("script") && e.name.ns == ns!(html)
            && matches!(e.attr(local_name!("type")).unwrap_or("").trim().to_ascii_lowercase().as_str(), "" | "module" | "text/javascript" | "application/javascript" | "text/ecmascript" | "application/ecmascript")
    }))
}

/// The page's first load with scripts, on the style model's own document (laid out at the phone
/// already): what scripts break, what they add or take away, and what they move when reduced motion
/// is asked for (on a second document, only when scripts did something about motion).
pub(crate) fn probe(mut doc: HtmlDocument, ids: &[NodeId], html: &str, base: &str, net: Arc<MemNet>, viewports: &[[u32; 2]], interact: bool) -> (Probe, Run, f64) {
    use blitz_traits::shell::{ColorScheme, Viewport};
    let phone = viewports[0];
    // Long after load, so finite CSS animations have ended (Go lfm finished them before counting).
    const LATE: f64 = 30.0;
    doc.set_viewport(Viewport::new(phone[0], phone[1], 1.0, ColorScheme::Light));
    doc.set_prefers_reduced_motion(false);
    doc.set_viewport_scroll(blitz_dom::Point { x: 0.0, y: 0.0 });
    doc.resolve(LATE);
    let off = reading(&doc, phone[1] as f64);
    let shown_off = shown(&doc, ids);
    let index: std::collections::HashMap<NodeId, i64> = ids.iter().enumerate().map(|(k, &n)| (n, k as i64)).collect();
    let el = |n: Option<NodeId>| n.and_then(|n| index.get(&n).copied()).unwrap_or(-1);
    let (mut doc, first_load) = crate::util::prof("p first run", || run(doc, ids, Setup { base, net: net.clone(), viewport: phone, reduce: false, css_offset: LATE, until: SETTLE_MS, walk: None, poke: false }));
    doc.set_viewport_scroll(blitz_dom::Point { x: 0.0, y: 0.0 });
    at_rest(&mut doc, LATE + first_load.time / 1000.0);
    let now = crate::style::elements(&doc);
    let on = reading(&doc, phone[1] as f64);
    // Whether the scripts changed what a frame can show: an element's display, opacity, visibility
    // or box, or an element added. Not, a data attribute or a class no rule reads.
    let shown_on = shown(&doc, ids);
    let changed_view = now.len() != ids.len() || shown_on != shown_off;
    let cls = layout_shift(&shown_off, &shown_on, phone);
    let mut reads = first_load.reads.clone();
    // Where the scripts changed the page or respond to scrolling, the frames are judged with them;
    // otherwise the page as served is what every frame shows. Scripts that changed it once, without
    // reading the screen or responding to scrolling, leave the same page at every size: that page,
    // restyled per size, is scrolled through. Others are loaded again at each size and walked with
    // the scripts responding.
    let changed = first_load.mutated && changed_view;
    let fixed = changed && !first_load.reactive && !first_load.sized;
    // What keeps running is judged at the end of the phone's walk, where there is one: seconds
    // after load, with the visitor having scrolled through.
    let mut moved_by_scroll: Vec<i64> = Vec::new();
    let empty = if fixed {
        Some(viewports.iter().flat_map(|&[w, h]| {
            doc.set_viewport(Viewport::new(w, h, 1.0, ColorScheme::Light));
            at_rest(&mut doc, LATE * 4.0 + (w as f64) / 1000.0);
            let frames: Vec<(f64, bool)> = crate::frames::scrolls(page_height(&doc, [w, h]), h as f64).into_iter().filter_map(|s| {
                doc.set_viewport_scroll(blitz_dom::Point { x: 0.0, y: s });
                screen_shows(&doc, w as f64, h as f64).map(|faint| (s, faint))
            }).collect();
            stretches(&frames, h as f64).into_iter().map(move |(from, to, faint)| Stretch { width: w, height: h, from, to, faint }).collect::<Vec<_>>()
        }).collect::<Vec<_>>())
    } else { None };
    // The runs below each load the page afresh, on a document of their own: they run at once on
    // the engines' pool, and their answers are put together in a fixed order.
    // A walk at one screen size: the stretches that show nothing, what moved as the page scrolled
    // (watched at the phone and the widest screen, where a scene may exist at one only), what keeps
    // running at its end (at the phone), and the files its scripts read.
    let walk_one = |&[w, h]: &[u32; 2]| {
        let (fresh, first) = fresh_document(html, base, &net, [w, h], false);
        let mut frames: Vec<(f64, bool)> = Vec::new();
        let at_phone = [w, h] == phone || Some(&[w, h]) == viewports.last();
        let mut states: Vec<HashMap<NodeId, (u16, u32)>> = Vec::new();
        let mut motion_seen = MotionSeen::default();
        let mut judge = |doc: &mut HtmlDocument, s: f64| {
            if let Some(faint) = screen_shows(doc, w as f64, h as f64) { frames.push((s, faint)) }
            if at_phone { states.push(motion_state(doc, &mut motion_seen)); }
        };
        let (_, r) = crate::util::prof("p walk run", || run(fresh, &first, Setup { base, net: net.clone(), viewport: [w, h], reduce: false, css_offset: 0.0, until: SETTLE_MS, walk: Some(&mut judge), poke: false }));
        // The same markup parses to the same elements: indices carry over.
        let at: HashMap<NodeId, i64> = first.iter().enumerate().map(|(k, &n)| (n, k as i64)).collect();
        let moved: Vec<i64> = match (at_phone, states.first()) {
            (true, Some(start)) => start.iter()
                .filter(|(n, v)| states.iter().skip(1).any(|st| st.get(n).is_some_and(|x| x != *v)))
                .filter_map(|(n, _)| at.get(n).copied()).collect(),
            _ => Vec::new(),
        };
        let walked = ([w, h] == phone).then(|| r.problems.iter().filter(|p| DEMAND.contains(&p.kind) && p.kind != "passive").map(|p| ProblemOut {
            kind: p.kind, message: p.message.clone(), el: p.node.and_then(|n| at.get(&n).copied()).unwrap_or(-1), count: p.count,
        }).collect::<Vec<_>>());
        let stretched: Vec<Stretch> = stretches(&frames, h as f64).into_iter().map(|(from, to, faint)| Stretch { width: w, height: h, from, to, faint }).collect();
        (stretched, moved, walked, r.reads)
    };
    let walks = || (empty.is_none() && (changed || first_load.reactive)).then(|| {
        use rayon::prelude::*;
        crate::util::pool().install(|| viewports.par_iter().map(walk_one).collect::<Vec<_>>())
    });
    let reduce_run = || first_load.motion_activity.then(|| {
        let (fresh, first) = fresh_document(html, base, &net, phone, true);
        // The same markup parses to the same elements: indices carry over.
        let index2: HashMap<NodeId, i64> = first.iter().enumerate().map(|(k, &n)| (n, k as i64)).collect();
        let (mut fresh, r) = crate::util::prof("p reduced run", || run(fresh, &first, Setup { base, net: net.clone(), viewport: phone, reduce: true, css_offset: 0.0, until: SETTLE_MS, walk: None, poke: false }));
        fresh.resolve(r.time / 1000.0);
        let mut out: Vec<MovingOut> = r.moving.iter().map(|(n, how)| MovingOut {
            el: n.and_then(|n| index2.get(&n).copied()).unwrap_or(-1),
            label: n.map(|n| label(&fresh, n)).unwrap_or_else(|| "the page".into()),
            how: how.clone(),
        }).collect();
        for (n, how) in moving_now(&fresh, None) {
            if out.iter().any(|m| m.el >= 0 && Some(&m.el) == index2.get(&n)) { continue; }
            out.push(MovingOut { el: index2.get(&n).copied().unwrap_or(-1), label: label(&fresh, n), how });
        }
        (out, r.reads)
    });
    // Input, on a document of its own: what one input changes must not change the others' page.
    let poke_run = || (interact && first_load.inputs).then(|| {
        let (fresh, first) = fresh_document(html, base, &net, phone, false);
        let at: HashMap<NodeId, i64> = first.iter().enumerate().map(|(k, &n)| (n, k as i64)).collect();
        let (_, r) = crate::util::prof("p poke run", || run(fresh, &first, Setup { base, net: net.clone(), viewport: phone, reduce: false, css_offset: 0.0, until: SETTLE_MS, walk: None, poke: true }));
        let responds: Vec<RespondOut> = r.responds.into_iter().filter_map(|(n, event, changed)| at.get(&n).map(|&el| RespondOut { el, event, changed })).collect();
        (responds, r.reads)
    });
    let ((walked_all, reduced), poked) = crate::util::join(|| crate::util::join(walks, reduce_run), poke_run);
    let mut walked: Option<Vec<ProblemOut>> = None;
    let empty = match walked_all {
        Some(all) => {
            let mut stretched = Vec::new();
            for (st, moved, w, r) in all {
                stretched.extend(st);
                moved_by_scroll.extend(moved);
                if walked.is_none() { walked = w; }
                reads.extend(r);
            }
            moved_by_scroll.sort_unstable();
            moved_by_scroll.dedup();
            Some(stretched)
        }
        None => empty,
    };
    let reduced = reduced.map(|(out, r)| { reads.extend(r); out });
    let responds = match poked { Some((out, r)) => { reads.extend(r); out } None => Vec::new() };
    let mut problems: Vec<ProblemOut> = first_load.problems.iter()
        .filter(|p| walked.is_none() || !matches!(p.kind, "frame-loop" | "interval"))
        .map(|p| ProblemOut { kind: p.kind, message: p.message.clone(), el: el(p.node), count: p.count }).collect();
    problems.extend(walked.into_iter().flatten());
    let mut moved: Vec<MovedOut> = moved_by_scroll.into_iter().map(|el| MovedOut { el, how: "scroll" }).collect();
    let mut animated: Vec<i64> = first_load.animated.iter().filter_map(|n| index.get(n).copied()).collect();
    animated.sort_unstable();
    moved.extend(animated.into_iter().map(|el| MovedOut { el, how: "script" }));
    let probe = Probe {
        problems,
        off, on, reduced, empty, layouts: first_load.layouts, reads: reads.into_iter().collect(), moved, responds,
    };
    (probe, first_load, cls)
}

/// The layout shift the scripts' first load caused on the phone's first screen, scored as Chrome
/// scores one shift: the share of the screen the moved elements cover before and after, times the
/// share of the screen's larger side they moved. Elements that appear or disappear do not shift.
fn layout_shift(before: &[(bool, u16, bool, [i32; 4])], after: &[(bool, u16, bool, [i32; 4])], screen: [u32; 2]) -> f64 {
    let (w, h) = (screen[0] as f64, screen[1] as f64);
    let clip = |[x, y, bw, bh]: [i32; 4]| -> Option<[f64; 4]> {
        let (x0, y0) = ((x as f64).max(0.0), (y as f64).max(0.0));
        let (x1, y1) = ((x as f64 + bw as f64).min(w), (y as f64 + bh as f64).min(h));
        (x1 > x0 && y1 > y0).then_some([x0, y0, x1, y1])
    };
    // The moved elements' areas on screen, before and after, as a coarse grid to count overlaps once.
    const CELL: f64 = 8.0;
    let (cols, rows) = ((w / CELL).ceil() as usize, (h / CELL).ceil() as usize);
    let mut grid = vec![false; cols * rows];
    let mut distance: f64 = 0.0;
    for (b, a) in before.iter().zip(after) {
        if !(b.0 && a.0 && b.2 && a.2) || b.3[2] == 0 || b.3[3] == 0 { continue; }
        let (dx, dy) = ((a.3[0] - b.3[0]) as f64, (a.3[1] - b.3[1]) as f64);
        if dx.abs() < 3.0 && dy.abs() < 3.0 { continue; }
        let (Some(r0), r1) = (clip(b.3), clip(a.3)) else { continue };
        distance = distance.max(dx.abs().max(dy.abs()));
        for r in [Some(r0), r1].into_iter().flatten() {
            for cy in (r[1] / CELL) as usize..((r[3] / CELL).ceil() as usize).min(rows) {
                for cx in (r[0] / CELL) as usize..((r[2] / CELL).ceil() as usize).min(cols) { grid[cy * cols + cx] = true; }
            }
        }
    }
    let impact = grid.iter().filter(|&&c| c).count() as f64 / grid.len().max(1) as f64;
    (impact * (distance / w.max(h)).min(1.0)).min(1.0)
}

/// What a reader sees of the page at the viewport: words of text that render (as `innerText` counts
/// them), and whether a legible main heading shows on the first screen.
pub(crate) fn reading(doc: &BaseDocument, viewport_height: f64) -> (u32, bool) {
    fn walk(doc: &BaseDocument, n: NodeId, words: &mut u32) {
        let Some(node) = doc.get_node(n) else { return };
        match &node.data {
            blitz_dom::node::NodeData::Text(t) => {
                let visible = node.parent.and_then(|p| doc.get_node(p)).and_then(|p| p.primary_styles())
                    .is_some_and(|s| s.get_inherited_box().visibility == style::computed_values::visibility::T::Visible);
                if visible { *words += t.content.split_whitespace().count() as u32; }
            }
            blitz_dom::node::NodeData::Element(e) => {
                if matches!(e.name.local.as_ref(), "script" | "style" | "template" | "noscript" | "head" | "title") { return; }
                let Some(s) = node.primary_styles() else { return };
                if s.get_box().display.is_none() { return; }
                for &c in &node.children { walk(doc, c, words); }
            }
            blitz_dom::node::NodeData::Document(_) | blitz_dom::node::NodeData::AnonymousBlock(_) => {
                for &c in &node.children { walk(doc, c, words); }
            }
            _ => {}
        }
    }
    let mut words = 0;
    if let Ok(Some(body)) = doc.query_selector("body") { walk(doc, body, &mut words); }
    let heading = doc.query_selector_all("h1").unwrap_or_default().into_iter().any(|h| {
        let Some(node) = doc.get_node(h) else { return false };
        let Some(s) = node.primary_styles() else { return false };
        if s.get_box().display.is_none() || s.get_inherited_box().visibility != style::computed_values::visibility::T::Visible { return false; }
        if s.get_effects().opacity <= 0.5 { return false; }
        // Not inside a display: none ancestor.
        let mut up = node.parent;
        while let Some(p) = up {
            let pn = doc.get_node(p);
            if pn.and_then(|x| x.primary_styles()).is_some_and(|s| s.get_box().display.is_none()) { return false; }
            up = pn.and_then(|x| x.parent);
        }
        client_rect(doc, h).is_some_and(|[_, y, w, ht]| w > 2.0 && ht > 2.0 && y < viewport_height)
    });
    (words, heading)
}

/// Elements that move on screen as the document is styled now, with how: an animation of a
/// position or transform, a long transition of one, or smooth scrolling of the page (the same
/// tests `ux.reduced-motion` applies to the page as served).
pub(crate) fn moving_now(doc: &BaseDocument, only: Option<&HashSet<NodeId>>) -> BTreeMap<NodeId, String> {
    use style::properties::{LonghandId, PropertyDeclarationId, PropertyId};
    let motion: Vec<PropertyDeclarationId> = crate::style::MOTION.iter()
        .filter_map(|p| PropertyId::parse_enabled_for_all_content(p).ok().and_then(|id| id.longhand_id()))
        .map(PropertyDeclarationId::Longhand)
        .collect();
    let ms = |s: &str| -> Option<f64> {
        let s = s.trim();
        if let Some(v) = s.strip_suffix("ms") { v.parse().ok() } else { s.strip_suffix('s').and_then(|v| v.parse::<f64>().ok()).map(|v| v * 1000.0) }
    };
    let get = |st: &style::properties::ComputedValues, l: LonghandId| st.computed_value_to_string(PropertyDeclarationId::Longhand(l));
    let mut out = BTreeMap::new();
    let all = crate::style::elements(doc);
    for n in all {
        if only.is_some_and(|o| !o.contains(&n)) { continue; }
        let Some(node) = doc.get_node(n) else { continue };
        let Some(st) = node.primary_styles() else { continue };
        if st.get_box().display.is_none() { continue; }
        let names: Vec<String> = get(&st, LonghandId::AnimationName).split(',').map(|s| s.trim().to_string()).filter(|s| !s.is_empty() && s != "none").collect();
        let durations: Vec<String> = get(&st, LonghandId::AnimationDuration).split(',').map(|s| s.trim().to_string()).collect();
        let mut how = None;
        for (k, name) in names.iter().enumerate() {
            let d = durations.get(k % durations.len().max(1)).and_then(|d| ms(d)).unwrap_or(1.0);
            if d <= 0.0 { continue; }
            let moves = doc.with_keyframes(n, name, |a, _| motion.iter().any(|&p| a.properties_changed.contains(p))).unwrap_or(false);
            if moves { how = Some(format!("the animation {name}")); break; }
        }
        if how.is_none() {
            let props: Vec<String> = get(&st, LonghandId::TransitionProperty).split(',').map(|s| s.trim().to_string()).collect();
            let ds: Vec<String> = get(&st, LonghandId::TransitionDuration).split(',').map(|s| s.trim().to_string()).collect();
            for (k, p) in props.iter().enumerate() {
                let moving = p == "all" || crate::style::MOTION.contains(&p.as_str()) || matches!(p.as_str(), "inset" | "margin" | "offset");
                let d = ds.get(k % ds.len().max(1)).and_then(|d| ms(d)).unwrap_or(0.0);
                if moving && p != "all" && d >= 400.0 { how = Some(format!("a {d} ms {p} transition")); break; }
            }
        }
        if how.is_none() && node.element_data().is_some_and(|e| e.name.local == local_name!("html")) && get(&st, LonghandId::ScrollBehavior) == "smooth" {
            how = Some("smooth scrolling".into());
        }
        if let Some(h) = how { out.insert(n, h); }
    }
    out
}

/// A short name of an element for messages: its tag, id and first class.
pub(crate) fn label(doc: &BaseDocument, n: NodeId) -> String {
    let Some(e) = doc.get_node(n).and_then(|n| n.element_data()) else { return "a node".into() };
    let mut s = format!("<{}", e.name.local);
    if let Some(id) = e.attr(local_name!("id")) { s.push_str(&format!(" id=\"{id}\"")); }
    else if let Some(c) = e.attr(local_name!("class")).and_then(|c| c.split_whitespace().next()) { s.push_str(&format!(" class=\"{c}\"")); }
    s.push('>');
    s
}

/// `lfm tools inspect --after`: each page as its scripts leave it some time after `load`, at one
/// screen size, written back as HTML (the doctype kept, so a quirks page stays one) for the style
/// model to read as it reads any page. A page without scripts comes back unchanged.
///
/// Request (JSON header): files and paths (as the style model gets them), `after` (virtual
/// milliseconds after `load`), docs: each page's HTML (a blob), URL and screen size. Answer per
/// doc: the HTML (a blob), whether scripts ran, or an error.
pub fn settle(frame: &crate::util::Frame) -> Result<Vec<u8>, String> {
    use crate::util::{par_map, Blob, Writer};
    use serde::{Deserialize, Serialize};
    #[derive(Deserialize)]
    struct FileIn { url: String, data_blob: Blob }
    #[derive(Deserialize)]
    struct DocIn { html_blob: Blob, base: String, width: u32, height: u32 }
    #[derive(Deserialize)]
    struct Request { files: Vec<FileIn>, #[serde(default)] paths: Vec<String>, after: f64, docs: Vec<DocIn> }
    #[derive(Serialize, Default)]
    struct DocOut {
        #[serde(skip_serializing_if = "Option::is_none")]
        error: Option<String>,
        scripted: bool,
        html_blob: Blob,
        #[serde(skip)]
        html: String,
    }
    #[derive(Serialize)]
    struct Response { docs: Vec<DocOut> }
    let req: Request = serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    if req.after.is_nan() || req.after < 0.0 { return Err("after is not a time".into()); }
    crate::style::prefs();
    let files = req.files.iter().map(|f| Ok((f.url.clone(), bytes::Bytes::copy_from_slice(frame.blob(f.data_blob)?))))
        .collect::<Result<HashMap<_, _>, String>>()?;
    let sheets = || files.iter().filter(|(u, _)| u.split(['?', '#']).next().is_some_and(|p| p.ends_with(".css"))).map(|(_, f)| f);
    let scheme = sheets().any(|f| crate::style::names_scheme(f));
    let reduce = sheets().any(|f| crate::style::names_motion(f));
    let net = Arc::new(MemNet { files, paths: req.paths.iter().cloned().collect(), sizes: Default::default(), scheme, reduce, gzipped: Default::default() });
    let docs = req.docs.iter().map(|d| Ok((frame.text(d.html_blob)?.to_string(), d.base.clone(), d.width, d.height)))
        .collect::<Result<Vec<_>, String>>()?;
    let mut out = par_map(&docs, |(html, base, w, h)| {
        use blitz_traits::net::NetProvider;
        use blitz_traits::shell::{ColorScheme, Viewport};
        let mut doc = HtmlDocument::from_html(html, blitz_dom::DocumentConfig {
            base_url: Some(base.clone()),
            net_provider: Some(net.clone() as Arc<dyn NetProvider>),
            font_ctx: Some(crate::style::font_context()),
            viewport: Some(Viewport::new(*w, *h, 1.0, ColorScheme::Light)),
            html_parser_provider: Some(Arc::new(blitz_html::HtmlProvider)),
            ..Default::default()
        });
        doc.handle_messages();
        doc.resolve(0.0);
        let ids = crate::style::elements(&doc);
        if !scripted(&doc, &ids) { return DocOut { html: html.clone(), ..Default::default() }; }
        let setup = Setup { base, net: net.clone(), viewport: [*w, *h], reduce: false, css_offset: 0.0, until: req.after, walk: None, poke: false };
        let (doc, _) = run(doc, &ids, setup);
        // The doctype as written (Blitz keeps none in its tree), then the document.
        let start = html.trim_start_matches(['\u{feff}', ' ', '\t', '\n', '\r']);
        let mut text = match start.get(..9) {
            Some(p) if p.eq_ignore_ascii_case("<!doctype") => start[..start.find('>').map_or(0, |e| e + 1)].to_string() + "\n",
            _ => String::new(),
        };
        outer_html(&doc, doc.root_element().id, false, &mut text);
        DocOut { scripted: true, html: text, ..Default::default() }
    }, |_, m| DocOut { error: Some(format!("the scripts could not be run: {m}")), ..Default::default() });
    let mut w = Writer::default();
    for d in &mut out { d.html_blob = w.place(d.html.len()); }
    let response = Response { docs: out };
    w.finish(&response, response.docs.iter().map(|d| d.html.as_bytes()))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::style::{elements, font_context, prefs};
    use blitz_dom::DocumentConfig;
    use blitz_traits::net::NetProvider;
    use blitz_traits::shell::{ColorScheme, Viewport};
    use std::collections::HashMap;

    fn page(html: &str, files: &[(&str, &str)], reduce: bool) -> (HtmlDocument, Run) {
        prefs();
        let net = Arc::new(MemNet {
            files: files.iter().map(|(u, b)| (u.to_string(), bytes::Bytes::from(b.to_string()))).collect(),
            paths: files.iter().map(|(u, _)| u.to_string()).chain(["https://x.dev/p/index.html".to_string()]).collect(),
            sizes: Default::default(), scheme: false, reduce: false, gzipped: Default::default(),
        });
        let mut doc = HtmlDocument::from_html(html, DocumentConfig {
            base_url: Some("https://x.dev/p/".into()), net_provider: Some(net.clone() as Arc<dyn NetProvider>),
            font_ctx: Some(font_context()), viewport: Some(Viewport::new(390, 844, 1.0, ColorScheme::Light)),
            html_parser_provider: Some(Arc::new(blitz_html::HtmlProvider)), ..Default::default()
        });
        doc.handle_messages();
        doc.set_prefers_reduced_motion(reduce);
        doc.resolve(0.0);
        let ids = elements(&doc);
        run(doc, &ids, Setup { base: "https://x.dev/p/", net, viewport: [390, 844], reduce, css_offset: 0.0, until: SETTLE_MS, walk: None, poke: false })
    }

    fn messages(r: &Run, kind: &str) -> Vec<String> {
        r.problems.iter().filter(|p| p.kind == kind).map(|p| p.message.clone()).collect()
    }

    #[test]
    fn scripts_change_the_document_through_the_dom() {
        let (doc, r) = page(r#"<!doctype html><html><body><h1 id=t class="a b">Old</h1><ul></ul><script>
            const h = document.getElementById('t');
            h.textContent = 'New ' + h.classList.length;
            h.classList.add('c'); h.classList.remove('a');
            h.dataset.fooBar = 'x';
            h.style.color = 'red';
            const ul = document.querySelector('ul');
            for (const n of ['a', 'b']) { const li = document.createElement('li'); li.textContent = n; ul.appendChild(li); }
            ul.insertAdjacentHTML('beforeend', '<li class=z>c</li>');
            document.body.append(Object.assign(document.createElement('p'), { id: 'w', textContent: String(innerWidth) }));
        </script>"#, &[], false);
        assert_eq!(messages(&r, "error"), Vec::<String>::new());
        let html = { let mut s = String::new(); outer_html(&doc, doc.query_selector("body").unwrap().unwrap(), false, &mut s); s };
        assert!(html.contains(r#"<h1 id="t" class="b c" data-foo-bar="x" style="color: red">New 2</h1>"#), "{html}");
        assert!(html.contains("<ul><li>a</li><li>b</li><li class=\"z\">c</li></ul>"), "{html}");
        assert!(html.contains("<p id=\"w\">390</p>"), "{html}");
    }

    #[test]
    fn errors_name_their_script_and_line_and_the_page_goes_on() {
        let (_, r) = page(r#"<!doctype html><body><script src="/a.js"></script><script>
            setTimeout(() => { null.x }, 100);
            Promise.reject(new Error('nope'));
            console.error('bad', { a: 1 });
            fetch('/data.json').then(r => r.json()).then(d => { document.body.dataset.n = d.n });
            fetch('/missing.json');
            fetch('https://elsewhere.dev/x').then(() => { throw new Error('never') });
        </script>"#, &[("https://x.dev/a.js", "\n\nundefinedFunction();"), ("https://x.dev/data.json", "{\"n\":3}")], false);
        let errors = messages(&r, "error");
        assert!(errors.iter().any(|e| e.starts_with("/a.js:3:") && e.contains("ReferenceError")), "{errors:?}");
        assert!(errors.iter().any(|e| e.contains("Uncaught (in promise) Error: nope")), "{errors:?}");
        assert!(errors.iter().any(|e| e.contains("TypeError") && e.starts_with("inline script:2:")), "{errors:?}");
        assert_eq!(messages(&r, "console").len(), 1);
        assert!(messages(&r, "console")[0].ends_with(r#"console.error: bad {"a":1}"#), "{:?}", messages(&r, "console"));
        assert_eq!(messages(&r, "request"), vec!["HTTP 404 /missing.json".to_string()]);
    }

    #[test]
    fn deprecated_apis_are_named_by_chromes_issue_type_and_cookies_as_written() {
        let (_, r) = page(r#"<!doctype html><body><video id=v></video><script>
            webkitRequestAnimationFrame(() => {});
            const x = new XMLHttpRequest(); x.open('GET', '/a.json', false);
            new XMLHttpRequest().open('GET', '/b.json');
            document.createEvent('KeyboardEvents');
            document.createRange().expand('word');
            const v = document.getElementById('v'); v.webkitEnterFullscreen();
            if ('webkitSupportsFullscreen' in v) {}
            addEventListener('unload', () => {});
            document.body.addEventListener('unload', () => {});
            document.cookie = 'a=1; SameSite=None';
            const raf = window.requestAnimationFrame || window.webkitRequestAnimationFrame;
        </script>"#, &[], false);
        let mut d = messages(&r, "deprecated");
        d.sort();
        assert_eq!(d, vec!["DocumentCreateEventKeyboardEvents", "PrefixedRequestAnimationFrame", "PrefixedVideoEnterFullscreen", "RangeExpand", "UnloadHandler", "XMLHttpRequestSynchronousInNonWorkerOutsideBeforeUnload"]);
        assert_eq!(messages(&r, "cookie"), vec!["a=1; SameSite=None".to_string()]);
    }

    #[test]
    fn the_clock_is_virtual_and_observers_see_scrolling_layout() {
        let (doc, r) = page(r#"<!doctype html><body style="margin:0"><div style="height:2000px"></div><p id=late style="height:20px">x</p><script>
            let ticks = 0;
            const id = setInterval(() => { if (++ticks === 5) clearInterval(id) }, 100);
            const seen = [];
            new IntersectionObserver(es => es.forEach(e => seen.push(e.isIntersecting))).observe(document.getElementById('late'));
            setTimeout(() => scrollTo(0, 1500), 300);
            requestAnimationFrame(t => { document.body.dataset.raf = typeof t });
            setTimeout(() => { document.body.dataset.r = ticks + ':' + seen.join(',') + ':' + Date.now() }, 1000);
            setTimeout(() => { document.body.dataset.never = 1 }, 5000);
        </script>"#, &[], false);
        assert_eq!(messages(&r, "error"), Vec::<String>::new());
        let body = doc.query_selector("body").unwrap().unwrap();
        let attr = |n: &str| doc.get_node(body).unwrap().attr(LocalName::from(n)).map(str::to_string);
        assert_eq!(attr("data-r").as_deref(), Some("5:false,true:1768471201000"));
        assert_eq!(attr("data-raf").as_deref(), Some("number"));
        assert_eq!(attr("data-never"), None);
        assert!(r.time <= SETTLE_MS);
    }

    #[test]
    fn local_time_is_utc_on_every_machine() {
        // The machine's zone must not reach a page: these hold in Berlin as in CI's UTC.
        let (doc, r) = page(r#"<!doctype html><body><script>
            const d = new Date();
            const local = new Date(2026, 6, 1, 9, 30);
            const out = [d.getHours(), d.getTimezoneOffset(), String(d), d.toDateString(), d.toTimeString(), d.toLocaleString(),
              local.getTime() === Date.UTC(2026, 6, 1, 9, 30), Date.parse('2026-07-01T09:30') === local.getTime(),
              new Date('Jul 1 2026 09:30').getTime() === local.getTime(), Date.parse('2026-07-01T09:30+02:00') === local.getTime() - 7200000,
              Date.parse('2026-07-01') === Date.UTC(2026, 6, 1), (local.setHours(23), local.getUTCHours()), String(new Date(NaN))];
            document.body.dataset.r = out.join('|');
        </script>"#, &[], false);
        assert_eq!(messages(&r, "error"), Vec::<String>::new());
        let body = doc.query_selector("body").unwrap().unwrap();
        assert_eq!(
            doc.get_node(body).unwrap().attr(LocalName::from("data-r")),
            Some("10|0|Thu Jan 15 2026 10:00:00 GMT+0000|Thu Jan 15 2026|10:00:00 GMT+0000|01/15/2026, 10:00:00 AM|true|true|true|true|true|23|Invalid Date")
        );
    }

    #[test]
    fn reads_are_recorded_and_unknown_files_are_not_missing() {
        let (_, r) = page("<!doctype html><body><script>fetch('/d.json'); fetch('/gone.json?x=1')</script>", &[("https://x.dev/d.json", "{}")], false);
        assert!(r.reads.contains("https://x.dev/d.json") && r.reads.contains("https://x.dev/gone.json"), "{:?}", r.reads);
        // Where the site's files are unknown (a page fetched by URL), a request is not a 404.
        prefs();
        let net = Arc::new(MemNet { files: HashMap::default(), paths: Default::default(), sizes: Default::default(), scheme: false, reduce: false, gzipped: Default::default() });
        let mut doc = HtmlDocument::from_html("<!doctype html><body><script>fetch('/gone.json')</script>", DocumentConfig {
            base_url: Some("https://x.dev/p/".into()), font_ctx: Some(font_context()), ..Default::default()
        });
        doc.resolve(0.0);
        let ids = elements(&doc);
        let (_, r) = run(doc, &ids, Setup { base: "https://x.dev/p/", net, viewport: [390, 844], reduce: false, css_offset: 0.0, until: SETTLE_MS, walk: None, poke: false });
        assert_eq!(messages(&r, "request"), Vec::<String>::new());
        assert!(messages(&r, "unverified").iter().any(|m| m.contains("/gone.json")), "{:?}", r.problems);
    }

    #[test]
    fn numbers_dates_and_lists_read_as_chrome_writes_them() {
        let (doc, r) = page(r#"<!doctype html><body><script>
            const t = Date.UTC(2026, 6, 1, 12), w = Date.UTC(2026, 0, 15, 12);
            const de = (o, at = t) => new Intl.DateTimeFormat('de-DE', { timeZone: 'Europe/Berlin', ...o }).format(at);
            document.body.textContent = [
              de({ day: 'numeric', month: 'long', year: 'numeric' }),
              de({ hour: '2-digit', minute: '2-digit' }), de({ hour: '2-digit', minute: '2-digit' }, w),
              de({ month: 'long', year: 'numeric' }),
              new Intl.DateTimeFormat('sv-SE', { timeZone: 'Europe/Berlin', year: 'numeric', month: '2-digit', day: '2-digit' }).format(t),
              new Intl.DateTimeFormat('en-US', { timeZone: 'UTC' }).format(t),
              new Intl.ListFormat('de', { type: 'conjunction' }).format(['A', 'B', 'C']),
              new Intl.ListFormat('en').format(['A', 'B', 'C']),
              new Intl.NumberFormat('de-DE', { style: 'currency', currency: 'EUR' }).format(1234.5),
              (12.5).toLocaleString('de-DE'),
            ].join('|');
        </script>"#, &[], false);
        assert_eq!(messages(&r, "unverified"), Vec::<String>::new());
        let body = doc.query_selector("body").unwrap().unwrap();
        assert_eq!(text(&doc, body), "1. Juli 2026|14:00|13:00|Juli 2026|2026-07-01|7/1/2026|A, B und C|A, B, and C|1.234,50\u{a0}€|12,5");
    }

    #[test]
    fn number_inputs_and_their_validity() {
        let (doc, r) = page(r#"<!doctype html><body><input id=n type=number min=2 max=10 value=4><input id=r type=range min=0 max=40><input id=e type=email value=x required><script>
            const n = document.getElementById('n'), r = document.getElementById('r'), e = document.getElementById('e');
            const a = [n.valueAsNumber, r.value, n.validity.valid, e.validity.typeMismatch];
            n.stepUp(9); a.push(n.value); n.value = '1'; a.push(n.validity.rangeUnderflow, n.checkValidity());
            document.body.textContent = a.join(',');
        </script>"#, &[], false);
        assert_eq!(messages(&r, "error"), Vec::<String>::new());
        let body = doc.query_selector("body").unwrap().unwrap();
        assert_eq!(text(&doc, body), "4,20,true,true,10,true,false");
    }

    #[test]
    fn tables_build_through_their_interfaces() {
        let (doc, r) = page(r#"<!doctype html><body><table id=t><thead><tr><th>Mo</th></tr></thead></table><script>
            const t = document.getElementById('t');
            const c = t.createTBody();
            for (let u = 0; u < 9; u++) { u % 7 === 0 && c.append(document.createElement('tr')); const td = c.lastChild.insertCell(); td.textContent = u; }
            const row = t.insertRow(1);
            row.insertCell(0).textContent = 'x';
            document.body.dataset.r = [t.rows.length, t.tBodies.length, c.rows[1].cells.length, c.rows[1].cells[1].cellIndex, row.rowIndex, t.tHead.rows.length, row.cells[0].colSpan].join(',');
        </script>"#, &[], false);
        assert_eq!(messages(&r, "error"), Vec::<String>::new());
        let body = doc.query_selector("body").unwrap().unwrap();
        assert_eq!(doc.get_node(body).unwrap().attr(LocalName::from("data-r")), Some("4,1,7,1,1,1,1"));
    }

    #[test]
    fn a_stopped_page_leaves_nothing_for_the_next() {
        let (_, first) = page("<!doctype html><body><script>window.leak = 1; for (let k = 0; k < 50; k++) Promise.resolve().then(() => { while (true) {} })</script>", &[], false);
        assert!(messages(&first, "error").iter().any(|e| e.contains("past lfm's limit")), "{:?}", first.problems);
        // The same thread's runtime, a fresh page: its own globals, its own budget, no leftover job.
        let (doc, next) = page("<!doctype html><body><script>document.body.dataset.r = typeof leak; setTimeout(() => document.body.dataset.t = 'ran', 10)</script>", &[], false);
        assert_eq!(next.problems, Vec::new());
        let body = doc.query_selector("body").unwrap().unwrap();
        assert_eq!(doc.get_node(body).unwrap().attr(LocalName::from("data-r")), Some("undefined"));
        assert_eq!(doc.get_node(body).unwrap().attr(LocalName::from("data-t")), Some("ran"));
    }

    #[test]
    fn a_screen_shows_what_browsers_show_pinned_scenes_included() {
        prefs();
        let net = Arc::new(MemNet { files: HashMap::default(), paths: Default::default(), sizes: Default::default(), scheme: false, reduce: false, gzipped: Default::default() });
        let html = r#"<!doctype html><body style="margin:0"><header style="position:fixed;top:0;height:40px">Menu</header><p>Start</p><div style="height:1500px"></div><section style="height:3000px"><div style="position:sticky;top:100px;height:300px"><p>Pinned words</p></div></section><div style="height:1500px"></div><p style="opacity:.3">faded</p><div style="height:1500px"></div>"#;
        let (mut doc, _) = fresh_document(html, "https://x.dev/", &net, [390, 844], false);
        let at = |doc: &mut HtmlDocument, y: f64| { doc.set_viewport_scroll(blitz_dom::Point { x: 0.0, y }); screen_shows(doc, 390.0, 844.0) };
        assert_eq!(at(&mut doc, 0.0), None);
        // Only the fixed menu: nothing legible.
        assert_eq!(at(&mut doc, 700.0), Some(false));
        // Deep inside the section, the pinned words show.
        assert_eq!(at(&mut doc, 3500.0), None);
        assert_eq!(at(&mut doc, 6000.0), Some(true));
    }

    #[test]
    fn endless_loops_stop_at_the_budget() {
        let (_, r) = page("<!doctype html><body><script>while (true) {}</script>", &[], false);
        assert!(messages(&r, "error").iter().any(|e| e.contains("past lfm's limit")), "{:?}", r.problems);
    }

    #[test]
    fn missing_apis_are_unverified_not_errors() {
        let (_, r) = page("<!doctype html><body><script>new Intl.RelativeTimeFormat('de').format(-1, 'day')</script><script src=https://cdn.dev/lib.js></script><script>gsap.to('h1', {x: 1})</script>", &[], false);
        assert_eq!(messages(&r, "error"), Vec::<String>::new());
        let u = messages(&r, "unverified");
        assert!(u.contains(&"Intl.RelativeTimeFormat".to_string()), "{u:?}");
        assert!(u.iter().any(|m| m.contains("cdn.dev") && m.contains("gsap")), "{u:?}");
    }

    #[test]
    fn script_motion_under_reduced_motion_is_named() {
        let src = r#"<!doctype html><body><div id=a>A</div><div id=b>B</div><script>
            if (!matchMedia('(prefers-reduced-motion: reduce)').matches) document.getElementById('a').animate([{transform:'none'},{transform:'translateX(9px)'}], 900);
            document.getElementById('b').animate([{opacity:0},{opacity:1}], 900);
        </script>"#;
        let (_, quiet) = page(src, &[], true);
        assert!(quiet.moving.is_empty(), "{:?}", quiet.moving);
        let (_, r) = page(&src.replace("if (!matchMedia", "if (matchMedia"), &[], true);
        assert_eq!(r.moving.len(), 1);
        assert!(r.moving[0].1.contains("element.animate"));
    }

    /// cargo test --release script::tests::speed -- --ignored --nocapture
    #[test]
    #[ignore]
    fn prelude_speed() {
        let rt = take_runtime().unwrap();
        for k in 0..6 {
            let t = std::time::Instant::now();
            let ctx = Context::full(&rt).unwrap();
            let t1 = t.elapsed();
            ctx.with(|ctx| {
                let n = Object::new(ctx.clone()).unwrap();
                n.set("reduce", Function::new(ctx.clone(), || false).unwrap()).unwrap();
                ctx.globals().set("__n", n).unwrap();
                let m = unsafe { Module::load(ctx.clone(), prelude()) }.unwrap();
                let t2 = t.elapsed();
                let _ = m.eval();
                eprintln!("{k}: context {:.3} load {:.3} eval {:.3} ms", t1.as_secs_f64() * 1e3, (t2 - t1).as_secs_f64() * 1e3, (t.elapsed() - t2).as_secs_f64() * 1e3);
            });
            drop(ctx);
            rt.run_gc();
        }
    }

    /// cargo test --release script::tests::speed -- --ignored --nocapture
    #[test]
    #[ignore]
    fn speed() {
        for k in 0..5 {
            let t = std::time::Instant::now();
            let _ = page("<!doctype html><body><h1>T</h1><script>console.log(1, document.title)</script>", &[], false);
            eprintln!("run {k}: {:.2} ms", t.elapsed().as_secs_f64() * 1e3);
        }
    }

    #[test]
    fn reading_counts_rendered_words_and_the_visible_heading() {
        prefs();
        let doc = HtmlDocument::from_html("<!doctype html><body><h1>Big offer</h1><p>one two three</p><p style=display:none>hidden words</p><p style=visibility:hidden>gone</p>", DocumentConfig {
            font_ctx: Some(font_context()), viewport: Some(Viewport::new(390, 844, 1.0, ColorScheme::Light)), ..Default::default()
        });
        let mut doc = doc;
        doc.resolve(0.0);
        assert_eq!(reading(&doc, 844.0), (5, true));
    }
}
