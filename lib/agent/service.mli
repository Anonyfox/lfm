(** The compile service shared by lfm compile, the agent hook and lfm dev (sections 8 and 9): a
    whole project's verdict is recorded for the digest of its sources, and reused for the same
    digest. *)

val around :
  Lfm_site.Discover.project -> (unit -> Lfm_compile.Compile.summary) -> Lfm_compile.Compile.summary
(** Wraps one compile of lfm compile: it runs, and its verdict is recorded. *)

val verdict :
  ?par:Lfm_par.t ->
  ?on_wait:(unit -> unit) ->
  ?wait:float ->
  ?fresh:bool ->
  Lfm_site.Discover.project ->
  (Verdict.t * [ `Stored | `Compiled ], string) result
(** The verdict of the sources as they are now: the stored one, or a compile's under the site's
    lock. [Error] says why the lock could not be had within [wait] seconds (default 60): another
    compile held it, or it cannot be made. A verdict a compile stored while this one waited is
    reused. With [fresh], the sources compile whatever is stored: lfm dev's first compile, which
    also fills the process's memory of verified pages and bundles. *)

val judge :
  ?par:Lfm_par.t ->
  ?on_wait:(unit -> unit) ->
  ?wait:float ->
  ?fresh:bool ->
  ?previous:Lfm_site.Discover.project ->
  string ->
  (Lfm_site.Discover.project option * Verdict.t * [ `Stored | `Compiled ], string) result
(** The verdict of what is at this root now, discovered on every call: what the hook and lfm dev ask
    after each change. A folder lfm cannot read as a site is a verdict of its structure findings
    ([None] for the project), never stored. *)
