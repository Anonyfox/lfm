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

/// Each family's ranged faces, by their aliases in the order they were first defined, and each
/// face's alias by its key, so the same face gets the same alias in every document.
static RANGED: LazyLock<Mutex<(HashMap<String, Vec<String>>, HashMap<u64, String>)>> =
    LazyLock::new(Default::default);

/// The alias of the ranged face `key` (its bytes and descriptors) of `family`, made the first time
/// the face is seen.
pub(crate) fn alias(family: &str, key: u64) -> String {
    let mut guard = RANGED.lock().unwrap();
    let (families, faces) = &mut *guard;
    if let Some(a) = faces.get(&key) {
        return a.clone();
    }
    let list = families.entry(family.to_lowercase()).or_default();
    let alias = format!("{family}\u{1}lfm-range-{}", list.len());
    list.push(alias.clone());
    faces.insert(key, alias.clone());
    alias
}

/// The aliases a font stack tries before `family`: its ranged faces, the last defined first.
pub(crate) fn aliases(family: &str) -> Vec<String> {
    let guard = RANGED.lock().unwrap();
    guard.0.get(&family.to_lowercase()).map(|l| l.iter().rev().cloned().collect()).unwrap_or_default()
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
