//! The paper's math (paper.md 5): each formula laid out by RaTeX (KaTeX's layout, in Rust) and drawn
//! as one self-contained SVG in CSS px, with its MathML from pulldown-latex for the HTML version.
//!
//! The SVG holds no text: every glyph is its outline from the KaTeX fonts (assets/katex), all glyphs
//! of one colour in one path, and rules are rects. Blitz paints inline SVG on screen and in the PDF as
//! vector paths, so the PDF proof compares like with like. Ink in the default colour is
//! `currentColor`, so a formula takes its text's colour (and dark mode); `\color` keeps its own.
//!
//! Coordinates: RaTeX answers em units, y downward, the baseline at y = height. The SVG is the
//! formula's box grown to its ink (an integral or a tall delimiter reaches past the box, which a
//! viewBox would clip), in px with the box's origin at 0 0; width, height above the baseline and
//! depth below it are the SVG's, so the caller sets it on the baseline with
//! `vertical-align: -depth px`. Numbers are written with two decimals (a hundredth of a px), so the
//! same formula at the same size is the same bytes on every machine.
//!
//! A formula RaTeX cannot parse, or that needs a glyph the KaTeX fonts lack, is answered with a
//! message naming the problem. pulldown-latex covers a little less than KaTeX: a formula it cannot
//! write as MathML is an error too, since the HTML version would show it in red. `\tag{…}` is left to
//! RaTeX in the SVG and added after the formula in the MathML (pulldown-latex does not know it).
use crate::util::{par_map, Blob, Frame, Writer};
use ratex_font::FontId;
use ratex_layout::{layout, to_display_list, validate_layout, LayoutOptions};
use ratex_types::{Color, DisplayItem, MathStyle, PathCommand};
use serde::{Deserialize, Serialize};
use skrifa::instance::{LocationRef, Size};
use skrifa::outline::{DrawSettings, OutlinePen};
use skrifa::{FontRef, MetadataProvider};
use std::fmt::Write as _;
use std::sync::OnceLock;

#[derive(Deserialize)]
struct Request {
    /// The font size, in CSS px per em.
    size: f64,
    formulas: Vec<Formula>,
}

#[derive(Deserialize)]
struct Formula {
    tex_blob: Blob,
    #[serde(default)]
    display: bool,
}

#[derive(Serialize)]
#[serde(untagged)]
enum Answer {
    Laid { svg_blob: Blob, mathml_blob: Blob, width: f64, height: f64, depth: f64 },
    Refused { error: String },
}

#[derive(Serialize)]
struct Response {
    formulas: Vec<Answer>,
}

/// One formula, laid out and drawn; sizes in px.
#[derive(Debug, PartialEq)]
pub struct Rendered {
    pub svg: String,
    pub mathml: String,
    pub width: f64,
    pub height: f64,
    pub depth: f64,
}

pub fn render(frame: &Frame) -> Result<Vec<u8>, String> {
    let req: Request = serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    if !(req.size.is_finite() && req.size > 0.0) {
        return Err(format!("the font size must be a positive number of px, not {}", req.size));
    }
    let items = req.formulas.iter().map(|f| Ok((frame.text(f.tex_blob)?, f.display))).collect::<Result<Vec<_>, String>>()?;
    let done = par_map(&items, |&(tex, display)| formula(tex, display, req.size), |_, e| Err(format!("the math layout failed: {e}")));
    let mut w = Writer::default();
    let formulas = done
        .iter()
        .map(|r| match r {
            Ok(r) => Answer::Laid {
                svg_blob: w.place(r.svg.len()),
                mathml_blob: w.place(r.mathml.len()),
                width: r.width,
                height: r.height,
                depth: r.depth,
            },
            Err(e) => Answer::Refused { error: e.clone() },
        })
        .collect();
    let parts = done.iter().filter_map(|r| r.as_ref().ok()).flat_map(|r| [r.svg.as_bytes(), r.mathml.as_bytes()]);
    w.finish(&Response { formulas }, parts)
}

/// Lay one formula out at `size` px per em and draw it.
pub fn formula(tex: &str, display: bool, size: f64) -> Result<Rendered, String> {
    let ast = ratex_parser::parser::parse(tex).map_err(|e| located(tex, &e.message, e.loc.map(|l| l.start)))?;
    let options = LayoutOptions { style: if display { MathStyle::Display } else { MathStyle::Text }, ..Default::default() };
    let root = layout(&ast, &options);
    validate_layout(&root)?;
    let list = to_display_list(&root);
    let (svg, width, height, depth) = svg(&list, size)?;
    let mathml = mathml(tex, display)?;
    Ok(Rendered { svg, mathml, width, height, depth })
}

/// RaTeX's message, with where in the formula it stopped.
fn located(tex: &str, message: &str, at: Option<usize>) -> String {
    match at {
        Some(at) if at >= tex.len() => format!("{message}, at the end of the formula"),
        Some(at) => {
            let n = tex.char_indices().take_while(|&(i, _)| i < at).count() + 1;
            format!("{message}, at character {n} of the formula")
        }
        None => message.to_string(),
    }
}

// ── MathML ──

/// The formula as MathML Core, `display="block"` for display math. The tag a formula carries
/// (`\tag{3}`, `\tag*{A}`) follows it as text, since pulldown-latex knows no `\tag`; `\notag` and
/// `\nonumber` are dropped.
fn mathml(tex: &str, display: bool) -> Result<String, String> {
    let (body, tag) = untag(tex);
    let storage = pulldown_latex::Storage::new();
    let events: Vec<_> = pulldown_latex::Parser::new(&body, &storage).collect();
    if let Some(Err(e)) = events.iter().find(|e| e.is_err()) {
        let first = e.to_string();
        let first = first.lines().next().unwrap_or("").trim_start_matches("parsing error: ");
        return Err(format!("the formula cannot be written as MathML for the HTML version: {first}"));
    }
    let config = pulldown_latex::RenderConfig {
        display_mode: if display { pulldown_latex::config::DisplayMode::Block } else { pulldown_latex::config::DisplayMode::Inline },
        xml: true,
        ..Default::default()
    };
    let mut out = String::new();
    pulldown_latex::push_mathml(&mut out, events.into_iter(), config).map_err(|e| format!("the MathML could not be written: {e}"))?;
    if let Some(tag) = tag
        && let Some(end) = out.rfind("</math>")
    {
        let mut t = String::from("<mspace width=\"1em\"></mspace><mtext>");
        for c in tag.chars() {
            match c {
                '&' => t.push_str("&amp;"),
                '<' => t.push_str("&lt;"),
                '>' => t.push_str("&gt;"),
                c => t.push(c),
            }
        }
        t.push_str("</mtext>");
        out.insert_str(end, &t);
    }
    Ok(out)
}

/// The formula without its `\tag`, `\notag` and `\nonumber`, and the tag as it is shown: `(3)` for
/// `\tag{3}`, `A` for `\tag*{A}`.
fn untag(tex: &str) -> (String, Option<String>) {
    let mut body = String::with_capacity(tex.len());
    let mut tag = None;
    let mut rest = tex;
    while let Some(i) = rest.find('\\') {
        body.push_str(&rest[..i]);
        let after = &rest[i + 1..];
        let name_len = after.bytes().take_while(|b| b.is_ascii_alphabetic()).count();
        let name = &after[..name_len];
        let mut tail = &after[name_len..];
        match name {
            "notag" | "nonumber" => rest = tail,
            "tag" => {
                let star = tail.starts_with('*');
                if star {
                    tail = &tail[1..];
                }
                let t = tail.trim_start();
                if let Some(inner) = t.strip_prefix('{') {
                    let mut depth = 1;
                    let end = inner.char_indices().find_map(|(j, c)| {
                        match c {
                            '{' => depth += 1,
                            '}' => depth -= 1,
                            _ => {}
                        }
                        (depth == 0).then_some(j)
                    });
                    if let Some(end) = end {
                        let text = &inner[..end];
                        tag = Some(if star { text.to_string() } else { format!("({text})") });
                        rest = &inner[end + 1..];
                        continue;
                    }
                }
                // A \tag without its argument: left for pulldown-latex to report.
                body.push('\\');
                body.push_str(name);
                rest = &after[name_len..];
            }
            _ => {
                // Any other command, or an escaped character, unchanged.
                let n = if name_len == 0 { after.chars().next().map_or(0, char::len_utf8) } else { name_len };
                body.push('\\');
                body.push_str(&after[..n]);
                rest = &after[n..];
            }
        }
    }
    body.push_str(rest);
    (body, tag)
}

// ── SVG ──

/// The KaTeX fonts, as RaTeX names them.
const FONTS: [(&str, &[u8]); 20] = [
    ("AMS-Regular", include_bytes!("../assets/katex/KaTeX_AMS-Regular.ttf")),
    ("Caligraphic-Bold", include_bytes!("../assets/katex/KaTeX_Caligraphic-Bold.ttf")),
    ("Caligraphic-Regular", include_bytes!("../assets/katex/KaTeX_Caligraphic-Regular.ttf")),
    ("Fraktur-Bold", include_bytes!("../assets/katex/KaTeX_Fraktur-Bold.ttf")),
    ("Fraktur-Regular", include_bytes!("../assets/katex/KaTeX_Fraktur-Regular.ttf")),
    ("Main-Bold", include_bytes!("../assets/katex/KaTeX_Main-Bold.ttf")),
    ("Main-BoldItalic", include_bytes!("../assets/katex/KaTeX_Main-BoldItalic.ttf")),
    ("Main-Italic", include_bytes!("../assets/katex/KaTeX_Main-Italic.ttf")),
    ("Main-Regular", include_bytes!("../assets/katex/KaTeX_Main-Regular.ttf")),
    ("Math-BoldItalic", include_bytes!("../assets/katex/KaTeX_Math-BoldItalic.ttf")),
    ("Math-Italic", include_bytes!("../assets/katex/KaTeX_Math-Italic.ttf")),
    ("SansSerif-Bold", include_bytes!("../assets/katex/KaTeX_SansSerif-Bold.ttf")),
    ("SansSerif-Italic", include_bytes!("../assets/katex/KaTeX_SansSerif-Italic.ttf")),
    ("SansSerif-Regular", include_bytes!("../assets/katex/KaTeX_SansSerif-Regular.ttf")),
    ("Script-Regular", include_bytes!("../assets/katex/KaTeX_Script-Regular.ttf")),
    ("Size1-Regular", include_bytes!("../assets/katex/KaTeX_Size1-Regular.ttf")),
    ("Size2-Regular", include_bytes!("../assets/katex/KaTeX_Size2-Regular.ttf")),
    ("Size3-Regular", include_bytes!("../assets/katex/KaTeX_Size3-Regular.ttf")),
    ("Size4-Regular", include_bytes!("../assets/katex/KaTeX_Size4-Regular.ttf")),
    ("Typewriter-Regular", include_bytes!("../assets/katex/KaTeX_Typewriter-Regular.ttf")),
];

/// Each font parsed once, with its units per em.
fn font(name: &str) -> Option<(FontRef<'static>, f64)> {
    static PARSED: OnceLock<Vec<Option<(FontRef<'static>, f64)>>> = OnceLock::new();
    let parsed = PARSED.get_or_init(|| {
        FONTS
            .iter()
            .map(|(_, bytes)| {
                let f = FontRef::new(bytes).ok()?;
                let upem = f.metrics(Size::unscaled(), LocationRef::default()).units_per_em as f64;
                Some((f, upem))
            })
            .collect()
    });
    let i = FONTS.iter().position(|(n, _)| *n == name)?;
    parsed[i].clone()
}

/// A number in px, to a hundredth, without trailing zeros; never "-0".
fn num(out: &mut String, v: f64) {
    let r = (v * 100.0).round() as i64;
    if r < 0 {
        out.push('-');
    }
    let a = r.unsigned_abs();
    let _ = write!(out, "{}", a / 100);
    match a % 100 {
        0 => {}
        f if f % 10 == 0 => {
            let _ = write!(out, ".{}", f / 10);
        }
        f => {
            let _ = write!(out, ".{f:02}");
        }
    }
}

/// Where ink reaches, in px: points and control points (which bound their curves).
#[derive(Clone, Copy)]
struct Ink {
    x0: f64,
    y0: f64,
    x1: f64,
    y1: f64,
}

impl Ink {
    fn add(&mut self, x: f64, y: f64) {
        self.x0 = self.x0.min(x);
        self.y0 = self.y0.min(y);
        self.x1 = self.x1.max(x);
        self.y1 = self.y1.max(y);
    }
}

/// Path data in px, appended to `d`; a glyph outline is placed at its origin and flipped.
struct Pen<'a> {
    d: &'a mut String,
    ink: &'a mut Ink,
    x: f64,
    y: f64,
    scale: f64,
}

impl Pen<'_> {
    fn point(&mut self, x: f32, y: f32) {
        let (px, py) = (self.x + x as f64 * self.scale, self.y - y as f64 * self.scale);
        self.ink.add(px, py);
        num(self.d, px);
        self.d.push(' ');
        num(self.d, py);
    }
}

impl OutlinePen for Pen<'_> {
    fn move_to(&mut self, x: f32, y: f32) {
        self.d.push('M');
        self.point(x, y);
    }
    fn line_to(&mut self, x: f32, y: f32) {
        self.d.push('L');
        self.point(x, y);
    }
    fn quad_to(&mut self, cx0: f32, cy0: f32, x: f32, y: f32) {
        self.d.push('Q');
        self.point(cx0, cy0);
        self.d.push(' ');
        self.point(x, y);
    }
    fn curve_to(&mut self, cx0: f32, cy0: f32, cx1: f32, cy1: f32, x: f32, y: f32) {
        self.d.push('C');
        self.point(cx0, cy0);
        self.d.push(' ');
        self.point(cx1, cy1);
        self.d.push(' ');
        self.point(x, y);
    }
    fn close(&mut self) {
        self.d.push('Z');
    }
}

/// The fill of an item: `currentColor` for the default ink, else its colour.
fn paint(c: &Color) -> String {
    if *c == Color::BLACK {
        return "currentColor".into();
    }
    let ch = |v: f32| (v.clamp(0.0, 1.0) * 255.0).round() as u8;
    let mut s = format!("#{:02x}{:02x}{:02x}", ch(c.r), ch(c.g), ch(c.b));
    if c.a < 1.0 {
        let _ = write!(s, "{:02x}", ch(c.a));
    }
    s
}

/// The display list as SVG: glyph outlines merged into one path per paint, then rules and paths in
/// list order. The SVG is the formula's box grown to its ink (an integral or a large delimiter
/// reaches past the box), answered with its width, height above the baseline and depth below it.
fn svg(list: &ratex_types::DisplayList, size: f64) -> Result<(String, f64, f64, f64), String> {
    let mut ink = Ink { x0: 0.0, y0: 0.0, x1: list.width * size, y1: (list.height + list.depth) * size };
    // Paths per paint, in the order the paints first appear.
    let mut glyphs: Vec<(String, String)> = Vec::new();
    let mut rest = String::new();
    for item in &list.items {
        match item {
            DisplayItem::GlyphPath { x, y, scale, font: name, char_code, color } => {
                let id = FontId::parse(name);
                let ch = id.map(|id| ratex_font::katex_ttf_glyph_char(id, *char_code)).or_else(|| char::from_u32(*char_code));
                let missing = || {
                    let c = char::from_u32(*char_code).unwrap_or('\u{fffd}');
                    format!("the math fonts have no glyph for “{c}” (U+{:04X})", *char_code)
                };
                let (f, upem) = font(name).ok_or_else(missing)?;
                let gid = ch.and_then(|c| f.charmap().map(c)).filter(|g| g.to_u32() != 0).ok_or_else(missing)?;
                let outline = f.outline_glyphs().get(gid).ok_or_else(missing)?;
                let fill = paint(color);
                let i = match glyphs.iter().position(|(p, _)| *p == fill) {
                    Some(i) => i,
                    None => {
                        glyphs.push((fill, String::new()));
                        glyphs.len() - 1
                    }
                };
                let mut pen = Pen { d: &mut glyphs[i].1, ink: &mut ink, x: x * size, y: y * size, scale: scale * size / upem };
                outline
                    .draw(DrawSettings::unhinted(Size::unscaled(), LocationRef::default()), &mut pen)
                    .map_err(|e| format!("the outline of “{}” could not be drawn: {e}", ch.unwrap_or('\u{fffd}')))?;
            }
            DisplayItem::Line { x, y, width, thickness, color, dashed } => {
                let t = (thickness * size).max(0.01);
                ink.add(x * size, y * size - t / 2.0);
                ink.add((x + width) * size, y * size + t / 2.0);
                if *dashed {
                    rest.push_str("<path d=\"M");
                    num(&mut rest, x * size);
                    rest.push(' ');
                    num(&mut rest, y * size);
                    rest.push('h');
                    num(&mut rest, width * size);
                    rest.push_str("\" fill=\"none\" stroke=\"");
                    rest.push_str(&paint(color));
                    rest.push_str("\" stroke-width=\"");
                    num(&mut rest, t);
                    rest.push_str("\" stroke-dasharray=\"");
                    num(&mut rest, t * 3.0);
                    rest.push_str("\"/>");
                } else {
                    rect(&mut rest, x * size, y * size - t / 2.0, width * size, t, color);
                }
            }
            DisplayItem::Rect { x, y, width, height, color } => {
                ink.add(x * size, y * size);
                ink.add((x + width) * size, (y + height) * size);
                rect(&mut rest, x * size, y * size, width * size, height * size, color)
            }
            DisplayItem::Path { x, y, commands, fill, color } => {
                rest.push_str("<path d=\"");
                path(&mut rest, &mut ink, x * size, y * size, size, commands);
                if *fill {
                    let _ = write!(rest, "\" fill=\"{}\"/>", paint(color));
                } else {
                    // RaTeX strokes only enclosures (\circle, \enclose-like overlays): a rule's weight.
                    let _ = write!(rest, "\" fill=\"none\" stroke=\"{}\" stroke-width=\"", paint(color));
                    num(&mut rest, 0.04 * size);
                    rest.push_str("\"/>");
                }
            }
        }
    }
    let mut out = String::with_capacity(rest.len() + glyphs.iter().map(|(_, d)| d.len() + 40).sum::<usize>() + 160);
    let down = |v: f64| (v * 100.0).floor() / 100.0;
    let up = |v: f64| (v * 100.0).ceil() / 100.0;
    let (x0, y0, x1, y1) = (down(ink.x0), down(ink.y0), up(ink.x1), up(ink.y1));
    let (w, h) = (x1 - x0, y1 - y0);
    out.push_str("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"");
    num(&mut out, w);
    out.push_str("\" height=\"");
    num(&mut out, h);
    out.push_str("\" viewBox=\"");
    for (i, v) in [x0, y0, w, h].into_iter().enumerate() {
        if i > 0 {
            out.push(' ');
        }
        num(&mut out, v);
    }
    out.push_str("\">");
    for (fill, d) in &glyphs {
        let _ = write!(out, "<path fill=\"{fill}\" d=\"{d}\"/>");
    }
    out.push_str(&rest);
    out.push_str("</svg>");
    let baseline = list.height * size;
    let r = |v: f64| (v * 100.0).round() / 100.0;
    Ok((out, r(w), r(baseline - y0), r(y1 - baseline)))
}

/// RaTeX's path commands (em, relative to the item's origin) as path data in px.
fn path(out: &mut String, ink: &mut Ink, ox: f64, oy: f64, size: f64, commands: &[PathCommand]) {
    let mut pt = |out: &mut String, x: f64, y: f64| {
        ink.add(ox + x * size, oy + y * size);
        num(out, ox + x * size);
        out.push(' ');
        num(out, oy + y * size);
    };
    for c in commands {
        match *c {
            PathCommand::MoveTo { x, y } => {
                out.push('M');
                pt(out, x, y);
            }
            PathCommand::LineTo { x, y } => {
                out.push('L');
                pt(out, x, y);
            }
            PathCommand::QuadTo { x1, y1, x, y } => {
                out.push('Q');
                pt(out, x1, y1);
                out.push(' ');
                pt(out, x, y);
            }
            PathCommand::CubicTo { x1, y1, x2, y2, x, y } => {
                out.push('C');
                pt(out, x1, y1);
                out.push(' ');
                pt(out, x2, y2);
                out.push(' ');
                pt(out, x, y);
            }
            PathCommand::Close => out.push('Z'),
        }
    }
}

fn rect(out: &mut String, x: f64, y: f64, w: f64, h: f64, color: &Color) {
    out.push_str("<rect x=\"");
    num(out, x);
    out.push_str("\" y=\"");
    num(out, y);
    out.push_str("\" width=\"");
    num(out, w);
    out.push_str("\" height=\"");
    num(out, h);
    out.push_str("\" fill=\"");
    out.push_str(&paint(color));
    out.push_str("\"/>");
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Fractions, sums with limits, matrices, aligned equations with a tag, roots, integrals.
    const SET: [&str; 7] = [
        r"\frac{a+b}{c}",
        r"\sum_{i=1}^{n} i^2 = \frac{n(n+1)(2n+1)}{6}",
        r"A = \begin{pmatrix} a & b \\ c & d \end{pmatrix}",
        r"\begin{aligned} f(x) &= x^2 + 2x + 1 \\ &= (x+1)^2 \end{aligned} \tag{3}",
        r"\sqrt{x^2+1}",
        r"\int_0^\infty e^{-x}\,dx = 1",
        r"\text{für alle } x \in \mathbb{R}",
    ];

    #[test]
    fn every_formula_of_the_set_is_drawn_as_outlines() {
        for tex in SET {
            let r = formula(tex, true, 16.0).unwrap_or_else(|e| panic!("{tex}: {e}"));
            assert!(r.svg.starts_with("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\""), "{tex}");
            assert!(r.svg.contains("<path fill=\"currentColor\" d=\"M"), "{tex}: {}", r.svg);
            assert!(!r.svg.contains("<text"), "{tex}");
            assert!(r.width > 10.0 && r.height > 5.0 && r.depth >= 0.0, "{tex}: {r:?}");
            assert!(r.mathml.starts_with("<math") && r.mathml.contains("display=\"block\""), "{tex}: {}", r.mathml);
        }
    }

    #[test]
    fn sizes_are_px_at_the_font_size() {
        let a = formula(r"\frac{1}{2}", false, 10.0).unwrap();
        let b = formula(r"\frac{1}{2}", false, 20.0).unwrap();
        assert!((b.width - 2.0 * a.width).abs() < 0.03 && (b.depth - 2.0 * a.depth).abs() < 0.03, "{a:?} {b:?}");
        // The SVG's size is width × (height + depth).
        let size = format!("width=\"{}\" height=\"{}\"", fmt(a.width), fmt(a.height + a.depth));
        assert!(a.svg.contains(&size), "{size} {}", a.svg);
        // Ink past the box grows the SVG: the integral sign reaches below the baseline further
        // than its box says.
        let i = formula(r"\int_0^1 x\,dx", true, 20.0).unwrap();
        assert!(i.svg.contains("viewBox=\"0 -") || i.svg.contains("viewBox=\"-"), "{}", i.svg);
        // Inline math is text style: smaller than display.
        let d = formula(r"\sum_{i=1}^n i", true, 10.0).unwrap();
        let t = formula(r"\sum_{i=1}^n i", false, 10.0).unwrap();
        assert!(t.height < d.height, "{t:?} {d:?}");
        assert!(t.mathml.contains("display=\"inline\"") || !t.mathml.contains("display=\"block\""));
    }

    fn fmt(v: f64) -> String {
        let mut s = String::new();
        num(&mut s, v);
        s
    }

    #[test]
    fn fraction_bars_are_rects_and_colours_are_kept() {
        let r = formula(r"\frac{a}{b}", true, 16.0).unwrap();
        assert!(r.svg.contains("<rect x=\"") && r.svg.contains("fill=\"currentColor\"/>"), "{}", r.svg);
        let c = formula(r"x + \color{red}{y}", true, 16.0).unwrap();
        assert!(c.svg.contains("<path fill=\"#ff0000\" d=\"M"), "{}", c.svg);
    }

    #[test]
    fn errors_name_the_problem_and_where() {
        let e = formula(r"\frac{a}{", true, 16.0).unwrap_err();
        assert!(e.contains("end of the formula"), "{e}");
        let e = formula(r"x + \foo y", true, 16.0).unwrap_err();
        assert!(e.contains(r"\foo") && e.contains("character 5"), "{e}");
        let e = formula(r"\left( x", true, 16.0).unwrap_err();
        assert!(!e.is_empty());
        let e = formula("x + \u{4e2d}", true, 16.0).unwrap_err();
        assert!(e.contains("U+4E2D"), "{e}");
    }

    #[test]
    fn tags_follow_the_mathml() {
        let r = formula(r"E = mc^2 \tag{3}", true, 16.0).unwrap();
        assert!(r.mathml.contains("<mtext>(3)</mtext></math>"), "{}", r.mathml);
        assert_eq!(untag(r"a \tag*{A} \notag"), ("a  ".to_string(), Some("A".to_string())));
        assert_eq!(untag(r"a \\ b \{ c"), (r"a \\ b \{ c".to_string(), None));
    }

    #[test]
    fn the_same_formula_is_the_same_bytes() {
        let tex = SET.join(r" \quad ").replace(r"\tag{3}", "");
        let a = formula(&tex, true, 13.3333).unwrap();
        let b = formula(&tex, true, 13.3333).unwrap();
        assert_eq!(a, b);
        assert_eq!(fmt(-0.001), "0");
        assert_eq!(fmt(1.5), "1.5");
        assert_eq!(fmt(-2.04), "-2.04");
    }

    #[test]
    fn a_batch_answers_every_formula_in_order() {
        let mut blobs = Vec::new();
        let mut formulas = Vec::new();
        for (i, tex) in [r"\frac{1}{2}", r"\oops", "x"].iter().enumerate() {
            formulas.push(serde_json::json!({ "tex_blob": [blobs.len(), tex.len()], "display": i == 0 }));
            blobs.extend_from_slice(tex.as_bytes());
        }
        let header = serde_json::to_vec(&serde_json::json!({ "size": 16, "formulas": formulas })).unwrap();
        let mut req = (header.len() as u64).to_le_bytes().to_vec();
        req.extend_from_slice(&header);
        req.extend_from_slice(&blobs);
        let out = render(&Frame::parse(&req).unwrap()).unwrap();
        let answer = Frame::parse(&out).unwrap();
        let v: serde_json::Value = serde_json::from_slice(answer.header).unwrap();
        let f = v["formulas"].as_array().unwrap();
        assert_eq!(f.len(), 3);
        assert!(f[1]["error"].as_str().unwrap().contains(r"\oops"));
        let blob = |x: &serde_json::Value| answer.text([x[0].as_u64().unwrap(), x[1].as_u64().unwrap()]).unwrap();
        assert!(blob(&f[0]["svg_blob"]).starts_with("<svg"));
        assert!(blob(&f[2]["mathml_blob"]).contains("<mi>x</mi>"));
    }

    #[test]
    #[ignore = "timing: cargo test --release math::tests::speed -- --ignored --nocapture"]
    fn speed() {
        let t = std::time::Instant::now();
        let n = 200;
        for i in 0..n {
            formula(SET[i % SET.len()], true, 16.0).unwrap();
        }
        eprintln!("{:.1} µs per formula", t.elapsed().as_secs_f64() * 1e6 / n as f64);
    }
}
