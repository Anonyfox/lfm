//! The archive's key reaches the code as LFM_NATIVE_KEY, set by native/ensure.sh. Plain cargo (tests,
//! clippy, an editor) has none: the crate's version with "-dev" stands in, so it always builds.
//!
//! The predictability model's reference texts (assets/references, design section 13) are counted
//! here, once, when lfm is built: the engine carries their counts, so no process ever counts them.
//!
//! The scripts' platform (src/script.js) and Lantern with its driver are compiled to QuickJS bytecode
//! here, with the same QuickJS the engine runs them on: no process parses them.
//!
//! libxml2 (vendor/libxml2, only what XML Schema validation needs) and its glue (src/xsd.c) are
//! compiled into the archive, and the Office schemas (assets/ooxml) are indexed for xsd.rs: each
//! file with its target namespace, and every other name a schema imports it by.

// This build script embeds schemas and corpus data. It is not linked into lfm.
#![allow(clippy::disallowed_methods)]

#[path = "src/predict_counts.rs"]
mod predict_counts;

use std::path::Path;

/// The references in the order the model reads them; a language has those that exist, in this order,
/// up to the first that does not.
const KINDS: [&str; 3] = ["generic", "current", "human"];

fn main() {
    require_nasm();
    let platform = "../../lib/base/lfm_fs_platform.c";
    println!("cargo:rerun-if-changed={platform}");
    cc::Build::new().file(platform).compile("lfm_fs_platform");
    println!("cargo:rerun-if-env-changed=LFM_NATIVE_KEY");
    if std::env::var_os("LFM_NATIVE_KEY").is_none() {
        let v = std::env::var("CARGO_PKG_VERSION").unwrap_or_default();
        println!("cargo:rustc-env=LFM_NATIVE_KEY={v}-dev");
    }
    references();
    bytecode();
    libxml2();
    schemas();
}

/// The engine's JavaScript as QuickJS bytecode, without source text or line tables (page scripts
/// never see them, and they were most of what each page read in). Cargo.lock gives this script and
/// the engine the same rquickjs, so the bytes are what the engine's own QuickJS writes and reads.
fn bytecode() {
    let out = std::path::PathBuf::from(std::env::var("OUT_DIR").expect("cargo sets OUT_DIR"));
    let read = |f: &str| {
        println!("cargo:rerun-if-changed={f}");
        std::fs::read_to_string(f).unwrap_or_else(|e| panic!("{f}: {e}"))
    };
    let compile = |name: &str, source: String, file: &str| {
        let rt = rquickjs::Runtime::new().expect("a QuickJS runtime");
        let ctx = rquickjs::Context::full(&rt).expect("a QuickJS context");
        let bytes = ctx.with(|ctx| {
            rquickjs::Module::declare(ctx.clone(), name, source)
                .and_then(|m| m.write(rquickjs::WriteOptions { strip_source: true, strip_debug: true, ..Default::default() }))
                .unwrap_or_else(|e| {
                    let m = ctx.catch();
                    panic!("{name} does not compile: {e} {}", m.as_exception().and_then(|x| x.message()).unwrap_or_default())
                })
        });
        std::fs::write(out.join(file), bytes).expect("OUT_DIR is writable");
    };
    compile("lfm:platform", read("src/script.js"), "platform.qjs");
    // The bundle declares `var Lantern`: in a module that is the module's own, so it is made global
    // for the driver.
    let lantern = format!("{}\nglobalThis.Lantern = Lantern;\n{}", read("assets/lantern.js"), read("src/lantern_driver.js"));
    compile("lfm:lantern", lantern, "lantern.qjs");
}

/// libxml2's sources, as its meson build lists them for a library with schemas, regexps and patterns
/// and nothing else (vendor/libxml2/config.h and include/libxml/xmlversion.h say what is off).
const LIBXML2: [&str; 23] = [
    "buf.c", "chvalid.c", "dict.c", "entities.c", "encoding.c", "error.c", "globals.c", "hash.c", "list.c",
    "parser.c", "parserInternals.c", "SAX2.c", "threads.c", "tree.c", "uri.c", "valid.c", "xmlIO.c",
    "xmlmemory.c", "xmlstring.c", "pattern.c", "xmlregexp.c", "xmlschemas.c", "xmlschemastypes.c",
];

fn libxml2() {
    let dir = Path::new("vendor/libxml2");
    println!("cargo:rerun-if-changed={}", dir.display());
    println!("cargo:rerun-if-changed=src/xsd.c");
    let mut b = cc::Build::new();
    b.include(dir).include(dir.join("include")).warnings(false).opt_level(2).flag_if_supported("-fvisibility=hidden");
    for f in LIBXML2 {
        b.file(dir.join(f));
    }
    b.file("src/xsd.c");
    b.compile("lfm_xml2");
}

/// Fixes that let Microsoft's extension schemas compile against ECMA-376's transitional ones, applied
/// to the copies built in; the files in assets/ooxml stay as published. Microsoft's schemas were
/// written against the first edition, where a few simple types lived in SpreadsheetML's and
/// WordprocessingML's own namespaces (5th edition: the shared types), and where DrawingML's
/// ST_Percentage was an integer rather than a union (a union admits no range facets).
///
/// And one place where Excel is stricter than the transitional schema, as the Open XML SDK's schemas
/// (which model what Office accepts) are: a font's properties are a sequence in Excel's order, not
/// a choice in any order. Out of order, Excel repairs the file (Go lfm's excelize output did).
const SCHEMA_FIXES: [(&str, &str, &str); 4] = [
    ("sml.xsd", r#"<xsd:complexType name="CT_Font">
    <xsd:choice maxOccurs="unbounded">
      <xsd:element name="name" type="CT_FontName" minOccurs="0" maxOccurs="1"/>
      <xsd:element name="charset" type="CT_IntProperty" minOccurs="0" maxOccurs="1"/>
      <xsd:element name="family" type="CT_FontFamily" minOccurs="0" maxOccurs="1"/>
      <xsd:element name="b" type="CT_BooleanProperty" minOccurs="0" maxOccurs="1"/>
      <xsd:element name="i" type="CT_BooleanProperty" minOccurs="0" maxOccurs="1"/>
      <xsd:element name="strike" type="CT_BooleanProperty" minOccurs="0" maxOccurs="1"/>
      <xsd:element name="outline" type="CT_BooleanProperty" minOccurs="0" maxOccurs="1"/>
      <xsd:element name="shadow" type="CT_BooleanProperty" minOccurs="0" maxOccurs="1"/>
      <xsd:element name="condense" type="CT_BooleanProperty" minOccurs="0" maxOccurs="1"/>
      <xsd:element name="extend" type="CT_BooleanProperty" minOccurs="0" maxOccurs="1"/>
      <xsd:element name="color" type="CT_Color" minOccurs="0" maxOccurs="1"/>
      <xsd:element name="sz" type="CT_FontSize" minOccurs="0" maxOccurs="1"/>
      <xsd:element name="u" type="CT_UnderlineProperty" minOccurs="0" maxOccurs="1"/>
      <xsd:element name="vertAlign" type="CT_VerticalAlignFontProperty" minOccurs="0" maxOccurs="1"/>
      <xsd:element name="scheme" type="CT_FontScheme" minOccurs="0" maxOccurs="1"/>
    </xsd:choice>
  </xsd:complexType>"#, r#"<xsd:complexType name="CT_Font">
    <xsd:sequence>
      <xsd:element name="b" type="CT_BooleanProperty" minOccurs="0" maxOccurs="1"/>
      <xsd:element name="i" type="CT_BooleanProperty" minOccurs="0" maxOccurs="1"/>
      <xsd:element name="strike" type="CT_BooleanProperty" minOccurs="0" maxOccurs="1"/>
      <xsd:element name="condense" type="CT_BooleanProperty" minOccurs="0" maxOccurs="1"/>
      <xsd:element name="extend" type="CT_BooleanProperty" minOccurs="0" maxOccurs="1"/>
      <xsd:element name="outline" type="CT_BooleanProperty" minOccurs="0" maxOccurs="1"/>
      <xsd:element name="shadow" type="CT_BooleanProperty" minOccurs="0" maxOccurs="1"/>
      <xsd:element name="u" type="CT_UnderlineProperty" minOccurs="0" maxOccurs="1"/>
      <xsd:element name="vertAlign" type="CT_VerticalAlignFontProperty" minOccurs="0" maxOccurs="1"/>
      <xsd:element name="sz" type="CT_FontSize" minOccurs="0" maxOccurs="1"/>
      <xsd:element name="color" type="CT_Color" minOccurs="0" maxOccurs="1"/>
      <xsd:element name="name" type="CT_FontName" minOccurs="0" maxOccurs="1"/>
      <xsd:element name="family" type="CT_FontFamily" minOccurs="0" maxOccurs="1"/>
      <xsd:element name="charset" type="CT_IntProperty" minOccurs="0" maxOccurs="1"/>
      <xsd:element name="scheme" type="CT_FontScheme" minOccurs="0" maxOccurs="1"/>
    </xsd:sequence>
  </xsd:complexType>"#),
    (
        "sml.xsd",
        "</xsd:schema>",
        "<xsd:simpleType name=\"ST_Xstring\"><xsd:restriction base=\"s:ST_Xstring\"/></xsd:simpleType><xsd:simpleType name=\"ST_Guid\"><xsd:restriction base=\"s:ST_Guid\"/></xsd:simpleType></xsd:schema>",
    ),
    (
        "wml.xsd",
        "</xsd:schema>",
        "<xsd:simpleType name=\"ST_OnOff\"><xsd:restriction base=\"s:ST_OnOff\"/></xsd:simpleType><xsd:simpleType name=\"ST_HexColorRGB\"><xsd:restriction base=\"s:ST_HexColorRGB\"/></xsd:simpleType><xsd:simpleType name=\"ST_String\"><xsd:restriction base=\"s:ST_String\"/></xsd:simpleType><xsd:simpleType name=\"ST_UnsignedDecimalNumber\"><xsd:restriction base=\"s:ST_UnsignedDecimalNumber\"/></xsd:simpleType></xsd:schema>",
    ),
    ("ms-a14.xsd", "<xsd:restriction base=\"a:ST_Percentage\">", "<xsd:restriction base=\"a:ST_PercentageDecimal\">"),
];

/// The value of `attr="..."` in `tag` (a start tag's text).
fn attr<'a>(tag: &'a str, attr: &str) -> Option<&'a str> {
    let at = tag.find(&format!("{attr}=\""))? + attr.len() + 2;
    Some(&tag[at..at + tag[at..].find('"')?])
}

/// The start tags named `local` (with any prefix) in `xsd`.
fn tags<'a>(xsd: &'a str, local: &'a str) -> impl Iterator<Item = &'a str> + 'a {
    xsd.match_indices('<').filter_map(move |(i, _)| {
        let rest = &xsd[i + 1..];
        let name_end = rest.find(|c: char| c.is_whitespace() || c == '>' || c == '/')?;
        let name = &rest[..name_end];
        (name.rsplit(':').next() == Some(local)).then(|| &rest[..rest.find('>').unwrap_or(rest.len())])
    })
}

fn schemas() {
    let dir = Path::new("assets/ooxml");
    println!("cargo:rerun-if-changed={}", dir.display());
    let out = std::path::PathBuf::from(std::env::var("OUT_DIR").expect("cargo sets OUT_DIR"));
    let mut names: Vec<String> = std::fs::read_dir(dir)
        .expect("assets/ooxml")
        .filter_map(|e| e.ok()?.file_name().into_string().ok())
        .filter(|n| n.ends_with(".xsd"))
        .collect();
    names.sort();
    let mut files = Vec::new();
    for name in &names {
        let path = dir.join(name);
        println!("cargo:rerun-if-changed={}", path.display());
        // Ecma's files end their lines with CRLF; the fixes are written with LF.
        let mut text = std::fs::read_to_string(&path).expect("a schema is UTF-8").replace("\r\n", "\n");
        for (file, from, to) in SCHEMA_FIXES {
            if file == name {
                assert_eq!(text.matches(from).count(), 1, "{name}: the fix for {from:?} no longer applies");
                text = text.replace(from, to);
            }
        }
        let tns = tags(&text, "schema").next().and_then(|t| attr(t, "targetNamespace")).unwrap_or_default().to_string();
        files.push((name.clone(), tns, text));
    }
    // Every name a schema imports a namespace by that is not a file here: Microsoft's schemas use
    // their own file names (xlsheet.xsd, orel.xsd, ...) for namespaces these files hold.
    let mut aliases = std::collections::BTreeMap::new();
    for (_, _, text) in &files {
        for imp in tags(text, "import") {
            let (Some(ns), Some(loc)) = (attr(imp, "namespace"), attr(imp, "schemaLocation")) else { continue };
            let base = loc.rsplit('/').next().unwrap_or(loc);
            if names.iter().any(|n| n == base) { continue; }
            match files.iter().find(|(_, t, _)| t == ns) {
                Some((target, _, _)) => {
                    let prev = aliases.insert(base.to_string(), target.clone());
                    assert!(prev.is_none_or(|p| p == *target), "{base} names two namespaces");
                }
                None => panic!("a schema imports {ns} ({base}), which assets/ooxml does not hold"),
            }
        }
    }
    let mut index = String::from("/// Each schema: its name, target namespace and text (with SCHEMA_FIXES applied).\npub static FILES: &[(&str, &str, &[u8])] = &[\n");
    for (name, tns, text) in &files {
        let p = out.join(format!("ooxml-{name}"));
        std::fs::write(&p, text).expect("OUT_DIR is writable");
        index.push_str(&format!("    ({name:?}, {tns:?}, include_bytes!({:?})),\n", p.display().to_string()));
    }
    index.push_str("];\n/// Other names schemas import a file by, with the file.\npub static ALIASES: &[(&str, &str)] = &[\n");
    for (alias, target) in &aliases {
        index.push_str(&format!("    ({alias:?}, {target:?}),\n"));
    }
    index.push_str("];\n");
    std::fs::write(out.join("schemas.rs"), index).expect("OUT_DIR is writable");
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

/// mozjpeg encodes with libjpeg-turbo's SIMD code on x86 only when NASM assembles it: without NASM
/// its build leaves the SIMD out, with a warning cargo hides, and every JPEG lfm writes encodes
/// several times slower. An x86 build without NASM stops here and says what to install
/// (native/ensure.sh keys the archives by NASM's version).
fn require_nasm() {
    let arch = std::env::var("CARGO_CFG_TARGET_ARCH").unwrap_or_default();
    if arch != "x86_64" && arch != "x86" {
        return;
    }
    let version = std::process::Command::new("nasm")
        .arg("-v")
        .output()
        .ok()
        .filter(|o| o.status.success())
        .map(|o| String::from_utf8_lossy(&o.stdout).into_owned());
    match version {
        // mozjpeg-sys's own test: a version 0 NASM cannot assemble its SIMD.
        Some(v) if v.contains("NASM version") && !v.contains("NASM version 0.") => {}
        _ => panic!(
            "lfm's JPEG encoder (mozjpeg) needs NASM 2 or later on x86 for its SIMD code, or every JPEG encodes several times slower: install nasm (apt-get install nasm, brew install nasm) and build again"
        ),
    }
}
