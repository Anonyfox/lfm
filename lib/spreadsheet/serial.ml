type date = { year : int; month : int; day : int }

let first = 61
let last = 2958465

module Day = Lfm_research.Day

(* Serials are days counted from 1899-12-30. *)
let epoch = Day.carry 1899 12 30
let of_date y m d = Day.diff (Day.carry y m d) epoch
let at s = Day.add epoch s

let to_date s =
  let year, month, day = Day.to_ymd (at s) in
  { year; month; day }

let weekday s = Day.weekday (at s)
let days_in_month = Day.days_in_month
let iso_week s = snd (Day.iso_week (at s))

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
