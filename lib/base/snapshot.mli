type t
(** The source walk or the live watch’s changes, valid for one run. *)

val create : string -> t
(** An empty record of the source walk under this root. *)

val visit : t -> string -> Fs.entry list option -> unit
(** Add one folder’s entries before following links. [None] leaves the folder unconfirmed. *)

val check : t -> string -> Fs.observation -> bool option
(** Whether the walk confirms this read. [None] asks the stage to check directly. *)

val events : root:string -> skip:string list -> string list -> t
(** Changes under a live watch since its last run. A root event invalidates the whole tree. *)

val watched : t -> string -> Fs.observation -> string option
(** The watch key for this read. [None] for a link, a skipped path or an uncertain lookup. *)

val quiet : t -> string -> Fs.observation -> bool
(** No event could have affected this read under the key from {!watched} since the last run. *)
