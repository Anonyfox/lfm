module T = Lfm_office.Theme

type box = { x : float; y : float; w : float; h : float }

type t = {
  theme : T.t;
  body : float;
  small : float;
  head : float;
  cover : float;
  section : float;
  sub : float;
  quote : float;
  table : float;
  notes : float;
  number : float;
  pad : float;
  line : float;
  head_line : float;
  title_box : box;
  bar : box;
  body_box : box;
  left : box;
  right : box;
  cover_title : box;
  cover_sub : box;
  cover_bar : box;
  section_title : box;
  section_sub : box;
  section_bar : box;
  statement : box;
  number_box : box;
}

let width = 960.
let height = 540.
let clamp lo hi v = Float.max lo (Float.min hi v)

(* PowerPoint sets a single line at 1.2 times the size; Keynote and LibreOffice take the font's
   typographic line. The taller is what a slide must hold, so a slide that fits here fits in every
   app; titles are set at 90 %. *)
let typo (f : Lfm_office.Sfnt.face option) =
  match f with Some f when f.typo > 0. -> f.typo | _ -> 1.2

let make (theme : T.t) ~text ~heading =
  let half = T.half in
  let body = half (clamp 20. 26. (theme.base *. 2.2)) in
  let small = half (Float.max 14. (body *. 0.75)) in
  let head = half (clamp (body +. 8.) 40. (body *. theme.ratio *. theme.ratio)) in
  let cover = half (clamp (head +. 8.) 60. (head *. 1.45)) in
  let section = half (cover *. 0.85) in
  let sub = half (body *. 1.1) and quote = half (body *. 1.3) and table = half (body *. 0.8) in
  let pad = 7.2 in
  let line = Float.max 1.2 (typo text) in
  let head_line =
    Float.max 1.2 (typo (match heading with Some _ -> heading | None -> text)) *. 0.9
  in
  let x = 60. and w = 840. in
  let title_box = { x; y = 30.; w; h = Float.fma (2. *. head) head_line (2. *. pad) } in
  let bar = { x = x +. pad; y = title_box.y +. title_box.h +. 4.; w = 44.; h = 4. } in
  let top = title_box.y +. title_box.h +. 22. in
  let body_box = { x; y = top; w; h = height -. 52. -. top } in
  let half_w = (w -. 36.) /. 2. in
  let left = { x; y = top; w = half_w; h = body_box.h } in
  let right = { x = x +. ((w +. 36.) /. 2.); y = top; w = half_w; h = body_box.h } in
  let cover_title =
    { x = 72.; y = 120.; w = 816.; h = Float.fma (3. *. cover) head_line (2. *. pad) }
  in
  let cover_sub =
    {
      x = 72.;
      y = cover_title.y +. cover_title.h +. 12.;
      w = 816.;
      h = Float.fma (2. *. sub) line (2. *. pad);
    }
  in
  let cover_bar = { x = cover_title.x +. pad; y = cover_title.y -. 22.; w = 56.; h = 5. } in
  let section_title =
    { x = 96.; y = 170.; w = 768.; h = Float.fma (2. *. section) head_line (2. *. pad) }
  in
  let section_sub =
    {
      x = 96.;
      y = section_title.y +. section_title.h +. 8.;
      w = 768.;
      h = Float.fma (2. *. sub) line (2. *. pad);
    }
  in
  let section_bar =
    {
      x = section_title.x -. 30.;
      y = section_title.y +. 12.;
      w = 6.;
      h = section_title.h +. section_sub.h -. 24.;
    }
  in
  let statement = { x = 120.; y = top +. 10.; w = 720.; h = body_box.h -. 20. } in
  let number_box = { x = 820.; y = 500.; w = 80.; h = 24. } in
  {
    theme;
    body;
    small;
    head;
    cover;
    section;
    sub;
    quote;
    table;
    notes = 12.;
    number = Float.max 11. (small *. 0.75);
    pad;
    line;
    head_line;
    title_box;
    bar;
    body_box;
    left;
    right;
    cover_title;
    cover_sub;
    cover_bar;
    section_title;
    section_sub;
    section_bar;
    statement;
    number_box;
  }

let indent size = Float.round (size *. 1.15)

let picture d ~px ~py =
  let b = d.body_box in
  if px <= 0 || py <= 0 then b
  else
    let r = float_of_int py /. float_of_int px in
    let w, h = if b.w *. r <= b.h then (b.w, b.w *. r) else (b.h /. r, b.h) in
    { x = b.x +. ((b.w -. w) /. 2.); y = b.y +. ((b.h -. h) /. 2.); w; h }

type notes_page = { page_w : float; page_h : float; image : box; text : box }

let notes_page (p : Lfm_office.Paper.t) =
  let pw = p.width_mm *. 72. /. 25.4 and ph = p.height_mm *. 72. /. 25.4 in
  let m = 54. in
  let iw = pw -. (2. *. m) in
  let image = { x = m; y = m; w = iw; h = iw *. height /. width } in
  let ty = m +. image.h +. 24. in
  { page_w = pw; page_h = ph; image; text = { x = m; y = ty; w = iw; h = ph -. m -. ty } }

let%test "Go's sizes for an 11 pt Look on the base, and an A4 notes page" =
  let t = { T.base with base = 11. } in
  let d = make t ~text:None ~heading:None in
  let a4 = notes_page Lfm_office.Paper.a4 in
  d.body = 24. && d.small = 18. && d.head = 37.5 && d.cover = 54.5 && d.sub = 26.5 && d.quote = 31.
  && d.table = 19.
  && Float.abs (a4.image.w -. 487.28) < 0.01
  && Float.abs (a4.text.y -. 352.09) < 0.01
