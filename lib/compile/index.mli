(** [.lfm/index] (6.3): each source's digest and probe result, valid while its size, mtime and inode
    hold, so an unchanged image is neither read nor probed again. *)

type entry = {
  stamp : Lfm_base.Fs.stamp;  (** Taken before [digest] and [probed] were computed from the file. *)
  digest : string option;
  probed : Lfm_native.Image.info option;
}

type t

val load : string -> t
(** The index in this file; empty when there is none. *)

val find : ?stamp:Lfm_base.Fs.stamp option -> t -> string -> entry option
(** The source’s index entry, [None] if absent or changed. [stamp] supplies a lookup already made.
*)

val save : ?now:float -> t -> (string * entry) list -> unit
(** Keep exactly these entries, except files changed within two seconds of [now] (their next change
    could keep the same stamp); nothing is written when they are what the file already holds. *)
