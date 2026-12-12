(* The layout family's frame-by-frame rules: the page scrolled half a screen at a time, as a
   visitor sees it. layout.covered (text under a pinned layer) and layout.empty (a stretch with
   nothing legible). *)
open Lfm_base
open Layout_base

(* HTML elements by interned tag: an integer compare, and a misspelt name fails at start-up. *)
let t_img = Tag.v "img"
let t_video = Tag.v "video"
let t_canvas = Tag.v "canvas"
let t_picture = Tag.v "picture"
let t_iframe = Tag.v "iframe"
let t_object = Tag.v "object"
let t_embed = Tag.v "embed"
let t_script = Tag.v "script"

(* ── layout.covered and layout.empty: the page frame by frame ── *)

(* Each element's runs of text worth reading: at least two characters, and what of the run its
   clipping boxes let show at least 4 px each way, as that part. *)
let runs_by_owner c v m =
  let by = Hashtbl.create 64 in
  Array.iter
    (fun (t : Lfm_native.Style.text) ->
      Array.iter
        (fun (r : Lfm_native.Style.run) ->
          if r.owner >= 0 && wordy t.text r.start r.stop then
            match Frames.visible m r.owner (r.x, r.y, r.w, r.h) with
            | Some (x, y, w, h) when w >= 4. && h >= 4. ->
                Hashtbl.replace by r.owner
                  ({ r with x; y; w; h } :: Option.value ~default:[] (Hashtbl.find_opt by r.owner))
            | _ -> ())
        t.runs)
    (Styles.texts c v);
  by

let media d i =
  Dom.is d i t_img || Dom.is d i t_video || Dom.is d i t_canvas || Dom.is d i t_picture
  || Dom.is d i t_iframe || Dom.is d i t_object || Dom.is d i t_embed
  || Dom.foreign d i
     && Dom.name d i = "svg"
     &&
     let p = Dom.parent d i in
     p < 0 || not (Dom.foreign d p)

(* What hides text under it: media, its own background at half opacity or more, or a background
   image, on an element itself at half opacity or more. Transparent boxes do not. *)
let solid c v i =
  let d = Ctx.dom c in
  let get = Styles.get c v i in
  Option.value ~default:1. (float_of_string_opt (get Styles.Opacity)) >= 0.5
  && ((media d i && not (Dom.foreign d i))
     || (match Lfm_palette.Color.parse (get Styles.Background_color) with
       | col :: _ -> col.alpha >= 0.5
       | [] -> false)
     ||
     let bg = get Styles.Background_image in
     Text.contains bg "url(" || Text.contains bg "gradient(")

let fully_on_screen (vw, vh) (x, y, w, h) = x >= 0. && y >= 0. && x +. w <= vw && y +. h <= vh

let covered_check =
  Check.page "layout.covered"
    ~media:
      (Check.Screen
         "screens scroll in frames; paper is judged page by page (printable.overflow, \
          printable.space, printable.safe-margin)") [ covered ] (fun c ->
      if Styles.available c then begin
        let d = Ctx.dom c in
        let n = Dom.length d in
        let reports = ref [] in
        List.iter
          (fun v ->
            let m = Frames.make c v in
            let size = Frames.viewport m in
            (* What can cover: solid boxes inside a pinned layer. *)
            let coverers =
              List.filter
                (fun i ->
                  Frames.pinned m i >= 0 && Frames.alpha m i > 0. && settled m i && solid c v i)
                (List.init n Fun.id)
            in
            if coverers <> [] then begin
              let runs = runs_by_owner c v m in
              let owners =
                Hashtbl.fold
                  (fun el rs acc ->
                    if
                      Frames.pinned m el < 0
                      && settled m el && legible m c v el
                      && not (Ctx.Fact.get c unseen).(el)
                    then (el, List.rev rs) :: acc
                    else acc)
                  runs []
                |> List.sort compare
              in
              (* The layer over a run in this frame, if any. *)
              let cover f el (r : Lfm_native.Style.run) =
                let y = r.y +. Frames.shift f el in
                let cx = r.x +. (r.w /. 2.) and cy = y +. (r.h /. 2.) in
                List.find_map
                  (fun k ->
                    let x, y, w, h = Frames.rect f k in
                    if
                      cx >= x
                      && cx <= x +. w
                      && cy >= y
                      && cy <= y +. h
                      && (not (Frames.inside d k el))
                      && (not (Frames.inside d el k))
                      && Frames.paint m k > Frames.paint m el
                    then Some (Frames.pinned m k)
                    else None)
                  coverers
              in
              (* Shown in this frame: its first run fully on screen, and what covers it. *)
              let shown f el rs =
                List.find_map
                  (fun (r : Lfm_native.Style.run) ->
                    if fully_on_screen size (r.x, r.y +. Frames.shift f el, r.w, r.h) then
                      Some (cover f el r)
                    else None)
                  rs
              in
              let seen = Hashtbl.create 64 and hidden = Hashtbl.create 8 in
              List.iter
                (fun scroll ->
                  let f = Frames.frame m ~scroll in
                  List.iter
                    (fun (el, rs) ->
                      match shown f el rs with
                      | Some None -> Hashtbl.replace seen el ()
                      | Some (Some layer) -> (
                          let _, vh = size in
                          match Hashtbl.find_opt hidden el with
                          | Some (l, from, _) -> Hashtbl.replace hidden el (l, from, scroll +. vh)
                          | None -> Hashtbl.replace hidden el (layer, scroll, scroll +. vh))
                      | None -> ())
                    owners)
                (Frames.scrolls m);
              (* Text covered in every frame is read again in finer steps: what passes under a
                 layer between two frames is readable somewhere. *)
              let suspects =
                List.filter
                  (fun (el, _) -> Hashtbl.mem hidden el && not (Hashtbl.mem seen el))
                  owners
                |> List.filteri (fun k _ -> k < 12)
              in
              let _, vh = size in
              let readable (el, rs) =
                let _, top, _, h = Styles.box c v el in
                let step = Float.max 40. (vh /. 10.) in
                let rec go s =
                  s <= top +. h
                  &&
                  let f = Frames.frame m ~scroll:s in
                  List.exists
                    (fun (r : Lfm_native.Style.run) ->
                      fully_on_screen size (r.x, r.y +. Frames.shift f el, r.w, r.h)
                      && cover f el r = None)
                    rs
                  || go (s +. step)
                in
                go (Float.max 0. (top -. vh))
              in
              match List.filter (fun s -> not (readable s)) suspects with
              | [] -> ()
              | (el, _) :: rest ->
                  let layer, from, upto = Hashtbl.find hidden el in
                  let msg =
                    if rest = [] then
                      Printf.sprintf
                        "At %s %s covers the text of %s in every frame that shows it (page %.0f \
                         to                          %.0f px)"
                        (screen_name v) (Dom.label d layer) (Dom.label d el) from upto
                    else
                      Printf.sprintf
                        "At %s %s covers the text of %s and %d more elements in every frame \
                         that                          shows them (from page %.0f px)"
                        (screen_name v) (Dom.label d layer) (Dom.label d el) (List.length rest) from
                  in
                  reports := (el, msg) :: !reports
            end)
          screens;
        match List.rev !reports with
        | [] -> ()
        | (el, _) :: _ as all ->
            Ctx.report c covered ~el
              (String.concat "; " (List.map snd all) ^ ".")
              ~fix:
                "Give the text a zone the pinned element never overlaps at this size, shrink or \
                 unpin the element, or let the text scroll above it."
      end)

(* Scripts that may reveal what the HTML hides: judged once scripts run, not here. *)
let scripted d =
  let n = Dom.length d in
  let rec go i =
    i < n
    && ((Dom.is d i t_script
        && (not (Dom.in_template d i))
        &&
        match
          String.lowercase_ascii (String.trim (Option.value ~default:"" (Dom.attr d i "type")))
        with
        | "" | "module" | "text/javascript" | "application/javascript" -> true
        | _ -> false)
       || go (i + 1))
  in
  go 0

(* A screen size by its width, as the frames name it. *)
let screen_of_width w =
  List.find_opt (fun v -> fst (Styles.size v) = w) screens |> Option.value ~default:Styles.phone

let report_empty c all =
  match all with
  | [] -> ()
  | all ->
      let shown =
        List.filteri (fun k _ -> k < 4) all
        |> List.map (fun (v, from, upto, faint) ->
            Printf.sprintf "%s at %s from %.0f to %.0f px"
              (if faint then "only faded content" else "no legible text or image")
              (screen_name v) from upto)
      in
      let more =
        match List.length all - 4 with k when k > 0 -> Printf.sprintf "; and %d more" k | _ -> ""
      in
      Ctx.report c empty
        (Printf.sprintf "The page shows %s%s." (String.concat "; " shown) more)
        ~fix:
          "Every frame needs legible content or an obvious continuation: tighten the spacing, let \
           each item stay legible until the next arrives, fade whole units, keep a cue inside \
           pinned parts."

let empty_check =
  Check.page "layout.empty" ~media:(Check.Screen "paper: printable.space, page by page") [ empty ]
    (fun c ->
      (* A page whose scripts change it or respond to scrolling is judged as they leave each
         frame; one whose scripts do neither, as served. *)
      match Styles.script c with
      | Some { empty = Some stretches; _ } ->
          report_empty c
            (List.map
               (fun (s : Lfm_native.Style.stretch) ->
                 (screen_of_width s.width, s.from, s.upto, s.faint))
               stretches)
      | Some { empty = None; _ } | None ->
          if Styles.available c && (Styles.script c <> None || not (scripted (Ctx.dom c))) then begin
            let d = Ctx.dom c in
            let n = Dom.length d in
            let stretches = ref [] in
            List.iter
              (fun v ->
                let m = Frames.make c v in
                let vw, vh = Frames.viewport m in
                let runs = runs_by_owner c v m in
                let visible (x, y, w, h) =
                  let w = Float.min (x +. w) vw -. Float.max x 0.
                  and h = Float.min (y +. h) vh -. Float.max y 0. in
                  if w > 0. && h > 0. then w *. h else 0.
                in
                let backgrounds =
                  List.filter
                    (fun i ->
                      Frames.alpha m i > 0.
                      && Text.contains (Styles.get c v i Styles.Background_image) "url(")
                    (List.init n Fun.id)
                in
                let images =
                  List.filter (fun i -> Frames.alpha m i > 0. && media d i) (List.init n Fun.id)
                in
                (* Legible, faint (from 15 % opacity) or nothing, in one frame. *)
                let judge scroll =
                  let f = Frames.frame m ~scroll in
                  let faint = ref false in
                  let ok i =
                    (not (settled m i))
                    || (not (Frames.chrome m i))
                       && Styles.get c v i Styles.Visibility = "visible"
                       &&
                       let a = Frames.alpha m i in
                       if a >= 0.5 then true
                       else (
                         if a >= 0.15 then faint := true;
                         false)
                  in
                  let legible =
                    List.exists
                      (fun i ->
                        let ((_, _, w, h) as r) = Frames.rect f i in
                        w >= 64. && h >= 64. && visible r >= 48. *. 48. && ok i)
                      images
                    || List.exists
                         (fun i -> visible (Frames.rect f i) >= 0.25 *. vw *. vh && ok i)
                         backgrounds
                    || Hashtbl.fold
                         (fun el rs acc ->
                           acc
                           || List.exists
                                (fun (r : Lfm_native.Style.run) ->
                                  visible (r.x, r.y +. Frames.shift f el, r.w, r.h) >= 16.)
                                rs
                              && ok el)
                         runs false
                  in
                  if legible then None else Some !faint
                in
                let frames =
                  List.filter_map
                    (fun s -> Option.map (fun faint -> (s, faint)) (judge s))
                    (Frames.scrolls m)
                in
                (* Consecutive empty frames are one stretch. *)
                let rec merge = function
                  | [] -> []
                  | (s, faint) :: rest ->
                      let rec take last = function
                        | (s', f') :: more when s' -. last <= vh && f' = faint -> take s' more
                        | more -> (last, more)
                      in
                      let last, more = take s rest in
                      (v, s, last +. vh, faint) :: merge more
                in
                stretches := !stretches @ merge frames)
              screens;
            report_empty c !stretches
          end)
