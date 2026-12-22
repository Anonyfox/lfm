//! A sheet and the files it `@import`s as one sheet, put together as Lightning CSS's own bundler
//! does it: the same order, wrapping, conditions and errors (CSS modules left out; the tests hold
//! the two together). Unlike it, a text is parsed once per compile: the pages of a site import the
//! same few files, often each its own copy.
use super::{problem, Problem, Provider, Target};
use crate::util::lock;
use lightningcss::bundler::BundleErrorKind;
use lightningcss::media_query::MediaList;
use lightningcss::rules::layer::{LayerBlockRule, LayerName};
use lightningcss::rules::media::MediaRule;
use lightningcss::rules::supports::{SupportsCondition, SupportsRule};
use lightningcss::rules::{CssRule, CssRuleList, Location};
use lightningcss::stylesheet::{ParserOptions, StyleSheet};
use lightningcss::values::string::CowArcStr;
use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, OnceLock, RwLock};

/// A text's rules and licence comments, with the parser's warnings; they name no file, since several files may have the text.
#[derive(Clone)]
struct Parsed<'c> { sheet: Result<(Vec<CssRule<'c>>, Vec<CowArcStr<'c>>), Problem>, warnings: Vec<Problem> }

fn parse(code: &str, place: u32) -> Parsed<'_> {
    // Invalid declarations are dropped by CSS; lfm reports each one instead of losing it silently.
    let warns = Arc::new(RwLock::new(Vec::new()));
    let options = ParserOptions { source_index: place, error_recovery: true, warnings: Some(warns.clone()), ..Default::default() };
    let sheet = StyleSheet::parse(code, options).map(|s| (s.rules.0, s.license_comments)).map_err(|e| problem(&e, ""));
    let warnings = warns.read().unwrap_or_else(|e| e.into_inner()).iter().map(|w| problem(w, "")).collect();
    Parsed { sheet, warnings }
}

/// An imported text parsed once, by its place in the bundle.
type Memo<'c> = HashMap<(u32, &'c str), Arc<OnceLock<Parsed<'c>>>>;

/// The imported texts parsed so far. A rule knows its file by the file's place in the bundle, so
/// the place is part of the key; pages built alike import a file at the same place.
#[derive(Default)]
pub struct Parses<'c>(Mutex<Memo<'c>>);

/// How a file is imported: what its rules are wrapped in.
struct Import<'c> { layer: Option<Option<LayerName<'c>>>, supports: Option<SupportsCondition<'c>>, media: MediaList<'c>, loc: Location }

enum Dependency { File(usize), External(String) }

/// `parent` is the file and the import in it whose place the rules take.
struct File<'c> { name: String, import: Import<'c>, rules: Vec<CssRule<'c>>, dependencies: Vec<Dependency>, parent: (usize, usize) }

struct Bundler<'c, 'b> {
    provider: &'b Provider<'c>,
    parses: &'b Parses<'c>,
    files: Vec<File<'c>>,
    places: HashMap<PathBuf, usize>,
    comments: Vec<Vec<CowArcStr<'c>>>,
    warnings: Vec<Problem>,
}

/// The sheet `entry` with all it imports, and the warnings of every file read.
pub fn bundle<'c>(entry: &Path, provider: &Provider<'c>, parses: &Parses<'c>) -> (Result<StyleSheet<'c>, Problem>, Vec<Problem>) {
    let mut b = Bundler { provider, parses, files: vec![], places: HashMap::new(), comments: vec![], warnings: vec![] };
    let top = Import { layer: None, supports: None, media: MediaList::new(), loc: Location { source_index: 0, line: 0, column: 0 } };
    let sheet = b.load(entry, top).and_then(|_| {
        b.order(0, &mut HashSet::new());
        let mut rules = Vec::new();
        b.inline(0, &mut rules)?;
        let sources = b.files.iter().map(|f| f.name.clone()).collect();
        let mut sheet = StyleSheet::new(sources, CssRuleList(rules), ParserOptions::default());
        sheet.license_comments = b.comments.drain(..).flatten().collect();
        Ok(sheet)
    });
    (sheet, b.warnings)
}

impl<'c> Bundler<'c, '_> {
    fn problem(&self, message: String, loc: Location) -> Problem {
        Problem { message, file: self.files[loc.source_index as usize].name.clone(), line: loc.line + 1, column: loc.column }
    }
    fn refuse(&self, kind: BundleErrorKind<'_, std::io::Error>, loc: Location) -> Problem { self.problem(kind.to_string(), loc) }

    /// The place of a file in the bundle, read and parsed with all it imports the first time.
    fn load(&mut self, path: &Path, import: Import<'c>) -> Result<usize, Problem> {
        if let Some(&place) = self.places.get(path) { return self.again(place, import).map(|()| place); }
        let place = self.files.len();
        let name = path.to_string_lossy().into_owned();
        self.places.insert(path.to_owned(), place);
        self.files.push(File { name: name.clone(), import, rules: vec![], dependencies: vec![], parent: (0, 0) });
        self.comments.push(vec![]);
        let loc = self.files[place].import.loc;
        let code = self.provider.read(path).map_err(|e| {
            if loc.column == 0 { Problem { message: e, file: name.clone(), line: 1, column: 1 } } else { self.problem(e, loc) }
        })?;
        let named = |p: &Problem| Problem { file: name.clone(), ..p.clone() };
        // Every entry is a text of its own; only what is imported can come again.
        let parsed = if place == 0 { parse(code, 0) } else {
            let cell = lock(&self.parses.0).entry((place as u32, code)).or_default().clone();
            cell.get_or_init(|| parse(code, place as u32)).clone()
        };
        self.warnings.extend(parsed.warnings.iter().map(named));
        let (mut rules, comments) = parsed.sheet.map_err(|e| named(&e))?;
        self.comments[place] = comments;
        let mut dependencies = Vec::new();
        // Every import is followed even after one failed: a file the caller has yet to hand over is
        // then asked for together with the others.
        let mut failed = None;
        for rule in &mut rules {
            match rule {
                CssRule::LayerStatement(statement) => {
                    if let Some(Some(parent)) = &self.files[place].import.layer {
                        for name in &mut statement.names { name.0.insert_many(0, parent.0.iter().cloned()); }
                    }
                }
                CssRule::Import(import) => match self.follow(path, place, import) {
                    Ok(d) => dependencies.push(d),
                    Err(e) => { failed.get_or_insert(e); }
                },
                _ => {}
            }
        }
        if let Some(e) = failed { return Err(e); }
        let file = &mut self.files[place];
        file.rules = rules;
        file.dependencies = dependencies;
        Ok(place)
    }

    /// An `@import` in the file at `place`: its conditions and layer within the file's own.
    fn follow(&mut self, path: &Path, place: usize, import: &lightningcss::rules::import::ImportRule<'c>) -> Result<Dependency, Problem> {
        let outer = &self.files[place].import;
        let mut media = outer.media.clone();
        media.and(&import.media).map_err(|()| self.refuse(BundleErrorKind::UnsupportedMediaBooleanLogic, import.loc))?;
        let layer = match (&outer.layer, &import.layer) {
            (Some(None), Some(_)) | (Some(_), Some(None)) => return Err(self.refuse(BundleErrorKind::UnsupportedLayerCombination, import.loc)),
            (Some(Some(a)), Some(Some(b))) => {
                let mut name = a.clone();
                name.0.extend(b.0.iter().cloned());
                Some(Some(name))
            }
            (Some(Some(a)), None) => Some(Some(a.clone())),
            _ => import.layer.clone(),
        };
        let supports = match (outer.supports.clone(), &import.supports) {
            (Some(mut a), Some(b)) => { a.and(b); Some(a) }
            (a, b) => a.or_else(|| b.clone()),
        };
        match self.provider.resolve(&import.url, path).map_err(|e| self.problem(e, import.loc))? {
            Target::External(url) => Ok(Dependency::External(url)),
            Target::File(file) => self.load(&file, Import { layer, supports, media, loc: import.loc }).map(Dependency::File),
        }
    }

    /// A file imported again applies where either import does.
    fn again(&mut self, place: usize, import: Import<'c>) -> Result<(), Problem> {
        let seen = &self.files[place].import;
        // Conditions of two kinds would need the file's rules twice; so would two layers.
        if (!import.media.media_queries.is_empty() && seen.supports.is_some()) || (!seen.media.media_queries.is_empty() && import.supports.is_some()) {
            return Err(self.refuse(BundleErrorKind::UnsupportedImportCondition, import.loc));
        }
        if matches!((&import.layer, &seen.layer), (Some(a), Some(b)) if a != b || a.is_none()) {
            return Err(self.refuse(BundleErrorKind::UnsupportedLayerCombination, import.loc));
        }
        let seen = &mut self.files[place].import;
        if import.media.media_queries.is_empty() { seen.media.media_queries.clear(); }
        else if !seen.media.media_queries.is_empty() { seen.media.or(&import.media); }
        match (&mut seen.supports, import.supports) {
            (Some(a), Some(b)) => a.or(&b),
            (_, None) => seen.supports = None,
            (None, Some(_)) => {}
        }
        if seen.layer.is_none() { seen.layer = import.layer; }
        Ok(())
    }

    /// Browsers evaluate every instance of an `@import`, so a file's rules go where it is imported last.
    fn order(&mut self, place: usize, visited: &mut HashSet<usize>) {
        if !visited.insert(place) { return; }
        let mut at = 0;
        for i in 0..self.files[place].dependencies.len() {
            let Dependency::File(d) = self.files[place].dependencies[i] else { continue };
            self.files[d].parent = (place, at);
            self.order(d, visited);
            at += 1;
        }
    }

    fn inline(&mut self, place: usize, out: &mut Vec<CssRule<'c>>) -> Result<(), Problem> {
        let mut rules = std::mem::take(&mut self.files[place].rules);
        let (mut imports, mut at) = (0, 0);
        let mut bundled = false;
        for rule in &mut rules {
            match rule {
                CssRule::Import(import) => {
                    match &self.files[place].dependencies[imports] {
                        &Dependency::File(d) => {
                            if self.files[d].parent == (place, at) {
                                bundled = true;
                                self.inline(d, out)?;
                            }
                            *rule = CssRule::Ignored;
                            at += 1;
                        }
                        Dependency::External(url) => {
                            if bundled {
                                let message = BundleErrorKind::<std::io::Error>::ExternalImportAfterBundledImport.to_string();
                                return Err(self.problem(message, import.loc));
                            }
                            import.url = url.clone().into();
                            out.push(std::mem::replace(rule, CssRule::Ignored));
                        }
                    }
                    imports += 1;
                }
                // The only rules that may stand before an @import; their order is kept.
                CssRule::LayerStatement(_) => out.push(std::mem::replace(rule, CssRule::Ignored)),
                CssRule::Ignored => {}
                _ => break,
            }
        }
        let import = &mut self.files[place].import;
        let loc = import.loc;
        if let Some(name) = import.layer.take() {
            rules = vec![CssRule::LayerBlock(LayerBlockRule { name, rules: CssRuleList(rules), loc })];
        }
        if !import.media.media_queries.is_empty() {
            let query = std::mem::replace(&mut import.media, MediaList::new());
            rules = vec![CssRule::Media(MediaRule { query, rules: CssRuleList(rules), loc })];
        }
        if let Some(condition) = import.supports.take() {
            rules = vec![CssRule::Supports(SupportsRule { condition, rules: CssRuleList(rules), loc })];
        }
        out.extend(rules);
        Ok(())
    }
}
