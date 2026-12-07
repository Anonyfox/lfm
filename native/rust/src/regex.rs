//! Pattern matching for the copy rules (design section 13): every pattern's matches in every text, in
//! one call. A pattern list is compiled once per process and kept; one RegexSet automaton screens each
//! text, so only the patterns that match at all are run for their positions.
use crate::util::{lock, par_map, Frame};
use regex::{Regex, RegexSet, RegexSetBuilder};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::sync::{Arc, Mutex, OnceLock};

#[derive(Deserialize)]
struct Request {
    patterns: Vec<String>,
    texts: Vec<[u64; 2]>,
}

#[derive(Serialize)]
struct Response {
    /// Why each pattern does not compile; null when it does.
    errors: Vec<Option<String>>,
    /// For each text: [pattern, start, end] of every match, by pattern, then by position.
    matches: Vec<Vec<[u32; 3]>>,
}

struct Compiled {
    patterns: Vec<String>,
    /// Why each pattern does not compile; `None` when it does.
    errors: Vec<Option<String>>,
    /// The compiling patterns as one automaton, with their indices in `patterns`.
    set: RegexSet,
    index: Vec<usize>,
    /// Each pattern on its own, compiled the first time the set reports it in a text: most texts
    /// match few patterns, so most are never compiled alone.
    each: Vec<OnceLock<Regex>>,
}

/// One limit for a set and its patterns: a set that compiles guarantees each of its patterns does.
const SIZE_LIMIT: usize = 1 << 24;

fn build(p: &str) -> Result<Regex, String> { regex::RegexBuilder::new(p).size_limit(SIZE_LIMIT).build().map_err(|e| e.to_string()) }

/// A pattern list's compiled form, once per process: a caller that finds the list being compiled by
/// another thread waits for that result instead of compiling it again.
fn compile(patterns: &[String]) -> Arc<Compiled> {
    type Cell = Arc<OnceLock<Arc<Compiled>>>;
    static CACHE: OnceLock<Mutex<HashMap<Vec<String>, Cell>>> = OnceLock::new();
    let cell = lock(CACHE.get_or_init(Default::default)).entry(patterns.to_vec()).or_default().clone();
    cell.get_or_init(|| Arc::new(build_set(patterns))).clone()
}

fn build_set(patterns: &[String]) -> Compiled {
    let each: Vec<OnceLock<Regex>> = patterns.iter().map(|_| OnceLock::new()).collect();
    match RegexSetBuilder::new(patterns).size_limit(SIZE_LIMIT).build() {
        Ok(set) => Compiled { patterns: patterns.to_vec(), errors: vec![None; patterns.len()], set, index: (0..patterns.len()).collect(), each },
        Err(_) => {
            // Some pattern does not compile: each is tried, to say which and why.
            let built: Vec<Result<Regex, String>> = patterns.iter().map(|p| build(p)).collect();
            let index: Vec<usize> = (0..patterns.len()).filter(|&i| built[i].is_ok()).collect();
            let set = RegexSetBuilder::new(index.iter().map(|&i| patterns[i].as_str()))
                .size_limit(SIZE_LIMIT)
                .build()
                .unwrap_or_else(|_| RegexSet::empty());
            let errors = built
                .into_iter()
                .enumerate()
                .map(|(i, r)| match r {
                    Ok(re) => {
                        let _ = each[i].set(re);
                        None
                    }
                    Err(e) => Some(e),
                })
                .collect();
            Compiled { patterns: patterns.to_vec(), errors, set, index, each }
        }
    }
}

pub fn scan(frame: &Frame) -> Result<Vec<u8>, String> {
    let req: Request = serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    let c = compile(&req.patterns);
    let texts = req.texts.iter().map(|&b| frame.text(b)).collect::<Result<Vec<_>, _>>()?;
    let one = |t: &&str| -> Vec<[u32; 3]> {
        let mut out = Vec::new();
        for k in c.set.matches(t).iter() {
            let i = c.index[k];
            // The set compiled with this pattern under the same limit, so it compiles alone.
            let re = c.each[i].get_or_init(|| build(&c.patterns[i]).expect("a pattern of a compiled set compiles"));
            for m in re.find_iter(t) {
                out.push([i as u32, m.start() as u32, m.end() as u32]);
            }
        }
        out
    };
    let matches = if texts.len() > 64 { par_map(&texts, one, |_, _| Vec::new()) } else { texts.iter().map(one).collect() };
    let errors = c.errors.clone();
    crate::util::answer(&Response { errors, matches })
}

#[cfg(test)]
mod tests {
    #[test]
    fn unicode_classes_case_folding_and_errors() {
        let c = super::compile(&["(?i)\\bunlock your potential\\b".into(), "\\p{L}+lich".into(), "(".into()]);
        assert!(c.errors[2].is_some());
        let found: Vec<_> = c.set.matches("Freundlich und sachlich").iter().map(|k| c.index[k]).collect();
        assert_eq!(found, vec![1]);
    }
}

#[cfg(test)]
mod cold {
    /// LFM_PATTERNS=file cargo test --release regex::cold -- --ignored --nocapture
    #[test]
    #[ignore]
    fn compile_costs() {
        let file = std::env::var("LFM_PATTERNS").unwrap();
        let pats: Vec<String> = std::fs::read_to_string(file).unwrap().lines().map(String::from).collect();
        let plain: Vec<String> = pats.iter().map(|p| p.replacen("(?i)", "", 1)).collect();
        for (name, ps) in [("with (?i)", &pats), ("plain", &plain)] {
            let t = std::time::Instant::now();
            let _set = regex::RegexSet::new(ps.iter()).unwrap();
            let set_ms = t.elapsed().as_secs_f64() * 1e3;
            let t = std::time::Instant::now();
            let each: Vec<_> = ps.iter().map(|p| regex::Regex::new(p).unwrap()).collect();
            let each_ms = t.elapsed().as_secs_f64() * 1e3;
            let mut worst: Vec<(f64, &String)> = ps
                .iter()
                .map(|p| {
                    let t = std::time::Instant::now();
                    let _ = regex::Regex::new(p);
                    (t.elapsed().as_secs_f64() * 1e3, p)
                })
                .collect();
            worst.sort_by(|a, b| b.0.partial_cmp(&a.0).unwrap());
            eprintln!("{name}: set {set_ms:.2} ms, each {each_ms:.2} ms ({} patterns)", each.len());
            for (ms, p) in worst.iter().take(4) {
                eprintln!("   {ms:.2} ms  {}", &p[..p.len().min(90)]);
            }
        }
    }
}
