(* Image loading hints from where images render: lazy below the first screen at every size, a high
   fetch priority for the phone's largest first-screen image. *)
module Html = Lfm_html.Html
module Dom = Lfm_check.Dom
module Styles = Lfm_check.Styles

type t = { lazy_ : int list; high : int option }

let none = { lazy_ = []; high = None }
let count t = List.length t.lazy_ + Option.fold ~none:0 ~some:(fun _ -> 1) t.high
let t_img = Lfm_check.Tag.v "img"

(* The page's images in order, templates left out: their place is what both trees share. *)
let images d =
  List.filter
    (fun i -> Dom.is d i t_img && not (Dom.in_template d i))
    (List.init (Dom.length d) Fun.id)

(* How much of the element the screen shows before scrolling, in px²; 0 when it has no box or is
   hidden. *)
let shown c v i =
  if (not (Styles.rendered c v i)) || Styles.get c v i Styles.Visibility <> "visible" then 0.
  else
    let w, h = Styles.size v in
    let x, y, bw, bh = Styles.box c v i in
    let vis_w = Float.min (x +. bw) (float_of_int w) -. Float.max x 0.
    and vis_h = Float.min (y +. bh) (float_of_int h) -. Float.max y 0. in
    if vis_w > 0. && vis_h > 0. then vis_w *. vis_h else 0.

let decide ?(held = []) c =
  if not (Styles.available c) then none
  else
    let d = Lfm_check.Ctx.dom c in
    let imgs = List.mapi (fun k i -> (k, i)) (images d) in
    let screens = List.filter (fun v -> not (Styles.dark v)) Styles.all in
    let src i = String.trim (Option.value ~default:"" (Dom.attr d i "src")) in
    let candidates =
      List.filter
        (fun (k, i) ->
          let s = src i in
          s <> "" && (not (Lfm_base.Text.starts_with_ci ~prefix:"data:" s)) && not (List.mem k held))
        imgs
    in
    let lazy_ =
      List.filter_map
        (fun (k, i) ->
          if Dom.has d i "loading" || List.exists (fun v -> shown c v i > 0.) screens then None
          else Some k)
        candidates
    in
    let prioritized = List.exists (fun (_, i) -> Dom.has d i "fetchpriority") imgs in
    let high =
      if prioritized then None
      else
        List.fold_left
          (fun best (k, i) ->
            let lazy_written =
              String.lowercase_ascii (Option.value ~default:"" (Dom.attr d i "loading")) = "lazy"
            in
            let area = shown c Styles.phone i in
            match best with
            | _ when lazy_written || List.mem k lazy_ -> best
            | Some (_, a) when a >= area -> best
            | _ -> Some (k, area))
          None candidates
        |> function
        | Some (k, area) when area >= 100. *. 100. -> Some k
        | _ -> None
    in
    { lazy_; high }

let apply t nodes =
  if t = none then nodes
  else
    let k = ref 0 in
    let rec go nodes =
      List.map
        (function
          | Html.Element e as n when e.name = "template" -> n
          | Html.Element e as n when e.name = "img" ->
              let here = !k in
              incr k;
              let attrs =
                if List.mem here t.lazy_ then Html.Attr.set "loading" "lazy" e.attrs else e.attrs
              in
              let attrs =
                if t.high = Some here then Html.Attr.set "fetchpriority" "high" attrs else attrs
              in
              if attrs == e.attrs then n else Html.with_attrs n attrs
          | Html.Element e as n -> Html.with_children n (go e.children)
          | Html.Origin (o, l) -> Html.origin o (go l)
          (* Counted, so the places after it stay aligned with the browser's; never written. *)
          | Html.Verbatim (_, l) as n ->
              ignore (go l);
              n
          | n -> n)
        nodes
    in
    go nodes

(* ── Tests ── *)

let%fixture ctx html =
  match
    Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes = html; charset = Some "utf-8" }) ]
  with
  | Ok [ ((), Ok d) ] -> (
      match
        Lfm_native.Style.compute ~props:Styles.names
          [ ((), { Lfm_native.Style.html; base = "https://x.dev/p/"; sheets = [] }) ]
      with
      | Ok [ ((), Ok st) ] ->
          ( Lfm_check.Ctx.make (Lfm_check.Page.v ~styles:st ~file:"p.html" ~bytes:html d.nodes),
            d.nodes )
      | _ -> failwith "styles")
  | _ -> failwith "parse"

let%test "hints: lazy below the first screen at every size, high for the phone's largest" =
  let html =
    {|<!doctype html><html lang=en><body style="margin:0"><img src=a.png width=300 height=200><img src=b.png width=40 height=40><div style="height:3000px"></div><img src=c.png width=300 height=200><img src=d.png loading=eager width=300 height=200><img src="data:image/png;base64,AA==" width=300 height=200><template><img src=t.png></template>|}
  in
  let c, nodes = ctx html in
  let t = decide c in
  let out = Html.to_string (apply t nodes) in
  t = { lazy_ = [ 2 ]; high = Some 0 }
  && Lfm_base.Text.contains out {|<img src="a.png" width="300" height="200" fetchpriority="high">|}
  && Lfm_base.Text.contains out {|<img src="c.png" width="300" height="200" loading="lazy">|}
  && Lfm_base.Text.contains out {|<template><img src="t.png"></template>|}

let%test "hints: what the author wrote stays; a small first image gets no priority" =
  let c, _ =
    ctx
      {|<!doctype html><html lang=en><body style="margin:0"><img src=a.png fetchpriority=low width=300 height=200><div style="height:3000px"></div><img src=c.png width=10 height=10>|}
  in
  let c2, _ =
    ctx {|<!doctype html><html lang=en><body style="margin:0"><img src=a.png width=50 height=50>|}
  in
  decide c = { lazy_ = [ 1 ]; high = None } && decide c2 = none
