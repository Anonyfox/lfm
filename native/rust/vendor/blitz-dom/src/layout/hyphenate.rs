//! lfm: `hyphens: auto` (CSS Text 3 §5.4). A browser breaks a word too long for its line at a
//! syllable in the text's language and draws a hyphen there. Parley breaks lines at soft hyphens
//! (U+00AD), so the words of text with `hyphens: auto` get a soft hyphen between their syllables,
//! from hypher's patterns, before the text is laid out; the painter draws the hyphen at a line
//! that ends in one (blitz-paint's text.rs). To be offered upstream.

use std::borrow::Cow;
use style::properties::ComputedValues;
use style::values::specified::text::Hyphens;

/// The patterns to hyphenate an element's text with: its `lang` when `hyphens` is `auto` and
/// hypher knows the language.
pub(crate) fn language(style: &ComputedValues) -> Option<hypher::Lang> {
    if style.get_inherited_text().hyphens != Hyphens::Auto {
        return None;
    }
    let lang = style.get_font()._x_lang.0.to_string();
    let code: Vec<u8> = lang.bytes().take_while(|b| b.is_ascii_alphabetic()).map(|b| b.to_ascii_lowercase()).collect();
    match code.as_slice() {
        [a, b] => hypher::Lang::from_iso([*a, *b]),
        _ => None,
    }
}

/// Words this short are never hyphenated, as browsers leave them whole.
const MIN_WORD: usize = 5;

/// The text with a soft hyphen between the syllables of each word of letters. Words that already
/// hold a soft hyphen keep the author's.
pub(crate) fn hyphenate(text: &str, lang: hypher::Lang) -> Cow<'_, str> {
    let mut out = String::new();
    let mut last = 0;
    let mut chars = text.char_indices().peekable();
    while let Some((start, c)) = chars.next() {
        if !c.is_alphabetic() {
            continue;
        }
        let mut end = start + c.len_utf8();
        let mut count = 1;
        let mut shy = false;
        while let Some(&(i, d)) = chars.peek() {
            if d.is_alphabetic() || d == '\u{AD}' {
                shy |= d == '\u{AD}';
                count += 1;
                end = i + d.len_utf8();
                chars.next();
            } else {
                break;
            }
        }
        if count < MIN_WORD || shy {
            continue;
        }
        let word = &text[start..end];
        let mut syllables = hypher::hyphenate(word, lang).peekable();
        if syllables.peek().map(|s| s.len()) == Some(word.len()) {
            continue;
        }
        out.push_str(&text[last..start]);
        let mut first = true;
        for s in syllables {
            if !first {
                out.push('\u{AD}');
            }
            out.push_str(s);
            first = false;
        }
        last = end;
    }
    if last == 0 {
        return Cow::Borrowed(text);
    }
    out.push_str(&text[last..]);
    Cow::Owned(out)
}

/// The hyphen a line broken at a soft hyphen shows, in the font of its last glyph run: its advance
/// in layout units (0 when the font has no hyphen).
fn hyphen_advance(line: &parley::Line<'_, crate::node::TextBrush>) -> f32 {
    use skrifa::MetadataProvider as _;
    let Some(run) = line.items().filter_map(|i| match i {
        parley::PositionedLayoutItem::GlyphRun(g) => Some(g),
        _ => None,
    }).last() else { return 0.0 };
    let run = run.run();
    let font = run.font();
    let Ok(face) = skrifa::FontRef::from_index(font.data.as_ref(), font.index) else { return 0.0 };
    let charmap = face.charmap();
    let Some(id) = charmap.map('\u{2010}').or_else(|| charmap.map('-')) else { return 0.0 };
    face.glyph_metrics(skrifa::instance::Size::new(run.font_size()), skrifa::instance::LocationRef::default())
        .advance_width(id)
        .unwrap_or(0.0)
}

/// Whether the line ends at a soft hyphen, so the painter draws a hyphen after it.
fn ends_at_soft_hyphen(line: &parley::Line<'_, crate::node::TextBrush>, text: &str) -> bool {
    let end = line.text_range().end.min(text.len());
    text.get(..end).is_some_and(|t| t.trim_end().ends_with('\u{AD}'))
}

/// Lines broken at a soft hyphen keep room for the hyphen the painter draws, as browsers break
/// them: Parley does not count it, so a line whose hyphen would cross the line's end is broken
/// again narrower by the hyphen. The first such line is fixed, then the lines after it are broken
/// again, a few rounds at most. Only for text without floats beside it (a float, once placed,
/// cannot be placed again).
pub(crate) fn fit_soft_hyphens(
    layout: &mut parley::Layout<crate::node::TextBrush>,
    text: &str,
    layout_max: f32,
    line_x: f32,
    line_max: f32,
) {
    let mut narrower: Vec<(usize, f32)> = Vec::new();
    for _ in 0..8 {
        let first = layout.lines().enumerate().find_map(|(i, line)| {
            if narrower.iter().any(|(k, _)| *k == i) || !ends_at_soft_hyphen(&line, text) {
                return None;
            }
            let hyphen = hyphen_advance(&line);
            let allowed = line_max - narrower.iter().find(|(k, _)| *k == i).map_or(0.0, |n| n.1);
            (line.metrics().advance + hyphen > allowed + 0.01).then_some((i, hyphen))
        });
        let Some(fix) = first else { return };
        narrower.push(fix);
        let mut breaker = layout.break_lines();
        let state = breaker.state_mut();
        state.set_layout_max_advance(layout_max);
        let set = |state: &mut parley::BreakerState, i: usize| {
            state.set_line_x(line_x);
            state.set_line_max_advance(line_max - narrower.iter().find(|(k, _)| *k == i).map_or(0.0, |n| n.1));
        };
        set(state, 0);
        let mut line = 0;
        while let Some(y) = breaker.break_next() {
            if let parley::YieldData::LineBreak(_) = y {
                line += 1;
                set(breaker.state_mut(), line);
            }
        }
        breaker.finish();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn words_get_soft_hyphens_between_syllables_in_their_language() {
        let de = hyphenate("Die Schädlingsbekämpfer kommen.", hypher::Lang::German);
        assert!(de.contains("Schäd\u{AD}lings"), "{de:?}");
        assert!(de.contains("kom\u{AD}men."), "{de:?}");
        assert!(de.starts_with("Die "));
        // Short words, numbers and the author's own soft hyphens are left as they are.
        assert_eq!(hyphenate("Ein Tag, 2027", hypher::Lang::German), "Ein Tag, 2027");
        assert_eq!(hyphenate("Kühl\u{AD}schrank", hypher::Lang::German), "Kühl\u{AD}schrank");
    }
}
