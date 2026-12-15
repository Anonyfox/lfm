type t
(** Bulk observations from the source walk, valid for one run only. *)

val create : string -> t
val visit : t -> string -> Fs.entry list option -> unit

val check : t -> string -> Fs.observation -> bool option
(** [None] asks the stage to check directly. *)
