//! Predictability for copy.machine (design section 13): how many bits each paragraph of a window costs
//! under an adaptive byte context model, alone and primed with its language's reference texts.
//!
//! The model interpolates orders 0 to 5 with Witten-Bell weights: a context that has seen `t` bytes,
//! `u` of them distinct, gives a byte it has seen `n` times the probability `(n + u·p') / (t + u)`,
//! where `p'` is the next shorter context's estimate and 1/256 lies below order 0. Counts grow as the
//! window is read, so the window predicts itself. The references' counts are made when lfm is built
//! (`build.rs`) and added to the window's: the window is read once, and every byte is scored alone and
//! after each reference in the same pass.
use crate::predict_counts::{self, context, symbol, Each, Seen, ORDER, REFS};
use crate::util::{par_map, Frame};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::hash::{BuildHasherDefault, Hasher};
use std::sync::OnceLock;

include!(concat!(env!("OUT_DIR"), "/references.rs"));

/// Keys are exact packings, so one multiplication spreads them over the table.
#[derive(Default)]
struct Mix(u64);

impl Hasher for Mix {
    fn finish(&self) -> u64 { self.0 }
    fn write(&mut self, _: &[u8]) { unreachable!("keys are u64") }
    fn write_u64(&mut self, k: u64) { self.0 = (k ^ (k >> 29)).wrapping_mul(0x9E37_79B9_7F4A_7C15) }
}

type Map<V> = HashMap<u64, V, BuildHasherDefault<Mix>>;

/// The frozen counts of a language's reference texts, side by side, so one lookup serves them all.
#[derive(Default)]
struct Set {
    seen: Map<Seen>,
    each: Map<Each>,
    /// How many reference texts it holds.
    refs: usize,
}

impl Set {
    /// Counts encoded by `predict_counts::encode`, in tables sized exactly.
    fn decode(data: &[u8]) -> Set {
        let (contexts, pairs) = predict_counts::sizes(data);
        let mut seen = Map::with_capacity_and_hasher(contexts, Default::default());
        let mut each = Map::with_capacity_and_hasher(pairs, Default::default());
        let refs = predict_counts::decode(data, |k, v| { seen.insert(k, v); }, |k, v| { each.insert(k, v); });
        Set { seen, each, refs }
    }
}

/// A language's reference counts, decoded on its first use in a process.
fn references(lang: &str) -> Option<&'static Set> {
    static SETS: OnceLock<Vec<OnceLock<Set>>> = OnceLock::new();
    let sets = SETS.get_or_init(|| REFERENCES.iter().map(|_| OnceLock::new()).collect());
    let i = REFERENCES.iter().position(|(l, _)| *l == lang)?;
    Some(sets[i].get_or_init(|| Set::decode(REFERENCES[i].1)))
}

/// A context of the window, or a byte after one: what the window has counted there, and what the
/// references know of it, looked up the first time reading asks.
#[derive(Clone, Copy, Default)]
struct Node {
    /// Bytes read after this context.
    seen: u32,
    /// Per model, the distinct bytes read after it that the model did not already know there.
    distinct: [u32; REFS + 1],
    /// How often this node's newest byte followed its parent context.
    count: u32,
    /// Whether the references were asked about this context, and about this byte after its parent.
    asked_context: bool,
    asked_pair: bool,
    /// The references' counts of this context, when they have seen it.
    refs_seen: Option<Seen>,
    /// The references' counts of this byte after its parent context.
    refs_count: Each,
}

/// Reads `text` once and hands `estimate` each byte's probability, as the model gave it before the
/// byte was read: `[model]`, model 0 alone, then each of the `refs` texts of the set.
fn read(text: &[u8], set: &Set, refs: usize, mut estimate: impl FnMut(&[f64; REFS + 1])) {
    let models = refs + 1;
    // The window's contexts as a tree: a context of order k + 1 is reached from the context of its
    // k older bytes by its newest byte, so one lookup per order finds the byte's count in the
    // current context and the next byte's context at once. A context recurs often in a window, and
    // what the references know of it is asked once per node, not at every byte.
    let room = text.len() * (ORDER + 1);
    let mut nodes: Vec<Node> = Vec::with_capacity(room + 1);
    nodes.push(Node::default());
    let mut next: Map<u32> = Map::with_capacity_and_hasher(room, Default::default());
    // The current contexts, by order: the root, then each longer one as far as the text goes.
    let mut at = [0u32; ORDER + 2];
    let mut last = 0u64;
    for (i, &b) in text.iter().enumerate() {
        let mut p = [1.0 / 256.0; REFS + 1];
        // From order 0 up, each order refines the shorter one's estimate while any model has seen the
        // context (a longer one is then unseen too), and the window learns the byte in that context
        // right after: no shorter or longer context reads what one order learns.
        let mut estimating = true;
        let mut after = [0u32; ORDER + 2];
        for order in 0..=ORDER.min(i) {
            let node = at[order] as usize;
            let fresh = nodes.len() as u32;
            let child = *next.entry(((node as u64) << 8) | b as u64).or_insert(fresh);
            if child == fresh {
                nodes.push(Node::default());
            }
            let child = child as usize;
            after[order + 1] = child as u32;
            let r = if estimating {
                let here = &mut nodes[node];
                if !here.asked_context {
                    here.asked_context = true;
                    here.refs_seen = set.seen.get(&context(last, order)).copied();
                }
                here.refs_seen
            } else {
                None
            };
            let Node { seen, distinct, .. } = nodes[node];
            let n = nodes[child].count;
            if estimating && seen == 0 && r.is_none() {
                estimating = false;
            }
            // What the references know of this byte here; a pair is only where its context is.
            let known = match r {
                Some(_) if estimating => {
                    let pair = &mut nodes[child];
                    if !pair.asked_pair {
                        pair.asked_pair = true;
                        pair.refs_count = set.each.get(&symbol(context(last, order), b)).copied().unwrap_or_default();
                    }
                    pair.refs_count
                }
                _ => [0; REFS],
            };
            if estimating {
                let rs = r.unwrap_or_default();
                for m in 0..models {
                    let (rt, ru, rn) = if m == 0 { (0, 0, 0) } else { (rs[m - 1].0, rs[m - 1].1, known[m - 1]) };
                    let t = (seen + rt) as f64;
                    if t > 0.0 {
                        let u = (ru + distinct[m]) as f64;
                        p[m] = ((n + rn) as f64 + u * p[m]) / (t + u);
                    }
                }
            }
            nodes[child].count = n + 1;
            let s = &mut nodes[node];
            s.seen += 1;
            if n == 0 {
                s.distinct[0] += 1;
                for m in 1..models {
                    if known[m - 1] == 0 {
                        s.distinct[m] += 1;
                    }
                }
            }
        }
        estimate(&p);
        at = after;
        last = (last << 8) | b as u64;
    }
}

/// Bits of every paragraph, read as one text with a blank line after each: `[model][paragraph]`. A
/// paragraph's bits include its blank line.
fn bits(paragraphs: &[&[u8]], set: &Set, refs: usize) -> Vec<Vec<f64>> {
    let models = refs + 1;
    let ends: Vec<usize> = paragraphs.iter().scan(0, |at, p| { *at += p.len() + 2; Some(*at) }).collect();
    let text: Vec<u8> = paragraphs.iter().flat_map(|p| p.iter().chain(b"\n\n")).copied().collect();
    // Each paragraph's sum, added byte by byte from -0.0, as `Iterator::sum` adds.
    let mut out = vec![vec![-0.0; paragraphs.len()]; models];
    let (mut at, mut k) = (0, 0);
    read(&text, set, refs, |p| {
        if at == ends[k] {
            k += 1;
        }
        for m in 0..models {
            out[m][k] += -p[m].log2();
        }
        at += 1;
    });
    out
}

#[derive(Deserialize)]
struct Window {
    paragraphs: Vec<[u64; 2]>,
    /// The language whose references score it too; none, or one without references, scores it alone.
    lang: Option<String>,
}

#[derive(Deserialize)]
struct Request {
    windows: Vec<Window>,
}

#[derive(Serialize)]
struct Response {
    /// Per window, per model (alone, then each reference of its language), per paragraph: bits.
    bits: Vec<Vec<Vec<f64>>>,
}

pub fn measure(frame: &Frame) -> Result<Vec<u8>, String> {
    let req: Request = serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    let none = Set::default();
    let windows = req
        .windows
        .iter()
        .map(|w| {
            let paragraphs = w.paragraphs.iter().map(|&b| frame.blob(b)).collect::<Result<Vec<_>, _>>()?;
            Ok((paragraphs, w.lang.as_deref().and_then(references).unwrap_or(&none)))
        })
        .collect::<Result<Vec<_>, String>>()?;
    let one = |(paragraphs, set): &(Vec<&[u8]>, &Set)| bits(paragraphs, set, set.refs);
    let bits = if windows.len() > 1 { par_map(&windows, one, |_, _| Vec::new()) } else { windows.iter().map(one).collect() };
    crate::util::answer(&Response { bits })
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The reading as it was with two hash maps and the references asked at every byte: every
    /// probability of the tree's reading must equal its, bit for bit.
    #[allow(clippy::type_complexity)]
/// Reads `text` (`len` bytes) once and hands `estimate` each byte's probability, as the model gave it
    /// before the byte was read: `[model]`, model 0 alone, then each of the `refs` texts of the set.
    pub(super) fn oracle_read(text: impl Iterator<Item = u8>, len: usize, set: &Set, refs: usize, mut estimate: impl FnMut(&[f64; REFS + 1])) {
        let models = refs + 1;
        // The window's own counts: per context, bytes seen and, per model, the distinct bytes it adds to
        // what that model already knows.
        let room = len * (ORDER + 1);
        let mut seen: Map<(u32, [u32; REFS + 1])> = Map::with_capacity_and_hasher(room / 2, Default::default());
        let mut each: Map<u32> = Map::with_capacity_and_hasher(room, Default::default());
        let mut last = 0u64;
        for (i, b) in text.enumerate() {
            let mut p = [1.0 / 256.0; REFS + 1];
            // From order 0 up, each order refines the shorter one's estimate while any model has seen the
            // context (a longer one is then unseen too), and the window learns the byte in that context
            // right after: no shorter or longer context reads what one order learns.
            let mut estimating = true;
            for order in 0..=ORDER.min(i) {
                let ctx = context(last, order);
                let sym = symbol(ctx, b);
                let r = if estimating { set.seen.get(&ctx) } else { None };
                let s = seen.entry(ctx).or_insert((0, [0; REFS + 1]));
                let n = each.entry(sym).or_insert(0);
                if estimating && s.0 == 0 && r.is_none() {
                    estimating = false;
                }
                // What the references know of this byte here; a pair is only where its context is.
                let known = match r {
                    Some(_) if estimating => set.each.get(&sym).copied().unwrap_or_default(),
                    _ => [0; REFS],
                };
                if estimating {
                    let rs = r.copied().unwrap_or_default();
                    for m in 0..models {
                        let (rt, ru, rn) = if m == 0 { (0, 0, 0) } else { (rs[m - 1].0, rs[m - 1].1, known[m - 1]) };
                        let t = (s.0 + rt) as f64;
                        if t > 0.0 {
                            let u = (ru + s.1[m]) as f64;
                            p[m] = ((*n + rn) as f64 + u * p[m]) / (t + u);
                        }
                    }
                }
                *n += 1;
                s.0 += 1;
                if *n == 1 {
                    s.1[0] += 1;
                    for m in 1..models {
                        if known[m - 1] == 0 {
                            s.1[m] += 1;
                        }
                    }
                }
            }
            estimate(&p);
            last = (last << 8) | b as u64;
        }
    }

    #[test]
    fn the_context_tree_changes_no_probability() {
        let set = references("en").unwrap();
        let none = Set::default();
        let text = std::fs::read("assets/references/human-de.txt").unwrap();
        for (set, refs) in [(set, set.refs), (set, 1), (&none, 0)] {
            for (from, len) in [(0, 0), (0, 1), (5, 63), (7, 64), (11, 65), (100, 3200), (0, text.len())] {
                let t = &text[from..(from + len).min(text.len())];
                let (mut a, mut b) = (Vec::new(), Vec::new());
                read(t, set, refs, |p| a.push(p.map(f64::to_bits)));
                oracle_read(t.iter().copied(), t.len(), set, refs, |p| b.push(p.map(f64::to_bits)));
                assert!(a == b, "{from} {len} {refs}");
            }
        }
    }

    fn set_of(texts: &[&[u8]]) -> Set { Set::decode(&predict_counts::encode(texts)) }

    fn per_byte(text: &str, set: &Set) -> Vec<f64> {
        bits(&[text.as_bytes()], set, set.refs).iter().map(|m| m[0] / (text.len() + 2) as f64).collect()
    }

    #[test]
    fn repetition_and_a_shared_reference_cost_fewer_bits() {
        let varied = "The quick brown fox jumps over the lazy dog while seven wizards hex jolly bakers.";
        let repeated = "the cat sat. the cat sat. the cat sat. the cat sat. the cat sat. the cat sat.";
        let empty = Set::default();
        assert!(per_byte(repeated, &empty)[0] < per_byte(varied, &empty)[0]);
        let r = set_of(&[varied.as_bytes(), b"nothing alike at all"]);
        let [alone, primed, other] = per_byte(varied, &r)[..] else { panic!() };
        assert!(primed < alone / 2.0, "{primed} {alone}");
        assert!(other > primed && other < alone, "{other}");
    }

    #[test]
    fn probabilities_sum_to_one() {
        // Each byte's estimate is a distribution over all 256 bytes, alone and after each reference.
        let text = b"abracadabra abracadabra";
        let r = set_of(&[b"cadabra alakazam", b"zzz"]);
        for split in [0, 1, 3, 11, text.len()] {
            for m in 0..3 {
                let sum: f64 = (0..=255u8)
                    .map(|b| {
                        let mut t = text[..split].to_vec();
                        t.push(b);
                        let mut last = 0.0;
                        read(&t, &r, 2, |p| last = p[m]);
                        last
                    })
                    .sum();
                assert!((sum - 1.0).abs() < 1e-9, "{split} {m}: {sum}");
            }
        }
    }

    #[test]
    fn paragraphs_add_up_to_the_window() {
        let empty = Set::default();
        let a = bits(&[b"One paragraph here.", b"And another one."], &empty, 0);
        let b = bits(&[b"One paragraph here.\n\nAnd another one."], &empty, 0);
        assert!(((a[0][0] + a[0][1]) - b[0][0]).abs() < 1e-9);
    }

    #[test]
    fn the_built_references_decode_to_what_their_texts_count() {
        // The counts lfm was built with are the counts of the texts in assets/references.
        let kinds = ["generic", "current", "human"];
        let texts: Vec<Vec<u8>> = kinds.iter().map(|k| std::fs::read(format!("assets/references/{k}-en.txt")).unwrap()).collect();
        let fresh = set_of(&texts.iter().map(|t| t.as_slice()).collect::<Vec<_>>());
        let built = references("en").expect("English has references");
        assert_eq!((built.refs, built.seen.len(), built.each.len()), (3, fresh.seen.len(), fresh.each.len()));
        assert!(fresh.each.iter().all(|(k, v)| built.each.get(k) == Some(v)));
        assert!(references("xx").is_none());
    }
}

#[cfg(test)]
mod speed {
    use super::*;

    /// cargo test --profile quick predict::speed -- --ignored --nocapture
    #[test]
    #[ignore]
    fn first_use_and_windows() {
        for lang in ["en", "de", "fr", "es", "it", "pt", "nl", "pl"] {
            let t = std::time::Instant::now();
            let s = references(lang).unwrap();
            eprintln!("{lang}: decoded in {:.2} ms ({} contexts, {} pairs)", t.elapsed().as_secs_f64() * 1e3, s.seen.len(), s.each.len());
        }
        // Many windows, each read once, as a book's chapters are.
        let mut texts = Vec::new();
        for lang in ["de", "fr", "es", "it", "pt", "nl", "pl"] {
            for kind in ["human", "current", "generic"] {
                if let Ok(t) = std::fs::read(format!("assets/references/{kind}-{lang}.txt")) {
                    texts.push(t);
                }
            }
        }
        let windows: Vec<&[u8]> = texts.iter().flat_map(|t| t.chunks(3200)).collect();
        let bytes: usize = windows.iter().map(|w| w.len()).sum();
        let set = references("en").unwrap();
        let (mut tree, mut maps) = (f64::MAX, f64::MAX);
        for _ in 0..9 {
            let t = std::time::Instant::now();
            for w in &windows {
                read(w, set, set.refs, |p| { std::hint::black_box(p); });
            }
            tree = tree.min(t.elapsed().as_secs_f64());
            let t = std::time::Instant::now();
            for w in &windows {
                super::tests::oracle_read(w.iter().copied(), w.len(), set, set.refs, |p| { std::hint::black_box(p); });
            }
            maps = maps.min(t.elapsed().as_secs_f64());
        }
        eprintln!("{} windows, {} KB, fastest of 9: {:.1} ms with the tree, {:.1} ms with two maps", windows.len(), bytes / 1024, tree * 1e3, maps * 1e3);
    }
}
