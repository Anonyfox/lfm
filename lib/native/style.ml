(* The style model: Blitz through native/rust/src/style.rs. The answer is read strictly into flat
   arrays: values are string ids into one table, identical rows of values stored once. *)
open Engine

type file = { url : string; data : string }
type input = { html : string; base : string; sheets : string list }
type critical = Split of string | Kept of string | Failed of string

type problem_kind =
  | Uncaught
  | Console
  | Not_found
  | Unverified
  | Deprecated
  | Cookie_written
  | Blocking_listener
  | Scroll_layout
  | Frame_loop
  | Fast_timer
  | Offscreen_video

type problem = { kind : problem_kind; message : string; el : int; count : int }
type moving = { el : int; label : string; how : string }
type stretch = { width : int; height : int; from : float; upto : float; faint : bool }
type moved = { el : int; by : [ `Scroll | `Script ] }
type response = { el : int; event : string; changed : int }
type metrics = { fcp : float; lcp : float; si : float; tbt : float; tti : float; cls : float }

type script = {
  problems : problem list;
  off : int * bool;
  on : int * bool;
  reduced : moving list option;
  empty : stretch list option;
  layouts : int;
  reads : string list;
  moved : moved list;
  responds : response list;
}

type source = Url of { url : string; format : string } | Local of string

type face = {
  owner : int;
  sheet : string;
  line : int;
  conditional : bool;
  family : string;
  display : string;
  unicode_range : string;
  sources : source list;
}

type run = {
  start : int;
  stop : int;
  owner : int;
  line : int;
  x : float;
  y : float;
  w : float;
  h : float;
  ground : (float * float * float) option;
}

type text = {
  root : int;
  text : string;
  lines : (int * int) array;
  runs : run array;
  inks : (int * (float * float * float * float)) array;
}

type glyph = { el : int; first : string; drawn : string; chars : string }

type doc = {
  elements : int;
  slots : int array;
      (** The layout each variant is: variants that cannot differ share one. A printed document is
          one paper, so every variant a page has reads it. *)
  layouts : int;  (** How many the arrays below hold. *)
  props : int;
  strings : string array;
  names : int array;
  rows : int array;  (** Row [r]'s values: [rows.(r * props + p)]. *)
  row_of : int array;  (** [row_of.(l * elements + el)], [-1] when not rendered. *)
  boxes : float array;  (** Five per element and layout: the box, then the scale. *)
  paints : int array;  (** [paints.(l * elements + el)]: paint order, [-1] when not painted. *)
  animations : (string, int * string) Hashtbl.t;
      (** Each animation used: 1 moves things, 2 starts invisible. *)
  custom : (string * string) list;  (** The root's and body's custom properties, any variant. *)
  faces : face list;
  lifted : int;  (** Elements a [:hover] rule moves up. *)
  lifted_first : int;  (** The first of them in document order, [-1] for none. *)
  pseudos : (int, int) Hashtbl.t;  (** Owner * 2 + kind (0 ::before, 1 ::after) to its index. *)
  pseudo_rows : int array;  (** [pseudo_rows.(p * layouts + l)], [-1] without a box. *)
  pseudo_boxes : float array;  (** Four per pseudo-element and layout. *)
  base : string;  (** The URL the page was styled at. *)
  texts : text array array;  (** Each layout's inline roots. *)
  glyphs : glyph list;
  critical : critical option;  (** The blocking stylesheets split, when asked. *)
  script : script option;  (** The page with its scripts run, when it has any. *)
  metrics : (metrics, string) result;  (** Lighthouse's metrics (Lantern), or why not. *)
  selected : (int list, string) result option;  (** What the asked selector matched. *)
  asked : string array;  (** The longhands [rows] hold, in order. *)
  painted : (int * int * string) option;
      (** The page at the desktop in light, painted at a quarter scale: width, height, RGB rows. *)
}

let viewports = [ (390, 844); (768, 1024); (1440, 900) ]
let variants = (2 * List.length viewports) + 1

(* The answer's binary part, every count checked against what is left. *)
let read ~print s =
  let n = String.length s in
  let pos = ref 0 in
  let u32 () =
    if n - !pos < 4 then malformed "the styles end inside a number";
    let v = Int32.to_int (String.get_int32_le s !pos) land 0xFFFF_FFFF in
    pos := !pos + 4;
    v
  in
  let count each =
    let c = u32 () in
    if c > (n - !pos) / each then malformed "a count larger than the styles hold";
    c
  in
  let elements = u32 () in
  let sent = Array.init (count 4) (fun _ -> u32 ()) in
  let layouts = u32 () in
  if layouts = 0 || Array.exists (fun l -> l >= layouts) sent then
    malformed "a variant of no layout";
  let slots =
    if print then Array.make variants 0
    else if Array.length sent = variants then sent
    else malformed "another number of variants than asked"
  in
  let props = u32 () in
  let strings =
    Array.init (count 4) (fun _ ->
        let len = count 1 in
        let r = String.sub s !pos len in
        pos := !pos + len;
        r)
  in
  let id () =
    let i = u32 () in
    if i >= Array.length strings then malformed "a string id outside the table";
    i
  in
  if elements > (n - !pos) / 4 then malformed "more elements than the styles hold";
  let names = Array.init elements (fun _ -> id ()) in
  let r = count (4 * max 1 props) in
  let rows = Array.init (r * props) (fun _ -> id ()) in
  if layouts > (n - !pos) / (28 * max 1 elements) then
    malformed "fewer rows and boxes than elements";
  let row_of =
    Array.init (layouts * elements) (fun _ ->
        let x = u32 () in
        if x = 0xFFFF_FFFF then -1 else if x >= r then malformed "a row id outside the table" else x)
  in
  let boxes =
    Array.init
      (5 * layouts * elements)
      (fun _ ->
        let f = Int32.float_of_bits (String.get_int32_le s !pos) in
        pos := !pos + 4;
        f)
  in
  let paints =
    Array.init (layouts * elements) (fun _ -> match u32 () with 0xFFFF_FFFF -> -1 | x -> x)
  in
  let animations = Hashtbl.create 4 in
  for _ = 1 to count 8 do
    let name = strings.(id ()) in
    let flags = u32 () in
    Hashtbl.replace animations name (flags, strings.(id ()))
  done;
  let custom =
    List.init (count 8) (fun _ ->
        let name = strings.(id ()) in
        (name, strings.(id ())))
  in
  let faces =
    List.init (count 32) (fun _ ->
        let owner = u32 () in
        let owner = if owner = 0xFFFF_FFFF || owner >= elements then -1 else owner in
        let sheet = strings.(id ()) in
        let line = u32 () in
        let conditional = u32 () <> 0 in
        let family = strings.(id ()) in
        let display = strings.(id ()) in
        let unicode_range = strings.(id ()) in
        let sources =
          List.init (count 12) (fun _ ->
              let local = u32 () <> 0 in
              let v = strings.(id ()) in
              let format = strings.(id ()) in
              let unquote v =
                let n = String.length v in
                if n >= 2 && v.[0] = '"' && v.[n - 1] = '"' then String.sub v 1 (n - 2) else v
              in
              if local then Local (unquote v) else Url { url = v; format = unquote format })
        in
        { owner; sheet; line; conditional; family; display; unicode_range; sources })
  in
  let lifted = u32 () in
  let lifted_first =
    match u32 () with
    | 0xFFFF_FFFF -> -1
    | x when x < elements -> x
    | _ -> malformed "a lifted element outside the page"
  in
  let pseudos = Hashtbl.create 8 in
  let np = count 8 in
  if np > (n - !pos) / (8 + (20 * layouts)) then
    malformed "more pseudo-elements than the styles hold";
  let pseudo_rows = Array.make (np * layouts) (-1)
  and pseudo_boxes = Array.make (np * layouts * 4) 0. in
  for p = 0 to np - 1 do
    let owner = u32 () in
    let kind = u32 () in
    if owner >= elements || kind > 1 then malformed "a pseudo-element of no element";
    Hashtbl.replace pseudos ((owner * 2) + kind) p;
    for v = 0 to layouts - 1 do
      let x = u32 () in
      pseudo_rows.((p * layouts) + v) <-
        (if x = 0xFFFF_FFFF then -1
         else if x >= r then malformed "a row id outside the table"
         else x)
    done;
    for k = 0 to (4 * layouts) - 1 do
      pseudo_boxes.((p * layouts * 4) + k) <- Int32.float_of_bits (String.get_int32_le s !pos);
      pos := !pos + 4
    done
  done;
  let f32 () =
    if n - !pos < 4 then malformed "the styles end inside a number";
    let f = Int32.float_of_bits (String.get_int32_le s !pos) in
    pos := !pos + 4;
    f
  in
  let texts =
    Array.init layouts (fun _ ->
        Array.init (count 12) (fun _ ->
            let root = u32 () in
            if root >= elements then malformed "a text of no element";
            let text = strings.(id ()) in
            let len = String.length text in
            let range () =
              let a = u32 () in
              let b = u32 () in
              if a > b || b > len then malformed "a range outside its text";
              (a, b)
            in
            let lines = Array.init (count 8) (fun _ -> range ()) in
            let runs =
              Array.init (count 44) (fun _ ->
                  let start, stop = range () in
                  let owner =
                    match u32 () with
                    | 0xFFFF_FFFF -> -1
                    | o when o < elements -> o
                    | _ -> malformed "a run of no element"
                  in
                  let line = u32 () in
                  if line >= Array.length lines then malformed "a run on no line";
                  let x = f32 () in
                  let y = f32 () in
                  let w = f32 () in
                  let h = f32 () in
                  let lo = f32 () in
                  let mid = f32 () in
                  let hi = f32 () in
                  let ground = if lo < 0. then None else Some (lo, mid, hi) in
                  { start; stop; owner; line; x; y; w; h; ground })
            in
            let inks =
              Array.init (count 20) (fun _ ->
                  let el = u32 () in
                  if el >= elements then malformed "an ink of no element";
                  let r = f32 () in
                  let g = f32 () in
                  let b = f32 () in
                  let a = f32 () in
                  (el, (r, g, b, a)))
            in
            { root; text; lines; runs; inks }))
  in
  let glyphs =
    List.init (count 16) (fun _ ->
        let el = u32 () in
        if el >= elements then malformed "a missing glyph of no element";
        let family = strings.(id ()) in
        let drawn = strings.(id ()) in
        { el; first = family; drawn; chars = strings.(id ()) })
  in
  if !pos <> n then malformed "bytes after the styles";
  {
    elements;
    slots;
    layouts;
    props;
    strings;
    names;
    rows;
    row_of;
    boxes;
    paints;
    animations;
    custom;
    faces;
    lifted;
    lifted_first;
    pseudos;
    pseudo_rows;
    pseudo_boxes;
    base = "";
    critical = None;
    script = None;
    metrics = Error "not computed";
    selected = None;
    asked = [||];
    painted = None;
    texts;
    glyphs;
  }

(* The probe of a page's scripts (native/rust/src/script.rs). *)
let read_script v =
  let pair k =
    match req k v with
    | `List [ `Int words; `Bool heading ] -> (words, heading)
    | _ -> malformed (k ^ " is not [words, heading]")
  in
  {
    problems =
      List.map
        (fun p ->
          {
            kind =
              (match str "kind" p with
              | "error" -> Uncaught
              | "console" -> Console
              | "request" -> Not_found
              | "unverified" -> Unverified
              | "deprecated" -> Deprecated
              | "cookie" -> Cookie_written
              | "passive" -> Blocking_listener
              | "scroll-layout" -> Scroll_layout
              | "frame-loop" -> Frame_loop
              | "interval" -> Fast_timer
              | "video" -> Offscreen_video
              | k -> malformed ("an unknown script problem " ^ k));
            message = str "message" p;
            el = int "el" p;
            count = int "count" p;
          })
        (list "problems" v);
    off = pair "off";
    on = pair "on";
    reduced =
      Option.map
        (function
          | `List l ->
              List.map (fun m -> { el = int "el" m; label = str "label" m; how = str "how" m }) l
          | _ -> malformed "reduced is not a list")
        (opt "reduced" v);
    empty =
      Option.map
        (function
          | `List l ->
              List.map
                (fun x ->
                  let num k =
                    match req k x with
                    | `Int i -> float_of_int i
                    | `Float f -> f
                    | _ -> malformed (k ^ " is not a number")
                  in
                  {
                    width = int "width" x;
                    height = int "height" x;
                    from = num "from";
                    upto = num "to";
                    faint = bool "faint" x;
                  })
                l
          | _ -> malformed "empty is not a list")
        (opt "empty" v);
    layouts = int "layouts" v;
    reads =
      List.map (function `String s -> s | _ -> malformed "a read is not a URL") (list "reads" v);
    moved =
      List.map
        (fun m ->
          {
            el = int "el" m;
            by =
              (match str "how" m with
              | "scroll" -> `Scroll
              | "script" -> `Script
              | h -> malformed ("moved by " ^ h));
          })
        (list "moved" v);
    responds =
      List.map
        (fun r -> { el = int "el" r; event = str "event" r; changed = int "changed" r })
        (list "responds" v);
  }

let relayout =
  [ "width"; "height"; "min-width"; "min-height"; "max-width"; "max-height"; "top"; "left"; "right";
    "bottom"; "inset"; "margin"; "margin-top"; "margin-right"; "margin-bottom"; "margin-left";
    "padding"; "padding-top"; "padding-right"; "padding-bottom"; "padding-left"; "border-width";
    "border-top-width"; "border-right-width"; "border-bottom-width"; "border-left-width"; "font-size";
    "line-height"; "letter-spacing"; "word-spacing"; "flex-basis"; "flex-grow"; "flex-shrink"; "gap";
    "row-gap"; "column-gap"; "grid-template-columns"; "grid-template-rows" ]
[@@ocamlformat "disable"]

let compute ?(par = Lfm_par.sequential) ?(files = []) ?(paths = []) ?(sizes = [])
    ?(split_any = false) ?select ?(expand = false) ?print ?(interact = fun _ -> true) ~props docs =
  if docs = [] then Ok []
  else
    let viewports = match print with Some p -> [ p ] | None -> viewports in
    let w = Frame.writer () in
    let request =
      Frame.encode w
        (`Assoc
           [
             ("props", `List (List.map (fun p -> `String p) props));
             ("relayout", `List (List.map (fun p -> `String p) relayout));
             ("viewports", `List (List.map (fun (a, b) -> `List [ `Int a; `Int b ]) viewports));
             ( "files",
               `List
                 (List.map
                    (fun f -> `Assoc [ ("url", `String f.url); ("data_blob", Frame.blob w f.data) ])
                    files) );
             ("paths", `List (List.map (fun p -> `String p) paths));
             ("sizes", `List (List.map (fun (u, n) -> `List [ `String u; `Int n ]) sizes));
             ("split_any", `Bool split_any);
             ("select", match select with Some s -> `String s | None -> `Null);
             ("expand", `Bool expand);
             ("print", `Bool (print <> None));
             ( "docs",
               `List
                 (List.map
                    (fun (k, d) ->
                      `Assoc
                        [
                          ("html_blob", Frame.blob w d.html);
                          ("base", `String d.base);
                          ("sheets", `List (List.map (fun u -> `String u) d.sheets));
                          ("interact", `Bool (interact k));
                        ])
                    docs) );
           ])
    in
    call "the style engine" style_compute request (fun v blob ->
        if int "variants" v <> (2 * List.length viewports) + 1 then
          malformed "another number of variants than asked";
        let asked =
          Array.of_list
            (List.map
               (function `String s -> s | _ -> malformed "a property name")
               (list "props" v))
        in
        if (not expand) && Array.length asked <> List.length props then
          malformed "another number of properties than asked";
        (* Each page's answer is JSON of its own: read on every domain. *)
        paired "docs" docs (list "docs" v)
        |> Lfm_par.map par (fun ((k, (d : input)), r) ->
            let x =
              match Lfm_base.Json.of_string (blob r "doc_blob") with
              | Ok x -> x
              | Error e -> malformed ("a page's answer is no JSON: " ^ e)
            in
            ( (k, d.base, asked),
              match opt_str "error" x with
              | Some e -> Error e
              | None ->
                  let critical =
                    match (opt_str "critical" x, opt_str "critical_why" x) with
                    | None, _ -> None
                    | Some "split", _ -> Some (Split (blob x "critical_blob"))
                    | Some "kept", Some why -> Some (Kept why)
                    | Some "failed", Some why -> Some (Failed why)
                    | Some other, _ -> malformed ("an unknown critical answer " ^ other)
                  in
                  let metrics =
                    match (opt "metrics" x, opt_str "metrics_error" x) with
                    | Some m, _ ->
                        let num k =
                          match req k m with
                          | `Int i -> float_of_int i
                          | `Float f -> f
                          | _ -> malformed (k ^ " is not a number")
                        in
                        Ok
                          {
                            fcp = num "fcp";
                            lcp = num "lcp";
                            si = num "si";
                            tbt = num "tbt";
                            tti = num "tti";
                            cls = num "cls";
                          }
                    | None, Some e -> Error e
                    | None, None when print <> None -> Error "a printed document has no load"
                    | None, None -> malformed "no metrics"
                  in
                  let selected =
                    match (opt "selected" x, opt_str "select_error" x) with
                    | Some (`List l), _ ->
                        Some
                          (Ok
                             (List.map
                                (function `Int i -> i | _ -> malformed "a selected index")
                                l))
                    | Some _, _ -> malformed "selected is not a list"
                    | None, Some e -> Some (Error e)
                    | None, None -> None
                  in
                  let painted =
                    match opt "paint" x with
                    | Some (`List [ `Int w; `Int h ]) -> Some (w, h, blob x "paint_blob")
                    | Some _ -> malformed "paint is not a size"
                    | None -> None
                  in
                  Ok
                    ( blob x "styles_blob",
                      critical,
                      Option.map read_script (opt "script" x),
                      metrics,
                      selected,
                      painted ) )))
    |> Result.map
         (Lfm_par.map par (fun ((k, base, asked), r) ->
              ( k,
                Result.bind r (fun (s, critical, script, metrics, selected, painted) ->
                    match read ~print:(print <> None) s with
                    | d when d.props <> Array.length asked ->
                        Error
                          "the style engine answered malformed styles: another number of properties"
                    | d -> Ok { d with base; critical; script; metrics; selected; asked; painted }
                    | exception Malformed what ->
                        Error ("the style engine answered malformed styles: " ^ what)) )))

let longhands props =
  let w = Frame.writer () in
  let request =
    Frame.encode w
      (`Assoc
         [
           ("props", `List (List.map (fun p -> `String p) props));
           ("viewports", `List (List.map (fun (a, b) -> `List [ `Int a; `Int b ]) viewports));
           ("files", `List []);
           ("expand", `Bool true);
           ("docs", `List []);
         ])
  in
  (* The engine's own refusal is the answer: it names the property, nothing failed. *)
  let engine = "the style engine" in
  call engine style_compute request (fun v _ ->
      List.map (function `String s -> s | _ -> malformed "a property name") (list "props" v))
  |> Result.map_error (fun e ->
      let failed = engine ^ " failed: " in
      if String.starts_with ~prefix:failed e then
        String.sub e (String.length failed) (String.length e - String.length failed)
      else e)

let elements d = d.elements
let name_of d i = d.strings.(d.names.(i))
let name = name_of
let on d variant = d.slots.(variant)
let layout d ~variant = on d variant
let rendered d ~variant i = d.row_of.((on d variant * d.elements) + i) >= 0
let row d ~variant i = d.row_of.((on d variant * d.elements) + i)

let value d ~variant i p =
  let r = d.row_of.((on d variant * d.elements) + i) in
  if r < 0 then "" else d.strings.(d.rows.((r * d.props) + p))

type animation = { moves : bool; starts_hidden : bool; relayout : string option }

let animation d name =
  Option.map
    (fun (f, relayout) ->
      {
        moves = f land 1 <> 0;
        starts_hidden = f land 2 <> 0;
        relayout = (if relayout = "" then None else Some relayout);
      })
    (Hashtbl.find_opt d.animations name)

let glyphs d = d.glyphs
let custom d = d.custom
let faces d = d.faces
let base d = d.base
let critical d = d.critical
let script d = d.script
let metrics d = d.metrics
let selected d = d.selected
let painted d = d.painted
let props d = d.asked
let hover_lifted d = (d.lifted, if d.lifted_first < 0 then None else Some d.lifted_first)

type pseudo = Before | After

let pseudo_row d ~variant i kind =
  match Hashtbl.find_opt d.pseudos ((i * 2) + match kind with Before -> 0 | After -> 1) with
  | Some p -> d.pseudo_rows.((p * d.layouts) + on d variant)
  | None -> -1

let pseudo_value d ~variant i kind p =
  let r = pseudo_row d ~variant i kind in
  if r < 0 then "" else d.strings.(d.rows.((r * d.props) + p))

let pseudo_box d ~variant i kind =
  match Hashtbl.find_opt d.pseudos ((i * 2) + match kind with Before -> 0 | After -> 1) with
  | Some p ->
      let k = 4 * ((p * d.layouts) + on d variant) in
      (d.pseudo_boxes.(k), d.pseudo_boxes.(k + 1), d.pseudo_boxes.(k + 2), d.pseudo_boxes.(k + 3))
  | None -> (0., 0., 0., 0.)

let box d ~variant i =
  let k = 5 * ((on d variant * d.elements) + i) in
  (d.boxes.(k), d.boxes.(k + 1), d.boxes.(k + 2), d.boxes.(k + 3))

let[@inline] box_at d ~variant i c = d.boxes.((5 * ((on d variant * d.elements) + i)) + c)

let covers d ~variant i x y =
  let k = 5 * ((on d variant * d.elements) + i) in
  let bx = d.boxes.(k) and by = d.boxes.(k + 1) in
  x >= bx && x <= bx +. d.boxes.(k + 2) && y >= by && y <= by +. d.boxes.(k + 3)

let texts d ~variant = d.texts.(on d variant)
let paint d ~variant i = d.paints.((on d variant * d.elements) + i)
let scale d ~variant i = d.boxes.((5 * ((on d variant * d.elements) + i)) + 4)

(* The model of a tree an edit only inserted elements into: [from.(j)] is new element [j]'s index
   before the edit, or [-1] for an inserted one, named [names.(j)]. *)
let realign d ~from ~names =
  let n = Array.length from in
  let back = Array.make d.elements (-1) in
  Array.iteri (fun j i -> if i >= 0 then back.(i) <- j) from;
  let moved i = if i < 0 then i else back.(i) in
  let strings = Array.append d.strings names in
  let per_layout ~width ~none a =
    Array.init
      (d.layouts * n * width)
      (fun k ->
        let v = k / (n * width) and j = k / width mod n and c = k mod width in
        let i = from.(j) in
        if i < 0 then none else a.((((v * d.elements) + i) * width) + c))
  in
  let pseudos = Hashtbl.create (Hashtbl.length d.pseudos) in
  Hashtbl.iter
    (fun key p -> Hashtbl.replace pseudos ((moved (key / 2) * 2) + (key mod 2)) p)
    d.pseudos;
  {
    d with
    elements = n;
    strings;
    names = Array.mapi (fun j i -> if i < 0 then Array.length d.strings + j else d.names.(i)) from;
    row_of = per_layout ~width:1 ~none:(-1) d.row_of;
    boxes = per_layout ~width:5 ~none:0. d.boxes;
    paints = per_layout ~width:1 ~none:(-1) d.paints;
    faces = List.map (fun (f : face) -> { f with owner = moved f.owner }) d.faces;
    lifted_first = moved d.lifted_first;
    glyphs = List.map (fun (g : glyph) -> { g with el = moved g.el }) d.glyphs;
    selected = Option.map (Result.map (List.map moved)) d.selected;
    pseudos;
    texts =
      Array.map
        (Array.map (fun t ->
             {
               t with
               root = moved t.root;
               runs = Array.map (fun r -> { r with owner = moved r.owner }) t.runs;
               inks = Array.map (fun (el, c) -> (moved el, c)) t.inks;
             }))
        d.texts;
  }

(* ── Tests: through the real archive ── *)

let%fixture styled ?(files = []) ~props html =
  match compute ~files ~props [ ((), { html; base = "https://x.dev/p/"; sheets = [] }) ] with
  | Ok [ ((), Ok d) ] -> d
  | Ok [ ((), Error e) ] | Error e -> failwith e
  | Ok _ -> failwith "shape"

let%fixture find d name =
  let rec go i =
    if i >= d.elements then failwith name else if name_of d i = name then i else go (i + 1)
  in
  go 0

let%test
    "the cascade as browsers compute it: linked sheets, var(), media queries, dark mode [budget \
     400ms: first document]" =
  let d =
    styled
      ~files:
        [
          {
            url = "https://x.dev/s.css";
            data = "p{color:var(--ink)} @media (min-width:700px){p{font-size:20px}}";
          };
        ]
      ~props:[ "color"; "font-size"; "display"; "animation-name" ]
      {|<!doctype html><html><head><link rel=stylesheet href="/s.css"><style>:root{--ink:#123456} @media (prefers-color-scheme: dark){:root{--ink:white}} .gone{display:none} @keyframes slide{from{opacity:0;transform:translateY(8px)}to{opacity:1}} @media (prefers-reduced-motion: no-preference){s{animation-name:slide}} @media (prefers-reduced-motion: reduce){s{animation-name:none}}</style></head><body><p>x</p><div class=gone><i>hidden</i></div><template><b>t</b></template><u hidden>h</u><s>m</s></body></html>|}
  in
  let p = find d "p" and i = find d "i" and b = find d "b" in
  value d ~variant:0 p 0 = "rgb(18, 52, 86)"
  && value d ~variant:3 p 0 = "rgb(255, 255, 255)"
  && value d ~variant:0 p 1 = "16px"
  && value d ~variant:1 p 1 = "20px"
  && rendered d ~variant:0 p
  && (not (rendered d ~variant:0 i))
  && (not (rendered d ~variant:0 b))
  && value d ~variant:0 i 0 = ""
  && b > find d "template"
  && (not (rendered d ~variant:0 (find d "u")))
  && value d ~variant:0 (find d "s") 3 = "slide"
  && value d ~variant:6 (find d "s") 3 = "none"
  && animation d "slide" = Some { moves = true; starts_hidden = true; relayout = None }
  && animation d "nope" = None
  && List.assoc_opt "--ink" (custom d) = Some "#123456"
  && faces d = []
  && List.assoc_opt "--ink" (List.rev (custom d)) = Some "white"

let%test "font faces as Stylo reads them: imports, conditions, resolved sources" =
  let d =
    styled
      ~files:[ { url = "https://x.dev/f.css"; data = "@font-face{font-family:B;src:url(b.woff)}" } ]
      ~props:[ "color" ]
      {|<style>@import "/f.css"; @font-face{font-family:"A Serif";src:local(A),url(fonts/a.woff2) format("woff2");font-display:swap;unicode-range:U+0-FF} @media (min-width:1px){@font-face{font-family:C;src:url(c.ttf);font-display:bogus}}</style><p>x|}
  in
  match List.sort (fun a b -> compare a.family b.family) (faces d) with
  | [ a; b; c ] ->
      a.family = "A Serif" && a.display = "swap" && a.unicode_range <> ""
      && a.sources = [ Local "A"; Url { url = "https://x.dev/p/fonts/a.woff2"; format = "woff2" } ]
      && name_of d a.owner = "style"
      && (not a.conditional)
      && b.sources = [ Url { url = "https://x.dev/b.woff"; format = "" } ]
      && b.sheet = "https://x.dev/f.css"
      && name_of d b.owner = "style"
      && c.conditional && c.display = ""
      && base d = "https://x.dev/p/"
  | l ->
      List.iter (fun f -> prerr_endline (f.family ^ " " ^ f.display ^ " " ^ f.sheet)) l;
      false

let%test "boxes follow each viewport; elements are in lfm's order" =
  let d =
    styled ~props:[ "width" ]
      "<body style=margin:0><main><p>a</p><section><h1>b</h1></section></main>"
  in
  let main = find d "main" in
  let _, _, w0, _ = box d ~variant:0 main and _, _, w2, _ = box d ~variant:2 main in
  let _, y, _, h = box d ~variant:0 (find d "h1") in
  w0 = 390. && w2 = 1440. && y > 0. && h > 0.
  && List.init (elements d) (name_of d) = [ "html"; "head"; "body"; "main"; "p"; "section"; "h1" ]

let%test
    "a table cell's height is a minimum: the row grows with a cell's content, every cell of it \
     with the row" =
  let d =
    styled ~props:[ "height" ]
      "<style>body{margin:0;font:14px/19px \
       sans-serif;width:600px}table{border-collapse:collapse}td{padding:0;height:32px;vertical-align:top}</style><table><tr><td \
       style=width:100px>Meldung der Kasse beim \
       Finanzamt</td><td>x</td></tr><tr><td>y</td><td>z</td></tr></table>"
  in
  let tds = List.filter (fun i -> name_of d i = "td") (List.init (elements d) Fun.id) in
  match
    List.map
      (fun i ->
        let _, _, _, h = box d ~variant:0 i in
        h)
      tds
  with
  | [ a; b; c; e ] -> a >= 57. && a = b && c = 32. && e = 32.
  | _ -> false

let%test
    "automatic table layout: every row's cell widths count, so a header row without widths keeps \
     them; the auto column takes what is left; no column is narrower than its longest word" =
  let narrow =
    styled ~props:[ "width" ]
      "<style>body{margin:0;font:14px/19px \
       sans-serif;width:600px}table{border-collapse:collapse;width:100%}td{padding:0}</style><table><tr><td \
       style=width:20px>Lebensmittelkontrolle</td><td>x</td></tr></table>"
  in
  let first = List.find (fun i -> name_of narrow i = "td") (List.init (elements narrow) Fun.id) in
  let _, _, word, _ = box narrow ~variant:0 first in
  word > 100.
  &&
  let d =
    styled ~props:[ "width" ]
      "<style>body{margin:0;font:14px/19px \
       sans-serif;width:600px}table{border-collapse:collapse;width:100%}td,th{padding:0 \
       8px}</style><table><thead><tr><th>Papier</th><th>Darauf \
       achten</th><th>Notiz</th></tr></thead><tbody><tr><td style=width:100px>Meldung der Kasse \
       beim Finanzamt</td><td style=width:200px>Seit 2025</td><td></td></tr></tbody></table>"
  in
  let tds = List.filter (fun i -> name_of d i = "td") (List.init (elements d) Fun.id) in
  List.map
    (fun i ->
      let _, _, w, _ = box d ~variant:0 i in
      w)
    tds
  = [ 116.; 216.; 268. ]

let%test
    "a table taller than its rows shares the extra height in proportion to the rows' heights, as \
     in Chrome; a row with a height keeps it while the others take the rest" =
  let heights html =
    let d = styled ~props:[ "height" ] html in
    List.filter_map
      (fun i ->
        if name_of d i = "tr" then
          let _, _, _, h = box d ~variant:0 i in
          Some h
        else None)
      (List.init (elements d) Fun.id)
  in
  let style =
    "<style>body{margin:0;font:14px/20px \
     sans-serif;width:600px}table{border-collapse:collapse;height:400px}td{padding:0;vertical-align:top}</style>"
  in
  (* Chrome: 57.1, 114.3, 228.6 and 30, 123.3, 246.7. *)
  heights
    (style
   ^ "<table><tr><td>a</td></tr><tr><td>a<br>b</td></tr><tr><td>a<br>b<br>c<br>d</td></tr></table>"
    )
  = [ 57.; 114.; 229. ]
  && heights
       (style
      ^ "<table><tr \
         style=height:30px><td>a</td></tr><tr><td>a<br>b</td></tr><tr><td>a<br>b<br>c<br>d</td></tr></table>"
       )
     = [ 30.; 123.; 247. ]

let%test
    "vertical text in a table cell with a height wraps at it, as in Chrome: a vertical child at \
     the cell's content box, a vertical cell at its own border box, both at a taller row's height" =
  let long = "Lebensmittel Kontrolle der Kasse beim Finanzamt und so weiter" in
  let size html name =
    let d =
      styled ~props:[ "height" ]
        ("<style>body{margin:0;font:14px/20px \
          sans-serif;width:600px}table{border-collapse:collapse}td{padding:0;vertical-align:top}</style><table><tr>"
       ^ html ^ "</tr></table>")
    in
    let _, _, w, h = box d ~variant:0 (find d name) in
    (w, h)
  in
  let vertical = "writing-mode:vertical-rl" in
  let child_w, child_h =
    size
      ("<td style=\"height:100px;padding:10px\"><div style=" ^ vertical ^ ">" ^ long ^ "</div></td>")
      "div"
  and _, cell_h =
    size
      ("<td style=\"height:100px;padding:10px\"><div style=" ^ vertical ^ ">" ^ long ^ "</div></td>")
      "td"
  and own_w, own_h =
    size ("<td style=\"height:100px;padding:10px;" ^ vertical ^ "\">" ^ long ^ "</td>") "td"
  and _, bordered_h =
    size
      ("<td style=\"height:100px;padding:10px;border:2px solid;" ^ vertical ^ "\">" ^ long ^ "</td>")
      "td"
  and tall_w, tall_h =
    size
      ("<td style=height:100px><div style=" ^ vertical ^ ">" ^ long
     ^ "</div></td><td><p style=\"height:300px;margin:0\"></p></td>")
      "div"
  in
  (* Chrome: the child 100 × 100 in a 120 high cell; the vertical cell 120 × 120, bordered 122 high
     (half of each collapsed edge); in a 300 high row the child 40 × 300. Before, neither wrapped. *)
  child_h = 100. && child_w >= 60. && cell_h = 120. && own_h = 120. && own_w >= 80.
  && bordered_h = 122. && tall_h = 300. && tall_w >= 40.

let%test "boxes are where things show: transforms, inline fragments, SVG internals; text measures" =
  let d =
    styled ~props:[ "width" ]
      "<body style=margin:0><p style=\"width:100px;margin:0\">aaa <a href=#>two words link \
       here</a> bb</p><div style=\"width:50px;transform:translateX(30px) scale(2)\">x</div><svg \
       viewBox=\"0 0 100 50\" width=\"200\" style=\"display:block\"><defs><rect id=r width=\"9\" \
       height=\"9\"/></defs><g transform=\"translate(10 5)\"><rect width=\"20\" \
       height=\"10\"/></g><text y=\"40\" font-size=\"10\">label</text></svg>"
  in
  let at n = find d n in
  let ax, _, aw, ah = box d ~variant:0 (at "a") in
  let dx, _, dw, _ = box d ~variant:0 (at "div") in
  let _, sy, _, _ = box d ~variant:0 (at "svg") in
  let gx, gy, gw, gh = box d ~variant:0 (at "g") in
  let _, _, tw, th = box d ~variant:0 (at "text") in
  let _, _, dfw, _ = box d ~variant:0 (at "defs") in
  ax >= 0. && aw > 20.
  && ah > 30. (* the link wraps: two lines or more *)
  && dx = 5. && dw = 100.
  && scale d ~variant:0 (at "div") = 2.
  && gx = 20.
  && gy = sy +. 10.
  && gw = 40. && gh = 20.
  && scale d ~variant:0 (at "text") = 2.
  && tw > 0. && th > 0. && dfw = 0.

let%test
    "inline padding, border and margin take room as in browsers; a border styled none takes none; \
     an edge wraps with its word" =
  let d =
    styled ~props:[ "color" ]
      "<body style=\"margin:0;font:16px sans-serif\"><p>aa<b style=\"padding:4px \
       20px;border-left:5px solid;margin-left:10px\">x</b><i>y</i><p>aa<b style=\"border:9px \
       none\">x</b><i>y</i><p style=\"width:100px\">word word <b style=\"padding:0 \
       30px\">wrapped</b>"
  in
  let all name = List.filter (fun i -> name_of d i = name) (List.init (elements d) Fun.id) in
  match (all "b", all "i") with
  | [ padded; plain; wrapped ], [ after_padded; after_plain ] ->
      let x, y, w, h = box d ~variant:2 padded and px, _, _, _ = box d ~variant:2 plain in
      let ax, ay, _, ah = box d ~variant:2 after_padded
      and bx, _, _, _ = box d ~variant:2 after_plain in
      let wx, wy, ww, _ = box d ~variant:2 wrapped in
      (* After its 10 px margin, 5 + 20 + text + 20 wide, its vertical padding around the text. *)
      Float.abs (x -. (px +. 10.)) < 0.5
      && Float.abs (w -. (bx -. px +. 45.)) < 1.
      && Float.abs (y -. (ay -. 4.)) < 0.5
      && Float.abs (h -. (ah +. 8.)) < 0.5
      && Float.abs (ax -. (x +. w)) < 0.5
      (* The padded word moved to the next line whole, its start edge with it. *)
      && wx < 1.
      && wy > 0. && ww > 60.
  | _ -> false

let%test
    "percentage padding of an inline element resolves against its paragraph, laid out and measured"
    =
  let d =
    styled ~props:[ "color" ]
      "<body style=\"margin:0;font:16px sans-serif\"><p style=\"width:200px\">a<b \
       style=\"padding:5% 10%\">x</b><i>y</i>"
  in
  let b = find d "b" and i = find d "i" in
  let bx, by, bw, bh = box d ~variant:2 b and ix, iy, _, ih = box d ~variant:2 i in
  (* 10 % of 200 px each side (as layout moved the next text), 5 % above and below. *)
  Float.abs (ix -. (bx +. bw)) < 0.5
  && Float.abs (bw -. (ix -. bx)) < 0.5
  && bw > 40.
  && Float.abs (by -. (iy -. 10.)) < 0.5
  && Float.abs (bh -. (ih +. 20.)) < 0.5

let%test "an element inline at one width and a block at another keeps no lines of the other" =
  let d =
    styled ~props:[ "width" ]
      "<style>@media (max-width:500px){h1 span{display:block}}</style><body style=margin:0><h1 \
       style=\"margin:0\">Title <span>tail</span></h1>"
  in
  let span = find d "span" and h1 = find d "h1" in
  let _, ys, _, hs = box d ~variant:2 span and _, yh, _, hh = box d ~variant:2 h1 in
  let roots v = Array.to_list (Array.map (fun (t : text) -> t.root) (texts d ~variant:v)) in
  (* Inline on the desktop: its box is its text's content area, inside the heading's line. *)
  ys >= yh -. 0.5
  && ys +. hs <= yh +. hh +. 0.5
  && hs > 0.
  && (not (List.mem span (roots 2)))
  && List.mem span (roots 0)

let%test "a line without text (an image taken out of the flow) is an empty line, not the page's end"
    =
  let d =
    styled ~props:[ "width" ]
      "<div style=position:relative><picture><img src=a.png width=40 height=40 \
       style=position:absolute></picture></div><p>after</p>"
  in
  Array.for_all
    (fun (t : text) -> Array.for_all (fun (a, b) -> a <= b && b <= String.length t.text) t.lines)
    (texts d ~variant:0)

let%test "a stylesheet preloaded before its link is one request, simulated with its parse cost" =
  let d =
    styled
      ~files:[ { url = "https://x.dev/s.css"; data = "p{color:#123}" } ]
      ~props:[ "color" ]
      "<link rel=preload as=style href=/s.css><link rel=stylesheet href=/s.css><p>Text</p>"
  in
  match metrics d with Ok m -> m.fcp > 0. && m.lcp >= m.fcp | Error _ -> false

let%test "container queries answer from the container's own layout; 3D transforms flatten" =
  let d =
    styled ~props:[ "width" ]
      "<style>.c{container-type:inline-size;width:300px} @container \
       (min-width:200px){#q{width:111px}} @container \
       (min-width:400px){#r{width:99px}}</style><body style=margin:0><div class=c><div id=q \
       style=\"height:5px\">a</div><div id=r style=\"width:50px;height:5px\">b</div></div><div \
       style=\"width:100px;height:20px;transform:rotateX(60deg)\"></div>"
  in
  let divs = List.filter (fun i -> name_of d i = "div") (List.init (elements d) Fun.id) in
  match divs with
  | [ _; q; r; flat ] ->
      let _, _, wq, _ = box d ~variant:0 q and _, _, wr, _ = box d ~variant:0 r in
      let _, _, _, hf = box d ~variant:0 flat in
      wq = 111. && wr = 50. && Float.abs (hf -. 10.) < 0.01
  | _ -> false

let%test "scripting is on, as in browsers: noscript in head holds text, so the trees align" =
  let d =
    styled ~props:[ "color" ]
      {|<head><noscript><link rel="stylesheet" href="a.css"></noscript><title>t</title></head><p>x|}
  in
  List.init (elements d) (name_of d) = [ "html"; "head"; "noscript"; "title"; "body"; "p" ]

let%test
    "a selector matches as browsers match it, :is() and :has() too; one they would not read is an \
     error; realign moves the matches" =
  let sel select =
    match
      compute ~select ~props:[ "color" ]
        [
          ( (),
            {
              html = "<main><h1>a</h1><p class=x>b</p><section><h2>c</h2></section></main><p>d";
              base = "https://x.dev/";
              sheets = [];
            } );
        ]
    with
    | Ok [ ((), Ok d) ] -> (d, selected d)
    | _ -> failwith "shape"
  in
  let d, ok = sel "main > p.x, :is(h1, h2), section:has(h2), p:nth-child(1 of .x)" in
  let names = match ok with Some (Ok l) -> List.map (name_of d) l | _ -> [] in
  let moved = realign d ~from:(Array.init (elements d + 1) (fun j -> j - 1)) ~names:[| "x" |] in
  names = [ "h1"; "p"; "section"; "h2" ]
  && (match (selected moved, ok) with
    | Some (Ok m), Some (Ok l) -> m = List.map succ l
    | _ -> false)
  && (match snd (sel "p[") with Some (Error e) -> Lfm_base.Text.contains e "p[" | _ -> false)
  && selected (styled ~props:[ "color" ] "<p>") = None

let%test "rules with :has() and :nth-child(of) apply, as in browsers" =
  let d =
    styled ~props:[ "color" ]
      "<style>section:has(h2) p{color:red} li:nth-child(2 of \
       .x){color:blue}</style><section><h2>a</h2><p>b</p></section><ul><li class=x>1<li>2<li \
       class=x>3</ul>"
  in
  let li = List.filter (fun i -> name_of d i = "li") (List.init (elements d) Fun.id) in
  value d ~variant:0 (find d "p") 0 = "rgb(255, 0, 0)"
  && List.map (fun i -> value d ~variant:0 i 0) li
     = [ "rgb(0, 0, 0)"; "rgb(0, 0, 0)"; "rgb(0, 0, 255)" ]

let%test "longhands without a page: shorthands expanded, an unknown name refused" =
  longhands [ "inset"; "color" ] = Ok [ "top"; "right"; "bottom"; "left"; "color" ]
  && longhands [ "colour" ] = Error "unknown CSS property colour"

let%test "an unknown property is refused by name; a shorthand names its longhands, or expands" =
  let ask ?expand props =
    compute ?expand ~props
      [ ((), { html = "<p style=\"margin:1px 2px\">"; base = "https://x.dev/"; sheets = [] }) ]
  in
  (match ask [ "colour" ] with Error e -> Lfm_base.Text.contains e "colour" | Ok _ -> false)
  && (match ask [ "margin" ] with
    | Error e -> Lfm_base.Text.contains e "margin is a shorthand: ask for its longhands, margin-top"
    | Ok _ -> false)
  &&
  match ask ~expand:true [ "color"; "margin" ] with
  | Ok [ ((), Ok d) ] ->
      let p = find d "p" in
      props d = [| "color"; "margin-top"; "margin-right"; "margin-bottom"; "margin-left" |]
      && List.init 4 (fun k -> value d ~variant:0 p (k + 1)) = [ "1px"; "2px"; "1px"; "2px" ]
  | _ -> false

let%test "critical: the first screen's rules alone, verified; the rest stays out" =
  let css =
    "html{color:#111}body{margin:0}.hero{height:300px;background:#123}.hero \
     h1{font-size:40px}.hero a:hover{color:red}.far{color:green}.far p{margin:2rem}@media \
     (min-width:700px){.hero{height:400px}.far{padding:3rem}}@keyframes \
     in{from{opacity:0}}@keyframes out{to{opacity:0}}.hero h1{animation:in \
     1s}@font-face{font-family:X;src:url(x.woff2)}"
    ^ String.concat "" (List.init 200 (fun k -> Printf.sprintf ".unused-%d{color:#%03x}" k k))
  in
  let html =
    {|<!doctype html><html lang=en><head><link rel=stylesheet href=/s.css></head><body><div class=hero><h1>Offer</h1><a href=/>Go</a></div><div style="height:2000px"></div><div class=far><p>Later</p></div>|}
  in
  match
    compute
      ~files:[ { url = "https://x.dev/s.css"; data = css } ]
      ~props:[ "color" ]
      [ ((), { html; base = "https://x.dev/"; sheets = [ "https://x.dev/s.css" ] }) ]
  with
  | Ok [ ((), Ok d) ] -> (
      match critical d with
      | Some (Split c) ->
          let has s = Lfm_base.Text.contains c s in
          has ".hero{height:300px"
          && has "@media (width>=700px){.hero{height:400px}}"
          && has ".hero a:hover" && has "@keyframes in"
          && (not (has "@keyframes out"))
          && (not (has ".far"))
          && (not (has "unused"))
          && has "@font-face"
          (* The model itself is the page with its whole stylesheet. *)
          && value d ~variant:0 0 0 = "rgb(17, 17, 17)"
      | _ -> false)
  | _ -> false

let%test "critical: a split that would change the first screen keeps the stylesheet blocking" =
  (* The first screen's column is as wide as an element far below it lets it be. *)
  let css =
    "body{margin:0}.row{display:grid;grid-template-columns:1fr \
     auto}.wide{width:300px}.top{background:#123}"
    ^ String.concat "" (List.init 200 (fun k -> Printf.sprintf ".unused-%d{color:#%03x}" k k))
  in
  let html =
    {|<!doctype html><html lang=en><head><link rel=stylesheet href=/s.css></head><body><div class=row><div class=top>Top</div><div><div style="height:1200px"></div><div class=wide>x</div></div></div>|}
  in
  let input sheets = { html; base = "https://x.dev/"; sheets } in
  match
    compute
      ~files:[ { url = "https://x.dev/s.css"; data = css } ]
      ~props:[ "color" ]
      [ (true, input [ "https://x.dev/s.css" ]); (false, input []) ]
  with
  | Ok [ (true, Ok d); (false, Ok plain) ] -> (
      critical plain = None
      &&
      match critical d with
      | Some (Kept why) ->
          Lfm_base.Text.contains why "<div>"
          && Lfm_base.Text.contains why "with only the critical rules"
      | _ -> false)
  | _ -> false
