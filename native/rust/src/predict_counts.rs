//! The counts of the predictability model (see `predict.rs`), shared by the engine and by `build.rs`,
//! which counts the reference texts when lfm is built: one definition of a context, one way to
//! count, one encoding, so the build and the engine cannot disagree.
//!
//! Encoding of one language's references: the number of texts, of contexts and of context-byte
//! pairs, then the contexts and the pairs in ascending key order, every key as the varint of its
//! distance from the previous one and every count as a varint.

use std::collections::BTreeMap;

/// The longest context, in bytes.
pub const ORDER: usize = 5;

/// The most reference texts a window is scored after.
pub const REFS: usize = 3;

/// The context of `order` bytes, from the last bytes read (`last`, newest lowest): the bytes and the
/// order, packed exactly.
pub fn context(last: u64, order: usize) -> u64 {
    let bytes = if order == 0 { 0 } else { last & (u64::MAX >> (64 - 8 * order)) };
    ((order as u64) << 40) | bytes
}

/// A context and the byte read after it.
pub fn symbol(ctx: u64, b: u8) -> u64 { (ctx << 8) | b as u64 }

/// Per context, per text: bytes seen and distinct bytes seen.
pub type Seen = [(u32, u32); REFS];
/// Per context-byte pair, per text: times seen.
pub type Each = [u32; REFS];

/// Every context and pair of up to `REFS` texts, in ascending key order.
#[allow(dead_code)]
pub fn count(texts: &[&[u8]]) -> (BTreeMap<u64, Seen>, BTreeMap<u64, Each>) {
    assert!(texts.len() <= REFS, "at most {REFS} reference texts");
    // The engine keeps a reference's counts in 16 bits, and no count exceeds its text's length.
    assert!(texts.iter().all(|t| t.len() <= u16::MAX as usize), "a reference text is shorter than 64 KiB");
    let (mut seen, mut each) = (BTreeMap::<u64, Seen>::new(), BTreeMap::<u64, Each>::new());
    for (r, text) in texts.iter().enumerate() {
        let mut last = 0u64;
        for (i, &b) in text.iter().enumerate() {
            for order in 0..=ORDER.min(i) {
                let ctx = context(last, order);
                let n = &mut each.entry(symbol(ctx, b)).or_default()[r];
                *n += 1;
                let first = *n == 1;
                let s = &mut seen.entry(ctx).or_default()[r];
                s.0 += 1;
                if first {
                    s.1 += 1;
                }
            }
            last = (last << 8) | b as u64;
        }
    }
    (seen, each)
}

fn put(out: &mut Vec<u8>, mut v: u64) {
    while v >= 0x80 {
        out.push((v as u8) | 0x80);
        v >>= 7;
    }
    out.push(v as u8);
}

fn get(data: &[u8], at: &mut usize) -> u64 {
    let (mut v, mut shift) = (0u64, 0);
    loop {
        let b = data[*at];
        *at += 1;
        v |= ((b & 0x7f) as u64) << shift;
        if b < 0x80 {
            return v;
        }
        shift += 7;
    }
}

/// The counts of `texts`, encoded.
#[allow(dead_code)]
pub fn encode(texts: &[&[u8]]) -> Vec<u8> {
    let (seen, each) = count(texts);
    let refs = texts.len();
    let mut out = Vec::new();
    put(&mut out, refs as u64);
    put(&mut out, seen.len() as u64);
    put(&mut out, each.len() as u64);
    let mut prev = 0;
    for (k, v) in &seen {
        put(&mut out, k - prev);
        prev = *k;
        for &(t, u) in &v[..refs] {
            put(&mut out, t as u64);
            put(&mut out, u as u64);
        }
    }
    let mut prev = 0;
    for (k, v) in &each {
        put(&mut out, k - prev);
        prev = *k;
        for &n in &v[..refs] {
            put(&mut out, n as u64);
        }
    }
    out
}

/// Encoded counts, read back: the number of texts, then every context and every pair with their
/// counts, each handed to the sinks in ascending key order.
#[allow(dead_code)]
pub fn decode(data: &[u8], mut seen: impl FnMut(u64, Seen), mut each: impl FnMut(u64, Each)) -> usize {
    let mut at = 0;
    let refs = get(data, &mut at) as usize;
    let (contexts, pairs) = (get(data, &mut at), get(data, &mut at));
    let mut key = 0;
    for _ in 0..contexts {
        key += get(data, &mut at);
        let mut v = [(0u32, 0u32); REFS];
        for slot in v.iter_mut().take(refs) {
            *slot = (get(data, &mut at) as u32, get(data, &mut at) as u32);
        }
        seen(key, v);
    }
    let mut key = 0;
    for _ in 0..pairs {
        key += get(data, &mut at);
        let mut v = [0u32; REFS];
        for slot in v.iter_mut().take(refs) {
            *slot = get(data, &mut at) as u32;
        }
        each(key, v);
    }
    refs
}

/// How many contexts and pairs encoded counts hold, from their header, so a reader can size its
/// tables exactly.
#[allow(dead_code)]
pub fn sizes(data: &[u8]) -> (usize, usize) {
    let mut at = 0;
    let _refs = get(data, &mut at);
    (get(data, &mut at) as usize, get(data, &mut at) as usize)
}
