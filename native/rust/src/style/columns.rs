//! Multi-column layout (blitz_dom's `layout::columns`): every expected box is what Chrome lays out
//! for the same page.

use crate::style::client_rect;

/// Each selector's client rect (x, y, width, height, rounded) on a page laid out at 600 × 400.
fn rects(html: &str, selectors: &[&str]) -> Vec<[i32; 4]> {
    let (rects, _, _) = crate::frames::shot(html, 600, 400, |doc| {
        selectors
            .iter()
            .map(|s| {
                let id = doc.query_selector(s).unwrap().unwrap_or_else(|| panic!("{s}"));
                let r = client_rect(doc, id).unwrap();
                [r[0].round() as i32, r[1].round() as i32, r[2].round() as i32, r[3].round() as i32]
            })
            .collect()
    });
    rects
}

const PAGE: &str = r#"<!doctype html><body style="margin:0"><style>div div{height:50px;background:#00f}</style>"#;

#[test]
fn boxes_balance_across_the_columns() {
    // Six boxes in three columns: two each, the columns as tall as two boxes.
    let html = format!(
        r#"{PAGE}<div id=m style="column-count:3;column-gap:30px;width:600px"><div id=a></div><div></div><div id=c></div><div></div><div id=e></div><div id=f></div></div>"#
    );
    let r = rects(&html, &["#m", "#a", "#c", "#e", "#f"]);
    assert_eq!(r, [[0, 0, 600, 100], [0, 0, 180, 50], [210, 0, 180, 50], [420, 0, 180, 50], [420, 50, 180, 50]]);
}

#[test]
fn margins_at_a_break_are_truncated() {
    // The margin between two boxes falls away where a column ends between them, so the second
    // box starts its column. The columns stay an even share of the flow, margin and all (130px
    // in two), as Chrome balances them.
    let html = format!(
        r#"{PAGE}<div id=m style="column-count:2;column-gap:0;width:600px"><div id=a style="margin-bottom:30px"></div><div id=b></div></div>"#
    );
    assert_eq!(rects(&html, &["#m", "#a", "#b"]), [[0, 0, 600, 65], [0, 0, 300, 50], [300, 0, 300, 50]]);
}

#[test]
fn column_width_picks_the_count_and_rules_paint_in_the_gaps() {
    // 600px holds three columns of at least 180px with a 20px gap: 186.67px each.
    let html = format!(
        r#"{PAGE}<div id=m style="columns:180px;column-gap:20px;width:600px;column-rule:4px solid #f00"><div></div><div id=b></div><div id=c></div></div>"#
    );
    assert_eq!(rects(&html, &["#b", "#c"]), [[207, 0, 187, 50], [413, 0, 187, 50]]);
    let ((), w, rgb) = crate::frames::shot(&html, 600, 100, |_| ());
    let px = |x: u32, y: u32| { let i = 3 * (y * w + x) as usize; [rgb[i], rgb[i + 1], rgb[i + 2]] };
    // Down the middle of each gap, from the columns' top to their bottom.
    assert_eq!(px(197, 25), [255, 0, 0]);
    assert_eq!(px(403, 25), [255, 0, 0]);
    assert_eq!(px(197, 70), [255, 255, 255]);
}

#[test]
fn avoided_and_forced_breaks() {
    // A box that must stay whole moves on to the next column; a forced break starts one.
    let html = format!(
        r#"{PAGE}<div id=m style="column-count:3;column-gap:0;width:600px"><div id=a></div><section id=s style="break-inside:avoid"><div></div><div></div></section><div id=c style="break-before:column"></div></div>"#
    );
    let r = rects(&html, &["#m", "#a", "#s", "#c"]);
    assert_eq!(r, [[0, 0, 600, 100], [0, 0, 200, 50], [200, 0, 200, 100], [400, 0, 200, 50]]);
}

#[test]
fn a_spanner_ends_a_row_of_columns() {
    let html = format!(
        r#"{PAGE}<div id=m style="column-count:2;column-gap:0;width:600px"><div id=a></div><div id=b></div><h2 id=h style="column-span:all;margin:10px 0;height:20px"></h2><div id=c></div><div id=d></div></div>"#
    );
    let r = rects(&html, &["#m", "#a", "#b", "#h", "#c", "#d"]);
    assert_eq!(
        r,
        [[0, 0, 600, 140], [0, 0, 300, 50], [300, 0, 300, 50], [0, 60, 600, 20], [0, 90, 300, 50], [300, 90, 300, 50]]
    );
}

#[test]
fn fill_auto_fills_each_column_to_the_height() {
    let html = format!(
        r#"{PAGE}<div id=m style="column-count:3;column-gap:0;width:600px;height:100px;column-fill:auto"><div></div><div></div><div id=c></div></div>"#
    );
    assert_eq!(rects(&html, &["#m", "#c"]), [[0, 0, 600, 100], [200, 0, 200, 50]]);
}

#[test]
fn a_box_cut_by_a_column_shows_in_both_as_slices() {
    // A bordered box holding four boxes, cut after two: its client rect unites its pieces, each
    // reaching its column's bottom; its sides run down both, its top border shows only in the
    // first and its bottom border only in the second.
    let html = format!(
        r#"{PAGE}<div id=m style="column-count:2;column-gap:0;width:600px"><section id=g style="background:#0f0;border:5px solid #000"><div></div><div id=b></div><div id=c></div><div></div></section></div>"#
    );
    let r = rects(&html, &["#m", "#g", "#b", "#c"]);
    assert_eq!(r, [[0, 0, 600, 105], [0, 0, 600, 105], [5, 55, 290, 50], [305, 0, 290, 50]]);
    let ((), w, rgb) = crate::frames::shot(&html, 600, 120, |_| ());
    let px = |x: u32, y: u32| { let i = 3 * (y * w + x) as usize; [rgb[i], rgb[i + 1], rgb[i + 2]] };
    assert_eq!(px(150, 2), [0, 0, 0], "top border in the first column");
    assert_eq!(px(450, 2), [0, 0, 255], "no top border in the second");
    assert_eq!(px(2, 103), [0, 0, 0], "the left border runs to the first column's bottom");
    assert_eq!(px(302, 2), [0, 0, 0], "and from the second column's top");
    assert_eq!(px(450, 103), [0, 0, 0], "bottom border in the second");
}

#[test]
fn text_runs_and_links_show_in_their_columns() {
    // A paragraph cut across two columns: its later lines, and a link on them, show in the second.
    let words = "word ".repeat(60);
    let html = format!(
        r#"<!doctype html><body style="margin:0;font:16px/20px sans-serif"><div style="column-count:2;column-gap:0;width:600px"><p id=p style="margin:0">{words}<a id=a href="/">end</a></p></div>"#
    );
    let r = rects(&html, &["#p", "#a"]);
    assert_eq!(r[0][0], 0);
    assert_eq!(r[0][2], 600, "the paragraph's pieces span both columns");
    assert!(r[1][0] >= 300, "the link's line is in the second column: {:?}", r[1]);
}
