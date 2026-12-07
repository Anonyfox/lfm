//! The archive's key reaches the code as LFM_NATIVE_KEY, set by native/ensure.sh. Plain cargo (tests,
//! clippy, an editor) has none: the crate's version with "-dev" stands in, so it always builds.
//!
//! The predictability model's reference texts (assets/references, design section 13) are counted
//! here, once, when lfm is built: the engine carries their counts, so no process ever counts them.

#[path = "src/predict_counts.rs"]
mod predict_counts;

use std::path::Path;

/// The references in the order the model reads them; a language has those that exist, in this order,
/// up to the first that does not.
const KINDS: [&str; 3] = ["generic", "current", "human"];

fn main() {
    println!("cargo:rerun-if-env-changed=LFM_NATIVE_KEY");
    if std::env::var_os("LFM_NATIVE_KEY").is_none() {
        let v = std::env::var("CARGO_PKG_VERSION").unwrap_or_default();
        println!("cargo:rustc-env=LFM_NATIVE_KEY={v}-dev");
    }
    references();
}

fn references() {
    let dir = Path::new("assets/references");
    println!("cargo:rerun-if-changed={}", dir.display());
    let out = std::path::PathBuf::from(std::env::var("OUT_DIR").expect("cargo sets OUT_DIR"));
    let mut langs: Vec<String> = std::fs::read_dir(dir)
        .expect("assets/references")
        .filter_map(|e| {
            let name = e.ok()?.file_name().into_string().ok()?;
            name.strip_prefix("generic-")?.strip_suffix(".txt").map(String::from)
        })
        .collect();
    langs.sort();
    let mut index = String::from("/// Each language's reference counts, encoded (see predict_counts.rs).\npub static REFERENCES: &[(&str, &[u8])] = &[\n");
    for lang in &langs {
        let texts: Vec<Vec<u8>> = KINDS
            .iter()
            .map_while(|k| {
                let p = dir.join(format!("{k}-{lang}.txt"));
                println!("cargo:rerun-if-changed={}", p.display());
                std::fs::read(p).ok()
            })
            .collect();
        let refs: Vec<&[u8]> = texts.iter().map(|t| t.as_slice()).collect();
        let file = out.join(format!("references-{lang}.bin"));
        std::fs::write(&file, predict_counts::encode(&refs)).expect("OUT_DIR is writable");
        index.push_str(&format!("    ({lang:?}, include_bytes!({:?})),\n", file.display().to_string()));
    }
    index.push_str("];\n");
    std::fs::write(out.join("references.rs"), index).expect("OUT_DIR is writable");
}
