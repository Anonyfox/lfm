//! Pattern matching for the copy rules (design section 13): every pattern's matches in every text, in
//! one call. A pattern list is compiled once per process and kept; one RegexSet automaton screens each
//! text, so only the patterns that match at all are run for their positions.
use crate::util::{lock, par_map, Frame};
use regex::{Regex, RegexSet};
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
    /// Each pattern, or why it does not compile.
    each: Vec<Result<Regex, String>>,
    /// The compiling patterns as one automaton, with their indices in `each`.
    set: RegexSet,
    index: Vec<usize>,
}

fn compile(patterns: &[String]) -> Arc<Compiled> {
    static CACHE: OnceLock<Mutex<HashMap<Vec<String>, Arc<Compiled>>>> = OnceLock::new();
    let cache = CACHE.get_or_init(Default::default);
    if let Some(c) = lock(cache).get(patterns) {
        return c.clone();
    }
    // Patterns as long as the rules' are; a project regex past this is refused, not compiled.
    let build = |p: &str| regex::RegexBuilder::new(p).size_limit(1 << 22).build().map_err(|e| e.to_string());
    let each: Vec<Result<Regex, String>> = patterns.iter().map(|p| build(p)).collect();
    let index: Vec<usize> = (0..patterns.len()).filter(|&i| each[i].is_ok()).collect();
    let set = RegexSet::new(index.iter().map(|&i| patterns[i].as_str())).unwrap_or_else(|_| RegexSet::empty());
    let c = Arc::new(Compiled { each, set, index });
    lock(cache).insert(patterns.to_vec(), c.clone());
    c
}

pub fn scan(frame: &Frame) -> Result<Vec<u8>, String> {
    let req: Request = serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    let c = compile(&req.patterns);
    let texts = req.texts.iter().map(|&b| frame.text(b)).collect::<Result<Vec<_>, _>>()?;
    let one = |t: &&str| -> Vec<[u32; 3]> {
        let mut out = Vec::new();
        for k in c.set.matches(t).iter() {
            let i = c.index[k];
            if let Ok(re) = &c.each[i] {
                for m in re.find_iter(t) {
                    out.push([i as u32, m.start() as u32, m.end() as u32]);
                }
            }
        }
        out
    };
    let matches = if texts.len() > 64 { par_map(&texts, one, |_, _| Vec::new()) } else { texts.iter().map(one).collect() };
    let errors = c.each.iter().map(|r| r.as_ref().err().cloned()).collect();
    crate::util::answer(&Response { errors, matches })
}

#[cfg(test)]
mod tests {
    #[test]
    fn unicode_classes_case_folding_and_errors() {
        let c = super::compile(&["(?i)\\bunlock your potential\\b".into(), "\\p{L}+lich".into(), "(".into()]);
        assert!(c.each[2].is_err());
        let found: Vec<_> = c.set.matches("Freundlich und sachlich").iter().map(|k| c.index[k]).collect();
        assert_eq!(found, vec![1]);
    }
}
