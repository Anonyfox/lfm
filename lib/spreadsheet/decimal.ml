(* "%.{p}e" is correctly rounded, so the first precision whose text reads back exactly is the shortest
   form: a shorter decimal that reads back would also be the correctly rounded one at its length.
   Fifteen digits always fit a double's precision of ~15.95, so 15 to 17 are the only candidates
   worth printing; the form at 15 digits carries its shorter forms as trailing zeros. Subnormal
   numbers have less precision, so they try every length. *)
let shortest f =
  let f = Float.abs f in
  let rec go p =
    let s = Printf.sprintf "%.*e" p f in
    if p >= 16 || float_of_string s = f then s else go (p + 1)
  in
  let s = go (if f < Float.min_float then 0 else 14) in
  let e = String.index s 'e' in
  let mantissa = String.sub s 0 e in
  let exp = int_of_string (String.sub s (e + 1) (String.length s - e - 1)) in
  let digits = String.concat "" (String.split_on_char '.' mantissa) in
  let last = ref (String.length digits - 1) in
  while !last > 0 && digits.[!last] = '0' do
    decr last
  done;
  (String.sub digits 0 (!last + 1), exp + 1)

let plain f =
  if f = 0. || not (Float.is_finite f) then if Float.is_finite f then "0" else string_of_float f
  else if Float.is_integer f && Float.abs f < 1e15 then string_of_int (int_of_float f)
  else
    let d, e = shortest f in
    let n = String.length d in
    let body =
      if e <= 0 then "0." ^ String.make (-e) '0' ^ d
      else if e >= n then d ^ String.make (e - n) '0'
      else String.sub d 0 e ^ "." ^ String.sub d e (n - e)
    in
    if f < 0. then "-" ^ body else body

type mode = Half_away | Up | Down

(* The digit string plus one in its last place; "99" becomes "100". *)
let increment d =
  let b = Bytes.of_string d in
  let rec go i =
    if i < 0 then "1" ^ Bytes.to_string b
    else if Bytes.get b i = '9' then (
      Bytes.set b i '0';
      go (i - 1))
    else (
      Bytes.set b i (Char.chr (Char.code (Bytes.get b i) + 1));
      Bytes.to_string b)
  in
  go (String.length d - 1)

let round mode f places =
  if f = 0. || not (Float.is_finite f) then f
  else
    let places = max (-400) (min 400 places) in
    let d, e = shortest f in
    (* A double whose shortest form needs more than 15 significant digits is the residue of
       arithmetic (227.5 computed as 227.49999999999997): Excel, LibreOffice and Formualizer round
       the 15 digits it shows. Found by the second opinion on a shop workbook (2026-12-13). *)
    let d, e =
      if String.length d <= 15 then (d, e)
      else
        let s = Printf.sprintf "%.14e" (Float.abs f) in
        let i = String.index s 'e' in
        let digits = String.concat "" (String.split_on_char '.' (String.sub s 0 i)) in
        let last = ref (String.length digits - 1) in
        while !last > 0 && digits.[!last] = '0' do
          decr last
        done;
        ( String.sub digits 0 (!last + 1),
          int_of_string (String.sub s (i + 1) (String.length s - i - 1)) + 1 )
    in
    (* [k] digits stay: those down to the 10^-places place. *)
    let k = e + places in
    if k >= String.length d then f
    else
      let kept = if k <= 0 then "" else String.sub d 0 k in
      let up =
        match mode with
        | Down -> false
        | Up -> true (* the dropped digits are never all zero: [d] has no trailing zeros *)
        | Half_away -> k >= 0 && d.[k] >= '5'
      in
      let kept = if up then increment kept else kept in
      if kept = "" then 0.
      else
        let r = float_of_string (Printf.sprintf "%se%d" kept (-places)) in
        if f < 0. then -.r else r

let%test "the shortest form is the decimal the number prints as" =
  shortest 2.675 = ("2675", 1)
  && shortest 0.1 = ("1", 0)
  && shortest 1234. = ("1234", 4)
  && shortest (0.1 +. 0.2) = ("30000000000000004", 0)
  && shortest 1e-7 = ("1", -6)
  && shortest 5e-324 = ("5", -323)

let%test "plain numbers have no exponent" =
  plain 0.1 = "0.1"
  && plain 1e21 = "1000000000000000000000"
  && plain 1e-7 = "0.0000001"
  && plain (-12.5) = "-12.5"
  && plain 0. = "0"
  && plain 123.456 = "123.456"

let%test "rounding is decimal: half away from zero, up and down away from and toward zero" =
  round Half_away 2.675 2 = 2.68
  && round Half_away 1.005 2 = 1.01
  && round Half_away (-2.5) 0 = -3.
  && round Half_away 2.5 0 = 3.
  && round Half_away 2.4999 0 = 2.
  && round Half_away 1234. (-2) = 1200.
  && round Half_away 1250. (-2) = 1300.
  && round Half_away 0.4 0 = 0.
  && round Half_away 0.5 0 = 1.
  && round Half_away 0.004 1 = 0.
  && round Half_away 227.49999999999997 0 = 228.
  && round Half_away 999.5 0 = 1000.
  && round Up 3.2 0 = 4.
  && round Up (-3.2) 0 = -4.
  && round Up 0.001 1 = 0.1
  && round Up 3. 0 = 3.
  && round Down (-3.7) 0 = -3.
  && round Down 3.79 1 = 3.7
  && round Down 0.3 0 = 0.
  && round Half_away 1e300 2 = 1e300
  && round Half_away 1.23456789 400 = 1.23456789

let%prop "rounding to whole numbers agrees with Float.round away from .5 ties" =
 fun (f : float) ->
  Fennec_hunt_prop.assume (Float.is_finite f && Float.abs f < 1e15);
  let frac = Float.abs (f -. Float.trunc f) in
  Fennec_hunt_prop.assume (Float.abs (frac -. 0.5) > 1e-6);
  round Half_away f 0 = Float.round f
  && round Down f 0 = Float.trunc f
  && round Up f 0 = if Float.is_integer f then f else Float.trunc f +. Float.copy_sign 1. f
