//! lfm's Rust engines behind a C ABI. Requests and responses cross as NUL-terminated UTF-8 JSON; a
//! response is owned by this side until `lfm_rs_free` gives it back.
use std::ffi::{c_char, CStr, CString};

mod css;
mod image;

/// The version of this archive, for `lfm version`.
#[unsafe(no_mangle)]
pub extern "C" fn lfm_rs_version() -> *const c_char {
    concat!(env!("CARGO_PKG_VERSION"), "\0").as_ptr().cast()
}

fn call(input: *const c_char, f: fn(&str) -> String) -> *mut c_char {
    let s = unsafe { CStr::from_ptr(input) }.to_string_lossy();
    // A panic must never cross into OCaml: it becomes an error response.
    let out = std::panic::catch_unwind(|| f(&s)).unwrap_or_else(|_| "{\"panic\":true}".to_string());
    CString::new(out).map(|c| c.into_raw()).unwrap_or(std::ptr::null_mut())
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
