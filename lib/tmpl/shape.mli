(** What the static checker knows of a value (5.2): its kind, a list's common element, a map's
    fields. Functions a dialect adds (printables, 6.6) state the shape of what they return. *)

type t =
  | Str
  | Int
  | Float
  | Bool
  | None_
  | Markup
  | Unknown
  | List of t  (** The shape every element shares. *)
  | Map of (string * t) list
  | Items of t  (** [m | items]: pairs of a string and this. *)

val of_value : Value.t -> t

val common : t -> t -> t
(** What two shapes share: maps keep the keys both have; different kinds are unknown. *)

val kind : t -> string
(** As messages name it: ["a string"], ["a list"], ["a value"] when unknown. *)
