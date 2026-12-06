(** [.lfm/index] (6.3): each source's digest and probe result, valid while its size, mtime and inode
    hold, so an unchanged image is neither read nor probed again. *)

type entry = { digest : string option; probed : Lfm_native.Image.info option }
type t

val load : string -> t
(** The index in this file; empty when there is none. *)

val find : t -> string -> entry option
(** What is known about a source, when the file has not changed since. *)

val save : t -> (string * entry) list -> unit
(** Keep exactly these entries; nothing is written when they are what the file already holds. *)
