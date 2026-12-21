//! lfm: inline layout spread over helper threads, where the embedder asks for it.
//!
//! Shaping each inline root's text is most of a long document's layout, and the roots are laid out
//! independently. Upstream's `parallel-construct` runs them on rayon's pool, where a thread waiting
//! for its share runs any other job of the pool meanwhile, under its own thread's state (lfm's
//! painter keeps per-thread switches). Here the thread that resolves asks for helpers while a guard
//! lives; they are threads of their own for that one resolve, take roots from one queue with the
//! resolving thread, and run nothing else. Each lays out with a fresh layout context and a copy of
//! the document's font context: the same fonts, so the same layouts, in the same order.

use std::cell::Cell;

std::thread_local! {
    static HELPERS: Cell<usize> = const { Cell::new(0) };
}

/// Fewer roots than this per thread are laid out faster than threads are started for them.
pub(crate) const ROOTS_PER_THREAD: usize = 16;

/// While the guard lives, documents resolved on this thread may lay text out on up to `helpers`
/// more threads.
pub struct Spread(usize);

pub fn spread(helpers: usize) -> Spread {
    Spread(HELPERS.with(|h| h.replace(helpers)))
}

impl Drop for Spread {
    fn drop(&mut self) {
        HELPERS.with(|h| h.set(self.0));
    }
}

/// How many helper threads `roots` inline roots get on this thread: none unless asked for.
pub(crate) fn helpers(roots: usize) -> usize {
    HELPERS.with(|h| h.get()).min(roots / ROOTS_PER_THREAD)
}
