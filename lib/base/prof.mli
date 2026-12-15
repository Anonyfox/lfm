(** Timings for working on lfm itself: with [LFM_PROFILE=1], each stage's wall time goes to stderr,
    and the tallies when the process ends, slowest first. Never part of a report; off, each call
    costs one branch. *)

val on : bool
(** Whether stage timings were requested. *)

val stage : string -> (unit -> 'a) -> 'a
(** Time a stage and count minor collections while it runs. *)

val retain : 'a -> unit
(** Register a permanent stage for the retained-size report under [LFM_MEMPROF]. *)

val document : 'a -> unit
(** Track a document weakly so the memory report can tell how many survived. *)

val count : string -> int -> unit
(** A count beside the timings: how much work a stage did. *)

val tally : string -> (unit -> 'a) -> 'a
(** Adds [f]'s wall time to [name]'s total, from any domain; {!report} prints the totals. For work
    spread over many calls, such as one check on every page. *)

val report : unit -> unit
(** The tallies, slowest first, to stderr; nothing when profiling is off. The process calls it last.
*)
