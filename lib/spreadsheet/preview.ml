module L = Layout

let esc = Lfm_html.Html.escape_text

type grid = { html : string; width : int; height : int }

(* The highlight styles as the file's differential formats colour them: text, and a fill or none. *)
let marks =
  [
    ("good", ("#166534", "#DCFCE7"));
    ("bad", ("#B91C1C", "#FEE2E2"));
    ("warn", ("#92400E", "#FEF3C7"));
    ("muted", ("#6B7280", ""));
  ]

(* Every cell is one row high and its column's width: the size the grid lays out at is known before
   it is laid out, so a listing image can scale it to fit. *)
let row_px = 24
let numbers_px = 36
let col_px chars = int_of_float (Float.round ((chars *. 7.2) +. 10.))

let css (pal : Xlsx.palette) =
  Printf.sprintf
    {|.sheet{position:relative;background:#fff}
.grid{display:grid;grid-auto-rows:%dpx;font:13px/1 Arial,Helvetica,sans-serif;color:%s;background:#fff;border-top:1px solid #E3E5E8;border-left:1px solid #E3E5E8}
.grid>div{box-sizing:border-box;border-right:1px solid #E3E5E8;border-bottom:1px solid #E3E5E8;padding:0 6px;line-height:%dpx;white-space:nowrap;overflow:hidden}
.grid>.hd{background:#F3F4F6;color:#6B7280;text-align:center;font-size:11px;padding:0}
.grid>.money,.grid>.number,.grid>.percent,.grid>.date{text-align:right}
.grid>.title{font-size:18px;font-weight:700;color:%s}
.grid>.heading{background:%s;color:%s;font-weight:700}
.grid>.label{font-weight:700}
.grid>.input{background:%s}
.grid>.note{color:%s;font-style:italic}
.grid>.total{font-weight:700;border-top:2px solid %s}
%s
.chart{position:absolute;box-sizing:border-box;background:#fff;border:1px solid #D1D5DB;padding:8px 10px;font:12px Arial,Helvetica,sans-serif;color:#374151}
.chart b{display:block;font-size:13px;margin-bottom:6px;color:%s}
.chart svg{display:block}
|}
    row_px pal.ink (row_px - 1) pal.accent pal.heading pal.heading_ink pal.input pal.muted
    pal.accent
    (String.concat "\n"
       (List.map
          (fun (name, (ink, fill)) ->
            Printf.sprintf ".grid>.mark-%s{color:%s;%s}" name ink
              (if fill = "" then "" else "background:" ^ fill))
          marks))
    pal.ink

let show (f : Fill.t) (sp : L.spec) v =
  let e = f.layout.edition in
  let language = e.language in
  match v with
  | Value.Blank -> ""
  | Text s -> s
  | Error err -> Value.code err
  | Logical b -> if b then "TRUE" else "FALSE"
  | Array _ -> "#VALUE!"
  | Number n -> (
      match sp.typ with
      | "money" -> Locale.show_money ~language ~currency:e.currency n
      | "percent" -> Locale.show_percent ~language n
      | "date" when n >= 1. && n < float_of_int Serial.last +. 1. ->
          Locale.show_date (Locale.date_format ~language ~currency:e.currency) (truncate n)
      | _ -> Locale.show_general ~language n)

(* The first highlight that holds, as Excel ranks a cell's rules. *)
let mark (f : Fill.t) (l : L.sheet) row v (sp : L.spec) =
  List.find_map
    (fun (m : L.mark) ->
      let holds =
        match m.cond with
        | Some cond -> (
            match Book.eval f.book ~sheet:l.name ~row cond with
            | Value.Logical b -> b
            | Value.Number n -> n <> 0.
            | _ -> false)
        | None -> (
            match v with
            | Value.Number n -> (
                match m.op with
                | "<" -> n < m.value
                | ">" -> n > m.value
                | "<=" -> n <= m.value
                | ">=" -> n >= m.value
                | "=" -> n = m.value
                | _ -> n <> m.value)
            | _ -> false)
      in
      if holds then Some m.mstyle else None)
    sp.marks

let series (f : Fill.t) (l : L.sheet) (ch : L.chart) =
  let read (a : Ast.area) i =
    Book.value f.book (Option.value a.sheet ~default:l.name) a.first.col (a.first.row + i)
  in
  let n = ch.labels.last.row - ch.labels.first.row + 1 in
  List.filter_map
    (fun i ->
      match read ch.values i with
      | Value.Number v when v <> 0. -> Some (Value.to_string (read ch.labels i), v, i)
      | _ -> None)
    (List.init (max 0 n) Fun.id)

let truncate_to n s =
  let chars = Lfm_base.Utf8.length s in
  if chars <= n then s else Lfm_base.Utf8.sub s 0 (n - 1) ^ "\xe2\x80\xa6"

let chart_size (f : Fill.t) (l : L.sheet) (ch : L.chart) =
  let rows = List.length (series f l ch) in
  let w = if ch.width = 0 then 480 else ch.width in
  let h =
    if ch.height <> 0 then ch.height
    else if ch.ctype = "bar" then max 260 (70 + (20 * rows))
    else 300
  in
  (w, h)

(* A chart as SVG: slices in the file's colours (the accent first), bars and lines in the accent. *)
let chart_svg (pal : Xlsx.palette) (f : Fill.t) (l : L.sheet) (ch : L.chart) ~w ~h =
  let pts = series f l ch in
  let b = Buffer.create 1024 in
  let add fmt = Printf.bprintf b fmt in
  let sw = w - 22 and sh = h - 42 in
  add {|<svg viewBox="0 0 %d %d" width="%d" height="%d">|} sw sh sw sh;
  let n = List.length pts in
  (match ch.ctype with
  | ("pie" | "doughnut") when n > 0 ->
      let total = List.fold_left (fun a (_, v, _) -> a +. Float.abs v) 0. pts in
      let r = (float_of_int sh /. 2.) -. 6. in
      let cx = float_of_int sh /. 2. and cy = float_of_int sh /. 2. in
      let a = ref (-.Float.pi /. 2.) in
      List.iter
        (fun (_, v, row) ->
          let da = 2. *. Float.pi *. Float.abs v /. total in
          let color = Xlsx.slice_color pal row in
          if n = 1 then add {|<circle cx="%.1f" cy="%.1f" r="%.1f" fill="%s"/>|} cx cy r color
          else
            add
              {|<path d="M%.1f %.1f L%.1f %.1f A%.1f %.1f 0 %d 1 %.1f %.1f Z" fill="%s" stroke="#fff" stroke-width="1.5"/>|}
              cx cy
              (cx +. (r *. cos !a))
              (cy +. (r *. sin !a))
              r r
              (if da > Float.pi then 1 else 0)
              (cx +. (r *. cos (!a +. da)))
              (cy +. (r *. sin (!a +. da)))
              color;
          a := !a +. da)
        pts;
      if ch.ctype = "doughnut" then
        add {|<circle cx="%.1f" cy="%.1f" r="%.1f" fill="#fff"/>|} cx cy (r *. 0.55);
      List.iteri
        (fun i (label, _, row) ->
          let y = 12 + (i * 18) in
          if y < sh then
            add
              {|<rect x="%d" y="%d" width="10" height="10" fill="%s"/><text x="%d" y="%d" font-size="12" fill="#374151">%s</text>|}
              (sh + 12) (y - 9) (Xlsx.slice_color pal row) (sh + 28) y
              (esc (truncate_to 28 label)))
        pts
  | "bar" when n > 0 ->
      let top = List.fold_left (fun a (_, v, _) -> Float.max a (Float.abs v)) 0. pts in
      let bh = float_of_int (sh - 4) /. float_of_int n in
      List.iteri
        (fun i (label, v, _) ->
          let y = 2. +. (float_of_int i *. bh) in
          add
            {|<text x="0" y="%.1f" font-size="12" fill="#374151">%s</text><rect x="120" y="%.1f" width="%.1f" height="%.1f" fill="%s"/>|}
            (y +. (bh *. 0.65))
            (esc (truncate_to 16 label))
            (y +. (bh *. 0.15))
            (float_of_int (sw - 130) *. Float.abs v /. top)
            (bh *. 0.7) pal.accent)
        pts
  | ("column" | "line") when n > 0 ->
      let top = List.fold_left (fun a (_, v, _) -> Float.max a (Float.abs v)) 0. pts in
      let cw = float_of_int sw /. float_of_int n in
      let base = float_of_int (sh - 20) in
      let line = Buffer.create 256 in
      List.iteri
        (fun i (label, v, _) ->
          let x = float_of_int i *. cw in
          let hh = (base -. 4.) *. Float.abs v /. top in
          if ch.ctype = "line" then
            Printf.bprintf line "%s%.1f,%.1f"
              (if i = 0 then "" else " ")
              (x +. (cw /. 2.))
              (base -. hh)
          else
            add {|<rect x="%.1f" y="%.1f" width="%.1f" height="%.1f" fill="%s"/>|}
              (x +. (cw *. 0.15))
              (base -. hh) (cw *. 0.7) hh pal.accent;
          add {|<text x="%.1f" y="%d" font-size="11" text-anchor="middle" fill="#374151">%s</text>|}
            (x +. (cw /. 2.))
            (sh - 4)
            (esc (truncate_to (max 3 (int_of_float (cw /. 7.))) label)))
        pts;
      add {|<line x1="0" y1="%.1f" x2="%d" y2="%.1f" stroke="#D1D5DB"/>|} base sw base;
      if ch.ctype = "line" then
        add {|<polyline points="%s" fill="none" stroke="%s" stroke-width="3"/>|}
          (Buffer.contents line) pal.accent
  | _ -> ());
  add "</svg>";
  Buffer.contents b

(* The rows a sheet shows: a table's filled rows and three after them, others to their last cell. *)
let rows_of (f : Fill.t) (l : L.sheet) =
  match l.table with
  | Some t ->
      (* Prepared rows hold formulas, whose results show; a row counts as filled by its inputs. *)
      let filled = ref (t.first - 1) in
      for r = t.first to t.last do
        if
          List.exists
            (fun c ->
              match L.Cells.find_opt l.cells (c, r) with
              | Some sp when sp.input -> Fill.value f l c r <> Value.Blank
              | _ -> false)
            (List.init (List.length t.columns) (fun c -> c + 1))
        then filled := r
      done;
      min t.last (!filled + 3)
  | None -> List.fold_left (fun m (_, r) -> max m r) 1 l.order

let sheet ?(max_rows = 60) pal (f : Fill.t) (l : L.sheet) =
  let width c =
    col_px (match List.assoc_opt c l.widths with Some w when w > 0. -> w | _ -> 10.)
  in
  let cols =
    List.fold_left
      (fun m p ->
        let sp = L.Cells.find l.cells p in
        max m (fst p + sp.merge))
      1 l.order
  in
  let rows = min max_rows (rows_of f l) in
  (* Where each chart sits: at its anchor cell, as the file places it. *)
  let x_of c =
    let rec go acc k = if k >= c then acc else go (acc + width k) (k + 1) in
    numbers_px + go 0 1
  in
  let charts =
    List.map
      (fun (ch : L.chart) ->
        let c0, r0 = match L.parse_pos ch.at with Ok p -> p | Error _ -> (1, 1) in
        let w, h = chart_size f l ch in
        (ch, x_of c0, row_px * r0, w, h))
      l.charts
  in
  (* The grid grows under its charts, as an app shows empty cells around them. *)
  let right = List.fold_left (fun m (_, x, _, w, _) -> max m (x + w)) 0 charts in
  let bottom = List.fold_left (fun m (_, _, y, _, h) -> max m (y + h)) 0 charts in
  let cols =
    let rec go c = if x_of (c + 1) >= right + 1 then c else go (c + 1) in
    max cols (go cols)
  in
  let rows = max rows ((bottom + row_px - 1) / row_px) in
  let b = Buffer.create 8192 in
  let add = Buffer.add_string b in
  add
    (Printf.sprintf {|<div class="grid" style="grid-template-columns:%dpx%s">|} numbers_px
       (String.concat "" (List.init cols (fun c -> Printf.sprintf " %dpx" (width (c + 1))))));
  add {|<div class="hd"></div>|};
  for c = 1 to cols do
    add (Printf.sprintf {|<div class="hd">%s</div>|} (Ast.column_name c))
  done;
  let covered = Hashtbl.create 8 in
  for r = 1 to rows do
    add (Printf.sprintf {|<div class="hd">%d</div>|} r);
    for c = 1 to cols do
      if not (Hashtbl.mem covered (c, r)) then
        match L.Cells.find_opt l.cells (c, r) with
        | None -> add "<div></div>"
        | Some sp ->
            let v =
              if sp.text <> "" && not sp.input then Value.Text sp.text else Fill.value f l c r
            in
            let classes =
              (if sp.text = "" && sp.formula = None && not sp.input then []
               else List.filter (( <> ) "") [ sp.style; sp.typ ])
              @ match mark f l r v sp with Some m -> [ "mark-" ^ m ] | None -> []
            in
            let span =
              if sp.merge > 0 then (
                for k = 1 to sp.merge do
                  Hashtbl.replace covered (c + k, r) ()
                done;
                Printf.sprintf {| style="grid-column:span %d"|} (sp.merge + 1))
              else ""
            in
            add
              (Printf.sprintf {|<div%s%s>%s</div>|}
                 (if classes = [] then ""
                  else Printf.sprintf {| class="%s"|} (String.concat " " classes))
                 span
                 (esc (show f sp v)))
    done
  done;
  add "</div>";
  List.iter
    (fun ((ch : L.chart), x, y, w, h) ->
      add
        (Printf.sprintf
           {|<figure class="chart" style="left:%dpx;top:%dpx;width:%dpx;height:%dpx;margin:0"><b>%s</b>%s</figure>|}
           x y w h (esc ch.title) (chart_svg pal f l ch ~w ~h)))
    charts;
  let width = x_of (cols + 1) + 1 and height = (row_px * (rows + 1)) + 1 in
  {
    html =
      Printf.sprintf {|<div class="sheet" style="width:%dpx;height:%dpx">%s</div>|} width height
        (Buffer.contents b);
    width;
    height;
  }

let page ~title pal (f : Fill.t) =
  let e = f.layout.edition in
  let sheets = f.layout.sheets in
  let b = Buffer.create 65536 in
  let add = Buffer.add_string b in
  add
    (Printf.sprintf
       {|<!doctype html><html lang="%s"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><meta name="robots" content="noindex"><title>%s</title><style>
body{margin:0;background:#F8F9FA;font-family:Arial,Helvetica,sans-serif}
nav{position:sticky;top:0;z-index:1;background:#fff;border-bottom:1px solid #E3E5E8;padding:8px 12px;display:flex;gap:4px;flex-wrap:wrap}
nav a{padding:6px 12px;border-radius:6px 6px 0 0;color:#374151;text-decoration:none;font-size:13px;background:#F3F4F6}
nav a.hidden{opacity:.55}
section{display:none;padding:16px;overflow:auto}
section:target{display:block}
section:last-of-type{display:block}
section:target ~ section:last-of-type{display:none}
%s</style></head><body><nav>|}
       (esc e.language) (esc title) (css pal));
  List.iter
    (fun (l : L.sheet) ->
      add
        (Printf.sprintf {|<a href="#%s"%s>%s</a>|} (esc l.key)
           (if l.hidden then {| class="hidden"|} else "")
           (esc l.name)))
    sheets;
  add "</nav>";
  (* The first sheet shows until a tab is picked; :target shows the picked one. *)
  let section (l : L.sheet) =
    add (Printf.sprintf {|<section id="%s">%s</section>|} (esc l.key) (sheet pal f l).html)
  in
  (match sheets with
  | first :: rest ->
      List.iter section rest;
      section first
  | [] -> ());
  add "</body></html>";
  Buffer.contents b

(* ── Tests ── *)

let%fixture budget ?(edition = 0) ?(dataset = Workbook.example) () =
  match Option.map Workbook.read (Lfm_base.Fs.read "testdata/budget/workbook.json") with
  | Some (Ok (w, _)) ->
      let ed, _ = Layout.make ~now:46000 w (List.nth w.editions edition) in
      fst (Fill.fill ed w dataset)
  | _ -> failwith "testdata/budget/workbook.json"

let%fixture sheet_of (f : Fill.t) key = List.find (fun (l : L.sheet) -> l.key = key) f.layout.sheets
let%fixture has s sub = Lfm_base.Text.contains s sub

let%test "a sheet shows column letters, row numbers and values in its edition's formats" =
  let en = budget () and de = budget ~edition:1 () in
  let g = sheet (Xlsx.palette "") en (sheet_of en "dashboard") in
  let gd = sheet (Xlsx.palette "") de (sheet_of de "dashboard") in
  has g.html {|<div class="hd">A</div>|}
  && has g.html {|<div class="hd">12</div>|}
  && has g.html "$3,200.00" && has g.html "10/1/2026"
  && has gd.html "3.200,00 \xe2\x82\xac"
  && has gd.html "01.10.2026" && g.width > 400 && g.height > 300

let%fixture rows_shown html =
  (* Row numbers: the header cells that hold digits only. *)
  List.length
    (List.filter
       (fun s ->
         match Lfm_base.Text.drop_prefix ~prefix:{|div class="hd">|} s with
         | Some t -> t <> "" && String.for_all (fun c -> c >= '0' && c <= '9') t
         | None -> false)
       (String.split_on_char '<' html))

let%test "a table shows its filled rows and three more, never past its prepared rows" =
  let f = budget () and blank = budget ~dataset:Workbook.empty () in
  let log = sheet_of f "log" in
  let seeded =
    match Option.map Workbook.read (Lfm_base.Fs.read "testdata/budget/workbook.json") with
    | Some (Ok (w, _)) ->
        List.length (List.find (fun (s : Workbook.sheet) -> s.key = "log") w.sheets).seed
    | _ -> -1
  in
  rows_shown (sheet (Xlsx.palette "") f log).html = 1 + 19 + 3
  && rows_shown (sheet ~max_rows:10 (Xlsx.palette "") f log).html = 10
  && rows_shown (sheet (Xlsx.palette "") blank (sheet_of blank "log")).html = 1 + seeded + 3

let%test "the first highlight that holds colours a cell, as Excel ranks its rules" =
  let f = budget () in
  let l = sheet_of f "categories" in
  let sp =
    {
      (L.Cells.find l.cells (1, 2)) with
      marks =
        [
          { op = ">"; value = 1.; cond = None; mstyle = "bad" };
          { op = ">="; value = 0.9; cond = None; mstyle = "warn" };
        ];
    }
  in
  mark f l 2 (Value.Number 1.5) sp = Some "bad"
  && mark f l 2 (Value.Number 0.95) sp = Some "warn"
  && mark f l 2 (Value.Number 0.5) sp = None
  && mark f l 2 (Value.Text "x") sp = None
  && has (sheet (Xlsx.palette "") f (sheet_of f "log")).html "mark-good"

let%test "charts are drawn where the file anchors them, the grid grown to hold them" =
  let f = budget () in
  let l = sheet_of f "dashboard" in
  let g = sheet (Xlsx.palette "") f l in
  has g.html {|<figure class="chart"|}
  && has g.html "Spending by category"
  && List.length (series f l (List.hd l.charts)) > 1
  && g.height >= (12 * row_px) + 300

let%test "the preview page holds every tab, and the same edition gives the same bytes" =
  let p = page ~title:"Budget" (Xlsx.palette "#2F5D50") (budget ()) in
  has p {|<a href="#dashboard">Dashboard</a>|}
  && has p {|<section id="start">|}
  && p = page ~title:"Budget" (Xlsx.palette "#2F5D50") (budget ())
