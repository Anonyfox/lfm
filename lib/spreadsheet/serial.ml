type date = { year : int; month : int; day : int }

let first = 61
let last = 2958465

(* Howard Hinnant's days_from_civil and civil_from_days, counting from 1970-01-01. *)
let fdiv a b = if a >= 0 then a / b else ((a + 1) / b) - 1

let days_from_civil y m d =
  let y = if m <= 2 then y - 1 else y in
  let era = fdiv y 400 in
  let yoe = y - (era * 400) in
  let mp = if m > 2 then m - 3 else m + 9 in
  let doy = (((153 * mp) + 2) / 5) + d - 1 in
  let doe = (yoe * 365) + (yoe / 4) - (yoe / 100) + doy in
  (era * 146097) + doe - 719468

let civil_from_days z =
  let z = z + 719468 in
  let era = fdiv z 146097 in
  let doe = z - (era * 146097) in
  let yoe = (doe - (doe / 1460) + (doe / 36524) - (doe / 146096)) / 365 in
  let doy = doe - ((365 * yoe) + (yoe / 4) - (yoe / 100)) in
  let mp = ((5 * doy) + 2) / 153 in
  let day = doy - (((153 * mp) + 2) / 5) + 1 in
  let month = if mp < 10 then mp + 3 else mp - 9 in
  { year = (yoe + (era * 400) + if month <= 2 then 1 else 0); month; day }

(* 1899-12-30 counted from 1970-01-01. *)
let epoch = days_from_civil 1899 12 30

let of_date y m d =
  let months = (y * 12) + (m - 1) in
  let y = fdiv months 12 and m = months - (fdiv months 12 * 12) + 1 in
  days_from_civil y m 1 + (d - 1) - epoch

let to_date s = civil_from_days (s + epoch)

(* 1899-12-30 was a Saturday. *)
let weekday s = (((s + 6) mod 7) + 7) mod 7
let days_in_month y m = of_date y (m + 1) 1 - of_date y m 1

let iso_week s =
  (* The week's Thursday decides the year; weeks count from that year's first Thursday. *)
  let monday_based = (weekday s + 6) mod 7 in
  let thursday = s - monday_based + 3 in
  let y = (to_date thursday).year in
  ((thursday - of_date y 1 1) / 7) + 1

let%test "serials match Excel's" =
  of_date 2026 10 19 = 46314
  && to_date 46314 = { year = 2026; month = 10; day = 19 }
  && of_date 1900 3 1 = first
  && of_date 9999 12 31 = last
  && of_date 2026 13 1 = 46388
  && of_date 2026 3 0 = of_date 2026 2 28
  && of_date 2027 (-1) 1 = of_date 2026 11 1
  && to_date 0 = { year = 1899; month = 12; day = 30 }

let%test "weekdays and ISO weeks" =
  weekday (of_date 2026 10 19) = 1
  && weekday (of_date 2026 10 18) = 0
  && iso_week (of_date 2027 1 1) = 53
  && iso_week (of_date 2026 1 1) = 1
  && iso_week (of_date 2024 12 30) = 1
  && iso_week (of_date 2021 1 3) = 53
  && days_in_month 2028 2 = 29
  && days_in_month 2100 2 = 28

let%prop "a serial's date is that serial again" =
  Fennec_hunt_prop.forall
    Fennec_hunt_prop.Gen.(int_range (-1000000) 3000000)
    (fun s ->
      let d = to_date s in
      of_date d.year d.month d.day = s)
