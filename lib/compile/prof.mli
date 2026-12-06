(** Stage timings for working on lfm: with [LFM_PROFILE=1], each stage's wall time goes to stderr.
*)

val stage : string -> (unit -> 'a) -> 'a
