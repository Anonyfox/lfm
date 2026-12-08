(* The style model: Blitz through native/rust/src/style.rs. The answer is read strictly into flat
   arrays: values are string ids into one table, identical rows of values stored once. *)
open Engine

type file = { url : string; data : string }
type input = { html : string; base : string }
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

type text = { root : int; text : string; lines : (int * int) array; runs : run array }

type doc = {
  elements : int;
  props : int;
  strings : string array;
  names : int array;
  rows : int array;  (** Row [r]'s values: [rows.(r * props + p)]. *)
  row_of : int array;  (** [row_of.(v * elements + el)], [-1] when not rendered. *)
  boxes : float array;  (** Five per element and variant: the box, then the scale. *)
  paints : int array;  (** [paints.(v * elements + el)]: paint order, [-1] when not painted. *)
  animations : (string, int) Hashtbl.t;
      (** Each animation used: 1 moves things, 2 starts invisible. *)
  custom : (string * string) list;  (** The root's and body's custom properties, any variant. *)
  faces : face list;
  lifted : int;  (** Elements a [:hover] rule moves up. *)
  lifted_first : int;  (** The first of them in document order, [-1] for none. *)
  pseudos : (int, int) Hashtbl.t;  (** Owner * 2 + kind (0 ::before, 1 ::after) to its index. *)
  pseudo_rows : int array;  (** [pseudo_rows.(p * variants + v)], [-1] without a box. *)
  pseudo_boxes : float array;  (** Four per pseudo-element and variant. *)
  base : string;  (** The URL the page was styled at. *)
  texts : text array array;  (** Each variant's inline roots, laid out. *)
}

let viewports = [ (390, 844); (768, 1024); (1440, 900) ]
let variants = (2 * List.length viewports) + 1

(* The answer's binary part, every count checked against what is left. *)
let read s =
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
  let v = u32 () in
  if v <> variants then malformed "another number of variants than asked";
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
  if variants * elements > (n - !pos) / 28 then malformed "fewer rows and boxes than elements";
  let row_of =
    Array.init (variants * elements) (fun _ ->
        let x = u32 () in
        if x = 0xFFFF_FFFF then -1 else if x >= r then malformed "a row id outside the table" else x)
  in
  let boxes =
    Array.init
      (5 * variants * elements)
      (fun _ ->
        let f = Int32.float_of_bits (String.get_int32_le s !pos) in
        pos := !pos + 4;
        f)
  in
  let paints =
    Array.init (variants * elements) (fun _ -> match u32 () with 0xFFFF_FFFF -> -1 | x -> x)
  in
  let animations = Hashtbl.create 4 in
  for _ = 1 to count 8 do
    let name = strings.(id ()) in
    Hashtbl.replace animations name (u32 ())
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
  if np > (n - !pos) / (8 + (20 * variants)) then
    malformed "more pseudo-elements than the styles hold";
  let pseudo_rows = Array.make (np * variants) (-1)
  and pseudo_boxes = Array.make (np * variants * 4) 0. in
  for p = 0 to np - 1 do
    let owner = u32 () in
    let kind = u32 () in
    if owner >= elements || kind > 1 then malformed "a pseudo-element of no element";
    Hashtbl.replace pseudos ((owner * 2) + kind) p;
    for v = 0 to variants - 1 do
      let x = u32 () in
      pseudo_rows.((p * variants) + v) <-
        (if x = 0xFFFF_FFFF then -1
         else if x >= r then malformed "a row id outside the table"
         else x)
    done;
    for k = 0 to (4 * variants) - 1 do
      pseudo_boxes.((p * variants * 4) + k) <- Int32.float_of_bits (String.get_int32_le s !pos);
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
    Array.init variants (fun _ ->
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
            { root; text; lines; runs }))
  in
  if !pos <> n then malformed "bytes after the styles";
  {
    elements;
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
    texts;
  }

let compute ?(par = Lfm_par.sequential) ?(files = []) ~props docs =
  if docs = [] then Ok []
  else
    let size =
      List.fold_left (fun n (_, d) -> n + String.length d.html) 0 docs
      + List.fold_left (fun n f -> n + String.length f.data) 0 files
    in
    let w = Frame.writer ~size () in
    let request =
      Frame.encode w
        (`Assoc
           [
             ("props", `List (List.map (fun p -> `String p) props));
             ("viewports", `List (List.map (fun (a, b) -> `List [ `Int a; `Int b ]) viewports));
             ( "files",
               `List
                 (List.map
                    (fun f -> `Assoc [ ("url", `String f.url); ("data_blob", Frame.blob w f.data) ])
                    files) );
             ( "docs",
               `List
                 (List.map
                    (fun (_, d) ->
                      `Assoc [ ("html_blob", Frame.blob w d.html); ("base", `String d.base) ])
                    docs) );
           ])
    in
    call "the style engine" style_compute request (fun v blob ->
        if int "variants" v <> variants then malformed "another number of variants than asked";
        paired "docs" docs (list "docs" v)
        |> List.map (fun ((k, (d : input)), x) ->
            ( (k, d.base),
              match opt_str "error" x with Some e -> Error e | None -> Ok (blob x "styles_blob") )))
    |> Result.map
         (Lfm_par.map par (fun ((k, base), r) ->
              ( k,
                Result.bind r (fun s ->
                    match read s with
                    | d -> Ok { d with base }
                    | exception Malformed what ->
                        Error ("the style engine answered malformed styles: " ^ what)) )))

let elements d = d.elements
let name_of d i = d.strings.(d.names.(i))
let name = name_of
let rendered d ~variant i = d.row_of.((variant * d.elements) + i) >= 0
let row d ~variant i = d.row_of.((variant * d.elements) + i)

let value d ~variant i p =
  let r = d.row_of.((variant * d.elements) + i) in
  if r < 0 then "" else d.strings.(d.rows.((r * d.props) + p))

type animation = { moves : bool; starts_hidden : bool }

let animation d name =
  Option.map
    (fun f -> { moves = f land 1 <> 0; starts_hidden = f land 2 <> 0 })
    (Hashtbl.find_opt d.animations name)

let custom d = d.custom
let faces d = d.faces
let base d = d.base
let hover_lifted d = (d.lifted, if d.lifted_first < 0 then None else Some d.lifted_first)

type pseudo = Before | After

let pseudo_row d ~variant i kind =
  match Hashtbl.find_opt d.pseudos ((i * 2) + match kind with Before -> 0 | After -> 1) with
  | Some p -> d.pseudo_rows.((p * variants) + variant)
  | None -> -1

let pseudo_value d ~variant i kind p =
  let r = pseudo_row d ~variant i kind in
  if r < 0 then "" else d.strings.(d.rows.((r * d.props) + p))

let pseudo_box d ~variant i kind =
  match Hashtbl.find_opt d.pseudos ((i * 2) + match kind with Before -> 0 | After -> 1) with
  | Some p ->
      let k = 4 * ((p * variants) + variant) in
      (d.pseudo_boxes.(k), d.pseudo_boxes.(k + 1), d.pseudo_boxes.(k + 2), d.pseudo_boxes.(k + 3))
  | None -> (0., 0., 0., 0.)

let box d ~variant i =
  let k = 5 * ((variant * d.elements) + i) in
  (d.boxes.(k), d.boxes.(k + 1), d.boxes.(k + 2), d.boxes.(k + 3))

let texts d ~variant = d.texts.(variant)
let paint d ~variant i = d.paints.((variant * d.elements) + i)
let scale d ~variant i = d.boxes.((5 * ((variant * d.elements) + i)) + 4)

(* ── Tests: through the real archive ── *)

let%fixture styled ?(files = []) ~props html =
  match compute ~files ~props [ ((), { html; base = "https://x.dev/p/" }) ] with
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
  && animation d "slide" = Some { moves = true; starts_hidden = true }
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

let%test "an element inline at one width and a block at another keeps no lines of the other" =
  let d =
    styled ~props:[ "width" ]
      "<style>@media (max-width:500px){h1 span{display:block}}</style><body style=margin:0><h1 \
       style=\"margin:0\">Title <span>tail</span></h1>"
  in
  let span = find d "span" and h1 = find d "h1" in
  let _, ys, _, hs = box d ~variant:2 span and _, yh, _, hh = box d ~variant:2 h1 in
  let roots v = Array.to_list (Array.map (fun (t : text) -> t.root) (texts d ~variant:v)) in
  ys = yh && hs = hh && (not (List.mem span (roots 2))) && List.mem span (roots 0)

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

let%test "an unknown property is refused by name" =
  match compute ~props:[ "colour" ] [ ((), { html = "<p>"; base = "https://x.dev/" }) ] with
  | Error e -> Lfm_base.Text.contains e "colour"
  | Ok _ -> false
