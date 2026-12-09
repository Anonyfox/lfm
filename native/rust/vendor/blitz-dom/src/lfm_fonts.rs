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
/// `unicode-range`.
#[derive(Clone)]
struct Face {
    weight: f32,
    italic: bool,
    alias: Option<String>,
}

/// Each family's faces in the order they were first defined, and each face's key, so the same
/// face is recorded once and gets the same alias in every document.
static FACES: LazyLock<Mutex<(HashMap<String, Vec<Face>>, HashMap<u64, Option<String>>)>> =
    LazyLock::new(Default::default);

/// Records the face `key` (its bytes and descriptors) of `family`: its alias when it is `ranged`.
pub(crate) fn register(family: &str, key: u64, weight: f32, italic: bool, ranged: bool) -> Option<String> {
    let mut guard = FACES.lock().unwrap();
    let (families, keys) = &mut *guard;
    if let Some(a) = keys.get(&key) {
        return a.clone();
    }
    let list = families.entry(family.to_lowercase()).or_default();
    let alias = ranged.then(|| format!("{family}\u{1}lfm-range-{}", list.len()));
    list.push(Face { weight, italic, alias: alias.clone() });
    keys.insert(key, alias.clone());
    alias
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
    let guard = FACES.lock().unwrap();
    let Some(faces) = guard.0.get(&family.to_lowercase()) else { return (Vec::new(), true) };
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
