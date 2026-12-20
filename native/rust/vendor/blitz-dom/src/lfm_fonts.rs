//! lfm: `@font-face` `unicode-range`, which Blitz ignored (to be offered upstream).
//!
//! A family split across faces by `unicode-range` (a subset for digits, another file for letters,
//! both weight 200) registered as one family with two fonts of the same weight, so the first one
//! answered for every character and the rest fell back to another family. Browsers use each face
//! only for the characters in its range, the face defined last first.
//!
//! Each ranged face is registered under an alias of its own, with its character map cut to its
//! range, and every font stack that names the family tries the aliases first, last defined first.
//! Coverage then equals the declared range exactly.

use std::collections::HashMap;
use std::sync::{LazyLock, Mutex};

/// One `@font-face` of a family: its weight, whether it is italic, and its alias when it has a
/// `unicode-range`; its key, so a document records it once; whether a `local()` source gave it.
#[derive(Clone)]
struct Face {
    key: u64,
    weight: f32,
    italic: bool,
    alias: Option<String>,
    local: bool,
}

/// Each document's faces by family, in the order they were first defined; and each face's alias
/// by its key, the same in every document (the fonts live in one shared collection). Faces are a
/// document's own: another page that declares the family otherwise does not change this one's.
static FACES: LazyLock<Mutex<(HashMap<(usize, String), Vec<Face>>, HashMap<u64, Option<String>>)>> =
    LazyLock::new(Default::default);

std::thread_local! {
    /// The document whose styles and layout are being resolved on this thread.
    static CURRENT: std::cell::Cell<Option<usize>> = const { std::cell::Cell::new(None) };
}

/// While the guard lives, this thread resolves document `id`: font stacks match its faces.
pub struct Entered(Option<usize>);

pub fn enter(id: usize) -> Entered {
    Entered(CURRENT.with(|c| c.replace(Some(id))))
}

impl Drop for Entered {
    fn drop(&mut self) {
        CURRENT.with(|c| c.set(self.0));
    }
}

/// Forgets a dropped document's faces.
pub(crate) fn forget(doc: usize) {
    FACES.lock().unwrap().0.retain(|(d, _), _| *d != doc);
}

/// Records the face `key` (its bytes and descriptors) of `family` for document `doc`, `local` when
/// a `local()` source gave it: its alias when it is `ranged`.
pub(crate) fn register(doc: usize, family: &str, key: u64, weight: f32, italic: bool, ranged: bool, local: bool) -> Option<String> {
    let mut guard = FACES.lock().unwrap();
    let (families, keys) = &mut *guard;
    let alias = match keys.get(&key) {
        Some(a) => a.clone(),
        None => {
            let a = ranged.then(|| format!("{family}\u{1}lfm-range-{}", keys.len()));
            keys.insert(key, a.clone());
            a
        }
    };
    let list = families.entry((doc, family.to_lowercase())).or_default();
    if !list.iter().any(|f| f.key == key) {
        list.push(Face { key, weight, italic, alias: alias.clone(), local });
    }
    alias
}

/// Which `@font-face` family each registered font file belongs to, by its blob's id: what tells a
/// glyph run drawn in the declared family from one drawn in a fallback.
static BLOBS: LazyLock<Mutex<HashMap<u64, String>>> = LazyLock::new(Default::default);

pub(crate) fn note_blob(id: u64, family: &str) {
    BLOBS.lock().unwrap().insert(id, family.to_string());
}

/// The `@font-face` family a font file was registered for; `None` for lfm's fallback font.
pub fn family_of_blob(id: u64) -> Option<String> {
    BLOBS.lock().unwrap().get(&id).cloned()
}

/// Whether the page declares `family` with `@font-face`, so the name is its faces and not a
/// system font's.
pub fn declared(family: &str) -> bool {
    let Some(doc) = CURRENT.with(|c| c.get()) else { return false };
    FACES.lock().unwrap().0.contains_key(&(doc, family.to_lowercase()))
}

/// Whether the page ships a face of `family` (a font file, not a `local()` font): only then is a
/// glyph drawn in another font one the page's font lacks. Which font a `local()` source finds,
/// and what it covers, is the visitor's machine's.
pub fn shipped(family: &str) -> bool {
    let Some(doc) = CURRENT.with(|c| c.get()) else { return false };
    FACES.lock().unwrap().0.get(&(doc, family.to_lowercase())).is_some_and(|faces| faces.iter().any(|f| !f.local))
}

/// The characters of `chars` the font (font `index` of `data`) has no glyph for: a font drawing a
/// character it lacks draws an empty box, where a browser falls back to a system font. The font
/// is read once for all of them.
pub fn uncovered(data: &[u8], index: u32, chars: impl Iterator<Item = char>) -> String {
    use skrifa::MetadataProvider;
    let Ok(f) = skrifa::FontRef::from_index(data, index) else { return String::new() };
    let map = f.charmap();
    chars.filter(|&c| map.map(c).is_none()).collect()
}

/// The weight CSS font matching picks among `available` for `wanted` (CSS Fonts 4, 5.2): the
/// weight itself; below 400 the nearest lighter, then heavier; above 500 the nearest heavier, then
/// lighter; from 400 to 500 up to 500 first, then lighter, then heavier.
fn matched(wanted: f32, available: &[f32]) -> Option<f32> {
    if available.iter().any(|&w| w == wanted) {
        return Some(wanted);
    }
    let below = || available.iter().copied().filter(|&w| w < wanted).fold(None, |m: Option<f32>, w| Some(m.map_or(w, |m| m.max(w))));
    let above = || available.iter().copied().filter(|&w| w > wanted).fold(None, |m: Option<f32>, w| Some(m.map_or(w, |m| m.min(w))));
    if wanted < 400.0 {
        below().or_else(above)
    } else if wanted > 500.0 {
        above().or_else(below)
    } else {
        available.iter().copied().filter(|&w| w > wanted && w <= 500.0).fold(None, |m: Option<f32>, w| Some(m.map_or(w, |m| m.min(w))))
            .or_else(below)
            .or_else(above)
    }
}

/// What a font stack that names `family` tries for text of `weight` and `italic`, as CSS font
/// matching chooses: the family's faces of the matched weight (and style), its `unicode-range`
/// faces among them first, the last defined first; and whether the family itself follows, which
/// it does only when a face without a range has that weight. A character no face of the matched
/// weight covers goes on to the next family, never to another weight of this one. A family with no
/// `@font-face` (a system font) is left to the font library.
pub(crate) fn stack(family: &str, weight: f32, italic: bool) -> (Vec<String>, bool) {
    let Some(doc) = CURRENT.with(|c| c.get()) else { return (Vec::new(), true) };
    let guard = FACES.lock().unwrap();
    let Some(faces) = guard.0.get(&(doc, family.to_lowercase())) else { return (Vec::new(), true) };
    let styled: Vec<&Face> = {
        let same: Vec<&Face> = faces.iter().filter(|f| f.italic == italic).collect();
        if same.is_empty() { faces.iter().collect() } else { same }
    };
    let weights: Vec<f32> = styled.iter().map(|f| f.weight).collect();
    let Some(w) = matched(weight, &weights) else { return (Vec::new(), true) };
    let chosen: Vec<&&Face> = styled.iter().filter(|f| f.weight == w).collect();
    let aliases = chosen.iter().rev().filter_map(|f| f.alias.clone()).collect();
    let whole = chosen.iter().any(|f| f.alias.is_none());
    (aliases, whole)
}

#[cfg(test)]
mod tests {
    use super::matched;

    #[test]
    fn weights_match_as_css_matches_them() {
        let w = [200.0, 400.0, 800.0];
        assert_eq!(matched(800.0, &w), Some(800.0));
        assert_eq!(matched(700.0, &w), Some(800.0));
        assert_eq!(matched(300.0, &w), Some(200.0));
        assert_eq!(matched(100.0, &w), Some(200.0));
        assert_eq!(matched(450.0, &w), Some(400.0));
        assert_eq!(matched(400.0, &[300.0, 500.0, 600.0]), Some(500.0));
        assert_eq!(matched(900.0, &[200.0]), Some(200.0));
    }
}

/// An `@font-face` rule's metric descriptors, each a fraction (`size-adjust: 104%` is 1.04);
/// `None` where the rule leaves the font's own (`normal`).
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Metrics {
    pub size: Option<f32>,
    pub ascent: Option<f32>,
    pub descent: Option<f32>,
    pub line_gap: Option<f32>,
}

/// The face with `m` written into it, as browsers apply the descriptors (CSS Fonts 5, 4.10–4.11):
/// `size-adjust` scales every glyph and metric, which is a smaller em (`head.unitsPerEm`, so a
/// scale of upem / round(upem / size), within 1 / (2 em) of the size asked, 0.04 % for a 2048-unit
/// font at 150 %); an override sets the ascent, descent or line gap to that
/// share of the font size, scaled by `size-adjust` too, in the `hhea` and `OS/2` tables alike, so
/// any reader takes the same line. `None` when `m` changes nothing or `font` is no single sfnt.
pub(crate) fn adjusted(font: &[u8], m: &Metrics) -> Option<Vec<u8>> {
    let size = m.size.filter(|&s| s > 0.0 && s != 1.0);
    if size.is_none() && m.ascent.is_none() && m.descent.is_none() && m.line_gap.is_none() {
        return None;
    }
    let u16_at = |o: usize| Some(u16::from_be_bytes(font.get(o..o + 2)?.try_into().ok()?));
    let u32_at = |o: usize| Some(u32::from_be_bytes(font.get(o..o + 4)?.try_into().ok()?));
    if u32_at(0)? == u32::from_be_bytes(*b"ttcf") {
        return None;
    }
    let table = |tag: &[u8; 4]| -> Option<(usize, usize)> {
        (0..u16_at(4)? as usize).find_map(|k| {
            let r = 12 + 16 * k;
            (font.get(r..r + 4)? == tag).then(|| Some((u32_at(r + 8)? as usize, u32_at(r + 12)? as usize))).flatten()
        })
    };
    let (head, head_len) = table(b"head")?;
    if head_len < 54 {
        return None;
    }
    let upem = u16_at(head + 18)? as f32;
    let em = size.map_or(upem, |s| (upem / s).round().clamp(16.0, 16384.0));
    let mut out = font.to_vec();
    out[head + 18..head + 20].copy_from_slice(&(em as u16).to_be_bytes());
    // A share of the font size, scaled by size-adjust, in units of the new em.
    let scale = size.unwrap_or(1.0);
    let units = |v: f32| (v * scale * em).round().clamp(0.0, i16::MAX as f32) as i16;
    let mut put = |at: usize, v: i16| out[at..at + 2].copy_from_slice(&v.to_be_bytes());
    if let Some((hhea, _)) = table(b"hhea").filter(|&(_, len)| len >= 10) {
        if let Some(a) = m.ascent { put(hhea + 4, units(a)); }
        if let Some(d) = m.descent { put(hhea + 6, -units(d)); }
        if let Some(g) = m.line_gap { put(hhea + 8, units(g)); }
    }
    if let Some((os2, _)) = table(b"OS/2").filter(|&(_, len)| len >= 78) {
        if let Some(a) = m.ascent { put(os2 + 68, units(a)); put(os2 + 74, units(a)); }
        if let Some(d) = m.descent { put(os2 + 70, -units(d)); put(os2 + 76, units(d)); }
        if let Some(g) = m.line_gap { put(os2 + 72, units(g)); }
    }
    Some(out)
}

/// The font with a character map that holds only the code points in `ranges` (a format 12 table),
/// every other table as it was; `None` for what is not a single sfnt font.
pub(crate) fn restrict(font: &[u8], ranges: &[(u32, u32)]) -> Option<Vec<u8>> {
    use skrifa::MetadataProvider;
    let f = skrifa::FontRef::new(font).ok()?;
    let mut map: Vec<(u32, u32)> = f
        .charmap()
        .mappings()
        .filter(|(cp, _)| ranges.iter().any(|&(a, b)| *cp >= a && *cp <= b))
        .map(|(cp, g)| (cp, g.to_u32()))
        .collect();
    map.sort_unstable();
    // Consecutive code points on consecutive glyphs share a group.
    let mut groups: Vec<(u32, u32, u32)> = Vec::new();
    for (cp, g) in map {
        match groups.last_mut() {
            Some((start, end, glyph)) if *end + 1 == cp && *glyph + (cp - *start) == g => *end = cp,
            _ => groups.push((cp, cp, g)),
        }
    }
    let mut cmap = Vec::with_capacity(28 + 12 * groups.len());
    cmap.extend_from_slice(&0u16.to_be_bytes()); // version
    cmap.extend_from_slice(&1u16.to_be_bytes()); // one encoding record
    cmap.extend_from_slice(&3u16.to_be_bytes()); // Windows
    cmap.extend_from_slice(&10u16.to_be_bytes()); // full Unicode
    cmap.extend_from_slice(&12u32.to_be_bytes()); // subtable offset
    cmap.extend_from_slice(&12u16.to_be_bytes()); // format 12
    cmap.extend_from_slice(&0u16.to_be_bytes());
    cmap.extend_from_slice(&((16 + 12 * groups.len()) as u32).to_be_bytes());
    cmap.extend_from_slice(&0u32.to_be_bytes()); // language
    cmap.extend_from_slice(&(groups.len() as u32).to_be_bytes());
    for (a, b, g) in groups {
        for v in [a, b, g] {
            cmap.extend_from_slice(&v.to_be_bytes());
        }
    }
    replace_table(font, *b"cmap", &cmap)
}

/// The sfnt with table `tag` replaced (or added), the directory rebuilt.
fn replace_table(font: &[u8], tag: [u8; 4], table: &[u8]) -> Option<Vec<u8>> {
    let u16_at = |o: usize| Some(u16::from_be_bytes(font.get(o..o + 2)?.try_into().ok()?));
    let u32_at = |o: usize| Some(u32::from_be_bytes(font.get(o..o + 4)?.try_into().ok()?));
    let version = u32_at(0)?;
    if version == u32::from_be_bytes(*b"ttcf") {
        return None;
    }
    let n = u16_at(4)? as usize;
    let mut tables: Vec<([u8; 4], &[u8])> = Vec::with_capacity(n + 1);
    for k in 0..n {
        let r = 12 + 16 * k;
        let t: [u8; 4] = font.get(r..r + 4)?.try_into().ok()?;
        let (off, len) = (u32_at(r + 8)? as usize, u32_at(r + 12)? as usize);
        if t != tag {
            tables.push((t, font.get(off..off + len)?));
        }
    }
    tables.push((tag, table));
    tables.sort_by_key(|(t, _)| *t);
    let count = tables.len();
    let pow = (count as u16).checked_ilog2().unwrap_or(0);
    let search = (1u16 << pow) * 16;
    let mut out = Vec::with_capacity(font.len() + table.len());
    out.extend_from_slice(&version.to_be_bytes());
    out.extend_from_slice(&(count as u16).to_be_bytes());
    out.extend_from_slice(&search.to_be_bytes());
    out.extend_from_slice(&(pow as u16).to_be_bytes());
    out.extend_from_slice(&((count as u16) * 16 - search).to_be_bytes());
    let mut offset = 12 + 16 * count;
    for (t, data) in &tables {
        let sum = data
            .chunks(4)
            .map(|c| {
                let mut w = [0u8; 4];
                w[..c.len()].copy_from_slice(c);
                u32::from_be_bytes(w)
            })
            .fold(0u32, u32::wrapping_add);
        out.extend_from_slice(t);
        out.extend_from_slice(&sum.to_be_bytes());
        out.extend_from_slice(&(offset as u32).to_be_bytes());
        out.extend_from_slice(&(data.len() as u32).to_be_bytes());
        offset += (data.len() + 3) & !3;
    }
    for (_, data) in &tables {
        out.extend_from_slice(data);
        out.resize((out.len() + 3) & !3, 0);
    }
    Some(out)
}

/// lfm: the ink of glyphs drawn at `size` from `data`'s face `index` with variation `coords`
/// (normalized, as parley gives them), each at its pen position (x, y, the baseline, y down): the
/// union of their outlines' bounds as x0, y0, x1, y1, or `None` when none has ink (spaces). What
/// a printed page shows of the text, rather than the line box around it.
pub fn ink(data: &[u8], index: u32, size: f32, coords: &[i16], glyphs: impl Iterator<Item = (u32, f32, f32)>) -> Option<[f32; 4]> {
    use skrifa::MetadataProvider;
    let f = skrifa::FontRef::from_index(data, index).ok()?;
    let coords: Vec<skrifa::instance::NormalizedCoord> = coords.iter().map(|&c| skrifa::instance::NormalizedCoord::from_bits(c)).collect();
    let metrics = f.glyph_metrics(skrifa::instance::Size::new(size), skrifa::instance::LocationRef::new(&coords));
    let mut b: Option<[f32; 4]> = None;
    for (id, x, y) in glyphs {
        let Some(g) = metrics.bounds(skrifa::GlyphId::new(id)) else { continue };
        if g.x_max <= g.x_min && g.y_max <= g.y_min { continue; }
        // Font units grow upwards; the page grows downwards.
        let r = [x + g.x_min, y - g.y_max, x + g.x_max, y - g.y_min];
        b = Some(match b { None => r, Some(o) => [o[0].min(r[0]), o[1].min(r[1]), o[2].max(r[2]), o[3].max(r[3])] });
    }
    b
}

/// lfm: a variable font's instance as user-space axis values (tag, value), from the normalized
/// coordinates text was shaped with (F2Dot14, one per axis in `fvar` order): what a PDF writer
/// needs to embed the same instance. `avar` remapping is not undone.
pub fn user_axes(data: &[u8], index: u32, normalized: &[i16]) -> Vec<([u8; 4], f32)> {
    use skrifa::MetadataProvider;
    let Ok(f) = skrifa::FontRef::from_index(data, index) else { return Vec::new() };
    f.axes().iter().zip(normalized.iter()).map(|(a, &n)| {
        let n = n as f32 / 16384.0;
        let (min, def, max) = (a.min_value(), a.default_value(), a.max_value());
        let v = if n < 0.0 { def + n * (def - min) } else { def + n * (max - def) };
        (a.tag().to_be_bytes(), v)
    }).collect()
}
