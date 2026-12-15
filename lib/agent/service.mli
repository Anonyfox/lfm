(** The hook and lfm compile share stored verdicts by source digest. Dev compiles from the live
    watch. *)

val around :
  Lfm_site.Discover.project -> (unit -> Lfm_compile.Compile.summary) -> Lfm_compile.Compile.summary
(** Wraps one compile of lfm compile: it runs, and its verdict is recorded. *)

val verdict :
  ?par:Lfm_par.t ->
  ?on_wait:(unit -> unit) ->
  ?wait:float ->
  Lfm_site.Discover.project ->
  (Verdict.t * [ `Stored | `Compiled ], string) result
(** The verdict of the sources as they are now: the stored one, or a compile's under the site's
    lock. [Error] says why the lock could not be had within [wait] seconds (default 60): another
    compile held it, or it cannot be made. A verdict a compile stored while this one waited is
    reused. *)

val judge :
  ?par:Lfm_par.t ->
  ?on_wait:(unit -> unit) ->
  ?wait:float ->
  string ->
  (Lfm_site.Discover.project option * Verdict.t * [ `Stored | `Compiled ], string) result
(** The verdict of what is at this root now, discovered on every call: what the hook asks after each
    change. A folder lfm cannot read as a site is a verdict of its structure findings ([None] for
    the project), never stored. *)

val live :
  par:Lfm_par.t ->
  snapshot:Lfm_base.Snapshot.t ->
  on_publish:(Lfm_compile.Output.t list -> unit) ->
  string ->
  (Lfm_site.Discover.project option * Verdict.t, string) result
(** Compile under the site lock using the watcher's changes. The in-memory verdict has no digest.
    [None] means discovery failed. [on_publish] receives the files after a successful swap. *)
