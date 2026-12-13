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
.bar{display:flex;gap:4px;padding:10px 14px 0;background:#F3F4F6;border-bottom:1px solid #E3E5E8;font:13px/1.2 "lfm sans",Arial,Helvetica,sans-serif;color:#374151}
.bar span{padding:6px 12px;border-radius:6px 6px 0 0;background:#E5E7EB;white-space:nowrap}
.bar span.on{background:#fff;font-weight:700}
.fit{overflow:hidden}
.fit>div{transform-origin:0 0}
.col{display:flex;flex-direction:column;align-items:center;gap:26px}
.cap{font-size:30px;text-align:center}
.tiles{display:grid;gap:26px}
.tile{background:#fff;border-radius:10px;box-shadow:0 10px 28px rgba(0,0,0,.14);overflow:hidden;display:flex;flex-direction:column}
.tile .fit{flex:1;padding:8px}
.tile b{padding:8px 12px;font-size:18px;border-top:1px solid #E3E5E8}
.works{display:flex;gap:32px;font-size:30px}
.works div{display:flex;align-items:center;gap:12px;background:#fff;border-radius:14px;padding:26px 30px;box-shadow:0 10px 28px rgba(0,0,0,.12);white-space:nowrap}
.small{font-size:24px;font-weight:400;color:#374151}
%s%s</style></head><body>%s</body></html>|}
    width height (Xlsx.mix pal.accent 0.88) Face.linked_css (Preview.css pal) body

(* A grid scaled to fit a box, at most [most]: the transform leaves its layout box alone, so the
   frame around it takes the scaled size. *)
let fit ~w ~h ~most (g : Preview.grid) =
  let s =
    Float.min most
      (Float.min (float_of_int w /. float_of_int g.width) (float_of_int h /. float_of_int g.height))
  in
  Printf.sprintf
    {|<div class="fit" style="width:%dpx;height:%dpx"><div style="width:%dpx;height:%dpx;transform:scale(%.4f)">%s</div></div>|}
    (int_of_float (Float.round (float_of_int g.width *. s)))
    (int_of_float (Float.round (float_of_int g.height *. s)))
    g.width g.height s g.html

let window pal (f : Fill.t) (visible : L.sheet list) (on : L.sheet) ~h ~most =
  let bar =
    String.concat ""
      (List.map
         (fun (l : L.sheet) ->
           Printf.sprintf "<span%s>%s</span>" (if l == on then {| class="on"|} else "") (esc l.name))
         visible)
  in
  Printf.sprintf {|<div class="window"><div class="bar">%s</div>%s</div>|} bar
    (fit ~w:1380 ~h ~most (Preview.sheet ~max_rows:30 pal f on))

let plan ~palette:pal ~formulas ~editions (f : Fill.t) =
  let w = Wording.for_lang f.layout.edition.language in
  let visible = List.filter (fun (l : L.sheet) -> not l.hidden) f.layout.sheets in
  let report =
    match List.find_opt (fun (l : L.sheet) -> l.kind = "report") visible with
    | Some l -> Some l
    | None -> ( match List.rev visible with l :: _ -> Some l | [] -> None)
  in
  match report with
  | None -> []
  | Some report ->
      let slug (l : L.sheet) = Lfm_base.Slug.make ~max:40 ~fallback:"sheet" l.name in
      let doc = doc pal in
      let first =
        {
          file = "01-" ^ slug report ^ ".jpg";
          html = doc (window pal f visible report ~h:1000 ~most:1.15);
        }
      in
      let shown = List.filteri (fun i _ -> i < 16) visible in
      let n = List.length shown in
      let cols = if n <= 3 then max 1 n else if n <= 6 then 3 else 4 in
      let rows = (n + cols - 1) / cols in
      let tile_w = min 420 ((1400 - ((cols - 1) * 26)) / cols) in
      let tile_h = min 270 ((930 - ((rows - 1) * 26)) / rows) in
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
                           (fit ~w:(tile_w - 16) ~h:100000 ~most:0.42
                              (Preview.sheet ~max_rows:20 pal f l))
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
                     (window pal f visible l ~h:900 ~most:1.)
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
          ~files:(Lazy.force (Face.files ~base))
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
  plan ~palette:(Xlsx.palette "#2F5D50") ~formulas:3126 ~editions:w.editions f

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
  (* Drawn from lfm's own faces only: no character a machine's fonts would have to supply. *)
  && List.for_all (fun p -> not (Lfm_base.Text.contains p.html "\xe2\x9c\x93")) ps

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
