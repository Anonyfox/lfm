//! Predictability for copy.machine (design section 13): how many bits each paragraph of a window costs
//! under an adaptive byte context model, alone and primed with reference texts.
//!
//! The model interpolates orders 0 to 5 with Witten-Bell weights: a context that has seen `t` bytes,
//! `u` of them distinct, gives a byte it has seen `n` times the probability `(n + u·p') / (t + u)`,
//! where `p'` is the next shorter context's estimate and 1/256 lies below order 0. Counts grow as the
//! window is read, so the window predicts itself. A reference's counts are built once per process and
//! added to the window's: the window is read once, and every byte is scored alone and after each
//! reference in the same pass. No reference is ever read again for a window.
use crate::util::{lock, par_map, Frame};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::hash::{BuildHasherDefault, Hasher};
use std::sync::{Arc, Mutex, OnceLock};

/// The longest context, in bytes.
const ORDER: usize = 5;

/// The most references a window is scored after.
pub const REFS: usize = 3;

/// Keys are exact packings, so one multiplication spreads them over the table.
#[derive(Default)]
struct Mix(u64);

impl Hasher for Mix {
    fn finish(&self) -> u64 { self.0 }
    fn write(&mut self, _: &[u8]) { unreachable!("keys are u64") }
    fn write_u64(&mut self, k: u64) { self.0 = (k ^ (k >> 29)).wrapping_mul(0x9E37_79B9_7F4A_7C15) }
}

type Map<V> = HashMap<u64, V, BuildHasherDefault<Mix>>;

/// The context of `order` bytes, from the last bytes read (`last`, newest lowest): the bytes and the
/// order, packed exactly.
fn context(last: u64, order: usize) -> u64 {
    let bytes = if order == 0 { 0 } else { last & (u64::MAX >> (64 - 8 * order)) };
    ((order as u64) << 40) | bytes
}

fn symbol(ctx: u64, b: u8) -> u64 { (ctx << 8) | b as u64 }

/// The frozen counts of up to `REFS` reference texts, side by side, so one lookup serves them all.
#[derive(Default)]
struct Set {
    /// Context → per reference: bytes seen, distinct bytes seen.
    seen: Map<[(u32, u32); REFS]>,
    /// Context and byte → per reference: times seen.
    each: Map<[u32; REFS]>,
}

impl Set {
    fn of(texts: &[&[u8]]) -> Set {
        assert!(texts.len() <= REFS);
        // Prose has about one distinct context and 1.5 context-byte pairs per byte over orders 0 to 5
        // (42,585 and 73,405 for the 49 KB of the English references): room for that, so the tables
        // rarely grow and never reserve memory they do not fill.
        let n: usize = texts.iter().map(|t| t.len()).sum();
        let mut c = Set { seen: Map::with_capacity_and_hasher(n, Default::default()), each: Map::with_capacity_and_hasher(n * 3 / 2, Default::default()) };
        for (r, text) in texts.iter().enumerate() {
            let mut last = 0u64;
            for (i, &b) in text.iter().enumerate() {
                for order in 0..=ORDER.min(i) {
                    let ctx = context(last, order);
                    let n = &mut c.each.entry(symbol(ctx, b)).or_default()[r];
                    *n += 1;
                    let first = *n == 1;
                    let s = &mut c.seen.entry(ctx).or_default()[r];
                    s.0 += 1;
                    if first {
                        s.1 += 1;
                    }
                }
                last = (last << 8) | b as u64;
            }
        }
        c
    }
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

/// A set's counts, built once per process for its key and texts.
fn set(key: &str, texts: Vec<&[u8]>) -> Arc<Set> {
    /// A set's texts, kept to tell a changed set from the cached one, and its counts.
    type Cached = (Vec<Vec<u8>>, Arc<Set>);
    static CACHE: OnceLock<Mutex<HashMap<String, Cached>>> = OnceLock::new();
    let cache = CACHE.get_or_init(Default::default);
    if let Some((_, c)) = lock(cache).get(key).filter(|(same, _)| same.iter().map(|v| &v[..]).eq(texts.iter().copied())) {
        return c.clone();
    }
    let c = Arc::new(Set::of(&texts));
    lock(cache).insert(key.to_string(), (texts.iter().map(|t| t.to_vec()).collect(), c.clone()));
    c
}

#[derive(Deserialize)]
struct References {
    /// Names the texts for the cache, such as "en".
    key: String,
    texts: Vec<[u64; 2]>,
}

#[derive(Deserialize)]
struct Window {
    paragraphs: Vec<[u64; 2]>,
    /// The index of its references in the request, or none.
    set: Option<usize>,
}

#[derive(Deserialize)]
struct Request {
    sets: Vec<References>,
    windows: Vec<Window>,
}

#[derive(Serialize)]
struct Response {
    /// Per window, per model (alone, then each text of its set), per paragraph: bits.
    bits: Vec<Vec<Vec<f64>>>,
}

pub fn measure(frame: &Frame) -> Result<Vec<u8>, String> {
    let req: Request = serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    let sets = req
        .sets
        .iter()
        .map(|r| {
            if r.texts.len() > REFS {
                return Err(format!("{} references in {}, more than {REFS}", r.texts.len(), r.key));
            }
            let texts = r.texts.iter().map(|&b| frame.blob(b)).collect::<Result<Vec<_>, _>>()?;
            Ok((set(&r.key, texts), r.texts.len()))
        })
        .collect::<Result<Vec<_>, String>>()?;
    let none = (Arc::new(Set::default()), 0);
    let windows = req
        .windows
        .iter()
        .map(|w| {
            let paragraphs = w.paragraphs.iter().map(|&b| frame.blob(b)).collect::<Result<Vec<_>, _>>()?;
            let s = match w.set {
                Some(k) => sets.get(k).ok_or_else(|| format!("no reference set {k}"))?,
                None => &none,
            };
            Ok((paragraphs, s))
        })
        .collect::<Result<Vec<_>, String>>()?;
    let one = |(paragraphs, (set, n)): &(Vec<&[u8]>, &(Arc<Set>, usize))| bits(paragraphs, set, *n);
    let bits = if windows.len() > 1 { par_map(&windows, one, |_, _| Vec::new()) } else { windows.iter().map(one).collect() };
    crate::util::answer(&Response { bits })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn per_byte(text: &str, set: &Set, n: usize) -> Vec<f64> {
        bits(&[text.as_bytes()], set, n).iter().map(|m| m[0] / (text.len() + 2) as f64).collect()
    }

    #[test]
    fn repetition_and_a_shared_reference_cost_fewer_bits() {
        let varied = "The quick brown fox jumps over the lazy dog while seven wizards hex jolly bakers.";
        let repeated = "the cat sat. the cat sat. the cat sat. the cat sat. the cat sat. the cat sat.";
        let empty = Set::default();
        assert!(per_byte(repeated, &empty, 0)[0] < per_byte(varied, &empty, 0)[0]);
        let r = Set::of(&[varied.as_bytes(), b"nothing alike at all"]);
        let [alone, primed, other] = per_byte(varied, &r, 2)[..] else { panic!() };
        assert!(primed < alone / 2.0, "{primed} {alone}");
        assert!(other > primed && other < alone, "{other}");
    }

    #[test]
    fn probabilities_sum_to_one() {
        // Each byte's estimate is a distribution over all 256 bytes, alone and after each reference.
        let text = b"abracadabra abracadabra";
        let r = Set::of(&[b"cadabra alakazam", b"zzz"]);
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
}

#[cfg(test)]
mod speed {
    use super::*;

    /// cargo test --release predict::speed -- --ignored --nocapture
    #[test]
    #[ignore]
    fn a_window_against_three_references() {
        let reference = |k: &str| std::fs::read(format!("../../lib/lang/references/{k}-en.txt")).unwrap();
        let (g, c, h) = (reference("generic"), reference("current"), reference("human"));
        let t = std::time::Instant::now();
        let set = Set::of(&[&g, &c, &h]);
        eprintln!("{:.3} ms to build the English references ({} KB)", t.elapsed().as_secs_f64() * 1000.0, (g.len() + c.len() + h.len()) / 1024);
        eprintln!("{} contexts, {} context-byte pairs", set.seen.len(), set.each.len());
        let text = std::fs::read("../../lib/lang/references/human-de.txt").unwrap();
        let window: Vec<&[u8]> = text[..3200].split(|&b| b == b'\n').filter(|p| !p.is_empty()).collect();
        let t = std::time::Instant::now();
        let n = 100;
        for _ in 0..n {
            std::hint::black_box(bits(&window, &set, 3));
        }
        eprintln!("{:.3} ms per 3.2 KB window, 4 models", t.elapsed().as_secs_f64() * 1000.0 / n as f64);
    }
}
