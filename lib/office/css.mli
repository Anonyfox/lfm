(** What every office print, preview and guide writes into its CSS: names as CSS strings, font
    stacks, the [@font-face] rules of the faces it ships, and print units. *)

val string : string -> string
(** A CSS string: quoted, with quotes and backslashes escaped and control characters as hex escapes.
*)

val family : string -> string -> string
(** [family name generic]: the stack [name, generic], or [generic] alone without a name. *)

val faces : ?inline:bool -> Fonts.t -> string list -> string
(** The [@font-face] rules of the families' faces, each family once, its faces by slot: the same
    bytes for the same fonts, so prints compare by their HTML. [inline] (the default) embeds each
    face as a data URL, so the HTML is the whole print; otherwise they load from {!Fonts.folder}. *)

val pt : float -> float
(** Millimetres in points. *)
