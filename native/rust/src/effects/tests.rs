use super::*;

/// `html` painted `w` by `h` at one pixel per CSS pixel, as a screenshot paints it: whether it
/// has filters, and its RGB.
fn shot(html: &str, w: u32, h: u32) -> (bool, impl Fn(u32, u32) -> [u8; 3] + use<>) {
    let (wanted, pw, rgb) = crate::frames::shot(html, w, h, wanted);
    (wanted, move |x: u32, y: u32| { let i = 3 * (y * pw + x) as usize; [rgb[i], rgb[i + 1], rgb[i + 2]] })
}

fn grey(p: [u8; 3]) -> bool { p[0] == p[1] && p[1] == p[2] }

#[test]
fn css_filter_functions_paint() {
    let (wanted, px) = shot(r#"<!doctype html><body style="margin:0;background:#fff">
        <div style="height:40px;background:#00f;filter:grayscale(1)"></div>
        <div style="height:40px;background:#fff;filter:brightness(0)"></div>
        <div style="height:40px"></div>
        <div style="margin-left:40px;width:40px;height:40px;background:#f00;filter:blur(8px)"></div>"#, 120, 200);
    assert!(wanted);
    let g = px(60, 20);
    assert!(grey(g) && g[0] > 10 && g[0] < 40, "{g:?}");
    assert_eq!(px(60, 60), [0, 0, 0]);
    // The blur spreads the red box past its edges and softens its middle's edge.
    let out = px(36, 140);
    assert!(out[0] == 255 && out[1] < 250 && out[1] > 100, "{out:?}");
    assert!(px(60, 140)[1] < 60, "{:?}", px(60, 140));
}

/// Blurs paint the same pixels they always did: a digest of every pixel of small and large CSS
/// blurs, pinned from resvg's own passes (lfm runs them row by row, several rows and channels at
/// once, the same sums in the same order; 1px takes the small-blur path, 3px and 30px the box one).
#[test]
fn blurs_paint_the_pixels_they_always_did() {
    let (_, px) = shot(r#"<!doctype html><body style="margin:0;background:#fff">
        <div style="position:absolute;left:10px;top:10px;width:60px;height:50px;background:linear-gradient(45deg,#f00,#0af);filter:blur(3px)"></div>
        <div style="position:absolute;left:90px;top:20px;width:90px;height:90px;border-radius:50%;background:#0af;filter:blur(30px)"></div>
        <div style="position:absolute;left:20px;top:80px;width:50px;height:20px;background:#a0f;filter:blur(1px)"></div>"#, 200, 140);
    let mut h: u64 = 0xcbf2_9ce4_8422_2325;
    for y in 0..140 {
        for x in 0..200 {
            for c in px(x, y) {
                h = (h ^ c as u64).wrapping_mul(0x100_0000_01b3);
            }
        }
    }
    assert_eq!(h, 0x4c09_a119_2fed_f580, "digest {h:#018x}");
}

#[test]
fn an_svg_filter_a_css_url_names_paints_and_a_missing_one_leaves_the_box_as_it_is() {
    let (_, px) = shot(r##"<!doctype html><body style="margin:0;background:#fff">
        <svg width="0" height="0" style="position:absolute"><filter id="g"><feColorMatrix type="saturate" values="0"/></filter>
        <filter id="o" x="-50%" y="-50%" width="200%" height="200%"><feOffset dx="10" dy="0"/></filter></svg>
        <div style="height:40px;background:#00f;filter:url(#g)"></div>
        <div style="height:40px;background:#00f;filter:url(#missing)"></div>
        <div style="width:40px;height:40px;background:#0a0;filter:url(#o) grayscale(1)"></div>"##, 120, 120);
    // SVG filters work in linear light: blue's luminance there, 0.0722, is 75 in sRGB (CSS's
    // grayscale(), in sRGB, makes it 18).
    let g = px(60, 20);
    assert!(grey(g) && (74..=76).contains(&g[0]), "{g:?}");
    assert_eq!(px(60, 60), [0, 0, 255]);
    // An SVG filter chained with a CSS function: moved right by 10, then grey.
    assert_eq!(px(5, 100), [255, 255, 255]);
    let moved = px(45, 100);
    assert!(grey(moved) && moved[0] < 200, "{moved:?}");
}

#[test]
fn inline_drawings_paint_their_filters() {
    let (wanted, px) = shot(r##"<!doctype html><body style="margin:0;background:#fff"><svg width="100" height="100" style="display:block">
        <filter id="b" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="6"/></filter>
        <rect x="30" y="30" width="40" height="40" fill="#f00" filter="url(#b)"/></svg>"##, 100, 100);
    assert!(wanted);
    let edge = px(26, 50);
    assert!(edge[0] == 255 && edge[1] > 60 && edge[1] < 250, "{edge:?}");
}

#[test]
fn backdrop_filters_blur_what_lies_under_within_the_rounded_box() {
    let stripes = "repeating-linear-gradient(90deg,#000 0 2px,#fff 2px 4px)";
    let (_, px) = shot(&format!(r#"<!doctype html><body style="margin:0;background:{stripes}">
        <div style="margin:20px;width:80px;height:80px;border-radius:30px;backdrop-filter:blur(4px)"></div>"#), 120, 120);
    // Inside, the stripes are blurred to grey; outside, and in the rounded-off corner, they stay sharp.
    let mid = px(60, 60);
    assert!(mid[0] > 90 && mid[0] < 170, "{mid:?}");
    assert!([px(10, 60)[0], px(11, 60)[0], px(12, 60)[0]].iter().all(|&v| v == 0 || v == 255));
    let corner = [px(21, 21)[0], px(22, 21)[0], px(23, 21)[0], px(24, 21)[0]];
    assert!(corner.iter().all(|&v| v == 0 || v == 255), "{corner:?}");
    // At the box's edge the blur reads the backdrop mirrored, not transparent: no lighter rim.
    let rim = px(60, 21);
    assert!(rim[0] > 90 && rim[0] < 170, "{rim:?}");
}

#[test]
fn pages_without_filters_are_painted_directly() {
    let (wanted, _) = shot(r#"<!doctype html><body><p style="opacity:.5">Hi"#, 50, 50);
    assert!(!wanted);
}

#[test]
fn every_primitive_is_written_as_svg_usvg_reads() {
    use anyrender::filters::*;
    use anyrender::filters::{composite::CompositeOperator, component_transfer::TransferFunction, lighting::LightSource};
    let r = Rect::new(0.0, 0.0, 10.0, 10.0);
    let mut f = Filter::new(r);
    let a = f.add(FilterEffect::Flood(peniko::Color::from_rgba8(1, 2, 3, 128)), FilterInputs::NONE);
    let b = f.add(FilterEffect::blur(2.0), FilterInputs::single(FilterInput::Source(FilterSource::SourceAlpha)));
    f.add(FilterEffect::Composite(CompositeOperator::Arithmetic(composite::ArithmeticCompositeOperator { k1: 0.5, k2: 0.5, k3: 0.0, k4: 0.0 })), FilterInputs::dual(FilterInput::Result(a), FilterInput::Result(b)));
    f.add(FilterEffect::Turbulence(turbulence::TurbulenceFilter { base_frequency_x: 0.1, base_frequency_y: 0.1, num_octaves: 2, seed: 3.0, turbulence_type: turbulence::TurbulenceType::Turbulence, stitch_tiles: false }), FilterInputs::NONE);
    f.add(FilterEffect::ComponentTransfer(component_transfer::ComponentTransferFilter {
        red_function: TransferFunction::Identity, green_function: TransferFunction::Discrete(vec![0.0, 1.0]),
        blue_function: TransferFunction::Linear(component_transfer::LinearTransferFunction { slope: 2.0, intercept: 0.0 }),
        alpha_function: TransferFunction::Gamma(component_transfer::GammaTransferFunction { amplitude: 1.0, exponent: 2.0, offset: 0.0 }),
    }), FilterInputs::NONE);
    f.add(FilterEffect::DiffuseLighting(lighting::DiffuseLightingFilter { surface_scale: 1.0, diffuse_constant: 1.0, kernel_unit_length: 1.0, light_source: LightSource::Distant(lighting::DistantLightSource { azimuth: 45.0, elevation: 30.0 }), lighting_color: peniko::Color::WHITE }), FilterInputs::NONE);
    let (text, images) = svg(&f, 1.0).unwrap();
    assert!(images.is_empty());
    let tree = usvg::Tree::from_str(&text, &usvg::Options::default()).unwrap();
    let usvg::Node::Group(g) = &tree.root().children()[0] else { panic!("{text}") };
    assert_eq!(g.filters()[0].primitives().len(), 6, "{text}");
    // A graph whose output is not its last primitive ends in that output.
    let mut f = Filter::new(r);
    let a = f.add(FilterEffect::blur(1.0), FilterInputs::NONE);
    f.add(FilterEffect::Offset(kurbo::Vec2::new(1.0, 0.0)), FilterInputs::NONE);
    let mut g = f.clone();
    g.add(FilterEffect::Offset(kurbo::Vec2::ZERO), FilterInputs::single(FilterInput::Result(a)));
    assert!(svg(&g, 1.0).unwrap().0.contains(r#"in="n0""#));
}

