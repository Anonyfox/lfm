(* The shape of a built page as section 14 and design.machine read it: each content section's
   registers (media, motion, interaction, display type, layout, ground, depth, detail), measured at
   the phone and the desktop from the style model's boxes and computed values and from what the
   script tier saw move and respond. *)
open Lfm_base

let phone = Styles.Screen { viewport = Phone; dark = false }
let desktop = Styles.Screen { viewport = Desktop; dark = false }

type rect = { x : float; y : float; w : float; h : float }

let rect_of (x, y, w, h) = { x; y; w; h }
let area r = Float.max 0. r.w *. Float.max 0. r.h

let inter a b =
  let x0 = Float.max a.x b.x and y0 = Float.max a.y b.y in
  let x1 = Float.min (a.x +. a.w) (b.x +. b.w) and y1 = Float.min (a.y +. a.h) (b.y +. b.h) in
  if x1 > x0 && y1 > y0 then Some { x = x0; y = y0; w = x1 -. x0; h = y1 -. y0 } else None

let union a b =
  let x0 = Float.min a.x b.x and y0 = Float.min a.y b.y in
  let x1 = Float.max (a.x +. a.w) (b.x +. b.w) and y1 = Float.max (a.y +. a.h) (b.y +. b.h) in
  { x = x0; y = y0; w = x1 -. x0; h = y1 -. y0 }

(* The share of [frame] that [rects] cover, each place counted once: on a grid of 8 px cells, counted
   from the rectangles' edges and never drawn, so a frame that content parked far off screen
   stretches to millions of pixels costs no more than any other. *)
let cell = 8.

(* Columns [c0, c1) and rows [r0, r1) of the cells a rectangle touches, in a frame. *)
let cells frame ~cols ~rows r =
  Option.map
    (fun r ->
      let floor o x = int_of_float ((x -. o) /. cell)
      and ceil o x = int_of_float (Float.ceil ((x -. o) /. cell)) in
      ( floor frame.y r.y,
        min rows (ceil frame.y (r.y +. r.h)),
        floor frame.x r.x,
        min cols (ceil frame.x (r.x +. r.w)) ))
    (inter frame r)

(* How many columns the spans cover together, the spans by their start. *)
let width spans =
  let rec go upto n = function
    | [] -> n
    | (c0, c1) :: rest -> go (max upto c1) (n + max 0 (c1 - max upto c0)) rest
  in
  go 0 0 (List.sort compare spans)

let coverage frame rects =
  let cols = int_of_float (Float.ceil (frame.w /. cell))
  and rows = int_of_float (Float.ceil (frame.h /. cell)) in
  if cols <= 0 || rows <= 0 then 0.
  else
    let boxes = List.sort compare (List.filter_map (cells frame ~cols ~rows) rects) in
    let edges = List.sort_uniq compare (List.concat_map (fun (r0, r1, _, _) -> [ r0; r1 ]) boxes) in
    (* From one edge down to the next the same boxes are open. *)
    let rec down open_ waiting n = function
      | y :: (next :: _ as rest) ->
          let rec take open_ = function
            | ((r0, _, _, _) as b) :: more when r0 <= y -> take (b :: open_) more
            | waiting -> (open_, waiting)
          in
          let open_, waiting = take (List.filter (fun (_, r1, _, _) -> r1 > y) open_) waiting in
          let spans = List.map (fun (_, _, c0, c1) -> (c0, c1)) open_ in
          down open_ waiting (n + ((next - y) * width spans)) rest
      | _ -> n
    in
    float_of_int (down [] boxes 0 edges) /. float_of_int (cols * rows)

let%test "coverage counts each cell once, as a drawn grid would, on 300 random layouts" =
  let drawn frame rects =
    let cols = int_of_float (Float.ceil (frame.w /. cell))
    and rows = int_of_float (Float.ceil (frame.h /. cell)) in
    let grid = Bytes.make (cols * rows) ' ' in
    List.iter
      (fun r ->
        Option.iter
          (fun (r0, r1, c0, c1) ->
            for j = r0 to r1 - 1 do
              for i = c0 to c1 - 1 do
                Bytes.set grid ((j * cols) + i) 'x'
              done
            done)
          (cells frame ~cols ~rows r))
      rects;
    float_of_int (Bytes.fold_left (fun n c -> if c = 'x' then n + 1 else n) 0 grid)
    /. float_of_int (cols * rows)
  in
  let st = Random.State.make [| 7 |] in
  let f lo hi = lo +. Random.State.float st (hi -. lo) in
  List.for_all
    (fun _ ->
      let frame = { x = f (-50.) 50.; y = f (-50.) 50.; w = f 1. 400.; h = f 1. 400. } in
      let rects =
        List.init (Random.State.int st 9) (fun _ ->
            { x = f (-100.) 400.; y = f (-100.) 400.; w = f 0. 300.; h = f 0. 300. })
      in
      coverage frame rects = drawn frame rects)
    (List.init 300 Fun.id)

let%test "a section stretched by content parked far off screen is measured at once" =
  let frame = { x = -20_000_000.; y = 0.; w = 20_001_440.; h = 900_000. } in
  let c = coverage frame [ { x = 0.; y = 0.; w = 1440.; h = 900. }; frame ] in
  c = 1.

let media_tags = [ "img"; "video"; "canvas"; "iframe"; "object"; "embed" ]

(* Media as section 14 counts it: an image, video, canvas, embed, drawing or background picture
   whose box is 96 px or more on its short side and that shows; icons are smaller. *)
let media_box c v i =
  let d = Ctx.dom c in
  let name = Dom.name d i in
  let media =
    (Strings.mem name media_tags && not (Dom.foreign d i))
    || (name = "svg" && Dom.foreign d i
       &&
       let p = Dom.parent d i in
       p < 0 || not (Dom.foreign d p && Dom.name d p <> "foreignObject"))
    || Text.contains (Styles.get c v i Styles.Background_image) "url("
  in
  if (not media) || not (Styles.rendered c v i) then None
  else
    let r = rect_of (Styles.box c v i) in
    if Float.min r.w r.h >= 96. && Styles.get c v i Styles.Visibility = "visible" then Some r
    else None

type place = No_media | Behind | Left | Right | Above | Below
type skeleton = { columns : int; bleed : bool; overlap : bool; measure : int; media : place }

type registers = {
  frame : rect;  (** The section's box at the desktop. *)
  media : float;  (** The share of it media covers, the lower of phone and desktop. *)
  moments : string list;  (** What moves, each once. *)
  interactions : string list;  (** What responds to input. *)
  typography : bool;
  skeleton : skeleton;
  ground : string;  (** What it stands on: its background, or the nearest one around it. *)
  depth : bool;
  detail : bool;
}

let fact_of_moved =
  Ctx.Fact.v "intensity.moved" (fun c ->
      match Styles.script c with
      | None -> ([], [])
      | Some s ->
          ( List.map (fun (m : Lfm_native.Style.moved) -> (m.el, m.by)) s.moved,
            List.filter (fun (r : Lfm_native.Style.response) -> r.changed > 0) s.responds ))

let ms s =
  let s = String.trim s in
  let num t f = Option.map f (float_of_string_opt t) in
  if String.ends_with ~suffix:"ms" s then num (String.sub s 0 (String.length s - 2)) Fun.id
  else if String.ends_with ~suffix:"s" s then
    num (String.sub s 0 (String.length s - 1)) (fun x -> x *. 1000.)
  else None

let names s = List.filter (fun n -> n <> "" && n <> "none") (List.map String.trim (Value.split s))

(* Each CSS animation on the element that moves or fades, with how long it runs in all (infinity
   for one that never ends). *)
let animations c v i =
  let get = Styles.get c v i in
  let durations = Value.split (get Styles.Animation_duration)
  and counts = Value.split (get Styles.Animation_iteration_count) in
  let nth l k = match l with [] -> None | l -> Some (List.nth l (k mod List.length l)) in
  List.filter_map
    (fun (k, n) ->
      match Styles.animation c n with
      | Some a when a.moves || a.starts_hidden -> (
          let dur = Option.value ~default:0. (Option.bind (nth durations k) ms) in
          let total =
            match nth counts k with
            | Some "infinite" -> infinity
            | Some x -> dur *. Option.value ~default:1. (float_of_string_opt x)
            | None -> dur
          in
          match dur > 0. with true -> Some (n, total) | false -> None)
      | _ -> None)
    (List.mapi (fun k n -> (k, n)) (names (get Styles.Animation_name)))
  @ List.concat_map
      (fun p ->
        if not (Styles.pseudo_rendered c v i p) then []
        else
          let get = Styles.pseudo_get c v i p in
          let durations = Value.split (get Styles.Animation_duration) in
          List.filter_map
            (fun (k, n) ->
              match Styles.animation c n with
              | Some a when a.moves || a.starts_hidden ->
                  let dur =
                    Option.value ~default:0.
                      (Option.bind
                         (match durations with
                         | [] -> None
                         | l -> Some (List.nth l (k mod List.length l)))
                         ms)
                  in
                  if dur > 0. then Some (n, dur) else None
              | _ -> None)
            (List.mapi (fun k n -> (k, n)) (names (get Styles.Animation_name))))
      [ Styles.Before; Styles.After ]

let shapes = [ "path"; "circle"; "rect"; "line"; "polyline"; "polygon"; "ellipse" ]

let label c i =
  let d = Ctx.dom c in
  let t =
    Text.squash
      (match Dom.attr d i "aria-label" with
      | Some a when String.trim a <> "" -> a
      | _ -> Dom.text d i)
  in
  let t = if String.length t > 40 then String.sub t 0 37 ^ "\xe2\x80\xa6" else t in
  if t = "" then "<" ^ Dom.name d i ^ ">" else Printf.sprintf "<%s> \"%s\"" (Dom.name d i) t

let font_px c v i = Value.px0 (Styles.get c v i Styles.Font_size)

let body c =
  let d = Ctx.dom c in
  let n = Dom.length d in
  let rec go i = if i >= n then -1 else if Dom.name d i = "body" then i else go (i + 1) in
  go 0

(* The section's own background, or the nearest painted one around it. *)
let rec ground c v i =
  if i < 0 then "page"
  else
    let bg = Styles.get c v i Styles.Background_color
    and img = Styles.get c v i Styles.Background_image in
    if not (Value.none img) then img
    else if not (Value.clear bg) then bg
    else ground c v (Dom.parent (Ctx.dom c) i)

(* How the section lays out its content at the desktop: from the section down while one child
   shows, then the children that show; columns are the most that share a row. *)
let skeleton_of c v top frame =
  let d = Ctx.dom c in
  let shown i =
    Styles.rendered c v i
    && (let _, _, w, h = Styles.box c v i in
        w > 0. && h > 0.)
    && not (Dom.foreign d i && Dom.name d i <> "svg")
  in
  let kids i =
    let rec go k acc =
      if k < 0 then List.rev acc else go (Dom.next_sibling d k) (if shown k then k :: acc else acc)
    in
    go (Dom.first_child d i) []
  in
  let rec descend i depth =
    match kids i with [ k ] when depth < 12 -> descend k (depth + 1) | ks -> ks
  in
  let boxes = List.map (fun k -> rect_of (Styles.box c v k)) (descend top 0) in
  let columns =
    List.fold_left
      (fun m a ->
        max m
          (List.length
             (List.filter (fun b -> b.y < a.y +. a.h -. 1. && a.y < b.y +. b.h -. 1.) boxes)))
      (if boxes = [] then 0 else 1)
      boxes
  in
  let rec pairs = function
    | [] -> false
    | a :: rest ->
        List.exists (fun b -> match inter a b with Some r -> area r > 64. | None -> false) rest
        || pairs rest
  in
  let vw, _ = Styles.size v in
  let vw = float_of_int vw in
  let content = match boxes with [] -> 0. | b :: r -> (List.fold_left union b r).w in
  (* Where the section's largest media sits among its content boxes. *)
  let kids = descend top 0 in
  let media_of k =
    let a = ref 0. in
    for j = k to Dom.last d k do
      match media_box c v j with Some r -> a := !a +. area r | None -> ()
    done;
    !a
  in
  let weighed = List.map (fun k -> (k, media_of k)) kids in
  let media =
    match List.sort (fun (_, a) (_, b) -> Float.compare b a) weighed with
    | (_, 0.) :: _ | [] -> No_media
    | (k, a) :: _ ->
        let r = rect_of (Styles.box c v k) in
        if area frame > 0. && a >= 0.6 *. area frame then Behind
        else
          let others = List.filter (fun (k', _) -> k' <> k) weighed in
          let side =
            List.exists
              (fun (k', _) ->
                let o = rect_of (Styles.box c v k') in
                o.y < r.y +. r.h && r.y < o.y +. o.h)
              others
          in
          if side then
            if List.exists (fun (k', _) -> (rect_of (Styles.box c v k')).x > r.x) others then Left
            else Right
          else if List.exists (fun (k', _) -> (rect_of (Styles.box c v k')).y > r.y) others then
            Above
          else Below
  in
  {
    columns;
    bleed = frame.w >= 0.98 *. vw;
    overlap = pairs boxes;
    measure = (if content < 0.45 *. vw then 0 else if content < 0.75 *. vw then 1 else 2);
    media;
  }

let measure c (secs : Sections.t) =
  let d = Ctx.dom c in
  let n = Dom.length d in
  let moved, responds = Ctx.Fact.get c fact_of_moved in
  let count = Array.length secs.list in
  let tops = Array.make count [] in
  for i = n - 1 downto 0 do
    let s = secs.of_el.(i) in
    if s >= 0 then
      let p = Dom.parent d i in
      if p < 0 || secs.of_el.(p) <> s then tops.(s) <- i :: tops.(s)
  done;
  let frame v s =
    List.fold_left
      (fun acc i ->
        if not (Styles.rendered c v i) then acc
        else
          let r = rect_of (Styles.box c v i) in
          if area r <= 0. then acc else match acc with None -> Some r | Some a -> Some (union a r))
      None tops.(s)
  in
  let body_size =
    let b = body c in
    if b < 0 then 16. else max 1. (font_px c desktop b)
  in
  let body_family =
    let b = body c in
    if b < 0 then "" else Styles.get c desktop b Styles.Font_family
  in
  Array.mapi
    (fun s (sec : Sections.section) ->
      let in_section i = i >= 0 && i < n && secs.of_el.(i) = s in
      let members = List.filter in_section (List.init n Fun.id) in
      let share v =
        match frame v s with
        | None -> (None, 0.)
        | Some f -> (Some f, coverage f (List.filter_map (fun i -> media_box c v i) members))
      in
      let fd, md = share desktop and _, mp = share phone in
      let f = Option.value fd ~default:{ x = 0.; y = 0.; w = 0.; h = 0. } in
      let moments =
        List.sort_uniq compare
          (List.concat_map
             (fun i ->
               if not (Styles.rendered c phone i) then []
               else
                 let _, _, w, h = Styles.box c phone i in
                 let css =
                   if Float.min w h < 24. then []
                   else List.map (fun (a, _) -> "the animation " ^ a) (animations c phone i)
                 in
                 let video =
                   if Dom.name d i = "video" && Dom.has d i "autoplay" then [ "a playing video" ]
                   else []
                 in
                 css @ video)
             members
          @ List.filter_map
              (fun (el, by) ->
                if in_section el then
                  Some
                    (match by with
                    | `Scroll -> "what moves as the visitor scrolls"
                    | `Script -> "a script animation")
                else None)
              moved)
      in
      let interactions =
        List.sort_uniq compare
          (List.filter_map
             (fun (r : Lfm_native.Style.response) ->
               if in_section r.el then Some (label c r.el) else None)
             responds
          @ List.filter_map
              (fun i ->
                if Dom.name d i = "details" && Styles.rendered c phone i then Some (label c i)
                else None)
              members)
      in
      let typography =
        List.exists
          (fun i ->
            Styles.rendered c desktop i
            && String.trim (Dom.text d i) <> ""
            &&
            let size = font_px c desktop i in
            size >= 2.5 *. body_size
            || (size >= 1.5 *. body_size && Styles.get c desktop i Styles.Font_family <> body_family))
          members
      in
      let depth =
        List.exists
          (fun i ->
            Styles.rendered c desktop i
            && (let _, _, w, h = Styles.box c desktop i in
                Float.min w h >= 96.)
            && ((not (Value.none (Styles.get c desktop i Styles.Box_shadow)))
               || not (Value.none (Styles.get c desktop i Styles.Backdrop_filter))))
          members
      in
      let detail =
        List.exists
          (fun i ->
            Styles.rendered c desktop i
            &&
            let name = Dom.name d i in
            let _, _, w, h = Styles.box c desktop i in
            (name = "svg"
            && Float.min w h >= 96.
            &&
            let k = ref 0 in
            for j = i + 1 to Dom.last d i do
              if Strings.mem (Dom.name d j) shapes then incr k
            done;
            !k >= 8)
            || name = "hr"
            || h <= 3. && h > 0.
               && w >= 0.3 *. f.w
               && not (Value.clear (Styles.get c desktop i Styles.Background_color))
            || Text.contains (Styles.get c desktop i Styles.Background_image) "repeating-")
          members
      in
      ignore sec;
      {
        frame = f;
        media = Float.min md mp;
        moments;
        interactions;
        typography;
        skeleton = skeleton_of c desktop (match tops.(s) with [ t ] -> t | _ -> sec.el) f;
        ground = ground c desktop sec.el;
        depth;
        detail;
      })
    secs.list

(* Every rule that weighs sections reads the same registers: measured once a page. *)
let registers_fact =
  Ctx.Fact.v "section registers" (fun c -> measure c (Ctx.Fact.get c Sections.fact))

let registers c = Ctx.Fact.get c registers_fact

(* Media over the first screen at a viewport. *)
let first_screen c v =
  let d = Ctx.dom c in
  let vw, vh = Styles.size v in
  let screen = { x = 0.; y = 0.; w = float_of_int vw; h = float_of_int vh } in
  let boxes = List.filter_map (fun i -> media_box c v i) (List.init (Dom.length d) Fun.id) in
  coverage screen boxes

let first_moves c =
  let moved, responds = Ctx.Fact.get c fact_of_moved in
  let _, vh = Styles.size phone in
  let top i =
    Styles.rendered c phone i
    &&
    let _, y, _, _ = Styles.box c phone i in
    y < float_of_int vh
  in
  List.exists (fun (el, _) -> top el) moved
  || List.exists (fun (r : Lfm_native.Style.response) -> top r.el) responds
  ||
  let d = Ctx.dom c in
  List.exists
    (fun i ->
      top i && (animations c phone i <> [] || (Dom.name d i = "video" && Dom.has d i "autoplay")))
    (List.init (Dom.length d) Fun.id)
