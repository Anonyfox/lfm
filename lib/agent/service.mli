(** The compile service shared by lfm compile, the agent hook and lfm dev (sections 8 and 9): a
    whole project's verdict is recorded for the digest of its sources, and reused for the same
    digest. *)

val around :
  Lfm_site.Discover.project -> (unit -> Lfm_compile.Compile.summary) -> Lfm_compile.Compile.summary
(** Wraps one compile of lfm compile: it runs, and its verdict is recorded. *)

val verdict :
  ?par:Lfm_par.t ->
  ?on_wait:(unit -> unit) ->
  Lfm_site.Discover.project ->
  Verdict.t * [ `Stored | `Compiled ]
(** The verdict of the sources as they are now: the stored one, or a compile's. *)
