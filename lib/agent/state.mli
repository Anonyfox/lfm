(** The agent state directory of a site (section 8, C3): [.lfm/agent/], a few hundred KB at most,
    never needed. *)

val root : Lfm_site.Discover.project -> string
(** The folder a project is: its site's root, or the standalone page's folder. *)

val dir : string -> string
(** The state directory of the project at this root, created on write. *)

val file : string -> string -> string
(** A file in it. *)

val guard : default:'a -> (unit -> 'a) -> 'a
(** Remember the first state IO failure of the process for agent status. *)

val faults : unit -> Lfm_base.Diagnostic.t list
(** Claim pending state failures for this status report. *)

val write : string -> string -> string -> unit
(** [write root path bytes] replaces a site state file atomically. *)

val save : string -> string -> string -> string -> unit
(** [save root path version bytes] compresses a checksummed record. *)

val load : string -> string -> string option
(** [load path version] reads a matching, intact record. *)

val append_line : string -> string -> unit
(** Append a line to an already prepared file. *)

val append : string -> string -> string -> unit
(** [append root name line] adds a line to a log in it, rotated at 256 KiB (one older file kept). *)

val remove : string -> unit
(** Remove a session or registry entry if still present. *)

val sweep : ?root:string -> string -> older_than:float -> unit
(** Now and then (about one call in 64), removes the folder's files older than [older_than] seconds:
    per-session files that would otherwise pile up. *)

val shared : string -> string
(** A path in the state shared by every site in the private temporary directory. *)

val with_base : string -> (unit -> 'a) -> 'a
(** [with_base dir f]: [f] with [dir] as the temporary directory; the process environment is never
    changed. *)

val remember : root:string -> string -> string -> unit
(** Remember one of a session's edited files across sites. *)

val owned : root:string -> string -> string list
(** The session’s own files at this site, if the ledger is lost. *)

val forget : string -> unit
(** Discard the file list when the session ends. *)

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
