module C = Lfm_palette.Color

let need ~px ~bold = if px >= 24. || (bold && px >= 18.66) then 3. else 4.5

type verdict = { ratio : float; ink : C.t; ground : C.t; varied : bool; lighter : bool }

(* A grey of the given relative luminance, to name a measured ground. *)
let gray l =
  let s = if l <= 0.0031308 then 12.92 *. l else (1.055 *. Float.pow l (1. /. 2.4)) -. 0.055 in
  let s = Float.max 0. (Float.min 1. s) in
  C.of_srgb s s s 1.

let judge ~(fg : C.t) ~(flat : C.t) ?varied () =
  match varied with
  | Some (lo, mid, hi) ->
      let lf = (fg.alpha *. C.luminance fg) +. ((1. -. fg.alpha) *. mid) in
      let worst = if lf > mid then hi else lo in
      { ratio = C.ratio lf worst; ink = fg; ground = gray worst; varied = true; lighter = lf > mid }
  | None ->
      let ink = C.over fg flat in
      {
        ratio = C.contrast ink flat;
        ink;
        ground = flat;
        varied = false;
        lighter = C.luminance ink > C.luminance flat;
      }

let%test "thresholds by size and weight; a varied ground is judged at its worst part" =
  let black = C.of_srgb 0. 0. 0. 1. and white = C.of_srgb 1. 1. 1. 1. in
  need ~px:16. ~bold:false = 4.5
  && need ~px:24. ~bold:false = 3.
  && need ~px:19. ~bold:true = 3.
  && (judge ~fg:black ~flat:white ()).ratio > 20.
  (* Dark text on a ground whose median is light but whose lightest tenth is dark grey. *)
  && (judge ~fg:black ~flat:white ~varied:(0.05, 0.6, 0.1) ()).ratio < 3.
