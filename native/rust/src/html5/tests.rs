//! Tests of html5.rs, kept apart from its code so editing them changes no archive key.
use super::*;

/// The stream read back as a compact notation: `<p a="1">…</p>`, text as `"…"`, raw as `r"…"`,
/// comments `<!--…-->`, doctypes `<!name|public|system>`; SVG and MathML names keep a prefix (`svg:`, `math:`).
fn show(bytes: &[u8]) -> String {
    fn str(b: &[u8], p: &mut usize) -> String {
        let n = u32::from_le_bytes(b[*p..*p + 4].try_into().unwrap()) as usize;
        *p += 4;
        let s = String::from_utf8(b[*p..*p + n].to_vec()).unwrap();
        *p += n;
        s
    }
    let mut out = String::new();
    let mut p = 0;
    let mut open: Vec<String> = Vec::new();
    while p < bytes.len() {
        let tag = bytes[p];
        p += 1;
        match tag {
            1 => {
                let ns = bytes[p];
                p += 1 + 4;
                let name = str(bytes, &mut p);
                let name = match ns { 1 => format!("svg:{name}"), 2 => format!("math:{name}"), _ => name };
                let n = u32::from_le_bytes(bytes[p..p + 4].try_into().unwrap());
                p += 4;
                out.push('<');
                out.push_str(&name);
                for _ in 0..n {
                    let k = str(bytes, &mut p);
                    let v = str(bytes, &mut p);
                    out.push_str(&format!(" {k}={v:?}"));
                }
                out.push('>');
                open.push(name);
            }
            2 => { out.push_str(&format!("</{}>", open.pop().unwrap())); }
            3 => { out.push_str(&format!("{:?}", str(bytes, &mut p))); }
            4 => { out.push_str(&format!("r{:?}", str(bytes, &mut p))); }
            5 => { out.push_str(&format!("<!--{}-->", str(bytes, &mut p))); }
            6 => {
                let (name, public, system) = (str(bytes, &mut p), str(bytes, &mut p), str(bytes, &mut p));
                out.push_str(&format!("<!{name}|{public}|{system}>"));
            }
            t => panic!("unknown record {t}"),
        }
    }
    out
}

fn parsed(html: &str) -> String { show(&one(html.as_bytes(), None).tree) }

/// Only what is inside <body>, for the cases about content.
fn body(html: &str) -> String {
    let all = parsed(html);
    let start = all.find("<body>").map(|i| i + 6).unwrap();
    let end = all.rfind("</body>").unwrap();
    all[start..end].to_string()
}

#[test]
fn a_document_gets_its_implied_elements_and_keeps_what_was_written() {
    assert_eq!(
        parsed("<!DOCTYPE html><title>T</title><p class=a>Hi &amp; bye"),
        r#"<!html||><html><head><title>"T"</title></head><body><p class="a">"Hi & bye"</p></body></html>"#
    );
}

#[test]
fn raw_text_stays_as_written_and_only_there() {
    assert_eq!(
        body("<body><script>if (a < b && c) {}</script><style>a>b{}</style><textarea>&lt;x&gt;</textarea><noscript><b>x</b></noscript>"),
        r#"<script>r"if (a < b && c) {}"</script><style>r"a>b{}"</style><textarea>"<x>"</textarea><noscript>r"<b>x</b>"</noscript>"#
    );
}

#[test]
fn browser_repairs_happen_as_in_a_browser() {
    // Foster parenting: text and elements inside a table but outside a cell move before it.
    assert_eq!(body("<table>x<tr><td>1</td></tr></table>"), r#""x"<table><tbody><tr><td>"1"</td></tr></tbody></table>"#);
    // The adoption agency: misnested formatting is split, not lost.
    assert_eq!(body("<b>1<p>2</b>3</p>"), r#"<b>"1"</b><p><b>"2"</b>"3"</p>"#);
    // Adjacent text becomes one node.
    assert_eq!(body("a<!---->b"), r#""a"<!---->"b""#);
    assert!(parsed(r#"<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.0 Strict//EN" "http://www.w3.org/TR/xhtml1/DTD/xhtml1-strict.dtd"><p>"#)
        .starts_with("<!html|-//W3C//DTD XHTML 1.0 Strict//EN|http://www.w3.org/TR/xhtml1/DTD/xhtml1-strict.dtd><html>"));
    assert_eq!(body("a&amp;b"), r#""a&b""#);
}

#[test]
fn foreign_content_keeps_case_namespaces_and_prefixes() {
    assert_eq!(
        body(r##"<svg viewbox="0 0 1 1"><foreignobject><p>x</p></foreignobject><use xlink:href="#a"/></svg><math><mi>x</mi></math>"##),
        r##"<svg:svg viewBox="0 0 1 1"><svg:foreignObject><p>"x"</p></svg:foreignObject><svg:use xlink:href="#a"></svg:use></svg:svg><math:math><math:mi>"x"</math:mi></math:math>"##
    );
}

#[test]
fn a_template_s_children_are_its_contents() {
    assert_eq!(body("<body><template><li>a</li></template>"), r#"<template><li>"a"</li></template>"#);
    // A declarative shadow root stays a template too.
    assert_eq!(body(r#"<div><template shadowrootmode="open"><b>s</b></template></div>"#), r#"<div><template shadowrootmode="open"><b>"s"</b></template></div>"#);
}

#[test]
fn elements_carry_their_lines_and_errors_theirs() {
    let d = one(b"<!DOCTYPE html>\n<p>\n<div>\n</span>", None);
    // html, head, body, p, div: the p on line 2, the div on line 3.
    let lines: Vec<u32> = {
        let b = &d.tree;
        let mut p = 0;
        let mut out = Vec::new();
        while p < b.len() {
            match b[p] {
                1 => {
                    out.push(u32::from_le_bytes(b[p + 2..p + 6].try_into().unwrap()));
                    p += 6;
                    let skip = |p: &mut usize| { let n = u32::from_le_bytes(b[*p..*p + 4].try_into().unwrap()) as usize; *p += 4 + n; };
                    skip(&mut p);
                    let n = u32::from_le_bytes(b[p..p + 4].try_into().unwrap());
                    p += 4;
                    for _ in 0..2 * n { skip(&mut p); }
                }
                2 => p += 1,
                t => {
                    p += 1;
                    for _ in 0..(if t == 6 { 3 } else { 1 }) {
                        let n = u32::from_le_bytes(b[p..p + 4].try_into().unwrap()) as usize;
                        p += 4 + n;
                    }
                }
            }
        }
        out
    };
    assert_eq!(d.elements, 5);
    assert_eq!(&lines[3..], &[2, 3]);
    // The stray </span> is an error on its line.
    assert!(d.errors.iter().any(|e| e.line == 4), "{:?}", d.errors.iter().map(|e| (e.line, &e.message)).collect::<Vec<_>>());
    assert_eq!(d.quirks, "no");
    assert_eq!(one(b"<p>no doctype", None).quirks, "quirks");
}

/// Each element's depth, read record by record (a raw byte scan would count lengths and lines).
fn depths(b: &[u8]) -> Vec<usize> {
    let u32_at = |p: usize| u32::from_le_bytes(b[p..p + 4].try_into().unwrap()) as usize;
    let mut out = Vec::new();
    let (mut p, mut depth) = (0, 0);
    while p < b.len() {
        match b[p] {
            1 => {
                depth += 1;
                out.push(depth);
                p += 6;
                p += 4 + u32_at(p);
                let n = u32_at(p);
                p += 4;
                for _ in 0..2 * n { p += 4 + u32_at(p); }
            }
            2 => { depth -= 1; p += 1; }
            t => {
                p += 1;
                for _ in 0..(if t == 6 { 3 } else { 1 }) { p += 4 + u32_at(p); }
            }
        }
    }
    out
}

#[test]
fn nesting_stops_at_the_browser_limit() {
    let deep = "<div>".repeat(2000);
    let d = one(deep.as_bytes(), None);
    let ds = depths(&d.tree);
    // html (1), body (2), then the divs: none deeper than the limit, none lost.
    assert_eq!(ds.iter().max(), Some(&MAX_DEPTH));
    assert_eq!(d.elements, 2000 + 3);
    assert_eq!(ds.len(), d.elements);
    // Template contents count through their template.
    let t = format!("<body>{}<template>{}", "<div>".repeat(600), "<p>".repeat(10));
    assert_eq!(depths(&one(t.as_bytes(), None).tree).iter().max(), Some(&MAX_DEPTH));
}

#[test]
fn moving_an_ancestor_changes_the_next_insertion_depth() {
    let sink = Sink::new();
    let branch = node(Data::Document);
    sink.append(&sink.document, NodeOrText::AppendNode(branch.clone()));
    let mut parent = branch.clone();
    for _ in 1..MAX_DEPTH {
        let next = node(Data::Document);
        sink.append(&parent, NodeOrText::AppendNode(next.clone()));
        parent = next;
    }
    // At the limit a new child would become a sibling. Detaching the branch
    // makes room for one more level, even though the last node hasn't changed.
    sink.remove_from_parent(&branch);
    let child = node(Data::Document);
    sink.append(&parent, NodeOrText::AppendNode(child.clone()));
    assert!(Rc::ptr_eq(&child.parent().unwrap(), &parent));
    let sibling = node(Data::Document);
    sink.append(&child, NodeOrText::AppendNode(sibling.clone()));
    assert!(Rc::ptr_eq(&sibling.parent().unwrap(), &parent));
}

#[test]
fn the_encoding_is_found_as_browsers_find_it() {
    let enc = |b: &[u8], hint: Option<&str>| decode(b, hint).0.name();
    // A byte-order mark wins over everything.
    assert_eq!(enc(b"\xEF\xBB\xBF<meta charset=latin1>", Some("shift_jis")), "UTF-8");
    assert_eq!(enc(b"\xFF\xFE<\x00p\x00>\x00", None), "UTF-16LE");
    // Then the transport's charset, then the prescan, then UTF-8.
    assert_eq!(enc(b"<meta charset=latin1>", Some("shift_jis")), "Shift_JIS");
    assert_eq!(enc(b"<meta charset=latin1>", None), "windows-1252");
    assert_eq!(enc(b"<p>plain", None), "UTF-8");
    // The prescan reads content= only with the pragma; a comment hides a meta; UTF-16 is UTF-8.
    assert_eq!(enc(br#"<meta http-equiv="Content-Type" content="text/html; charset='koi8-r'">"#, None), "KOI8-R");
    assert_eq!(enc(br#"<meta content="text/html; charset=koi8-r">"#, None), "UTF-8");
    assert_eq!(enc(b"<!-- <meta charset=koi8-r> --><p>", None), "UTF-8");
    assert_eq!(enc(b"<meta charset=utf-16le>", None), "UTF-8");
    assert_eq!(enc(b"<meta charset=x-user-defined>", None), "windows-1252");
    // The first charset decides; an unknown label is a failure, not a pass to the next attribute.
    assert_eq!(enc(br#"<meta charset="nonsense" content="charset=koi8-r" http-equiv=content-type>"#, None), "UTF-8");
    // Attributes in other tags are skipped as a whole, quotes included.
    assert_eq!(enc(br#"<a title="<meta charset=koi8-r>"><meta charset=gbk>"#, None), "GBK");
    // Only the first 1024 bytes are read.
    let late = format!("{}<meta charset=koi8-r>", " ".repeat(1024));
    assert_eq!(enc(late.as_bytes(), None), "UTF-8");
}

#[test]
fn bytes_are_decoded_in_their_encoding_and_invalid_ones_are_marked() {
    let d = one(b"<meta charset=windows-1252><p>caf\xE9", None);
    assert!(show(&d.tree).contains("\"caf\u{e9}\""));
    assert!(!d.malformed);
    let bad = one(b"<p>caf\xE9", None);
    assert!(bad.malformed && show(&bad.tree).contains("caf\u{fffd}"));
}

#[test]
fn a_document_over_the_limit_is_refused_not_parsed() {
    let big = vec![b' '; MAX_BYTES + 1];
    assert!(one(&big, None).error.is_some());
}

#[test]
fn many_documents_in_one_call_answer_in_order() {
    let mut w = Writer::default();
    let docs = ["<p>one", "<p>two", "<p>three"];
    let blobs: Vec<Blob> = docs.iter().map(|d| w.place(d.len())).collect();
    let header = serde_json::json!({ "docs": blobs.iter().map(|b| serde_json::json!({ "code_blob": b, "charset": null })).collect::<Vec<_>>() });
    let req = w.finish(&header, docs.iter().map(|d| d.as_bytes())).unwrap();
    let answer = parse(&Frame::parse(&req).unwrap()).unwrap();
    let f = Frame::parse(&answer).unwrap();
    let h: serde_json::Value = serde_json::from_slice(f.header).unwrap();
    let texts: Vec<String> = h["docs"].as_array().unwrap().iter().map(|d| {
        let b = d["tree_blob"].as_array().unwrap();
        show(f.blob([b[0].as_u64().unwrap(), b[1].as_u64().unwrap()]).unwrap())
    }).collect();
    assert!(texts[0].contains("\"one\"") && texts[1].contains("\"two\"") && texts[2].contains("\"three\""));
}
