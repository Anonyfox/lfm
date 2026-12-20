let under ~min size = size > 0. && size < min -. 0.001
let shown size = Printf.sprintf "%.1f" (Float.of_int (truncate (Float.fma size 10. 0.001)) /. 10.)

let%test "under a limit by more than conversion noise, shown cut to a tenth" =
  under ~min:9. 8.96
  && (not (under ~min:10. (13.333333 *. 72. /. 96.)))
  && (not (under ~min:9. 0.))
  && shown 8.96 = "8.9"
  && shown 6. = "6.0"
  && shown 9.99 = "9.9"
  && shown (14.666667 *. 72. /. 96.) = "11.0"
