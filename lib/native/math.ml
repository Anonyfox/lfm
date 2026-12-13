(* native/rust/src/math.rs. *)
open Engine

type rendered = { svg : string; width : float; height : float; depth : float; mathml : string }

let attribution =
  "Math fonts: KaTeX (c) Khan Academy and other contributors, MIT License, \
   https://github.com/KaTeX/KaTeX"

let num k v =
  match req k v with
  | `Float f -> f
  | `Int i -> float_of_int i
  | _ -> malformed (k ^ " is not a number")

let layout_all ~size formulas =
  if formulas = [] then Ok []
  else
    let w =
      Frame.writer ~size:(List.fold_left (fun n (_, t) -> n + String.length t) 0 formulas) ()
    in
    let request =
      Frame.encode w
        (`Assoc
           [
             ("size", `Float size);
             ( "formulas",
               `List
                 (List.map
                    (fun (display, tex) ->
                      `Assoc [ ("tex_blob", Frame.blob w tex); ("display", `Bool display) ])
                    formulas) );
           ])
    in
    call "the math engine (RaTeX)" math_render request (fun v blob ->
        List.map
          (fun (_, a) ->
            match opt_str "error" a with
            | Some why -> Error why
            | None ->
                Ok
                  {
                    svg = blob a "svg_blob";
                    mathml = blob a "mathml_blob";
                    width = num "width" a;
                    height = num "height" a;
                    depth = num "depth" a;
                  })
          (paired "formulas" formulas (list "formulas" v)))

let layout ~size ~display tex =
  match layout_all ~size [ (display, tex) ] with
  | Ok [ r ] -> r
  | Ok _ -> Error "the math engine (RaTeX) answered malformed: another number of formulas"
  | Error e -> Error e

(* ── Tests ── *)

let%fixture contains = Lfm_base.Text.contains

let%test "fractions, sums with limits, matrices and tagged aligned equations are drawn as outlines"
    =
  let set =
    [
      (true, {|\frac{a+b}{c}|});
      (true, {|\sum_{i=1}^{n} i^2 = \frac{n(n+1)(2n+1)}{6}|});
      (true, {|\begin{pmatrix} a & b \\ c & d \end{pmatrix}|});
      (true, {|\begin{aligned} f(x) &= x^2 + 2x + 1 \\ &= (x+1)^2 \end{aligned} \tag{3}|});
      (false, {|x^2|});
    ]
  in
  match layout_all ~size:16. set with
  | Ok rs -> (
      List.length rs = 5
      && List.for_all
           (function
             | Ok r ->
                 contains r.svg "<path fill=\"currentColor\" d=\"M"
                 && (not (contains r.svg "<text"))
                 && r.width > 0. && r.height > 0. && r.depth >= 0. && contains r.mathml "<math"
             | Error _ -> false)
           rs
      && (match List.nth rs 3 with Ok r -> contains r.mathml "<mtext>(3)</mtext>" | _ -> false)
      &&
      match List.nth rs 4 with
      | Ok r -> not (contains r.mathml "display=\"block\"")
      | Error _ -> false)
  | Error _ -> false

let%test "a bad formula is an error naming the problem; the others still answer" =
  match layout_all ~size:16. [ (true, {|x + \foo y|}); (true, {|\frac{a}{|}); (false, "y") ] with
  | Ok [ Error a; Error b; Ok _ ] ->
      contains a {|\foo|} && contains a "character 5" && contains b "end of the formula"
  | _ -> false

let%test "the same formula at the same size is the same bytes; sizes scale with the font size" =
  let tex = {|\int_0^\infty e^{-x^2}\,dx = \frac{\sqrt{\pi}}{2}|} in
  match
    ( layout ~size:16. ~display:true tex,
      layout ~size:16. ~display:true tex,
      layout ~size:32. ~display:true tex )
  with
  | Ok a, Ok b, Ok c -> a = b && Float.abs ((c.width /. a.width) -. 2.) < 0.01
  | _ -> false
