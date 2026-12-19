//! Subgrids (Taffy's `compute::grid::subgrid`): every expected box is what Chrome lays out for the
//! same page.

use crate::style::client_rect;

/// Each selector's client rect (x, y, width, height, rounded) on a page laid out at 600 × 400.
fn rects(html: &str, selectors: &[&str]) -> Vec<[i32; 4]> {
    let (rects, _, _) = crate::frames::shot(html, 600, 400, |doc| {
        selectors
            .iter()
            .map(|s| {
                let id = doc
                    .query_selector(s)
                    .unwrap()
                    .unwrap_or_else(|| panic!("{s}"));
                let r = client_rect(doc, id).unwrap();
                [
                    r[0].round() as i32,
                    r[1].round() as i32,
                    r[2].round() as i32,
                    r[3].round() as i32,
                ]
            })
            .collect()
    });
    rects
}

const PAGE: &str = r#"<!doctype html><body style="margin:0;font:16px/20px Arial">"#;

#[test]
fn cards_share_the_rows_their_parts_need() {
    // Three cards, each a subgrid of three rows: every card's heading, body and footer start on
    // the same line, each row as tall as its tallest part, the cards' border and padding taken
    // at their first and last rows.
    let html = format!(
        r#"{PAGE}<style>.g{{display:grid;grid-template-columns:repeat(3,150px);gap:10px;width:600px}}.c{{display:grid;grid-row:span 3;grid-template-rows:subgrid;border:2px solid #000;padding:3px}}</style><div class=g id=g><div class=c id=c1><div id=a1 style="height:20px"></div><div id=b1 style="height:30px"></div><div id=d1 style="height:10px"></div></div><div class=c id=c2><div id=a2 style="height:40px"></div><div id=b2 style="height:10px"></div><div id=d2 style="height:10px"></div></div><div class=c id=c3><div id=a3 style="height:10px"></div><div id=b3 style="height:50px"></div><div id=d3 style="height:20px"></div></div></div>"#
    );
    let r = rects(
        &html,
        &["#g", "#c1", "#a1", "#b1", "#d1", "#c3", "#b3", "#d3"],
    );
    assert_eq!(
        r,
        [
            [0, 0, 600, 140],
            [0, 0, 150, 140],
            [5, 5, 140, 20],
            [5, 55, 140, 30],
            [5, 115, 140, 10],
            [320, 0, 150, 140],
            [325, 55, 140, 50],
            [325, 115, 140, 20]
        ]
    );
}

#[test]
fn a_form_lines_its_labels_up_across_rows() {
    // Each row subgrids the form's columns: the label column is as wide as the widest label of
    // any row, and a field placed by the parent's line name lands in the parent's column.
    let html = format!(
        r#"{PAGE}<style>.f{{display:grid;grid-template-columns:[label] auto [field] 1fr;column-gap:10px;row-gap:4px;width:400px}}.r{{display:grid;grid-column:1/-1;grid-template-columns:subgrid;padding:0 6px}}.r span{{height:10px}}</style><div class=f id=f><div class=r id=r1><span id=l1 style="width:60px"></span><span id=i1></span></div><div class=r id=r2><span id=l2 style="width:120px"></span><span id=i2></span></div><div class=r id=r3><span id=l3 style="width:30px;grid-column:field"></span></div></div>"#
    );
    let r = rects(&html, &["#f", "#r1", "#l1", "#i1", "#l2", "#i2", "#l3"]);
    assert_eq!(
        r,
        [
            [0, 0, 400, 38],
            [0, 0, 400, 10],
            [6, 0, 60, 10],
            [136, 0, 258, 10],
            [6, 14, 120, 10],
            [136, 14, 258, 10],
            [136, 28, 30, 10]
        ]
    );
}

#[test]
fn a_subgrid_sees_its_parents_line_names() {
    let html = format!(
        r#"{PAGE}<style>.p{{display:grid;grid-template-columns:[full-start] 1fr [content-start] 200px [content-end] 1fr [full-end];width:600px}}.s{{display:grid;grid-column:full;grid-template-columns:subgrid}}</style><div class=p id=p><div class=s id=s><div id=x style="grid-column:content;height:20px"></div><div id=y style="grid-column:full-start/content-end;height:20px"></div></div></div>"#
    );
    assert_eq!(
        rects(&html, &["#s", "#x", "#y"]),
        [[0, 0, 600, 40], [200, 0, 200, 20], [0, 20, 400, 20]]
    );
}

#[test]
fn a_subgrids_own_gap_takes_half_from_each_side() {
    // The parent's 20px gutters widen to the subgrid's 40px, each track beside one giving 10px.
    let html = format!(
        r#"{PAGE}<style>.p{{display:grid;grid-template-columns:repeat(3,100px);column-gap:20px;width:600px}}.s{{display:grid;grid-column:1/-1;grid-template-columns:subgrid;column-gap:40px}}.s div{{height:10px}}</style><div class=p id=p><div class=s id=s><div id=a></div><div id=b></div><div id=c></div></div></div>"#
    );
    assert_eq!(
        rects(&html, &["#s", "#a", "#b", "#c"]),
        [
            [0, 0, 340, 10],
            [0, 0, 90, 10],
            [130, 0, 80, 10],
            [250, 0, 90, 10]
        ]
    );
}

#[test]
fn a_subgrid_placed_automatically_spans_one_track_and_clamps_its_items() {
    // Named lines do not widen an auto-placed subgrid (as in Chrome); an item placed past its
    // last line is clamped into its last track, in a row of its own.
    let html = format!(
        r#"{PAGE}<style>.p{{display:grid;grid-template-columns:repeat(4,100px);width:600px}}.s{{display:grid;grid-template-columns:subgrid [a] [b] [c]}}.s div{{height:10px}}</style><div class=p id=p><div class=s id=s><div id=a></div><div id=b style="grid-column:b"></div></div><div id=n style="height:10px"></div></div>"#
    );
    assert_eq!(
        rects(&html, &["#s", "#a", "#b", "#n"]),
        [
            [0, 0, 100, 20],
            [0, 0, 100, 10],
            [0, 10, 100, 10],
            [100, 0, 100, 10]
        ]
    );
}

#[test]
fn nested_subgrids_pass_their_items_up() {
    // The innermost items size the outer grid's columns, with both subgrids' padding and border
    // at the edges they share.
    let html = format!(
        r#"{PAGE}<style>.p{{display:grid;grid-template-columns:auto auto;column-gap:10px;width:max-content}}.s{{display:grid;grid-column:1/-1;grid-template-columns:subgrid;padding-left:7px;border-right:3px solid}}.s div{{height:10px}}</style><div class=p id=p><div class=s id=s><div class=s id=t><div id=a style="width:50px"></div><div id=b style="width:80px"></div></div></div></div>"#
    );
    assert_eq!(
        rects(&html, &["#p", "#s", "#t", "#a", "#b"]),
        [
            [0, 0, 160, 10],
            [0, 0, 160, 10],
            [7, 0, 150, 10],
            [14, 0, 50, 10],
            [74, 0, 80, 10]
        ]
    );
}

#[test]
fn rows_past_a_subgrids_span_clamp_into_its_last_row() {
    let html = format!(
        r#"{PAGE}<style>.p{{display:grid;grid-template-rows:repeat(3,auto);grid-template-columns:200px 200px;width:600px}}.s{{display:grid;grid-row:1/-1;grid-template-rows:subgrid}}.s div{{height:10px}}</style><div class=p id=p><div class=s id=s><div id=a></div><div id=b style="height:20px"></div><div id=c></div><div id=d style="height:30px"></div></div><div id=o style="grid-row:3;height:5px"></div></div>"#
    );
    assert_eq!(
        rects(&html, &["#p", "#s", "#a", "#b", "#c", "#d", "#o"]),
        [
            [0, 0, 600, 60],
            [0, 0, 200, 60],
            [0, 0, 200, 10],
            [0, 10, 200, 20],
            [0, 30, 200, 10],
            [0, 30, 200, 30],
            [200, 30, 200, 5]
        ]
    );
}

#[test]
fn text_beside_a_cards_icon_is_measured_in_its_own_column() {
    // The card's text sits in its narrower second column, where its two 90px boxes take two
    // lines: the shared row is that tall, not the one line they take across the card's width.
    let pair = r#"<span style="display:inline-block;width:90px;height:10px"></span>"#.repeat(2);
    let html = format!(
        r#"{PAGE}<style>.g{{display:grid;grid-template-columns:200px 200px;gap:10px;width:600px}}.c{{display:grid;grid-template-columns:40px 1fr;grid-row:span 2;grid-template-rows:subgrid}}</style><div class=g id=g><div class=c id=c1><i id=i1 style="height:10px"></i><p id=t1 style="margin:0">{pair}</p><b id=f1 style="grid-column:1/-1;height:10px"></b></div><div class=c id=c2><i id=i2 style="height:10px"></i><p id=t2 style="margin:0">x</p><b id=f2 style="grid-column:1/-1;height:10px"></b></div></div>"#
    );
    assert_eq!(
        rects(&html, &["#g", "#t1", "#f1", "#t2", "#f2"]),
        [
            [0, 0, 600, 60],
            [40, 0, 160, 40],
            [0, 50, 200, 10],
            [250, 0, 160, 40],
            [210, 50, 200, 10]
        ]
    );
}

#[test]
fn a_subgrid_in_both_axes_sizes_rows_and_columns() {
    let html = format!(
        r#"{PAGE}<style>.p{{display:grid;grid-template-columns:auto 100px auto;grid-template-rows:auto auto;gap:6px;width:max-content}}.s{{display:grid;grid-column:1/3;grid-row:1/3;grid-template:subgrid/subgrid;border:4px solid}}</style><div class=p id=p><div class=s id=s><div id=a style="width:70px;height:30px"></div><div id=b style="height:10px"></div><div id=c style="grid-column:1/-1;height:15px"></div></div><div id=d style="width:40px;height:5px"></div></div>"#
    );
    assert_eq!(
        rects(&html, &["#p", "#s", "#a", "#b", "#c", "#d"]),
        [
            [0, 0, 226, 59],
            [0, 0, 180, 59],
            [4, 4, 70, 30],
            [80, 4, 96, 10],
            [4, 40, 172, 15],
            [186, 0, 40, 5]
        ]
    );
}

#[test]
fn a_subgrid_follows_its_parents_spread_tracks() {
    // `justify-content: space-between` widens the parent's gutters; the subgrid's lines follow.
    let html = format!(
        r#"{PAGE}<style>.p{{display:grid;grid-template-columns:repeat(3,100px);justify-content:space-between;width:500px}}.s{{display:grid;grid-column:1/-1;grid-template-columns:subgrid}}.s div{{height:10px}}</style><div class=p id=p><div class=s id=s><div id=a></div><div id=b></div><div id=c></div></div></div>"#
    );
    assert_eq!(
        rects(&html, &["#s", "#a", "#b", "#c"]),
        [
            [0, 0, 500, 10],
            [0, 0, 100, 10],
            [200, 0, 100, 10],
            [400, 0, 100, 10]
        ]
    );
}

#[test]
fn without_a_grid_parent_subgrid_is_none() {
    // Absolutely positioned, or in a flex container, a `subgrid` grid has no tracks of its own:
    // its items stack in one column.
    let html = format!(
        r#"{PAGE}<style>.p{{display:grid;grid-template-columns:100px 200px;position:relative;width:600px}}.s{{display:grid;grid-template-columns:subgrid}}.s div{{height:10px}}</style><div class=p id=p><div class=s id=s style="position:absolute;top:50px;left:0;width:300px"><div id=a></div><div id=b></div></div><div style="height:20px"></div></div><div style="display:flex"><div class=s id=t style="width:300px"><div id=c></div><div id=e></div></div></div>"#
    );
    assert_eq!(
        rects(&html, &["#s", "#a", "#b", "#t", "#c", "#e"]),
        [
            [0, 50, 300, 20],
            [0, 50, 300, 10],
            [0, 60, 300, 10],
            [0, 20, 300, 20],
            [0, 20, 300, 10],
            [0, 30, 300, 10]
        ]
    );
}
