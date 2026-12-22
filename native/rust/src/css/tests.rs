//! Tests of css.rs, kept apart from its code so editing them changes no archive key.
use super::*;
use crate::resource::Resources;
use lightningcss::bundler::{Bundler, ResolveResult, SourceProvider};
use lightningcss::stylesheet::ParserOptions;
use std::collections::HashMap;
use std::sync::{Arc, RwLock};

#[test]
fn normalize_resolves_dots_by_the_path_alone() {
    assert_eq!(normalize(Path::new("/s/a/./b/../c.css")), Path::new("/s/a/c.css"));
    assert_eq!(normalize(Path::new("/s/../../x.css")), Path::new("/x.css"));
    assert_eq!(normalize(Path::new("a/./b.css")), normalize(Path::new("a/b.css")));
}

/// A site of these files as the caller hands them over.
fn site(files: &[(&str, &str)]) -> Resources {
    let mut blobs = Vec::new();
    let inputs = files.iter().map(|(name, text)| {
        let blob = [blobs.len() as u64, text.len() as u64];
        blobs.extend_from_slice(text.as_bytes());
        (PathBuf::from(format!("/s/{name}")), serde_json::json!({ "data": blob }))
    }).collect::<HashMap<_, _>>();
    let mut frame = 0u64.to_le_bytes().to_vec();
    frame.extend(blobs);
    let inputs = serde_json::from_value(serde_json::to_value(inputs).unwrap()).unwrap();
    Resources::new(inputs, &crate::util::Frame::parse(&frame).unwrap()).unwrap()
}

/// Lightning CSS's own bundler over the same files, with lfm's options: what [bundle] must equal.
struct Files<'a>(&'a Resources);
impl SourceProvider for Files<'_> {
    type Error = std::io::Error;
    fn read<'a>(&'a self, file: &Path) -> Result<&'a str, Self::Error> {
        self.0.get(file).map(|b| std::str::from_utf8(b).unwrap()).ok_or_else(|| std::io::Error::from_raw_os_error(libc::ENOENT))
    }
    fn resolve(&self, spec: &str, from: &Path) -> Result<ResolveResult, Self::Error> {
        if spec.starts_with("https://") { return Ok(ResolveResult::External(spec.into())); }
        Ok(normalize(&from.with_file_name(spec)).into())
    }
}

fn theirs(files: &Resources, entry: &str) -> (String, Vec<Problem>, Vec<Problem>) {
    let provider = Files(files);
    let warns = Arc::new(RwLock::new(Vec::new()));
    let options = ParserOptions { filename: entry.into(), error_recovery: true, warnings: Some(warns.clone()), ..Default::default() };
    let mut bundler = Bundler::new(&provider, None, options);
    // It follows a file's imports in parallel: of two that cannot stand together it blames the one
    // that comes second in time. On one thread that is the second one written, which lfm blames.
    let alone = rayon::ThreadPoolBuilder::new().num_threads(1).build().unwrap();
    let (code, errors) = match alone.install(|| bundler.bundle(Path::new(entry))) {
        Err(e) => (String::new(), vec![problem(&e, entry)]),
        Ok(mut sheet) => {
            sheet.minify(MinifyOptions { targets: targets(), ..Default::default() }).unwrap();
            let deps = Some(DependencyOptions { remove_imports: false });
            (sheet.to_css(PrinterOptions { minify: true, targets: targets(), analyze_dependencies: deps, ..Default::default() }).unwrap().code, vec![])
        }
    };
    let warnings = warns.read().unwrap().iter().map(|w| problem(w, entry)).collect();
    (code, errors, warnings)
}

#[test]
fn a_bundle_is_the_one_lightning_css_makes() {
    let shared = "/*! mine */ @layer reset, theme; .a { color: red; background: url(img/a.png) } .a { colr: 1 } @media (width > 40em) { .a { margin: 0 auto } }";
    let cases: &[&[(&str, &str)]] = &[
        &[("m.css", "@import 'a.css'; .m { color: blue }"), ("a.css", shared)],
        // One file twice: it stands where it is imported last, under either import's conditions.
        &[("m.css", "@import 'a.css' print; @import 'b.css'; @import 'a.css' screen; .m{top:0}"), ("a.css", shared), ("b.css", ".b{left:0}")],
        &[("m.css", "@import 'a.css' print; @import 'a.css'; .m{top:0}"), ("a.css", shared)],
        &[("m.css", "@import 'a.css' supports(display: grid); @import 'a.css' supports(display: flex);"), ("a.css", shared)],
        &[("m.css", "@import 'a.css' supports(display: grid); @import 'a.css';"), ("a.css", shared)],
        // Layers and conditions within others'.
        &[("m.css", "@layer z; @import 'a.css' layer(one) supports(display: grid) screen;"), ("a.css", "@layer x, y; @import 'b.css' layer(two) (width > 10em); .a{top:0}"), ("b.css", shared)],
        &[("m.css", "@import 'a.css' layer; .m{top:0}"), ("a.css", ".a{top:0}")],
        &[("m.css", "@import 'a.css' layer(one);"), ("a.css", "@import 'b.css';"), ("b.css", shared)],
        // Imports in a circle, from another folder, and of another site.
        &[("m.css", "@import 'a.css'; .m{top:0}"), ("a.css", "@import 'm.css'; .a{left:0}")],
        &[("m.css", "@import 'd/a.css'; .m{top:0}"), ("d/a.css", "@import '../b.css'; .a{background:url(a.png)}"), ("b.css", shared)],
        &[("m.css", "@import 'https://x.dev/x.css'; @import 'a.css'; .m{top:0}"), ("a.css", shared)],
        // Refused.
        &[("m.css", ".x{top:0}\n"), ("a.css", "")],
        &[("m.css", "\n  @import 'gone.css';")],
        &[("m.css", "@import 'a.css' print; @import 'a.css' supports(display: grid);"), ("a.css", shared)],
        &[("m.css", "@import 'a.css' layer(one); @import 'a.css' layer(two);"), ("a.css", shared)],
        &[("m.css", "@import 'a.css' layer; @import 'a.css' layer;"), ("a.css", shared)],
        &[("m.css", "@import 'a.css' layer;"), ("a.css", "@import 'b.css' layer(x);"), ("b.css", "")],
        &[("m.css", "@import 'a.css' layer(x);"), ("a.css", "@import 'b.css' layer;"), ("b.css", "")],
        &[("m.css", "@import 'a.css'; @import 'https://x.dev/x.css';"), ("a.css", shared)],
        &[("m.css", "@import 'a.css' not print;"), ("a.css", "@import 'b.css' not screen;"), ("b.css", shared)],
    ];
    for files in cases {
        let all = site(files);
        // One set of parses for several bundles of the same files, as the pages of a site share it.
        let parses = bundle::Parses::default();
        for _ in 0..2 {
            let entry = "/s/m.css";
            let sheet = Sheet { path: entry.into(), code: files[0].1 };
            let ours = one(&sheet, true, Path::new("/s"), &all, &parses);
            let missing = files[0].1.contains("gone");
            let (code, errors, warnings) = theirs(&all, entry);
            assert_eq!((&ours.errors, &ours.warnings), (&errors, &warnings), "{files:?}");
            if !missing { assert_eq!(ours.code, code, "{files:?}"); }
        }
    }
}

#[test]
fn every_missing_import_is_asked_for_at_once() {
    let files = site(&[("a.css", "@import 'c.css'; @import 'd.css';")]);
    let sheet = Sheet { path: "/s/m.css".into(), code: "@import 'a.css'; @import 'b.css';" };
    one(&sheet, true, Path::new("/s"), &files, &bundle::Parses::default());
    assert_eq!(files.pending().unwrap(), serde_json::json!({ "need": ["/s/b.css", "/s/c.css", "/s/d.css"] }));
}
