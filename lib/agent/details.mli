(** The command’s part of a live compile response. *)

val encode : Lfm_compile.Compile.summary -> Lfm_base.Json.t
(** Facts needed in addition to the verdict to display the command’s full report. *)

val decode : Verdict.t -> Lfm_base.Json.t -> Lfm_compile.Compile.summary option
(** The command’s report inputs, without the preview’s per-audit data or [scored]. [None] for
    missing or incompatible fields. *)
