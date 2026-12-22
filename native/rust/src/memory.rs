//! Engine memory across dev runs. usvg's trees have private allocations (including
//! outlined glyphs). Measure the synchronous parse on its own thread, after all
//! parser scratch has dropped. Other threads can be parsing at the same time.
use blitz_dom::node::SvgImageData;
use mimalloc::MiMalloc;
use std::alloc::{GlobalAlloc, Layout};
use std::cell::Cell;
use std::collections::HashMap;
use std::sync::{LazyLock, Mutex};

// Both symbols are in the mimalloc already linked as Rust's allocator.
unsafe extern "C" {
    fn mi_collect(force: bool);
    fn mi_usable_size(ptr: *const u8) -> usize;
}

thread_local! {
    static COUNT: Cell<Option<isize>> = const { Cell::new(None) };
}

#[inline]
fn charge(ptr: *const u8, sign: isize) {
    if let Some(n) = COUNT.get() {
        // SAFETY: a live mimalloc allocation or null. Count the allocator's
        // rounded block size, even for the memo's keys and hash table.
        let bytes = unsafe { mi_usable_size(ptr) };
        COUNT.set(Some(n.wrapping_add(sign * bytes as isize)));
    }
}

struct Allocator;

#[global_allocator]
static ALLOCATOR: Allocator = Allocator;

// SAFETY: forward each operation unchanged. A realloc may free the original
// block, so read its size first and undo the charge if it failed.
unsafe impl GlobalAlloc for Allocator {
    #[inline]
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        let p = unsafe { MiMalloc.alloc(layout) };
        charge(p, 1);
        p
    }

    #[inline]
    unsafe fn alloc_zeroed(&self, layout: Layout) -> *mut u8 {
        let p = unsafe { MiMalloc.alloc_zeroed(layout) };
        charge(p, 1);
        p
    }

    #[inline]
    unsafe fn dealloc(&self, p: *mut u8, layout: Layout) {
        charge(p, -1);
        unsafe { MiMalloc.dealloc(p, layout) }
    }

    #[inline]
    unsafe fn realloc(&self, p: *mut u8, layout: Layout, size: usize) -> *mut u8 {
        charge(p, -1);
        let q = unsafe { MiMalloc.realloc(p, layout, size) };
        charge(if q.is_null() { p } else { q }, 1);
        q
    }
}

fn measured<T>(f: impl FnOnce() -> T) -> (T, usize) {
    struct Reset;
    impl Drop for Reset {
        fn drop(&mut self) {
            COUNT.set(None);
        }
    }
    let _reset = Reset;
    COUNT.set(Some(0));
    let value = f();
    (value, COUNT.get().unwrap_or_default() as usize)
}

const LIMIT: usize = 64_000_000;
#[derive(Default)]
struct Memo {
    bytes: usize,
    trees: HashMap<Box<[u8]>, SvgImageData>,
}

static SVG: LazyLock<Mutex<Memo>> = LazyLock::new(Default::default);

impl Memo {
    fn keep(&mut self, source: &[u8], parsed: &SvgImageData, bytes: usize, limit: usize) {
        // A parallel parse may have won the race.
        if bytes.saturating_add(source.len()) > limit || self.trees.contains_key(source) {
            return;
        }
        if self.bytes.saturating_add(bytes) > limit {
            *self = Self::default();
        }
        let (_, growth) = measured(|| self.trees.insert(source.into(), parsed.clone()));
        self.bytes = self.bytes.saturating_add(bytes).saturating_add(growth);
        if self.bytes > limit {
            *self = Self::default();
        }
    }
}

type Parsed = Result<SvgImageData, resvg::usvg::Error>;

pub fn svg(source: &[u8], parse: &mut dyn FnMut() -> Parsed) -> Parsed {
    let lock = || SVG.lock().unwrap_or_else(|e| e.into_inner());
    if let Some(svg) = lock().trees.get(source) {
        return Ok(svg.clone());
    }
    let (result, bytes) = measured(parse);
    let parsed = result?;
    lock().keep(source, &parsed, bytes, LIMIT);
    Ok(parsed)
}

/// mimalloc owns pages per thread. Purge on the calling thread and every
/// worker that built the documents, including workers with no job this run.
#[unsafe(no_mangle)]
pub extern "C" fn lfm_rs_collect(pressure: bool) -> usize {
    if pressure {
        *SVG.lock().unwrap_or_else(|e| e.into_inner()) = Memo::default();
        crate::style::forget_urls();
        crate::pdf::forget_images();
    }
    let collect = || unsafe { mi_collect(true) };
    crate::util::pool().broadcast(|_| collect());
    collect();
    SVG.lock().unwrap_or_else(|e| e.into_inner()).bytes
}

#[test]
fn svg_budget_includes_tree_key_and_table_even_for_a_tiny_source() {
    let source = br#"<svg width="40" height="40"><path d="M1 1L4 2L8 7Z"/></svg>"#;
    let options = resvg::usvg::Options::default();
    let (tree, bytes) = measured(|| SvgImageData::from_data(source, &options).unwrap());
    assert!(bytes > source.len());
    let mut memo = Memo::default();
    memo.keep(source, &tree, bytes, bytes + source.len());
    assert!(memo.trees.is_empty());
    memo.keep(source, &tree, bytes, LIMIT);
    let full = memo.bytes;
    assert!(full > bytes + source.len());
    memo.keep(source, &tree, bytes, full);
    assert_eq!(memo.bytes, full);
    memo.keep(b"b", &tree, bytes, full);
    assert!(memo.bytes <= full && !memo.trees.contains_key(source.as_slice()));
    memo.keep(b"c", &tree, LIMIT, LIMIT);
    assert!(!memo.trees.contains_key(b"c".as_slice()));
}
