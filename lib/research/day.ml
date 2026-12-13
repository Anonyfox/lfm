(* Calendar days as integers (Howard Hinnant's days-from-civil): no clock, no time zone. *)

type t = int

let leap y = (y mod 4 = 0 && y mod 100 <> 0) || y mod 400 = 0

let days_in_month y m =
  match m with 2 -> if leap y then 29 else 28 | 4 | 6 | 9 | 11 -> 30 | _ -> 31

let of_ymd y m d =
  if m < 1 || m > 12 || d < 1 || d > days_in_month y m then None
  else
    let y = if m <= 2 then y - 1 else y in
    let era = (if y >= 0 then y else y - 399) / 400 in
    let yoe = y - (era * 400) in
    let mp = (m + 9) mod 12 in
    let doy = (((153 * mp) + 2) / 5) + d - 1 in
    let doe = (yoe * 365) + (yoe / 4) - (yoe / 100) + doy in
    Some ((era * 146097) + doe - 719468)

let to_ymd z =
  let z = z + 719468 in
  let era = (if z >= 0 then z else z - 146096) / 146097 in
  let doe = z - (era * 146097) in
  let yoe = (doe - (doe / 1460) + (doe / 36524) - (doe / 146096)) / 365 in
  let doy = doe - ((365 * yoe) + (yoe / 4) - (yoe / 100)) in
  let mp = ((5 * doy) + 2) / 153 in
  let d = doy - (((153 * mp) + 2) / 5) + 1 in
  let m = if mp < 10 then mp + 3 else mp - 9 in
  ((yoe + (era * 400) + if m <= 2 then 1 else 0), m, d)

let fdiv a b = if a >= 0 then a / b else ((a + 1) / b) - 1

let carry y m d =
  let months = (y * 12) + (m - 1) in
  let y = fdiv months 12 in
  Option.get (of_ymd y (months - (y * 12) + 1) 1) + (d - 1)

let add t n = t + n
let diff a b = a - b

(* 1970-01-01 was a Thursday. *)
let weekday z = (((z + 4) mod 7) + 7) mod 7

let iso_week z =
  let thursday = z - ((weekday z + 6) mod 7) + 3 in
  let y, _, _ = to_ymd thursday in
  (y, ((thursday - Option.get (of_ymd y 1 1)) / 7) + 1)

(* The same day a year later or earlier; 29 February becomes 1 March, as a calendar does. *)
let add_years t n =
  let y, m, d = to_ymd t in
  match of_ymd (y + n) m d with Some x -> x | None -> Option.get (of_ymd (y + n) 3 1)

let digits s from len =
  let rec go i acc =
    if i = from + len then Some acc
    else
      match s.[i] with '0' .. '9' as c -> go (i + 1) ((acc * 10) + Char.code c - 48) | _ -> None
  in
  go from 0

let parse s =
  if String.length s <> 10 || s.[4] <> '-' || s.[7] <> '-' then None
  else
    match (digits s 0 4, digits s 5 2, digits s 8 2) with
    | Some y, Some m, Some d -> of_ymd y m d
    | _ -> None

let to_string t =
  let y, m, d = to_ymd t in
  Printf.sprintf "%04d-%02d-%02d" y m d

let today () = int_of_float (Float.floor (Unix.gettimeofday () /. 86400.))

let%test "the epoch, a leap day and a non-day" =
  of_ymd 1970 1 1 = Some 0
  && Option.map to_string (parse "2024-02-29") = Some "2024-02-29"
  && parse "2026-02-30" = None
  && parse "2026-1-01" = None
  && parse "17.10.2026" = None
  && Option.map (fun d -> to_string (add d 1)) (parse "2024-02-28") = Some "2024-02-29"
  && Option.map (fun d -> to_string (add d (-1))) (parse "2026-01-01") = Some "2025-12-31"

let%test "months and days past their range carry over" =
  carry 2026 13 1 = Option.get (of_ymd 2027 1 1)
  && carry 2026 3 0 = Option.get (of_ymd 2026 2 28)
  && carry 2027 (-1) 1 = Option.get (of_ymd 2026 11 1)
  && carry 2026 1 32 = Option.get (of_ymd 2026 2 1)

let%test "weekdays and ISO weeks, at the turns of the year" =
  let d y m dd = Option.get (of_ymd y m dd) in
  weekday 0 = 4
  && weekday (d 2026 10 18) = 0
  && weekday (d 1899 12 30) = 6
  && iso_week (d 2027 1 1) = (2026, 53)
  && iso_week (d 2026 1 1) = (2026, 1)
  && iso_week (d 2024 12 30) = (2025, 1)
  && iso_week (d 2021 1 3) = (2020, 53)
  && days_in_month 2028 2 = 29
  && days_in_month 2100 2 = 28

let%prop "every day of years 0 to 9999 round-trips through its text [budget 100ms: 1000 days]" =
  let first = Option.get (of_ymd 0 1 1) and last = Option.get (of_ymd 9999 12 31) in
  Fennec_hunt_prop.forall ~count:1000
    Fennec_hunt_prop.Gen.(int_range first last)
    (fun d -> parse (to_string d) = Some d)
