//! Tests of util.rs, kept apart from its code so editing them changes no archive key.
use super::*;

#[test]
fn a_frame_round_trips_its_header_and_blobs() {
    let mut w = Writer::default();
    let a = w.place(3);
    let b = w.place(2);
    let bytes = w.finish(&serde_json::json!({ "a": a, "b": b }), [&b"abc"[..], &b"de"[..]].into_iter()).unwrap();
    let f = Frame::parse(&bytes).unwrap();
    assert_eq!(f.header, br#"{"a":[0,3],"b":[3,2]}"#);
    assert_eq!(f.text(a).unwrap(), "abc");
    assert_eq!(f.text(b).unwrap(), "de");
}

#[test]
fn a_large_frame_is_copied_in_place_part_by_part() {
    // Past the size copied on one thread: 40 parts of 1 MB and a few small ones, each byte in its
    // place; parts that are not the ones placed are an error, never a short answer.
    let parts: Vec<Vec<u8>> = (0..43u32).map(|k| vec![k as u8; if k % 10 == 9 { 7 } else { 1 << 20 }]).collect();
    let mut w = Writer::default();
    let places: Vec<Blob> = parts.iter().map(|p| w.place(p.len())).collect();
    let bytes = w.finish(&places, parts.iter().map(Vec::as_slice)).unwrap();
    let f = Frame::parse(&bytes).unwrap();
    for (p, b) in parts.iter().zip(&places) { assert!(f.blob(*b).unwrap() == p.as_slice()); }
    let mut w = Writer::default();
    for p in &parts { w.place(p.len()); }
    assert!(w.finish(&places, parts.iter().skip(1).map(Vec::as_slice)).is_err());
}

#[test]
fn frame_bounds_never_overflow() {
    assert!(Frame::parse(b"short").is_err());
    let mut huge = u64::MAX.to_le_bytes().to_vec();
    huge.extend_from_slice(b"{}");
    assert!(Frame::parse(&huge).is_err());
    let mut ok = 2u64.to_le_bytes().to_vec();
    ok.extend_from_slice(b"{}xy");
    let f = Frame::parse(&ok).unwrap();
    assert_eq!(f.blob([1, 1]).unwrap(), b"y");
    assert!(f.blob([1, u64::MAX]).is_err());
    assert!(f.blob([u64::MAX, 1]).is_err());
    assert!(f.blob([2, 1]).is_err());
    assert!(f.text([0, 2]).is_ok() && Frame::parse(&[2, 0, 0, 0, 0, 0, 0, 0, b'{', b'}', 0xFF]).unwrap().text([0, 1]).is_err());
}

#[test]
fn par_map_keeps_order_and_isolates_a_panic() {
    let items: Vec<u32> = (0..100).collect();
    let out = par_map(&items, |&i| if i == 42 { panic!("boom") } else { i * 2 }, |&i, m| { assert!(m.contains("boom")); i + 1000 });
    assert_eq!(out.len(), 100);
    assert_eq!(out[41], 82);
    assert_eq!(out[42], 1042);
    assert_eq!(out[99], 198);
}
