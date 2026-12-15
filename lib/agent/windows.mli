type t
(** Tool calls open on a site, owned by the event loop. *)

type change

val create : string -> t
(** Site windows and the surviving ledger entries. *)

val begin_call : t -> string -> string -> string list -> unit
(** Open a session's call. An empty list means the files are unknown. *)

val finish : t -> string -> string -> string list -> change list
(** Close this call and return the changes claimed after the tool ran. *)

val observe : t -> string -> change
(** Attribute and record a change when it arrives, before coalescing or compiling. *)

val file : change -> string
(** Absolute name of the changed file. *)

val owners : change -> string list
(** The sessions responsible, including claims made after the watch event. *)

val history : t -> change list
(** Last known change per file from before startup. *)

val leave : t -> string -> unit
(** Close a session's outstanding calls. *)

val drawn : change -> string list -> unit
(** Remember frames changed by this write for a post-tool claim arriving after verification. *)

val frames : change -> string list
(** The pages changed by this write, empty before verification or for unchanged outputs. *)
