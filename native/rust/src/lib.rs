//! lfm's Rust engines behind a C ABI. Requests and responses cross as NUL-terminated UTF-8 JSON; a
//! response is owned by this side until `lfm_rs_free` gives it back.
use std::ffi::{c_char, CStr, CString};

mod css;
mod image;
mod util;

/// The version of this archive, for `lfm version`.
#[unsafe(no_mangle)]
pub extern "C" fn lfm_rs_version() -> *const c_char {
    concat!(env!("CARGO_PKG_VERSION"), "\0").as_ptr().cast()
}

/// Run one engine call. Its answer is the engine's JSON, or `{"error": "…"}` when the request was
/// bad, the engine failed, or it panicked: a panic never crosses into OCaml and never goes unreported.
fn call(input: *const c_char, f: fn(&str) -> Result<String, String>) -> *mut c_char {
    static QUIET: std::sync::Once = std::sync::Once::new();
    // Panics are answers, not noise on lfm's stderr.
    QUIET.call_once(|| std::panic::set_hook(Box::new(|_| {})));
    let out = match unsafe { CStr::from_ptr(input) }.to_str() {
        Err(_) => Err("the request is not valid UTF-8".to_string()),
        Ok(s) => std::panic::catch_unwind(|| f(s)).unwrap_or_else(|p| Err(format!("panic: {}", util::panic_message(&*p)))),
    };
    let json = out.unwrap_or_else(|e| serde_json::json!({ "error": e }).to_string());
    CString::new(json).map(|c| c.into_raw()).unwrap_or(std::ptr::null_mut())
}

/// Bundle and minify every stylesheet of a compile (see `css.rs` for the JSON shapes).
#[unsafe(no_mangle)]
pub extern "C" fn lfm_css_bundle(request: *const c_char) -> *mut c_char { call(request, css::bundle) }

/// Read every image's format and displayed size from its header (see `image.rs`).
#[unsafe(no_mangle)]
pub extern "C" fn lfm_image_probe(request: *const c_char) -> *mut c_char { call(request, image::probe) }

/// Decode each source once and write every requested variant (see `image.rs`).
#[unsafe(no_mangle)]
pub extern "C" fn lfm_image_encode(request: *const c_char) -> *mut c_char { call(request, image::encode) }

/// Returns a response string to Rust's allocator.
#[unsafe(no_mangle)]
pub extern "C" fn lfm_rs_free(p: *mut c_char) {
    if !p.is_null() { drop(unsafe { CString::from_raw(p) }); }
}
