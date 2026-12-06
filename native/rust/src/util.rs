//! Helpers every engine shares: bounded parallel work and panic-proof results.
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Mutex, MutexGuard};

/// The machine's parallelism, never zero.
pub fn cores() -> usize { std::thread::available_parallelism().map(|n| n.get()).unwrap_or(4) }

/// A lock that a panicking holder cannot poison for the others: every task is isolated already.
pub fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> { m.lock().unwrap_or_else(|e| e.into_inner()) }

/// The message of a caught panic.
pub fn panic_message(p: &(dyn std::any::Any + Send)) -> String {
    p.downcast_ref::<&str>().map(|s| s.to_string())
        .or_else(|| p.downcast_ref::<String>().cloned())
        .unwrap_or_else(|| "unknown panic".into())
}

/// `f` over `items` on at most one thread per core, results in input order. A panicking element
/// becomes `on_panic(item, message)`; the others are unaffected.
pub fn par_map<T: Sync, R: Send>(items: &[T], f: impl Fn(&T) -> R + Sync, on_panic: impl Fn(&T, String) -> R + Sync) -> Vec<R> {
    let n = items.len();
    let out: Vec<Mutex<Option<R>>> = (0..n).map(|_| Mutex::new(None)).collect();
    let next = AtomicUsize::new(0);
    std::thread::scope(|s| {
        for _ in 0..cores().min(n) {
            s.spawn(|| loop {
                let i = next.fetch_add(1, Ordering::Relaxed);
                if i >= n { break; }
                let r = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| f(&items[i])))
                    .unwrap_or_else(|p| on_panic(&items[i], panic_message(&*p)));
                *lock(&out[i]) = Some(r);
            });
        }
    });
    out.into_iter().map(|m| m.into_inner().unwrap_or_else(|e| e.into_inner()).expect("every slot is filled")).collect()
}
