module L = Layout

type image = { name : string; jpeg : string }
type plan = { file : string; html : string }

let width = 1500
let height = 1125
let scale = 2.
let max_images = 20
let max_bytes = 1024 * 1024

(* A check mark drawn, not typed: lfm's faces have no ✓, and a character they lack would be drawn
   from the machine's fonts, so the image would differ from one machine to the next. *)
let tick =
  {|<svg class="tick" viewBox="0 0 24 24" width="26" height="26"><path d="M4 12.5l5 5L20 6.5" fill="none" stroke="#1F7A4D" stroke-width="3.2" stroke-linecap="round" stroke-linejoin="round"/></svg>|}

let esc = Lfm_html.Html.escape_text

let doc (pal : Xlsx.palette) body =
  Printf.sprintf
    {|<!doctype html><html><head><meta charset="utf-8"><style>
html,body{margin:0;width:%dpx;height:%dpx;overflow:hidden}
body{display:flex;align-items:center;justify-content:center;font:700 28px/1.3 "lfm sans",Arial,Helvetica,sans-serif;color:#1F2328;background:radial-gradient(circle at 50%% 35%%,#fff 0,%s 80%%)}
.window{background:#fff;border-radius:14px;box-shadow:0 4px 10px rgba(0,0,0,.12),0 24px 60px rgba(0,0,0,.16);overflow:hidden}
.bar{box-sizing:border-box;height:38px;overflow:hidden;display:flex;gap:4px;padding:10px 14px 0;background:#F3F4F6;border-bottom:1px solid #E3E5E8;font:13px/1.2 "lfm sans",Arial,Helvetica,sans-serif;color:#374151}
.bar span{padding:6px 12px;border-radius:6px 6px 0 0;background:#E5E7EB;white-space:nowrap}
.bar span.on{background:#fff;font-weight:700}
.fit{overflow:hidden}
.fit>div{transform-origin:0 0}
.col{display:flex;flex-direction:column;align-items:center;gap:26px}
.cap{font-size:30px;text-align:center}
.head{margin:0;max-width:1380px;text-align:center;line-height:1.12;letter-spacing:-.01em;overflow-wrap:break-word}
.tiles{display:grid;gap:26px}
.tile{background:#fff;border-radius:10px;box-shadow:0 10px 28px rgba(0,0,0,.14);overflow:hidden;display:flex;flex-direction:column}
.tile>.fit{margin:8px auto}
.tile b{margin-top:auto}
.tile b{padding:8px 12px;font-size:18px;border-top:1px solid #E3E5E8}
.works{display:flex;gap:32px;font-size:30px}
.works div{display:flex;align-items:center;gap:12px;background:#fff;border-radius:14px;padding:26px 30px;box-shadow:0 10px 28px rgba(0,0,0,.12);white-space:nowrap}
.small{font-size:24px;font-weight:400;color:#374151}
%s%s</style></head><body>%s</body></html>|}
    width height (Xlsx.mix pal.accent 0.88) Face.linked_css (Preview.css pal) body

(* A grid scaled to fit a box, at most [most], centred in it when [center]: the transform leaves its
   layout box alone, so the frame around it takes the scaled size. *)
let fit ?(center = false) ~w ~h ~most (g : Preview.grid) =
  let s =
    Float.min most
      (Float.min (float_of_int w /. float_of_int g.width) (float_of_int h /. float_of_int g.height))
  in
  Printf.sprintf
    {|<div class="fit" style="width:%dpx;height:%dpx%s"><div style="width:%dpx;height:%dpx;transform:scale(%.4f)">%s</div></div>|}
    (int_of_float (Float.round (float_of_int g.width *. s)))
    (int_of_float (Float.round (float_of_int g.height *. s)))
    (if center then ";margin:auto" else "")
    g.width g.height s g.html

(* The app window around a sheet: its tab bar and grid laid out at their own size, then scaled as one
   to fill the box: up to [most_scale], so a short sheet fills the frame rather than a fifth of it,
   and down to fit a wide one. A long sheet is cut to the rows that stay legible at [legible]: its
   text at least that many times its size, so it reads in a shop's thumbnail. *)
let bar_px = 38
let most_scale = 3.2

let window_sized pal (f : Fill.t) (visible : L.sheet list) (on : L.sheet) ~w ~h ~legible =
  let bar =
    String.concat ""
      (List.map
         (fun (l : L.sheet) ->
           Printf.sprintf "<span%s>%s</span>" (if l == on then {| class="on"|} else "") (esc l.name))
         visible)
  in
  let max_rows =
    max 3 (((int_of_float (float_of_int h /. legible) - bar_px - 1) / Preview.row_px) - 1)
  in
  let g = Preview.sheet ~max_rows pal f on in
  let gh = g.height + bar_px in
  let s =
    Float.min most_scale
      (Float.min (float_of_int w /. float_of_int g.width) (float_of_int h /. float_of_int gh))
  in
  let px x = int_of_float (Float.round (float_of_int x *. s)) in
  ( Printf.sprintf
      {|<div class="window" style="width:%dpx;height:%dpx"><div style="width:%dpx;height:%dpx;transform-origin:0 0;transform:scale(%.4f)"><div class="bar">%s</div>%s</div></div>|}
      (px g.width) (px gh) g.width gh s bar g.html,
    px gh )

let window pal f visible on ~w ~h ~legible = fst (window_sized pal f visible on ~w ~h ~legible)

(* The first image's headline: the product's name, large enough to read in a shop's thumbnail
   (Etsy shows it about 340 px wide, under a quarter of the frame's 1500): 96 px, which is 22 px
   there, while the name fits a line; smaller for a longer name down to 64 px, then more lines; up
   to [headline_grown] when a wide sheet's window leaves the height. Go Bold sets about 0.58 em a
   character. Its font size and height from its length alone, so the window below can take the
   rest before layout. *)
let headline_most = 96.
let headline_least = 64.
let headline_grown = 128.

let headline ?(most = headline_most) title =
  let chars = float_of_int (max 1 (Lfm_base.Utf8.length title)) in
  let fits = 1380. /. (0.58 *. chars) in
  let size = Float.max headline_least (Float.min most fits) in
  let lines = Float.ceil ((size *. 0.58 *. chars /. 1380.) -. 1e-6) in
  (int_of_float size, int_of_float (Float.ceil (lines *. size *. 1.12)))

(* How much of a sheet the example fills: the cells it shows with a value or a label. *)
let filled (f : Fill.t) (l : L.sheet) =
  let rows = Preview.rows f l in
  List.fold_left
    (fun n (c, r) ->
      if r > rows then n
      else
        let sp = L.Cells.find l.cells (c, r) in
        if sp.text <> "" && not sp.input then n + 1
        else match Fill.value f l c r with Value.Blank | Value.Text "" -> n | _ -> n + 1)
    0 l.order

(* The first image, the shop's thumbnail, shows the strongest view: the sheet workbook.json names
   as its cover; else a report with a chart, the answer drawn; else the sheet the example fills
   most; else the last tab. *)
let cover ?(key = "") (f : Fill.t) (visible : L.sheet list) =
  let named = List.find_opt (fun (l : L.sheet) -> key <> "" && l.key = key) visible in
  let charted = List.find_opt (fun (l : L.sheet) -> l.kind = "report" && l.charts <> []) visible in
  let fullest =
    List.fold_left
      (fun best (l : L.sheet) ->
        if l.kind = "guide" then best
        else
          let n = filled f l in
          match best with Some (_, m) when m >= n -> best | _ -> Some (l, n))
      None visible
    |> Option.map fst
  in
  match (named, charted, fullest) with
  | Some l, _, _ | None, Some l, _ | None, None, Some l -> Some l
  | None, None, None -> ( match List.rev visible with l :: _ -> Some l | [] -> None)

let plan ?cover:key ~title ~palette:pal ~formulas ~editions (f : Fill.t) =
  let w = Wording.for_lang f.layout.edition.language in
  let visible = List.filter (fun (l : L.sheet) -> not l.hidden) f.layout.sheets in
  match cover ?key f visible with
  | None -> []
  | Some report ->
      let slug (l : L.sheet) = Lfm_base.Slug.make ~max:40 ~fallback:"sheet" l.name in
      let doc = doc pal in
      (* The product's name above the window, the two centred together: what the thumbnail says
         before a buyer opens the listing. *)
      let first =
        let gap = 44 and room = 1040 in
        let _, tall = headline title in
        let win, wh =
          window_sized pal f visible report ~w:1380 ~h:(room - tall - gap) ~legible:1.6
        in
        (* A wide sheet's window is short: the name takes the height it leaves, on one line. *)
        let size, _ =
          headline
            ~most:
              (Float.max headline_most
                 (Float.min headline_grown (float_of_int (room - gap - wh) /. 1.12)))
            title
        in
        {
          file = "01-" ^ slug report ^ ".jpg";
          html =
            doc
              (Printf.sprintf
                 {|<div class="col" style="gap:%dpx"><h1 class="head" style="font-size:%dpx;color:%s">%s</h1>%s</div>|}
                 gap size pal.heading (esc title) win);
        }
      in
      let shown = List.filteri (fun i _ -> i < 16) visible in
      let n = List.length shown in
      let cols = if n <= 3 then max 1 n else if n = 4 then 2 else if n <= 6 then 3 else 4 in
      let rows = (n + cols - 1) / cols in
      let tile_w = min 680 ((1420 - ((cols - 1) * 26)) / cols) in
      let tile_h = min 470 ((960 - ((rows - 1) * 26)) / rows) in
      let tiles =
        {
          file = "02-tabs.jpg";
          html =
            doc
              (Printf.sprintf
                 {|<div class="col"><div class="cap">%s</div><div class="tiles" style="grid-template-columns:repeat(%d,%dpx);grid-auto-rows:%dpx">%s</div></div>|}
                 (esc (Wording.fill w.tabs (string_of_int (List.length visible))))
                 cols tile_w tile_h
                 (String.concat ""
                    (List.map
                       (fun (l : L.sheet) ->
                         Printf.sprintf {|<div class="tile">%s<b>%s</b></div>|}
                           (fit ~center:true ~w:(tile_w - 16) ~h:(tile_h - 60) ~most:1.
                              (Preview.sheet ~max_rows:16 pal f l))
                           (esc l.name))
                       shown)));
        }
      in
      let each =
        List.filter (fun (l : L.sheet) -> l != report && l.kind <> "guide") visible
        |> List.filteri (fun i _ -> i < max_images - 3)
        |> List.mapi (fun i (l : L.sheet) ->
            {
              file = Printf.sprintf "%02d-%s.jpg" (i + 3) (slug l);
              html =
                doc
                  (Printf.sprintf {|<div class="col">%s<div class="cap">%s</div></div>|}
                     (window pal f visible l ~w:1380 ~h:930 ~legible:1.5)
                     (esc l.name));
            })
      in
      let works =
        {
          file = Printf.sprintf "%02d-works-with.jpg" (List.length each + 3);
          html =
            doc
              (Printf.sprintf
                 {|<div class="col"><div class="cap">%s</div><div class="works"><div>Google Sheets%s</div><div>Excel 2016+%s</div><div>LibreOffice%s</div><div>Numbers (%s)</div></div><div class="cap small">%s<br>%s</div></div>|}
                 (esc w.works_with) tick tick tick (esc w.basic)
                 (esc (Wording.fill w.formulas (string_of_int formulas)))
                 (esc
                    (Wording.fill w.editions
                       (String.concat " \xc2\xb7 "
                          (List.map
                             (fun (e : Workbook.edition) ->
                               String.uppercase_ascii e.key ^ " " ^ e.currency)
                             editions)))));
        }
      in
      (first :: tiles :: each) @ [ works ]

(* ── Painting, each page once per process ── *)

let painted_n = Atomic.make 0
let painted () = Atomic.get painted_n

(* By the page and what paints it: the encoder's identity changes with the native archive. *)
let key html =
  Digest.string
    (String.concat "\x00"
       [
         html;
         Lfm_native.Image.encoder ();
         string_of_int width;
         string_of_int height;
         Printf.sprintf "%g" scale;
         string_of_int max_bytes;
       ])

let base = "https://lfm.invalid/"
let memo : (Digest.t, string) Hashtbl.t = Hashtbl.create 64
let lock = Mutex.create ()

let paint plans =
  let known, missing =
    List.partition_map
      (fun p ->
        let k = key p.html in
        match Mutex.protect lock (fun () -> Hashtbl.find_opt memo k) with
        | Some jpeg -> Left (p.file, jpeg)
        | None -> Right (p, k))
      plans
  in
  let fresh =
    if missing = [] then Ok []
    else
      match
        Lfm_native.Paint.frames
          ~options:
            {
              Lfm_native.Paint.default with
              frames = false;
              full = true;
              scale;
              scripts = false;
              format = `Jpeg;
              limit = max_bytes;
            }
          ~files:(Face.files ~base)
          (List.map
             (fun (p, k) -> ((p.file, k), { Lfm_native.Paint.html = p.html; base; width; height }))
             missing)
      with
      | Error e -> Error e
      | Ok painted -> (
          match
            List.find_map
              (fun (_, r) -> Result.fold ~ok:(fun _ -> None) ~error:Option.some r)
              painted
          with
          | Some e -> Error e
          | None ->
              Ok
                (List.filter_map
                   (fun ((file, k), r) ->
                     match r with
                     | Ok (fr : Lfm_native.Paint.frames) ->
                         Option.map
                           (fun (full : Lfm_native.Paint.full) ->
                             Atomic.incr painted_n;
                             (* Kept for the images of this build; an older workbook's go. *)
                             Mutex.protect lock (fun () ->
                                 if Hashtbl.length memo > 256 then Hashtbl.reset memo;
                                 Hashtbl.replace memo k full.image);
                             (file, full.image))
                           fr.full
                     | Error _ -> None)
                   painted))
  in
  Result.map
    (fun fresh ->
      List.map
        (fun p ->
          let jpeg =
            match List.assoc_opt p.file known with
            | Some j -> j
            | None -> Option.value (List.assoc_opt p.file fresh) ~default:""
          in
          { name = p.file; jpeg })
        plans)
    fresh

(* ── Tests ── *)

let%fixture example () =
  match Option.map Workbook.read (Lfm_base.Fs.read "testdata/budget/workbook.json") with
  | Some (Ok (w, _)) ->
      let ed, _ = Layout.make ~now:46000 w (List.hd w.editions) in
      (w, fst (Fill.fill ed w Workbook.example))
  | _ -> failwith "testdata/budget/workbook.json"

let%fixture plans () =
  let w, f = example () in
  plan ~title:"Paycheck & Monthly Budget" ~palette:(Xlsx.palette "#2F5D50") ~formulas:3126
    ~editions:w.editions f

let%test
    "the images in shop order: the report alone first, every tab, each other tab, what it works \
     with" =
  let ps = plans () in
  List.map (fun p -> p.file) ps
  = [
      "01-dashboard.jpg";
      "02-tabs.jpg";
      "03-settings.jpg";
      "04-categories.jpg";
      "05-log.jpg";
      "06-year.jpg";
      "07-works-with.jpg";
    ]
  &&
  let works = (List.nth ps 6).html in
  List.for_all (Lfm_base.Text.contains works)
    [
      "Google Sheets" ^ tick;
      "Excel 2016+" ^ tick;
      "LibreOffice" ^ tick;
      "Numbers (basic)";
      "3126 formulas";
      "EN USD · DE EUR";
    ]
  && Lfm_base.Text.contains (List.hd ps).html "$3,200.00"
  (* The thumbnail names the product, above its window; no other image carries the headline. *)
  && Lfm_base.Text.contains (List.hd ps).html
       {|font-size:95px;color:#2F5D50">Paycheck &amp; Monthly Budget</h1><div class="window"|}
  && List.for_all (fun p -> not (Lfm_base.Text.contains p.html {|class="head"|})) (List.tl ps)
  (* Drawn from lfm's own faces only: no character a machine's fonts would have to supply. *)
  && List.for_all (fun p -> not (Lfm_base.Text.contains p.html "\xe2\x9c\x93")) ps

(* A workbook like the Codex trial's (2026-12-13): a short report without a chart, the work in two
   tables. Its first image was the three-row report, a fifth of the frame. *)
let%fixture trial ?(cover = "") () =
  let json =
    Printf.sprintf
      {|{"editions": [{"key": "en", "language": "en", "currency": "USD"}], %s
 "sheets": [
  {"key": "start", "name": "Start", "kind": "guide", "lines": ["# Payday", "1. Type the paydays."]},
  {"key": "pay", "name": "Paydays", "kind": "table", "rows": 50, "columns": [
    {"key": "day", "title": "Payday", "type": "date"}, {"key": "a", "title": "Net", "type": "money"},
    {"key": "left", "title": "Left", "type": "money", "formula": "=IF([.day]=\"\",\"\",[.a]-10)"}]},
  {"key": "bills", "name": "Bills", "kind": "table", "rows": 50, "columns": [
    {"key": "due", "title": "Due", "type": "date"}, {"key": "amount", "title": "Amount", "type": "money"}]},
  {"key": "check", "name": "Check", "kind": "report", "widths": [2, 20, 10], "cells": [
    {"at": "B2", "text": "Short", "style": "label"}, {"at": "C2", "name": "short", "type": "number", "formula": "=COUNTIF([pay.left],\"<0\")"}]}],
 "datasets": {"example": {"tables": {
   "pay": [{"day": "2027-01-15", "a": 1150}, {"day": "2027-01-29", "a": 900}, {"day": "2027-02-15", "a": 1000}],
   "bills": [{"due": "2027-01-18", "amount": 350}]}}}}|}
      (if cover = "" then "" else Printf.sprintf {|"cover": "%s",|} cover)
  in
  match Workbook.read json with
  | Ok (w, _) ->
      let ed, _ = Layout.make ~now:46000 w (List.hd w.editions) in
      let f, _ = Fill.fill ed w Workbook.example in
      ( w,
        plan ~cover:w.cover ~title:"Until Payday" ~palette:(Xlsx.palette "") ~formulas:3
          ~editions:w.editions f )
  | Error _ -> failwith "trial workbook"

(* The window's laid-out width and height, from its style. *)
let%fixture window_size html =
  let lead = {|<div class="window" style="width:|} in
  match Lfm_base.Text.find html lead with
  | None -> (0, 0)
  | Some i ->
      Scanf.sscanf
        (String.sub html (i + String.length lead) 40)
        "%dpx;height:%dpx"
        (fun w h -> (w, h))

let%test
    "the first image is the strongest view: a named cover, else a report with a chart, else the \
     sheet the example fills most" =
  let files ps = List.map (fun p -> p.file) ps in
  let _, ps = trial () and w, named = trial ~cover:"check" () in
  w.cover = "check"
  && files ps
     = [ "01-paydays.jpg"; "02-tabs.jpg"; "03-bills.jpg"; "04-check.jpg"; "05-works-with.jpg" ]
  && files named
     = [ "01-check.jpg"; "02-tabs.jpg"; "03-paydays.jpg"; "04-bills.jpg"; "05-works-with.jpg" ]
  && List.hd (files (plans ())) = "01-dashboard.jpg"

let%test
    "the headline reads in a thumbnail: 96 px while the name fits a line, never under 64, more \
     lines past that" =
  headline "Until Payday" = (96, 108)
  && headline "Bis zum Gehalt" = (96, 108)
  && fst (headline "The Complete Biweekly Paycheck Budget") >= 64
  && snd (headline "The Complete Biweekly Paycheck Budget") <= 108
  && headline "Paycheck & Monthly Budget" = (95, 107)
  && headline (String.concat " " (List.init 6 (fun _ -> "Budget"))) = (64, 144)
  && headline (String.concat " " (List.init 12 (fun _ -> "Budget"))) = (64, 216)

let%test "every sheet's window fills its frame, scaled up as well as down" =
  let _, ps = trial ~cover:"check" () in
  List.for_all
    (fun p ->
      if not (Lfm_base.Text.contains p.html {|class="window"|}) then true
      else
        let w, h = window_size p.html in

        (* Two thirds of the frame's width (1380) or height (about 1000) at least, or as large as
           a window grows; never past the frame. *)
        let at_most = Lfm_base.Text.contains p.html (Printf.sprintf "scale(%.4f)" most_scale) in
        (w >= 920 || h >= 700 || at_most) && w <= 1381 && h <= 1011)
    (ps @ plans ())

(* JPEG dimensions from the SOF0 or SOF2 marker. *)
let%fixture jpeg_size s =
  let n = String.length s in
  let rec go i =
    if i + 9 >= n then None
    else if s.[i] = '\xff' && (s.[i + 1] = '\xc0' || s.[i + 1] = '\xc2') then
      Some
        ( (Char.code s.[i + 7] lsl 8) + Char.code s.[i + 8],
          (Char.code s.[i + 5] lsl 8) + Char.code s.[i + 6] )
    else go (i + 1)
  in
  go 2

let%test
    "every image is 3000 × 2250 and under the byte limit; the same plans paint once per process \
     and give the same bytes [budget 1500ms: seven 3000 × 2250 images laid out and painted twice]" =
  let ps = plans () in
  let before = painted () in
  let first = paint ps in
  let again = paint ps in
  let once = painted () - before in
  Mutex.protect lock (fun () -> Hashtbl.reset memo);
  match (first, again, paint ps) with
  | Ok a, Ok b, Ok c ->
      Sys.getenv_opt "LFM_KEEP_PICTURES"
      |> Option.iter (fun d ->
          List.iter (fun i -> Lfm_base.Fs.write_atomic (Filename.concat d i.name) i.jpeg) a);
      List.length a = 7
      && List.for_all
           (fun i -> jpeg_size i.jpeg = Some (3000, 2250) && String.length i.jpeg <= max_bytes)
           a
      && once = 7
      && painted () - before = 14
      && List.map (fun i -> i.jpeg) a = List.map (fun i -> i.jpeg) b
      && List.map (fun i -> i.jpeg) a = List.map (fun i -> i.jpeg) c
  | Error e, _, _ | _, Error e, _ | _, _, Error e ->
      prerr_endline e;
      false
