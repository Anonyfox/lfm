(* layout.contrast: text below the WCAG minimum on the ground painted under it, at each screen in
   both schemes. *)
open Lfm_base
open Layout_base

(* HTML elements by interned tag: an integer compare, and a misspelt name fails at start-up. *)
let t_html = Tag.v "html"
let t_body = Tag.v "body"

(* ── layout.contrast ── *)

module C = Lfm_palette.Color

(* Chrome's canvas when a page allows dark and dark is asked for. *)
let dark_canvas = C.of_srgb (18. /. 255.) (18. /. 255.) (18. /. 255.) 1.

let weight s =
  match String.trim s with
  | "bold" | "bolder" -> 700
  | "normal" | "lighter" -> 400
  | w -> Option.value ~default:400 (int_of_string_opt w)

type contrast = {
  ratio : float;
  said : unit -> string;
  need : float;
  variant : Styles.variant;
  flat : bool;
}

(* The lowest ratio of each element's text on each screen, by element * 8 + the screen's index:
   every one with [all], else only those below the minimum (what the checks read, and all a build
   pays for). *)
let measure ~all c : (int, contrast) Hashtbl.t =
  let low = Hashtbl.create (if all then 256 else 8) in
  if not (Styles.available c) then low
  else begin
    let d = Ctx.dom c in
    let n = Dom.length d in
    (* Colours parsed once per distinct style: elements and screens alike share rows. *)
    let parsed = Hashtbl.create 32 in
    let colour v i prop tag =
      let row = Styles.row c v i in
      if row < 0 then None
      else
        match Hashtbl.find_opt parsed (row, tag) with
        | Some col -> col
        | None ->
            let col = match C.parse (Styles.get c v i prop) with x :: _ -> Some x | [] -> None in
            Hashtbl.replace parsed (row, tag) col;
            col
    in
    List.iter
      (fun v ->
        let m = Frames.make c v in
        let get i p = Styles.get c v i p in
        (* The canvas: the root's background, else the body's (browsers paint the whole
               canvas with it), else the browser's own, dark where the page allows dark. *)
        let find tag =
          let rec go i = if i >= n then -1 else if Dom.is d i tag then i else go (i + 1) in
          go 0
        in
        let html = find t_html and body = find t_body in
        let opaque i =
          if i < 0 then None
          else
            match colour v i Styles.Background_color 1 with
            | Some col when col.alpha > 0. -> Some col
            | _ -> None
        in
        let base =
          if Styles.dark v && html >= 0 && Text.contains (get html Styles.Color_scheme) "dark" then
            dark_canvas
          else C.white
        in
        let canvas =
          match opaque html with
          | Some col -> C.over col base
          | None -> ( match opaque body with Some col -> C.over col base | None -> base)
        in
        let propagated = match opaque html with Some _ -> html | None -> body in
        (* What paints a colour: the candidates for a flat ground, with their colour. *)
        let painters =
          List.filter_map
            (fun i ->
              if Frames.alpha m i <= 0. || i = propagated || (i = html && propagated = body) then
                None
              else
                match colour v i Styles.Background_color 1 with
                | Some col when col.alpha > 0. ->
                    Some (i, { col with alpha = col.alpha *. Frames.alpha m i })
                | _ -> None)
            (List.init n Fun.id)
          (* In paint order once, so a run's ground is a filter of them. *)
          |> List.sort (fun (a, _) (b, _) -> compare (Frames.paint m a, a) (Frames.paint m b, b))
        in
        (* An element's ink and the ratio its text needs, once however many runs it has. *)
        let inks = Hashtbl.create 64 in
        (* The colour filters show an element's ink in, where they change it. *)
        let tints = Hashtbl.create 8 in
        Array.iter
          (fun (t : Lfm_native.Style.text) ->
            Array.iter (fun (el, c) -> Hashtbl.replace tints el c) t.inks)
          (Styles.texts c v);
        let ink el =
          match Hashtbl.find_opt inks el with
          | Some x -> x
          | None ->
              let transparent_fill =
                match colour v el Styles.Text_fill_color 2 with
                | Some f -> f.alpha = 0.
                | None -> false
              in
              let x =
                let painted =
                  match Hashtbl.find_opt tints el with
                  | Some (r, g, b, a) -> Some (C.of_srgb r g b a)
                  | None -> colour v el Styles.Color 0
                in
                match painted with
                | Some fg when not transparent_fill ->
                    let fg = { fg with alpha = fg.alpha *. Frames.alpha m el } in
                    let size = Value.px0 (get el Styles.Font_size) *. Styles.scale c v el in
                    Some
                      (fg, Contrast.need ~px:size ~bold:(weight (get el Styles.Font_weight) >= 700))
                | _ -> None
              in
              Hashtbl.replace inks el x;
              x
        in
        Array.iter
          (fun (t : Lfm_native.Style.text) ->
            Array.iter
              (fun (r : Lfm_native.Style.run) ->
                let el = r.owner in
                (* What of the run shows: boxes that clip their overflow cut it. *)
                match if el < 0 then None else Frames.visible m el (r.x, r.y, r.w, r.h) with
                | None -> ()
                | Some (x, y, w, h) -> (
                    let r = { r with x; y; w; h } in
                    if
                      r.w >= 4. && r.h >= 4. && wordy t.text r.start r.stop
                      && Frames.gap m el = None
                      && legible m c v el
                      && not (Ctx.Fact.get c unseen).(el)
                    then
                      match ink el with
                      | Some (fg, need) ->
                          let flat = r.ground = None in
                          let verdict =
                            match r.ground with
                            | Some g -> Contrast.judge ~fg ~flat:canvas ~varied:g ()
                            | None ->
                                let cx = r.x +. (r.w /. 2.) and cy = r.y +. (r.h /. 2.) in
                                let own = Frames.paint m el in
                                let ground =
                                  List.filter
                                    (fun (i, _) ->
                                      Styles.covers c v i cx cy
                                      && (Frames.paint m i <= own || Frames.inside d el i))
                                    painters
                                  |> List.fold_left (fun g (_, col) -> C.over col g) canvas
                                in
                                Contrast.judge ~fg ~flat:ground ()
                          in
                          let ratio = verdict.ratio in
                          let said () =
                            if verdict.varied then
                              Printf.sprintf "%s on an image or gradient, as %s as %s in places"
                                (C.to_hex fg)
                                (if verdict.lighter then "light" else "dark")
                                (C.to_hex verdict.ground)
                            else
                              Printf.sprintf "%s on %s" (C.to_hex verdict.ink)
                                (C.to_hex verdict.ground)
                          in
                          if all || ratio < need -. 0.005 then begin
                            let key = (el * 8) + Styles.variant_index v in
                            match Hashtbl.find_opt low key with
                            | Some x when x.ratio <= ratio -> ()
                            | _ -> Hashtbl.replace low key { ratio; said; need; variant = v; flat }
                          end
                      | _ -> ()))
              t.runs)
          (Styles.texts c v))
      Styles.all;
    low
  end

let contrasts = Ctx.Fact.v "layout.contrasts" (measure ~all:true)

let contrast_of c i v =
  Hashtbl.find_opt (Ctx.Fact.get c contrasts) ((i * 8) + Styles.variant_index v)

let low_contrast =
  Ctx.Fact.v "layout.low-contrast" (fun c ->
      Hashtbl.fold (fun key x acc -> (key / 8, x) :: acc) (measure ~all:false c) []
      |> List.sort (fun (i, a) (j, b) -> compare (a.ratio, i, a.variant) (b.ratio, j, b.variant)))

let contrast_check =
  Check.page "layout.contrast"
    ~media:(Check.Screen "paper: printable.contrast, with Contrast on the paper's ground")
    [ contrast ] (fun c ->
      let d = Ctx.dom c in
      (* Each element once, at its lowest ratio (the list is lowest first). *)
      let seen = Hashtbl.create 8 in
      let found =
        List.filter_map
          (fun (i, x) ->
            if Hashtbl.mem seen i then None
            else (
              Hashtbl.replace seen i ();
              Some (i, x)))
          (Ctx.Fact.get c low_contrast)
      in
      match found with
      | [] -> ()
      | (el, _) :: _ ->
          let shown =
            List.filteri (fun k _ -> k < 5) found
            |> List.map (fun (i, x) ->
                Printf.sprintf "%s has %.2f:1 (%s), needs %.1f:1, at %s%s" (Dom.label d i)
                  (Float.of_int (truncate (x.ratio *. 100.)) /. 100.)
                  (x.said ()) x.need (screen_name x.variant)
                  (if Styles.dark x.variant then " in dark" else ""))
          in
          let more =
            match List.length found - 5 with
            | k when k > 0 -> Printf.sprintf "; and %d more" k
            | _ -> ""
          in
          Ctx.report c contrast ~el
            (Printf.sprintf "Text below the WCAG contrast minimum: %s%s." (String.concat "; " shown)
               more)
            ~fix:
              "Darken or lighten the text or its ground until it reaches the ratio; large text (24 \
               px, or 18.7 px bold) needs 3:1, other text 4.5:1. Over an image, give the text a \
               scrim or a solid ground of its own.")
