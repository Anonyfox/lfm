(** A rule's identifier: lowercase dot-separated segments such as [design.eyebrows] or [lfm.usage].
    Validated once, so every value of this type is well formed. *)

type t = private string

val of_string : string -> (t, string) result
(** [Error why] for anything but [segment(.segment)+] of [a-z0-9-]. *)

val v : string -> t
(** For the literal IDs in lfm's own catalogue; raises [Invalid_argument] on a malformed one. *)

val to_string : t -> string
