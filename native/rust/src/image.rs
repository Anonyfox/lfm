//! Images (rewrite/design.md, 6.2): a header-only probe, and an encoder that decodes each source once,
//! applies EXIF orientation, converts its colour profile to sRGB, drops every piece of metadata, and
//! writes each requested variant as a file. Pixels never cross into OCaml; only paths, sizes from the
//! probe, and errors do.
//!
//! Answers come back in request order. Every task is isolated: a panic in one image becomes that
//! image's error, never a hang or a lost answer.
//!
//! Encoding runs on one worker per core over a single queue. Encodes of a decoded source go before
//! the next decode, so at most about one decoded source per worker is alive at a time, and a single
//! large image still spreads its widths over every core. A memory budget bounds the decoded pixels
//! alive at once, however many cores there are.
use crate::util::{answer, cores, lock, panic_message, par_map, Frame};
use fast_image_resize::images::{Image, ImageRef};
use fast_image_resize::{FilterType, PixelType, ResizeAlg, ResizeOptions, Resizer};
use image::{DynamicImage, ImageDecoder, ImageReader};
use serde::{Deserialize, Serialize};
use std::borrow::Cow;
use std::collections::{HashMap, VecDeque};
use std::io::{BufRead, BufReader, Read};
use std::path::Path;
use std::sync::{Arc, Condvar, Mutex};

/// Sources larger than this are refused before decoding: 100 megapixels is a 400 MB RGBA buffer.
const MAX_PIXELS: u64 = 100_000_000;

type Fonts = Arc<resvg::usvg::fontdb::Database>;

// ── Probe ──

#[derive(Deserialize)]
pub struct ProbeRequest { files: Vec<String> }

#[derive(Serialize, Clone, Copy, PartialEq)]
#[serde(rename_all = "lowercase")]
enum Format { Jpeg, Png, Webp, Gif, Svg }

#[derive(Serialize, Default)]
pub struct Probed {
    #[serde(skip_serializing_if = "Option::is_none")]
    format: Option<Format>,
    /// After EXIF orientation, so these are the dimensions a browser shows.
    width: u32,
    height: u32,
    animated: bool,
    /// A CMYK JPEG: its colours are converted approximately.
    cmyk: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<String>,
}

#[derive(Serialize)]
pub struct ProbeResponse { images: Vec<Probed> }

/// Whether the bytes begin like an SVG: `<svg` itself, or an XML prologue (declaration, comment,
/// doctype) that an `<svg` element follows somewhere. The prologue may be long (old editors write
/// entity blocks), so the whole of what is given is searched.
fn is_svg(bytes: &[u8]) -> bool {
    let start = bytes.iter().position(|b| !b" \t\r\n".contains(b)).unwrap_or(bytes.len());
    let t = &bytes[start..];
    let t = t.strip_prefix(b"\xEF\xBB\xBF").unwrap_or(t);
    let prologue = t.starts_with(b"<?xml") || t.starts_with(b"<!--") || t.starts_with(b"<!DOCTYPE svg");
    t.starts_with(b"<svg") || (prologue && t.windows(4).any(|w| w == b"<svg"))
}

/// The probe sees only the buffered head; with an XML prologue the rest of the file decides.
fn may_be_svg(head: &[u8]) -> bool {
    let start = head.iter().position(|b| !b" \t\r\n".contains(b)).unwrap_or(head.len());
    let t = &head[start..];
    let t = t.strip_prefix(b"\xEF\xBB\xBF").unwrap_or(t);
    t.starts_with(b"<svg") || t.starts_with(b"<?xml") || t.starts_with(b"<!--") || t.starts_with(b"<!DOCTYPE svg")
}

/// Where an SVG's `<image href>` files may be read: relative to `base`, never outside `root`.
#[derive(Deserialize, Clone)]
pub struct ImageFiles { base: String, root: String }

/// An SVG's `<image href="file">`: read relative to its own folder and only inside the site, or (with
/// no `files`) not at all. `data:` URLs always work. A refused or unreadable href is an error, never
/// an image silently left out, and nothing depends on the process's working folder.
fn svg_tree(bytes: &[u8], fonts: Option<&Fonts>, files: Option<&ImageFiles>) -> Result<resvg::usvg::Tree, String> {
    use resvg::usvg::{ImageHrefResolver, ImageKind};
    let mut opt = resvg::usvg::Options::default();
    if let Some(db) = fonts { opt.fontdb = db.clone(); }
    let problems: Arc<Mutex<Vec<String>>> = Arc::default();
    let files = files.cloned();
    let seen = problems.clone();
    opt.image_href_resolver = ImageHrefResolver {
        resolve_data: ImageHrefResolver::default_data_resolver(),
        resolve_string: Box::new(move |href: &str, _opts| {
            let f = files.as_ref()?;
            let refuse = |why: String| { lock(&seen).push(why); None };
            let rel = std::path::Path::new(href);
            if href.contains(':') || rel.is_absolute() || rel.components().any(|c| matches!(c, std::path::Component::ParentDir)) {
                return refuse(format!("the SVG's image {href:?} is not a file beside it; use a path inside its folder or a data: URL"));
            }
            let path = std::path::Path::new(&f.base).join(rel);
            let inside = match (path.canonicalize(), std::path::Path::new(&f.root).canonicalize()) {
                (Ok(p), Ok(r)) => p.starts_with(r),
                _ => false,
            };
            if !inside { return refuse(format!("the SVG's image {href:?} cannot be read inside the site")); }
            let data = match std::fs::read(&path) { Ok(d) => Arc::new(d), Err(e) => return refuse(format!("the SVG's image {href:?}: {e}")) };
            match image::guess_format(&data) {
                Ok(image::ImageFormat::Jpeg) => Some(ImageKind::JPEG(data)),
                Ok(image::ImageFormat::Png) => Some(ImageKind::PNG(data)),
                Ok(image::ImageFormat::Gif) => Some(ImageKind::GIF(data)),
                Ok(image::ImageFormat::WebP) => Some(ImageKind::WEBP(data)),
                _ => refuse(format!("the SVG's image {href:?} is not a JPEG, PNG, GIF or WebP")),
            }
        }),
    };
    let tree = resvg::usvg::Tree::from_data(bytes, &opt).map_err(|e| e.to_string())?;
    let problems = lock(&problems);
    if problems.is_empty() { Ok(tree) } else { Err(problems.join("; ")) }
}

/// The raster formats lfm decodes; SVG is told apart before.
#[derive(Clone, Copy)]
enum Raster { Jpeg, Png, Webp, Gif }

impl From<Raster> for Format {
    fn from(r: Raster) -> Format {
        match r { Raster::Jpeg => Format::Jpeg, Raster::Png => Format::Png, Raster::Webp => Format::Webp, Raster::Gif => Format::Gif }
    }
}

fn raster_of(f: image::ImageFormat) -> Option<Raster> {
    match f {
        image::ImageFormat::Jpeg => Some(Raster::Jpeg),
        image::ImageFormat::Png => Some(Raster::Png),
        image::ImageFormat::WebP => Some(Raster::Webp),
        image::ImageFormat::Gif => Some(Raster::Gif),
        _ => None,
    }
}

/// A JPEG's size, whether its EXIF orientation turns it a quarter, and whether it is CMYK (four
/// components), from the markers before the image data: no scan is read.
fn jpeg_header(mut r: impl Read) -> Result<(u32, u32, bool, bool), String> {
    fn byte(r: &mut impl Read) -> Result<u8, String> { let mut b = [0u8; 1]; r.read_exact(&mut b).map(|_| b[0]).map_err(|e| e.to_string()) }
    if byte(&mut r)? != 0xFF || byte(&mut r)? != 0xD8 { return Err("not a JPEG".into()) }
    let mut quarter = false;
    loop {
        // A marker: 0xFF (fill bytes allowed), then its code.
        let mut code = byte(&mut r)?;
        if code != 0xFF { return Err("a JPEG marker is malformed".into()) }
        while code == 0xFF { code = byte(&mut r)?; }
        if code == 0xD9 || code == 0xDA { return Err("a JPEG has no frame header".into()) }
        if (0xD0..=0xD7).contains(&code) || code == 0x01 { continue; }
        let len = ((byte(&mut r)? as usize) << 8 | byte(&mut r)? as usize).checked_sub(2).ok_or("a JPEG segment is malformed")?;
        // SOF0–SOF15 without DHT (C4), JPG (C8) and DAC (CC), and EXIF in APP1, are read; every other
        // segment (colour profiles, thumbnails, tables) is skipped unread.
        let frame = (0xC0..=0xCF).contains(&code) && code != 0xC4 && code != 0xC8 && code != 0xCC;
        if !frame && code != 0xE1 {
            let skipped = std::io::copy(&mut Read::by_ref(&mut r).take(len as u64), &mut std::io::sink()).map_err(|e| e.to_string())?;
            if skipped < len as u64 { return Err("a JPEG segment is cut short".into()) }
            continue;
        }
        let mut seg = vec![0u8; len];
        r.read_exact(&mut seg).map_err(|e| e.to_string())?;
        if frame {
            if seg.len() < 6 { return Err("a JPEG frame header is short".into()) }
            let h = u32::from(seg[1]) << 8 | u32::from(seg[2]);
            let w = u32::from(seg[3]) << 8 | u32::from(seg[4]);
            return Ok((w, h, quarter, seg[5] == 4));
        }
        if seg.starts_with(b"Exif\0\0") { quarter = exif_quarter(&seg[6..]).unwrap_or(false); }
    }
}

/// Whether a TIFF block's IFD0 orientation (tag 0x0112) is one of the four that turn a quarter.
fn exif_quarter(t: &[u8]) -> Option<bool> {
    let le = match t.get(..2)? { b"II" => true, b"MM" => false, _ => return None };
    let u16_at = |i: usize| -> Option<u16> { let b: [u8; 2] = t.get(i..i + 2)?.try_into().ok()?; Some(if le { u16::from_le_bytes(b) } else { u16::from_be_bytes(b) }) };
    let u32_at = |i: usize| -> Option<u32> { let b: [u8; 4] = t.get(i..i + 4)?.try_into().ok()?; Some(if le { u32::from_le_bytes(b) } else { u32::from_be_bytes(b) }) };
    let ifd = u32_at(4)? as usize;
    let n = u16_at(ifd)? as usize;
    (0..n).find_map(|k| {
        let e = ifd.checked_add(2 + 12 * k)?;
        (u16_at(e)? == 0x0112).then(|| u16_at(e + 8).map(|o| (5..=8).contains(&o))).flatten()
    })
}

fn failed(e: impl ToString) -> Probed { Probed { error: Some(e.to_string()), ..Default::default() } }

fn probe_one(path: &str) -> Probed {
    // One open per file: the head is read through the buffer without consuming it, so the format's
    // own decoder reads the same reader from the start, as far as its header and no further.
    let mut reader = match std::fs::File::open(path) {
        Ok(f) => BufReader::new(f),
        Err(e) => return failed(e),
    };
    let head = match reader.fill_buf() {
        Ok(h) => h.to_vec(),
        Err(e) => return failed(e),
    };
    if may_be_svg(&head) {
        let mut bytes = Vec::new();
        if let Err(e) = reader.read_to_end(&mut bytes) { return failed(e) }
        if !is_svg(&bytes) { return failed("not an image lfm can read (JPEG, PNG, WebP, GIF or SVG)") }
        // The size needs no image file: the probe reads none.
        return match svg_tree(&bytes, None, None) {
            Ok(t) => Probed { format: Some(Format::Svg), width: t.size().width().round() as u32, height: t.size().height().round() as u32, ..Default::default() },
            Err(e) => failed(e),
        };
    }
    let Ok(fmt) = image::guess_format(&head) else { return failed("not an image lfm can read (JPEG, PNG, WebP, GIF or SVG)") };
    let Some(raster) = raster_of(fmt) else { return failed(format!("{fmt:?} is not a format lfm reads; use JPEG, PNG, WebP, GIF or SVG")) };
    let format = Format::from(raster);
    use image::metadata::Orientation::*;
    // Dimensions as displayed: a quarter turn swaps them.
    fn shown(mut d: impl ImageDecoder, format: Format, animated: bool) -> Probed {
        let (w, h) = d.dimensions();
        let swap = matches!(d.orientation().unwrap_or(NoTransforms), Rotate90 | Rotate270 | Rotate90FlipH | Rotate270FlipH);
        let (width, height) = if swap { (h, w) } else { (w, h) };
        Probed { format: Some(format), width, height, animated, ..Default::default() }
    }
    let r = match raster {
        // image's JPEG decoder reads the whole file before its header: the markers are read here.
        Raster::Jpeg => return jpeg_header(reader).map_or_else(failed, |(w, h, quarter, cmyk)| {
            let (width, height) = if quarter { (h, w) } else { (w, h) };
            Probed { format: Some(format), width, height, cmyk, ..Default::default() }
        }),
        Raster::Png => image::codecs::png::PngDecoder::new(reader).and_then(|d| { let a = d.is_apng()?; Ok(shown(d, format, a)) }),
        Raster::Webp => image::codecs::webp::WebPDecoder::new(reader).map(|d| { let a = d.has_animation(); shown(d, format, a) }),
        Raster::Gif => {
            // Frames are counted from their headers; no pixel is decompressed.
            let mut opts = gif::DecodeOptions::new();
            opts.skip_frame_decoding(true);
            return match opts.read_info(reader) {
                Ok(mut d) => {
                    let (width, height) = (d.width() as u32, d.height() as u32);
                    let frames = (0..2).take_while(|_| matches!(d.next_frame_info(), Ok(Some(_)))).count();
                    Probed { format: Some(format), width, height, animated: frames > 1, ..Default::default() }
                }
                Err(e) => failed(e),
            };
        }
    };
    r.unwrap_or_else(failed)
}

pub fn probe(frame: &Frame) -> Result<Vec<u8>, String> {
    let req: ProbeRequest = serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    let images = par_map(&req.files, |f| probe_one(f), |_, m| failed(format!("the probe failed: {m}")));
    answer(&ProbeResponse { images })
}

// ── Encode ──

#[derive(Deserialize, Clone, Copy, PartialEq)]
#[serde(rename_all = "lowercase")]
enum Kind { Webp, Jpeg, Png, Ico }

#[derive(Deserialize, Clone, Copy, PartialEq, Default)]
#[serde(rename_all = "lowercase")]
enum Fit {
    /// To the width, never wider than a raster source; the height follows.
    #[default]
    Scale,
    /// Cropped from the centre to fill the box.
    Cover,
    /// Fitted into `inset` of the box, centred on the background.
    Pad,
}

#[derive(Deserialize)]
pub struct Out {
    path: String,
    kind: Kind,
    width: u32,
    /// 0 keeps the aspect ratio.
    #[serde(default)]
    height: u32,
    #[serde(default)]
    fit: Fit,
    #[serde(default = "quality")]
    quality: f32,
    #[serde(default = "one")]
    inset: f32,
    /// RGBA behind transparent pixels (JPEG, pad); none keeps transparency where the format can.
    #[serde(default)]
    background: Option<[u8; 4]>,
}
fn quality() -> f32 { 78.0 }
fn one() -> f32 { 1.0 }

#[derive(Deserialize)]
pub struct Job {
    src: String,
    outs: Vec<Out>,
    /// Font files for SVG text (share cards).
    #[serde(default)]
    fonts: Vec<String>,
    /// For an SVG source: where its image files may be read.
    #[serde(default)]
    images: Option<ImageFiles>,
}

#[derive(Deserialize)]
pub struct EncodeRequest { jobs: Vec<Job> }

#[derive(Serialize, Default)]
pub struct Written {
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<String>,
    /// The error is the disk's (the variant was made but could not be written), not the image's.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    write: bool,
}

#[derive(Serialize, Default)]
pub struct JobResult {
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<String>,
    outs: Vec<Written>,
}

#[derive(Serialize)]
pub struct EncodeResponse { jobs: Vec<JobResult> }

/// A decoded source: straight (not premultiplied) RGBA8 in sRGB, oriented, or a parsed SVG. A raster
/// holds its share of the memory budget until it is dropped.
enum Source {
    Raster { w: u32, h: u32, rgba: Vec<u8>, alpha: bool, _permit: Permit },
    Svg(Box<resvg::usvg::Tree>),
}

/// Bytes of decoded pixels alive at once, across workers. A 100-megapixel photo takes about 0.8 GB
/// while it decodes (file, decoder output, RGBA, an oriented copy): ten such decodes at once would
/// run a machine out of memory, which no catch_unwind survives.
const BUDGET: u64 = 2 << 30;

struct Budget { left: Mutex<u64>, freed: Condvar }

/// A share of the budget, given back when dropped.
struct Permit { budget: Arc<Budget>, n: u64 }

impl Budget {
    /// Waits until `n` bytes are free; more than the whole budget waits for all of it. Waiting
    /// cannot deadlock: the encodes that free memory are queued before any decode, and the worker
    /// that queued them runs them.
    fn take(self: &Arc<Self>, n: u64) -> Permit {
        let n = n.min(BUDGET);
        let mut left = lock(&self.left);
        while *left < n { left = self.freed.wait(left).unwrap_or_else(|e| e.into_inner()); }
        *left -= n;
        Permit { budget: self.clone(), n }
    }
}

impl Drop for Permit {
    fn drop(&mut self) {
        *lock(&self.budget.left) += self.n;
        self.budget.freed.notify_all();
    }
}

/// Convert to sRGB in place, in slices, so no second full-size buffer exists. A profile that maps
/// colours to themselves (an sRGB profile under another name) is detected and skipped.
/// A profile that cannot be read or applied leaves the colours as they are, read as sRGB, as browsers
/// do. A CMYK source is converted to RGB by the decoder already, approximately; the probe reports it
/// (`cmyk`), so the author hears of it on every compile, not only on the one that encodes.
fn to_srgb(rgba: &mut [u8], icc: &[u8]) {
    let Ok(profile) = moxcms::ColorProfile::new_from_slice(icc) else { return };
    if profile.color_space != moxcms::DataColorSpace::Rgb { return; }
    let srgb = moxcms::ColorProfile::new_srgb();
    let Ok(t) = profile.create_transform_8bit(moxcms::Layout::Rgba, &srgb, moxcms::Layout::Rgba, moxcms::TransformOptions::default()) else { return };
    let samples: Vec<u8> = [0u8, 64, 128, 192, 255].iter().flat_map(|&a| [a, 255 - a, a / 2, 255]).chain([200, 100, 50, 255, 30, 160, 220, 255]).collect();
    let mut mapped = vec![0u8; samples.len()];
    if t.transform(&samples, &mut mapped).is_ok() && samples.iter().zip(&mapped).all(|(a, b)| a.abs_diff(*b) <= 1) { return; }
    let mut scratch = vec![0u8; 64 * 1024];
    for chunk in rgba.chunks_mut(64 * 1024) {
        let s = &mut scratch[..chunk.len()];
        s.copy_from_slice(chunk);
        let _ = t.transform(s, chunk);
    }
}

/// One font database per distinct font list in a request: share cards of a site share their fonts.
/// A font that cannot be read, or holds no face, is the job's error: its text would vanish.
struct FontCache(Mutex<HashMap<Vec<String>, Result<Fonts, String>>>);

impl FontCache {
    fn get(&self, files: &[String]) -> Result<Option<Fonts>, String> {
        if files.is_empty() { return Ok(None); }
        if let Some(r) = lock(&self.0).get(files) { return r.clone().map(Some); }
        // Read without the lock: other workers go on meanwhile. Two may load the same list once
        // each; the first stored is kept.
        let loaded = (|| {
            let mut db = resvg::usvg::fontdb::Database::new();
            for f in files {
                let before = db.len();
                let b = std::fs::read(f).map_err(|e| format!("the font {f} cannot be read: {e}"))?;
                db.load_font_data(b);
                if db.len() == before { return Err(format!("{f} holds no font lfm can use")); }
            }
            Ok(Arc::new(db))
        })();
        lock(&self.0).entry(files.to_vec()).or_insert(loaded).clone().map(Some)
    }
}

fn decode(bytes: &[u8], fonts: Option<Fonts>, images: Option<&ImageFiles>, budget: &Arc<Budget>) -> Result<Source, String> {
    if is_svg(bytes) { return svg_tree(bytes, fonts.as_ref(), images).map(|t| Source::Svg(Box::new(t))); }
    let reader = || ImageReader::new(std::io::Cursor::new(bytes)).with_guessed_format().map_err(|e| e.to_string());
    // The size from the header alone first: a source over the limit gets lfm's message, not the
    // decoder's allocation error.
    let (w, h) = reader()?.into_dimensions().map_err(|e| e.to_string())?;
    if w as u64 * h as u64 > MAX_PIXELS { return Err(format!("{w}×{h} is over lfm's limit of 100 megapixels")); }
    // The decoder's own allocation limit is lfm's pixel limit at the widest pixels (16-bit RGBA): a
    // source under 100 megapixels is never refused by it, and a lying header is.
    let mut r = reader()?;
    let mut limits = image::Limits::default();
    limits.max_alloc = Some(MAX_PIXELS * 8);
    r.limits(limits);
    let mut d = r.into_decoder().map_err(|e| e.to_string())?;
    // What is alive at once at the peak: the file's bytes, the decoded pixels and an oriented copy of
    // them (16-bit sources are twice as wide), and the RGBA8 they become.
    let permit = budget.take(bytes.len() as u64 + d.total_bytes() * 2 + w as u64 * h as u64 * 4);
    let orientation = d.orientation().unwrap_or(image::metadata::Orientation::NoTransforms);
    let icc = d.icc_profile().ok().flatten();
    let may_have_alpha = d.color_type().has_alpha();
    let mut img = DynamicImage::from_decoder(d).map_err(|e| e.to_string())?;
    img.apply_orientation(orientation);
    let (w, h) = (img.width(), img.height());
    let mut rgba = img.into_rgba8().into_raw();
    if let Some(icc) = icc { to_srgb(&mut rgba, &icc); }
    // An RGBA file whose pixels are all opaque encodes without an alpha channel.
    let alpha = may_have_alpha && rgba.chunks_exact(4).any(|p| p[3] != 255);
    Ok(Source::Raster { w, h, rgba, alpha, _permit: permit })
}

/// At the source's own size the decoded pixels serve as they are: the largest width of a fluid
/// image is usually the source's, and copying it would cost a whole frame.
fn resize(rgba: &[u8], sw: u32, sh: u32, dw: u32, dh: u32, cover: bool) -> Result<Cow<'_, [u8]>, String> {
    if sw == dw && sh == dh { return Ok(Cow::Borrowed(rgba)); }
    // The source is borrowed, never copied: one decoded image serves every width.
    let src = ImageRef::new(sw, sh, rgba, PixelType::U8x4).map_err(|e| e.to_string())?;
    let mut dst = Image::new(dw, dh, PixelType::U8x4);
    let mut opts = ResizeOptions::new().resize_alg(ResizeAlg::Convolution(FilterType::Lanczos3));
    if cover { opts = opts.fit_into_destination(None); }
    Resizer::new().resize(&src, &mut dst, &opts).map_err(|e| e.to_string())?;
    Ok(Cow::Owned(dst.into_vec()))
}

fn svg_pixels(tree: &resvg::usvg::Tree, w: u32, h: u32, cover: bool) -> Result<Vec<u8>, String> {
    let mut pm = resvg::tiny_skia::Pixmap::new(w, h).ok_or("empty size")?;
    let s = tree.size();
    let (sx, sy) = (w as f32 / s.width(), h as f32 / s.height());
    let k = if cover { sx.max(sy) } else { sx.min(sy) };
    let (dx, dy) = ((w as f32 - s.width() * k) / 2.0, (h as f32 - s.height() * k) / 2.0);
    resvg::render(tree, resvg::tiny_skia::Transform::from_row(k, 0.0, 0.0, k, dx, dy), &mut pm.as_mut());
    // tiny-skia holds premultiplied pixels; encoders want straight alpha.
    let mut px = pm.take();
    for p in px.chunks_exact_mut(4) {
        let a = p[3] as u32;
        if a != 0 && a != 255 {
            for c in &mut p[..3] { *c = ((*c as u32 * 255 + a / 2) / a).min(255) as u8; }
        }
    }
    Ok(px)
}

/// Blend straight RGBA over an opaque colour.
fn flatten(rgba: &mut [u8], bg: [u8; 4]) {
    for p in rgba.chunks_exact_mut(4) {
        let a = p[3] as u32;
        for i in 0..3 { p[i] = ((p[i] as u32 * a + bg[i] as u32 * (255 - a) + 127) / 255) as u8; }
        p[3] = 255;
    }
}

/// Place `inner` (iw×ih) centred on a w×h canvas filled with `bg`.
fn place(inner: &[u8], iw: u32, ih: u32, w: u32, h: u32, bg: [u8; 4]) -> Vec<u8> {
    let mut c = bg.repeat((w * h) as usize);
    let (ox, oy) = ((w - iw) / 2, (h - ih) / 2);
    for y in 0..ih {
        for x in 0..iw {
            let s = ((y * iw + x) * 4) as usize;
            let d = (((y + oy) * w + x + ox) * 4) as usize;
            if bg[3] == 0 { c[d..d + 4].copy_from_slice(&inner[s..s + 4]); continue; }
            let a = inner[s + 3] as u32;
            for i in 0..3 { c[d + i] = ((inner[s + i] as u32 * a + c[d + i] as u32 * (255 - a) + 127) / 255) as u8; }
            c[d + 3] = 255;
        }
    }
    c
}

fn round_dim(x: f64) -> u32 { (x.round() as u32).max(1) }

/// An output's pixels: width, height, straight RGBA, and whether any pixel is transparent.
type Pixels<'s> = (u32, u32, Cow<'s, [u8]>, bool);

fn pixels<'s>(src: &'s Source, out: &Out) -> Result<Pixels<'s>, String> {
    let (sw, sh, alpha) = match src {
        Source::Raster { w, h, alpha, .. } => (*w, *h, *alpha),
        Source::Svg(t) => (t.size().width().ceil() as u32, t.size().height().ceil() as u32, true),
    };
    let ratio = sh as f64 / sw.max(1) as f64;
    let boxed = (out.width.max(1), if out.height > 0 { out.height } else { out.width.max(1) });
    let (w, h) = match (src, out.fit) {
        (_, Fit::Cover | Fit::Pad) => boxed,
        // A vector source has no pixel limit: it may scale wider than its nominal size.
        (Source::Svg(_), Fit::Scale) => (out.width.max(1), if out.height > 0 { out.height } else { round_dim(out.width as f64 * ratio) }),
        (Source::Raster { .. }, Fit::Scale) => {
            let w = out.width.clamp(1, sw.max(1));
            (w, if out.height > 0 && out.width <= sw { out.height } else { round_dim(w as f64 * ratio) })
        }
    };
    let render = |dw, dh, cover| match src {
        Source::Raster { rgba, .. } => resize(rgba, sw, sh, dw, dh, cover),
        Source::Svg(t) => svg_pixels(t, dw, dh, cover).map(Cow::Owned),
    };
    if out.fit == Fit::Pad {
        let inset = out.inset.clamp(0.1, 1.0) as f64;
        let k = (w as f64 * inset / sw as f64).min(h as f64 * inset / sh as f64);
        let (iw, ih) = (round_dim(sw as f64 * k).min(w), round_dim(sh as f64 * k).min(h));
        let bg = out.background.unwrap_or([0, 0, 0, 0]);
        return Ok((w, h, Cow::Owned(place(&render(iw, ih, false)?, iw, ih, w, h, bg)), alpha && bg[3] < 255));
    }
    Ok((w, h, render(w, h, out.fit == Fit::Cover)?, alpha))
}

fn rgb_of(rgba: &[u8]) -> Vec<u8> {
    let mut v = Vec::with_capacity(rgba.len() / 4 * 3);
    for p in rgba.chunks_exact(4) { v.extend_from_slice(&p[..3]); }
    v
}

fn png(w: u32, h: u32, rgba: &[u8], alpha: bool) -> Result<Vec<u8>, String> {
    let mut raw = Vec::new();
    let enc = image::codecs::png::PngEncoder::new(&mut raw);
    let r = if alpha { image::ImageEncoder::write_image(enc, rgba, w, h, image::ExtendedColorType::Rgba8) }
            else { image::ImageEncoder::write_image(enc, &rgb_of(rgba), w, h, image::ExtendedColorType::Rgb8) };
    r.map_err(|e| e.to_string())?;
    // PNG is written only for app icons, at most 512 px. Preset 1's two filter trials with deflate
    // level 7: within 8 % of preset 2's size at a quarter of its time (a 512 px icon: 6 ms against
    // 24 ms), which keeps a cold one-page compile in its 20 ms budget (C1).
    let mut opts = oxipng::Options::from_preset(1);
    opts.deflater = oxipng::Deflater::Libdeflater { compression: 7 };
    opts.strip = oxipng::StripChunks::All;
    Ok(oxipng::optimize_from_memory(&raw, &opts).unwrap_or(raw))
}

fn encode_out(src: &Source, out: &Out) -> Result<Vec<u8>, String> {
    let (w, h, mut px, alpha) = pixels(src, out)?;
    let bytes = match out.kind {
        Kind::Webp => {
            let mut cfg = webp::WebPConfig::new().map_err(|_| "libwebp config")?;
            cfg.quality = out.quality;
            cfg.method = 4;
            let mem = if alpha { webp::Encoder::from_rgba(&px, w, h).encode_advanced(&cfg) }
                      else { webp::Encoder::from_rgb(&rgb_of(&px), w, h).encode_advanced(&cfg) };
            mem.map_err(|e| format!("WebP: {e:?}"))?.to_vec()
        }
        Kind::Jpeg => {
            if alpha { flatten(px.to_mut(), out.background.unwrap_or([255, 255, 255, 255])); }
            // mozjpeg reads RGBA directly and ignores the fourth byte.
            let mut c = mozjpeg::Compress::new(mozjpeg::ColorSpace::JCS_EXT_RGBA);
            c.set_size(w as usize, h as usize);
            c.set_quality(out.quality);
            c.set_progressive_mode();
            c.set_optimize_scans(true);
            let mut s = c.start_compress(Vec::new()).map_err(|e| e.to_string())?;
            s.write_scanlines(&px).map_err(|e| e.to_string())?;
            s.finish().map_err(|e| e.to_string())?
        }
        Kind::Png => {
            let opaque_bg = out.background.filter(|b| b[3] == 255);
            if let Some(bg) = opaque_bg { flatten(px.to_mut(), bg); }
            png(w, h, &px, alpha && opaque_bg.is_none())?
        }
        Kind::Ico => {
            // One PNG inside an ICO container, which every browser and crawler reads.
            let p = png(w, h, &px, alpha)?;
            let mut v = Vec::with_capacity(22 + p.len());
            v.extend_from_slice(&[0, 0, 1, 0, 1, 0]);
            v.push(if w >= 256 { 0 } else { w as u8 });
            v.push(if h >= 256 { 0 } else { h as u8 });
            v.extend_from_slice(&[0, 0, 1, 0, 32, 0]);
            v.extend_from_slice(&(p.len() as u32).to_le_bytes());
            v.extend_from_slice(&22u32.to_le_bytes());
            v.extend_from_slice(&p);
            v
        }
    };
    Ok(bytes)
}

/// Written beside the target and renamed, so a cache entry is whole or absent. Read-only: the
/// output hard-links cache entries, and an in-place edit of an output file (an optimiser in a deploy
/// step) must fail rather than change the cached bytes every later compile trusts; a tool that writes
/// a new file and renames it breaks the link and leaves the cache as it was.
fn write_atomic(path: &str, bytes: &[u8]) -> Result<(), String> {
    let p = Path::new(path);
    if let Some(d) = p.parent() { std::fs::create_dir_all(d).map_err(|e| e.to_string())?; }
    let tmp = format!("{path}.{}.{:?}.tmp", std::process::id(), std::thread::current().id());
    // A run killed after making its temp file read-only leaves it; a later run with the same process
    // and thread ids must not fail on it.
    let _ = std::fs::remove_file(&tmp);
    let written = std::fs::write(&tmp, bytes).and_then(|_| {
        let mut perms = std::fs::metadata(&tmp)?.permissions();
        perms.set_readonly(true);
        std::fs::set_permissions(&tmp, perms)
    });
    if let Err(e) = written { let _ = std::fs::remove_file(&tmp); return Err(e.to_string()); }
    std::fs::rename(&tmp, p).map_err(|e| { let _ = std::fs::remove_file(&tmp); e.to_string() })
}

enum Task { Decode(usize), Encode(usize, usize, Arc<Source>) }

struct Queue { tasks: VecDeque<Task>, done: usize }

pub fn encode(frame: &Frame) -> Result<Vec<u8>, String> {
    let req: EncodeRequest = serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    let results: Vec<Mutex<JobResult>> = req.jobs.iter()
        .map(|j| Mutex::new(JobResult { outs: j.outs.iter().map(|_| Written::default()).collect(), ..Default::default() }))
        .collect();
    let queue = Mutex::new(Queue { tasks: (0..req.jobs.len()).map(Task::Decode).collect(), done: 0 });
    let ready = Condvar::new();
    let total: usize = req.jobs.len() + req.jobs.iter().map(|j| j.outs.len()).sum::<usize>();
    let fonts = FontCache(Mutex::new(HashMap::new()));
    let budget = Arc::new(Budget { left: Mutex::new(BUDGET), freed: Condvar::new() });
    // Run one task; returns how many of the `total` units it settles.
    let run = |task: Task| -> usize {
        match task {
            Task::Decode(j) => {
                let job = &req.jobs[j];
                let decoded = std::fs::read(&job.src).map_err(|e| e.to_string())
                    .and_then(|b| decode(&b, fonts.get(&job.fonts)?, job.images.as_ref(), &budget));
                match decoded {
                    Ok(src) => {
                        let src = Arc::new(src);
                        let mut q = lock(&queue);
                        // Encodes go first: this source's memory is freed before another decode.
                        for o in (0..job.outs.len()).rev() { q.tasks.push_front(Task::Encode(j, o, src.clone())); }
                        1
                    }
                    Err(e) => { lock(&results[j]).error = Some(e); 1 + job.outs.len() }
                }
            }
            Task::Encode(j, o, src) => {
                let out = &req.jobs[j].outs[o];
                let failed = match encode_out(&src, out) {
                    Err(e) => Some((e, false)),
                    Ok(b) => write_atomic(&out.path, &b).err().map(|e| (e, true)),
                };
                if let Some((e, write)) = failed {
                    let mut r = lock(&results[j]);
                    r.outs[o].error = Some(e);
                    r.outs[o].write = write;
                }
                1
            }
        }
    };
    std::thread::scope(|s| {
        for _ in 0..cores().min(total.max(1)) {
            s.spawn(|| loop {
                let task = {
                    let mut q = lock(&queue);
                    loop {
                        if let Some(t) = q.tasks.pop_front() { break Some(t); }
                        if q.done >= total { break None; }
                        q = ready.wait(q).unwrap_or_else(|e| e.into_inner());
                    }
                };
                let Some(task) = task else { ready.notify_all(); break };
                // Whatever happens inside, the task is counted: a panic is that task's error.
                let (j, o, units) = match &task {
                    Task::Decode(j) => (*j, None, 1 + req.jobs[*j].outs.len()),
                    Task::Encode(j, o, _) => (*j, Some(*o), 1),
                };
                let settled = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| run(task))).unwrap_or_else(|p| {
                    let m = format!("the encoder failed on this image: {}", panic_message(&*p));
                    let mut r = lock(&results[j]);
                    match o { Some(o) => r.outs[o].error = Some(m), None => r.error = Some(m) }
                    units
                });
                lock(&queue).done += settled;
                ready.notify_all();
            });
        }
    });
    let jobs = results.into_iter().map(|m| m.into_inner().unwrap_or_else(|e| e.into_inner())).collect();
    answer(&EncodeResponse { jobs })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn segment(code: u8, body: &[u8]) -> Vec<u8> {
        let mut v = vec![0xFF, code];
        v.extend_from_slice(&((body.len() + 2) as u16).to_be_bytes());
        v.extend_from_slice(body);
        v
    }

    #[test]
    fn the_jpeg_header_skips_what_it_does_not_need() {
        // SOI, a 60 KB colour profile (skipped unread), EXIF turning a quarter, then the frame.
        let mut j = vec![0xFF, 0xD8];
        j.extend(segment(0xE2, &vec![7u8; 60_000]));
        let mut exif = b"Exif\0\0II*\0\x08\0\0\0\x01\0\x12\x01\x03\0\x01\0\0\0\x06\0\0\0".to_vec();
        exif.extend_from_slice(&[0, 0, 0, 0]);
        j.extend(segment(0xE1, &exif));
        j.extend(segment(0xC0, &[8, 0, 20, 0, 30, 4, 1, 0x11, 0]));
        assert_eq!(jpeg_header(&j[..]).unwrap(), (30, 20, true, true));
        // A segment cut short is an error, not a hang or a panic.
        let mut cut = vec![0xFF, 0xD8];
        cut.extend_from_slice(&[0xFF, 0xE2, 0x10, 0x00, 1, 2, 3]);
        assert!(jpeg_header(&cut[..]).is_err());
        assert!(jpeg_header(&b"\xFF\xD8\xFF\xD9"[..]).is_err());
    }

    #[test]
    fn the_budget_makes_a_taker_wait_until_memory_is_given_back() {
        let budget = Arc::new(Budget { left: Mutex::new(100), freed: Condvar::new() });
        let first = budget.take(60);
        let (tx, rx) = std::sync::mpsc::channel();
        let b = budget.clone();
        let waiter = std::thread::spawn(move || { let p = b.take(60); tx.send(()).unwrap(); drop(p) });
        assert!(rx.recv_timeout(std::time::Duration::from_millis(50)).is_err(), "took more than is left");
        drop(first);
        rx.recv_timeout(std::time::Duration::from_secs(5)).expect("never woke");
        waiter.join().unwrap();
        assert_eq!(*lock(&budget.left), 100);
    }
}
