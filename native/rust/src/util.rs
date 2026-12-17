//! Helpers every engine shares: bounded parallel work and panic-proof results.
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Mutex, MutexGuard};

/// The engines' own maps and sets: FxHash, since their keys are node ids, addresses and strings
/// lfm made, never chosen to collide.
pub type FastMap<K, V> = std::collections::HashMap<K, V, rustc_hash::FxBuildHasher>;
pub type FastSet<K> = std::collections::HashSet<K, rustc_hash::FxBuildHasher>;

/// The machine's parallelism, never zero; LFM_DOMAINS caps it, as it caps lfm's own domains, so a
/// measurement with fewer cores is one.
pub fn cores() -> usize {
    let granted = WIDTH.load(Ordering::Relaxed);
    if granted > 0 { return granted; }
    let all = std::thread::available_parallelism().map(|n| n.get()).unwrap_or(4);
    match std::env::var("LFM_DOMAINS").ok().and_then(|v| v.parse::<usize>().ok()) {
        Some(n) if n >= 1 => n.min(all),
        _ => all,
    }
}

/// A lock that a panicking holder cannot poison for the others: every task is isolated already.
pub fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> { m.lock().unwrap_or_else(|e| e.into_inner()) }

/// The message of a caught panic.
pub fn panic_message(p: &(dyn std::any::Any + Send)) -> String {
    p.downcast_ref::<&str>().map(|s| s.to_string())
        .or_else(|| p.downcast_ref::<String>().cloned())
        .unwrap_or_else(|| "unknown panic".into())
}

/// `f` over `items` on at most one thread per core, results in input order. A panicking element
/// becomes `on_panic(item, message)`; the others are unaffected. Each worker returns the results it
/// made with their indices; a result missing anyway panics, which the engine's C boundary answers as
/// an error.
pub fn par_map<T: Sync, R: Send>(items: &[T], f: impl Fn(&T) -> R + Sync, on_panic: impl Fn(&T, String) -> R + Sync) -> Vec<R> {
    par_map_in(items, None, f, on_panic)
}

/// [par_map], started with the items of the largest `weight` (a page's size, say): the last
/// item to finish is then a small one, so no core waits long on the others' last page.
pub fn par_map_heaviest_first<T: Sync, R: Send>(items: &[T], weight: impl Fn(&T) -> usize, f: impl Fn(&T) -> R + Sync, on_panic: impl Fn(&T, String) -> R + Sync) -> Vec<R> {
    let mut order: Vec<usize> = (0..items.len()).collect();
    order.sort_by_key(|&i| std::cmp::Reverse(weight(&items[i])));
    par_map_in(items, Some(&order), f, on_panic)
}

/// The engines' threads: one per core (as [cores] counts them), with stacks large enough for a
/// page that, waiting for its own runs, runs another page's on top of its stack.
pub fn pool() -> std::sync::Arc<rayon::ThreadPool> {
    let mut slot = lock(&POOL);
    slot.get_or_insert_with(|| {
        std::sync::Arc::new(rayon::ThreadPoolBuilder::new()
            .num_threads(cores())
            .stack_size(64 << 20)
            .thread_name(|i| format!("lfm-engine-{i}"))
            .build()
            .expect("the engines' thread pool"))
    }).clone()
}

static POOL: Mutex<Option<std::sync::Arc<rayon::ThreadPool>>> = Mutex::new(None);
static WIDTH: AtomicUsize = AtomicUsize::new(0);

/// Dev changes the grant only between batches. Nested layout, scripts and
/// parallel maps all use this same pool. Never retain one pool per size.
#[unsafe(no_mangle)]
pub extern "C" fn lfm_rs_width(threads: usize) {
    if WIDTH.swap(threads, Ordering::Relaxed) != threads {
        let mut slot = lock(&POOL);
        if slot.as_ref().is_some_and(|p| p.current_num_threads() != threads) {
            *slot = None;
        }
    }
}

/// `a` and `b` at once on the engines' pool (one after the other when it has one thread), as
/// rayon's join: a panic in either reaches the caller.
pub fn join<A: Send, B: Send>(a: impl FnOnce() -> A + Send, b: impl FnOnce() -> B + Send) -> (A, B) {
    pool().install(|| rayon::join(a, b))
}

fn par_map_in<T: Sync, R: Send>(items: &[T], order: Option<&[usize]>, f: impl Fn(&T) -> R + Sync, on_panic: impl Fn(&T, String) -> R + Sync) -> Vec<R> {
    let n = items.len();
    let next = AtomicUsize::new(0);
    let done: Mutex<Vec<(usize, R)>> = Mutex::new(Vec::with_capacity(n));
    let work = || loop {
        let k = next.fetch_add(1, Ordering::Relaxed);
        if k >= n { break; }
        let i = order.map_or(k, |o| o[k]);
        let r = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| f(&items[i])))
            .unwrap_or_else(|p| on_panic(&items[i], panic_message(&*p)));
        lock(&done).push((i, r));
    };
    // As many workers as threads, each taking the next item: the order is kept, and a worker
    // waiting inside an item (for its runs) lends its thread to the other items' runs.
    pool().scope(|s| {
        for _ in 0..pool().current_num_threads().min(n) {
            s.spawn(|_| work());
        }
    });
    let mut all = done.into_inner().unwrap_or_else(|e| e.into_inner());
    // Each element's panic is caught above; a worker that still died (a panic while reporting a
    // panic) loses its results, and the count below says so instead of answering short.
    assert_eq!(all.len(), n, "a worker died: {} of {n} answers", all.len());
    all.sort_unstable_by_key(|(i, _)| *i);
    all.into_iter().map(|(_, r)| r).collect()
}

// ── Framed messages ──
//
// Every request and answer crossing the C ABI is one byte buffer, passed with its length (no NUL
// terminator, no strlen, so any byte may appear): an 8-byte little-endian header length, a JSON
// header, then a blob area. Large payloads (CSS and JS code) live in the blob area as raw bytes, never
// escaped into JSON; the header names them as `[offset, length]` in fields ending in `_blob`.

/// `[offset, length]` of a blob in the blob area.
pub type Blob = [u64; 2];

pub struct Frame<'a> { pub header: &'a [u8], blobs: &'a [u8] }

impl<'a> Frame<'a> {
    pub fn parse(bytes: &'a [u8]) -> Result<Self, String> {
        if bytes.len() < 8 { return Err("the request is shorter than its frame header".into()); }
        let n = u64::from_le_bytes(bytes[..8].try_into().map_err(|_| "frame header")?);
        let end = usize::try_from(n).ok().and_then(|n| n.checked_add(8)).filter(|&e| e <= bytes.len())
            .ok_or("the request's header runs past its end")?;
        Ok(Frame { header: &bytes[8..end], blobs: &bytes[end..] })
    }
    pub fn blob(&self, [off, len]: Blob) -> Result<&'a [u8], String> {
        let (off, len) = (off as usize, len as usize);
        self.blobs.get(off..off.checked_add(len).ok_or("blob range")?).ok_or_else(|| "a blob runs past the request's end".to_string())
    }
    /// The blob as text, borrowed from the request: nothing is copied.
    pub fn text(&self, b: Blob) -> Result<&'a str, String> {
        std::str::from_utf8(self.blob(b)?).map_err(|_| "a blob is not valid UTF-8".to_string())
    }
}

/// The blob area of an answer, laid out before anything is copied: each blob gets its place by its
/// length, the header (which names the places) is written, and then header and blobs are copied
/// once, into the one buffer that crosses to OCaml.
#[derive(Default)]
pub struct Writer { len: u64 }

impl Writer {
    pub fn place(&mut self, n: usize) -> Blob {
        let off = self.len;
        self.len += n as u64;
        [off, n as u64]
    }
    /// The frame: the header, then `parts` in the order they were placed. A large blob area (a
    /// site's pages with their pixels is hundreds of megabytes) is copied on all the engines'
    /// threads, each part into its own place.
    pub fn finish<'p>(self, header: &impl serde::Serialize, parts: impl Iterator<Item = &'p [u8]>) -> Result<Vec<u8>, String> {
        use rayon::prelude::*;
        let h = serde_json::to_vec(header).map_err(|e| e.to_string())?;
        let mut out = Vec::with_capacity(8 + h.len() + self.len as usize);
        out.extend_from_slice(&(h.len() as u64).to_le_bytes());
        out.extend_from_slice(&h);
        if self.len < 1 << 23 {
            for p in parts { out.extend_from_slice(p); }
            return Ok(out);
        }
        let parts: Vec<&[u8]> = parts.collect();
        if parts.iter().map(|p| p.len() as u64).sum::<u64>() != self.len { return Err("the answer's blobs are not the ones placed".into()); }
        let mut rest = &mut out.spare_capacity_mut()[..self.len as usize];
        let places: Vec<_> = parts.iter().map(|p| { let (at, after) = std::mem::take(&mut rest).split_at_mut(p.len()); rest = after; at }).collect();
        pool().install(|| places.into_par_iter().zip(parts.par_iter()).for_each(|(at, p)| { at.write_copy_of_slice(p); }));
        // SAFETY: the parts are exactly `self.len` bytes (each was placed by its length), and each
        // was written to its own place above, so every byte up to the new length is initialised.
        unsafe { out.set_len(out.len() + self.len as usize) };
        Ok(out)
    }
}

/// A framed answer with a header only.
pub fn answer(header: &impl serde::Serialize) -> Result<Vec<u8>, String> { Writer::default().finish(header, std::iter::empty()) }

#[cfg(test)]
mod tests;

/// Stage timings for working on lfm itself, like the OCaml side's: with LFM_PROFILE=1 each named
/// stage's time is summed over every page and thread and printed by [prof_report]; off, a stage
/// costs one load.
static PROF: Mutex<Vec<(&'static str, f64, u64)>> = Mutex::new(Vec::new());
static PROF_ON: std::sync::OnceLock<bool> = std::sync::OnceLock::new();

pub fn prof_on() -> bool { *PROF_ON.get_or_init(|| std::env::var("LFM_PROFILE").as_deref() == Ok("1")) }

pub fn prof<R>(name: &'static str, f: impl FnOnce() -> R) -> R {
    if !prof_on() { return f(); }
    let t = std::time::Instant::now();
    let r = f();
    let ms = t.elapsed().as_secs_f64() * 1e3;
    let mut p = lock(&PROF);
    match p.iter_mut().find(|(n, _, _)| *n == name) { Some(e) => { e.1 += ms; e.2 += 1 } None => p.push((name, ms, 1)) }
    r
}

/// Adds `ms` to a stage's time without a call (the count is left to [prof]).
pub fn prof_add(name: &'static str, ms: f64) {
    if !prof_on() { return; }
    let mut p = lock(&PROF);
    match p.iter_mut().find(|(n, _, _)| *n == name) { Some(e) => e.1 += ms, None => p.push((name, ms, 0)) }
}

/// Prints and clears the stage timings, largest first.
pub fn prof_report(title: &str) {
    if !prof_on() { return; }
    let mut p = std::mem::take(&mut *lock(&PROF));
    if p.is_empty() { return; }
    p.sort_by(|a, b| b.1.total_cmp(&a.1));
    eprintln!("  {title} (native, summed over threads):");
    for (n, ms, c) in p { eprintln!("    {n:<28} {ms:>10.2} ms {c:>7} calls"); }
}
