module S = Lfm_native.Style
module Dom = Lfm_check.Dom
module C = Lfm_palette.Color
open Lfm_base

let origin = "https://printable.lfm/"
let px_per_mm = 96. /. 25.4
let min_text_pt ~digital = if digital then 12. else 10.
let min_line_pt = 0.5

type laid = {
  edition : Build.edition;
  doc : S.doc;
  dom : Dom.t;
  sections : int array;
  page : Lfm_check.Page.t;
}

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

(* The page's properties first, so the page's checks read a printable's styles as they read a
   page's; then what only the printable checks read. *)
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

(* What the browser builds from an edition's bytes, each element with where it was written: implied
   elements (a table's tbody) take their parent's place; markup the parser repairs is a finding. *)
let browser_tree ~file (e : Build.edition) html =
  match
    Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes = html; charset = Some "utf-8" }) ]
  with
  | Error why | Ok [ (_, Error why) ] -> Error why
  | Ok [ (_, Ok d) ] ->
      let rec count acc = function
        | [] -> acc
        | Html.Element { children; _ } :: rest -> count (count (acc + 1) children) rest
        | Html.Origin (_, kids) :: rest -> count (count acc kids) rest
        | _ :: rest -> count acc rest
      in
      let ats = Array.make (count 0 d.nodes) Html.nowhere in
      let repair =
        Lfm_html.Repair.align ~matched:(fun i a -> ats.(i) <- a) ~ours:e.document ~browser:d.nodes
      in
      let found =
        match repair with
        | None -> []
        | Some r ->
            let what, fix = Lfm_html.Repair.message r in
            [ Rule.at Printable_rules.markup file what ~fix ]
      in
      let dom = Dom.build ~at:(Array.get ats) d.nodes in
      Ok (dom, d.nodes, Array.get ats, found)
  | Ok _ -> Error "the HTML parser answered another number of documents"

let lay_out ?(par = Lfm_par.sequential) ~file ~files editions =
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
        let docs = List.map (fun (e : Build.edition) -> (e, Html.to_string e.document)) es in
        match
          S.compute ~par ~files:(List.map fst files) ~print:size ~props
            (List.map (fun (e, html) -> ((e, html), { S.html; base = origin; sheets = [] })) docs)
        with
        | Error e -> [ Error e ]
        | Ok styled ->
            List.map
              (fun (((e : Build.edition), html), r) ->
                Result.bind r (fun doc ->
                    Result.bind (browser_tree ~file e html) (fun (dom, nodes, at, found) ->
                        let n = Dom.length dom in
                        let aligned =
                          n = S.elements doc
                          && List.for_all
                               (fun i -> Dom.name dom i = S.name doc i)
                               (List.init n Fun.id)
                        in
                        if not aligned then
                          Error "the style engine and the HTML parser built different trees"
                        else
                          let body =
                            List.find_opt (fun i -> Dom.name dom i = "body") (List.init n Fun.id)
                          in
                          let sections =
                            match body with
                            | None -> []
                            | Some body ->
                                List.filter
                                  (fun i -> Dom.parent dom i = body && Dom.name dom i = "section")
                                  (List.init n Fun.id)
                          in
                          let page =
                            Lfm_check.Page.v ~at ~styles:doc ~served:origin
                              ~asset:(fun u ->
                                List.find_map
                                  (fun ((f : S.file), _) -> if f.url = u then Some f.data else None)
                                  files)
                              ~file ~bytes:html nodes
                          in
                          Ok
                            ( { edition = e; doc; dom; sections = Array.of_list sections; page },
                              found ))))
              styled)
      (List.rev by_paper)
  in
  match List.find_map (function Error e -> Some e | Ok _ -> None) laid with
  | Some e -> Error e
  | None ->
      let laid = List.filter_map Result.to_option laid in
      Ok (List.map fst laid, List.concat_map snd laid)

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

(* The printable's prose for the copy rules: each block of text as laid out, with the line it was
   written on, once (53 weeks print the same headings); tables are forms, not prose, as on pages. *)
let prose ~file (l : laid) =
  let dom = l.dom in
  let n = Dom.length dom in
  let rec where i =
    let a = Dom.at dom i in
    if a.line > 0 || Dom.parent dom i < 0 then a else where (Dom.parent dom i)
  in
  let rec in_table i = i >= 0 && (Dom.name dom i = "table" || in_table (Dom.parent dom i)) in
  let seen = Hashtbl.create 64 in
  let copy, justified =
    Array.fold_left
      (fun ((copy, justified) as acc) (t : S.text) ->
        let i = t.root in
        if i < 0 || i >= n || in_table i then acc
        else
          let text =
            Text.squash
              (Text.replace_all
                 (Text.replace_all t.text ~sub:"\xc2\xad" ~by:"")
                 ~sub:"\xef\xbf\xbc" ~by:" ")
          in
          if String.trim text = "" || Hashtbl.mem seen text then acc
          else (
            Hashtbl.replace seen text ();
            let at = where i in
            let block =
              ( text,
                if at.file = "" then Diagnostic.file file else Diagnostic.file ~line:at.line at.file
              )
            in
            if Dom.reasoned dom i then (copy, block :: justified) else (block :: copy, justified)))
      ([], []) (S.texts l.doc ~variant:0)
  in
  (List.rev copy, List.rev justified)

let check ?look ~file ~files (l : laid) =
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
  (* What lfm cannot lay out yet, by element: the element that uses it heads its subtree. It moves
     everything after it on its page too, so the other findings leave that page out (they would
     judge wrong geometry), as the page checks leave the area out. *)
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
  let gapped = Array.make (Array.length l.sections) false in
  Array.iteri (fun i g -> if g <> None && page_of.(i) >= 0 then gapped.(page_of.(i)) <- true) gap;
  (* Findings by rule, place and wording, with the pages they are on. *)
  let groups = Hashtbl.create 16 and order = ref [] in
  let rec where i =
    let a = Dom.at dom i in
    if a.line > 0 || Dom.parent dom i < 0 then a else where (Dom.parent dom i)
  in
  (* [sample]: the text it is about, quoted from the first page found; [closest]: a distance in
     mm, the smallest over the pages. *)
  let add ?sample ?closest rule i what ~fix =
    if rule == Printable_rules.unsupported || not (page_of.(i) >= 0 && gapped.(page_of.(i))) then
      let at = where i in
      let key = (rule, at, what) in
      let page = page_of.(i) + 1 in
      match Hashtbl.find_opt groups key with
      | Some (pages, f, s, c) ->
          let c =
            match (c, closest) with
            | Some a, Some b -> Some (Float.min a b)
            | a, None -> a
            | None, b -> b
          in
          Hashtbl.replace groups key (page :: pages, f, s, c)
      | None ->
          order := key :: !order;
          Hashtbl.replace groups key ([ page ], fix, sample, closest)
  in
  let shows i = S.rendered d ~variant:0 i && v i p_visibility <> "hidden" in
  for i = 0 to n - 1 do
    match gap.(i) with
    | Some (root, feature) when root = i && page_of.(i) >= 0 ->
        add Printable_rules.unsupported i
          (Printf.sprintf
             "This uses %s, which lfm's engine does not lay out yet: the PDF would show it \
              otherwise than a browser."
             feature)
          ~fix:
            (if String.starts_with ~prefix:"multi-column" feature then
               "Write the columns as a grid: display: grid; grid-template-columns: 1fr 1fr, the \
                content split into one element per column."
             else "Reach the same design without it.")
    | _ -> ()
  done;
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
  let place ?sample i rect what =
    let k = page_of.(i) in
    if k >= 0 && not bleed.(i) then
      if outside k rect then (
        if not (overflowing_ancestor i) then (
          Hashtbl.replace reported_overflow i ();
          add ?sample Printable_rules.overflow i (what ^ " runs off the page.")
            ~fix:"Shorten it, make it smaller, or move part of it to another page."))
      else if outside ~by:safe_px k rect then
        let x, y, w, h = rect and px, py, pw, ph = page_box k in
        let edge, gap =
          List.fold_left
            (fun (e, g) (e', g') -> if g' < g then (e', g') else (e, g))
            ("left", x -. px)
            [ ("top", y -. py); ("right", px +. pw -. (x +. w)); ("bottom", py +. ph -. (y +. h)) ]
        in
        add ?sample ~closest:(gap /. px_per_mm) Printable_rules.safe_margin i
          (Printf.sprintf "%s comes within 6.35 mm of the paper's %s edge." what edge)
          ~fix:
            "Keep it inside the page's padding (var(--safe)); a background meant to reach the edge \
             goes on an element with data-bleed."
  in
  let min_pt = min_text_pt ~digital:l.edition.edition.paper.digital in
  (* Contrast as printed: the text's colour, faded by every opacity around it, on what is painted
     under it: the measured ground where there is more than flat colour, else the nearest
     background colours, over white paper. *)
  let colours = Hashtbl.create 64 in
  let colour s =
    match Hashtbl.find_opt colours s with
    | Some c -> c
    | None ->
        let c = match C.parse s with c :: _ -> Some c | [] -> None in
        Hashtbl.replace colours s c;
        c
  in
  (* Each element's opacity with its ancestors', once: elements come after their parents. *)
  let fade = Array.make n 1. in
  for i = 0 to n - 1 do
    let own = Option.value ~default:1. (float_of_string_opt (v i p_opacity)) in
    let p = Dom.parent dom i in
    fade.(i) <- (if p >= 0 then own *. fade.(p) else own)
  done;
  let faded i = if i < 0 then 1. else fade.(i) in
  (* What is painted under a spot, below element [i]: every painted background covering the spot
     (ancestors, and siblings painted before, a data-bleed panel among them), the topmost last,
     composed over white paper. *)
  let backgrounds =
    List.filter_map
      (fun j ->
        match colour (v j p_background) with
        | Some c when c.alpha > 0. && S.paint d ~variant:0 j >= 0 && shows j ->
            Some
              ( S.paint d ~variant:0 j,
                j,
                { c with alpha = c.alpha *. faded j },
                S.box d ~variant:0 j )
        | _ -> None)
      (List.init n Fun.id)
    |> List.sort compare
  in
  (* By page: a page's own backgrounds, and those outside every page (the body's), which reach all. *)
  let by_page =
    let pages = Array.make (Array.length l.sections) [] in
    List.iter
      (fun ((_, j, _, _) as b) ->
        let k = page_of.(j) in
        if k >= 0 then pages.(k) <- b :: pages.(k)
        else Array.iteri (fun k l -> pages.(k) <- b :: l) pages)
      (List.rev backgrounds);
    pages
  in
  (* Where an element paints: inline text without a box of its own paints with the block around it. *)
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
      (fun under (order, j, (c : C.t), (bx, by, bw, bh)) ->
        if order <= mine && j <> except && x >= bx && x <= bx +. bw && y >= by && y <= by +. bh then
          C.over c under
        else under)
      C.white
      (if k >= 0 then by_page.(k) else backgrounds)
  in
  let contrast i (r : S.run) px =
    match colour (v i p_color) with
    | None -> ()
    | Some c ->
        let fg = { c with alpha = c.alpha *. faded i } in
        let verdict =
          match r.ground with
          | Some g -> Lfm_check.Contrast.judge ~fg ~flat:C.white ~varied:g ()
          | None ->
              Lfm_check.Contrast.judge ~fg
                ~flat:(ground i (r.x +. (r.w /. 2.), r.y +. (r.h /. 2.)))
                ()
        in
        let bold =
          match int_of_string_opt (v i p_weight) with Some w -> w >= 700 | None -> false
        in
        let need = Lfm_check.Contrast.need ~px ~bold in
        if verdict.ratio < need -. 0.005 then
          let on =
            if verdict.varied then
              Printf.sprintf "%s on an image or gradient, as %s as %s in places" (C.to_hex c)
                (if verdict.lighter then "light" else "dark")
                (C.to_hex verdict.ground)
            else Printf.sprintf "%s on %s" (C.to_hex verdict.ink) (C.to_hex verdict.ground)
          in
          add Printable_rules.contrast i
            (Printf.sprintf "Text has a contrast of %.1f:1 (%s); it needs %g:1." verdict.ratio on
               need)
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
            let words = String.trim (String.sub t.text r.start (r.stop - r.start)) in
            let sample = if Utf8.length words <= 32 then words else Utf8.sub words 0 31 ^ "…" in
            place ~sample i (r.x, r.y, r.w, r.h) "Text";
            let px = px (v i p_font_size) *. S.scale d ~variant:0 i in
            let size = pt_of_px px in
            contrast i r px;
            if Lfm_check.Text_size.under ~min:min_pt size && page_of.(i) >= 0 then
              add Printable_rules.text_size i
                (Printf.sprintf "Text prints at %s pt; %s needs %g pt."
                   (Lfm_check.Text_size.shown size)
                   (if l.edition.edition.paper.digital then "the tablet edition" else "paper")
                   min_pt)
                ~fix:"Make it larger, or say less."))
        t.runs;
      List.iter
        (fun (w : Lfm_check.Word_break.t) ->
          match
            Array.find_opt (fun (r : S.run) -> r.start <= w.break && w.break < r.stop) t.runs
          with
          | Some r when r.owner >= 0 && r.owner < n && shows r.owner && page_of.(r.owner) >= 0 ->
              add Printable_rules.broken_words r.owner
                (Printf.sprintf "\"%s\" breaks inside the word, with no hyphen."
                   (Lfm_check.Word_break.shown t.text w))
                ~fix:
                  "Let it hyphenate: hyphens: auto on the column (the language comes from lang); \
                   or give the word room: a wider column, a shorter word."
          | _ -> ())
        (Lfm_check.Word_break.broken t))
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
        let width = px (v i p_border_width.(side)) *. S.scale d ~variant:0 i in
        let style = v i p_border_style.(side) in
        if width > 0. && style <> "none" && style <> "hidden" then
          let colour =
            match C.parse (v i p_border_color.(side)) with c :: _ -> Some c | [] -> None
          in
          let opaque (c : C.t) = { c with alpha = 1. } in
          let fill =
            match C.parse (v i p_background) with
            | f :: _ when f.alpha > 0. -> Some (opaque f)
            | _ -> None
          in
          match colour with
          (* A border in its box's own fill colour is the box's edge, not a line. *)
          | Some c when c.alpha > 0. && fill <> Some (opaque c) ->
              place i (x, y, w, h) "A line";
              (* The line on what is painted beside it, outside its box. *)
              let spot =
                match side with
                | 0 -> (x +. (w /. 2.), y -. 1.)
                | 1 -> (x +. w +. 1., y +. (h /. 2.))
                | 2 -> (x +. (w /. 2.), y +. h +. 1.)
                | _ -> (x -. 1., y +. (h /. 2.))
              in
              let back = ground ~except:i i spot in
              let on_ground = C.over { c with alpha = c.alpha *. faded i } back in
              if pt_of_px width < min_line_pt -. 0.01 then
                add Printable_rules.lines i
                  (Printf.sprintf "A line is %s pt thin; printers drop lines under %s pt."
                     (Json.shortest_float (Float.round (pt_of_px width *. 100.) /. 100.))
                     (Json.shortest_float min_line_pt))
                  ~fix:"Make it 1px (0.75 pt) or thicker."
                (* As faint as 35 % grey on white paper (2.4:1) or fainter, on what it is printed on. *)
              else if C.ratio (C.luminance on_ground) (C.luminance back) < 2.4 then
                add Printable_rules.lines i
                  (if C.luminance back > 0.9 then
                     Printf.sprintf "A line in %s is lighter than 35 %% grey; printers drop it."
                       (C.to_hex on_ground)
                   else
                     Printf.sprintf "A line in %s shows too faintly on %s; printers drop it."
                       (C.to_hex on_ground) (C.to_hex back))
                  ~fix:"Make it stand out more: on white paper, #a6a6a6 or darker."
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
  (* Characters the named font lacks, judged as on pages: another of the printable's fonts drawing
     them is the page's warning; none of its fonts having them prints lfm's fallback or empty boxes. *)
  List.iter
    (fun (g : Lfm_check.Glyph_gaps.group) ->
      List.iter
        (fun i ->
          if g.drawn = "" then
            add Printable_rules.fonts i
              (Printf.sprintf "%s lacks %s: they would print in another font, or as empty boxes."
                 g.first (Text.quote g.chars))
              ~fix:"Use a font that has them, or name one that does after it in font-family."
          else
            add Lfm_check.Glyph_gaps.rule i
              (Lfm_check.Glyph_gaps.says g ^ ".")
              ~fix:Lfm_check.Glyph_gaps.fix)
        g.els)
    (Lfm_check.Glyph_gaps.groups dom (S.glyphs d));
  (* Paper used: on each page after the cover, the largest stretch of its height inside the safe
     margin that nothing is printed on (text, a line, a picture, a filled box; a page-wide
     background does not fill a page). *)
  let ink = Array.make (Array.length l.sections) [] in
  let mark i (y, h) =
    let k = page_of.(i) in
    if k >= 0 && h > 0. then ink.(k) <- (y, y +. h) :: ink.(k)
  in
  Array.iter
    (fun (t : S.text) ->
      Array.iter
        (fun (r : S.run) ->
          if r.owner >= 0 && r.owner < n && r.w > 0. && shows r.owner then mark r.owner (r.y, r.h))
        t.runs)
    (S.texts d ~variant:0);
  for i = 0 to n - 1 do
    let k = page_of.(i) in
    if k >= 0 && shows i && i <> l.sections.(k) then begin
      let x, y, w, h = S.box d ~variant:0 i in
      let _, _, pw, ph = page_box k in
      let picture = List.mem (Dom.name dom i) [ "img"; "svg"; "canvas"; "picture"; "video" ] in
      let filled = match C.parse (v i p_background) with c :: _ -> c.alpha > 0. | [] -> false in
      let lined =
        List.exists
          (fun side ->
            px (v i p_border_width.(side)) > 0.
            && not (List.mem (v i p_border_style.(side)) [ "none"; "hidden" ]))
          [ 0; 1; 2; 3 ]
      in
      ignore x;
      if (picture || lined || filled) && w *. h < 0.8 *. pw *. ph then mark i (y, h)
    end
  done;
  Array.iteri
    (fun k spans ->
      if k > 0 then begin
        let _, py, _, ph = page_box k in
        let top = py +. safe_px and bottom = py +. ph -. safe_px in
        let spans = List.sort compare spans in
        let gap, _ =
          List.fold_left
            (fun (gap, reached) (a, b) ->
              let a = Float.max a top and b = Float.min b bottom in
              if b <= a then (gap, reached) else (Float.max gap (a -. reached), Float.max reached b))
            (0., top) spans
        in
        let gap =
          Float.max gap
            (bottom -. List.fold_left (fun r (_, b) -> Float.max r (Float.min b bottom)) top spans)
        in
        let share = gap /. (bottom -. top) in
        if share > 1. /. 3. then
          add Printable_rules.space l.sections.(k)
            "The page leaves over a third of its height empty."
            ~fix:
              "Give its job the room: more rows or lines, larger boxes, or the next part moved up; \
               or join it with another thin page."
      end)
    ink;
  (* The page concept's look: typefaces from its Type, colours from its Palette (greys are black
     ink at a lower density, so they pass on paper). *)
  (match look with
  | None -> ()
  | Some (lk : Build.look) ->
      let faces =
        List.sort_uniq compare (List.concat_map Lfm_check.Concept_rules.families lk.families)
      in
      let allowed (c : C.t) = C.chroma c < 0.02 || Lfm_check.Concept_rules.declared lk.colors c in
      let has_text = Array.make n false in
      Array.iter
        (fun (t : S.text) ->
          Array.iter
            (fun (r : S.run) ->
              if r.owner >= 0 && r.owner < n && r.w > 0. then has_text.(r.owner) <- true)
            t.runs)
        (S.texts d ~variant:0);
      let colour i what value =
        match C.parse value with
        | c :: _ when c.alpha > 0. && lk.colors <> [] && not (allowed c) ->
            add Printable_rules.look i
              (Printf.sprintf "%s %s is not in concept.md's Palette." what (C.to_hex c))
              ~fix:"Use a colour of the concept's Palette, a tint of one, or a grey."
        | _ -> ()
      in
      for i = 0 to n - 1 do
        if shows i && page_of.(i) >= 0 then begin
          if has_text.(i) then begin
            if faces <> [] then
              List.iter
                (fun f ->
                  if not (List.mem f faces) then
                    add Printable_rules.look i
                      (Printf.sprintf "Typeface %s is not in concept.md's Type." (Text.quote f))
                      ~fix:
                        "Set the text in a typeface the concept declares, or add it to Type first.")
                (Lfm_check.Concept_rules.families (v i p_font_family));
            colour i "Text colour" (v i p_color)
          end;
          colour i "Background" (v i p_background);
          for side = 0 to 3 do
            let style = v i p_border_style.(side) in
            if px (v i p_border_width.(side)) > 0. && style <> "none" && style <> "hidden" then
              colour i "Line colour" (v i p_border_color.(side))
          done
        end
      done);
  List.rev_map
    (fun ((rule, (at : Html.at), what) as key) ->
      let pages, fix, sample, closest = Hashtbl.find groups key in
      let pages = List.filter (fun p -> p > 0) pages in
      let what = String.sub what 0 (String.length what - 1) in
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
      let message =
        if pages = [] then what ^ "." else Printf.sprintf "%s (%s)." what (pages_text pages)
      in
      if at.file = "" then Rule.at rule file message ~fix
      else Rule.at rule at.file ~line:at.line message ~fix)
    !order
