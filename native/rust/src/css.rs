//! CSS through Lightning CSS: every stylesheet of a compile in one call. Entries are served from memory
//! (they are rendered templates); `@import`s are read from disk relative to the importing file. Every
//! problem comes back with its file, line and column, so findings point at the author's source.
use lightningcss::bundler::{Bundler, ResolveResult, SourceProvider};
use lightningcss::dependencies::{Dependency, DependencyOptions};
use lightningcss::stylesheet::{MinifyOptions, ParserOptions, PrinterOptions};
use lightningcss::targets::{Browsers, Targets};
use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, RwLock};

#[derive(Deserialize)]
pub struct Sheet { id: String, path: String, code: String }
#[derive(Deserialize)]
pub struct Request { sheets: Vec<Sheet>, minify: bool }

#[derive(Serialize)]
pub struct Problem { message: String, file: String, line: u32, column: u32 }
/// A `url()` in the output: `placeholder` stands in the code where the final URL goes, and `url` is
/// what the author wrote in `file`, relative to that file's folder.
#[derive(Serialize)]
pub struct Url { placeholder: String, url: String, file: String, line: u32, column: u32 }
#[derive(Serialize)]
pub struct Out { id: String, code: String, errors: Vec<Problem>, warnings: Vec<Problem>, imports: Vec<String>, urls: Vec<Url> }
#[derive(Serialize)]
pub struct Response { sheets: Vec<Out> }

/// Serves the rendered entry from memory and everything it imports from disk.
struct Provider { entry: PathBuf, code: String, files: Mutex<Vec<*mut String>>, read: Mutex<Vec<String>> }
unsafe impl Sync for Provider {}
unsafe impl Send for Provider {}
impl SourceProvider for Provider {
    type Error = std::io::Error;
    fn read<'a>(&'a self, file: &Path) -> Result<&'a str, Self::Error> {
        if file == self.entry { return Ok(&self.code); }
        let s = std::fs::read_to_string(file)?;
        self.read.lock().unwrap().push(file.display().to_string());
        let p = Box::into_raw(Box::new(s));
        self.files.lock().unwrap().push(p);
        // SAFETY: the box lives until the provider is dropped, and is never removed before.
        Ok(unsafe { &*p })
    }
    fn resolve(&self, spec: &str, from: &Path) -> Result<ResolveResult, Self::Error> {
        if spec.starts_with("http://") || spec.starts_with("https://") || spec.starts_with("//") {
            return Ok(ResolveResult::External(spec.to_string()));
        }
        Ok(from.with_file_name(spec).into())
    }
}
impl Drop for Provider {
    fn drop(&mut self) { for p in self.files.lock().unwrap().iter() { drop(unsafe { Box::from_raw(*p) }); } }
}

/// The browsers lfm's CSS must work in: modern evergreen, so nesting and the like are lowered only as
/// far as these need.
fn targets() -> Targets {
    let v = |major: u32, minor: u32| Some((major << 16) | (minor << 8));
    Targets::from(Browsers { chrome: v(100, 0), edge: v(100, 0), firefox: v(100, 0), safari: v(15, 4), ios_saf: v(15, 4), ..Default::default() })
}

fn problem<T: std::fmt::Display>(e: &lightningcss::error::Error<T>, fallback: &str) -> Problem {
    match &e.loc {
        Some(l) => Problem { message: e.kind.to_string(), file: l.filename.clone(), line: l.line + 1, column: l.column },
        None => Problem { message: e.kind.to_string(), file: fallback.to_string(), line: 1, column: 1 },
    }
}

fn one(s: Sheet, minify: bool) -> Out {
    let entry = PathBuf::from(&s.path);
    let provider = Provider { entry: entry.clone(), code: s.code, files: Mutex::new(vec![]), read: Mutex::new(vec![]) };
    // Invalid declarations are dropped by CSS; lfm reports each one instead of losing it silently.
    let warns = Arc::new(RwLock::new(Vec::new()));
    let opts = ParserOptions { filename: s.path.clone(), error_recovery: true, warnings: Some(warns.clone()), ..Default::default() };
    let mut bundler = Bundler::new(&provider, None, opts);
    let mut out = Out { id: s.id, code: String::new(), errors: vec![], warnings: vec![], imports: vec![], urls: vec![] };
    match bundler.bundle(&entry) {
        Err(e) => out.errors.push(problem(&e, &s.path)),
        Ok(mut sheet) => {
            if let Err(e) = sheet.minify(MinifyOptions { targets: targets(), ..Default::default() }) {
                out.errors.push(problem(&e, &s.path));
            }
            let deps = Some(DependencyOptions { remove_imports: false });
            match sheet.to_css(PrinterOptions { minify, targets: targets(), analyze_dependencies: deps, ..Default::default() }) {
                Ok(r) => {
                    out.code = r.code;
                    for d in r.dependencies.unwrap_or_default() {
                        if let Dependency::Url(u) = d {
                            out.urls.push(Url { placeholder: u.placeholder, url: u.url, file: u.loc.file_path, line: u.loc.start.line, column: u.loc.start.column });
                        }
                    }
                }
                Err(e) => out.errors.push(problem(&e, &s.path)),
            }
        }
    }
    out.warnings = warns.read().unwrap().iter().map(|w| problem(w, &s.path)).collect();
    out.imports = provider.read.lock().unwrap().clone();
    out
}

pub fn bundle(json: &str) -> String {
    let resp = match serde_json::from_str::<Request>(json) {
        Ok(req) => {
            let minify = req.minify;
            // Sheets are independent: one thread each, as many as the machine has.
            let sheets: Vec<Out> = std::thread::scope(|sc| {
                req.sheets.into_iter().map(|s| sc.spawn(move || one(s, minify))).collect::<Vec<_>>()
                    .into_iter().map(|h| h.join().unwrap_or_else(|_| Out { id: String::new(), code: String::new(), errors: vec![Problem { message: "Lightning CSS failed on this sheet.".into(), file: String::new(), line: 1, column: 1 }], warnings: vec![], imports: vec![], urls: vec![] })).collect()
            });
            Response { sheets }
        }
        Err(e) => Response { sheets: vec![Out { id: String::new(), code: String::new(), errors: vec![Problem { message: format!("bad request: {e}"), file: String::new(), line: 1, column: 1 }], warnings: vec![], imports: vec![], urls: vec![] }] },
    };
    serde_json::to_string(&resp).unwrap_or_else(|_| "{\"sheets\":[]}".into())
}
