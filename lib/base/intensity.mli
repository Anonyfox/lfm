(** How much a page does beyond the essentials (section 14): the config's [intensity], from
    [restrained] (the default) through [balanced] to [immersive]. Ordered: a page may only raise the
    site's. *)

type t = Restrained | Balanced | Immersive

val all : t list
(** In order, lowest first. *)

val of_string : string -> t option
val to_string : t -> string

val compare : t -> t -> int
(** Their order: [Restrained] lowest. *)
