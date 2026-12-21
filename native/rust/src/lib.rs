//! lfm's Rust engines behind a C ABI. Every call takes a request buffer with its length and returns an
//! answer buffer, writing its length to `out_len`; both are framed messages (see `util.rs`). An answer
//! is owned by this side until `lfm_rs_free` gives it back with the same length.
#![cfg_attr(not(test), deny(clippy::disallowed_methods))]
#![cfg_attr(test, allow(clippy::disallowed_methods))]
use std::ffi::c_char;

mod platform;

mod memory;
mod hook;
mod bib;
mod critical;
mod lantern;
mod lantern_sim;
mod math;
mod script;
mod resource;
mod css;
mod deflate;
mod effects;
mod floats;
mod frames;
mod pdf;
mod planes;
mod book;
mod html5;
mod image;
mod predict;
mod predict_counts;
mod recalc;
mod regex;
mod watch;
mod xsd;
mod fetch;
mod style;
mod util;

/// The archive's key (native/ensure.sh passes it in), shown by `lfm version`: it changes with every
/// source, lock file and toolchain that decides what the engines produce, so caches of their output
/// can key on it.
#[unsafe(no_mangle)]
pub extern "C" fn lfm_rs_version() -> *const c_char {
    // Always set: by native/ensure.sh, or by build.rs for plain cargo.
    concat!(env!("LFM_NATIVE_KEY"), "\0").as_ptr().cast()
}

/// Run one engine call. The answer is the engine's, or a header `{"error": "…"}` when the request was
/// bad, the engine failed, or it panicked: a panic never crosses into OCaml and never goes unreported.
fn call(req: *const u8, len: usize, out_len: *mut usize, f: fn(&util::Frame) -> Result<Vec<u8>, String>) -> *mut u8 {
    static QUIET: std::sync::Once = std::sync::Once::new();
    // Panics are answers, not noise on lfm's stderr. LFM_NATIVE_PANICS=1 (with RUST_BACKTRACE=1)
    // prints them where they happen, for working on lfm: a panic during unwinding aborts before any
    // answer is made, and only the panic's own message says where.
    QUIET.call_once(|| {
        if std::env::var_os("LFM_NATIVE_PANICS").is_none() { std::panic::set_hook(Box::new(|_| {})) }
        planes::install();
    });
    // SAFETY: the caller passes a buffer of exactly `len` bytes that outlives this call.
    let bytes = if req.is_null() { &[][..] } else { unsafe { std::slice::from_raw_parts(req, len) } };
    let out = util::Frame::parse(bytes)
        .and_then(|frame| std::panic::catch_unwind(|| f(&frame)).unwrap_or_else(|p| Err(format!("panic: {}", util::panic_message(&*p)))))
        .or_else(|e| util::answer(&serde_json::json!({ "error": e })))
        .unwrap_or_default();
    let boxed = out.into_boxed_slice();
    // SAFETY: `out_len` points at a size_t the caller owns.
    unsafe { *out_len = boxed.len() };
    Box::into_raw(boxed).cast()
}

/// Bundle and minify every stylesheet of a compile (see `css.rs`).
#[unsafe(no_mangle)]
pub extern "C" fn lfm_css_bundle(req: *const u8, len: usize, out_len: *mut usize) -> *mut u8 { call(req, len, out_len, css::bundle) }

/// Read every image's format and displayed size from its header (see `image.rs`).
#[unsafe(no_mangle)]
pub extern "C" fn lfm_image_probe(req: *const u8, len: usize, out_len: *mut usize) -> *mut u8 { call(req, len, out_len, image::probe) }

/// Decode each source once and write every requested variant (see `image.rs`).
#[unsafe(no_mangle)]
pub extern "C" fn lfm_image_encode(req: *const u8, len: usize, out_len: *mut usize) -> *mut u8 { call(req, len, out_len, image::encode) }

/// Parse pages as browsers do, into lfm's tree stream (see `html5.rs`).
#[unsafe(no_mangle)]
pub extern "C" fn lfm_html5_parse(req: *const u8, len: usize, out_len: *mut usize) -> *mut u8 { call(req, len, out_len, html5::parse) }

/// Paint pages as a visitor scrolls them, frame by frame (see `frames.rs`).
#[unsafe(no_mangle)]
pub extern "C" fn lfm_frames_render(req: *const u8, len: usize, out_len: *mut usize) -> *mut u8 { call(req, len, out_len, frames::render) }

/// Print laid-out documents as tagged PDFs, proven by rendering them back (see `pdf.rs`).
#[unsafe(no_mangle)]
pub extern "C" fn lfm_pdf_print(req: *const u8, len: usize, out_len: *mut usize) -> *mut u8 { call(req, len, out_len, pdf::print) }
/// Any PDF's pages as images, rendered by hayro (see `pdf.rs`).
#[unsafe(no_mangle)]
pub extern "C" fn lfm_pdf_pages(req: *const u8, len: usize, out_len: *mut usize) -> *mut u8 { call(req, len, out_len, pdf::pages) }

/// Style and lay out pages with Blitz, at every viewport in light and dark (see `style.rs`).
#[unsafe(no_mangle)]
pub extern "C" fn lfm_style_compute(req: *const u8, len: usize, out_len: *mut usize) -> *mut u8 { call(req, len, out_len, style::compute) }

/// `lfm tools inspect --after`: pages as their scripts leave them (see `script.rs`).
#[unsafe(no_mangle)]
pub extern "C" fn lfm_script_settle(req: *const u8, len: usize, out_len: *mut usize) -> *mut u8 { call(req, len, out_len, script::settle) }

/// Every pattern's matches in every text, for the copy rules (see `regex.rs`).
#[unsafe(no_mangle)]
pub extern "C" fn lfm_regex_scan(req: *const u8, len: usize, out_len: *mut usize) -> *mut u8 { call(req, len, out_len, regex::scan) }

/// Bits per paragraph of each window, alone and after reference texts, for copy.machine (see
/// `predict.rs`).
#[unsafe(no_mangle)]
pub extern "C" fn lfm_predict_measure(req: *const u8, len: usize, out_len: *mut usize) -> *mut u8 { call(req, len, out_len, predict::measure) }

/// Recalculate .xlsx workbooks in memory with Formualizer, every formula cell's value (see `recalc.rs`).
#[unsafe(no_mangle)]
pub extern "C" fn lfm_recalc_run(req: *const u8, len: usize, out_len: *mut usize) -> *mut u8 { call(req, len, out_len, recalc::run) }

/// Lay formulas out as SVG outlines with their MathML (see `math.rs`).
#[unsafe(no_mangle)]
pub extern "C" fn lfm_math_render(req: *const u8, len: usize, out_len: *mut usize) -> *mut u8 { call(req, len, out_len, math::render) }

/// Read a BibTeX or CSL-JSON source into entries (see `bib.rs`).
#[unsafe(no_mangle)]
pub extern "C" fn lfm_bib_parse(req: *const u8, len: usize, out_len: *mut usize) -> *mut u8 { call(req, len, out_len, bib::parse) }

/// Format citations and a bibliography in a CSL style (see `bib.rs`).
#[unsafe(no_mangle)]
pub extern "C" fn lfm_bib_format(req: *const u8, len: usize, out_len: *mut usize) -> *mut u8 { call(req, len, out_len, bib::format) }

/// Validate Office parts against their schemas with libxml2 (see `xsd.rs`).
#[unsafe(no_mangle)]
pub extern "C" fn lfm_xsd_check(req: *const u8, len: usize, out_len: *mut usize) -> *mut u8 { call(req, len, out_len, xsd::validate) }

/// Start compiling a format's schemas in the background, for a validation to come (see `xsd.rs`).
#[unsafe(no_mangle)]
pub extern "C" fn lfm_xsd_prepare(req: *const u8, len: usize, out_len: *mut usize) -> *mut u8 { call(req, len, out_len, xsd::prepare) }

/// Raw DEFLATE of every entry of the ZIP archives lfm writes, with their CRC-32 (see `deflate.rs`).
#[unsafe(no_mangle)]
pub extern "C" fn lfm_deflate_compress(req: *const u8, len: usize, out_len: *mut usize) -> *mut u8 { call(req, len, out_len, deflate::compress) }

/// Start watching a site for changes (see `watch.rs`).
#[unsafe(no_mangle)]
pub extern "C" fn lfm_watch_start(req: *const u8, len: usize, out_len: *mut usize) -> *mut u8 { call(req, len, out_len, watch::start) }

/// The next change under a watched site, coalesced (see `watch.rs`).
#[unsafe(no_mangle)]
pub extern "C" fn lfm_watch_next(req: *const u8, len: usize, out_len: *mut usize) -> *mut u8 { call(req, len, out_len, watch::next) }

/// Stop a watch (see `watch.rs`).
#[unsafe(no_mangle)]
pub extern "C" fn lfm_watch_stop(req: *const u8, len: usize, out_len: *mut usize) -> *mut u8 { call(req, len, out_len, watch::stop) }

/// Return an answer to Rust's allocator, with the length it was returned with.
#[unsafe(no_mangle)]
pub extern "C" fn lfm_rs_free(p: *mut u8, len: usize) {
    if !p.is_null() {
        // SAFETY: `p` and `len` are exactly what `call` returned from `Box<[u8]>::into_raw`.
        drop(unsafe { Box::from_raw(std::ptr::slice_from_raw_parts_mut(p, len)) });
    }
}

/// Fetch URLs over HTTP and HTTPS, for `lfm check <url>` and the tools (see `fetch.rs`).
#[unsafe(no_mangle)]
pub extern "C" fn lfm_fetch_get(req: *const u8, len: usize, out_len: *mut usize) -> *mut u8 { call(req, len, out_len, fetch::get) }
