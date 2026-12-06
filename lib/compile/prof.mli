(** Stage timings for working on lfm: with [LFM_PROFILE=1], each stage's wall time goes to stderr.
*)

val stage : string -> (unit -> 'a) -> 'a

val count : string -> int -> unit
(** With [LFM_PROFILE=1], a count beside the timings: how much work a stage did. *)
