(* The printable's own checks (rewrite/printable.md 6): engine checks on a printed document, beside
   the page's checks that hold on paper too. Each reads the paper's facts once per edition. *)

module S = Lfm_native.Style
module Dom = Lfm_check.Dom
module Ctx = Lfm_check.Ctx
module Check = Lfm_check.Check
module C = Lfm_palette.Color
module R = Printable_rules
open Lfm_base

let px_per_mm = 96. /. 25.4
let min_text_pt ~digital = if digital then 12. else 10.
let min_line_pt = 0.5
let pt_of_px p = p *. 72. /. 96.
let safe_px = Build.safe_mm *. px_per_mm

(* ── What the style engine reads ── *)

(* The page's properties first, so the page's checks read a printed document as they read a page;
   then what only these checks read. *)
let props =
  let own =
    [
      "border-top-style"; "border-right-style"; "border-bottom-style";
      "border-top-color"; "border-right-color"; "border-bottom-color";
      "border-left-width"; "border-top-width"; "border-right-width"; "border-bottom-width";
      "border-left-style"; "border-left-color";
    ]
    @ Lfm_check.Frames.unsupported_props
  in
  let names = Lfm_check.Styles.names in
  names @ List.sort_uniq compare (List.filter (fun p -> not (List.mem p names)) own)
[@@ocamlformat "disable"]

(* Each property's index in [props], by name. *)
let p_named name =
  let rec go k = function [] -> -1 | x :: r -> if x = name then k else go (k + 1) r in
  go 0 props

let p_font_size = p_named "font-size"
and p_font_family = p_named "font-family"
and p_visibility = p_named "visibility"
and p_color = p_named "color"
and p_background = p_named "background-color"
and p_opacity = p_named "opacity"
and p_weight = p_named "font-weight"

(* A box's four sides, top, right, bottom, left, as CSS lists them. *)
let sides what =
  Array.map
    (fun s -> p_named (Printf.sprintf "border-%s-%s" s what))
    [| "top"; "right"; "bottom"; "left" |]

let p_border_width = sides "width"
and p_border_style = sides "style"
and p_border_color = sides "color"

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

(* ── The paper's facts ── *)

type paper = {
  d : S.doc;
  dom : Dom.t;
  n : int;
  paper : Lfm_check.Page.paper;
  page_of : int array;  (** Each element's page from 0, -1 outside every page. *)
  v : int -> int -> string;  (** A property of an element, as printed. *)
  shows : int -> bool;
  bleed : bool array;
  gap : (int * string) option array;
      (** What lfm cannot lay out yet: the element that uses it, and the feature, for its subtree.
      *)
  gapped : bool array;  (** By page: it holds such an element, so its geometry is unverified. *)
  faded : int -> float;  (** Each element's opacity with its ancestors'. *)
  colour : string -> C.t option;
  ground : ?except:int -> int -> float * float -> C.t;
      (** What is painted under a spot, below an element, over white paper. *)
  origin : string;
  file_at : string -> (string * string) option;  (** A URL the document loads, with its path. *)
}

let facts =
  Ctx.Fact.v "printable.paper" (fun c ->
      let paper = Option.get (Ctx.paper c) and d = Option.get (Ctx.styles c) in
      let dom = Ctx.dom c in
      let n = Dom.length dom in
      let v i p = S.value d ~variant:0 i p in
      let page_of = Ctx.page_of c in
      let shows i = S.rendered d ~variant:0 i && v i p_visibility <> "hidden" in
      let bleed = Array.make n false in
      for i = 0 to n - 1 do
        bleed.(i) <-
          Dom.has dom i "data-bleed" || (Dom.parent dom i >= 0 && bleed.(Dom.parent dom i))
      done;
      (* The element that uses what lfm cannot lay out heads its subtree. It moves everything after
         it on its page too, so the other checks leave that page out (they would judge wrong
         geometry), as the page checks leave the area out. *)
      let gap = Array.make n None in
      for i = 0 to n - 1 do
        let p = Dom.parent dom i in
        gap.(i) <-
          (match if p >= 0 then gap.(p) else None with
          | Some _ as g -> g
          | None when S.rendered d ~variant:0 i -> (
              match Lfm_check.Frames.unsupported (fun name -> v i (p_named name)) with
              | Some (feature, true) -> Some (i, feature)
              | _ -> None)
          | None -> None)
      done;
      let gapped = Array.make (Array.length paper.sections) false in
      Array.iteri
        (fun i g -> if g <> None && page_of.(i) >= 0 then gapped.(page_of.(i)) <- true)
        gap;
      let colours = Hashtbl.create 64 in
      let colour s =
        match Hashtbl.find_opt colours s with
        | Some c -> c
        | None ->
            let c = match C.parse s with c :: _ -> Some c | [] -> None in
            Hashtbl.replace colours s c;
            c
      in
      (* Elements come after their parents. *)
      let fade = Array.make n 1. in
      for i = 0 to n - 1 do
        let own = Option.value ~default:1. (float_of_string_opt (v i p_opacity)) in
        let p = Dom.parent dom i in
        fade.(i) <- (if p >= 0 then own *. fade.(p) else own)
      done;
      let faded i = if i < 0 then 1. else fade.(i) in
      (* Every painted background covering a spot (ancestors, and siblings painted before, a
         data-bleed panel among them), the topmost last, composed over white paper. *)
      let backgrounds =
        List.filter_map
          (fun j ->
            match colour (v j p_background) with
            | Some col when col.alpha > 0. && S.paint d ~variant:0 j >= 0 && shows j ->
                Some
                  ( S.paint d ~variant:0 j,
                    j,
                    { col with alpha = col.alpha *. faded j },
                    S.box d ~variant:0 j )
            | _ -> None)
          (List.init n Fun.id)
        |> List.sort compare
      in
      (* By page: a page's own backgrounds, and those outside every page (the body's), which reach
         all. *)
      let by_page =
        let pages = Array.make (Array.length paper.sections) [] in
        List.iter
          (fun ((_, j, _, _) as b) ->
            let k = page_of.(j) in
            if k >= 0 then pages.(k) <- b :: pages.(k)
            else Array.iteri (fun k l -> pages.(k) <- b :: l) pages)
          (List.rev backgrounds);
        pages
      in
      (* Where an element paints: inline text without a box of its own paints with its block. *)
      let rec order_of i =
        if i < 0 then -1
        else
          let o = S.paint d ~variant:0 i in
          if o >= 0 then o else order_of (Dom.parent dom i)
      in
      let ground ?(except = -1) i (x, y) =
        let mine = order_of i in
        let k = page_of.(i) in
        List.fold_left
          (fun under (order, j, (col : C.t), (bx, by, bw, bh)) ->
            if order <= mine && j <> except && x >= bx && x <= bx +. bw && y >= by && y <= by +. bh
            then C.over col under
            else under)
          C.white
          (if k >= 0 then by_page.(k) else backgrounds)
      in
      let origin = Option.value ~default:"" (Ctx.page c).served in
      let file_at u = List.find_opt (fun (url, _) -> url = u) paper.files in
      {
        d;
        dom;
        n;
        paper;
        page_of;
        v;
        shows;
        bleed;
        gap;
        gapped;
        faded;
        colour;
        ground;
        origin;
        file_at;
      })

(* Where a check looks: on a page whose geometry lfm can verify. *)
let judged p i = i >= 0 && i < p.n && p.page_of.(i) >= 0 && not p.gapped.(p.page_of.(i))
let page_box p k = S.box p.d ~variant:0 p.paper.sections.(k)

(* Each run of text that prints: its element, the run and its words. *)
let runs p f =
  Array.iter
    (fun (t : S.text) ->
      Array.iter
        (fun (r : S.run) ->
          let i = r.owner in
          if i >= 0 && i < p.n && r.w > 0. && p.shows i then
            let words = String.trim (String.sub t.text r.start (r.stop - r.start)) in
            if words <> "" then f t r words)
        t.runs)
    (S.texts p.d ~variant:0)

(* Each visible border: the element, its side and its width as printed. *)
let borders p i f =
  for side = 0 to 3 do
    let width = px (p.v i p_border_width.(side)) *. S.scale p.d ~variant:0 i in
    let style = p.v i p_border_style.(side) in
    if width > 0. && style <> "none" && style <> "hidden" then f side width
  done

(* A border in its box's own fill colour is the box's edge, not a line. *)
let fill_is p i (col : C.t) =
  match p.colour (p.v i p_background) with
  | Some f when f.alpha > 0. -> { f with alpha = 1. } = { col with alpha = 1. }
  | _ -> false

let check name rules f =
  Check.page name ~media:Check.Paper rules (fun c -> f c (Ctx.Fact.get c facts))

(* ── printable.unsupported ── *)

let unsupported_check =
  check "printable.unsupported" [ R.unsupported ] (fun c p ->
      Array.iteri
        (fun i g ->
          match g with
          | Some (root, feature) when root = i && p.page_of.(i) >= 0 ->
              Ctx.report c R.unsupported ~el:i
                (Printf.sprintf
                   "This uses %s, which lfm's engine does not lay out yet: the PDF would show it \
                    otherwise than a browser."
                   feature)
                ~fix:
                  (if String.starts_with ~prefix:"multi-column" feature then
                     "Write the columns as a grid: display: grid; grid-template-columns: 1fr 1fr, \
                      the content split into one element per column."
                   else "Reach the same design without it.")
          | _ -> ())
        p.gap)

(* ── printable.overflow, printable.safe-margin ── *)

(* Text, pictures and lines inside their page and its safe margin. A finding names the text it is
   about from its first page and the closest any of its pages comes to the edge. *)
let placement_check =
  check "printable.placement" [ R.overflow; R.safe_margin ] (fun c p ->
      let outside ?(by = 0.) k (x, y, w, h) =
        let px, py, pw, ph = page_box p k in
        let tol = 0.5 in
        x < px +. by -. tol
        || y < py +. by -. tol
        || x +. w > px +. pw -. by +. tol
        || y +. h > py +. ph -. by +. tol
      in
      let over = Hashtbl.create 8 in
      let rec inside_over i =
        let a = Dom.parent p.dom i in
        a >= 0 && (Hashtbl.mem over a || inside_over a)
      in
      (* By rule, line and wording: the elements, the first sample, the closest distance. *)
      let groups = Hashtbl.create 16 and order = ref [] in
      let add rule i what ?sample ?closest () =
        let key = (rule, Ctx.location c (Some i), what) in
        match Hashtbl.find_opt groups key with
        | Some (els, s, cl) ->
            let cl =
              match (cl, closest) with
              | Some a, Some b -> Some (Float.min a b)
              | a, None -> a
              | None, b -> b
            in
            Hashtbl.replace groups key (i :: els, s, cl)
        | None ->
            order := key :: !order;
            Hashtbl.replace groups key ([ i ], sample, closest)
      in
      let place ?sample i rect what =
        let k = p.page_of.(i) in
        if judged p i && not p.bleed.(i) then
          if outside k rect then (
            if not (inside_over i) then (
              Hashtbl.replace over i ();
              add R.overflow i (what ^ " runs off the page") ?sample ()))
          else if outside ~by:safe_px k rect then
            let x, y, w, h = rect and px, py, pw, ph = page_box p k in
            let edge, gap =
              List.fold_left
                (fun (e, g) (e', g') -> if g' < g then (e', g') else (e, g))
                ("left", x -. px)
                [
                  ("top", y -. py); ("right", px +. pw -. (x +. w)); ("bottom", py +. ph -. (y +. h));
                ]
            in
            add R.safe_margin i
              (Printf.sprintf "%s comes within 6.35 mm of the paper's %s edge" what edge)
              ?sample ~closest:(gap /. px_per_mm) ()
      in
      runs p (fun _ (r : S.run) words ->
          let sample = if Utf8.length words <= 32 then words else Utf8.sub words 0 31 ^ "…" in
          place ~sample r.owner (r.x, r.y, r.w, r.h) "Text");
      for i = 0 to p.n - 1 do
        if p.shows i && p.page_of.(i) >= 0 then begin
          let x, y, w, h = S.box p.d ~variant:0 i in
          (match Dom.name p.dom i with
          | ("img" | "svg" | "canvas" | "video") as name when w > 0. && h > 0. ->
              place i (x, y, w, h) (if name = "svg" then "An SVG" else "An image")
          | _ -> ());
          let lined = ref false in
          borders p i (fun side _ ->
              match p.colour (p.v i p_border_color.(side)) with
              | Some col when col.alpha > 0. && not (fill_is p i col) -> lined := true
              | _ -> ());
          if !lined then place i (x, y, w, h) "A line"
        end
      done;
      List.iter
        (fun ((rule, _, what) as key) ->
          let els, sample, closest = Hashtbl.find groups key in
          let what =
            match sample with
            | Some s when String.starts_with ~prefix:"Text " what ->
                "Text " ^ Text.quote s ^ String.sub what 4 (String.length what - 4)
            | _ -> what
          in
          let what =
            match closest with
            | Some mm -> Printf.sprintf "%s, %.1f mm from it at the closest" what (Float.max 0. mm)
            | None -> what
          in
          let fix =
            if rule == R.overflow then
              "Shorten it, make it smaller, or move part of it to another page."
            else
              "Keep it inside the page's padding (var(--safe)); a background meant to reach the \
               edge goes on an element with data-bleed."
          in
          List.iter (fun i -> Ctx.report c rule ~el:i (what ^ ".") ~fix) (List.rev els))
        (List.rev !order))

(* ── printable.contrast, printable.text-size, printable.broken-words ── *)

let text_check =
  check "printable.text" [ R.contrast; R.text_size; R.broken_words ] (fun c p ->
      let min_pt = min_text_pt ~digital:p.paper.digital in
      let medium = if p.paper.digital then "the tablet edition" else "paper" in
      runs p (fun _ (r : S.run) _ ->
          let i = r.owner in
          if judged p i then begin
            let size_px = px (p.v i p_font_size) *. S.scale p.d ~variant:0 i in
            (* Contrast as printed: the text's colour, faded by every opacity around it, on what is
               painted under it: the measured ground where there is more than flat colour, else the
               backgrounds under it over white paper. *)
            (match p.colour (p.v i p_color) with
            | None -> ()
            | Some col ->
                let fg = { col with alpha = col.alpha *. p.faded i } in
                let verdict =
                  match r.ground with
                  | Some g -> Lfm_check.Contrast.judge ~fg ~flat:C.white ~varied:g ()
                  | None ->
                      Lfm_check.Contrast.judge ~fg
                        ~flat:(p.ground i (r.x +. (r.w /. 2.), r.y +. (r.h /. 2.)))
                        ()
                in
                let bold =
                  match int_of_string_opt (p.v i p_weight) with Some w -> w >= 700 | None -> false
                in
                let need = Lfm_check.Contrast.need ~px:size_px ~bold in
                if verdict.ratio < need -. 0.005 then
                  let on =
                    if verdict.varied then
                      Printf.sprintf "%s on an image or gradient, as %s as %s in places"
                        (C.to_hex col)
                        (if verdict.lighter then "light" else "dark")
                        (C.to_hex verdict.ground)
                    else Printf.sprintf "%s on %s" (C.to_hex verdict.ink) (C.to_hex verdict.ground)
                  in
                  Ctx.report c R.contrast ~el:i
                    (Printf.sprintf "Text has a contrast of %.1f:1 (%s); it needs %g:1."
                       verdict.ratio on need)
                    ~fix:"Darken the text, or lighten what is behind it.");
            let size = pt_of_px size_px in
            if Lfm_check.Text_size.under ~min:min_pt size then
              Ctx.report c R.text_size ~el:i
                (Printf.sprintf "Text prints at %s pt; %s needs %g pt."
                   (Lfm_check.Text_size.shown size) medium min_pt)
                ~fix:"Make it larger, or say less."
          end);
      Array.iter
        (fun (t : S.text) ->
          List.iter
            (fun (w : Lfm_check.Word_break.t) ->
              match
                Array.find_opt (fun (r : S.run) -> r.start <= w.break && w.break < r.stop) t.runs
              with
              | Some r when judged p r.owner && p.shows r.owner ->
                  Ctx.report c R.broken_words ~el:r.owner
                    (Printf.sprintf "\"%s\" breaks inside the word, with no hyphen."
                       (Lfm_check.Word_break.shown t.text w))
                    ~fix:
                      "Let it hyphenate: hyphens: auto on the column (the language comes from \
                       lang); or give the word room: a wider column, a shorter word."
              | _ -> ())
            (Lfm_check.Word_break.broken t))
        (S.texts p.d ~variant:0))

(* ── printable.lines ── *)

let lines_check =
  check "printable.lines" [ R.lines ] (fun c p ->
      for i = 0 to p.n - 1 do
        if p.shows i && judged p i then
          let x, y, w, h = S.box p.d ~variant:0 i in
          borders p i (fun side width ->
              match p.colour (p.v i p_border_color.(side)) with
              | Some col when col.alpha > 0. && not (fill_is p i col) ->
                  (* The line on what is painted beside it, outside its box. *)
                  let spot =
                    match side with
                    | 0 -> (x +. (w /. 2.), y -. 1.)
                    | 1 -> (x +. w +. 1., y +. (h /. 2.))
                    | 2 -> (x +. (w /. 2.), y +. h +. 1.)
                    | _ -> (x -. 1., y +. (h /. 2.))
                  in
                  let back = p.ground ~except:i i spot in
                  let ink = C.over { col with alpha = col.alpha *. p.faded i } back in
                  if pt_of_px width < min_line_pt -. 0.01 then
                    Ctx.report c R.lines ~el:i
                      (Printf.sprintf "A line is %s pt thin; printers drop lines under %s pt."
                         (Json.shortest_float (Float.round (pt_of_px width *. 100.) /. 100.))
                         (Json.shortest_float min_line_pt))
                      ~fix:"Make it 1px (0.75 pt) or thicker."
                    (* As faint as 35 % grey on white paper (2.4:1) or fainter. *)
                  else if C.ratio (C.luminance ink) (C.luminance back) < 2.4 then
                    Ctx.report c R.lines ~el:i
                      (if C.luminance back > 0.9 then
                         Printf.sprintf "A line in %s is lighter than 35 %% grey; printers drop it."
                           (C.to_hex ink)
                       else
                         Printf.sprintf "A line in %s shows too faintly on %s; printers drop it."
                           (C.to_hex ink) (C.to_hex back))
                      ~fix:"Make it stand out more: on white paper, #a6a6a6 or darker."
              | _ -> ())
      done)

(* ── printable.files (images), printable.resolution, printable.sharpness ── *)

let images_check =
  check "printable.images" [ R.files; R.resolution; R.sharpness ] (fun c p ->
      let raster src =
        not
          (List.exists
             (fun s -> Filename.check_suffix (String.lowercase_ascii src) s)
             [ ".svg"; ".svgz" ])
      in
      let resolve u =
        if String.starts_with ~prefix:"/" u then p.origin ^ String.sub u 1 (String.length u - 1)
        else p.origin ^ u
      in
      let probes = ref [] in
      for i = 0 to p.n - 1 do
        if p.shows i && judged p i && Dom.name p.dom i = "img" then
          let _, _, w, _ = S.box p.d ~variant:0 i in
          match Dom.attr p.dom i "src" with
          | Some src when not (String.starts_with ~prefix:"data:" src) -> (
              match p.file_at (resolve src) with
              | None ->
                  Ctx.report c R.files ~el:i
                    (Printf.sprintf "The image %s is not in the printable's folder."
                       (Text.quote src))
                    ~fix:"Put the file there, or fix the path: it is relative to printable.html."
              | Some (_, path) when raster src && w > 0. -> probes := ((i, w, src), path) :: !probes
              | Some _ -> ())
          | _ -> ()
      done;
      let unreadable i src why =
        Ctx.report c R.files ~el:i
          (Printf.sprintf "The image %s cannot be read: %s." (Text.quote src) why)
          ~fix:"Save it again as PNG, JPEG or WebP."
      in
      match Lfm_native.Image.probe (List.rev !probes) with
      | Error why -> List.iter (fun ((i, _, src), _) -> unreadable i src why) !probes
      | Ok answers ->
          List.iter
            (fun ((i, w, src), r) ->
              match r with
              | Ok (info : Lfm_native.Image.info) ->
                  let dpi = float_of_int info.width /. (w /. 96.) in
                  let say rule =
                    Ctx.report c rule ~el:i
                      (Printf.sprintf "An image prints at %.0f dpi (%d px across %.1f cm)." dpi
                         info.width
                         (w /. px_per_mm /. 10.))
                      ~fix:
                        (Printf.sprintf "Use an image of %d px across or more, or print it smaller."
                           (int_of_float (Float.ceil (w /. 96. *. 300.))))
                  in
                  if dpi < 150. then say R.resolution else if dpi < 300. then say R.sharpness
              | Error why -> unreadable i src why)
            answers)

(* ── printable.files (fonts), printable.fonts, layout.glyphs ── *)

let generic =
  [
    "serif"; "sans-serif"; "monospace"; "cursive"; "fantasy"; "system-ui"; "ui-serif";
    "ui-sans-serif"; "ui-monospace"; "ui-rounded"; "math"; "emoji"; "fangsong";
  ]
[@@ocamlformat "disable"]

let fonts_check =
  check "printable.fonts" [ R.files; R.fonts; Lfm_check.Glyph_gaps.rule ] (fun c p ->
      let faces = S.faces p.d in
      let declared = List.map (fun (f : S.face) -> family f.family) faces in
      let named = Hashtbl.create 8 in
      runs p (fun _ (r : S.run) _ ->
          let i = r.owner in
          if p.page_of.(i) >= 0 then
            match String.split_on_char ',' (p.v i p_font_family) with
            | first :: _ ->
                let f = family first in
                if
                  f <> ""
                  && (not (List.mem f declared))
                  && (not (List.mem f generic))
                  && not (Hashtbl.mem named f)
                then (
                  Hashtbl.replace named f ();
                  Ctx.report c R.files ~el:i
                    (Printf.sprintf "The font %s is not declared by the printable."
                       (Text.quote (String.trim first)))
                    ~fix:
                      "Add an @font-face for it with its file in printable.css, or name a font \
                       that has one.")
            | [] -> ());
      List.iter
        (fun (f : S.face) ->
          List.iter
            (fun (s : S.source) ->
              match s with
              | S.Url { url; _ }
                when String.starts_with ~prefix:p.origin url && p.file_at url = None ->
                  Ctx.report c R.files
                    (Printf.sprintf "The font file %s is not in the printable's folder."
                       (Text.quote
                          (String.sub url (String.length p.origin)
                             (String.length url - String.length p.origin))))
                    ~fix:
                      "Put the file there, or fix the path in @font-face: it is relative to \
                       printable.css."
              | _ -> ())
            f.sources)
        faces;
      (* Characters the named font lacks, judged as on pages: another of the printable's fonts
         drawing them is the page's warning; none of its fonts having them prints lfm's fallback or
         empty boxes. *)
      List.iter
        (fun (g : Lfm_check.Glyph_gaps.group) ->
          List.iter
            (fun i ->
              if g.drawn = "" then
                Ctx.report c R.fonts ~el:i
                  (Printf.sprintf
                     "%s lacks %s: they would print in another font, or as empty boxes." g.first
                     (Text.quote g.chars))
                  ~fix:"Use a font that has them, or name one that does after it in font-family."
              else
                Ctx.report c Lfm_check.Glyph_gaps.rule ~el:i
                  (Lfm_check.Glyph_gaps.says g ^ ".")
                  ~fix:Lfm_check.Glyph_gaps.fix)
            g.els)
        (Lfm_check.Glyph_gaps.groups p.dom (S.glyphs p.d)))

(* ── printable.space ── *)

(* On each page after the cover, the largest stretch of its height inside the safe margin that
   nothing is printed on (text, a line, a picture, a filled box; a page-wide background does not
   fill a page). *)
let space_check =
  check "printable.space" [ R.space ] (fun c p ->
      let sections = p.paper.sections in
      let ink = Array.make (Array.length sections) [] in
      let mark i (y, h) =
        let k = p.page_of.(i) in
        if k >= 0 && h > 0. then ink.(k) <- (y, y +. h) :: ink.(k)
      in
      runs p (fun _ (r : S.run) _ -> mark r.owner (r.y, r.h));
      for i = 0 to p.n - 1 do
        let k = p.page_of.(i) in
        if k >= 0 && p.shows i && i <> sections.(k) then begin
          let _, y, w, h = S.box p.d ~variant:0 i in
          let _, _, pw, ph = page_box p k in
          let picture =
            List.mem (Dom.name p.dom i) [ "img"; "svg"; "canvas"; "picture"; "video" ]
          in
          let filled =
            match p.colour (p.v i p_background) with Some f -> f.alpha > 0. | None -> false
          in
          let lined = ref false in
          borders p i (fun _ _ -> lined := true);
          if (picture || !lined || filled) && w *. h < 0.8 *. pw *. ph then mark i (y, h)
        end
      done;
      Array.iteri
        (fun k spans ->
          if k > 0 && not p.gapped.(k) then begin
            let _, py, _, ph = page_box p k in
            let top = py +. safe_px and bottom = py +. ph -. safe_px in
            let spans = List.sort compare spans in
            let gap, _ =
              List.fold_left
                (fun (gap, reached) (a, b) ->
                  let a = Float.max a top and b = Float.min b bottom in
                  if b <= a then (gap, reached)
                  else (Float.max gap (a -. reached), Float.max reached b))
                (0., top) spans
            in
            let gap =
              Float.max gap
                (bottom
                -. List.fold_left (fun r (_, b) -> Float.max r (Float.min b bottom)) top spans)
            in
            if gap /. (bottom -. top) > 1. /. 3. then
              Ctx.report c R.space ~el:sections.(k)
                "The page leaves over a third of its height empty."
                ~fix:
                  "Give its job the room: more rows or lines, larger boxes, or the next part moved \
                   up; or join it with another thin page."
          end)
        ink)

(* ── printable.look ── *)

(* The page concept's look: typefaces from its Type, colours from its Palette (greys are black ink
   at a lower density, so they pass on paper). *)
let look_check =
  check "printable.look" [ R.look ] (fun c p ->
      match (Ctx.page c).concept with
      | None -> ()
      | Some lk ->
          let faces =
            List.sort_uniq compare (List.concat_map Lfm_check.Concept_rules.families lk.families)
          in
          let allowed (col : C.t) =
            C.chroma col < 0.02 || Lfm_check.Concept_rules.declared lk.colors col
          in
          let has_text = Array.make p.n false in
          runs p (fun _ (r : S.run) _ -> has_text.(r.owner) <- true);
          let colour i what value =
            match C.parse value with
            | col :: _ when col.alpha > 0. && lk.colors <> [] && not (allowed col) ->
                Ctx.report c R.look ~el:i
                  (Printf.sprintf "%s %s is not in concept.md's Palette." what (C.to_hex col))
                  ~fix:"Use a colour of the concept's Palette, a tint of one, or a grey."
            | _ -> ()
          in
          for i = 0 to p.n - 1 do
            if p.shows i && judged p i then begin
              if has_text.(i) then begin
                if faces <> [] then
                  List.iter
                    (fun f ->
                      if not (List.mem f faces) then
                        Ctx.report c R.look ~el:i
                          (Printf.sprintf "Typeface %s is not in concept.md's Type." (Text.quote f))
                          ~fix:
                            "Set the text in a typeface the concept declares, or add it to Type \
                             first.")
                    (Lfm_check.Concept_rules.families (p.v i p_font_family));
                colour i "Text colour" (p.v i p_color)
              end;
              colour i "Background" (p.v i p_background);
              borders p i (fun side _ -> colour i "Line colour" (p.v i p_border_color.(side)))
            end
          done)

(* ── printable.art ── *)

(* A picture: an image, or a drawing that is not inside another, at least 20 mm on each side. *)
let art_check =
  check "printable.art" [ R.art ] (fun c p ->
      if p.paper.pictures && Array.length p.paper.sections > 0 then
        let min = 20. *. px_per_mm in
        let rec in_svg i =
          let a = Dom.parent p.dom i in
          a >= 0 && (Dom.name p.dom a = "svg" || in_svg a)
        in
        let picture i =
          p.page_of.(i) >= 0
          && p.shows i
          && (match Dom.name p.dom i with
            | "img" | "picture" | "canvas" -> true
            | "svg" -> not (in_svg i)
            | _ -> false)
          &&
          let _, _, w, h = S.box p.d ~variant:0 i in
          w >= min && h >= min
        in
        let rec any i = i < p.n && (picture i || any (i + 1)) in
        if not (any 0) then
          Ctx.report c R.art ~el:p.paper.sections.(0)
            "concept.md's Art line plans pictures, and no page holds one at least 20 mm across."
            ~fix:
              "Add the art the plan names where the Spark shows, the cover first; or change Art: \
               to none: and why the product needs none.")

let checks =
  [
    art_check;
    unsupported_check;
    placement_check;
    text_check;
    lines_check;
    images_check;
    fonts_check;
    space_check;
    look_check;
  ]

(* Every check that holds on paper: the page's, then the printable's own. *)
let engine = Lfm_check.Engine.plan (Lfm_check.Catalogue.on_paper @ checks)
