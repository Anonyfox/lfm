fn shot(html: &str, w: u32, h: u32) -> impl Fn(u32, u32) -> [u8; 3] + use<> {
    let ((), pw, rgb) = crate::frames::shot(html, w, h, |_| ());
    move |x: u32, y: u32| { let i = 3 * (y * pw + x) as usize; [rgb[i], rgb[i + 1], rgb[i + 2]] }
}

fn blue(p: [u8; 3]) -> bool { p[2] > 200 && p[0] < 60 && p[1] < 60 }

/// How far down column `x` the colour reaches: its blue run's height.
fn column(px: &impl Fn(u32, u32) -> [u8; 3], x: u32, h: u32) -> u32 { (0..h).filter(|&y| blue(px(x, y))).count() as u32 }

#[test]
fn a_perspective_paints_the_near_side_taller() {
    // Turned away on its right side, under its parent's perspective: the left edge comes nearer
    // and paints taller, the right edge recedes and paints shorter.
    let px = shot(r#"<!doctype html><body style="margin:0;background:#fff">
        <div style="perspective:300px;padding:40px">
        <div style="width:200px;height:100px;background:#00f;transform:rotateY(40deg)"></div></div>"#, 300, 200);
    let (l, r) = ((0..300).find(|&x| blue(px(x, 90))).unwrap(), (0..300).rev().find(|&x| blue(px(x, 90))).unwrap());
    let (near, far) = (column(&px, l + 2, 200), column(&px, r - 2, 200));
    assert!(near > 110 && far < 90, "near {near} far {far}");
    // Narrower than the box, as its turn foreshortens it.
    assert!(r - l < 180, "{l}..{r}");
}

#[test]
fn perspective_as_a_function_and_without_one_flattens() {
    let px = shot(r#"<!doctype html><body style="margin:0;background:#fff">
        <div style="margin:40px;width:200px;height:100px;background:#00f;transform:perspective(300px) rotateY(40deg)"></div>"#, 300, 200);
    let (l, r) = ((0..300).find(|&x| blue(px(x, 90))).unwrap(), (0..300).rev().find(|&x| blue(px(x, 90))).unwrap());
    assert!(column(&px, l + 2, 200) > column(&px, r - 2, 200) + 20);
    // Without a perspective, a turn only narrows: both edges as tall.
    let px = shot(r#"<!doctype html><body style="margin:0;background:#fff">
        <div style="margin:40px;width:200px;height:100px;background:#00f;transform:rotateY(60deg)"></div>"#, 300, 200);
    let (l, r) = ((0..300).find(|&x| blue(px(x, 90))).unwrap(), (0..300).rev().find(|&x| blue(px(x, 90))).unwrap());
    assert_eq!(column(&px, l + 1, 200), column(&px, r - 1, 200));
    assert!((95..=105).contains(&(r - l)), "{l}..{r}");
}

#[test]
fn a_card_turned_shows_its_back_face_and_hides_its_front() {
    // A flip card turned over: the front faces away and is hidden, the back faces the viewer.
    let card = |turn: &str| shot(&format!(r#"<!doctype html><body style="margin:0;background:#fff">
        <div style="perspective:600px;margin:20px;width:160px;height:100px">
        <div style="position:relative;width:160px;height:100px;transform-style:preserve-3d;transform:rotateY({turn})">
        <div style="position:absolute;inset:0;background:#00f;backface-visibility:hidden"></div>
        <div style="position:absolute;inset:0;background:#f00;backface-visibility:hidden;transform:rotateY(180deg)"></div>
        </div></div>"#), 200, 140);
    assert!(blue(card("0deg")(100, 70)));
    let turned = card("180deg")(100, 70);
    assert!(turned[0] > 200 && turned[2] < 60, "{turned:?}");
}

#[test]
fn a_preserved_space_sorts_planes_by_depth() {
    // The blue plane comes nearer than the red one painted after it: blue shows on top.
    let px = shot(r#"<!doctype html><body style="margin:0;background:#fff">
        <div style="perspective:800px;margin:20px">
        <div style="position:relative;height:100px;transform-style:preserve-3d">
        <div style="position:absolute;left:0;top:0;width:100px;height:100px;background:#00f;transform:translateZ(50px)"></div>
        <div style="position:absolute;left:40px;top:0;width:100px;height:100px;background:#f00"></div>
        </div></div>"#, 220, 140);
    assert!(blue(px(110, 70)), "{:?}", px(110, 70));
}
