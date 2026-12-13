(** The papers documents print on, and which a language prints on by default. *)

type t = {
  key : string;  (** [a4], [letter]: file names and configuration. *)
  label : string;  (** As buyers know it: [A4], [US Letter]. *)
  width_mm : float;
  height_mm : float;
  width_tw : int;  (** Twentieths of a point, as WordprocessingML's [w:pgSz] takes them. *)
  height_tw : int;
}

val a4 : t
val letter : t

val all : t list
(** A4, then US Letter. *)

val find : string -> t option

val label : string -> string
(** The label of a known key, else the key in capitals. *)

val defaults : string -> string list
(** The keys a language prints on without configuration: Letter and A4 for [en], [en-us], [en-ca]
    and [es-us], A4 elsewhere. *)
