open Chart_spec
open Chart_axis

(* ── Statistics ── *)

type box = {
  n : int;
  q1 : float;
  median : float;
  q3 : float;
  low : float;
  high : float;
  outliers : float list;
}

let quantile a p =
  let n = Array.length a in
  let h = float_of_int (n - 1) *. p in
  let lo = int_of_float (Float.floor h) in
  if lo + 1 >= n then a.(n - 1) else a.(lo) +. ((h -. float_of_int lo) *. (a.(lo + 1) -. a.(lo)))

let sorted l =
  let a = Array.of_list l in
  Array.sort Float.compare a;
  a

let box values =
  match values with
  | [] -> None
  | _ ->
      let a = sorted values in
      let q1 = quantile a 0.25 and median = quantile a 0.5 and q3 = quantile a 0.75 in
      let iqr = q3 -. q1 in
      let lo_fence = Float.fma (-1.5) iqr q1 and hi_fence = Float.fma 1.5 iqr q3 in
      let inside = List.filter (fun v -> v >= lo_fence && v <= hi_fence) (Array.to_list a) in
      let low = List.fold_left Float.min q1 inside and high = List.fold_left Float.max q3 inside in
      Some
        {
          n = Array.length a;
          q1;
          median;
          q3;
          low;
          high;
          outliers = List.filter (fun v -> v < lo_fence || v > hi_fence) (Array.to_list a);
        }

let fit points =
  let n = float_of_int (List.length points) in
  if n < 2. then None
  else
    let mx = List.fold_left (fun s (x, _) -> s +. x) 0. points /. n in
    let my = List.fold_left (fun s (_, y) -> s +. y) 0. points /. n in
    let sxx = List.fold_left (fun s (x, _) -> s +. ((x -. mx) ** 2.)) 0. points in
    let sxy = List.fold_left (fun s (x, y) -> Float.fma (x -. mx) (y -. my) s) 0. points in
    if sxx <= 0. then None
    else
      let slope = sxy /. sxx in
      Some (slope, Float.fma (-.slope) mx my)

let nice_up x =
  let e = Float.floor (Float.log10 x) in
  let p = 10. ** e in
  let f = x /. p in
  let n = List.find (fun m -> f <= m +. 1e-9) [ 1.; 2.; 2.5; 5.; 10. ] in
  n *. p

let bins values =
  match values with
  | [] -> (0., 1., 1)
  | _ ->
      let a = sorted values in
      let n = Array.length a in
      let lo = a.(0) and hi = a.(n - 1) in
      if hi <= lo then (Float.floor lo, 1., 1)
      else
        let iqr = quantile a 0.75 -. quantile a 0.25 in
        let raw =
          if iqr > 0. then 2. *. iqr /. Float.cbrt (float_of_int n)
          else (hi -. lo) /. (Float.ceil (Float.log2 (float_of_int n)) +. 1.)
        in
        let raw = Float.max raw ((hi -. lo) /. 100.) in
        let w = nice_up raw in
        let start = snap w (Float.floor ((lo /. w) +. 1e-9) *. w) in
        let count = max 1 (int_of_float (Float.ceil (((hi -. start) /. w) -. 1e-9))) in
        let count =
          if Float.fma (float_of_int count) w start <= hi +. 1e-12 then count + 1 else count
        in
        (start, w, count)

let t95 =
  [|
    12.706;
    4.303;
    3.182;
    2.776;
    2.571;
    2.447;
    2.365;
    2.306;
    2.262;
    2.228;
    2.201;
    2.179;
    2.160;
    2.145;
    2.131;
    2.120;
    2.110;
    2.101;
    2.093;
    2.086;
    2.080;
    2.074;
    2.069;
    2.064;
    2.060;
    2.056;
    2.052;
    2.048;
    2.045;
    2.042;
  |]

let mean l = List.fold_left ( +. ) 0. l /. float_of_int (List.length l)

let interval kind values =
  let n = List.length values in
  if n < 2 then None
  else
    let m = mean values in
    let sd =
      Float.sqrt
        (List.fold_left (fun s v -> s +. ((v -. m) ** 2.)) 0. values /. float_of_int (n - 1))
    in
    let se = sd /. Float.sqrt (float_of_int n) in
    let df = n - 1 in
    let t = if df <= 30 then t95.(df - 1) else 1.96 +. (2.5 /. float_of_int df) in
    Some (match kind with Sd -> sd | Se -> se | Ci95 -> t *. se)

let%test "box plot statistics on a known sample" =
  match box [ 9.; 1.; 2.; 3.; 4.; 5.; 6.; 7.; 8.; 100. ] with
  | Some b ->
      b.n = 10 && b.q1 = 3.25 && b.median = 5.5 && b.q3 = 7.75 && b.low = 1. && b.high = 9.
      && b.outliers = [ 100. ]
  | None -> false

let%test "least squares fits a line exactly and a noisy one by hand" =
  fit [ (0., 1.); (1., 3.); (2., 5.) ] = Some (2., 1.)
  && (match fit [ (1., 1.); (2., 2.); (3., 2.) ] with
    | Some (s, i) -> Float.abs (s -. 0.5) < 1e-12 && Float.abs (i -. (2. /. 3.)) < 1e-12
    | None -> false)
  && fit [ (1., 1.); (1., 2.) ] = None

let%test "Freedman–Diaconis bins, rounded to readable edges" =
  bins (List.init 100 (fun i -> float_of_int (i + 1))) = (0., 25., 5)
  && bins [ 3.; 3.; 3. ] = (3., 1., 1)
  &&
  let start, w, n = bins [ 0.12; 0.4; 0.41; 0.55; 0.9 ] in
  start <= 0.12 && Float.fma (float_of_int n) w start > 0.9

let%test "error bars over raw values: sd, se and the t-based 95% interval" =
  let v = [ 2.; 4.; 4.; 4.; 5.; 5.; 7.; 9. ] in
  let near a b = match a with Some a -> Float.abs (a -. b) < 1e-3 | None -> false in
  near (interval Sd v) 2.138
  && near (interval Se v) 0.756
  && near (interval Ci95 v) 1.788
  && interval Sd [ 1. ] = None
