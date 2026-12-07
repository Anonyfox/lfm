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

/// The cost in bits of every byte of `text`: `[model][byte]`, model 0 alone, then each of the `refs`
/// texts of the set.
fn costs(text: &[u8], set: &Set, refs: usize) -> Vec<Vec<f64>> {
    let models = refs + 1;
    // The window's own counts: per context, bytes seen and, per model, the distinct bytes it adds to
    // what that model already knows.
    let room = text.len() * (ORDER + 1);
    let mut seen: Map<(u32, [u32; REFS + 1])> = Map::with_capacity_and_hasher(room / 2, Default::default());
    let mut each: Map<u32> = Map::with_capacity_and_hasher(room, Default::default());
    let mut out = vec![Vec::with_capacity(text.len()); models];
    let mut last = 0u64;
    for (i, &b) in text.iter().enumerate() {
        let mut p = [1.0 / 256.0; REFS + 1];
        let top = ORDER.min(i);
        // Per order, what the references know of this byte: needed again when the window learns it.
        let mut known = [[0u32; REFS]; ORDER + 1];
        // From order 0 up, each order refines the shorter one's estimate, while any model has seen
        // the context: a longer one is then unseen too.
        for (order, known) in known.iter_mut().enumerate().take(top + 1) {
            let ctx = context(last, order);
            let sym = symbol(ctx, b);
            let own = seen.get(&ctx);
            let r = set.seen.get(&ctx);
            if own.is_none() && r.is_none() {
                break;
            }
            let own_n = each.get(&sym).copied().unwrap_or(0);
            let rn = set.each.get(&sym).copied().unwrap_or_default();
            *known = rn;
            let (own_t, own_u) = own.map_or((0, [0; REFS + 1]), |&(t, u)| (t, u));
            let rs = r.copied().unwrap_or_default();
            for m in 0..models {
                let (rt, ru, rn) = if m == 0 { (0, 0, 0) } else { (rs[m - 1].0, rs[m - 1].1, rn[m - 1]) };
                let t = (own_t + rt) as f64;
                if t > 0.0 {
                    let u = (ru + own_u[m]) as f64;
                    p[m] = ((own_n + rn) as f64 + u * p[m]) / (t + u);
                }
            }
        }
        for m in 0..models {
            out[m].push(-p[m].log2());
        }
        // Then the window learns the byte, in every context.
        for (order, known) in known.iter().enumerate().take(top + 1) {
            let ctx = context(last, order);
            let n = each.entry(symbol(ctx, b)).or_insert(0);
            *n += 1;
            let first = *n == 1;
            let s = seen.entry(ctx).or_insert((0, [0; REFS + 1]));
            s.0 += 1;
            if first {
                s.1[0] += 1;
                for m in 1..models {
                    if known[m - 1] == 0 {
                        s.1[m] += 1;
                    }
                }
            }
        }
        last = (last << 8) | b as u64;
    }
    out
}

/// Bits of every paragraph, read as one text with a blank line after each: `[model][paragraph]`. A
/// paragraph's bits include its blank line.
fn bits(paragraphs: &[&[u8]], set: &Set, refs: usize) -> Vec<Vec<f64>> {
    let mut text = Vec::with_capacity(paragraphs.iter().map(|p| p.len() + 2).sum());
    let mut ends = Vec::with_capacity(paragraphs.len());
    for p in paragraphs {
        text.extend_from_slice(p);
        text.extend_from_slice(b"\n\n");
        ends.push(text.len());
    }
    costs(&text, set, refs)
        .iter()
        .map(|per| {
            let mut start = 0;
            ends.iter()
                .map(|&end| {
                    let sum = per[start..end].iter().sum();
                    start = end;
                    sum
                })
                .collect()
        })
        .collect()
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
                        2f64.powf(-costs(&t, &r, 2)[m][split])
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

    /// cargo test --release predict::speed -- --ignored --nocapture
    #[test]
    #[ignore]
    fn first_use_and_a_window() {
        for lang in ["en", "de", "fr", "es", "it", "pt", "nl", "pl"] {
            let t = std::time::Instant::now();
            let s = references(lang).unwrap();
            eprintln!("{lang}: decoded in {:.2} ms ({} contexts, {} pairs)", t.elapsed().as_secs_f64() * 1e3, s.seen.len(), s.each.len());
        }
        let text = std::fs::read("assets/references/human-de.txt").unwrap();
        let window: Vec<&[u8]> = text[..3200].split(|&b| b == b'\n').filter(|p| !p.is_empty()).collect();
        let set = references("en").unwrap();
        let t = std::time::Instant::now();
        for _ in 0..100 {
            std::hint::black_box(bits(&window, set, set.refs));
        }
        eprintln!("{:.3} ms per 3.2 KB window, 4 models", t.elapsed().as_secs_f64() * 1e3 / 100.0);
    }
}
