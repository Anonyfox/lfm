//! The archive's key reaches the code as LFM_NATIVE_KEY, set by native/ensure.sh. Plain cargo (tests,
//! clippy, an editor) has none: the crate's version with "-dev" stands in, so it always builds.
fn main() {
    println!("cargo:rerun-if-env-changed=LFM_NATIVE_KEY");
    if std::env::var_os("LFM_NATIVE_KEY").is_none() {
        let v = std::env::var("CARGO_PKG_VERSION").unwrap_or_default();
        println!("cargo:rustc-env=LFM_NATIVE_KEY={v}-dev");
    }
}
