type image = { name : string; jpeg : string }

let max_images = 20
let width = 1500
let height = 1125

(* Device pixels per CSS pixel the images are painted at, and the tallest a page shows in them (the
   cover): what a page's image needs, and no more. *)
let scale = 2.
let tallest = 1000.
let preview_scale ~page_height = scale *. tallest /. page_height

(* Each part with the page it starts on (from 0) and how many pages it holds. *)
let parts (e : Build.edition) =
  let rec go acc = function
    | [] -> List.rev acc
    | (p : Build.page) :: rest -> (
        match (p.part, acc) with
        | Some name, _ -> go ((name, p.number - 1, 1) :: acc) rest
        | None, (name, first, n) :: more -> go ((name, first, n + 1) :: more) rest
        | None, [] -> go acc rest)
  in
  go [] e.pages

let shown e =
  List.sort_uniq compare
    (0
    :: List.concat_map
         (fun (_, first, n) -> if n > 1 then [ first; first + 1 ] else [ first ])
         (parts e))

(* The @font-face rules of a stylesheet, as written, and the family the first one declares. *)
let faces css =
  let rec go acc i =
    match Lfm_base.Text.find ~from:i css "@font-face" with
    | None -> List.rev acc
    | Some a -> (
        match String.index_from_opt css a '}' with
        | None -> List.rev acc
        | Some b -> go (String.sub css a (b - a + 1) :: acc) (b + 1))
  in
  let rules = go [] 0 in
  let family =
    List.find_map
      (fun r ->
        match Lfm_base.Text.find r "font-family" with
        | None -> None
        | Some i -> (
            match (String.index_from_opt r i ':', String.index_from_opt r i ';') with
            | Some c, Some e when e > c -> Some (String.trim (String.sub r (c + 1) (e - c - 1)))
            | _ -> None))
      rules
  in
  (String.concat "\n" rules, family)

let esc = Html.escape_text

let doc ~css ~family body =
  Printf.sprintf
    {|<!doctype html><html><head><meta charset="utf-8"><style>%s
html,body{margin:0;width:%dpx;height:%dpx;overflow:hidden}
body{display:flex;align-items:center;justify-content:center;gap:36px;font:600 30px/1.25 %s;color:#1d1d1d;background:radial-gradient(circle at 50%% 40%%,#ffffff 0,#f1eee8 75%%)}
.pg{display:block;background:#fff;box-shadow:0 2px 6px rgba(0,0,0,.18),0 18px 40px rgba(0,0,0,.16)}
.col{display:flex;flex-direction:column;align-items:center;gap:22px}
.grid{display:grid;gap:30px 34px;align-items:end}
.cap{text-align:center;max-width:260px;font-size:22px}
.cap small{display:block;font-weight:400;color:#555;font-size:18px}
h2{margin:0;font-size:40px}
.sizes{display:flex;align-items:flex-end;gap:42px}
.paper{border:3px solid #444;background:#fff;box-shadow:0 18px 40px rgba(0,0,0,.14)}
.paper img{width:100%%;height:100%%;display:block}
</style></head><body>%s</body></html>|}
    css width height
    (match family with Some f -> f ^ ", sans-serif" | None -> "sans-serif")
    body

let make ~lang ~css ~files ~first:((e : Build.edition), pages) ~covers =
  let w = Wording.for_lang lang in
  let css, family = match css with Some c -> faces c | None -> ("", None) in
  let ratio = e.edition.paper.width /. e.edition.paper.height in
  let url k = Printf.sprintf "%s_listing/page-%d.jpg" Layout.origin k in
  let page k h =
    Printf.sprintf {|<img class="pg" src="%s" style="height:%gpx;width:%gpx" alt="">|} (url k) h
      (h *. ratio)
  in
  let doc = doc ~css ~family in
  let parts = parts e in
  let total = List.length e.pages in
  let cover = ("01-cover.jpg", doc (page 0 tallest)) in
  let included =
    let shown = List.filteri (fun i _ -> i < 12) parts in
    (* Up to four parts side by side; more in two rows. *)
    let n = List.length shown in
    let cols = if n <= 4 then max 1 n else (n + 1) / 2 in
    let thumb =
      Float.min 330.
        ((float_of_int width -. 160. -. (float_of_int (cols - 1) *. 34.))
        /. float_of_int cols /. ratio)
    in
    if parts = [] then []
    else
      [
        ( "02-included.jpg",
          doc
            (Printf.sprintf
               {|<div class="col"><h2>%s</h2><div class="grid" style="grid-template-columns:repeat(%d,auto)">%s</div></div>|}
               (esc (Wording.fill w.included (string_of_int total)))
               cols
               (String.concat ""
                  (List.map
                     (fun (part, first, n) ->
                       Printf.sprintf
                         {|<div class="col">%s<div class="cap">%s<small>%s</small></div></div>|}
                         (page first thumb) (esc part)
                         (esc (Wording.count w n)))
                     shown))) );
      ]
  in
  let per_part =
    List.filter (fun (_, first, _) -> first <> 0) parts
    |> List.mapi (fun i (part, first, n) ->
        (* One page at full height; two side by side, as large as the width allows. *)
        let pages =
          if n > 1 then
            let h = Float.min 860. ((float_of_int width -. 160. -. 36.) /. (2. *. ratio)) in
            page first h ^ page (first + 1) h
          else page first 900.
        in
        ( Printf.sprintf "%02d-%s.jpg" (i + 3)
            (Lfm_base.Slug.make ~max:60 ~fallback:"printable" part),
          doc
            (Printf.sprintf
               {|<div class="col"><div style="display:flex;gap:36px">%s</div><div class="cap" style="max-width:1100px">%s<small>%s</small></div></div>|}
               pages (esc part)
               (esc (Wording.count w n))) ))
  in
  let sizes =
    let paper (p : Edition.paper) =
      let px = 2.6 in
      Printf.sprintf
        {|<div class="col"><div class="paper" style="width:%gpx;height:%gpx"><img src="%s_listing/cover-%s.jpg" alt=""></div><div class="cap">%s<small>%g × %g mm</small></div></div>|}
        (p.width *. px) (p.height *. px) Layout.origin p.key (esc p.label) p.width p.height
    in
    doc
      (Printf.sprintf
         {|<div class="col"><div class="sizes">%s</div><div class="cap" style="max-width:1100px">%s</div></div>|}
         (String.concat "" (List.map (fun (p, _) -> paper p) covers))
         (esc (Wording.fill w.sizes_line (string_of_int total))))
  in
  let planned = (cover :: included) @ per_part in
  let planned = List.filteri (fun i _ -> i < max_images - 1) planned in
  let planned = planned @ [ (Printf.sprintf "%02d-sizes.jpg" (List.length planned + 1), sizes) ] in
  let images =
    List.map (fun (k, jpeg) -> { Lfm_native.Style.url = url k; data = jpeg }) pages
    @ List.map
        (fun ((p : Edition.paper), jpeg) ->
          {
            Lfm_native.Style.url = Printf.sprintf "%s_listing/cover-%s.jpg" Layout.origin p.key;
            data = jpeg;
          })
        covers
  in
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
        }
      ~files:(images @ List.map fst files)
      (List.map
         (fun (n, html) -> (n, { Lfm_native.Paint.html; base = Layout.origin; width; height }))
         planned)
  with
  | Error e -> Error e
  | Ok painted -> (
      match
        List.find_map (fun (_, r) -> match r with Error e -> Some e | Ok _ -> None) painted
      with
      | Some e -> Error e
      | None ->
          Ok
            (List.filter_map
               (fun (n, r) ->
                 match r with
                 | Ok (f : Lfm_native.Paint.frames) ->
                     Option.map
                       (fun (full : Lfm_native.Paint.full) -> { name = n; jpeg = full.image })
                       f.full
                 | Error _ -> None)
               painted))
