(** The hook and lfm compile share stored verdicts by source digest. Dev compiles from the live
    watch. *)

val around :
  par:Lfm_par.t ->
  Lfm_site.Discover.project ->
  (unit -> Lfm_compile.Compile.summary) ->
  Lfm_compile.Compile.summary
(** Wraps one compile of lfm compile: only a whole project is scanned for a verdict. *)

val judge :
  ?par:Lfm_par.t ->
  ?on_wait:(unit -> unit) ->
  ?wait:float ->
  ?borrowed:bool ->
  string ->
  (Lfm_site.Discover.project option * Verdict.t * [ `Stored | `Compiled ], string) result
(** The verdict of what is at this root now, discovered on every call: what the hook asks after each
    change. A folder lfm cannot read as a site is a verdict of its structure findings ([None] for
    the project), never stored. [borrowed] checks in the slot a terminal lent us without publishing.
*)

val live :
  ?trace:Lfm_base.Stage.trace ->
  ?schedule:Lfm_compile.Schedule.t ->
  par:Lfm_par.t ->
  snapshot:Lfm_base.Snapshot.t ->
  preview:(Lfm_compile.Build.preview -> unit) ->
  string ->
  Lfm_site.Discover.project option * Verdict.t * Lfm_compile.Compile.summary
(** Compile with the watcher's changes while holding the lifetime lock. [None] means discovery
    failed. The digest identifies this live run. [preview] receives the in-memory files even when
    errors prevent a swap. *)

val scoped : ?manifest:bool -> par:Lfm_par.t -> root:string -> string list -> Rpc.answer
(** A targeted compile in dev's exclusive worker slot. *)

val remote : ?targets:string list -> ?manifest:bool -> string -> Lfm_compile.Compile.summary option
(** The running dev’s verdict for the requested targets for [lfm compile]. [None] if no server
    answered. *)
