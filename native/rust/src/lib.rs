//! lfm's Rust engines behind a C ABI. Strings cross as NUL-terminated UTF-8 owned by this side.

/// The version of this archive, for `lfm version`.
#[unsafe(no_mangle)]
pub extern "C" fn lfm_rs_version() -> *const std::ffi::c_char {
    concat!(env!("CARGO_PKG_VERSION"), "\0").as_ptr().cast()
}
