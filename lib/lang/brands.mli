(** Brand names a product must not carry: game shows and games whose owners enforce their marks, and
    shops take listings down for. *)

val brands : string list
(** Lowercase. *)

val find : string -> string option
(** The first brand a text names, in any case, as whole words; as the text writes it. *)
