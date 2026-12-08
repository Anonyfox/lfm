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
}

let inside d outer i = i >= outer && i <= Dom.last d outer
let viewport t = (t.vw, t.vh)
let height t = t.height
let alpha t i = t.alpha.(i)
let pinned t i = t.pinned.(i)
let chrome t i = t.chrome.(i)
let paint t i = t.paint.(i)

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
  let stickies = ref [] and height = ref vh in
  (* Parents come before children: one pass fills what each inherits. *)
  for i = 0 to n - 1 do
    let p = Dom.parent d i in
    let rendered = Styles.rendered c v i && not (Dom.in_template d i) in
    let own = Option.value ~default:1. (float_of_string_opt (get i Styles.Opacity)) in
    alpha.(i) <- (if not rendered then 0. else if p < 0 then own else own *. alpha.(p));
    let position = if rendered then get i Styles.Position else "" in
    let _, y, _, bh = Styles.box c v i in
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
  }

(* One model per page and screen, shared by every check that reads frames. *)
let models = Ctx.Fact.v "frames" (fun _ -> Hashtbl.create 3)

let make c v =
  let t = Ctx.Fact.get c models in
  match Hashtbl.find_opt t v with
  | Some m -> m
  | None ->
      let m = build c v in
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
let scroll f = f.at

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
    [ (0., [ 180.; 180.; 2880. ]); (200., [ 20.; 20.; 2680. ]); (1500., [ 20.; 20.; 1380. ]);
      (2000., [ -120.; 0.; 880. ]); (2500., [ -620.; -160.; 430. ]); (3000., [ -1120.; -660.; -70. ]) ]
    [@@ocamlformat "disable"]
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
