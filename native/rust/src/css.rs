//! CSS through Lightning CSS: every stylesheet of a compile in one call. Entries are served from memory
//! (they are rendered templates); `@import`s are read from disk relative to the importing file. Every
//! problem comes back with its file, line and column, so findings point at the author's source.
use lightningcss::bundler::{Bundler, ResolveResult, SourceProvider};
use lightningcss::dependencies::{Dependency, DependencyOptions};
use lightningcss::stylesheet::{MinifyOptions, ParserOptions, PrinterOptions};
use lightningcss::targets::{Browsers, Targets};
use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};
use crate::util::{lock, par_map, Blob, Frame, Writer};
use std::sync::{Arc, Mutex, RwLock};

#[derive(Deserialize)]
pub struct SheetIn { path: String, code_blob: Blob }
pub struct Sheet<'a> { path: String, code: &'a str }
#[derive(Deserialize)]
pub struct Request { sheets: Vec<SheetIn>, minify: bool, root: String }

#[derive(Serialize)]
pub struct Problem { message: String, file: String, line: u32, column: u32 }
/// A `url()` in the output: `placeholder` stands in the code where the final URL goes, and `url` is
/// what the author wrote in `file`, relative to that file's folder.
#[derive(Serialize)]
pub struct Url { placeholder: String, url: String, file: String, line: u32, column: u32 }
#[derive(Serialize)]
pub struct Out { #[serde(skip)] code: String, code_blob: Blob, errors: Vec<Problem>, warnings: Vec<Problem>, urls: Vec<Url> }
#[derive(Serialize)]
pub struct Response { sheets: Vec<Out> }

/// Serves the rendered entry from memory and everything it imports from disk, inside `root` only.
/// `real_root`: where `root` leads once its symlinks are followed, resolved once per call.
struct Provider<'c> { entry: PathBuf, code: &'c str, root: PathBuf, real_root: Option<PathBuf>, files: Mutex<Vec<Box<str>>> }

/// `.` dropped and `..` resolved by the path alone: `a/./b.css` and `a/b.css` are one file to the
/// bundler, so it is bundled once.
fn normalize(p: &Path) -> PathBuf {
    use std::path::Component::*;
    let mut out = PathBuf::new();
    for c in p.components() {
        match c {
            CurDir => {}
            ParentDir => { out.pop(); }
            c => out.push(c.as_os_str()),
        }
    }
    out
}
impl<'c> SourceProvider for Provider<'c> {
    type Error = std::io::Error;
    fn read<'a>(&'a self, file: &Path) -> Result<&'a str, Self::Error> {
        if file == self.entry { return Ok(self.code); }
        let s: Box<str> = std::fs::read_to_string(file)?.into_boxed_str();
        let p: *const str = &*s;
        lock(&self.files).push(s);
        // SAFETY: the boxed str's heap memory never moves when the Vec grows, and every box lives
        // until the provider is dropped, so the reference stays valid for the borrow `'a`.
        Ok(unsafe { &*p })
    }
    fn resolve(&self, spec: &str, from: &Path) -> Result<ResolveResult, Self::Error> {
        if spec.starts_with("http://") || spec.starts_with("https://") || spec.starts_with("//") {
            return Ok(ResolveResult::External(spec.to_string()));
        }
        if spec.starts_with('/') {
            return Err(std::io::Error::new(std::io::ErrorKind::InvalidInput,
                format!("@import \"{spec}\" starts at the filesystem root; write it relative to this file")));
        }
        let p = normalize(&from.with_file_name(spec));
        // Inside the site, by its path and, for a file that exists, by where its symlinks lead.
        let real_inside = match (p.canonicalize(), &self.real_root) {
            (Ok(real), Some(root)) => real.starts_with(root),
            _ => true,
        };
        if !p.starts_with(&self.root) || !real_inside {
            return Err(std::io::Error::new(std::io::ErrorKind::InvalidInput,
                format!("@import \"{spec}\" leads outside the site; keep stylesheets inside it")));
        }
        Ok(p.into())
    }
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

fn one(s: &Sheet<'_>, minify: bool, root: &Path, real_root: Option<&Path>) -> Out {
    let entry = normalize(Path::new(&s.path));
    let provider = Provider { entry: entry.clone(), code: s.code, root: normalize(root), real_root: real_root.map(Path::to_path_buf), files: Mutex::new(vec![]) };
    // Invalid declarations are dropped by CSS; lfm reports each one instead of losing it silently.
    let warns = Arc::new(RwLock::new(Vec::new()));
    let opts = ParserOptions { filename: s.path.clone(), error_recovery: true, warnings: Some(warns.clone()), ..Default::default() };
    let mut bundler = Bundler::new(&provider, None, opts);
    let mut out = Out { code: String::new(), code_blob: [0, 0], errors: vec![], warnings: vec![], urls: vec![] };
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
    out.warnings = warns.read().unwrap_or_else(|e| e.into_inner()).iter().map(|w| problem(w, &s.path)).collect();
    out
}

pub fn bundle(frame: &Frame) -> Result<Vec<u8>, String> {
    let req: Request = serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    let minify = req.minify;
    let root = PathBuf::from(&req.root);
    let real_root = root.canonicalize().ok();
    let sheets = req.sheets.into_iter()
        .map(|s| Ok(Sheet { code: frame.text(s.code_blob)?, path: s.path }))
        .collect::<Result<Vec<_>, String>>()?;
    // Sheets are independent: as many at once as the machine has cores, answers in request order.
    let mut sheets = par_map(&sheets, |s| one(s, minify, &root, real_root.as_deref()), |s, m| Out {
        code: String::new(), code_blob: [0, 0],
        errors: vec![Problem { message: format!("Lightning CSS failed on this sheet: {m}"), file: s.path.clone(), line: 1, column: 1 }],
        warnings: vec![], urls: vec![],
    });
    // Code goes into the blob area as it is.
    let mut w = Writer::default();
    for o in &mut sheets { o.code_blob = w.place(o.code.len()); }
    let response = Response { sheets };
    w.finish(&response, response.sheets.iter().map(|o| o.code.as_bytes()))
}

#[cfg(test)]
mod tests {
    use super::normalize;
    use std::path::Path;

    #[test]
    fn normalize_resolves_dots_by_the_path_alone() {
        assert_eq!(normalize(Path::new("/s/a/./b/../c.css")), Path::new("/s/a/c.css"));
        assert_eq!(normalize(Path::new("/s/../../x.css")), Path::new("/x.css"));
        assert_eq!(normalize(Path::new("a/./b.css")), normalize(Path::new("a/b.css")));
    }
}
