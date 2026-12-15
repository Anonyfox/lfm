type gap = { feature : string; root : int; geometry : bool }

type t = {
  c : Ctx.t;
  v : Styles.variant;
  vw : float;
  vh : float;
  height : float;
  alpha : float array;
  fixed : bool array;  (** Inside a fixed box, itself included. *)
  sticky : int array;  (** The nearest sticky box around the element, itself included, or [-1]. *)
  stickies : int array;  (** Every sticky box, in document order. *)
  pinned : int array;
  chrome : bool array;
  paint : int array;
  clip : (float * float * float * float) array;
      (** What of the page the element can show: the intersection of every box around it that clips
          (overflow other than visible, a clip-path that hides all), as x0, y0, x1, y1. *)
  gap : gap option array;
}

let inside d outer i = i >= outer && i <= Dom.last d outer
let viewport t = (t.vw, t.vh)
let%fixture height t = t.height
let alpha t i = t.alpha.(i)
let pinned t i = t.pinned.(i)
let chrome t i = t.chrome.(i)
let paint t i = t.paint.(i)
let gap t i = t.gap.(i)

(* A 3D transform with perspective: [perspective()] in the list, or a [matrix3d()] whose
   perspective terms (m14, m24, m44) are not those of a flat map. *)
let projective transform =
  Lfm_base.Text.contains transform "perspective("
  ||
  match String.index_opt transform '(' with
  | Some k when String.starts_with ~prefix:"matrix3d(" (String.trim transform) -> (
      let inner = String.sub transform (k + 1) (String.length transform - k - 1) in
      let nums =
        String.split_on_char ',' (String.map (function ')' -> ',' | ch -> ch) inner)
        |> List.filter_map (fun x -> float_of_string_opt (String.trim x))
      in
      match nums with
      | [ _; _; _; m14; _; _; _; m24; _; _; _; _; _; _; _; m44 ] ->
          m14 <> 0. || m24 <> 0. || m44 <> 1.
      | _ -> true)
  | _ -> false

(* What lfm cannot lay out or paint yet, where an element uses it: findings there would be
   guesses, so the area is reported as unverified instead (6.5). [get] reads a computed value by
   its CSS name. *)
let unsupported get =
  let starts p prefix = String.starts_with ~prefix (String.trim (get p)) in
  if starts "grid-template-columns" "subgrid" || starts "grid-template-rows" "subgrid" then
    Some ("subgrid", true)
  else if String.trim (get "perspective") <> "none" || projective (get "transform") then
    Some ("3D perspective", true)
  else if
    let c = String.trim (get "column-count") and w = String.trim (get "column-width") in
    (c <> "" && c <> "auto") || (w <> "" && w <> "auto")
  then Some ("multi-column layout (columns)", true)
  else if
    Lfm_base.Text.contains (get "filter") "url("
    || Lfm_base.Text.contains (get "backdrop-filter") "url("
  then Some ("SVG filters (filter: url())", false)
  else None

let unsupported_props =
  [
    "grid-template-columns";
    "grid-template-rows";
    "perspective";
    "transform";
    "column-count";
    "column-width";
    "filter";
    "backdrop-filter";
  ]

(* The properties {!unsupported} reads, resolved once: their names to the style model's props. *)
let gap_props =
  List.filter_map
    (fun name ->
      Option.map (fun p -> (name, p)) (List.find_opt (fun p -> Styles.name p = name) Styles.props))
    unsupported_props

let own_gap get =
  unsupported (fun name -> match List.assoc_opt name gap_props with Some p -> get p | None -> "")

let visible t i (x, y, w, h) =
  let x0, y0, x1, y1 = t.clip.(i) in
  let l = Float.max x x0 and tp = Float.max y y0 in
  let r = Float.min (x +. w) x1 and b = Float.min (y +. h) y1 in
  if r > l && b > tp then Some (l, tp, r -. l, b -. tp) else None

(* A length in px, [None] for [auto] or anything else. *)
let px s =
  let s = String.trim s in
  if String.ends_with ~suffix:"px" s then float_of_string_opt (String.sub s 0 (String.length s - 2))
  else if s = "0" then Some 0.
  else None

let build c v =
  let d = Ctx.dom c in
  let n = Dom.length d in
  let w, h = Styles.size v in
  let vw = float_of_int w and vh = float_of_int h in
  let get i p = Styles.get c v i p in
  let alpha = Array.make n 0. and fixed = Array.make n false and sticky = Array.make n (-1) in
  let pinned = Array.make n (-1) and chrome = Array.make n false and paint = Array.make n (-1) in
  let everything = (Float.neg_infinity, Float.neg_infinity, Float.infinity, Float.infinity) in
  let clip = Array.make n everything in
  let gap = Array.make n None in
  let stickies = ref [] and height = ref vh in
  (* Opacity and engine gaps by style row: elements styled alike share them. *)
  let opacity = Hashtbl.create 16 and gaps = Hashtbl.create 16 in
  (* Parents come before children: one pass fills what each inherits. *)
  for i = 0 to n - 1 do
    let p = Dom.parent d i in
    let rendered = Styles.rendered c v i && not (Dom.in_template d i) in
    let own =
      let row = Styles.row c v i in
      match Hashtbl.find_opt opacity row with
      | Some o -> o
      | None ->
          let o = Option.value ~default:1. (float_of_string_opt (get i Styles.Opacity)) in
          Hashtbl.replace opacity row o;
          o
    in
    alpha.(i) <- (if not rendered then 0. else if p < 0 then own else own *. alpha.(p));
    let position = if rendered then get i Styles.Position else "" in
    let y = Styles.box_y c v i and bh = Styles.box_h c v i in
    let tall = bh >= 0.2 *. vh in
    let body = Dom.name d i = "body" || Dom.name d i = "html" in
    fixed.(i) <- position = "fixed" || (p >= 0 && fixed.(p));
    sticky.(i) <- (if position = "sticky" then i else if p >= 0 then sticky.(p) else -1);
    if position = "sticky" then stickies := i :: !stickies;
    pinned.(i) <-
      (if (not body) && (position = "fixed" || position = "sticky") && tall then i
       else if p >= 0 then pinned.(p)
       else -1);
    chrome.(i) <-
      ((not body) && (position = "fixed" || (position = "sticky" && not tall)))
      || (p >= 0 && chrome.(p));
    clip.(i) <-
      (let x0, y0, x1, y1 = if p >= 0 then clip.(p) else everything in
       let bx, by, bw, bh = Styles.box c v i in
       if not rendered then (x0, y0, x1, y1)
       else if String.trim (get i Styles.Clip_path) = "inset(50%)" then (bx, by, bx, by)
       else
         let cx = get i Styles.Overflow_x <> "visible"
         and cy = get i Styles.Overflow_y <> "visible" in
         ( (if cx then Float.max x0 bx else x0),
           (if cy then Float.max y0 by else y0),
           (if cx then Float.min x1 (bx +. bw) else x1),
           if cy then Float.min y1 (by +. bh) else y1 ));
    gap.(i) <-
      (match if p >= 0 then gap.(p) else None with
      | Some g -> Some g
      | None when rendered ->
          let row = Styles.row c v i in
          let own =
            match Hashtbl.find_opt gaps row with
            | Some g -> g
            | None ->
                let g = own_gap (get i) in
                Hashtbl.replace gaps row g;
                g
          in
          Option.map (fun (feature, geometry) -> { feature; root = i; geometry }) own
      | None -> None);
    let own_paint = Styles.paint c v i in
    paint.(i) <- (if own_paint >= 0 || p < 0 then own_paint else paint.(p));
    if rendered && not fixed.(i) then height := Float.max !height (y +. bh)
  done;
  {
    c;
    v;
    vw;
    vh;
    height = !height;
    alpha;
    fixed;
    sticky;
    stickies = Array.of_list (List.rev !stickies);
    pinned;
    chrome;
    paint;
    clip;
    gap;
  }

(* One model per page and screen, shared by every check that reads frames. *)
let models = Ctx.Fact.v "frames" (fun _ -> Hashtbl.create 3)

let make c v =
  let t = Ctx.Fact.get c models in
  match Hashtbl.find_opt t v with
  | Some m -> m
  | None ->
      let m = Lfm_base.Prof.tally "frames (built once per screen)" (fun () -> build c v) in
      Hashtbl.replace t v m;
      m

let scrolls t =
  let last = Float.max 0. (t.height -. t.vh) in
  let step = t.vh /. 2. in
  let rec go s acc = if s >= last then List.rev (last :: acc) else go (s +. step) (s :: acc) in
  go 0. []

(* How far each sticky box has moved at this scroll, outer ones first: a box with [top] stays at
   least that far below the viewport's top, one with [bottom] that far above its bottom, never
   leaving its parent. *)
let offsets t ~scroll =
  let d = Ctx.dom t.c in
  let moved = Hashtbl.create (Array.length t.stickies) in
  let outer i =
    let p = Dom.parent d i in
    if p >= 0 && t.sticky.(p) >= 0 then
      Hashtbl.find_opt moved t.sticky.(p) |> Option.value ~default:0.
    else 0.
  in
  Array.iter
    (fun a ->
      let _, y, _, h = Styles.box t.c t.v a in
      let base = outer a in
      let y0 = y -. scroll +. base in
      let p = Dom.parent d a in
      (* The parent's content box: sticking never leaves it. *)
      let py, ph =
        if p < 0 then (y0, h)
        else
          let _, py, _, ph = Styles.box t.c t.v p in
          let len prop = Option.value ~default:0. (px (Styles.get t.c t.v p prop)) in
          let above = len Styles.Border_top_width +. len Styles.Padding_top in
          let below = len Styles.Border_bottom_width +. len Styles.Padding_bottom in
          (py -. scroll +. base +. above, ph -. above -. below)
      in
      let top = px (Styles.get t.c t.v a Styles.Top) in
      let bottom = px (Styles.get t.c t.v a Styles.Bottom) in
      let y1 =
        match (top, bottom) with
        | Some tp, _ -> Float.max y0 (Float.min tp (py +. ph -. h))
        | None, Some b -> Float.min y0 (Float.max (t.vh -. b -. h) py)
        | None, None -> y0
      in
      Hashtbl.replace moved a (base +. y1 -. y0))
    t.stickies;
  moved

type frame = { model : t; at : float; moved : (int, float) Hashtbl.t }

let frame t ~scroll = { model = t; at = scroll; moved = offsets t ~scroll }

let shift f i =
  let t = f.model in
  if t.fixed.(i) then 0.
  else
    let s = t.sticky.(i) in
    -.f.at +. if s >= 0 then Option.value ~default:0. (Hashtbl.find_opt f.moved s) else 0.

let rect f i =
  let x, y, w, h = Styles.box f.model.c f.model.v i in
  (x, y +. shift f i, w, h)

let%test "sticky boxes stick as Chrome places them: top, bottom, nested, inside their parent" =
  (* Chrome's getBoundingClientRect().top of #stage, #inner and #bar at each scroll, 390×844. *)
  let html =
    {|<!doctype html><html lang=en><head><style>
body{margin:0;font:16px sans-serif} .s{height:2000px;background:#eee;padding-top:100px}
#stage{position:sticky;top:20px;height:300px;background:#123}
#bar{position:sticky;bottom:10px;height:50px;background:#c00}
#inner{position:sticky;top:0;height:40px;background:#0c0}
</style></head><body><h1>Sticky test</h1>
<section class=s id=one><div id=stage><div style="height:500px"><div id=inner>i</div></div></div></section>
<div style="height:600px"></div>
<section class=s id=two><p>text</p><div id=bar>bar</div><div style="height:1500px"></div></section>
<div style="height:1200px"></div></body></html>|}
  in
  let chrome =
    [
      (0., [ 180.; 180.; 2880. ]);
      (200., [ 20.; 20.; 2680. ]);
      (1500., [ 20.; 20.; 1380. ]);
      (2000., [ -120.; 0.; 880. ]);
      (2500., [ -620.; -160.; 430. ]);
      (3000., [ -1120.; -660.; -70. ]);
    ]
  in
  let c = Ctx.make (Probe.page ~styled:true html) in
  let d = Ctx.dom c in
  let find id =
    let rec go i = if Dom.attr d i "id" = Some id then i else go (i + 1) in
    go 0
  in
  let m = make c Styles.phone in
  height m = 6080.
  && List.for_all
       (fun (scroll, tops) ->
         let f = frame m ~scroll in
         List.for_all2
           (fun id top ->
             let _, y, _, _ = rect f (find id) in
             Float.abs (y -. top) < 1.)
           [ "stage"; "inner"; "bar" ] tops)
       chrome
