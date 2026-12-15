type t
(** Ownership and cursors for one running dev. Only its event loop writes these. *)

val create : root:string -> url:string -> t
(** Start with the site's attribution ledger and no live sessions. *)

val graph : t -> Impact.t option
(** The previous dependency graph, [None] until the first verdict. *)

val place : t -> string list -> string
(** The first named page in the call, or the site folder when none is known. *)

val observe : t -> string -> Windows.change
(** Record a watcher event under the calls open now. *)

val stamp : t -> string -> Lfm_base.Fs.stamp option option
(** The last recorded lookup, [None] if unknown and [Some None] if absent. *)

val leave : t -> string -> unit
(** Retire the session's calls, claims on errors and cursor. *)

val tool : t -> Rpc.request -> string -> unit
(** Open or settle a call for its session, remembering who started dev. *)

val update : t -> Impact.t -> Windows.change list -> Lfm_compile.Compile.summary -> unit
(** Install a completed run and attribute new findings using both graphs of reads. *)

val early :
  t ->
  Windows.change list ->
  string list option ->
  string list ->
  Lfm_base.Diagnostic.t ->
  int ->
  (string -> string option) option
(** Prepare the run's first-error check with pending pages ([None] before verification) and known
    changes. [None] for existing errors, or for a session that does not own the new error or already
    heard it. *)

val compiled : t -> string option -> unit
(** Mark the verdict printed by a running compile tool. [None] when its harness exports no id. *)

val gate : t -> string -> string -> string
(** Why this session must continue, empty if it may stop or already got a block. *)

val answer : t -> string -> name:string -> ms:float -> printed:bool -> string
(** Advance the cursor. Empty when nothing changed or the command printed this verdict. *)

val changing : t -> string list -> unit
(** Warn writers reaching a twice-cancelled page once in their next answer. *)

val frames : t -> Windows.change list -> string list -> unit
(** Save the changed pages for the next answer of each writer who reached them. *)

val authors : Windows.change list -> string
(** Short session names on a change, or [person] without a session. *)

val by : t -> Lfm_base.Diagnostic.t -> string
(** Who introduced this finding, or [person] without an attributed write. *)

val pages : t -> Lfm_base.Diagnostic.t -> string list
(** All page paths named by this finding. Empty for a site-wide problem. *)

val people : t -> (string * string list * Lfm_base.Diagnostic.t list) list
(** Active sessions, their changed files relative to the site, and findings they own. *)
