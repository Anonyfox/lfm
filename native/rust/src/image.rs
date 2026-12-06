//! Images (rewrite/design.md, 6.2): a header-only probe, and an encoder that decodes each source once,
//! applies EXIF orientation, converts its colour profile to sRGB, drops every piece of metadata, and
//! writes each requested variant as a file. Pixels never cross into OCaml; only sizes and paths do.
//!
//! Work runs on one worker per core over a single queue. Encodes of a decoded source go before the
//! next decode, so at most about one decoded source per worker is alive at a time, and a single large
//! image still spreads its widths over every core.
use fast_image_resize::images::Image;
use fast_image_resize::{FilterType, PixelType, ResizeAlg, ResizeOptions, Resizer};
use image::{DynamicImage, ImageDecoder, ImageReader};
use serde::{Deserialize, Serialize};
use std::collections::VecDeque;
use std::io::Cursor;
use std::path::Path;
use std::sync::{Arc, Condvar, Mutex};

/// Sources larger than this are refused before decoding: 100 megapixels is a 400 MB RGBA buffer.
const MAX_PIXELS: u64 = 100_000_000;

// ── Probe ──

#[derive(Deserialize)]
pub struct ProbeRequest { files: Vec<String> }

#[derive(Serialize, Default)]
pub struct Probed {
    path: String,
    /// jpeg, png, webp, gif or svg; empty when unreadable.
    format: String,
    /// After EXIF orientation, so these are the dimensions a browser shows.
    width: u32,
    height: u32,
    alpha: bool,
    animated: bool,
    error: String,
}

#[derive(Serialize)]
pub struct ProbeResponse { images: Vec<Probed> }

fn is_svg(bytes: &[u8]) -> bool {
    let head = &bytes[..bytes.len().min(1024)];
    let s = String::from_utf8_lossy(head);
    let t = s.trim_start_matches('\u{feff}').trim_start();
    t.starts_with("<svg") || ((t.starts_with("<?xml") || t.starts_with("<!--") || t.starts_with("<!DOCTYPE svg")) && s.contains("<svg"))
}

fn svg_tree(bytes: &[u8], fonts: Option<&Arc<resvg::usvg::fontdb::Database>>) -> Result<resvg::usvg::Tree, String> {
    let mut opt = resvg::usvg::Options::default();
    if let Some(db) = fonts { opt.fontdb = db.clone(); }
    resvg::usvg::Tree::from_data(bytes, &opt).map_err(|e| e.to_string())
}

fn format_name(f: image::ImageFormat) -> &'static str {
    match f {
        image::ImageFormat::Jpeg => "jpeg",
        image::ImageFormat::Png => "png",
        image::ImageFormat::WebP => "webp",
        image::ImageFormat::Gif => "gif",
        _ => "",
    }
}

fn probe_one(path: &str) -> Probed {
    let mut p = Probed { path: path.to_string(), ..Default::default() };
    // Headers only: a raster is read as far as its decoder needs, never whole.
    let open = || std::fs::File::open(path).map(std::io::BufReader::new);
    let mut head = Vec::with_capacity(1024);
    match open() {
        Ok(f) => { use std::io::Read; let _ = f.take(1024).read_to_end(&mut head); }
        Err(e) => { p.error = e.to_string(); return p; }
    }
    if is_svg(&head) {
        let bytes = match std::fs::read(path) { Ok(b) => b, Err(e) => { p.error = e.to_string(); return p; } };
        match svg_tree(&bytes, None) {
            Ok(t) => {
                p.format = "svg".into();
                p.width = t.size().width().round() as u32;
                p.height = t.size().height().round() as u32;
                p.alpha = true;
            }
            Err(e) => p.error = e,
        }
        return p;
    }
    let r = match open().map_err(|e| e.to_string()).and_then(|f| ImageReader::new(f).with_guessed_format().map_err(|e| e.to_string())) {
        Ok(r) => r,
        Err(e) => { p.error = e.to_string(); return p; }
    };
    let Some(fmt) = r.format() else { p.error = "not an image lfm can read (JPEG, PNG, WebP, GIF or SVG)".into(); return p; };
    p.format = format_name(fmt).into();
    if p.format.is_empty() { p.error = format!("{fmt:?} is not a format lfm reads; use JPEG, PNG, WebP, GIF or SVG"); return p; }
    p.animated = match fmt {
        image::ImageFormat::WebP => open().ok().and_then(|f| image::codecs::webp::WebPDecoder::new(f).ok()).map(|d| d.has_animation()).unwrap_or(false),
        image::ImageFormat::Png => open().ok().and_then(|f| image::codecs::png::PngDecoder::new(f).ok()).and_then(|d| d.is_apng().ok()).unwrap_or(false),
        image::ImageFormat::Gif => {
            use image::AnimationDecoder;
            open().ok().and_then(|f| image::codecs::gif::GifDecoder::new(f).ok()).map(|d| d.into_frames().take(2).count() > 1).unwrap_or(false)
        }
        _ => false,
    };
    match r.into_decoder() {
        Ok(mut d) => {
            let (w, h) = d.dimensions();
            let o = d.orientation().unwrap_or(image::metadata::Orientation::NoTransforms);
            use image::metadata::Orientation::*;
            let swap = matches!(o, Rotate90 | Rotate270 | Rotate90FlipH | Rotate270FlipH);
            (p.width, p.height) = if swap { (h, w) } else { (w, h) };
            p.alpha = d.color_type().has_alpha();
        }
        Err(e) => p.error = e.to_string(),
    }
    p
}

/// Run `f` over `items` on one worker per core, results in input order.
fn par_map<T: Sync, R: Send + Default + Clone>(items: &[T], f: impl Fn(&T) -> R + Sync) -> Vec<R> {
    let n = items.len();
    let out = Mutex::new(vec![R::default(); n]);
    let next = std::sync::atomic::AtomicUsize::new(0);
    let workers = std::thread::available_parallelism().map(|n| n.get()).unwrap_or(4).min(n.max(1));
    std::thread::scope(|s| {
        for _ in 0..workers {
            s.spawn(|| loop {
                let i = next.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
                if i >= n { break; }
                let r = f(&items[i]);
                out.lock().unwrap()[i] = r;
            });
        }
    });
    out.into_inner().unwrap()
}

impl Clone for Probed {
    fn clone(&self) -> Self {
        Probed { path: self.path.clone(), format: self.format.clone(), width: self.width, height: self.height, alpha: self.alpha, animated: self.animated, error: self.error.clone() }
    }
}

pub fn probe(input: &str) -> String {
    let req: ProbeRequest = match serde_json::from_str(input) {
        Ok(r) => r,
        Err(e) => return serde_json::json!({ "error": e.to_string() }).to_string(),
    };
    let images = par_map(&req.files, |f| probe_one(f));
    serde_json::to_string(&ProbeResponse { images }).unwrap()
}

// ── Encode ──

#[derive(Deserialize, Clone)]
pub struct Out {
    path: String,
    /// webp, jpeg, png or ico.
    kind: String,
    width: u32,
    /// 0 keeps the aspect ratio.
    #[serde(default)]
    height: u32,
    /// scale (never wider than the source), cover (crop to fill) or pad (fit inside, centred).
    #[serde(default = "scale")]
    fit: String,
    #[serde(default = "quality")]
    quality: f32,
    /// pad only: the share of the box the image fills (a maskable icon keeps its safe zone).
    #[serde(default = "one")]
    inset: f32,
    /// RGBA behind transparent pixels (JPEG, pad); none keeps transparency where the format can.
    #[serde(default)]
    background: Option<[u8; 4]>,
}
fn scale() -> String { "scale".into() }
fn quality() -> f32 { 78.0 }
fn one() -> f32 { 1.0 }

#[derive(Deserialize)]
pub struct Job {
    src: String,
    outs: Vec<Out>,
    /// Font files for SVG text (share cards).
    #[serde(default)]
    fonts: Vec<String>,
}

#[derive(Deserialize)]
pub struct EncodeRequest { jobs: Vec<Job> }

#[derive(Serialize, Default, Clone)]
pub struct Written { path: String, width: u32, height: u32, bytes: u64, error: String }

#[derive(Serialize, Default, Clone)]
pub struct JobResult { src: String, width: u32, height: u32, error: String, outs: Vec<Written> }

#[derive(Serialize)]
pub struct EncodeResponse { jobs: Vec<JobResult> }

/// A decoded source: straight (not premultiplied) RGBA8 in sRGB, oriented, or a parsed SVG.
enum Source {
    Raster { w: u32, h: u32, rgba: Vec<u8>, alpha: bool },
    Svg(resvg::usvg::Tree),
}

fn to_srgb(rgba: &mut [u8], icc: &[u8]) {
    let Ok(profile) = moxcms::ColorProfile::new_from_slice(icc) else { return };
    let srgb = moxcms::ColorProfile::new_srgb();
    // An sRGB-equivalent profile needs no work; a gray or CMYK profile does not fit RGBA pixels.
    if profile.color_space != moxcms::DataColorSpace::Rgb { return; }
    let Ok(t) = profile.create_transform_8bit(moxcms::Layout::Rgba, &srgb, moxcms::Layout::Rgba, moxcms::TransformOptions::default()) else { return };
    let src = rgba.to_vec();
    let _ = t.transform(&src, rgba);
}

fn decode(bytes: &[u8], fonts: &[String]) -> Result<Source, String> {
    if is_svg(bytes) {
        let db = if fonts.is_empty() { None } else {
            let mut db = resvg::usvg::fontdb::Database::new();
            for f in fonts { if let Ok(b) = std::fs::read(f) { db.load_font_data(b); } }
            Some(Arc::new(db))
        };
        return svg_tree(bytes, db.as_ref()).map(Source::Svg);
    }
    let r = ImageReader::new(Cursor::new(bytes)).with_guessed_format().map_err(|e| e.to_string())?;
    let mut d = r.into_decoder().map_err(|e| e.to_string())?;
    let (w, h) = d.dimensions();
    if w as u64 * h as u64 > MAX_PIXELS {
        return Err(format!("{w}×{h} is over lfm's limit of 100 megapixels"));
    }
    let orientation = d.orientation().unwrap_or(image::metadata::Orientation::NoTransforms);
    let icc = d.icc_profile().ok().flatten();
    let alpha = d.color_type().has_alpha();
    let mut img = DynamicImage::from_decoder(d).map_err(|e| e.to_string())?;
    img.apply_orientation(orientation);
    let (w, h) = (img.width(), img.height());
    let mut rgba = img.into_rgba8().into_raw();
    if let Some(icc) = icc { to_srgb(&mut rgba, &icc); }
    Ok(Source::Raster { w, h, rgba, alpha })
}

/// The box the output gets and the canvas it sits in.
fn target(out: &Out, sw: u32, sh: u32) -> (u32, u32) {
    let ratio = sh as f64 / sw.max(1) as f64;
    match out.fit.as_str() {
        "cover" | "pad" => (out.width.max(1), if out.height > 0 { out.height } else { out.width.max(1) }),
        _ => {
            let w = out.width.clamp(1, sw.max(1));
            let h = if out.height > 0 && out.width <= sw { out.height } else { ((w as f64 * ratio).round() as u32).max(1) };
            (w, h)
        }
    }
}

fn resize(rgba: &[u8], sw: u32, sh: u32, dw: u32, dh: u32, cover: bool) -> Result<Vec<u8>, String> {
    if sw == dw && sh == dh { return Ok(rgba.to_vec()); }
    let src = Image::from_vec_u8(sw, sh, rgba.to_vec(), PixelType::U8x4).map_err(|e| e.to_string())?;
    let mut dst = Image::new(dw, dh, PixelType::U8x4);
    let mut opts = ResizeOptions::new().resize_alg(ResizeAlg::Convolution(FilterType::Lanczos3));
    if cover { opts = opts.fit_into_destination(None); }
    Resizer::new().resize(&src, &mut dst, &opts).map_err(|e| e.to_string())?;
    Ok(dst.into_vec())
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
    let mut c = Vec::with_capacity((w * h * 4) as usize);
    for _ in 0..w * h { c.extend_from_slice(&bg); }
    let (ox, oy) = ((w - iw) / 2, (h - ih) / 2);
    for y in 0..ih {
        for x in 0..iw {
            let s = ((y * iw + x) * 4) as usize;
            let d = (((y + oy) * w + x + ox) * 4) as usize;
            let a = inner[s + 3] as u32;
            if bg[3] == 0 { c[d..d + 4].copy_from_slice(&inner[s..s + 4]); continue; }
            for i in 0..3 { c[d + i] = ((inner[s + i] as u32 * a + c[d + i] as u32 * (255 - a) + 127) / 255) as u8; }
            c[d + 3] = 255;
        }
    }
    c
}

fn pixels(src: &Source, out: &Out) -> Result<(u32, u32, Vec<u8>, bool), String> {
    let (sw, sh, alpha) = match src {
        Source::Raster { w, h, alpha, .. } => (*w, *h, *alpha),
        Source::Svg(t) => (t.size().width().ceil() as u32, t.size().height().ceil() as u32, true),
    };
    let (w, h) = match (src, out.fit.as_str()) {
        // A vector source has no pixel limit: "scale" may go wider than its nominal size.
        (Source::Svg(_), "scale") => {
            let w = out.width.max(1);
            (w, if out.height > 0 { out.height } else { ((w as f64 * sh as f64 / sw.max(1) as f64).round() as u32).max(1) })
        }
        _ => target(out, sw, sh),
    };
    if out.fit == "pad" {
        let inset = out.inset.clamp(0.1, 1.0);
        let (bw, bh) = ((w as f32 * inset) as f64, (h as f32 * inset) as f64);
        let k = (bw / sw as f64).min(bh / sh as f64);
        let (iw, ih) = (((sw as f64 * k).round() as u32).max(1), ((sh as f64 * k).round() as u32).max(1));
        let inner = match src {
            Source::Raster { rgba, .. } => resize(rgba, sw, sh, iw, ih, false)?,
            Source::Svg(t) => svg_pixels(t, iw, ih, false)?,
        };
        let bg = out.background.unwrap_or([0, 0, 0, 0]);
        return Ok((w, h, place(&inner, iw, ih, w, h, bg), alpha && bg[3] < 255));
    }
    let cover = out.fit == "cover";
    let px = match src {
        Source::Raster { rgba, .. } => resize(rgba, sw, sh, w, h, cover)?,
        Source::Svg(t) => svg_pixels(t, w, h, cover)?,
    };
    Ok((w, h, px, alpha))
}

fn rgb_of(rgba: &[u8]) -> Vec<u8> {
    let mut v = Vec::with_capacity(rgba.len() / 4 * 3);
    for p in rgba.chunks_exact(4) { v.extend_from_slice(&p[..3]); }
    v
}

fn png(w: u32, h: u32, rgba: &[u8], alpha: bool) -> Result<Vec<u8>, String> {
    let mut raw = Vec::new();
    let (data, ct) = if alpha { (rgba.to_vec(), image::ExtendedColorType::Rgba8) } else { (rgb_of(rgba), image::ExtendedColorType::Rgb8) };
    image::ImageEncoder::write_image(image::codecs::png::PngEncoder::new(&mut raw), &data, w, h, ct).map_err(|e| e.to_string())?;
    let mut opts = oxipng::Options::from_preset(2);
    opts.strip = oxipng::StripChunks::All;
    Ok(oxipng::optimize_from_memory(&raw, &opts).unwrap_or(raw))
}

fn encode_out(src: &Source, out: &Out) -> Result<(u32, u32, Vec<u8>), String> {
    let (w, h, mut px, alpha) = pixels(src, out)?;
    let bytes = match out.kind.as_str() {
        "webp" => {
            let mut cfg = webp::WebPConfig::new().map_err(|_| "libwebp config")?;
            cfg.quality = out.quality;
            cfg.method = 4;
            let mem = if alpha {
                webp::Encoder::from_rgba(&px, w, h).encode_advanced(&cfg)
            } else {
                let rgb = rgb_of(&px);
                webp::Encoder::from_rgb(&rgb, w, h).encode_advanced(&cfg).map(|m| m)
            };
            mem.map_err(|e| format!("WebP: {e:?}"))?.to_vec()
        }
        "jpeg" => {
            if alpha { flatten(&mut px, out.background.unwrap_or([255, 255, 255, 255])); }
            let rgb = rgb_of(&px);
            let mut c = mozjpeg::Compress::new(mozjpeg::ColorSpace::JCS_RGB);
            c.set_size(w as usize, h as usize);
            c.set_quality(out.quality);
            c.set_progressive_mode();
            c.set_optimize_scans(true);
            let mut s = c.start_compress(Vec::new()).map_err(|e| e.to_string())?;
            s.write_scanlines(&rgb).map_err(|e| e.to_string())?;
            s.finish().map_err(|e| e.to_string())?
        }
        "png" => {
            if let Some(bg) = out.background { if bg[3] == 255 { flatten(&mut px, bg); } }
            png(w, h, &px, alpha && out.background.map_or(true, |b| b[3] < 255))?
        }
        "ico" => {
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
        k => return Err(format!("unknown output kind {k}")),
    };
    Ok((w, h, bytes))
}

/// Written beside the target and renamed, so a cache entry is whole or absent.
fn write_atomic(path: &str, bytes: &[u8]) -> Result<(), String> {
    let p = Path::new(path);
    if let Some(d) = p.parent() { std::fs::create_dir_all(d).map_err(|e| e.to_string())?; }
    let tmp = format!("{path}.{}.{:?}.tmp", std::process::id(), std::thread::current().id());
    std::fs::write(&tmp, bytes).map_err(|e| e.to_string())?;
    std::fs::rename(&tmp, p).map_err(|e| { let _ = std::fs::remove_file(&tmp); e.to_string() })
}

enum Task { Decode(usize), Encode(usize, usize, Arc<Source>) }

pub fn encode(input: &str) -> String {
    let req: EncodeRequest = match serde_json::from_str(input) {
        Ok(r) => r,
        Err(e) => return serde_json::json!({ "error": e.to_string() }).to_string(),
    };
    let results: Vec<Mutex<JobResult>> = req.jobs.iter().map(|j| Mutex::new(JobResult {
        src: j.src.clone(),
        outs: j.outs.iter().map(|o| Written { path: o.path.clone(), ..Default::default() }).collect(),
        ..Default::default()
    })).collect();
    let queue: Mutex<(VecDeque<Task>, usize)> = Mutex::new(((0..req.jobs.len()).map(Task::Decode).collect(), 0));
    let ready = Condvar::new();
    let total: usize = req.jobs.len() + req.jobs.iter().map(|j| j.outs.len()).sum::<usize>();
    let workers = std::thread::available_parallelism().map(|n| n.get()).unwrap_or(4).min(total.max(1));
    std::thread::scope(|s| {
        for _ in 0..workers {
            s.spawn(|| loop {
                let task = {
                    let mut q = queue.lock().unwrap();
                    loop {
                        if let Some(t) = q.0.pop_front() { break Some(t); }
                        if q.1 >= total { break None; }
                        q = ready.wait(q).unwrap();
                    }
                };
                let Some(task) = task else { ready.notify_all(); break };
                let mut done = 1;
                match task {
                    Task::Decode(j) => {
                        let job = &req.jobs[j];
                        let decoded = std::fs::read(&job.src).map_err(|e| e.to_string()).and_then(|b| decode(&b, &job.fonts));
                        match decoded {
                            Ok(src) => {
                                {
                                    let mut r = results[j].lock().unwrap();
                                    (r.width, r.height) = match &src {
                                        Source::Raster { w, h, .. } => (*w, *h),
                                        Source::Svg(t) => (t.size().width().round() as u32, t.size().height().round() as u32),
                                    };
                                }
                                let src = Arc::new(src);
                                let mut q = queue.lock().unwrap();
                                // Encodes go first: this source's memory is freed before another decode.
                                for o in (0..job.outs.len()).rev() { q.0.push_front(Task::Encode(j, o, src.clone())); }
                            }
                            Err(e) => {
                                results[j].lock().unwrap().error = e;
                                done += job.outs.len();
                            }
                        }
                    }
                    Task::Encode(j, o, src) => {
                        let out = &req.jobs[j].outs[o];
                        let w = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| encode_out(&src, out)))
                            .unwrap_or_else(|_| Err("the encoder failed on this image".into()))
                            .and_then(|(w, h, b)| write_atomic(&out.path, &b).map(|_| (w, h, b.len() as u64)));
                        let mut r = results[j].lock().unwrap();
                        match w {
                            Ok((w, h, n)) => { r.outs[o].width = w; r.outs[o].height = h; r.outs[o].bytes = n; }
                            Err(e) => r.outs[o].error = e,
                        }
                    }
                }
                queue.lock().unwrap().1 += done;
                ready.notify_all();
            });
        }
    });
    let jobs = results.into_iter().map(|m| m.into_inner().unwrap()).collect();
    serde_json::to_string(&EncodeResponse { jobs }).unwrap()
}
