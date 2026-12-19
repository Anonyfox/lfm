//! Filters, painted: what a layer's `filter` and `backdrop-filter` make of what is drawn.
//!
//! Vello's CPU renderer applies none of a filter graph's primitives but a lone blur, offset,
//! flood or drop shadow. lfm paints each filtered layer of a recorded scene on its own, runs the
//! layer's graph on resvg's filter engine (every SVG filter primitive, in its colour space and
//! subregions), and puts the result back as an image, pixel for pixel. A CSS filter function,
//! `filter: url(#id)` and an inline drawing's `filter` all arrive here as the same graph.

use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::fmt::Write as _;
use std::sync::Arc;

use anyrender::filters::{
    EdgeMode, FilterColorSpace, FilterEffect, FilterInput, FilterSource, component_transfer::TransferFunction,
    composite::CompositeOperator, displacement::ColorChannel, lighting::LightSource, turbulence::TurbulenceType,
};
use anyrender::recording::{FillCommand, LayerCommand, RenderCommand};
use anyrender::{Filter, ImageRenderer, Paint, PaintScene};
use blitz_dom::BaseDocument;
use kurbo::{Affine, Rect, Shape};
use resvg::{tiny_skia, usvg};
use peniko::{Blob, ImageAlphaType, ImageBrush, ImageData, ImageFormat, ImageQuality, ImageSampler};

/// The longest side, in device pixels, of a layer painted on its own.
const SIDE: u32 = 16_384;

/// Whether painting `doc` may meet a filter: an element with `filter` or `backdrop-filter`, or an
/// SVG `<filter>`, which an inline drawing or a CSS `url()` uses.
pub(crate) fn wanted(doc: &BaseDocument) -> bool {
    doc.tree().iter().any(|(_, node)| {
        let Some(e) = node.element_data() else { return false };
        if &*e.name.local == "filter" { return true; }
        node.primary_styles().is_some_and(|st| {
            let fx = st.get_effects();
            !fx.filter.0.is_empty() || !fx.backdrop_filter.0.is_empty()
        })
    })
}

/// Whether a layer filters what it draws or what lies under it.
pub(crate) fn filters(l: &LayerCommand) -> bool { l.filter.is_some() || l.backdrop_filter.is_some() }

/// `commands` with each filtered layer's content replaced by images of what its filters show.
/// `view` is the part of the scene that is painted, in scene units, and `density` the device
/// pixels per scene unit the images are painted at.
pub(crate) fn flatten(commands: &[RenderCommand], view: Rect, density: f64) -> Vec<RenderCommand> {
    let mut out: Vec<RenderCommand> = Vec::with_capacity(commands.len());
    let mut open = 0;
    let mut i = 0;
    while i < commands.len() {
        match &commands[i] {
            RenderCommand::PushLayer(l) if filters(l) => {
                let end = closing(commands, i);
                let inner = flatten(&commands[i + 1..end], view, density);
                out.push(RenderCommand::PushLayer(LayerCommand { filter: None, backdrop_filter: None, ..l.clone() }));
                let under = l.backdrop_filter.as_deref().and_then(|f| backdrop(&out[..out.len() - 1], open, l, f, view, density));
                out.extend(under);
                match l.filter.as_deref() {
                    Some(f) => out.extend(filtered(&inner, l.transform, f, view, density)),
                    None => out.extend(inner),
                }
                out.push(RenderCommand::PopLayer);
                i = end + 1;
            }
            c => {
                match c {
                    RenderCommand::PushLayer(_) | RenderCommand::PushClipLayer(_) | RenderCommand::PushMaskLayer(_) => open += 1,
                    RenderCommand::PopLayer => open = usize::saturating_sub(open, 1),
                    _ => {}
                }
                out.push(c.clone());
                i += 1;
            }
        }
    }
    out
}

/// The index of the `PopLayer` that closes the layer pushed at `at` (the end when none does).
pub(crate) fn closing(commands: &[RenderCommand], at: usize) -> usize {
    let mut depth = 0usize;
    for (k, c) in commands.iter().enumerate().skip(at) {
        match c {
            RenderCommand::PushLayer(_) | RenderCommand::PushClipLayer(_) | RenderCommand::PushMaskLayer(_) => depth += 1,
            RenderCommand::PopLayer => {
                depth -= 1;
                if depth == 0 { return k; }
            }
            _ => {}
        }
    }
    commands.len()
}

/// What `filter` makes of `inner` (drawn in a layer whose user space `transform` maps to the
/// scene), as an image fill: `None` when nothing of it is in view.
pub(crate) fn filtered(inner: &[RenderCommand], transform: Affine, filter: &Filter, view: Rect, density: f64) -> Option<RenderCommand> {
    let region = filter.nodes().iter().map(|n| n.region).reduce(|a, b| a.union(b))?;
    // What lies outside the view still reaches into it through a blur or an offset.
    let (mx, my) = reach(filter, transform);
    let area = transform.transform_rect_bbox(region).intersect(view.inflate(mx, my));
    let px = pixels(area, density)?;
    let mut pm = paint(inner, 0, px, density)?;
    run(filter, Affine::translate((-px.x0, -px.y0)) * Affine::scale(density) * transform, &mut pm);
    Some(image(pm, px, density))
}

/// What the backdrop `filter` of the layer `l` makes of what `prefix` (the scene before it) paints
/// under it, as an image fill.
pub(crate) fn under(prefix: &[RenderCommand], l: &LayerCommand, filter: &Filter, view: Rect, density: f64) -> Option<RenderCommand> {
    let flat = flatten(prefix, view, density);
    let open = flat.iter().fold(0usize, |n, c| match c {
        RenderCommand::PushLayer(_) | RenderCommand::PushClipLayer(_) | RenderCommand::PushMaskLayer(_) => n + 1,
        RenderCommand::PopLayer => n.saturating_sub(1),
        _ => n,
    });
    backdrop(&flat, open, l, filter, view, density)
}

/// What `filter` makes of what `under` paints beneath a layer (its `open` layers closed), within
/// the layer's clip, as an image fill. The backdrop is mirrored at its edges, as Chrome reads it,
/// so a blur does not fade it out towards them.
fn backdrop(under: &[RenderCommand], open: usize, l: &LayerCommand, filter: &Filter, view: Rect, density: f64) -> Option<RenderCommand> {
    let area = l.transform.transform_rect_bbox(l.clip.bounding_box()).intersect(view);
    let px = pixels(area, density)?;
    let pm = paint(under, open, px, density)?;
    let (mx, my) = reach(filter, l.transform);
    let (mx, my) = ((mx * density).ceil() as u32, (my * density).ceil() as u32);
    let mut padded = mirror(&pm, mx, my)?;
    let origin = (px.x0 - mx as f64, px.y0 - my as f64);
    run(filter, Affine::translate((-origin.0, -origin.1)) * Affine::scale(density) * l.transform, &mut padded);
    let cropped = padded.clone_rect(tiny_skia::IntRect::from_xywh(mx as i32, my as i32, pm.width(), pm.height())?)?;
    Some(image(cropped, px, density))
}

/// How far, in scene units, `filter` reaches beyond what it is given, in its layer's `transform`.
fn reach(filter: &Filter, transform: Affine) -> (f64, f64) {
    let e = filter.expansion_rect();
    let [a, b, c, d, _, _] = transform.as_coeffs();
    let (sx, sy) = (a.hypot(b), c.hypot(d));
    ((-e.x0).max(e.x1).max(0.0) * sx, (-e.y0).max(e.y1).max(0.0) * sy)
}

/// `area` in whole device pixels, `None` when empty or too large to paint alone.
pub(crate) fn pixels(area: Rect, density: f64) -> Option<Rect> {
    if !(area.width() > 0.0 && area.height() > 0.0) { return None; }
    let px = Rect::new((area.x0 * density).floor(), (area.y0 * density).floor(), (area.x1 * density).ceil(), (area.y1 * density).ceil());
    (px.width() >= 1.0 && px.height() >= 1.0 && px.width() <= SIDE as f64 && px.height() <= SIDE as f64).then_some(px)
}

/// The edge pixels of `pm` reflected outwards by `mx` and `my`.
fn mirror(pm: &tiny_skia::Pixmap, mx: u32, my: u32) -> Option<tiny_skia::Pixmap> {
    let (w, h) = (pm.width() as i64, pm.height() as i64);
    let (pw, ph) = (pm.width() + 2 * mx, pm.height() + 2 * my);
    if pw > SIDE || ph > SIDE { return None; }
    let reflect = |i: i64, n: i64| -> usize {
        let period = 2 * n;
        let k = i.rem_euclid(period);
        (if k < n { k } else { period - 1 - k }) as usize
    };
    let mut out = tiny_skia::Pixmap::new(pw, ph)?;
    let src = pm.data();
    let dst = out.data_mut();
    for y in 0..ph as i64 {
        let sy = reflect(y - my as i64, h);
        for x in 0..pw as i64 {
            let sx = reflect(x - mx as i64, w);
            let (s, d) = ((sy * w as usize + sx) * 4, ((y * pw as i64 + x) * 4) as usize);
            dst[d..d + 4].copy_from_slice(&src[s..s + 4]);
        }
    }
    Some(out)
}

thread_local! {
    /// The renderer each thread paints layers on their own with, kept for its glyph caches.
    static OFFSCREEN: Cell<Option<anyrender_vello_cpu::VelloCpuImageRenderer>> = const { Cell::new(None) };
}

/// `commands` (then `pops` layers closed) painted over the device pixels `px`: premultiplied.
pub(crate) fn paint(commands: &[RenderCommand], pops: usize, px: Rect, density: f64) -> Option<tiny_skia::Pixmap> {
    let (w, h) = (px.width() as u32, px.height() as u32);
    let mut r = OFFSCREEN.take().unwrap_or_else(|| anyrender_vello_cpu::VelloCpuImageRenderer::new(w, h));
    r.resize(w, h);
    let mut buf = vec![0u8; w as usize * h as usize * 4];
    let at = Affine::translate((-px.x0, -px.y0)) * Affine::scale(density);
    r.render(|sc| {
        replay(commands, sc, at);
        for _ in 0..pops { sc.pop_layer(); }
    }, &mut buf);
    r.clear_image_cache();
    OFFSCREEN.set(Some(r));
    tiny_skia::Pixmap::from_vec(buf, tiny_skia::IntSize::from_wh(w, h)?)
}

/// `pm` as a fill of the device pixels `px`, in scene units.
pub(crate) fn image(pm: tiny_skia::Pixmap, px: Rect, density: f64) -> RenderCommand {
    let (w, h) = (pm.width(), pm.height());
    let data = ImageData { data: Blob::from(pm.take()), format: ImageFormat::Rgba8, alpha_type: ImageAlphaType::AlphaPremultiplied, width: w, height: h };
    let sampler = ImageSampler { quality: ImageQuality::Low, ..ImageSampler::default() };
    RenderCommand::Fill(FillCommand {
        fill: peniko::Fill::NonZero,
        transform: Affine::scale(1.0 / density) * Affine::translate((px.x0, px.y0)),
        brush: Paint::Image(ImageBrush { image: data, sampler }),
        brush_transform: None,
        shape: Rect::new(0.0, 0.0, w as f64, h as f64).to_path(0.1),
        anti_aliasing: anyrender::AntiAliasing::Enabled,
    })
}

/// Draw `commands` into `painter`, transformed by `transform` (anyrender's replay, on a slice).
pub(crate) fn replay<S: PaintScene + ?Sized>(commands: &[RenderCommand], painter: &mut S, transform: Affine) {
    for cmd in commands {
        match cmd {
            RenderCommand::PushLayer(c) => painter.push_layer(c.fill, c.blend, c.alpha, transform * c.transform, &c.clip, c.filter.clone(), c.backdrop_filter.clone()),
            RenderCommand::PushClipLayer(c) => painter.push_clip_layer(c.fill, transform * c.transform, &c.clip),
            RenderCommand::PushMaskLayer(c) => painter.push_mask_layer(c.fill, c.mode, transform * c.transform, &c.clip),
            RenderCommand::PopLayer => painter.pop_layer(),
            RenderCommand::Stroke(c) => painter.stroke(&c.style, transform * c.transform, c.brush.as_ref(), c.brush_transform, &c.shape, c.anti_aliasing),
            RenderCommand::Fill(c) => painter.fill(c.fill, transform * c.transform, c.brush.as_ref(), c.brush_transform, &c.shape, c.anti_aliasing),
            RenderCommand::GlyphRun(c) => painter.draw_glyphs(&c.font_data, c.font_size, c.hint, &c.normalized_coords, c.embolden, &c.style, c.brush.as_ref(), c.brush_alpha, transform * c.transform, c.glyph_transform, c.glyphs.iter().copied(), c.anti_aliasing),
            RenderCommand::BoxShadow(c) => painter.draw_box_shadow(transform * c.transform, &c.box_shape, c.offset, c.spread, c.std_dev, c.color, c.kind),
        }
    }
}

type Parsed = Option<Arc<Vec<Arc<usvg::filter::Filter>>>>;

thread_local! {
    /// Each graph's filters as usvg built them, by the SVG they were written as: a page repeats
    /// the same few filters on frame after frame.
    static PARSED: RefCell<HashMap<String, Parsed>> = RefCell::new(HashMap::new());
}

/// Run `filter` on `pm`, whose pixels `ts` maps the filter's user space to. A graph that cannot
/// be written as SVG leaves `pm` as it is.
fn run(filter: &Filter, ts: Affine, pm: &mut tiny_skia::Pixmap) {
    let [a, b, c, d, e, f] = ts.as_coeffs();
    let scale = a.hypot(b).max(c.hypot(d));
    let Some((svg, images)) = svg(filter, scale) else { return };
    let parse = |svg: &str, images: Vec<Vec<u8>>| -> Parsed {
        let images: Vec<Arc<Vec<u8>>> = images.into_iter().map(Arc::new).collect();
        let opts = usvg::Options {
            image_href_resolver: usvg::ImageHrefResolver {
                resolve_data: Box::new(|_, _, _| None),
                resolve_string: Box::new(move |href, _| {
                    let k: usize = href.strip_prefix("lfm:")?.parse().ok()?;
                    Some(usvg::ImageKind::PNG(images.get(k)?.clone()))
                }),
            },
            ..usvg::Options::default()
        };
        let tree = usvg::Tree::from_str(svg, &opts).ok()?;
        fn first(g: &usvg::Group) -> Option<Vec<Arc<usvg::filter::Filter>>> {
            if !g.filters().is_empty() { return Some(g.filters().to_vec()); }
            g.children().iter().find_map(|n| match n { usvg::Node::Group(g) => first(g), _ => None })
        }
        first(tree.root()).map(Arc::new)
    };
    // A graph with an image is painted at the scale it is drawn at: it is parsed for each use.
    let parsed = if images.is_empty() {
        PARSED.with_borrow_mut(|m| {
            if m.len() > 256 { m.clear(); }
            m.entry(svg).or_insert_with_key(|svg| parse(svg, Vec::new())).clone()
        })
    } else {
        parse(&svg, images)
    };
    let Some(filters) = parsed else { return };
    let t = tiny_skia::Transform::from_row(a as f32, b as f32, c as f32, d as f32, e as f32, f as f32);
    for flt in filters.iter() { resvg::filter::apply(flt, t, pm); }
}

/// `filter` written as SVG `<filter>` elements in user space, one for each run of primitives in
/// the same filter region (a chain of SVG filters is one graph), applied to a rectangle; with the
/// PNGs its `feImage`s show, painted at `scale` device pixels per unit. `None` for a graph SVG
/// cannot say: a primitive that reads the result of an earlier filter other than its output.
fn svg(filter: &Filter, scale: f64) -> Option<(String, Vec<Vec<u8>>)> {
    let nodes = filter.nodes();
    if nodes.is_empty() { return None; }
    let mut run = vec![0usize; nodes.len()];
    let mut last = Vec::new();
    for k in 1..nodes.len() {
        run[k] = run[k - 1] + usize::from(nodes[k].region != nodes[k - 1].region);
        if run[k] != run[k - 1] { last.push(k - 1); }
    }
    last.push(nodes.len() - 1);
    let mut s = String::from(r#"<svg xmlns="http://www.w3.org/2000/svg" width="1" height="1">"#);
    let mut images = Vec::new();
    let num = |v: f64| -> Option<String> { v.is_finite().then(|| format!("{}", v as f32)) };
    let input = |k: usize, i: &FilterInput| -> Option<String> {
        Some(match i {
            FilterInput::Source(FilterSource::SourceAlpha | FilterSource::BackgroundAlpha) => "SourceAlpha".into(),
            FilterInput::Source(_) => "SourceGraphic".into(),
            FilterInput::Result(id) => {
                let id = id.0 as usize;
                if id >= k { return None; }
                if run[id] == run[k] { format!("n{id}") }
                else if run[id] + 1 == run[k] && last[run[id]] == id { "SourceGraphic".into() }
                else { return None }
            }
        })
    };
    let hex = |c: &peniko::Color| { let p = c.to_rgba8(); (format!("#{:02x}{:02x}{:02x}", p.r, p.g, p.b), p.a as f32 / 255.0) };
    let output = filter.output().0 as usize;
    for (r, &end) in last.iter().enumerate() {
        let start = if r == 0 { 0 } else { last[r - 1] + 1 };
        let g = nodes[start].region;
        write!(s, r#"<filter id="f{r}" filterUnits="userSpaceOnUse" primitiveUnits="userSpaceOnUse" x="{}" y="{}" width="{}" height="{}">"#, num(g.x0)?, num(g.y0)?, num(g.width())?, num(g.height())?).ok()?;
        for (k, n) in nodes.iter().enumerate().take(end + 1).skip(start) {
            let sub = n.subregion;
            let mut a = format!(r#" result="n{k}" x="{}" y="{}" width="{}" height="{}" color-interpolation-filters="{}""#,
                num(sub.x0)?, num(sub.y0)?, num(sub.width())?, num(sub.height())?,
                if n.color_space == FilterColorSpace::Srgb { "sRGB" } else { "linearRGB" });
            if let Some(i) = &n.inputs.primary { write!(a, r#" in="{}""#, input(k, i)?).ok()?; }
            if let Some(i) = &n.inputs.secondary { write!(a, r#" in2="{}""#, input(k, i)?).ok()?; }
            let edge = |m: EdgeMode| match m { EdgeMode::Duplicate => "duplicate", EdgeMode::Wrap => "wrap", EdgeMode::Mirror => "mirror", EdgeMode::None => "none" };
            match &n.effect {
                FilterEffect::Flood(c) => { let (c, o) = hex(c); write!(s, r#"<feFlood{a} flood-color="{c}" flood-opacity="{o}"/>"#).ok()?; }
                FilterEffect::GaussianBlur(b) => write!(s, r#"<feGaussianBlur{a} stdDeviation="{} {}" edgeMode="{}"/>"#, b.std_deviation_x, b.std_deviation_y, edge(b.edge_mode)).ok()?,
                FilterEffect::DropShadow(d) => { let (c, o) = hex(&d.color); write!(s, r#"<feDropShadow{a} dx="{}" dy="{}" stdDeviation="{} {}" flood-color="{c}" flood-opacity="{o}"/>"#, d.dx, d.dy, d.std_deviation_x, d.std_deviation_y).ok()?; }
                FilterEffect::ColorMatrix(m) => write!(s, r#"<feColorMatrix{a} type="matrix" values="{}"/>"#, join(&m.0)).ok()?,
                FilterEffect::Offset(v) => write!(s, r#"<feOffset{a} dx="{}" dy="{}"/>"#, num(v.x)?, num(v.y)?).ok()?,
                FilterEffect::Composite(op) => match op {
                    CompositeOperator::Arithmetic(k) => write!(s, r#"<feComposite{a} operator="arithmetic" k1="{}" k2="{}" k3="{}" k4="{}"/>"#, k.k1, k.k2, k.k3, k.k4).ok()?,
                    _ => write!(s, r#"<feComposite{a} operator="{}"/>"#, match op {
                        CompositeOperator::In => "in", CompositeOperator::Out => "out", CompositeOperator::Atop => "atop",
                        CompositeOperator::Xor => "xor", CompositeOperator::Lighter => "lighter", _ => "over",
                    }).ok()?,
                },
                FilterEffect::Blend(m) => write!(s, r#"<feBlend{a} mode="{}"/>"#, blend(*m)).ok()?,
                FilterEffect::Morphology(m) => write!(s, r#"<feMorphology{a} operator="{}" radius="{} {}"/>"#,
                    if matches!(m.operator, anyrender::filters::morphology::MorphologyOperator::Dilate) { "dilate" } else { "erode" }, m.radius_x, m.radius_y).ok()?,
                FilterEffect::ConvolveMatrix(m) => write!(s, r#"<feConvolveMatrix{a} order="{} {}" kernelMatrix="{}" divisor="{}" bias="{}" targetX="{}" targetY="{}" edgeMode="{}" preserveAlpha="{}"/>"#,
                    m.columns, m.rows, join(&m.values), m.divisor, m.bias, m.target_x, m.target_y, edge(m.edge_mode), m.preserve_alpha).ok()?,
                FilterEffect::Turbulence(t) => write!(s, r#"<feTurbulence{a} type="{}" baseFrequency="{} {}" numOctaves="{}" seed="{}" stitchTiles="{}"/>"#,
                    if t.turbulence_type == TurbulenceType::FractalNoise { "fractalNoise" } else { "turbulence" },
                    t.base_frequency_x, t.base_frequency_y, t.num_octaves, t.seed, if t.stitch_tiles { "stitch" } else { "noStitch" }).ok()?,
                FilterEffect::DisplacementMap(m) => {
                    let ch = |c: ColorChannel| match c { ColorChannel::Red => "R", ColorChannel::Green => "G", ColorChannel::Blue => "B", ColorChannel::Alpha => "A" };
                    write!(s, r#"<feDisplacementMap{a} scale="{}" xChannelSelector="{}" yChannelSelector="{}"/>"#, m.scale, ch(m.x_channel), ch(m.y_channel)).ok()?;
                }
                FilterEffect::ComponentTransfer(t) => {
                    write!(s, "<feComponentTransfer{a}>").ok()?;
                    for (tag, f) in [("R", &t.red_function), ("G", &t.green_function), ("B", &t.blue_function), ("A", &t.alpha_function)] {
                        match f {
                            TransferFunction::Identity => write!(s, r#"<feFunc{tag} type="identity"/>"#),
                            TransferFunction::Table(v) => write!(s, r#"<feFunc{tag} type="table" tableValues="{}"/>"#, join(v)),
                            TransferFunction::Discrete(v) => write!(s, r#"<feFunc{tag} type="discrete" tableValues="{}"/>"#, join(v)),
                            TransferFunction::Linear(l) => write!(s, r#"<feFunc{tag} type="linear" slope="{}" intercept="{}"/>"#, l.slope, l.intercept),
                            TransferFunction::Gamma(g) => write!(s, r#"<feFunc{tag} type="gamma" amplitude="{}" exponent="{}" offset="{}"/>"#, g.amplitude, g.exponent, g.offset),
                        }.ok()?;
                    }
                    s.push_str("</feComponentTransfer>");
                }
                FilterEffect::Image(img) => {
                    // The drawing, painted over the subregion it stands in, at the scale it is shown at.
                    let px = pixels(Rect::new(0.0, 0.0, sub.width(), sub.height()), scale)?;
                    let pm = paint(&img.scene.commands, 0, px, scale)?;
                    let mut png = Vec::new();
                    let mut rgba = pm.take();
                    rgba.chunks_exact_mut(4).for_each(crate::pdf::unpremultiply);
                    image::ImageEncoder::write_image(image::codecs::png::PngEncoder::new(&mut png), &rgba, px.width() as u32, px.height() as u32, image::ExtendedColorType::Rgba8).ok()?;
                    write!(s, r#"<feImage{a} href="lfm:{}" preserveAspectRatio="none"/>"#, images.len()).ok()?;
                    images.push(png);
                }
                FilterEffect::Tile => write!(s, "<feTile{a}/>").ok()?,
                FilterEffect::DiffuseLighting(l) => {
                    let (c, _) = hex(&l.lighting_color);
                    write!(s, r#"<feDiffuseLighting{a} surfaceScale="{}" diffuseConstant="{}" lighting-color="{c}">{}</feDiffuseLighting>"#, l.surface_scale, l.diffuse_constant, light(&l.light_source)).ok()?;
                }
                FilterEffect::SpecularLighting(l) => {
                    let (c, _) = hex(&l.lighting_color);
                    write!(s, r#"<feSpecularLighting{a} surfaceScale="{}" specularConstant="{}" specularExponent="{}" lighting-color="{c}">{}</feSpecularLighting>"#, l.surface_scale, l.specular_constant, l.specular_exponent, light(&l.light_source)).ok()?;
                }
            }
        }
        // The graph's result is its last primitive's, as the SVG filter's is.
        if r + 1 == last.len() && output != end {
            write!(s, r#"<feOffset in="{}"/>"#, input(end + 1, &FilterInput::Result(filter.output()))?).ok()?;
        }
        s.push_str("</filter>");
    }
    let all = nodes.iter().map(|n| n.region).reduce(|a, b| a.union(b))?;
    let chain: Vec<String> = (0..last.len()).map(|r| format!("url(#f{r})")).collect();
    write!(s, r#"<rect x="{}" y="{}" width="{}" height="{}" filter="{}"/></svg>"#, num(all.x0)?, num(all.y0)?, num(all.width())?, num(all.height())?, chain.join(" ")).ok()?;
    Some((s, images))
}

fn join(v: &[f32]) -> String { v.iter().map(|x| x.to_string()).collect::<Vec<_>>().join(" ") }

fn light(l: &LightSource) -> String {
    match l {
        LightSource::Distant(d) => format!(r#"<feDistantLight azimuth="{}" elevation="{}"/>"#, d.azimuth, d.elevation),
        LightSource::Point(p) => format!(r#"<fePointLight x="{}" y="{}" z="{}"/>"#, p.x, p.y, p.z),
        LightSource::Spot(p) => format!(r#"<feSpotLight x="{}" y="{}" z="{}" pointsAtX="{}" pointsAtY="{}" pointsAtZ="{}" specularExponent="{}"{}/>"#,
            p.x, p.y, p.z, p.points_at_x, p.points_at_y, p.points_at_z, p.specular_exponent,
            p.limiting_cone_angle.map(|a| format!(r#" limitingConeAngle="{a}""#)).unwrap_or_default()),
    }
}

fn blend(m: peniko::Mix) -> &'static str {
    use peniko::Mix::*;
    match m {
        Multiply => "multiply", Screen => "screen", Overlay => "overlay", Darken => "darken", Lighten => "lighten",
        ColorDodge => "color-dodge", ColorBurn => "color-burn", HardLight => "hard-light", SoftLight => "soft-light",
        Difference => "difference", Exclusion => "exclusion", Hue => "hue", Saturation => "saturation",
        Color => "color", Luminosity => "luminosity", _ => "normal",
    }
}

/// What `filter` makes of a flat field of `colour` (straight sRGB RGBA, 0 to 1): the colour text in
/// that colour shows in under it. A blur, an offset or a tile of a flat field is the field; colour
/// matrices, transfer functions, floods, composites and blends are worked out exactly. `None` when
/// a primitive draws something of its own a flat field cannot say: noise, light or an image.
pub(crate) fn tint(filter: &Filter, colour: [f32; 4]) -> Option<[f32; 4]> {
    let nodes = filter.nodes();
    let mut values: Vec<[f32; 4]> = Vec::with_capacity(nodes.len());
    for (k, n) in nodes.iter().enumerate() {
        let read = |i: &Option<FilterInput>| -> [f32; 4] {
            match i {
                Some(FilterInput::Result(id)) => values[id.0 as usize],
                Some(FilterInput::Source(FilterSource::SourceAlpha | FilterSource::BackgroundAlpha)) => [0.0, 0.0, 0.0, colour[3]],
                Some(FilterInput::Source(_)) => colour,
                None => if k == 0 { colour } else { values[k - 1] },
            }
        };
        let linear = n.color_space == FilterColorSpace::LinearRgb;
        let into = |c: [f32; 4]| if linear { [lin(c[0]), lin(c[1]), lin(c[2]), c[3]] } else { c };
        let back = |c: [f32; 4]| if linear { [srgb(c[0]), srgb(c[1]), srgb(c[2]), c[3]] } else { c };
        let a = read(&n.inputs.primary);
        let v = match &n.effect {
            FilterEffect::GaussianBlur(_) | FilterEffect::Offset(_) | FilterEffect::Morphology(_) | FilterEffect::Tile | FilterEffect::DisplacementMap(_) => a,
            FilterEffect::Flood(c) => c.components,
            FilterEffect::DropShadow(d) => {
                let shadow = [d.color.components[0], d.color.components[1], d.color.components[2], d.color.components[3] * a[3]];
                over(a, shadow)
            }
            FilterEffect::ColorMatrix(m) => {
                let c = into(a);
                let m = &m.0;
                let row = |r: usize| (m[r * 5] * c[0] + m[r * 5 + 1] * c[1] + m[r * 5 + 2] * c[2] + m[r * 5 + 3] * c[3] + m[r * 5 + 4]).clamp(0.0, 1.0);
                back([row(0), row(1), row(2), row(3)])
            }
            FilterEffect::ComponentTransfer(t) => {
                let c = into(a);
                back([transfer(&t.red_function, c[0]), transfer(&t.green_function, c[1]), transfer(&t.blue_function, c[2]), transfer(&t.alpha_function, c[3])])
            }
            FilterEffect::ConvolveMatrix(m) => {
                let c = into(a);
                let sum: f32 = m.values.iter().sum::<f32>() / if m.divisor == 0.0 { 1.0 } else { m.divisor };
                let p = premul(c);
                let alpha = if m.preserve_alpha { c[3] } else { (p[3] * sum + m.bias).clamp(0.0, 1.0) };
                let out = if m.preserve_alpha {
                    [(c[0] * sum + m.bias).clamp(0.0, 1.0), (c[1] * sum + m.bias).clamp(0.0, 1.0), (c[2] * sum + m.bias).clamp(0.0, 1.0), alpha]
                } else {
                    straight([(p[0] * sum + m.bias).clamp(0.0, alpha), (p[1] * sum + m.bias).clamp(0.0, alpha), (p[2] * sum + m.bias).clamp(0.0, alpha), alpha])
                };
                back(out)
            }
            FilterEffect::Composite(op) => {
                let (s, d) = (premul(into(a)), premul(into(read(&n.inputs.secondary))));
                let pd = |fa: f32, fb: f32| [0, 1, 2, 3].map(|i| s[i] * fa + d[i] * fb);
                let out = match op {
                    CompositeOperator::Over => pd(1.0, 1.0 - s[3]),
                    CompositeOperator::In => pd(d[3], 0.0),
                    CompositeOperator::Out => pd(1.0 - d[3], 0.0),
                    CompositeOperator::Atop => pd(d[3], 1.0 - s[3]),
                    CompositeOperator::Xor => pd(1.0 - d[3], 1.0 - s[3]),
                    CompositeOperator::Lighter => pd(1.0, 1.0).map(|x| x.min(1.0)),
                    CompositeOperator::Arithmetic(k) => {
                        let al = (k.k1 * s[3] * d[3] + k.k2 * s[3] + k.k3 * d[3] + k.k4).clamp(0.0, 1.0);
                        [0, 1, 2, 3].map(|i| if i == 3 { al } else { (k.k1 * s[i] * d[i] + k.k2 * s[i] + k.k3 * d[i] + k.k4).clamp(0.0, al) })
                    }
                };
                back(straight(out))
            }
            FilterEffect::Blend(mode) => {
                let (s, d) = (into(a), into(read(&n.inputs.secondary)));
                let mixed = mix(*mode, [s[0], s[1], s[2]], [d[0], d[1], d[2]])?;
                // Separable blending: the mixed colour where both show, each alone elsewhere.
                let al = s[3] + d[3] * (1.0 - s[3]);
                if al <= 0.0 { [0.0; 4] } else {
                    let ch = |i: usize| ((1.0 - d[3]) * s[3] * s[i] + (1.0 - s[3]) * d[3] * d[i] + s[3] * d[3] * mixed[i]) / al;
                    back([ch(0), ch(1), ch(2), al])
                }
            }
            FilterEffect::Turbulence(_) | FilterEffect::Image(_) | FilterEffect::DiffuseLighting(_) | FilterEffect::SpecularLighting(_) => return None,
        };
        values.push(v);
    }
    values.get(filter.output().0 as usize).copied()
}

fn lin(c: f32) -> f32 { if c <= 0.04045 { c / 12.92 } else { ((c + 0.055) / 1.055).powf(2.4) } }
fn srgb(c: f32) -> f32 { if c <= 0.003_130_8 { c * 12.92 } else { 1.055 * c.powf(1.0 / 2.4) - 0.055 } }
fn premul(c: [f32; 4]) -> [f32; 4] { [c[0] * c[3], c[1] * c[3], c[2] * c[3], c[3]] }
fn straight(c: [f32; 4]) -> [f32; 4] { if c[3] <= 0.0 { [0.0; 4] } else { [c[0] / c[3], c[1] / c[3], c[2] / c[3], c[3]] } }
/// `top` over `under`, straight colours.
fn over(top: [f32; 4], under: [f32; 4]) -> [f32; 4] {
    let (t, u) = (premul(top), premul(under));
    straight([0, 1, 2, 3].map(|i| t[i] + u[i] * (1.0 - top[3])))
}

fn transfer(f: &TransferFunction, c: f32) -> f32 {
    let v = match f {
        TransferFunction::Identity => c,
        TransferFunction::Table(t) if t.len() > 1 => {
            let n = (t.len() - 1) as f32;
            let k = ((c * n).floor() as usize).min(t.len() - 2);
            t[k] + (c * n - k as f32) * (t[k + 1] - t[k])
        }
        TransferFunction::Table(t) => t.first().copied().unwrap_or(c),
        TransferFunction::Discrete(t) if !t.is_empty() => t[((c * t.len() as f32).floor() as usize).min(t.len() - 1)],
        TransferFunction::Discrete(_) => c,
        TransferFunction::Linear(l) => l.slope * c + l.intercept,
        TransferFunction::Gamma(g) => g.amplitude * c.powf(g.exponent) + g.offset,
    };
    v.clamp(0.0, 1.0)
}

/// A separable blend mode's colour of `s` over `d`; `None` for the non-separable ones.
fn mix(m: peniko::Mix, s: [f32; 3], d: [f32; 3]) -> Option<[f32; 3]> {
    use peniko::Mix::*;
    let f: fn(f32, f32) -> f32 = match m {
        Multiply => |s, d| s * d,
        Screen => |s, d| s + d - s * d,
        Overlay => |s, d| if d <= 0.5 { 2.0 * s * d } else { 1.0 - 2.0 * (1.0 - s) * (1.0 - d) },
        Darken => f32::min,
        Lighten => f32::max,
        ColorDodge => |s, d| if d == 0.0 { 0.0 } else if s >= 1.0 { 1.0 } else { (d / (1.0 - s)).min(1.0) },
        ColorBurn => |s, d| if d >= 1.0 { 1.0 } else if s <= 0.0 { 0.0 } else { 1.0 - ((1.0 - d) / s).min(1.0) },
        HardLight => |s, d| if s <= 0.5 { 2.0 * s * d } else { 1.0 - 2.0 * (1.0 - s) * (1.0 - d) },
        SoftLight => |s, d| {
            if s <= 0.5 { d - (1.0 - 2.0 * s) * d * (1.0 - d) } else {
                let g = if d <= 0.25 { ((16.0 * d - 12.0) * d + 4.0) * d } else { d.sqrt() };
                d + (2.0 * s - 1.0) * (g - d)
            }
        },
        Difference => |s, d| (s - d).abs(),
        Exclusion => |s, d| s + d - 2.0 * s * d,
        Normal => |s, _| s,
        _ => return None,
    };
    Some([f(s[0], d[0]), f(s[1], d[1]), f(s[2], d[2])])
}

#[cfg(test)]
mod tests;
