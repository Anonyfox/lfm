//! Pattern matching for the copy rules (design section 13): every pattern's matches in every text, in
//! one call. A pattern list is compiled once per process and kept; one RegexSet automaton screens each
//! text, so only the patterns that match at all are run for their positions.
//!
//! A list compiles with Unicode classes, or in ASCII mode for patterns and texts folded to ASCII
//! (`lib/lang/fold.ml`): without Unicode classes a set compiles in a fraction of the time.
use crate::util::{lock, par_map, Frame};
use regex::bytes::{Regex, RegexBuilder, RegexSet, RegexSetBuilder};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::sync::{Arc, Mutex, OnceLock};

#[derive(Deserialize)]
struct Request {
    patterns: Vec<String>,
    /// ASCII mode: classes, \b and case are ASCII's, and a pattern may match any byte.
    #[serde(default)]
    ascii: bool,
    texts: Vec<[u64; 2]>,
}

#[derive(Serialize)]
struct Response {
    /// Why each pattern does not compile; null when it does.
    errors: Vec<Option<String>>,
    /// For each text, little-endian u32s: its number of matches, then pattern, start and end of
    /// each, by pattern, then by position. Binary: a page's copy matches thousands of times, and
    /// parsing them as JSON cost more than finding them.
    matches_blob: crate::util::Blob,
}

struct Compiled {
    patterns: Vec<String>,
    ascii: bool,
    /// Why each pattern does not compile; `None` when it does.
    errors: Vec<Option<String>>,
    /// The compiling patterns as one automaton, with their indices in `patterns`.
    set: RegexSet,
    index: Vec<usize>,
    /// Each pattern on its own, compiled the first time the set reports it in a text: most texts
    /// match few patterns, so most are never compiled alone.
    each: Vec<OnceLock<Regex>>,
}

/// The text, in bytes, from which a scan is worth threads (each takes about 10 µs to start).
const PARALLEL_BYTES: usize = 1 << 18;

/// One limit for a set and its patterns: a set that compiles guarantees each of its patterns does.
const SIZE_LIMIT: usize = 1 << 24;

fn build(p: &str, ascii: bool) -> Result<Regex, String> {
    RegexBuilder::new(p).unicode(!ascii).size_limit(SIZE_LIMIT).build().map_err(|e| e.to_string())
}

fn build_many<'a>(patterns: impl IntoIterator<Item = &'a str>, ascii: bool) -> Result<RegexSet, regex::Error> {
    RegexSetBuilder::new(patterns).unicode(!ascii).size_limit(SIZE_LIMIT).build()
}

/// A pattern list's compiled form, once per process: a caller that finds the list being compiled by
/// another thread waits for that result instead of compiling it again.
fn compile(patterns: &[String], ascii: bool) -> Arc<Compiled> {
    type Cell = Arc<OnceLock<Arc<Compiled>>>;
    type Cache = HashMap<(bool, Vec<String>), Cell>;
    static CACHE: OnceLock<Mutex<Cache>> = OnceLock::new();
    let cell = lock(CACHE.get_or_init(Default::default)).entry((ascii, patterns.to_vec())).or_default().clone();
    cell.get_or_init(|| Arc::new(build_set(patterns, ascii))).clone()
}

fn build_set(patterns: &[String], ascii: bool) -> Compiled {
    let each: Vec<OnceLock<Regex>> = patterns.iter().map(|_| OnceLock::new()).collect();
    match build_many(patterns.iter().map(String::as_str), ascii) {
        Ok(set) => Compiled { patterns: patterns.to_vec(), ascii, errors: vec![None; patterns.len()], set, index: (0..patterns.len()).collect(), each },
        Err(_) => {
            // Some pattern does not compile: each is tried, to say which and why.
            let built: Vec<Result<Regex, String>> = patterns.iter().map(|p| build(p, ascii)).collect();
            let index: Vec<usize> = (0..patterns.len()).filter(|&i| built[i].is_ok()).collect();
            let set = build_many(index.iter().map(|&i| patterns[i].as_str()), ascii).unwrap_or_else(|_| RegexSet::empty());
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
            Compiled { patterns: patterns.to_vec(), ascii, errors, set, index, each }
        }
    }
}

pub fn scan(frame: &Frame) -> Result<Vec<u8>, String> {
    let req: Request = serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    let c = compile(&req.patterns, req.ascii);
    let texts = req.texts.iter().map(|&b| frame.text(b)).collect::<Result<Vec<_>, _>>()?;
    let one = |t: &&str| -> Vec<[u32; 3]> {
        let t = t.as_bytes();
        let mut out = Vec::new();
        for k in c.set.matches(t).iter() {
            let i = c.index[k];
            // The set compiled with this pattern under the same limit, so it compiles alone.
            let re = c.each[i].get_or_init(|| build(&c.patterns[i], c.ascii).expect("a pattern of a compiled set compiles"));
            for m in re.find_iter(t) {
                out.push([i as u32, m.start() as u32, m.end() as u32]);
            }
        }
        out
    };
    // Threads by the work, not the number of texts: a page's copy is a few kilobytes in many short
    // texts, scanned in less time than threads take to start, and pages are checked on several
    // domains at once already. A corpus is scanned in parallel.
    let bytes: usize = texts.iter().map(|t| t.len()).sum();
    let matches = if bytes >= PARALLEL_BYTES { par_map(&texts, one, |_, _| Vec::new()) } else { texts.iter().map(one).collect() };
    let errors = c.errors.clone();
    let mut blob = Vec::with_capacity(4 * (texts.len() + 3 * matches.iter().map(Vec::len).sum::<usize>()));
    for ms in &matches {
        blob.extend_from_slice(&(ms.len() as u32).to_le_bytes());
        for m in ms { for v in m { blob.extend_from_slice(&v.to_le_bytes()); } }
    }
    let mut w = crate::util::Writer::default();
    let matches_blob = w.place(blob.len());
    w.finish(&Response { errors, matches_blob }, std::iter::once(blob.as_slice()))
}

#[cfg(test)]
mod tests {
    #[test]
    fn unicode_classes_case_folding_and_errors() {
        let c = super::compile(&["(?i)\\bunlock your potential\\b".into(), "\\p{L}+lich".into(), "(".into()], false);
        assert!(c.errors[2].is_some());
        let found: Vec<_> = c.set.matches("Freundlich und sachlich".as_bytes()).iter().map(|k| c.index[k]).collect();
        assert_eq!(found, vec![1]);
    }

    #[test]
    fn ascii_mode_matches_bytes_and_refuses_unicode_classes() {
        let c = super::compile(&["[^a-z]x".into(), "\\p{L}".into()], true);
        assert!(c.errors[0].is_none() && c.errors[1].is_some());
        let found: Vec<_> = c.set.matches(b"\x01x").iter().map(|k| c.index[k]).collect();
        assert_eq!(found, vec![0]);
    }
}
