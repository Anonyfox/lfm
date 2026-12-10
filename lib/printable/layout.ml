module S = Lfm_native.Style
module Dom = Lfm_check.Dom
module C = Lfm_palette.Color
open Lfm_base

let origin = "https://printable.lfm/"
let px_per_mm = 96. /. 25.4

type laid = { edition : Build.edition; doc : S.doc; dom : Dom.t; sections : int array }

(* ── Files ── *)

let skipped rel =
  rel = Build.file || rel = "listing.md"
  || String.starts_with ~prefix:"data/" rel
  || Filename.check_suffix rel ".html"

let files ~dir ~components =
  let under root prefix keep =
    List.filter_map
      (fun rel ->
        if not (keep rel) then None
        else
          let path = Filename.concat root rel in
          Option.map (fun data -> ({ S.url = origin ^ prefix ^ rel; data }, path)) (Fs.read path))
      (Fs.files_under root)
  in
  under dir "" (fun rel -> not (skipped rel))
  @ List.concat_map
      (fun (c : Lfm_tmpl.Component.t) ->
        under (Filename.dirname c.file)
          ("_shared/" ^ c.name ^ "/")
          (fun rel -> not (Filename.check_suffix rel ".html")))
      components

(* ── Layout ── *)

let props =
  [
    "font-size"; "font-family"; "visibility"; "color"; "background-color"; "opacity"; "font-weight";
    "border-top-width"; "border-right-width"; "border-bottom-width"; "border-left-width";
    "border-top-style"; "border-right-style"; "border-bottom-style"; "border-left-style";
    "border-top-color"; "border-right-color"; "border-bottom-color"; "border-left-color";
  ]
[@@ocamlformat "disable"]

let p_font_size = 0
and p_font_family = 1
and p_visibility = 2
and p_color = 3
and p_background = 4
and p_opacity = 5
and p_weight = 6
and p_border_width = 7
and p_border_style = 11
and p_border_color = 15

let lay_out ?(par = Lfm_par.sequential) ~files editions =
  (* Editions of one paper lay out together; each paper is one call. *)
  let by_paper =
    List.fold_left
      (fun acc (e : Build.edition) ->
        let k = e.edition.paper.key in
        match List.assoc_opt k acc with
        | Some l -> (k, e :: l) :: List.remove_assoc k acc
        | None -> (k, [ e ]) :: acc)
      [] editions
  in
  let laid =
    List.concat_map
      (fun (_, es) ->
        let es = List.rev es in
        let p = (List.hd es).Build.edition.paper in
        let size =
          ( int_of_float (Float.ceil (p.width *. px_per_mm)),
            int_of_float (Float.ceil (p.height *. px_per_mm)) )
        in
        match
          S.compute ~par ~files:(List.map fst files) ~print:size ~props
            (List.map
               (fun (e : Build.edition) ->
                 (e, { S.html = Html.to_string e.document; base = origin; sheets = [] }))
               es)
        with
        | Error e -> [ Error e ]
        | Ok docs ->
            List.map
              (fun ((e : Build.edition), r) ->
                Result.bind r (fun doc ->
                    let tree = Dom.build e.document in
                    let aligned =
                      Dom.length tree = S.elements doc
                      && List.for_all
                           (fun i -> Dom.name tree i = S.name doc i)
                           (List.init (Dom.length tree) Fun.id)
                    in
                    if not aligned then Error "the laid-out document differs from the rendered one"
                    else
                      let body =
                        List.find
                          (fun i -> Dom.name tree i = "body")
                          (List.init (Dom.length tree) Fun.id)
                      in
                      let sections =
                        List.filter
                          (fun i -> Dom.parent tree i = body && Dom.name tree i = "section")
                          (List.init (Dom.length tree) Fun.id)
                      in
                      Ok { edition = e; doc; dom = tree; sections = Array.of_list sections }))
              docs)
      (List.rev by_paper)
  in
  match List.find_map (function Error e -> Some e | Ok _ -> None) laid with
  | Some e -> Error e
  | None -> Ok (List.filter_map Result.to_option laid)

(* ── Checks ── *)

let px s =
  let s = String.trim s in
  let s = if String.ends_with ~suffix:"px" s then String.sub s 0 (String.length s - 2) else s in
  Option.value ~default:0. (float_of_string_opt s)

(* A family as font-family and @font-face write it: quotes off, lowercase. *)
let family s =
  let s = String.trim s in
  let n = String.length s in
  let s =
    if n >= 2 && (s.[0] = '"' || s.[0] = '\'') && s.[n - 1] = s.[0] then String.sub s 1 (n - 2)
    else s
  in
  String.lowercase_ascii s

let pt_of_px p = p *. 72. /. 96.
let safe_px = Build.safe_mm *. px_per_mm

(* "page 3", "pages 3–5", "pages 2, 4 and 7". *)
let pages_text ps =
  let ps = List.sort_uniq compare ps in
  let rec runs = function
    | [] -> []
    | x :: rest -> (
        match runs rest with (a, b) :: more when a = x + 1 -> (x, b) :: more | r -> (x, x) :: r)
  in
  let one (a, b) =
    if a = b then string_of_int a
    else if b = a + 1 then Printf.sprintf "%d, %d" a b
    else Printf.sprintf "%d–%d" a b
  in
  match runs ps with
  | [ (a, b) ] when a = b -> "page " ^ string_of_int a
  | rs ->
      let parts = List.map one rs in
      let rec join = function
        | [] -> ""
        | [ x ] -> x
        | [ x; y ] -> x ^ " and " ^ y
        | x :: rest -> x ^ ", " ^ join rest
      in
      "pages " ^ join parts

let check ~file ~files (l : laid) =
  let d = l.doc and dom = l.dom in
  let v = S.value d ~variant:0 in
  let n = Dom.length dom in
  (* Each element's page (its top-level section), -1 outside every page. *)
  let page_of = Array.make n (-1) in
  Array.iteri
    (fun k s ->
      for i = s to Dom.last dom s do
        page_of.(i) <- k
      done)
    l.sections;
  let page_box k = S.box d ~variant:0 l.sections.(k) in
  let bleed = Array.make n false in
  for i = 0 to n - 1 do
    bleed.(i) <- Dom.has dom i "data-bleed" || (Dom.parent dom i >= 0 && bleed.(Dom.parent dom i))
  done;
  (* Findings by rule, place and wording, with the pages they are on. *)
  let groups = Hashtbl.create 16 and order = ref [] in
  let add rule i what ~fix =
    let at = Dom.at dom i in
    let key = (rule, at, what) in
    match Hashtbl.find_opt groups key with
    | Some (pages, f) -> Hashtbl.replace groups key ((page_of.(i) + 1) :: pages, f)
    | None ->
        order := key :: !order;
        Hashtbl.replace groups key ([ page_of.(i) + 1 ], fix)
  in
  let shows i = S.rendered d ~variant:0 i && v i p_visibility <> "hidden" in
  let outside ?(by = 0.) k (x, y, w, h) =
    let px, py, pw, ph = page_box k in
    let tol = 0.5 in
    x < px +. by -. tol
    || y < py +. by -. tol
    || x +. w > px +. pw -. by +. tol
    || y +. h > py +. ph -. by +. tol
  in
  (* Overflow and the safe margin: text runs, then images and visible borders. *)
  let reported_overflow = Hashtbl.create 8 in
  let rec overflowing_ancestor i =
    let p = Dom.parent dom i in
    p >= 0 && (Hashtbl.mem reported_overflow p || overflowing_ancestor p)
  in
  let place i rect what =
    let k = page_of.(i) in
    if k >= 0 && not bleed.(i) then
      if outside k rect then (
        if not (overflowing_ancestor i) then (
          Hashtbl.replace reported_overflow i ();
          add Printable_rules.overflow i (what ^ " runs off the page.")
            ~fix:"Shorten it, make it smaller, or move part of it to another page."))
      else if outside ~by:safe_px k rect then
        add Printable_rules.safe_margin i
          (what ^ " comes within 6.35 mm of the paper's edge.")
          ~fix:
            "Keep it inside the page's padding (var(--safe)); a background meant to reach the edge \
             goes on an element with data-bleed."
  in
  let min_pt = if l.edition.edition.paper.digital then 12. else 10. in
  (* Contrast as printed: the text's colour, faded by every opacity around it, on what is painted
     under it: the measured ground where there is more than flat colour, else the nearest
     background colours, over white paper. *)
  let colour s = match C.parse s with c :: _ -> Some c | [] -> None in
  let rec faded i =
    if i < 0 then 1.
    else Option.value ~default:1. (float_of_string_opt (v i p_opacity)) *. faded (Dom.parent dom i)
  in
  let rec ground i =
    if i < 0 then C.white
    else
      match colour (v i p_background) with
      | Some c when c.alpha >= 1. -> c
      | Some c when c.alpha > 0. -> C.over c (ground (Dom.parent dom i))
      | _ -> ground (Dom.parent dom i)
  in
  let contrast i (r : S.run) size =
    match colour (v i p_color) with
    | None -> ()
    | Some c ->
        let back_l =
          match r.ground with Some (_, median, _) -> median | None -> C.luminance (ground i)
        in
        let back = ground i in
        let ink = C.over { c with alpha = c.alpha *. faded i } back in
        let ratio = C.ratio (C.luminance ink) back_l in
        let bold =
          match int_of_string_opt (v i p_weight) with Some w -> w >= 700 | None -> false
        in
        let large = size >= 18. || (bold && size >= 14.) in
        let need = if large then 3. else 4.5 in
        if ratio < need -. 0.005 then
          add Printable_rules.contrast i
            (Printf.sprintf "Text has a contrast of %.1f:1 on what it is printed on; it needs %g:1."
               ratio need)
            ~fix:"Darken the text, or lighten what is behind it."
  in
  Array.iter
    (fun (t : S.text) ->
      Array.iter
        (fun (r : S.run) ->
          let i = r.owner in
          if
            i >= 0 && i < n && r.w > 0. && shows i
            && String.trim (String.sub t.text r.start (r.stop - r.start)) <> ""
          then (
            place i (r.x, r.y, r.w, r.h) "Text";
            let size = pt_of_px (px (v i p_font_size) *. S.scale d ~variant:0 i) in
            contrast i r size;
            if size < min_pt -. 0.05 && page_of.(i) >= 0 then
              add Printable_rules.text_size i
                (Printf.sprintf "Text prints at %s pt; %s needs %g pt."
                   (Json.shortest_float (Float.round (size *. 10.) /. 10.))
                   (if l.edition.edition.paper.digital then "the tablet edition" else "paper")
                   min_pt)
                ~fix:"Make it larger, or say less."))
        t.runs)
    (S.texts d ~variant:0);
  let raster src =
    not
      (List.exists
         (fun s -> Filename.check_suffix (String.lowercase_ascii src) s)
         [ ".svg"; ".svgz" ])
  in
  let file_at u = List.find_opt (fun ((f : S.file), _) -> f.url = u) files in
  let resolve u =
    if String.starts_with ~prefix:"/" u then origin ^ String.sub u 1 (String.length u - 1)
    else origin ^ u
  in
  let probes = ref [] in
  for i = 0 to n - 1 do
    if shows i && page_of.(i) >= 0 then (
      let x, y, w, h = S.box d ~variant:0 i in
      let name = Dom.name dom i in
      (match name with
      | ("img" | "svg" | "canvas" | "video") when w > 0. && h > 0. ->
          place i (x, y, w, h) (if name = "svg" then "An SVG" else "An image")
      | _ -> ());
      (* Images: present, and sharp enough as printed. *)
      (if name = "img" then
         match Dom.attr dom i "src" with
         | Some src when not (String.starts_with ~prefix:"data:" src) -> (
             match file_at (resolve src) with
             | None ->
                 add Printable_rules.files i
                   (Printf.sprintf "The image %s is not in the printable's folder." (Text.quote src))
                   ~fix:"Put the file there, or fix the path: it is relative to printable.html."
             | Some (_, path) when raster src && w > 0. -> probes := (i, w, src, path) :: !probes
             | Some _ -> ())
         | _ -> ());
      (* Visible borders: thick and dark enough to print. *)
      for side = 0 to 3 do
        (* As printed: a border inside a scaled element prints scaled. *)
        let width = px (v i (p_border_width + side)) *. S.scale d ~variant:0 i in
        let style = v i (p_border_style + side) in
        if width > 0. && style <> "none" && style <> "hidden" then
          let colour =
            match C.parse (v i (p_border_color + side)) with c :: _ -> Some c | [] -> None
          in
          match colour with
          | Some c when c.alpha > 0. ->
              place i (x, y, w, h) "A line";
              let on_paper = C.over c C.white in
              if pt_of_px width < 0.5 -. 0.01 then
                add Printable_rules.lines i
                  (Printf.sprintf "A line is %s pt thin; printers drop lines under 0.5 pt."
                     (Json.shortest_float (Float.round (pt_of_px width *. 100.) /. 100.)))
                  ~fix:"Make it 1px (0.75 pt) or thicker."
              else if C.luminance on_paper > 0.381 then
                add Printable_rules.lines i
                  (Printf.sprintf "A line in %s is lighter than 35 %% grey; printers drop it."
                     (C.to_hex on_paper))
                  ~fix:"Make it darker: #a6a6a6 or darker."
          | _ -> ()
      done)
  done;
  (* Each raster image's pixels per inch as printed. *)
  let unreadable i src why =
    add Printable_rules.files i
      (Printf.sprintf "The image %s cannot be read: %s." (Text.quote src) why)
      ~fix:"Save it again as PNG, JPEG or WebP."
  in
  (match
     Lfm_native.Image.probe (List.map (fun (i, w, src, path) -> ((i, w, src), path)) !probes)
   with
  | Error why -> List.iter (fun (i, _, src, _) -> unreadable i src why) !probes
  | Ok answers ->
      List.iter
        (fun ((i, w, src), r) ->
          match r with
          | Ok (info : Lfm_native.Image.info) ->
              let dpi = float_of_int info.width /. (w /. 96.) in
              let say rule =
                add rule i
                  (Printf.sprintf "An image prints at %.0f dpi (%d px across %.1f cm)." dpi
                     info.width
                     (w /. px_per_mm /. 10.))
                  ~fix:
                    (Printf.sprintf "Use an image of %d px across or more, or print it smaller."
                       (int_of_float (Float.ceil (w /. 96. *. 300.))))
              in
              if dpi < 150. then say Printable_rules.resolution
              else if dpi < 300. then say Printable_rules.sharpness
          | Error why -> unreadable i src why)
        answers);
  (* Fonts: every family named is declared, every file loads, every character drawn. *)
  let faces = S.faces d in
  let declared = List.map (fun (f : S.face) -> family f.family) faces in
  let generic =
    [
      "serif";
      "sans-serif";
      "monospace";
      "cursive";
      "fantasy";
      "system-ui";
      "ui-serif";
      "ui-sans-serif";
      "ui-monospace";
      "ui-rounded";
      "math";
      "emoji";
      "fangsong";
    ]
  in
  let named = Hashtbl.create 8 in
  Array.iter
    (fun (t : S.text) ->
      Array.iter
        (fun (r : S.run) ->
          let i = r.owner in
          if i >= 0 && i < n && page_of.(i) >= 0 then
            match String.split_on_char ',' (v i p_font_family) with
            | first :: _ ->
                let f = family first in
                if f <> "" && (not (List.mem f declared)) && not (List.mem f generic) then
                  if not (Hashtbl.mem named f) then (
                    Hashtbl.replace named f ();
                    add Printable_rules.files i
                      (Printf.sprintf "The font %s is not declared by the printable."
                         (Text.quote (String.trim first)))
                      ~fix:
                        "Add an @font-face for it with its file in printable.css, or name a font \
                         that has one.")
            | [] -> ())
        t.runs)
    (S.texts d ~variant:0);
  List.iter
    (fun (f : S.face) ->
      List.iter
        (fun (s : S.source) ->
          match s with
          | S.Url { url; _ } when String.starts_with ~prefix:origin url && file_at url = None ->
              add Printable_rules.files 0
                (Printf.sprintf "The font file %s is not in the printable's folder."
                   (Text.quote
                      (String.sub url (String.length origin)
                         (String.length url - String.length origin))))
                ~fix:
                  "Put the file there, or fix the path in @font-face: it is relative to \
                   printable.css."
          | _ -> ())
        f.sources)
    faces;
  List.iter
    (fun (g : S.glyph) ->
      if g.drawn = "" && g.el >= 0 && g.el < n then
        add Printable_rules.fonts g.el
          (Printf.sprintf "%s lacks %s, which print in lfm's fallback font." g.first
             (Text.quote g.chars))
          ~fix:"Use a font that has them, or name one that does after it in font-family.")
    (S.glyphs d);
  List.rev_map
    (fun ((rule, (at : Html.at), what) as key) ->
      let pages, fix = Hashtbl.find groups key in
      let pages = List.filter (fun p -> p > 0) pages in
      let message =
        if pages = [] then what
        else
          Printf.sprintf "%s (%s)" (String.sub what 0 (String.length what - 1)) (pages_text pages)
          ^ "."
      in
      if at.file = "" then Rule.at rule file message ~fix
      else Rule.at rule at.file ~line:at.line message ~fix)
    !order
