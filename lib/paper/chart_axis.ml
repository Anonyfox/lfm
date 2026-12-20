(* ── Numbers ── *)

let nice x round =
  let e = Float.floor (Float.log10 x) in
  let p = 10. ** e in
  let f = x /. p in
  let n =
    if round then if f < 1.5 then 1. else if f < 3. then 2. else if f < 7. then 5. else 10.
    else if f <= 1. then 1.
    else if f <= 2. then 2.
    else if f <= 5. then 5.
    else 10.
  in
  n *. p

(* Snaps a computed tick to the decimals its step has, so 0.30000000000000004 is 0.3. *)
let snap step v =
  let d = Float.max 0. (Float.ceil (-.Float.log10 step) +. 2.) in
  let m = 10. ** d in
  let r = Float.round (v *. m) /. m in
  if r = 0. then 0. else r

let ticks ?(count = 5) lo hi =
  let lo, hi = if lo <= hi then (lo, hi) else (hi, lo) in
  let lo, hi =
    if hi -. lo > 0. && Float.is_finite (hi -. lo) then (lo, hi)
    else if lo = 0. then (0., 1.)
    else (Float.fma (-.Float.abs lo) 0.5 lo, Float.fma (Float.abs hi) 0.5 hi)
  in
  let range = nice (hi -. lo) false in
  let step = nice (range /. float_of_int (max 1 (count - 1))) true in
  let a = Float.floor ((lo /. step) +. 1e-9) and b = Float.ceil ((hi /. step) -. 1e-9) in
  let n = int_of_float (b -. a) in
  let ts = List.init (n + 1) (fun k -> snap step ((a +. float_of_int k) *. step)) in
  (List.hd ts, List.nth ts n, ts)

let log_ticks lo hi =
  let lo = if lo > 0. then lo else 1e-3 and hi = if hi > 0. then hi else 1. in
  let a = Float.floor (Float.log10 lo +. 1e-9) and b = Float.ceil (Float.log10 hi -. 1e-9) in
  let b = if b <= a then a +. 1. else b in
  let decades = int_of_float (b -. a) in
  let dense = Float.log10 hi -. Float.log10 lo < 2. in
  let ts =
    List.concat
      (List.init (decades + 1) (fun k ->
           let p = 10. ** (a +. float_of_int k) in
           if dense && k < decades then [ p; 2. *. p; 5. *. p ] else [ p ]))
  in
  let ts = List.map (fun v -> snap v v) ts in
  (List.hd ts, List.nth ts (List.length ts - 1), ts)

(* A number in a chart: the language's marks, a typographic minus. *)
let format ?group ~lang ~decimals v =
  Lfm_base.Numbers.format ?group ~minus:"\u{2212}" ~lang ~decimals v

(* The fewest decimals (to 6) that write every tick exactly. *)
let decimals_for ts =
  let rec go d =
    if d >= 6 then 6
    else
      let m = 10. ** float_of_int d in
      if
        List.for_all
          (fun t ->
            Float.abs (Float.fma t m (-.Float.round (t *. m)))
            < 1e-6 *. Float.max 1. (Float.abs t *. m))
          ts
      then d
      else go (d + 1)
  in
  go 0

type num = {
  lo : float;
  hi : float;
  marks : float list;
  log : bool;
  decimals : int;
  group : bool;  (** Digit groups in its labels; none on years and other four-digit codes. *)
}

type axis = Num of num | Cat of string list

let num_axis ?(zero = false) ?(log = false) ?(count = 5) values =
  let values = if log then List.filter (fun v -> v > 0.) values else values in
  let whole = values <> [] && List.for_all Float.is_integer values in
  (* Years, and codes of four digits: 2016, never 2,016. *)
  let group = not (whole && List.for_all (fun v -> v >= 1000. && v <= 9999.) values) in
  let values = if zero && not log then 0. :: values else values in
  match values with
  | [] ->
      let lo, hi, marks = if log then log_ticks 1. 10. else ticks 0. 1. in
      { lo; hi; marks; log; decimals = decimals_for marks; group }
  | v :: _ ->
      let lo = List.fold_left Float.min v values and hi = List.fold_left Float.max v values in
      let lo, hi, marks = if log then log_ticks lo hi else ticks ~count lo hi in
      (* Values that are all whole numbers take ticks on whole numbers only: no 2016.5. *)
      let lo, hi, marks =
        if log || (not whole) || List.for_all Float.is_integer marks then (lo, hi, marks)
        else
          let a = Float.floor lo and b = Float.ceil hi in
          let n = int_of_float (b -. a) in
          let step = max 1 ((n + count - 2) / max 1 (count - 1)) in
          let ms = List.init ((n / step) + 1) (fun k -> a +. float_of_int (k * step)) in
          let last = List.nth ms (List.length ms - 1) in
          let ms = if last < b then ms @ [ last +. float_of_int step ] else ms in
          (a, List.nth ms (List.length ms - 1), ms)
      in
      { lo; hi; marks; log; decimals = decimals_for marks; group }

let tick_text ~lang (a : num) v =
  if a.log then format ~group:a.group ~lang ~decimals:(decimals_for [ v ]) v
  else format ~group:a.group ~lang ~decimals:a.decimals v

let labels_of ~lang = function Num a -> List.map (tick_text ~lang a) a.marks | Cat cs -> cs

(* Where a value of a numeric axis falls, from 0 to 1. *)
let share (a : num) v =
  if a.log then
    let t v = Float.log10 (Float.max v 1e-300) in
    (t v -. t a.lo) /. (t a.hi -. t a.lo)
  else (v -. a.lo) /. (a.hi -. a.lo)

let%test "ticks fall on nice values for typical ranges" =
  ticks 0. 97. = (0., 100., [ 0.; 20.; 40.; 60.; 80.; 100. ])
  && ticks 0.13 0.87 = (0., 1., [ 0.; 0.2; 0.4; 0.6; 0.8; 1. ])
  && ticks (-3.2) 4.1 = (-4., 6., [ -4.; -2.; 0.; 2.; 4.; 6. ])
  && ticks 1990. 2025. = (1990., 2030., [ 1990.; 2000.; 2010.; 2020.; 2030. ])
  && ticks 5. 5. = (2., 8., [ 2.; 3.; 4.; 5.; 6.; 7.; 8. ])
  && log_ticks 3. 4200. = (1., 10000., [ 1.; 10.; 100.; 1000.; 10000. ])
  && log_ticks 0.05 0.8 = (0.01, 1., [ 0.01; 0.02; 0.05; 0.1; 0.2; 0.5; 1. ])

let%test "chart numbers take the language's marks and a typographic minus" =
  format ~lang:"en" ~decimals:1 1234.5 = "1,234.5"
  && format ~lang:"de" ~decimals:2 (-0.25) = "\u{2212}0,25"
  && format ~lang:"de-CH" ~decimals:1 12345.5 = "12\u{2019}345.5"
  && format ~lang:"en" ~decimals:1 (-0.01) = "0.0"

let%test "a year axis: ticks on whole years, no digit group, no .0" =
  let a = num_axis [ 2016.; 2017.; 2018. ] in
  let labels = labels_of ~lang:"en" (Num a) in
  List.for_all Float.is_integer a.marks
  && labels = [ "2016"; "2017"; "2018" ]
  && labels_of ~lang:"de" (Num (num_axis [ 2015.; 2016.; 2020.; 2023. ]))
     |> List.for_all (fun l -> String.length l = 4)
  (* Counts in the thousands keep their groups; fractions keep their decimals. *)
  && labels_of ~lang:"en" (Num (num_axis [ 1200.; 18000. ]))
     |> List.exists (fun l -> String.contains l ',')
  && labels_of ~lang:"en" (Num (num_axis [ 0.2; 0.9 ]))
     |> List.exists (fun l -> String.contains l '.')
  (* A range of whole numbers narrower than the default ticks: 1, 2, 3, never 1.5. *)
  && List.for_all Float.is_integer (num_axis [ 1.; 2.; 3. ]).marks
