//! The style model (design 6.5, section 13): every page styled by Blitz's Stylo cascade and laid out
//! by Taffy, at each viewport in light and dark and once with reduced motion, and every element's resolved values (what
//! `getComputedStyle` answers) for the properties the checks read, with its layout box.
//!
//! The site's files (stylesheets, fonts) travel once per call, shared by every page. Fonts are the
//! page's own and lfm's bundled ones ([`OWN`]); system fonts are never loaded, so the answer
//! depends only on the project. Pages are styled in parallel, one document each, reused across its
//! variants.
//!
//! A document's answer, little-endian u32 unless said otherwise:
//! - element count E, variant count V, property count P;
//! - the string table: count S, then each string as a u32 length and UTF-8 bytes;
//! - E name ids (each element's local name, in the string table);
//! - the row table: count R, then R rows of P string ids (one value per property);
//! - V × E row ids, `u32::MAX` where the element has no box (`display: none` or inside it,
//!   template content). The variants: each viewport in light, each in dark, then the first viewport
//!   in light with reduced motion requested;
//! - V × E boxes of five f32: x, y, width, height of the border box where it shows, in CSS pixels
//!   from the page's top left: after every 2D transform, for an inline element without a box of its
//!   own the union of its line fragments, inside an inline SVG the bounds usvg paints, as
//!   `getBoundingClientRect` answers on the unscrolled page; then the scale from the element's own
//!   units to the page's (the square root of its transforms' area scale), which sizes its text;
//! - V × E paint orders: the order Blitz paints elements in, `u32::MAX` for one it does not paint;
//! - the animations the page runs: count A, then each as its name's string id, flags (1: it
//!   moves things, changing a position or transform; 2: its first frame is invisible) and the
//!   string id of the first property it changes that lays the page out again ("" for none).
//!
//! - after the pseudo-elements, each variant's laid-out texts: count T, then each inline root as its
//!   element, its text's string id (white space collapsed, an inline box as U+FFFC), line count L
//!   and L byte ranges in the text, run count K and K runs: byte range, owning element, line, and
//!   x, y, width, height (f32) on the page, then the luminance of the ground under it where that is
//!   more than flat colours (10th, 50th and 90th percentile of its painted pixels, f32, -1 where not
//!   measured); then ink count I and I inks: an element whose runs filters show in another colour
//!   than its `color`, and that colour as straight sRGB RGBA from 0 to 1 (f32);
//! - what first families lack: count M, then each as the element, the family its `font-family`
//!   names first (declared with `@font-face`), the font that drew instead ("" for lfm's fallback)
//!   and the characters, as string ids.
//!
//! Elements are in document order, a template's contents in its place, as lfm's own trees have them.
use crate::util::{par_map_heaviest_first, Blob, Frame, Writer};
use blitz_dom::{BaseDocument, DocumentConfig, NodeId};
use blitz_html::HtmlDocument;
use blitz_traits::net::{NetHandler, NetProvider, Request as NetRequest};
use blitz_traits::shell::{ColorScheme, Viewport};
use parley::fontique::{Blob as FontBlob, Collection, CollectionOptions, SourceCache};
use serde::{Deserialize, Serialize};
use crate::util::FastMap as HashMap;
use std::collections::BTreeMap;
use std::sync::{Arc, LazyLock, OnceLock};
use style::properties::{LonghandId, PropertyDeclarationId, PropertyId};

/// lfm's own fonts, for every family a page does not ship, the same on every machine: Liberation
/// Serif, Sans and Mono in four styles each, whose letters are as wide as those of Times New Roman,
/// Arial and Courier New, the fonts browsers draw `serif`, `sans-serif` and `monospace` in, so text
/// in a generic family wraps where a browser wraps it; then Go Regular for characters they lack.
/// Each family's regular face comes first.
pub(crate) static OWN: [&[&[u8]]; 4] = [
    &[
        include_bytes!("../assets/liberation/LiberationSerif-Regular.ttf"),
        include_bytes!("../assets/liberation/LiberationSerif-Bold.ttf"),
        include_bytes!("../assets/liberation/LiberationSerif-Italic.ttf"),
        include_bytes!("../assets/liberation/LiberationSerif-BoldItalic.ttf"),
    ],
    &[
        include_bytes!("../assets/liberation/LiberationSans-Regular.ttf"),
        include_bytes!("../assets/liberation/LiberationSans-Bold.ttf"),
        include_bytes!("../assets/liberation/LiberationSans-Italic.ttf"),
        include_bytes!("../assets/liberation/LiberationSans-BoldItalic.ttf"),
    ],
    &[
        include_bytes!("../assets/liberation/LiberationMono-Regular.ttf"),
        include_bytes!("../assets/liberation/LiberationMono-Bold.ttf"),
        include_bytes!("../assets/liberation/LiberationMono-Italic.ttf"),
        include_bytes!("../assets/liberation/LiberationMono-BoldItalic.ttf"),
    ],
    &[include_bytes!("../assets/fallback.ttf")],
];

/// [`OWN`] as font blobs, made once: no copy of the bytes, and the same blob ids in every font
/// context, so each face is parsed into a font source once per process.
static OWN_BLOBS: LazyLock<Vec<Vec<FontBlob<u8>>>> = LazyLock::new(|| {
    OWN.iter().map(|faces| faces.iter().map(|&f| FontBlob::new(Arc::new(f) as Arc<dyn AsRef<[u8]> + Send + Sync>)).collect()).collect()
});

/// Blitz's Bullet face (Mozilla's), which list markers (disc, circle, square, the disclosure
/// triangles) are drawn in, as Firefox draws them: made once, as [`OWN_BLOBS`].
static BULLET_BLOB: LazyLock<FontBlob<u8>> = LazyLock::new(|| FontBlob::new(Arc::new(blitz_dom::BULLET_FONT) as Arc<dyn AsRef<[u8]> + Send + Sync>));

/// The family names of [`OWN`]'s first three, which SVG text in a generic family resolves to.
pub(crate) const OWN_NAMES: [&str; 3] = ["Liberation Serif", "Liberation Sans", "Liberation Mono"];

/// The face of [`OWN`] a `local()` source of `@font-face` names, as a browser finds an installed
/// font by its full or PostScript name: Arial, Helvetica, Times New Roman, Times, Courier New and
/// Courier (and the Liberation, Arimo, Tinos and Cousine names) as their Liberation twin, whose
/// letters are as wide, in the style the name says. Pages size a fallback with `size-adjust` on
/// `local(Arial)` so it takes the room the web font will; any other name is not there.
fn local_face(name: &str) -> Option<&'static [u8]> {
    let mut n: String = name.chars().filter(|c| c.is_ascii_alphanumeric()).collect::<String>().to_ascii_lowercase();
    for tail in ["psmt", "mt"] {
        if let Some(rest) = n.strip_suffix(tail) { n = rest.to_string(); break; }
    }
    let family = |base: &str| match base.strip_suffix("ps").unwrap_or(base) {
        "timesnewroman" | "times" | "liberationserif" | "tinos" => Some(0),
        "arial" | "helvetica" | "liberationsans" | "arimo" => Some(1),
        "couriernew" | "courier" | "liberationmono" | "cousine" => Some(2),
        _ => None,
    };
    // A style word ends the name, unless the name is a family without one ("Times New Roman").
    [("", 0), ("bolditalic", 3), ("boldoblique", 3), ("bold", 1), ("italic", 2), ("oblique", 2), ("regular", 0), ("roman", 0)]
        .into_iter()
        .find_map(|(suffix, style)| n.strip_suffix(suffix).and_then(family).map(|f| OWN[f][style]))
}

/// Registers [`OWN`] and the Bullet face (Blitz registers it only in a font context of its own
/// making) in `collection`, and gives every generic family its font first (Liberation
/// Serif for `serif` and `ui-serif`, Mono for `monospace` and `ui-monospace`, Sans for the rest, as
/// browsers draw `system-ui` and `cursive` in a sans face where they lack one), then Go Regular, the
/// other two and `extra` (the machine's faces screenshots draw what these lack in). A family list
/// that names no font the page ships ends in `serif` (Blitz appends it, as browsers use their
/// default font), so text always has glyphs to measure.
fn register_own(collection: &mut Collection, extra: &[parley::fontique::FamilyId]) {
    use parley::fontique::GenericFamily as G;
    let ids: Vec<_> = OWN_BLOBS.iter().map(|faces| {
        let mut id = None;
        for face in faces {
            for (f, _) in collection.register_fonts(face.clone(), None) { id.get_or_insert(f); }
        }
        id.expect("lfm's own fonts read")
    }).collect();
    collection.register_fonts(BULLET_BLOB.clone(), None);
    let (serif, sans, mono, go) = (ids[0], ids[1], ids[2], ids[3]);
    for &generic in G::all() {
        let first = match generic { G::Serif | G::UiSerif => serif, G::Monospace | G::UiMonospace => mono, _ => sans };
        let rest = [go, serif, sans, mono].into_iter().filter(move |&f| f != first);
        let mut list = vec![first];
        list.extend(rest);
        list.extend(extra.iter().copied().filter(|f| !ids.contains(f)));
        collection.set_generic_families(generic, list.into_iter());
    }
}

#[derive(Deserialize)]
struct FileIn { url: String, data_blob: Blob }

#[derive(Deserialize)]
struct DocIn {
    html_blob: Blob,
    base: String,
    /// The stylesheets the page blocks on, to split for its first screen (critical.rs).
    #[serde(default)]
    sheets: Vec<String>,
    /// Give each element that listens for input one input (section 14's interaction register):
    /// only pages judged at balanced or immersive need it.
    #[serde(default = "yes")]
    interact: bool,
}

fn yes() -> bool { true }

#[derive(Deserialize)]
pub struct Request { props: Vec<String>, #[serde(default)] relayout: Vec<String>, viewports: Vec<[u32; 2]>, files: Vec<FileIn>, #[serde(default)] paths: Vec<String>, #[serde(default)] sizes: Vec<(String, u64)>, #[serde(default)] split_any: bool, #[serde(default)] select: Option<String>, #[serde(default)] expand: bool, #[serde(default)] print: bool, docs: Vec<DocIn> }

/// What a call asks of every page besides its styles: whether a split is wanted whatever it gains
/// (lfm tools critical), and the elements a selector matches (lfm tools inspect).
/// With `print`, pages are printed documents (a printable's editions): the print media type, the one
/// viewport the paper's size, no dark or reduced-motion styling and no load to simulate.
struct Asked<'a> { split_any: bool, select: Option<&'a str>, print: bool }

#[derive(Serialize, Default)]
struct DocOut {
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<String>,
    #[serde(skip)]
    data: Vec<u8>,
    styles_blob: Blob,
    elements: usize,
    /// When stylesheets were to be split: "split" (the rules in critical_blob), "kept" or "failed",
    /// with why.
    #[serde(skip_serializing_if = "Option::is_none")]
    critical: Option<&'static str>,
    #[serde(skip_serializing_if = "Option::is_none")]
    critical_why: Option<String>,
    #[serde(skip)]
    critical_css: Vec<u8>,
    critical_blob: Blob,
    /// The page with its scripts run, when it has any.
    #[serde(skip_serializing_if = "Option::is_none")]
    script: Option<crate::script::Probe>,
    /// Lighthouse's metrics on its mobile settings (Lantern), or why they could not be computed.
    #[serde(skip_serializing_if = "Option::is_none")]
    metrics: Option<MetricsOut>,
    #[serde(skip_serializing_if = "Option::is_none")]
    metrics_error: Option<String>,
    /// The elements the asked selector matches, by index; or why it matches nothing.
    #[serde(skip_serializing_if = "Option::is_none")]
    selected: Option<Vec<u32>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    select_error: Option<String>,
    /// The page at the widest screen in light, painted whole at a quarter of its CSS pixels (at most
    /// [`PAINT_TALLEST`] CSS pixels down), as RGB in `paint_blob`: its width and height.
    #[serde(skip_serializing_if = "Option::is_none")]
    paint: Option<[u32; 2]>,
    #[serde(skip)]
    paint_rgb: Vec<u8>,
    paint_blob: Blob,
}

/// How much of the page design.machine reads, in CSS pixels, and at what scale.
const PAINT_TALLEST: f64 = 12_000.0;
const PAINT_SCALE: f64 = 0.25;

/// FCP, LCP, Speed Index, TBT and TTI in milliseconds; CLS as Chrome scores it.
#[derive(Serialize)]
struct MetricsOut { fcp: f64, lcp: f64, si: f64, tbt: f64, tti: f64, cls: f64 }

/// Where a page's own answer (its [DocOut] as JSON) lies.
#[derive(Serialize)]
struct DocRef { doc_blob: Blob }

#[derive(Serialize)]
struct Response { docs: Vec<DocRef>, variants: usize, props: Vec<String> }

/// The compiler's files for one page, served to Blitz from memory: nothing is fetched.
#[derive(Default)]
pub(crate) struct MemNet {
    /// Pictures as they are, for what people see: a print, a screenshot. Otherwise as [`preview`]s,
    /// for checks.
    pub(crate) whole: bool,
    pub(crate) files: HashMap<String, bytes::Bytes>,
    /// Every URL the site serves, its pages included: what exists for a script's request whose
    /// body is not among the files. Empty when that is unknown (a page fetched by URL).
    pub(crate) paths: std::collections::HashSet<String>,
    /// Every served file's size in bytes, as shipped: what a request for it transfers.
    pub(crate) sizes: HashMap<String, u64>,
    /// Some file names the colour scheme (see `names_scheme`).
    pub(crate) scheme: bool,
    /// Some file mentions the reduced-motion preference.
    pub(crate) reduce: bool,
    /// Text files' gzipped sizes, compressed once per call (see `lantern::transfer`).
    pub(crate) gzipped: std::sync::Mutex<HashMap<String, u64>>,
}

/// The bytes of a `data:` URL: base64 or percent-encoded, after the first comma; `None` when it is
/// not one or does not decode. lfm ships small images and fonts inline as these.
pub(crate) fn data_url(url: &str) -> Option<Vec<u8>> {
    let rest = url.get(..5).filter(|s| s.eq_ignore_ascii_case("data:")).map(|_| &url[5..])?;
    let (meta, body) = rest.split_once(',')?;
    let base64 = meta.split(';').any(|p| p.trim().eq_ignore_ascii_case("base64"));
    // Percent-decoding comes first in both forms (a base64 body may be escaped too).
    let mut raw = Vec::with_capacity(body.len());
    let b = body.as_bytes();
    let mut i = 0;
    while i < b.len() {
        let hex = |c: u8| (c as char).to_digit(16).map(|d| d as u8);
        match (b[i], b.get(i + 1).copied().and_then(hex), b.get(i + 2).copied().and_then(hex)) {
            (b'%', Some(h), Some(l)) => { raw.push(h * 16 + l); i += 3; }
            (c, _, _) => { raw.push(c); i += 1; }
        }
    }
    if !base64 { return Some(raw); }
    let value = |c: u8| match c {
        b'A'..=b'Z' => Some(c - b'A'), b'a'..=b'z' => Some(c - b'a' + 26), b'0'..=b'9' => Some(c - b'0' + 52),
        b'+' | b'-' => Some(62), b'/' | b'_' => Some(63), _ => None,
    };
    let mut out = Vec::with_capacity(raw.len() * 3 / 4);
    let (mut acc, mut bits) = (0u32, 0u32);
    for c in raw.into_iter().filter(|c| !c.is_ascii_whitespace() && *c != b'=') {
        acc = (acc << 6) | value(c)? as u32;
        bits += 6;
        if bits >= 8 { bits -= 8; out.push((acc >> bits) as u8); acc &= (1 << bits) - 1; }
    }
    Some(out)
}

/// An image as Blitz paints it: decoded once per process, shrunk to at most 480 px wide (plenty
/// for grounds and frames painted at reduced scale), and answered as "LFMRGBAN" (the natural size,
/// then the pixels'), so pages lay it out at its own size without decoding it again. The compiler
/// hands over "LFMIMAGE", the natural width and height, then a smaller rendition's bytes; a raster
/// as it ships (`lfm check` of a built folder) is its own rendition. `None` for what is not a
/// raster, does not decode, or is wanted `whole`: Blitz then reads the bytes itself.
fn preview(url: &str, data: &bytes::Bytes, whole: bool) -> Option<bytes::Bytes> {
    use std::hash::{Hash, Hasher};
    static DECODED: std::sync::LazyLock<std::sync::Mutex<HashMap<u64, bytes::Bytes>>> =
        std::sync::LazyLock::new(Default::default);
    let raster = || {
        let path = url.split(['?', '#']).next().unwrap_or("").to_ascii_lowercase();
        [".png", ".jpg", ".jpeg", ".webp", ".gif"].iter().any(|e| path.ends_with(e))
    };
    let (natural, encoded) = if data.len() >= 16 && &data[..8] == b"LFMIMAGE" {
        let u = |k: usize| u32::from_le_bytes(data[k..k + 4].try_into().unwrap());
        (Some((u(8), u(12))), &data[16..])
    } else if !whole && raster() {
        (None, &data[..])
    } else {
        return None;
    };
    let key = { let mut h = std::collections::hash_map::DefaultHasher::new(); data.hash(&mut h); h.finish() };
    if let Some(b) = crate::util::lock(&DECODED).get(&key) { return Some(b.clone()); }
    let image = image::ImageReader::new(std::io::Cursor::new(encoded)).with_guessed_format().ok()?.decode().ok()?;
    let (width, height) = natural.unwrap_or((image.width(), image.height()));
    let image = if image.width() > 480 { image.thumbnail(480, u32::MAX) } else { image };
    let rgba = image.into_rgba8();
    let mut out = Vec::with_capacity(24 + rgba.len());
    out.extend_from_slice(b"LFMRGBAN");
    for v in [width, height, rgba.width(), rgba.height()] { out.extend_from_slice(&v.to_le_bytes()); }
    out.extend_from_slice(rgba.as_raw());
    let out = bytes::Bytes::from(out);
    // Bounded for long-running processes (lfm dev, the agent service): past 256 MB of pixels it
    // starts over, and what is in use is decoded again on demand.
    let mut cache = crate::util::lock(&DECODED);
    if cache.values().map(|b| b.len()).sum::<usize>() > 256 << 20 { cache.clear(); }
    cache.insert(key, out.clone());
    Some(out)
}

type UrlMemo = HashMap<String, Option<bytes::Bytes>>;
static DECODED: std::sync::LazyLock<std::sync::Mutex<(UrlMemo, usize)>> = std::sync::LazyLock::new(Default::default);

pub(crate) fn forget_urls() {
    *crate::util::lock(&DECODED) = Default::default();
}

/// [data_url], decoded once per process: every document of a page, and every page of a site,
/// repeats its inline images and fonts. Kept up to 64 MB of URLs, then started over.
fn data_url_bytes(url: &str) -> Option<bytes::Bytes> {
    if url.get(..5).is_none_or(|s| !s.eq_ignore_ascii_case("data:")) { return None; }
    if let Some(b) = crate::util::lock(&DECODED).0.get(url) { return b.clone(); }
    let b = data_url(url).map(bytes::Bytes::from);
    let mut memo = crate::util::lock(&DECODED);
    if memo.1 > 64 << 20 { *memo = Default::default(); }
    memo.1 += url.len();
    memo.0.insert(url.to_string(), b.clone());
    b
}

impl NetProvider for MemNet {
    fn fetch(&self, _doc: usize, req: NetRequest, h: Box<dyn NetHandler>) {
        let url = req.url.to_string();
        if let Some(bytes) = data_url_bytes(&url) {
            return h.bytes(url, bytes);
        }
        match self.files.get(&url) {
            Some(b) => match preview(&url, b, self.whole) {
                Some(p) => h.bytes(url, p),
                None if b.starts_with(b"LFMIMAGE") => h.error(url, "the image's rendition does not decode".into()),
                None => h.bytes(url, b.clone()),
            },
            None => h.error(url, "not part of the build".into()),
        }
    }
}

/// Stylo's preferences as Blitz sets them (the properties browsers have that Servo keeps behind
/// preferences: backdrop-filter, masks, scroll-behavior and more), before any property name is read;
/// and SVG text drawn with the fallback, as every other text is, never with the system's fonts.
pub(crate) fn prefs() {
    let _ = blitz_dom::UserAgentStylesheet::default_sheet();
    blitz_dom::util::set_svg_cache(crate::memory::svg);
    let faces = OWN.iter().flat_map(|f| f.iter()).map(|&f| Arc::new(f) as Arc<dyn AsRef<[u8]> + Send + Sync>);
    blitz_dom::util::set_svg_fonts(faces.collect(), OWN_NAMES);
    blitz_dom::net::set_local_fonts(local_face);
}

/// One font context for every document: lfm's own fonts registered once, never system fonts.
pub(crate) fn font_context() -> parley::FontContext {
    static CX: OnceLock<parley::FontContext> = OnceLock::new();
    CX.get_or_init(|| {
        let mut cx = parley::FontContext {
            source_cache: SourceCache::new_shared(),
            collection: Collection::new(CollectionOptions { shared: true, system_fonts: false }),
        };
        register_own(&mut cx.collection, &[]);
        cx
    })
    .clone()
}

/// The font files screenshots draw what lfm's font lacks from, in order, when the machine has them:
/// each system's symbol, math and CJK faces (arrows, checks, stars, other scripts). Read from the
/// standard font folders by file name: no font service, the same answer on every run.
pub(crate) const SYSTEM_FACES: &[&str] = &[
    // macOS
    "/System/Library/Fonts/Apple Symbols.ttf",
    "/System/Library/Fonts/Supplemental/STIXTwoMath.otf",
    "/System/Library/Fonts/Supplemental/Arial Unicode.ttf",
    // Windows
    "C:\\Windows\\Fonts\\seguisym.ttf",
    "C:\\Windows\\Fonts\\cambria.ttc",
    "C:\\Windows\\Fonts\\msyh.ttc",
    "C:\\Windows\\Fonts\\malgun.ttf",
    // Linux, found anywhere under the font folders
    "DejaVuSans.ttf",
    "NotoSansSymbols-Regular.ttf",
    "NotoSansSymbols2-Regular.ttf",
    "NotoSansMath-Regular.ttf",
    "NotoSansCJK-Regular.ttc",
    "Symbola.ttf",
];

/// The emoji faces, as [`SYSTEM_FACES`]: large (Apple's is 190 MB), so read only for a page that
/// has emoji.
const EMOJI_FACES: &[&str] = &[
    "/System/Library/Fonts/Apple Color Emoji.ttc",
    "C:\\Windows\\Fonts\\seguiemj.ttf",
    "NotoColorEmoji.ttf",
];

pub(crate) fn face_names(emoji: bool) -> Vec<&'static str> {
    SYSTEM_FACES.iter().chain(if emoji { EMOJI_FACES } else { &[] }).copied().collect()
}

/// Unicode's Default_Ignorable_Code_Point (DerivedCoreProperties): characters a renderer draws
/// nothing for when the font has no glyph, so no font needs one - a soft hyphen, joiners,
/// directional marks and isolates (U+2066), variation selectors, tags.
fn default_ignorable(c: char) -> bool {
    matches!(c as u32,
        0xAD | 0x34F | 0x61C | 0x115F..=0x1160 | 0x17B4..=0x17B5 | 0x180B..=0x180F | 0x200B..=0x200F
        | 0x202A..=0x202E | 0x2060..=0x206F | 0x3164 | 0xFE00..=0xFE0F | 0xFEFF | 0xFFA0 | 0xFFF0..=0xFFF8
        | 0x1BCA0..=0x1BCA3 | 0x1D173..=0x1D17A | 0xE0000..=0xE0FFF)
}

/// What a page needs drawn beyond lfm's own font: nothing, the machine's symbol and script faces,
/// or those and its emoji face. Read from the page's text and its stylesheets (`content: "↗"`), so a
/// page lfm's font covers loads no system font (they are large: reading them costs more than
/// painting a page).
#[derive(Clone, Copy, PartialEq)]
pub(crate) enum Faces { Own, System, Emoji }

pub(crate) fn faces_for<'a>(texts: impl Iterator<Item = &'a str> + Clone) -> Faces {
    if texts.clone().any(|t| t.chars().any(emoji)) { return Faces::Emoji; }
    let odd: std::collections::BTreeSet<char> = texts.flat_map(|t| t.chars()).filter(|c| !c.is_ascii() && !c.is_whitespace() && !c.is_control()).collect();
    let lacking = OWN.iter().fold(odd.into_iter().collect::<String>(), |rest, faces| blitz_dom::lfm_fonts::uncovered(faces[0], 0, rest.chars()));
    if lacking.is_empty() { Faces::Own } else { Faces::System }
}

/// The font context screenshots paint with: lfm's own font first, as the checks measure, then (for
/// [`Faces::System`]) the machine's symbol and CJK faces for what no page font and not lfm's has
/// (↗, ✓, ★, other scripts), as a browser on that machine draws them, and (for [`Faces::Emoji`]) its
/// emoji face too. Text lfm's font covers lays out exactly as the checks measure it.
pub(crate) fn painting_font_context(bytes: impl Iterator<Item = Vec<u8>>) -> parley::FontContext {
        let mut cx = parley::FontContext {
            source_cache: SourceCache::new_shared(),
            collection: Collection::new(CollectionOptions { shared: true, system_fonts: false }),
        };
        let mut families = Vec::new();
        for bytes in bytes {
            for (id, _) in cx.collection.register_fonts(FontBlob::new(Arc::new(bytes)), None) {
                if !families.contains(&id) { families.push(id); }
            }
        }
        register_own(&mut cx.collection, &families);
        cx
}

/// Strings and rows, each stored once.
#[derive(Default)]
struct Interner { strings: Vec<String>, ids: HashMap<String, u32>, rows: Vec<Vec<u32>>, row_ids: HashMap<Vec<u32>, u32> }

impl Interner {
    fn string(&mut self, s: String) -> u32 {
        if let Some(&i) = self.ids.get(&s) { return i; }
        let i = self.strings.len() as u32;
        self.ids.insert(s.clone(), i);
        self.strings.push(s);
        i
    }
    fn row(&mut self, r: Vec<u32>) -> u32 {
        if let Some(&i) = self.row_ids.get(&r) { return i; }
        let i = self.rows.len() as u32;
        self.row_ids.insert(r.clone(), i);
        self.rows.push(r);
        i
    }
}

/// Every element in document order, template contents in their template's place.
pub(crate) fn elements(doc: &BaseDocument) -> Vec<NodeId> {
    let mut out = Vec::new();
    let mut stack = vec![doc.root_node().id];
    // Children are pushed in reverse, so they come off the stack in order.
    while let Some(id) = stack.pop() {
        let Some(node) = doc.get_node(id) else { continue };
        let mut kids: Vec<NodeId> = node.children.iter().copied().collect();
        if let Some(el) = node.element_data() {
            out.push(id);
            if let Some(t) = el.template_contents
                && let Some(frag) = doc.get_node(t)
            {
                kids.extend(frag.children.iter().copied());
            }
        }
        stack.extend(kids.into_iter().rev());
    }
    out
}

/// What a row's values depend on: the addresses of every style struct. Stylo shares a struct among
/// elements styled alike, so equal keys are equal values; every struct is in the key, so a property
/// a rule reads can never be missed (the counters struct, which holds `content`, once was).
fn key(s: &style::properties::ComputedValues) -> [usize; 21] {
    fn at<T>(r: &T) -> usize { r as *const T as usize }
    [
        at(s.get_background()), at(s.get_border()), at(s.get_box()), at(s.get_column()),
        at(s.get_counters()), at(s.get_effects()), at(s.get_font()), at(s.get_inherited_box()),
        at(s.get_inherited_svg()), at(s.get_inherited_table()), at(s.get_inherited_text()),
        at(s.get_inherited_ui()), at(s.get_list()), at(s.get_margin()), at(s.get_outline()),
        at(s.get_padding()), at(s.get_position()), at(s.get_svg()), at(s.get_table()),
        at(s.get_text()), at(s.get_ui()),
    ]
}

/// A plane's map onto the page, as kurbo writes an affine map's coefficients and a perspective's
/// last row: x' = (a x + c y + e) / w, y' = (b x + d y + f) / w, w = g x + h y + i. Affine maps
/// (g = h = 0, i = 1) compose and bound exactly as plain affine arithmetic does.
#[derive(Clone, Copy)]
struct Affine([f64; 9]);

impl Affine {
    const IDENTITY: Affine = Affine([1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0]);

    /// kurbo's coefficients.
    fn new(c: [f64; 6]) -> Affine { Affine([c[0], c[1], c[2], c[3], c[4], c[5], 0.0, 0.0, 1.0]) }

    /// A homography as [`blitz_dom::lfm_space::H3`] writes it.
    fn projective(h: blitz_dom::lfm_space::H3) -> Affine { Affine([h[0], h[3], h[1], h[4], h[2], h[5], h[6], h[7], h[8]]) }

    fn affine(self) -> bool { let [.., g, h, i] = self.0; g == 0.0 && h == 0.0 && i == 1.0 }

    fn then(self, o: Affine) -> Affine {
        let [a, b, c, d, e, f, g, h, i] = self.0;
        let [oa, ob, oc, od, oe, of, og, oh, oi] = o.0;
        if self.affine() && o.affine() {
            return Affine::new([a * oa + c * ob, b * oa + d * ob, a * oc + c * od, b * oc + d * od, a * oe + c * of + e, b * oe + d * of + f]);
        }
        Affine([
            a * oa + c * ob + e * og, b * oa + d * ob + f * og,
            a * oc + c * od + e * oh, b * oc + d * od + f * oh,
            a * oe + c * of + e * oi, b * oe + d * of + f * oi,
            g * oa + h * ob + i * og, g * oc + h * od + i * oh, g * oe + h * of + i * oi,
        ])
    }

    fn translate(x: f64, y: f64) -> Affine { Affine::new([1.0, 0.0, 0.0, 1.0, x, y]) }

    /// Whether the map only moves things.
    fn moves_only(self) -> bool { let [a, b, c, d, ..] = self.0; a == 1.0 && b == 0.0 && c == 0.0 && d == 1.0 && self.affine() }

    /// How much the map scales lengths at (x, y): the square root of how much it scales areas.
    fn scale_at(self, x: f64, y: f64) -> f32 {
        let [a, b, c, d, e, f, g, h, i] = self.0;
        if self.affine() { return (a * d - b * c).abs().sqrt() as f32; }
        // The Jacobian of the projection at the point.
        let w = g * x + h * y + i;
        if w <= 1e-9 { return 0.0; }
        let (px, py) = ((a * x + c * y + e) / w, (b * x + d * y + f) / w);
        let (j11, j12, j21, j22) = ((a - g * px) / w, (c - h * px) / w, (b - g * py) / w, (d - h * py) / w);
        (j11 * j22 - j12 * j21).abs().sqrt() as f32
    }

    fn scale(self) -> f32 { self.scale_at(0.0, 0.0) }

    /// A box after the map: x, y, width, height of its bounds, and the map's scale.
    fn place(self, x0: f64, y0: f64, x1: f64, y1: f64) -> [f32; 5] {
        let [x, y, w, h] = self.bbox(x0, y0, x1, y1);
        [x, y, w, h, self.scale_at((x0 + x1) / 2.0, (y0 + y1) / 2.0)]
    }

    /// The bounding box of a rectangle after the map: x, y, width, height. Under a perspective,
    /// what lies behind the viewer is cut off first, as browsers clip it.
    fn bbox(self, x0: f64, y0: f64, x1: f64, y1: f64) -> [f32; 4] {
        let [a, b, c, d, e, f, g, h, i] = self.0;
        let (mut l, mut t, mut r, mut bm) = (f64::MAX, f64::MAX, f64::MIN, f64::MIN);
        if self.affine() {
            let pts = [(x0, y0), (x1, y0), (x0, y1), (x1, y1)].map(|(x, y)| (a * x + c * y + e, b * x + d * y + f));
            for (x, y) in pts { l = l.min(x); t = t.min(y); r = r.max(x); bm = bm.max(y); }
        } else {
            const NEAR: f64 = 1e-6;
            let corners = [(x0, y0), (x1, y0), (x1, y1), (x0, y1)];
            let w = |(x, y): (f64, f64)| g * x + h * y + i;
            let mut add = |(x, y): (f64, f64)| {
                let ww = w((x, y));
                let (px, py) = ((a * x + c * y + e) / ww, (b * x + d * y + f) / ww);
                l = l.min(px); t = t.min(py); r = r.max(px); bm = bm.max(py);
            };
            for k in 0..4 {
                let (p, q) = (corners[k], corners[(k + 1) % 4]);
                let (wp, wq) = (w(p), w(q));
                if wp > NEAR { add(p); }
                if (wp > NEAR) != (wq > NEAR) {
                    let s = (NEAR - wp) / (wq - wp);
                    add((p.0 + s * (q.0 - p.0), p.1 + s * (q.1 - p.1)));
                }
            }
            if l > r { return [0.0; 4]; }
        }
        [l as f32, t as f32, (r - l) as f32, (bm - t) as f32]
    }
}

/// Where a node's border box sits on the page: the map from its own box to the page's top left,
/// through every containing block's offset and scroll, and every transform on the way, as
/// `getBoundingClientRect` places it with the page unscrolled. 3D transforms show through their
/// flattening ([`blitz_dom::lfm_space`]); in a `preserve-3d` block's space, matrices compose
/// before they flatten. Each block's map is computed once per variant.
fn placed(doc: &BaseDocument, id: NodeId, memo: &mut Places) -> Affine { place3(doc, id, memo).page }

/// A node's map onto the page, and where it keeps its children in its 3D space, the space's own
/// map onto the page and the node's matrix in it.
#[derive(Clone)]
struct Placed {
    page: Affine,
    space: Option<Box<(Affine, blitz_dom::lfm_space::M4)>>,
}

fn place3(doc: &BaseDocument, id: NodeId, memo: &mut Places) -> Placed {
    use blitz_dom::lfm_space as sp;
    if let Some(p) = memo.get(id) { return p; }
    let Some(node) = doc.get_node(id) else { return Placed { page: Affine::IDENTITY, space: None } };
    let loc = node.final_layout().location;
    let cb = node.containing_block().and_then(|cb| doc.get_node(cb));
    let (outer, s) = match cb {
        Some(cb) => (place3(doc, cb.id, memo), *cb.scroll_offset()),
        None => (Placed { page: Affine::IDENTITY, space: None }, blitz_dom::Point { x: 0.0, y: 0.0 }),
    };
    let at = (loc.x as f64 - s.x, loc.y as f64 - s.y);
    let own = sp::own(node);
    let flat = |m: &sp::M4| Affine::projective(sp::flatten(m));
    let p = if let Some(space) = &outer.space {
        // In the containing block's 3D space.
        let m = sp::in_block(node, cb, at).then(&space.1);
        Placed { page: space.0.then(flat(&m)), space: sp::preserves_3d(node).then(|| Box::new((space.0, m))) }
    } else if own.as_ref().is_some_and(sp::is_3d) || (own.is_some() && cb.and_then(sp::perspective).is_some()) {
        let m = sp::in_block(node, cb, at);
        Placed { page: outer.page.then(flat(&m)), space: sp::preserves_3d(node).then(|| Box::new((outer.page, m))) }
    } else {
        let mut a = outer.page.then(Affine::translate(-s.x, -s.y)).then(Affine::translate(loc.x as f64, loc.y as f64));
        if let Some(t) = node.transform().as_deref() { a = a.then(Affine::new(t.as_coeffs())); }
        let space = sp::preserves_3d(node).then(|| Box::new((outer.page, sp::in_block(node, cb, at))));
        Placed { page: a, space }
    };
    memo.insert(id, p.clone());
    p
}

/// Each node's map from its own box to the page, as [placed] computes it, by the node's slot (the
/// id's low 32 bits; a document numbers its slots densely), with the id to tell a reused slot.
/// One for many rects of a document; a single rect walks its containing blocks and keeps nothing
/// ([Places::none]), since a table as long as the document would cost more than the walk.
pub(crate) struct Places { slots: Vec<Option<(NodeId, Placed)>>, keep: bool }

impl Default for Places {
    fn default() -> Self { Places { slots: Vec::new(), keep: true } }
}

impl Places {
    fn none() -> Self { Places { slots: Vec::new(), keep: false } }
    fn get(&self, id: NodeId) -> Option<Placed> {
        match self.slots.get(id.as_u64() as u32 as usize) { Some(Some((n, p))) if *n == id => Some(p.clone()), _ => None }
    }
    fn insert(&mut self, id: NodeId, p: Placed) {
        if !self.keep { return; }
        let i = id.as_u64() as u32 as usize;
        if i >= self.slots.len() { self.slots.resize(i + 1, None); }
        self.slots[i] = Some((id, p));
    }
}

/// The box `getBoundingClientRect` answers for a node, as the page is scrolled now: Blitz's own
/// rect (an inline element's line fragments united), or, under a transform, the transformed box.
/// For many nodes of one document as it is, [client_rect_in] with one [Places] places each
/// containing block once.
pub(crate) fn client_rect(doc: &BaseDocument, id: NodeId) -> Option<[f64; 4]> {
    client_rect_in(doc, id, &mut Places::none())
}

/// [client_rect] with the placements kept in `memo`, for many nodes of one document as it is now.
pub(crate) fn client_rect_in(doc: &BaseDocument, id: NodeId, memo: &mut Places) -> Option<[f64; 4]> {
    let node = doc.get_node(id)?;
    let size = node.final_layout().size;
    let a = placed(doc, id, memo);
    if a.moves_only() {
        let r = doc.get_client_bounding_rect(id)?;
        return Some([r.x, r.y, r.width, r.height]);
    }
    let [x, y, w, h] = a.bbox(0.0, 0.0, size.width as f64, size.height as f64);
    let s = doc.viewport_scroll();
    Some([x as f64 - s.x, y as f64 - s.y, w as f64, h as f64])
}

/// One inline root's laid-out text: what it reads after white space collapses, where each line
/// starts and ends in it, and each run of glyphs with the element that owns it and where it shows.
#[derive(Clone)]
struct RootText {
    root: u32,
    text: String,
    /// Byte ranges in `text`, one per line, top to bottom.
    lines: Vec<(u32, u32)>,
    /// Byte range, owning element, line, and x, y, width, height on the page.
    runs: Vec<(u32, u32, u32, u32, [f32; 4])>,
    /// Per run, the relative luminance of what it stands on, when that is more than flat colours:
    /// the 10th, 50th and 90th percentile of the painted pixels under it; -1 where not measured.
    grounds: Vec<[f32; 3]>,
    /// The elements owning runs here whose ink filters around them change: each with the colour
    /// it shows in (see [`filter_inks`]).
    inks: Vec<(u32, [f32; 4])>,
    /// Characters the element's first family (a font the page ships) has no glyph for, so
    /// another font draws them: owning element, that family, the font that drew them ("" for the
    /// fallback), the characters.
    misses: Vec<(u32, String, String, String)>,
}

/// One inline root's lines in its own coordinates (parley's, before scale and inset), with what
/// they hold: the same in every variant whose lines have the same shape, so they are walked once.
struct RootLocal {
    /// Each line's bytes, advance and baseline: equal shapes, equal runs.
    shape: Vec<(u32, u32, u32, u32)>,
    lines: Vec<(u32, u32)>,
    /// Byte range, owning element, line, and left, top, right, bottom.
    runs: Vec<(u32, u32, u32, u32, [f64; 4])>,
    /// The inline elements without a box of their own, each with the union of its fragments on
    /// each line it reaches, by element and line.
    spans: Vec<(NodeId, u32, [f64; 4])>,
    /// Characters drawn in another font than their element's first family (see [`RootText`]).
    misses: Vec<(u32, String, String, String)>,
    /// Each line's middle on its block axis, in layout units: where vertical-lr turns it.
    mids: Vec<f64>,
}

/// A root's lines walked: every glyph run with the element it belongs to and its own bytes, and
/// the union of each inline element's fragments. Walking a line's items builds its glyph runs,
/// the cost [`RootLocal`] saves.
/// A character browsers draw as an emoji, from the emoji font (Unicode's Emoji_Presentation):
/// pictographs from U+1F000 and the few older symbols that default to it (⚡, ⌛, ✅, ⭐…).
pub(crate) fn emoji(c: char) -> bool {
    let u = c as u32;
    (0x1F000..=0x1FAFF).contains(&u)
        || matches!(u,
            0x231A..=0x231B | 0x23E9..=0x23EC | 0x23F0 | 0x23F3 | 0x25FD..=0x25FE | 0x2614..=0x2615
            | 0x2648..=0x2653 | 0x267F | 0x2693 | 0x26A1 | 0x26AA..=0x26AB | 0x26BD..=0x26BE
            | 0x26C4..=0x26C5 | 0x26CE | 0x26D4 | 0x26EA | 0x26F2..=0x26F3 | 0x26F5 | 0x26FA | 0x26FD
            | 0x2705 | 0x270A..=0x270B | 0x2728 | 0x274C | 0x274E | 0x2753..=0x2755 | 0x2757
            | 0x2795..=0x2797 | 0x27B0 | 0x27BF | 0x2B1B..=0x2B1C | 0x2B50 | 0x2B55)
}

/// Each element's ::before and ::after, by (owner, kind), with its row and box in every variant.
type Pseudos = BTreeMap<(u32, u32), Vec<(u32, [f32; 4])>>;

/// A shaping run's clusters in visual order, as (style, bytes), and how far a walk has read them.
type Clusters = (Vec<(u16, std::ops::Range<usize>)>, usize);

fn walk_root(doc: &BaseDocument, root_id: NodeId, text: &str, layout: &parley::Layout<blitz_dom::node::TextBrush>, shape: Vec<(u32, u32, u32, u32)>, owner: &dyn Fn(NodeId) -> u32, ink: bool) -> RootLocal {
    let mut misses: Vec<(u32, String, String, String)> = Vec::new();
    use parley::PositionedLayoutItem;
    // A bullet or disclosure triangle set inside the text (a `<summary>`'s) is the browser's, in its
    // own marker font: its bytes, first in the root, are no text of the page's.
    let marker = doc.get_node(root_id).and_then(|n| n.element_data()).and_then(|el| el.list_item_data.as_deref()).map_or(0, |item| match item {
        blitz_dom::node::ListItemLayout { marker: blitz_dom::node::Marker::Char(c), position: blitz_dom::node::ListItemLayoutPosition::Inside, .. } => c.len_utf8(),
        _ => 0,
    });
    // Each inline element's box on each line: the union of its fragments there.
    let mut spans: HashMap<(NodeId, u32), [f64; 4]> = HashMap::default();
    let cb = blitz_dom::lfm_inline::containing_width(doc, root_id);
    let scale = doc.viewport().scale_f64();
    let mut lines = Vec::new();
    let mut mids = Vec::new();
    let mut runs = Vec::new();
    for (k, line) in layout.lines().enumerate() {
        // A line without text (only an inline box, or nothing) answers usize::MAX..0: it is empty
        // where it ends.
        let range = line.text_range();
        let range = range.start.min(range.end)..range.end;
        lines.push((range.start as u32, range.end as u32));
        let m = line.metrics();
        mids.push((m.block_min_coord + m.block_max_coord) as f64 / 2.0);
        for f in blitz_dom::lfm_inline::fragments(doc, root_id, &line, scale, cb) {
            let e = spans.entry((f.node, k as u32)).or_insert([f64::MAX, f64::MAX, f64::MIN, f64::MIN]);
            *e = [e[0].min(f.rect[0]), e[1].min(f.rect[1]), e[2].max(f.rect[2]), e[3].max(f.rect[3])];
        }
        // Each shaping run's clusters, in visual order, once: (style, bytes).
        let mut cursors: HashMap<usize, Clusters> = HashMap::default();
        for item in line.items() {
            match item {
                PositionedLayoutItem::GlyphRun(run) => {
                    let x0 = run.offset() as f64;
                    let x1 = x0 + run.advance() as f64;
                    let brush = run.style().brush.id;
                    // Where its text shows: the content area (its font's ascent and descent around
                    // the baseline), where an inline background paints and browsers measure an
                    // inline box; the line's leading above and below holds no glyph.
                    let font = run.run().font_metrics();
                    let (t, b) = (run.baseline() as f64 - font.ascent as f64, run.baseline() as f64 + font.descent as f64);
                    // Printed, what shows is the ink: the glyphs' outlines, without the font's
                    // ascent and descent around them or a trailing space's advance.
                    let (x0, t, x1, b) = if ink {
                        let r = run.run();
                        let coords: Vec<i16> = r.normalized_coords().iter().map(|c| c.to_bits()).collect();
                        match blitz_dom::lfm_fonts::ink(r.font().data.data(), r.font().index, r.font_size(), &coords,
                            run.positioned_glyphs().map(|g| (g.id, g.x, g.y))) {
                            Some([a, b0, c, d]) => (a as f64, b0 as f64, c as f64, d as f64),
                            None => (x0, t, x0, t),
                        }
                    } else { (x0, t, x1, b) };
                    // This glyph run's own bytes: the next clusters of its shaping run, in visual
                    // order, while they carry its style (one shaping run may hold several styled
                    // spans: a paragraph's text and a link inside it).
                    let shaping = run.run();
                    let (clusters, cursor) = cursors.entry(shaping.index()).or_insert_with(|| {
                        (shaping.visual_clusters().map(|c| (c.style_index(), c.text_range())).collect::<Vec<_>>(), 0usize)
                    });
                    let (mut s, mut e) = (usize::MAX, 0usize);
                    while *cursor < clusters.len() && clusters[*cursor].0 == run.style_index() {
                        let r = &clusters[*cursor].1;
                        s = s.min(r.start);
                        e = e.max(r.end);
                        *cursor += 1;
                    }
                    let (s, e) = (s.max(range.start), e.min(range.end));
                    if s < e {
                        runs.push((s as u32, e as u32, owner(brush), k as u32, [x0, t, x1, b]));
                        // Drawn in another font than the element's first family names: a glyph that
                        // family lacks (visible characters only).
                        let first = doc.get_node(brush).and_then(|n| n.primary_styles()).and_then(|st| {
                            st.get_font().font_family.families.iter().next().and_then(|f| match f {
                                style::values::computed::font::SingleFontFamily::FamilyName(n) => Some(n.name.as_str().to_string()),
                                _ => None,
                            })
                        });
                        if let Some(first) = first.filter(|f| s >= marker && blitz_dom::lfm_fonts::shipped(f)) {
                            let font = run.run().font();
                            let used = blitz_dom::lfm_fonts::family_of_blob(font.data.id());
                            let visible = |c: &char| !c.is_whitespace() && !c.is_control() && *c != '\u{FFFC}' && !default_ignorable(*c);
                            let own = used.as_deref().is_some_and(|u| u.eq_ignore_ascii_case(&first));
                            // Drawn in another font: every character the run holds. Drawn in the
                            // family's own: the characters it has no glyph for (an empty box).
                            let slice = text.get(s..e).unwrap_or("");
                            let shown = slice.char_indices()
                                // Emoji come from an emoji font in every browser, by design.
                                .filter(|&(i, c)| !emoji(c) && !slice[i + c.len_utf8()..].starts_with('\u{FE0F}'))
                                .map(|(_, c)| c)
                                .filter(visible);
                            let chars: String = if own { blitz_dom::lfm_fonts::uncovered(font.data.data(), font.index, shown) } else { shown.collect() };
                            if !chars.is_empty() { misses.push((owner(brush), first, if own { String::new() } else { used.unwrap_or_default() }, chars)); }
                        }
                    }
                }
                PositionedLayoutItem::InlineBox(_) => {}
            }
        }
    }
    let mut spans: Vec<(NodeId, u32, [f64; 4])> = spans.into_iter().map(|((id, k), r)| (id, k, r)).collect();
    spans.sort_unstable_by_key(|&(id, k, _)| (id.as_u64(), k));
    RootLocal { shape, lines, runs, spans, misses, mids }
}

/// Every inline root's lines: the boxes of inline elements that have none of their own (a link or
/// a span in a paragraph: the union of their fragments on every line, as `getBoundingClientRect`
/// answers), and each root's text with its lines and runs. `cache` keeps each root's lines across
/// the document's variants, walked again only where their shape changed.
/// `ink`: runs measure their glyphs' ink, not their line box (a printed document, where what
/// shows near the paper's edge is the letters).
fn inline_layout(doc: &BaseDocument, ids: &[NodeId], index: &HashMap<NodeId, u32>, memo: &mut Places, cache: &mut HashMap<NodeId, RootLocal>, ink: bool) -> (HashMap<NodeId, [f32; 5]>, Vec<RootText>) {
    let mut out = HashMap::default();
    let mut texts = Vec::new();
    // This document's @font-face rules decide which family a glyph run's font belongs to.
    let _fonts = blitz_dom::lfm_fonts::enter(doc.id());
    // The element a run belongs to: its brush's node, or the nearest element around a text node.
    let owner = |mut id: NodeId| -> u32 {
        loop {
            if let Some(&k) = index.get(&id) { return k; }
            match doc.get_node(id).and_then(|n| n.parent) { Some(p) => id = p, None => return u32::MAX }
        }
    };
    // The inline roots: elements, and the anonymous blocks that wrap inline content beside blocks.
    let mut roots: Vec<NodeId> = Vec::new();
    let mut known: std::collections::HashSet<NodeId> = std::collections::HashSet::default();
    for &id in ids {
        let Some(node) = doc.get_node(id) else { continue };
        let root = if node.element_data().is_some_and(|e| e.inline_layout_data.is_some()) {
            Some(id)
        } else if node.is_non_atomic_inline() {
            node.inline_root_ancestor().map(|r| r.id)
        } else {
            None
        };
        if let Some(r) = root && known.insert(r) { roots.push(r); }
    }
    for root_id in roots {
        let Some(root) = doc.get_node(root_id) else { continue };
        let Some(text) = root.element_data().and_then(|e| e.inline_layout_data.as_ref()) else { continue };
        let layout = &text.layout;
        let shape: Vec<(u32, u32, u32, u32)> = layout.lines().map(|l| {
            let (r, m) = (l.text_range(), l.metrics());
            (r.start as u32, r.end as u32, m.advance.to_bits(), m.baseline.to_bits())
        }).collect();
        let local = match cache.get(&root_id) {
            Some(c) if c.shape == shape => c,
            _ => {
                let walked = walk_root(doc, root_id, &text.text, layout, shape, &owner, ink);
                cache.insert(root_id, walked);
                &cache[&root_id]
            }
        };
        let scale = layout.scale() as f64;
        let inset = root.unrounded_layout().padding + root.unrounded_layout().border;
        let (ox, oy) = (inset.left as f64, inset.top as f64 + text.block_offset as f64);
        let at = placed(doc, root_id, memo);
        let f = |v: f64| v / scale;
        // Vertical writing: the text, laid out in its own axes, turned onto the page as paint
        // turns it (blitz_dom::lfm_inline::text_axes).
        let wm = root.primary_styles().map(|st| st.writing_mode).unwrap_or(style::logical_geometry::WritingMode::horizontal_tb());
        let turned = |line: usize| -> Affine {
            let l = root.unrounded_layout();
            let w = (l.size.width - inset.left - inset.right) as f64;
            let h = (l.size.height - inset.top - inset.bottom) as f64;
            let mid = local.mids.get(line).copied().map(f).unwrap_or(0.0) + text.block_offset as f64;
            at.then(Affine::translate(inset.left as f64, inset.top as f64))
                .then(Affine::new(blitz_dom::lfm_inline::text_axes(wm, w, h, mid).as_coeffs()))
                .then(Affine::translate(0.0, text.block_offset as f64))
        };
        // A root that columns cut shows each line in its column (blitz_dom::Fragment).
        let columns = root.layout_data().lfm_fragments.clone();
        let shift = |line: u32| -> (f64, f64) {
            let Some(c) = columns.as_deref() else { return (0.0, 0.0) };
            let mid = oy + local.mids.get(line as usize).copied().map(f).unwrap_or(0.0);
            blitz_dom::fragment_at(c, mid as f32).map_or((0.0, 0.0), |c| (c.dx as f64, c.dy as f64))
        };
        let runs = local.runs.iter()
            .map(|&(s, e, el, line, r)| {
                let b = if wm.is_vertical() { turned(line as usize).bbox(f(r[0]), f(r[1]), f(r[2]), f(r[3])) }
                    else {
                        let (dx, dy) = shift(line);
                        at.bbox(ox + dx + f(r[0]), oy + dy + f(r[1]), ox + dx + f(r[2]), oy + dy + f(r[3]))
                    };
                (s, e, el, line, b)
            })
            .collect::<Vec<_>>();
        // Each element's lines united, a column at a time, then its columns.
        let mut boxes: HashMap<NodeId, [f32; 5]> = HashMap::default();
        let mut k = 0;
        while k < local.spans.len() {
            let (id, line, mut r) = local.spans[k];
            let moved = if wm.is_vertical() { (0.0, 0.0) } else { shift(line) };
            k += 1;
            while let Some(&(next, l, q)) = local.spans.get(k)
                && next == id
                && (wm.is_vertical() || shift(l) == moved)
            {
                r = [r[0].min(q[0]), r[1].min(q[1]), r[2].max(q[2]), r[3].max(q[3])];
                k += 1;
            }
            let (dx, dy) = moved;
            let b = if wm.is_vertical() { turned(0).place(f(r[0]), f(r[1]), f(r[2]), f(r[3])) }
                else { at.place(ox + dx + f(r[0]), oy + dy + f(r[1]), ox + dx + f(r[2]), oy + dy + f(r[3])) };
            boxes.entry(id)
                .and_modify(|a: &mut [f32; 5]| {
                    let (x0, y0) = (a[0].min(b[0]), a[1].min(b[1]));
                    let (x1, y1) = ((a[0] + a[2]).max(b[0] + b[2]), (a[1] + a[3]).max(b[1] + b[3]));
                    *a = [x0, y0, x1 - x0, y1 - y0, a[4]];
                })
                .or_insert(b);
        }
        out.extend(boxes);
        let k = owner(root_id);
        if k != u32::MAX {
            let grounds = vec![[-1.0; 3]; runs.len()];
            texts.push(RootText { root: k, text: text.text.clone(), lines: local.lines.clone(), runs, grounds, inks: Vec::new(), misses: local.misses.clone() });
        }
    }
    (out, texts)
}

/// The order Blitz paints in, as blitz-paint walks the paint tree: each node before its children,
/// a stacking context's negative z-index boxes first, then its children in paint order, then its
/// positive z-index boxes. Of two boxes where neither holds the other, the later paints on top.
fn paint_order(doc: &BaseDocument) -> HashMap<NodeId, u32> {
    let mut out = HashMap::default();
    let Some(root) = doc.try_root_element() else { return out };
    let mut stack = vec![root.id];
    while let Some(id) = stack.pop() {
        let Some(node) = doc.get_node(id) else { continue };
        let k = out.len() as u32;
        out.entry(id).or_insert(k);
        // Pushed in reverse, so they are visited in order.
        let mut next: Vec<NodeId> = Vec::new();
        if let Some(sc) = &node.stacking_context {
            next.extend(sc.neg_z_hoisted_children().map(|h| h.node_id));
        }
        if let Some(children) = &*node.paint_children.borrow() {
            next.extend(children.iter().copied());
        }
        if let Some(sc) = &node.stacking_context {
            next.extend(sc.pos_z_hoisted_children().map(|h| h.node_id));
        }
        stack.extend(next.into_iter().rev());
    }
    out
}

/// The colour each run's ink shows in where filters change it: its element's `color` as the
/// filters of the element and of the boxes around it, innermost first, make a flat field of it
/// ([`crate::effects::tint`]). Elements under no filter, or one a flat field cannot say, keep
/// their `color` and are left out.
fn filter_inks(doc: &BaseDocument, ids: &[NodeId], parent: &[u32], texts: &mut [RootText]) {
    use blitz_dom::util::ToColorColor as _;
    use blitz_dom::CopyStyleGetters as _;
    let n = ids.len();
    let filtered: Vec<bool> = ids.iter().map(|&id| {
        doc.get_node(id).and_then(|nd| nd.primary_styles()).is_some_and(|st| !st.get_effects().filter.0.is_empty())
    }).collect();
    if !filtered.contains(&true) { return; }
    let ink = |el: u32| -> Option<[f32; 4]> {
        let mut chain = Vec::new();
        let mut k = el;
        while (k as usize) < n {
            if filtered[k as usize] { chain.push(k); }
            k = parent[k as usize];
        }
        if chain.is_empty() { return None; }
        let mut c = doc.get_node(ids[el as usize])?.primary_styles()?.clone_color().as_color_color().components;
        for k in chain {
            let graph = blitz_paint::element_filter(doc, ids[k as usize], kurbo::Rect::new(0.0, 0.0, 100.0, 100.0))?;
            c = crate::effects::tint(&graph, c)?;
        }
        Some(c)
    };
    let mut known: HashMap<u32, Option<[f32; 4]>> = HashMap::default();
    for t in texts.iter_mut() {
        t.inks.clear();
        let mut owners: Vec<u32> = t.runs.iter().map(|r| r.2).filter(|&el| (el as usize) < n).collect();
        owners.sort_unstable();
        owners.dedup();
        for el in owners {
            if let Some(c) = *known.entry(el).or_insert_with(|| ink(el)) { t.inks.push((el, c)); }
        }
    }
}

/// Whether an element paints more than a flat colour where it stands: a background image or
/// gradient, media, a filter, a backdrop filter or a blend mode.
fn rich(doc: &BaseDocument, id: NodeId) -> bool {
    let Some(node) = doc.get_node(id) else { return false };
    let Some(e) = node.element_data() else { return false };
    let media = matches!(&*e.name.local, "img" | "video" | "canvas" | "svg" | "picture" | "iframe" | "object" | "embed");
    if media { return true; }
    let Some(st) = node.primary_styles() else { return false };
    let (bg, fx) = (st.get_background(), st.get_effects());
    bg.background_image.0.iter().any(|i| !matches!(i, style::values::computed::Image::None))
        || !fx.filter.0.is_empty()
        || !fx.backdrop_filter.0.is_empty()
        || fx.mix_blend_mode != style::values::computed::Blend::Normal
}

/// The ground under every run of text that stands on more than flat colours (anything [`rich`]
/// around it, or under it in paint order): the runs are grouped into bands of the page, each band
/// painted once without text at half scale, and the pixels under each run measured.
/// The elements as one variant laid them out: their ids, each one's parent (by index), boxes (five
/// numbers each) and paint order.
struct Laid<'a> { ids: &'a [NodeId], parent: &'a [u32], boxes: &'a [f32], paints: &'a [u32] }

fn measure_grounds(doc: &mut BaseDocument, laid: Laid, texts: &mut [RootText], width: f32, dark_canvas: bool) {
    let Laid { ids, parent, boxes, paints } = laid;
    filter_inks(doc, ids, parent, texts);
    use anyrender::ImageRenderer;
    const SCALE: f64 = 0.5;
    let n = ids.len();
    if texts.iter().all(|t| t.runs.is_empty()) { return; }
    let rich_el: Vec<bool> = ids.iter().map(|&id| rich(doc, id)).collect();
    if !rich_el.iter().any(|&r| r) { return; }
    let painted = |mut k: u32| -> u32 {
        while (k as usize) < n {
            if paints[k as usize] != u32::MAX { return paints[k as usize]; }
            k = parent[k as usize];
        }
        0
    };
    let around = |mut k: u32| -> bool {
        while (k as usize) < n {
            if rich_el[k as usize] { return true; }
            k = parent[k as usize];
        }
        false
    };
    let riches: Vec<usize> = (0..n).filter(|&k| rich_el[k] && paints[k] != u32::MAX).collect();
    // The runs to measure, as (text, run, x, y, w, h).
    let mut wanted: Vec<(usize, usize, [f32; 4])> = Vec::new();
    for (ti, t) in texts.iter().enumerate() {
        for (ri, &(_, _, owner, _, r)) in t.runs.iter().enumerate() {
            if (owner as usize) >= n || r[2] < 1.0 || r[3] < 1.0 { continue; }
            let (cx, cy) = (r[0] + r[2] / 2.0, r[1] + r[3] / 2.0);
            let own = painted(owner);
            let under = riches.iter().any(|&j| {
                let b = &boxes[5 * j..5 * j + 4];
                cx >= b[0] && cx <= b[0] + b[2] && cy >= b[1] && cy <= b[1] + b[3] && paints[j] < own
            });
            if under || around(owner) { wanted.push((ti, ri, r)); }
        }
    }
    if wanted.is_empty() { return; }
    wanted.sort_by(|a, b| a.2[1].total_cmp(&b.2[1]));
    // Bands: runs closer than a short gap share one painting.
    // (top, bottom, runs as text, run and rect)
    type Band = (f32, f32, Vec<(usize, usize, [f32; 4])>);
    let mut bands: Vec<Band> = Vec::new();
    for w in wanted {
        let (top, bottom) = (w.2[1], w.2[1] + w.2[3]);
        match bands.last_mut() {
            Some((_, b, list)) if top <= *b + 200.0 => { *b = b.max(bottom); list.push(w); }
            _ => bands.push((top, bottom, vec![w])),
        }
    }
    let canvas = if dark_canvas { [18.0f32, 18.0, 18.0] } else { [255.0f32, 255.0, 255.0] };
    let lin = |c: f32| { let c = c / 255.0; if c <= 0.04045 { c / 12.92 } else { ((c + 0.055) / 1.055).powf(2.4) } };
    // An opaque pixel's channels are whole numbers: their linear values, once each.
    let lin_u8: [f32; 256] = std::array::from_fn(|v| lin(v as f32));
    blitz_paint::set_paint_text(false);
    let filtered = crate::effects::wanted(doc);
    for (top, bottom, list) in bands {
        let top = top.max(0.0).floor();
        let pw = ((width as f64) * SCALE).ceil().max(1.0) as u32;
        let ph = (((bottom - top) as f64) * SCALE).ceil().max(1.0) as u32;
        let mut renderer = anyrender_vello_cpu::VelloCpuImageRenderer::new(pw, ph);
        let mut buf = vec![0u8; (pw * ph * 4) as usize];
        if filtered {
            let mut rec = anyrender::recording::Scene::new();
            blitz_paint::paint_region(&mut rec, doc, SCALE, pw, ph, 0.0, top as f64);
            let flat = crate::effects::flatten(&rec.commands, kurbo::Rect::new(0.0, 0.0, pw as f64, ph as f64), 1.0);
            renderer.render(|sc| crate::effects::replay(&flat, sc, kurbo::Affine::IDENTITY), &mut buf);
        } else {
            renderer.render(|sc| blitz_paint::paint_region(sc, doc, SCALE, pw, ph, 0.0, top as f64), &mut buf);
        }
        for (ti, ri, r) in list {
            // The pixels wholly under the run (it hugs its glyphs, so a pixel it only touches shows
            // what is around it); a run thinner than a pixel takes the pixels it touches.
            let inward = |a: f32, b: f32, len: u32| {
                let (a, b) = ((a as f64) * SCALE, (b as f64) * SCALE);
                let (lo, hi) = if b.floor() > a.ceil() { (a.ceil(), b.floor()) } else { (a.floor(), b.ceil()) };
                (lo.max(0.0) as u32, hi.min(len as f64) as u32)
            };
            let (x0, x1) = inward(r[0], r[0] + r[2], pw);
            let (y0, y1) = inward(r[1] - top, r[1] + r[3] - top, ph);
            if x1 <= x0 || y1 <= y0 { continue; }
            let (w, h) = ((x1 - x0) as usize, (y1 - y0) as usize);
            let mut lum = vec![0f32; w * h];
            for y in 0..h {
                for x in 0..w {
                    let i = 4 * ((y0 as usize + y) * pw as usize + x0 as usize + x);
                    lum[y * w + x] = if buf[i + 3] == 255 {
                        0.2126 * lin_u8[buf[i] as usize] + 0.7152 * lin_u8[buf[i + 1] as usize] + 0.0722 * lin_u8[buf[i + 2] as usize]
                    } else {
                        let a = buf[i + 3] as f32 / 255.0;
                        // Premultiplied: what is left of the canvas shows through.
                        let c = |k: usize| buf[i + k] as f32 + (1.0 - a) * canvas[k];
                        0.2126 * lin(c(0)) + 0.7152 * lin(c(1)) + 0.0722 * lin(c(2))
                    };
                }
            }
            // The ground as a reader sees it under strokes of this size: grain finer than a
            // quarter of the font size averages out, a dark patch under part of a word does not.
            let size = texts[ti].runs[ri].2;
            let font = owner_font(doc, ids, size).unwrap_or(16.0);
            let radius = ((font * 0.25 * SCALE as f32).round() as usize).max(1);
            let lum = box_blur(&lum, w, h, radius);
            // The 10th, 50th and 90th percentiles, each selected where a sort would put it.
            let mut lums = lum;
            let rank = |q: f32| (((lums.len() - 1) as f32) * q).round() as usize;
            let (k1, k2, k3) = (rank(0.1), rank(0.5), rank(0.9));
            lums.select_nth_unstable_by(k1, |a, b| a.total_cmp(b));
            if k2 > k1 { lums[k1 + 1..].select_nth_unstable_by(k2 - k1 - 1, |a, b| a.total_cmp(b)); }
            if k3 > k2 { lums[k2 + 1..].select_nth_unstable_by(k3 - k2 - 1, |a, b| a.total_cmp(b)); }
            texts[ti].grounds[ri] = [lums[k1], lums[k2], lums[k3]];
        }
    }
    blitz_paint::set_paint_text(true);
}

/// The font size of the element `k` (by index), in CSS pixels.
fn owner_font(doc: &BaseDocument, ids: &[NodeId], k: u32) -> Option<f32> {
    let id = *ids.get(k as usize)?;
    doc.get_node(id)?.primary_styles().map(|s| s.get_font().font_size.computed_size().px())
}

/// A box blur of radius `r` over a `w` by `h` grid, edges clamped: two passes of running sums.
fn box_blur(v: &[f32], w: usize, h: usize, r: usize) -> Vec<f32> {
    let pass = |src: &[f32], len: usize, lines: usize, at: &dyn Fn(usize, usize) -> usize| -> Vec<f32> {
        let mut out = vec![0f32; src.len()];
        for line in 0..lines {
            for i in 0..len {
                let (lo, hi) = (i.saturating_sub(r), (i + r).min(len - 1));
                let sum: f32 = (lo..=hi).map(|j| src[at(line, j)]).sum();
                out[at(line, i)] = sum / (hi - lo + 1) as f32;
            }
        }
        out
    };
    let rows = pass(v, w, h, &|y, x| y * w + x);
    pass(&rows, h, w, &|x, y| y * w + x)
}

/// Whether the page opts into a dark canvas: its root's `color-scheme` allows dark, so with dark
/// requested the browser's canvas behind everything is dark, not white.
fn canvas_is_dark(doc: &BaseDocument) -> bool {
    doc.try_root_element()
        .and_then(|r| r.primary_styles())
        .map(|st| st.computed_value_to_string(PropertyDeclarationId::Longhand(LonghandId::ColorScheme)).contains("dark"))
        .unwrap_or(false)
}

/// The elements inside inline SVGs, which have no layout boxes: each painted one's bounds and scale
/// from the tree usvg built of its svg (Blitz tags the elements without an id, see `lfm_id`), mapped
/// through the svg's viewBox and its place on the page. A group usvg left out spans its children; a
/// text's spans take the text's box; what is never painted (`defs`, `title`…) has none.
fn svg_boxes(doc: &BaseDocument, ids: &[NodeId], memo: &mut Places) -> HashMap<NodeId, [f32; 5]> {
    use blitz_dom::node::ImageData;
    use resvg::usvg;
    let mut out = HashMap::default();
    for &root in ids {
        let Some(node) = doc.get_node(root) else { continue };
        let Some(ImageData::Svg(svg)) = node.element_data().and_then(|e| e.image_data()) else { continue };
        let l = node.final_layout();
        let (cx, cy) = (l.padding.left + l.border.left, l.padding.top + l.border.top);
        let cw = l.size.width - cx - l.padding.right - l.border.right;
        let ch = l.size.height - cy - l.padding.bottom - l.border.bottom;
        if cw <= 0.0 || ch <= 0.0 { continue; }
        let t = svg.viewport_transform(cw, ch);
        let vt = Affine::new([t.sx as f64, t.ky as f64, t.kx as f64, t.sy as f64, t.tx as f64, t.ty as f64]);
        let base = placed(doc, root, memo).then(Affine::translate(cx as f64, cy as f64)).then(vt);
        // The elements of this svg by the id they carry in usvg's source.
        let mut by_id: HashMap<String, NodeId> = HashMap::default();
        let mut stack: Vec<NodeId> = node.children.iter().copied().collect();
        while let Some(id) = stack.pop() {
            let Some(n) = doc.get_node(id) else { continue };
            let Some(e) = n.element_data() else { continue };
            by_id.entry(e.attr(blitz_dom::local_name!("id")).map(str::to_string).unwrap_or_else(|| blitz_dom::node::lfm_id(id)))
                .or_insert(id);
            stack.extend(n.children.iter().copied());
        }
        fn walk(g: &usvg::Group, f: &mut dyn FnMut(&usvg::Node)) {
            for child in g.children() {
                f(child);
                if let usvg::Node::Group(g) = child { walk(g, f); }
            }
        }
        let mut found: HashMap<NodeId, [f32; 5]> = HashMap::default();
        walk(svg.tree.root(), &mut |n| {
            let Some(&id) = by_id.get(n.id()) else { return };
            let Some(r) = n.abs_bounding_box() else { return };
            let t = n.abs_transform();
            let own = Affine::new([t.sx as f64, t.ky as f64, t.kx as f64, t.sy as f64, t.tx as f64, t.ty as f64]);
            let [x, y, w, h] = base.bbox(r.left() as f64, r.top() as f64, r.right() as f64, r.bottom() as f64);
            found.entry(id).or_insert([x, y, w, h, base.then(own).scale()]);
        });
        // The rest, children before parents: groups span what they hold, spans take their text's box.
        fn fill(doc: &BaseDocument, id: NodeId, text: Option<[f32; 5]>, found: &HashMap<NodeId, [f32; 5]>, out: &mut HashMap<NodeId, [f32; 5]>) -> Option<[f32; 5]> {
            let n = doc.get_node(id)?;
            let e = n.element_data()?;
            let own = found.get(&id).copied().or(text);
            let in_text = if &*e.name.local == "text" { own } else { text };
            let mut union: Option<[f32; 5]> = None;
            for &c in &n.children {
                if let Some(b) = fill(doc, c, in_text, found, out) {
                    union = Some(match union {
                        None => b,
                        Some(u) => {
                            let (l, t) = (u[0].min(b[0]), u[1].min(b[1]));
                            let (r, bt) = ((u[0] + u[2]).max(b[0] + b[2]), (u[1] + u[3]).max(b[1] + b[3]));
                            [l, t, r - l, bt - t, u[4]]
                        }
                    });
                }
            }
            let b = own.or(union)?;
            out.insert(id, b);
            Some(b)
        }
        for &c in &node.children { fill(doc, c, None, &found, &mut out); }
    }
    out
}

/// The boxes of table rows, columns and their groups, which have none of their own in Blitz's
/// table layout: each spans the cells it holds (cells by the row and column they start in), which
/// is where its background paints.
fn table_boxes(doc: &BaseDocument, ids: &[NodeId], memo: &mut Places) -> HashMap<NodeId, [f32; 5]> {
    use blitz_dom::node::SpecialElementData;
    let mut out: HashMap<NodeId, [f32; 5]> = HashMap::default();
    let add = |out: &mut HashMap<NodeId, [f32; 5]>, id: NodeId, b: [f32; 5]| {
        let e = out.entry(id).or_insert(b);
        let (l, t) = (e[0].min(b[0]), e[1].min(b[1]));
        let (r, bt) = ((e[0] + e[2]).max(b[0] + b[2]), (e[1] + e[3]).max(b[1] + b[3]));
        *e = [l, t, r - l, bt - t, e[4]];
    };
    for &id in ids {
        let Some(SpecialElementData::TableRoot(table)) = doc.get_node(id).and_then(|n| n.element_data()).map(|e| &e.special_data) else { continue };
        for cell in &table.cells {
            let Some(size) = doc.get_node(cell.node_id).map(|n| n.final_layout().size) else { continue };
            let b = placed(doc, cell.node_id, memo).place(0.0, 0.0, size.width as f64, size.height as f64);
            if let Some(row) = table.rows.get(cell.row as usize) {
                add(&mut out, row.node_id, b);
                if let Some(g) = row.group { add(&mut out, g, b); }
            }
            if let Some(col) = table.columns.get(cell.column as usize) {
                add(&mut out, col.node_id, b);
                if let Some(g) = col.group { add(&mut out, g, b); }
            }
        }
    }
    out
}

/// A node's box on the page and its scale: its own border box where it has one, its line fragments'
/// union where it is an inline element without one, usvg's bounds inside an inline SVG, its cells'
/// union for a table row, column or group.
fn place(doc: &BaseDocument, id: NodeId, memo: &mut Places, inline: &HashMap<NodeId, [f32; 5]>) -> [f32; 5] {
    if let Some(&b) = inline.get(&id) { return b; }
    let Some(node) = doc.get_node(id) else { return [0.0; 5] };
    let size = node.final_layout().size;
    let at = placed(doc, id, memo);
    let (w, h) = (size.width as f64, size.height as f64);
    // A box that columns cut: the union of its fragments, as getBoundingClientRect answers.
    match node.layout_data().lfm_fragments.as_deref() {
        Some(fragments) if node.layout_data().lfm_columns.is_none() => fragments
            .iter()
            .map(|f| {
                let (dx, dy) = f.at();
                let (dx, dy) = (dx as f64, dy as f64);
                at.place(dx, dy, w + dx, f.height as f64 + dy)
            })
            .reduce(|a, b| {
                let (x0, y0) = (a[0].min(b[0]), a[1].min(b[1]));
                let (x1, y1) = ((a[0] + a[2]).max(b[0] + b[2]), (a[1] + a[3]).max(b[1] + b[3]));
                [x0, y0, x1 - x0, y1 - y0, a[4]]
            })
            .unwrap_or_else(|| at.place(0.0, 0.0, w, h)),
        _ => at.place(0.0, 0.0, w, h),
    }
}

/// What moves an element on screen: an animation changing one of these moves it.
pub(crate) const MOTION: &[&str] = &[
    "transform", "translate", "rotate", "scale", "offset-path", "offset-distance", "top", "left", "right",
    "bottom", "margin-top", "margin-left", "margin-right", "margin-bottom", "background-position-x",
    "background-position-y",
];

/// Each viewport in light, then in dark, then the phone in light with reduced motion.
/// One `@font-face` rule as Stylo parsed it: what the browser would use, invalid descriptors
/// dropped. Sources are `(local, url or name, format hint)`; URLs resolved.
pub(crate) struct Face {
    pub(crate) owner: u32,
    pub(crate) sheet: String,
    pub(crate) line: u32,
    pub(crate) conditional: bool,
    pub(crate) family: String,
    pub(crate) display: String,
    pub(crate) range: String,
    pub(crate) sources: Vec<(bool, String, String)>,
}

fn css<T: style_traits::ToCss>(v: &T) -> String { v.to_css_string() }

/// Every `@font-face` of the document's author sheets, imports and conditional blocks included.
pub(crate) fn faces(doc: &BaseDocument, index: &HashMap<NodeId, u32>) -> Vec<Face> {
    use style::stylesheets::CssRule;
    fn walk(rules: &[CssRule], g: &style::shared_lock::SharedRwLockReadGuard, owner: u32, sheet: &str, cond: bool, out: &mut Vec<Face>) {
        for r in rules {
            match r {
                CssRule::FontFace(f) => {
                    let f = f.read_with(g);
                    let d = &f.descriptors;
                    let sources = d.src.as_ref().map(|l| l.0.iter().map(|s| match s {
                        style::font_face::Source::Url(u) => (false,
                            u.url.url().map(|x| x.as_str().to_string()).unwrap_or_else(|| u.url.as_str().to_string()),
                            u.format_hint.as_ref().map(css).unwrap_or_default()),
                        style::font_face::Source::Local(n) => (true, css(n), String::new()),
                    }).collect()).unwrap_or_default();
                    out.push(Face {
                        owner, sheet: sheet.to_string(), line: f.source_location.line + 1, conditional: cond,
                        family: d.font_family.as_ref().map(css).unwrap_or_default(),
                        display: d.font_display.as_ref().map(css).unwrap_or_default(),
                        range: d.unicode_range.as_ref().map(|v| v.iter().map(css).collect::<Vec<_>>().join(", ")).unwrap_or_default(),
                        sources,
                    });
                }
                CssRule::Import(i) => {
                    let i = i.read_with(g);
                    let url = i.url.url().map(|x| x.as_str().to_string()).unwrap_or_default();
                    walk(i.stylesheet.rules(g), g, owner, &url, cond, out);
                }
                CssRule::Media(m) => walk(&m.rules.read_with(g).0, g, owner, sheet, true, out),
                CssRule::Supports(m) => walk(&m.rules.read_with(g).0, g, owner, sheet, true, out),
                CssRule::Container(m) => walk(&m.rules.read_with(g).0, g, owner, sheet, true, out),
                CssRule::Document(m) => walk(&m.rules.read_with(g).0, g, owner, sheet, true, out),
                CssRule::LayerBlock(m) => walk(&m.rules.read_with(g).0, g, owner, sheet, cond, out),
                _ => {}
            }
        }
    }
    doc.with_author_sheets(|sheets, g| {
        let mut out = Vec::new();
        for (id, s) in sheets {
            let owner = index.get(&id).copied().unwrap_or(u32::MAX);
            let media = !s.0.media.read_with(g).media_queries.is_empty();
            let url = s.0.contents.read_with(g).url_data.as_str().to_string();
            walk(s.0.contents.read_with(g).rules(g), g, owner, &url, media, &mut out);
        }
        out
    })
}

/// A `transform` or `translate` value that moves its element up: what a hover lift writes.
fn lifts(prop: &str, value: &str) -> bool {
    static UP: OnceLock<regex::Regex> = OnceLock::new();
    let up = UP.get_or_init(|| {
        regex::Regex::new(r"translatey\(\s*-[0-9.]+px|translate\(\s*0(px)?\s*,\s*-[0-9.]+px|translate3d\(\s*0(px)?\s*,\s*-[0-9.]+px")
            .expect("the lift pattern compiles")
    });
    let v = value.to_ascii_lowercase();
    match prop {
        "transform" => up.is_match(&v),
        // translate: x y [z]; the element rises when y is negative.
        "translate" => v.split_whitespace().nth(1).is_some_and(|y| y.starts_with('-')),
        _ => false,
    }
}

/// A selector with its `:hover` taken out, matching what the hover state would lift; `None` when
/// it has no `:hover`, or one inside a function (`:is(:hover)`), which cannot be taken out exactly.
fn unhovered(selector: &str) -> Option<String> {
    let (mut out, mut depth, mut found) = (String::with_capacity(selector.len()), 0usize, false);
    let mut rest = selector;
    while let Some(c) = rest.chars().next() {
        if depth == 0 && rest.starts_with(":hover") && !rest[6..].starts_with(|c: char| c.is_alphanumeric() || c == '-') {
            found = true;
            rest = &rest[6..];
            continue;
        }
        if rest.starts_with(":hover") { return None; }
        match c { '(' => depth += 1, ')' => depth = depth.saturating_sub(1), _ => {} }
        out.push(c);
        rest = &rest[c.len_utf8()..];
    }
    // A compound that was only :hover leaves nothing to match on its own.
    let out = out.trim().to_string();
    (found && !out.is_empty() && !out.ends_with(['>', '+', '~'])).then_some(out)
}

/// The elements `:hover` rules lift (move up with `transform` or `translate`), each once, in
/// document order: every author rule, imports and conditional blocks included.
fn hover_lifted(doc: &BaseDocument) -> Vec<NodeId> {
    use style::stylesheets::CssRule;
    fn walk(rules: &[CssRule], g: &style::shared_lock::SharedRwLockReadGuard, out: &mut Vec<String>) {
        for r in rules {
            match r {
                CssRule::Style(st) => {
                    let st = st.read_with(g);
                    let block = st.block.read_with(g);
                    let lifting = ["transform", "translate"].iter().any(|p| {
                        let mut v = String::new();
                        PropertyId::parse_enabled_for_all_content(p).ok()
                            .map(|id| { let _ = block.property_value_to_css(&id, &mut v); lifts(p, &v) })
                            .unwrap_or(false)
                    });
                    if lifting {
                        // The rule as Stylo writes it: its selectors, then its block.
                        let rule = style::shared_lock::ToCssWithGuard::to_css_string(st, g);
                        let list = rule.split('{').next().unwrap_or("").trim().to_string();
                        // Top-level commas only: :is(a, b) stays one selector.
                        let (mut depth, mut start) = (0usize, 0usize);
                        for (i, c) in list.char_indices() {
                            match c {
                                '(' => depth += 1,
                                ')' => depth = depth.saturating_sub(1),
                                ',' if depth == 0 => { out.extend(unhovered(&list[start..i])); start = i + 1; }
                                _ => {}
                            }
                        }
                        out.extend(unhovered(&list[start..]));
                    }
                }
                CssRule::Import(i) => walk(i.read_with(g).stylesheet.rules(g), g, out),
                CssRule::Media(m) => walk(&m.rules.read_with(g).0, g, out),
                CssRule::Supports(m) => walk(&m.rules.read_with(g).0, g, out),
                CssRule::Container(m) => walk(&m.rules.read_with(g).0, g, out),
                CssRule::Document(m) => walk(&m.rules.read_with(g).0, g, out),
                CssRule::LayerBlock(m) => walk(&m.rules.read_with(g).0, g, out),
                _ => {}
            }
        }
    }
    let selectors = doc.with_author_sheets(|sheets, g| {
        let mut out = Vec::new();
        for (_, s) in sheets { walk(s.0.contents.read_with(g).rules(g), g, &mut out); }
        out
    });
    let mut found: Vec<NodeId> = selectors.iter()
        .filter_map(|sel| doc.query_selector_all(sel).ok())
        .flatten()
        .collect();
    found.sort_unstable();
    found.dedup();
    found
}

fn variants(viewports: usize) -> usize { 2 * viewports + 1 }

/// Whether anything can make reduced motion differ.
pub(crate) fn names_motion(text: &[u8]) -> bool {
    text.windows(22).any(|w| w.eq_ignore_ascii_case(b"prefers-reduced-motion"))
}

/// Whether anything can make dark mode differ: a page or stylesheet that never names the colour
/// scheme renders the same in dark as in light, as browsers do.
pub(crate) fn names_scheme(text: &[u8]) -> bool {
    let has = |n: &[u8]| text.windows(n.len()).any(|w| w.eq_ignore_ascii_case(n));
    has(b"color-scheme") || has(b"light-dark")
}

fn one(d: &(String, String, Vec<String>, bool), net: &Arc<MemNet>, props: &[LonghandId], painted: &[LonghandId], relayout: &[(String, PropertyDeclarationId<'static>)], asked: &Asked, viewports: &[[u32; 2]]) -> DocOut {
    let split_any = asked.split_any;
    let (html, base, sheets, interact) = d;
    let split_net = net.clone();
    let (scheme, reduce) = (net.scheme, net.reduce);
    let net = net.clone();
    let mut doc = crate::util::prof("parse", || HtmlDocument::from_html(html, DocumentConfig {
        base_url: Some(base.clone()),
        net_provider: Some(net as Arc<dyn NetProvider>),
        font_ctx: Some(font_context()),
        viewport: Some(Viewport::new(viewports[0][0], viewports[0][1], 1.0, ColorScheme::Light)),
        media_type: asked.print.then(style::media_queries::MediaType::print),
        // Scripts set markup (innerHTML) through it.
        html_parser_provider: Some(Arc::new(blitz_html::HtmlProvider)),
        ..Default::default()
    }));
    crate::util::prof("load", || doc.handle_messages());
    let ids = elements(&doc);
    let mut t = Interner::default();
    let names: Vec<u32> = ids.iter().map(|&id| {
        let name = doc.get_node(id).and_then(|n| n.element_data()).map(|e| e.name.local.to_string()).unwrap_or_default();
        t.string(name)
    }).collect();
    let mut rows = Vec::new();
    let mut boxes = Vec::new();
    // Rows by the style structs that hold the values read: Stylo shares a struct among elements
    // styled alike and keeps it across restyles that do not change it, so each distinct style is
    // serialised once per page, not once per element and variant.
    // Each entry keeps its style alive, so no struct it names is freed and its address reused.
    let mut seen: HashMap<[usize; 21], (u32, style::servo_arc::Arc<style::properties::ComputedValues>)> = HashMap::default();
    let mut animations: HashMap<String, NodeId> = HashMap::default();
    // The custom properties the root and body hold, in any variant: a theme's tokens.
    let roots: Vec<NodeId> = ["html", "body"].iter()
        .filter_map(|r| ids.iter().zip(&names).find(|&(_, &n)| t.strings[n as usize] == *r).map(|(&id, _)| id))
        .collect();
    let mut custom: Vec<(u32, u32)> = Vec::new();
    // Paper has no dark mode and no motion.
    let dark = !asked.print && (scheme || names_scheme(html.as_bytes()));
    let motion = !asked.print && (reduce || names_motion(html.as_bytes()));
    // Each layout that can differ, once: each width light, each width dark, and the phone asking
    // for reduced motion, the last two only where something names them. `slots` says which layout
    // each variant is, in the variants' order.
    let vp = viewports.len();
    let layouts = vp * (1 + dark as usize) + motion as usize;
    let slots: Vec<u32> = (0..vp).chain((0..vp).map(|v| if dark { vp + v } else { v }))
        .chain([if motion { layouts - 1 } else { 0 }]).map(|s| s as u32).collect();
    // Each element's ::before (0) and ::after (1) that exists in some layout: its row and box in
    // every layout, none where it does not exist or has no box.
    let mut pseudos: Pseudos = BTreeMap::new();
    let index: HashMap<NodeId, u32> = ids.iter().enumerate().map(|(k, &id)| (id, k as u32)).collect();
    // Each element's parent element, by index; u32::MAX for the root.
    let parent: Vec<u32> = ids.iter().map(|&id| {
        let mut p = doc.get_node(id).and_then(|n| n.parent);
        while let Some(pid) = p {
            if let Some(&k) = index.get(&pid) { return k; }
            p = doc.get_node(pid).and_then(|n| n.parent);
        }
        u32::MAX
    }).collect();
    // Each layout's inline roots with their lines and runs.
    let mut texts: Vec<Vec<RootText>> = Vec::with_capacity(layouts);
    // Each inline root's lines in its own coordinates, kept across variants.
    let mut root_cache: HashMap<NodeId, RootLocal> = HashMap::default();
    // Each layout's paint order of every element, u32::MAX for none.
    let mut paints: Vec<u32> = Vec::new();
    // One layout's rows and boxes, as the document is styled now; its texts are returned.
    let mut capture = |doc: &BaseDocument, rows: &mut Vec<u32>, boxes: &mut Vec<f32>, paints: &mut Vec<u32>, layout: usize| -> Vec<RootText> {
        let mut memo = Places::default();
        let (mut inline, root_texts) = inline_layout(doc, &ids, &index, &mut memo, &mut root_cache, asked.print);
        let order = paint_order(doc);
        inline.extend(svg_boxes(doc, &ids, &mut memo));
        inline.extend(table_boxes(doc, &ids, &mut memo));
        // A style's row, serialised the first time it is seen.
        let mut row_of = |styles: &style::servo_arc::Arc<style::properties::ComputedValues>, id: NodeId| match seen.get(&key(styles)) {
            Some(&(r, _)) => r,
            None => {
                // The animations this style runs, looked up once each after styling.
                let names = styles.computed_value_to_string(PropertyDeclarationId::Longhand(LonghandId::AnimationName));
                for n in names.split(',').map(str::trim).filter(|n| !n.is_empty() && *n != "none") {
                    animations.entry(n.to_string()).or_insert(id);
                }
                let values: Vec<u32> = props.iter()
                    .map(|&p| t.string(styles.computed_value_to_string(PropertyDeclarationId::Longhand(p))))
                    .collect();
                let r = t.row(values);
                seen.insert(key(styles), (r, styles.clone()));
                r
            }
        };
        for (k, &id) in ids.iter().enumerate() {
            let node = doc.get_node(id).expect("an element of this document");
            // No box: inside `display: none` (unstyled), or `display: none` itself.
            let Some(styles) = node.primary_styles().filter(|s| !s.get_box().display.is_none()) else {
                rows.push(u32::MAX);
                boxes.extend([0f32; 5]);
                paints.push(u32::MAX);
                continue;
            };
            let row = row_of(&styles, id);
            drop(styles);
            rows.push(row);
            boxes.extend(place(doc, id, &mut memo, &inline));
            paints.push(order.get(&id).copied().unwrap_or(u32::MAX));
            for (kind, pseudo) in [(0u32, node.before()), (1u32, node.after())] {
                let Some(pid) = pseudo else { continue };
                let Some(p) = doc.get_node(pid) else { continue };
                let Some(styles) = p.primary_styles().filter(|s| !s.get_box().display.is_none()) else { continue };
                let row = row_of(&styles, pid);
                drop(styles);
                let [x, y, w, h, _] = place(doc, pid, &mut memo, &inline);
                pseudos.entry((k as u32, kind)).or_insert_with(|| vec![(u32::MAX, [0f32; 4]); layouts])[layout] = (row, [x, y, w, h]);
            }
        }
        for &id in &roots {
            let Some(styles) = doc.get_node(id).and_then(|n| n.primary_styles()) else { continue };
            let c = styles.custom_properties();
            for (name, value) in c.inherited.iter().chain(c.non_inherited.iter()) {
                let Some(value) = value else { continue };
                let pair = (t.string(format!("--{name}")), t.string(value.to_variable_value().css.clone()));
                if !custom.contains(&pair) { custom.push(pair); }
            }
        }
        root_texts
    };
    // What each light first screen shows, when stylesheets are to be split: the layout is the
    // one the critical rules are derived from.
    let mut shown_by = Vec::new();
    let mut paint: Option<([u32; 2], Vec<u8>)> = None;
    // Each width light, then dark: the dark styles are the same layout recoloured (unless the
    // stylesheets say otherwise), so only the change of width lays the page out again. The
    // layouts are captured in this order and stored in the variants' (each width light, then each
    // width dark).
    let mut order: Vec<(usize, ColorScheme)> = Vec::new();
    for v in 0..viewports.len() {
        order.push((v, ColorScheme::Light));
        if dark { order.push((v, ColorScheme::Dark)); }
    }
    let e = ids.len();
    // Per layout: rows, boxes, paints and texts, filled out of order.
    type Captured = (Vec<u32>, Vec<f32>, Vec<u32>, Vec<RootText>);
    let mut captured: Vec<Option<Captured>> = (0..order.len()).map(|_| None).collect();
    for (v, scheme) in order {
        let [w, h] = viewports[v];
        let slot = if scheme == ColorScheme::Dark { vp + v } else { v };
        crate::util::prof("resolve", || {
            doc.set_viewport(Viewport::new(w, h, 1.0, scheme));
            doc.resolve(0.0);
        });
        if scheme == ColorScheme::Light && !sheets.is_empty() {
            shown_by.push(crate::util::prof("seen_at", || crate::critical::seen_at(&doc, &ids, &index, w, h, painted)));
        }
        let (mut r, mut b, mut p) = (Vec::with_capacity(e), Vec::with_capacity(5 * e), Vec::with_capacity(e));
        let mut t = crate::util::prof("capture", || capture(&doc, &mut r, &mut b, &mut p, slot));
        if scheme == ColorScheme::Light && !asked.print && v == vp - 1 {
            let tall = crate::script::page_height(&doc, [w, h]).min(PAINT_TALLEST).floor() as u32;
            let (pw, ph, rgb) = crate::util::prof("paint", || crate::frames::pixels(&mut doc, w, tall, PAINT_SCALE, 0.0));
            doc.set_viewport_scroll(blitz_dom::Point { x: 0.0, y: 0.0 });
            paint = Some(([pw, ph], rgb));
        }
        let dark_canvas = scheme == ColorScheme::Dark && canvas_is_dark(&doc);
        let laid = Laid { ids: &ids, parent: &parent, boxes: &b, paints: &p };
        crate::util::prof("grounds", || measure_grounds(&mut doc, laid, &mut t, w as f32, dark_canvas));
        captured[slot] = Some((r, b, p, t));
    }
    for (r, b, p, t) in captured.into_iter().flatten() {
        rows.extend(r);
        boxes.extend(b);
        paints.extend(p);
        texts.push(t);
    }
    // The last variant: the phone, light, asking for reduced motion.
    if motion {
        doc.set_viewport(Viewport::new(viewports[0][0], viewports[0][1], 1.0, ColorScheme::Light));
        doc.set_prefers_reduced_motion(true);
        doc.resolve(0.0);
        let mut t = capture(&doc, &mut rows, &mut boxes, &mut paints, layouts - 1);
        let e = ids.len();
        let laid = Laid { ids: &ids, parent: &parent, boxes: &boxes[boxes.len() - 5 * e..], paints: &paints[paints.len() - e..] };
        measure_grounds(&mut doc, laid, &mut t, viewports[0][0] as f32, false);
        texts.push(t);
    }
    // Each animation used: whether it moves things, whether its first frame is invisible.
    let motion_props: Vec<PropertyDeclarationId> = MOTION.iter()
        .filter_map(|p| PropertyId::parse_enabled_for_all_content(p).ok().and_then(|id| id.longhand_id()))
        .map(PropertyDeclarationId::Longhand)
        .collect();
    let mut anims: Vec<(u32, u32, u32)> = animations.iter().filter_map(|(name, &node)| {
        doc.with_keyframes(node, name, |a, guard| {
            let moves = motion_props.iter().any(|&p| a.properties_changed.contains(p));
            let relayout = relayout.iter().find(|(_, id)| a.properties_changed.contains(*id)).map(|(p, _)| p.as_str());
            let hidden = a.steps.iter().filter(|s| s.start_offset.percentage.0 == 0.0).any(|s| match &s.value {
                style::stylesheets::keyframes_rule::KeyframesStepValue::Declarations { block } => {
                    let b = block.read_with(guard);
                    let css = |name: &str| {
                        let mut v = String::new();
                        PropertyId::parse_enabled_for_all_content(name).ok()
                            .map(|id| { let _ = b.property_value_to_css(&id, &mut v); v })
                            .unwrap_or_default()
                    };
                    let o = css("opacity");
                    matches!(o.trim(), "0" | "0%" | "0.0") || css("visibility").trim() == "hidden"
                }
                _ => false,
            });
            ((moves as u32) | ((hidden as u32) << 1), relayout.unwrap_or(""))
        }).map(|(flags, relayout)| (t.string(name.clone()), flags, t.string(relayout.to_string())))
    }).collect();
    anims.sort_unstable();
    let faces = faces(&doc, &index);
    let faces: Vec<_> = faces.into_iter().map(|f| {
        let sources: Vec<(u32, u32, u32)> = f.sources.into_iter().map(|(l, u, h)| (l as u32, t.string(u), t.string(h))).collect();
        (f.owner, t.string(f.sheet), f.line, f.conditional as u32, t.string(f.family), t.string(f.display), t.string(f.range), sources)
    }).collect();
    // What first families lack, gathered over every layout: per element, family and the font
    // that drew instead, the characters once each, in order.
    let mut misses: Vec<((u32, String, String), String)> = Vec::new();
    for per in &texts {
        for r in per {
            for (el, want, used, chars) in &r.misses {
                let key = (*el, want.clone(), used.clone());
                let at = match misses.iter().position(|(k, _)| *k == key) { Some(i) => i, None => { misses.push((key, String::new())); misses.len() - 1 } };
                for c in chars.chars() { if !misses[at].1.contains(c) && misses[at].1.chars().count() < 24 { misses[at].1.push(c); } }
            }
        }
    }
    let misses: Vec<(u32, u32, u32, u32)> = misses.into_iter()
        .map(|((el, want, used), chars)| (el, t.string(want), t.string(used), t.string(chars)))
        .collect();
    // The texts' strings join the table before it is written.
    let texts: Vec<Vec<(u32, RootText)>> = texts.into_iter()
        .map(|per| per.into_iter().map(|mut r| (t.string(std::mem::take(&mut r.text)), r)).collect())
        .collect();
    // The elements :hover rules lift, in document order.
    let lifted: Vec<u32> = {
        let mut l: Vec<u32> = hover_lifted(&doc).iter().filter_map(|id| index.get(id).copied()).collect();
        l.sort_unstable();
        l
    };
    let out = Encoded {
        elements: ids.len(), slots, layouts, props: props.len(),
        t, names, rows, boxes, paints, anims, custom, faces, lifted, pseudos, texts, misses,
    }.bytes();
    let served = crate::critical::Served { html, base, net: &split_net, sheets };
    // The critical rules are read from this document; whether the page split with them shows its
    // first screens alike is judged on a document of its own, beside the scripts' runs on this one.
    let plan = (!sheets.is_empty()).then(|| crate::util::prof("critical", || crate::critical::plan(&served, &doc, &ids, &shown_by, split_any)));
    let (selected, select_error) = selection(&doc, &index, asked.select);
    let elements = ids.len();
    let mut critical_answer = None;
    let (script, metrics, metrics_error) = crate::util::pool().in_place_scope(|s| {
        s.spawn(|_| {
            critical_answer = plan.map(|p| match p {
                Ok(p) => crate::util::prof("critical", || crate::critical::judge(p, base, elements, &shown_by, viewports, painted)),
                Err(a) => a,
            });
        });
        if asked.print { (None, None, None) } else {
            let (script, metrics) = crate::util::prof("metrics", || load_metrics(doc, &ids, &served, viewports, *interact));
            match metrics { Ok(m) => (script, Some(m), None), Err(e) => (script, None, Some(e)) }
        }
    });
    let (critical, critical_why, critical_css) = match critical_answer {
        None => (None, None, Vec::new()),
        Some(crate::critical::Answer::Split(css)) => (Some("split"), None, css.into_bytes()),
        Some(crate::critical::Answer::Kept(why)) => (Some("kept"), Some(why), Vec::new()),
        Some(crate::critical::Answer::Failed(why)) => (Some("failed"), Some(why), Vec::new()),
    };
    let (paint, paint_rgb) = match paint { Some((size, rgb)) => (Some(size), rgb), None => (None, Vec::new()) };
    DocOut { elements, data: out, critical, critical_why, critical_css, script, metrics, metrics_error, selected, select_error, paint, paint_rgb, ..Default::default() }
}

/// The asked selector, as browsers match it (Stylo's own matching), on the page as served.
fn selection(doc: &BaseDocument, index: &HashMap<NodeId, u32>, select: Option<&str>) -> (Option<Vec<u32>>, Option<String>) {
    match select {
        None => (None, None),
        Some(sel) => match doc.query_selector_all(sel) {
            Ok(found) => (Some(found.into_iter().filter_map(|n| index.get(&n).copied()).collect()), None),
            Err(_) => (None, Some(format!("{sel} is not a selector browsers read"))),
        },
    }
}

/// Lighthouse's metrics: the load as lfm knows it, from the page as served at the phone (at rest);
/// then the scripts' share from their first load, and what they report. Last, as the scripts
/// change the document.
fn load_metrics(mut doc: HtmlDocument, ids: &[NodeId], served: &crate::critical::Served, viewports: &[[u32; 2]], interact: bool) -> (Option<crate::script::Probe>, Result<MetricsOut, String>) {
    let crate::critical::Served { html, base, net, .. } = *served;
    doc.set_viewport(Viewport::new(viewports[0][0], viewports[0][1], 1.0, ColorScheme::Light));
    doc.set_prefers_reduced_motion(false);
    doc.set_viewport_scroll(blitz_dom::Point { x: 0.0, y: 0.0 });
    crate::util::prof("m resolve", || doc.resolve(30.0));
    let mut load = crate::util::prof("m lantern", || crate::lantern::model(&doc, ids, html, base, net, viewports[0]));
    let mut cls = crate::util::prof("m shift", || crate::lantern::unsized_shift(&doc, ids, viewports[0]));
    let script = if crate::script::scripted(&doc, ids) {
        let (probe, first_load, shift) = crate::util::prof("m script", || crate::script::probe(doc, ids, html, base, net.clone(), viewports, interact));
        crate::lantern::add_scripts(&mut load, &first_load, net, base);
        cls += shift;
        Some(probe)
    } else { None };
    let metrics = crate::lantern::metrics(&load).map(|m| MetricsOut { fcp: m.fcp, lcp: m.lcp, si: m.si, tbt: m.tbt, tti: m.tti, cls });
    (script, metrics)
}

/// A face as written: owner, sheet, line, conditional, family, display, range (strings by index),
/// and its sources (local or not, URL, format).
type FaceRow = (u32, u32, u32, u32, u32, u32, u32, Vec<(u32, u32, u32)>);

/// One page's style model as the binary answer carries it (see `Style.read` on the OCaml side).
struct Encoded {
    elements: usize,
    /// Which layout each variant is.
    slots: Vec<u32>,
    /// How many layouts the rows, boxes, paints, pseudo-elements and texts hold.
    layouts: usize,
    props: usize,
    t: Interner,
    names: Vec<u32>,
    rows: Vec<u32>,
    boxes: Vec<f32>,
    paints: Vec<u32>,
    anims: Vec<(u32, u32, u32)>,
    custom: Vec<(u32, u32)>,
    faces: Vec<FaceRow>,
    lifted: Vec<u32>,
    pseudos: Pseudos,
    texts: Vec<Vec<(u32, RootText)>>,
    misses: Vec<(u32, u32, u32, u32)>,
}

impl Encoded {
    fn bytes(self) -> Vec<u8> {
        let Encoded { elements, slots, layouts, props, t, names, rows, boxes, paints, anims, custom, faces, lifted, pseudos, texts, misses } = self;
        let mut out = Vec::with_capacity(64 + 4 * (rows.len() * 5 + t.rows.len() * props));
        let u32s = |o: &mut Vec<u8>, v: u32| o.extend_from_slice(&v.to_le_bytes());
        u32s(&mut out, elements as u32);
        u32s(&mut out, slots.len() as u32);
        for s in slots { u32s(&mut out, s); }
        u32s(&mut out, layouts as u32);
        u32s(&mut out, props as u32);
        u32s(&mut out, t.strings.len() as u32);
        for s in &t.strings { u32s(&mut out, s.len() as u32); out.extend_from_slice(s.as_bytes()); }
        for n in names { u32s(&mut out, n); }
        u32s(&mut out, t.rows.len() as u32);
        for r in &t.rows { for &v in r { u32s(&mut out, v); } }
        for r in rows { u32s(&mut out, r); }
        for b in boxes { out.extend_from_slice(&b.to_le_bytes()); }
        for p in paints { u32s(&mut out, p); }
        u32s(&mut out, anims.len() as u32);
        for (name, flags, relayout) in anims { u32s(&mut out, name); u32s(&mut out, flags); u32s(&mut out, relayout); }
        u32s(&mut out, custom.len() as u32);
        for (name, value) in custom { u32s(&mut out, name); u32s(&mut out, value); }
        u32s(&mut out, faces.len() as u32);
        for (owner, sheet, line, cond, family, display, range, sources) in faces {
            for v in [owner, sheet, line, cond, family, display, range, sources.len() as u32] { u32s(&mut out, v); }
            for (l, u, h) in sources { for v in [l, u, h] { u32s(&mut out, v); } }
        }
        // The elements :hover rules lift: how many, and the first in document order.
        u32s(&mut out, lifted.len() as u32);
        u32s(&mut out, lifted.first().copied().unwrap_or(u32::MAX));
        // Pseudo-elements: owner, kind (0 ::before, 1 ::after), a row per layout, a box per layout.
        u32s(&mut out, pseudos.len() as u32);
        for ((owner, kind), per) in &pseudos {
            u32s(&mut out, *owner);
            u32s(&mut out, *kind);
            for (r, _) in per { u32s(&mut out, *r); }
            for (_, b) in per { for f in b { out.extend_from_slice(&f.to_le_bytes()); } }
        }
        for per in texts {
            u32s(&mut out, per.len() as u32);
            for (text, r) in per {
                for v in [r.root, text, r.lines.len() as u32] { u32s(&mut out, v); }
                for (a, b) in r.lines { u32s(&mut out, a); u32s(&mut out, b); }
                u32s(&mut out, r.runs.len() as u32);
                for ((a, b, el, line, rect), g) in r.runs.into_iter().zip(r.grounds) {
                    for v in [a, b, el, line] { u32s(&mut out, v); }
                    for f in rect.into_iter().chain(g) { out.extend_from_slice(&f.to_le_bytes()); }
                }
                u32s(&mut out, r.inks.len() as u32);
                for (el, c) in r.inks {
                    u32s(&mut out, el);
                    for f in c { out.extend_from_slice(&f.to_le_bytes()); }
                }
            }
        }
        u32s(&mut out, misses.len() as u32);
        for (el, want, used, chars) in misses { for v in [el, want, used, chars] { u32s(&mut out, v); } }
        out
    }
}

pub fn compute(frame: &Frame) -> Result<Vec<u8>, String> {
    let req: Request = serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    if req.viewports.is_empty() { return Err("no viewport to style at".into()); }
    prefs();
    // Each property asked; with `expand`, a shorthand stands for its longhands, in their order.
    let props = req.props.iter().map(|p| match PropertyId::parse_enabled_for_all_content(p) {
        Ok(id) => match (id.longhand_id(), id.as_shorthand()) {
            (Some(l), _) => Ok(vec![l]),
            (None, Ok(s)) if req.expand => Ok(s.longhands().collect()),
            (None, Ok(s)) => Err(format!("{p} is a shorthand: ask for its longhands, {}",
                s.longhands().map(|l| l.name()).collect::<Vec<_>>().join(", "))),
            (None, Err(_)) => Err(format!("unknown CSS property {p}")),
        },
        Err(_) => Err(format!("unknown CSS property {p}")),
    }).collect::<Result<Vec<_>, String>>()?.concat();
    let names = props.iter().map(|l| l.name().to_string()).collect();
    // The site's stylesheets and fonts, once for every page.
    let files = req.files.iter().map(|f| Ok((f.url.clone(), bytes::Bytes::copy_from_slice(frame.blob(f.data_blob)?))))
        .collect::<Result<HashMap<_, _>, String>>()?;
    // Only stylesheets can name the scheme or the motion preference; images and fonts never do.
    let sheets = || files.iter().filter(|(u, _)| u.split(['?', '#']).next().is_some_and(|p| p.ends_with(".css"))).map(|(_, f)| f);
    let scheme = sheets().any(|f| names_scheme(f));
    let reduce = sheets().any(|f| names_motion(f));
    let net = Arc::new(MemNet { files, paths: req.paths.iter().cloned().collect(), sizes: req.sizes.iter().cloned().collect(), scheme, reduce, ..Default::default() });
    let docs = req.docs.iter().map(|d| Ok((frame.text(d.html_blob)?.to_string(), d.base.clone(), d.sheets.clone(), d.interact)))
        .collect::<Result<Vec<_>, String>>()?;
    let painted = crate::critical::painted();
    // The properties that lay the page out again (`Style.relayout`): longhands, by the name a
    // finding gives.
    let relayout: Vec<(String, PropertyDeclarationId)> = req.relayout.iter()
        .filter_map(|p| PropertyId::parse_enabled_for_all_content(p).ok().and_then(|id| id.longhand_id()).map(|id| (p.clone(), PropertyDeclarationId::Longhand(id))))
        .collect();
    let asked = Asked { split_any: req.split_any, select: req.select.as_deref(), print: req.print };
    let mut out = par_map_heaviest_first(&docs, |d| d.0.len(), |d| one(d, &net, &props, &painted, &relayout, &asked, &req.viewports),
        |_, m| DocOut { error: Some(format!("styling failed on this page: {m}")), ..Default::default() });
    crate::util::prof_report("styles");
    let mut w = Writer::default();
    for d in &mut out {
        d.styles_blob = w.place(d.data.len());
        d.critical_blob = w.place(d.critical_css.len());
        d.paint_blob = w.place(d.paint_rgb.len());
    }
    // Each page's own answer is JSON of its own, in a blob: the compiler reads the pages' answers on
    // all its domains, rather than one header holding them all on one.
    let headers = out.iter().map(|d| serde_json::to_vec(d).map_err(|e| e.to_string())).collect::<Result<Vec<_>, String>>()?;
    let docs: Vec<DocRef> = headers.iter().map(|h| DocRef { doc_blob: w.place(h.len()) }).collect();
    let response = Response { docs, variants: variants(req.viewports.len()), props: names };
    w.finish(&response, out.iter().flat_map(|d| [d.data.as_slice(), d.critical_css.as_slice(), d.paint_rgb.as_slice()]).chain(headers.iter().map(Vec::as_slice)))
}


#[cfg(test)]
mod columns;
#[cfg(test)]
mod subgrid;

#[cfg(test)]
mod tests {
    #[test]
    fn data_urls_decode() {
        use super::data_url;
        assert_eq!(data_url("data:text/plain;base64,aGVsbG8=").as_deref(), Some(&b"hello"[..]));
        assert_eq!(data_url("data:image/svg+xml,%3Csvg%3E").as_deref(), Some(&b"<svg>"[..]));
        assert_eq!(data_url("DATA:;base64,YQ").as_deref(), Some(&b"a"[..]));
        assert_eq!(data_url("data:;base64,*"), None);
        assert_eq!(data_url("https://x.dev/a.png"), None);
    }

    #[test]
    fn hover_selectors_and_lifts() {
        use super::{lifts, unhovered};
        assert_eq!(unhovered(".card:hover").as_deref(), Some(".card"));
        assert_eq!(unhovered(".grid .card:hover .icon").as_deref(), Some(".grid .card .icon"));
        assert_eq!(unhovered(":is(.a:hover) .b"), None);
        assert_eq!(unhovered(".a:hovered"), None);
        assert_eq!(unhovered(".a"), None);
        assert_eq!(unhovered(":hover"), None);
        assert!(lifts("transform", "translateY(-4px)"));
        assert!(lifts("transform", "translate(0, -2px) scale(1.02)"));
        assert!(lifts("translate", "0px -3px"));
        assert!(!lifts("transform", "translateY(4px)"));
        assert!(!lifts("transform", "scale(1.05)"));
        assert!(!lifts("translate", "4px"));
    }

    /// Text in a generic family, and in `local()` faces sized with the metric descriptors, measures
    /// as Chrome lays it out on macOS (with Arial and Times New Roman installed): the widths to the
    /// hundredth, or within the 0.04 % a whole-unit em gives `size-adjust`; line heights within the
    /// pixel Chrome rounds the ascent and descent to. `serif` is Times New Roman's, as Chrome on
    /// Windows draws it (macOS draws it in Times, 0.02 px wider here).
    #[test]
    fn generic_and_local_fonts_measure_as_browsers_draw_them() {
        use super::*;
        prefs();
        let html = r#"<!doctype html><html><head><style>
@font-face{font-family:Big;src:local(Arial);size-adjust:150%}
@font-face{font-family:Tall;src:local(ArialMT);size-adjust:150%;ascent-override:100%;descent-override:50%;line-gap-override:0%}
@font-face{font-family:Heavy;src:local("Arial Bold")}
@font-face{font-family:Gone;src:local(Nope)}
body{margin:0;font:20px sans-serif} span{display:inline-block}
</style></head><body><span id=a>Hamburgefonstiv</span><br><span id=b style="font-family:Big">Hamburgefonstiv</span><br><span id=c style="font-family:Tall">Hamburgefonstiv</span><br><span id=d style="font-family:Heavy">Hamburgefonstiv</span><br><span id=e style="font-family:Gone,serif">Hamburgefonstiv</span><br><span id=f style="font-family:Helvetica">Hamburgefonstiv</span><br><span id=g style="font-family:'Times New Roman'">Hamburgefonstiv</span>"#;
        let net = Arc::new(MemNet::default());
        let mut doc = HtmlDocument::from_html(html, DocumentConfig {
            base_url: Some("https://x.dev/".into()), net_provider: Some(net as Arc<dyn NetProvider>),
            font_ctx: Some(font_context()), viewport: Some(Viewport::new(800, 600, 1.0, ColorScheme::Light)), ..Default::default()
        });
        doc.handle_messages();
        doc.resolve(0.0);
        for (sel, width, height) in [("#a", 151.188, 23.0), ("#b", 226.781, 34.0), ("#c", 226.781, 45.0), ("#d", 164.469, 23.0), ("#e", 139.609, 23.0), ("#f", 151.188, 23.0), ("#g", 139.609, 23.0)] {
            let id = doc.query_selector(sel).unwrap().unwrap();
            let [_, _, w, h] = client_rect(&doc, id).unwrap();
            assert!((w - width).abs() < 0.01_f64.max(width * 0.0004) && (h - height).abs() < 1.0, "{sel}: {w}x{h}, Chrome {width}x{height}");
        }
    }

    #[test]
    fn local_names_find_the_twin_face_in_its_style() {
        use super::{local_face, OWN};
        let is = |name: &str, family: usize, style: usize| local_face(name).is_some_and(|f| std::ptr::eq(f, OWN[family][style]));
        assert!(is("Arial", 1, 0) && is("ArialMT", 1, 0) && is("Arial-BoldItalicMT", 1, 3) && is("Helvetica-Oblique", 1, 2));
        assert!(is("Times New Roman", 0, 0) && is("TimesNewRomanPS-BoldMT", 0, 1) && is("Times-Roman", 0, 0) && is("Times Italic", 0, 2));
        assert!(is("Courier New", 2, 0) && is("CourierNewPS-BoldItalicMT", 2, 3) && is("Liberation Mono", 2, 0) && is("Arimo Bold", 1, 1));
        for other in ["Arial Narrow", "Arial Black", "Helvetica Neue", "Roboto", "Menlo Regular", "", "Bold"] {
            assert!(local_face(other).is_none(), "{other}");
        }
    }

    #[test]
    fn every_property_the_rules_read_is_known_with_the_prefs_on() {
        super::prefs();
        for p in ["backdrop-filter", "-webkit-text-fill-color", "mask-image", "filter", "background-clip", "scroll-behavior"] {
            assert!(blitz_dom::css_property_is_supported(p), "{p}");
        }
    }
}

#[cfg(test)]
mod speed {
    use super::*;

    /// cargo test --release style::speed -- --ignored --nocapture
    #[test]
    #[ignore]
    fn first_and_later_pages() {
        let t = std::time::Instant::now();
        prefs();
        eprintln!("prefs (default stylesheet, Stylo preferences): {:.2} ms", t.elapsed().as_secs_f64() * 1e3);
        let t = std::time::Instant::now();
        let _ = font_context();
        eprintln!("font context: {:.2} ms", t.elapsed().as_secs_f64() * 1e3);
        let props: Vec<LonghandId> = ["color", "display", "font-family", "background-image", "box-shadow"]
            .iter().filter_map(|p| PropertyId::parse_enabled_for_all_content(p).ok().and_then(|id| id.longhand_id())).collect();
        let net = Arc::new(MemNet::default());
        // An inline SVG: its first one in a process once cost tens of milliseconds (system fonts).
        let page = (r#"<!doctype html><html lang="en"><head><style>.card{padding:1rem;border:1px solid #ddd;display:grid}</style></head><body><main><h1>T</h1><div class="card"><svg viewBox="0 0 1 1"><text>A</text></svg><p>One</p></div><div class="card"><p>Two</p></div><div class="card"><p>Three</p></div></main></body></html>"#.to_string(), "https://x.dev/".to_string(), Vec::new(), false);
        let viewports = [[390u32, 844u32], [768, 1024], [1440, 900]];
        for i in 0..5 {
            let t = std::time::Instant::now();
            std::hint::black_box(one(&page, &net, &props, &crate::critical::painted(), &[], &Asked { split_any: false, select: None, print: false }, &viewports));
            eprintln!("page {i}: {:.2} ms", t.elapsed().as_secs_f64() * 1e3);
        }
    }
}
