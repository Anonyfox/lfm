(** The agent state directory of a site (section 8, C3):
    [$XDG_STATE_HOME/lfm/<digest of its real path>/], a few hundred KB at most, never needed. *)

val root : Lfm_site.Discover.project -> string
(** The folder a project is: its site's root, or the standalone page's folder. *)

val dir : string -> string
(** The state directory of the project at this root, made when missing. *)

val file : string -> string -> string
(** A file in it. *)

val append : string -> string -> string -> unit
(** [append root name line] adds a line to a log in it, rotated at 256 KB (one older file kept). *)

val sweep : string -> older_than:float -> unit
(** Now and then (about one call in 64), removes the folder's files older than [older_than] seconds:
    per-session files that would otherwise pile up. *)

val shared : string -> string
(** A path in the state shared by every site ([$XDG_STATE_HOME/lfm/<name>]); nothing is made. *)

val with_base : string -> (unit -> 'a) -> 'a
(** [with_base dir f]: [f] with [dir] in place of [$XDG_STATE_HOME] for every site's state; the
    process environment is never changed. *)

val register : string -> unit -> unit
(** Record the site for discovery by [agent status]. Returns the cleanup action. *)

val registered : unit -> string list
(** Recorded site roots. A socket must still answer before the site counts as running. *)

type attribution = { time : float; path : string; sessions : string list }
(** One change, its site-relative file and the sessions to which it was attributed. *)

val record : string -> attribution -> unit
(** Append a change to the site’s bounded ledger. *)

val history : string -> attribution list
(** The surviving changes in order, ignoring a torn final entry. *)
