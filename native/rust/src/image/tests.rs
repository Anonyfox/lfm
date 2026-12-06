//! Tests of image.rs, kept apart from its code so editing them changes no archive key.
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

#[test]
fn svg_is_known_by_its_start_and_the_head_only_suggests_it() {
    assert!(is_svg(b"\xEF\xBB\xBF  <svg xmlns='x'/>"));
    assert!(is_svg(b"<?xml version='1.0'?>\n<!-- c -->\n<svg/>"));
    assert!(!is_svg(b"<?xml version='1.0'?><html/>"));
    assert!(!is_svg(b"\x89PNG\r\n"));
    assert!(may_be_svg(b"<?xml version='1.0'?>"));
    assert!(!may_be_svg(b"GIF89a"));
}

#[test]
fn a_profile_that_maps_colours_to_themselves_changes_nothing() {
    let srgb = moxcms::ColorProfile::new_srgb().encode().unwrap();
    let px: Vec<u8> = (0..=255u8).flat_map(|v| [v, 255 - v, v / 3, 255]).collect();
    let mut a = px.clone();
    to_srgb(&mut a, &srgb);
    assert_eq!(a, px);
    let mut b = px.clone();
    to_srgb(&mut b, b"not a profile");
    assert_eq!(b, px);
}

#[test]
fn place_centres_and_blends_onto_its_canvas() {
    // A 1×1 half-transparent red pixel on a 3×3 white canvas: the centre blends, the rest stays.
    let c = place(&[255, 0, 0, 128], 1, 1, 3, 3, [255, 255, 255, 255]);
    assert_eq!(c.len(), 36);
    assert_eq!(&c[16..20], &[255, 127, 127, 255]);
    assert_eq!(&c[0..4], &[255, 255, 255, 255]);
    // On a transparent canvas the pixel is copied as it is.
    let t = place(&[1, 2, 3, 4], 1, 1, 3, 1, [0, 0, 0, 0]);
    assert_eq!(t, vec![0, 0, 0, 0, 1, 2, 3, 4, 0, 0, 0, 0]);
}
